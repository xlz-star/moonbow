// Android：经由 JNI 调用 OkHttp 4.12（相当于 Flutter 的 `ok_http`）。每个客户端
// 一个 OkHttpClient（连接池），每个请求在自己的线程上 `Call.execute()`，取消时
// `Call.cancel()`。类和方法按名字查找，开启 R8 的应用要保留它们（见
// proguard-rules.pro）。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__ANDROID__)

#include <android/log.h>
#include <stdio.h>
#include <unistd.h>

#include "../../internal/jni/jni.h"

// 导出的标记：scripts/android.sh 看到它（android-deps.txt）才把 OkHttp 打进独立
// APK。其他导出函数在 libgpui.so 里是隐藏的，release 构建也不留静态符号表。
__attribute__((visibility("default"))) const char moonbow_okhttp_linked[] = "okhttp 4.12";

static struct {
  int ready;
  jclass client;
  jmethodID client_new, new_builder, new_call, connection_pool;
  jmethodID follow, follow_ssl, call_timeout, connect_timeout, read_timeout, write_timeout,
      build_client;
  jclass request_builder;
  jmethodID request_builder_new, url, add_header, method, build_request;
  jclass request_body;
  jmethodID body_create;
  jmethodID execute, cancel;
  jmethodID code, headers, body, close;
  jmethodID size, name, value;
  jmethodID byte_stream, read;
  jmethodID evict_all;
  jobject milliseconds;
  jclass interrupted, ssl, illegal_argument;
} ok;

static pthread_once_t ok_once = PTHREAD_ONCE_INIT;

static jclass ok_global_class(JNIEnv *env, const char *name) {
  jclass local = moonbow_jni_class(env, name);
  if (local == NULL) return NULL;
  jclass global = (jclass)(*env)->NewGlobalRef(env, local);
  (*env)->DeleteLocalRef(env, local);
  return global;
}

static jmethodID ok_method(JNIEnv *env, jclass cls, const char *name, const char *sig, int *ok_flag) {
  if (cls == NULL) {
    *ok_flag = 0;
    return NULL;
  }
  jmethodID id = (*env)->GetMethodID(env, cls, name, sig);
  if (id == NULL) {
    (*env)->ExceptionClear(env);
    *ok_flag = 0;
  }
  return id;
}

static void ok_load(void) {
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  int good = 1;
  ok.client = ok_global_class(env, "okhttp3.OkHttpClient");
  jclass builder = moonbow_jni_class(env, "okhttp3.OkHttpClient$Builder");
  ok.request_builder = ok_global_class(env, "okhttp3.Request$Builder");
  ok.request_body = ok_global_class(env, "okhttp3.RequestBody");
  jclass call = moonbow_jni_class(env, "okhttp3.Call");
  jclass response = moonbow_jni_class(env, "okhttp3.Response");
  jclass headers = moonbow_jni_class(env, "okhttp3.Headers");
  jclass body = moonbow_jni_class(env, "okhttp3.ResponseBody");
  jclass pool = moonbow_jni_class(env, "okhttp3.ConnectionPool");
  jclass unit = moonbow_jni_class(env, "java.util.concurrent.TimeUnit");
  jclass stream = moonbow_jni_class(env, "java.io.InputStream");
  ok.interrupted = ok_global_class(env, "java.io.InterruptedIOException");
  ok.ssl = ok_global_class(env, "javax.net.ssl.SSLException");
  ok.illegal_argument = ok_global_class(env, "java.lang.IllegalArgumentException");
  const char *b = "Lokhttp3/OkHttpClient$Builder;";
  char sig[128];
  ok.client_new = ok_method(env, ok.client, "<init>", "()V", &good);
  snprintf(sig, sizeof(sig), "()%s", b);
  ok.new_builder = ok_method(env, ok.client, "newBuilder", sig, &good);
  ok.new_call = ok_method(env, ok.client, "newCall", "(Lokhttp3/Request;)Lokhttp3/Call;", &good);
  ok.connection_pool =
      ok_method(env, ok.client, "connectionPool", "()Lokhttp3/ConnectionPool;", &good);
  snprintf(sig, sizeof(sig), "(Z)%s", b);
  ok.follow = ok_method(env, builder, "followRedirects", sig, &good);
  ok.follow_ssl = ok_method(env, builder, "followSslRedirects", sig, &good);
  snprintf(sig, sizeof(sig), "(JLjava/util/concurrent/TimeUnit;)%s", b);
  ok.call_timeout = ok_method(env, builder, "callTimeout", sig, &good);
  ok.connect_timeout = ok_method(env, builder, "connectTimeout", sig, &good);
  ok.read_timeout = ok_method(env, builder, "readTimeout", sig, &good);
  ok.write_timeout = ok_method(env, builder, "writeTimeout", sig, &good);
  ok.build_client = ok_method(env, builder, "build", "()Lokhttp3/OkHttpClient;", &good);
  ok.request_builder_new = ok_method(env, ok.request_builder, "<init>", "()V", &good);
  ok.url = ok_method(env, ok.request_builder, "url",
                     "(Ljava/lang/String;)Lokhttp3/Request$Builder;", &good);
  ok.add_header = ok_method(env, ok.request_builder, "addHeader",
                            "(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/Request$Builder;", &good);
  ok.method = ok_method(env, ok.request_builder, "method",
                        "(Ljava/lang/String;Lokhttp3/RequestBody;)Lokhttp3/Request$Builder;", &good);
  ok.build_request = ok_method(env, ok.request_builder, "build", "()Lokhttp3/Request;", &good);
  if (ok.request_body != NULL) {
    ok.body_create = (*env)->GetStaticMethodID(env, ok.request_body, "create",
                                               "([BLokhttp3/MediaType;)Lokhttp3/RequestBody;");
    if (ok.body_create == NULL) {
      (*env)->ExceptionClear(env);
      good = 0;
    }
  } else {
    good = 0;
  }
  ok.execute = ok_method(env, call, "execute", "()Lokhttp3/Response;", &good);
  ok.cancel = ok_method(env, call, "cancel", "()V", &good);
  ok.code = ok_method(env, response, "code", "()I", &good);
  ok.headers = ok_method(env, response, "headers", "()Lokhttp3/Headers;", &good);
  ok.body = ok_method(env, response, "body", "()Lokhttp3/ResponseBody;", &good);
  ok.close = ok_method(env, response, "close", "()V", &good);
  ok.size = ok_method(env, headers, "size", "()I", &good);
  ok.name = ok_method(env, headers, "name", "(I)Ljava/lang/String;", &good);
  ok.value = ok_method(env, headers, "value", "(I)Ljava/lang/String;", &good);
  ok.byte_stream = ok_method(env, body, "byteStream", "()Ljava/io/InputStream;", &good);
  ok.read = ok_method(env, stream, "read", "([B)I", &good);
  ok.evict_all = ok_method(env, pool, "evictAll", "()V", &good);
  if (unit != NULL) {
    jfieldID ms = (*env)->GetStaticFieldID(env, unit, "MILLISECONDS",
                                           "Ljava/util/concurrent/TimeUnit;");
    if (ms != NULL) {
      jobject local = (*env)->GetStaticObjectField(env, unit, ms);
      ok.milliseconds = (*env)->NewGlobalRef(env, local);
      (*env)->DeleteLocalRef(env, local);
    } else {
      (*env)->ExceptionClear(env);
      good = 0;
    }
  } else {
    good = 0;
  }
  ok.ready = good && ok.milliseconds != NULL && ok.interrupted != NULL && ok.ssl != NULL &&
             ok.illegal_argument != NULL;
  if (!ok.ready) {
    // 只说明缺依赖，不含任何请求信息
    __android_log_print(ANDROID_LOG_ERROR, "Moonbow",
                        "找不到 OkHttp 4.12（okhttp3）或其中的方法，HTTP 请求不可用。"
                        "用 Gradle 集成时请声明 com.squareup.okhttp3:okhttp:4.12.0，"
                        "开启 R8 时引用 http/okhttp/proguard-rules.pro");
  }
  moonbow_jni_detach(attached);
}

// 调用 Java 后检查异常：有异常时取走它并返回，没有返回 NULL。
static jthrowable ok_take_exception(JNIEnv *env) {
  if (!(*env)->ExceptionCheck(env)) return NULL;
  jthrowable error = (*env)->ExceptionOccurred(env);
  (*env)->ExceptionClear(env);
  return error;
}

static int32_t ok_error(JNIEnv *env, jthrowable error) {
  if ((*env)->IsInstanceOf(env, error, ok.interrupted)) return HTTP_TIMEOUT;
  if ((*env)->IsInstanceOf(env, error, ok.ssl)) return HTTP_TLS;
  if ((*env)->IsInstanceOf(env, error, ok.illegal_argument)) return HTTP_INVALID;
  return HTTP_UNAVAILABLE;
}

// Java 字符串转成 UTF-8 追加到响应头里（JNI 的 GetStringUTFChars 给的是修改过的
// UTF-8，补充平面字符会变成两个三字节序列，所以按 UTF-16 自己转）。
static void ok_append_utf8(JNIEnv *env, jstring text, http_buf *out) {
  out->len = 0;
  if (text == NULL) return;
  jsize n = (*env)->GetStringLength(env, text);
  const jchar *units = (*env)->GetStringChars(env, text, NULL);
  if (units == NULL) {
    (*env)->ExceptionClear(env);
    return;
  }
  for (jsize i = 0; i < n; i++) {
    uint32_t c = units[i];
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n && units[i + 1] >= 0xDC00 &&
        units[i + 1] <= 0xDFFF) {
      c = 0x10000 + ((c - 0xD800) << 10) + (units[i + 1] - 0xDC00);
      i++;
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      c = 0xFFFD;
    }
    uint8_t bytes[4];
    size_t len;
    if (c < 0x80) {
      bytes[0] = (uint8_t)c;
      len = 1;
    } else if (c < 0x800) {
      bytes[0] = (uint8_t)(0xC0 | (c >> 6));
      bytes[1] = (uint8_t)(0x80 | (c & 0x3F));
      len = 2;
    } else if (c < 0x10000) {
      bytes[0] = (uint8_t)(0xE0 | (c >> 12));
      bytes[1] = (uint8_t)(0x80 | ((c >> 6) & 0x3F));
      bytes[2] = (uint8_t)(0x80 | (c & 0x3F));
      len = 3;
    } else {
      bytes[0] = (uint8_t)(0xF0 | (c >> 18));
      bytes[1] = (uint8_t)(0x80 | ((c >> 12) & 0x3F));
      bytes[2] = (uint8_t)(0x80 | ((c >> 6) & 0x3F));
      bytes[3] = (uint8_t)(0x80 | (c & 0x3F));
      len = 4;
    }
    http_buf_append(out, bytes, len);
  }
  (*env)->ReleaseStringChars(env, text, units);
}

typedef struct {
  http_session *session;
  // 执行中的 Call（全局引用），取消时用；由锁保护
  jobject call;
} ok_state;

static void ok_set_call(http_req *req, JNIEnv *env, jobject call) {
  ok_state *state = (ok_state *)req->platform;
  http_lock();
  jobject previous = state->call;
  state->call = call;
  http_unlock();
  if (previous != NULL) (*env)->DeleteGlobalRef(env, previous);
}

// 读完一个响应：状态码、响应头，然后分段读正文。
static int32_t ok_read_response(JNIEnv *env, http_req *req, jobject response) {
  req->status = (uint32_t)(*env)->CallIntMethod(env, response, ok.code);
  jobject headers = (*env)->CallObjectMethod(env, response, ok.headers);
  jthrowable error = ok_take_exception(env);
  if (error != NULL) return ok_error(env, error);
  jint count = (*env)->CallIntMethod(env, headers, ok.size);
  http_buf name = {0}, value = {0};
  for (jint i = 0; i < count; i++) {
    jstring n = (jstring)(*env)->CallObjectMethod(env, headers, ok.name, i);
    jstring v = (jstring)(*env)->CallObjectMethod(env, headers, ok.value, i);
    if ((error = ok_take_exception(env)) != NULL) break;
    ok_append_utf8(env, n, &name);
    ok_append_utf8(env, v, &value);
    http_add_header(req, (const char *)name.data, name.len, (const char *)value.data, value.len);
    (*env)->DeleteLocalRef(env, n);
    (*env)->DeleteLocalRef(env, v);
  }
  http_buf_free(&name);
  http_buf_free(&value);
  if (error != NULL) return ok_error(env, error);
  http_push_head(req);
  if (http_method_is(req, "HEAD")) return HTTP_OK;
  jobject body = (*env)->CallObjectMethod(env, response, ok.body);
  if (body == NULL) return HTTP_OK;
  jobject stream = (*env)->CallObjectMethod(env, body, ok.byte_stream);
  if ((error = ok_take_exception(env)) != NULL) return ok_error(env, error);
  jbyteArray chunk = (*env)->NewByteArray(env, 16384);
  jbyte buffer[16384];
  for (;;) {
    jint n = (*env)->CallIntMethod(env, stream, ok.read, chunk);
    if ((error = ok_take_exception(env)) != NULL) return ok_error(env, error);
    if (n < 0) break;
    (*env)->GetByteArrayRegion(env, chunk, 0, n, buffer);
    if (!http_push_body(req, buffer, (size_t)n)) break;
  }
  return HTTP_OK;
}

// 调用返回 builder 自身的链式方法，放掉返回的局部引用。
#define OK_CHAIN(call) (*env)->DeleteLocalRef(env, call)

static jobject ok_build_request(JNIEnv *env, http_req *req) {
  jobject builder = (*env)->NewObject(env, ok.request_builder, ok.request_builder_new);
  jstring url = (*env)->NewStringUTF(env, req->url);
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.url, url));
  if ((*env)->ExceptionCheck(env)) return NULL;
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(req, &at, &name, &value)) {
    // 校验过的名字和值都是 ASCII，NewStringUTF 可以直接用
    jstring n = (*env)->NewStringUTF(env, name);
    jstring v = (*env)->NewStringUTF(env, value);
    OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.add_header, n, v));
    (*env)->DeleteLocalRef(env, n);
    (*env)->DeleteLocalRef(env, v);
    if ((*env)->ExceptionCheck(env)) return NULL;
  }
  jobject body = NULL;
  if (http_sends_body(req)) {
    jbyteArray bytes = (*env)->NewByteArray(env, (jsize)req->body_len);
    (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)req->body_len, (const jbyte *)req->body);
    // 不指定类型：由调用方的 Content-Type 头决定
    body = (*env)->CallStaticObjectMethod(env, ok.request_body, ok.body_create, bytes, NULL);
    if ((*env)->ExceptionCheck(env)) return NULL;
  }
  jstring verb = (*env)->NewStringUTF(env, req->verb);
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.method, verb, body));
  if ((*env)->ExceptionCheck(env)) return NULL;
  return (*env)->CallObjectMethod(env, builder, ok.build_request);
}

// 请求自己的 OkHttpClient：和客户端共用连接池，重定向和时限按请求设置。
static jobject ok_request_client(JNIEnv *env, http_req *req, jobject base) {
  jobject builder = (*env)->CallObjectMethod(env, base, ok.new_builder);
  jboolean follow = req->follow ? JNI_TRUE : JNI_FALSE;
  jlong ms = req->timeout_ms;
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.follow, follow));
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.follow_ssl, follow));
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.call_timeout, ms, ok.milliseconds));
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.connect_timeout, ms, ok.milliseconds));
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.read_timeout, ms, ok.milliseconds));
  OK_CHAIN((*env)->CallObjectMethod(env, builder, ok.write_timeout, ms, ok.milliseconds));
  return (*env)->CallObjectMethod(env, builder, ok.build_client);
}

static void *ok_run(void *arg) {
  http_req *req = (http_req *)arg;
  ok_state *state = (ok_state *)req->platform;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) {
    http_complete(req, HTTP_UNAVAILABLE);
    return NULL;
  }
  int32_t code = HTTP_UNAVAILABLE;
  (*env)->PushLocalFrame(env, 64);
  jobject client = ok_request_client(env, req, (jobject)state->session->handle);
  jthrowable error = ok_take_exception(env);
  jobject request = error == NULL ? ok_build_request(env, req) : NULL;
  if (error == NULL) error = ok_take_exception(env);
  if (error != NULL) {
    code = ok_error(env, error);
  } else {
    jobject call = (*env)->CallObjectMethod(env, client, ok.new_call, request);
    ok_set_call(req, env, (*env)->NewGlobalRef(env, call));
    // 在拿到 Call 之前就取消了
    if (req->canceled) (*env)->CallVoidMethod(env, call, ok.cancel);
    jobject response = (*env)->CallObjectMethod(env, call, ok.execute);
    if ((error = ok_take_exception(env)) != NULL) {
      code = ok_error(env, error);
    } else {
      code = ok_read_response(env, req, response);
      (*env)->CallVoidMethod(env, response, ok.close);
      ok_take_exception(env);
    }
    ok_set_call(req, env, NULL);
  }
  (*env)->PopLocalFrame(env, NULL);
  moonbow_jni_detach(attached);
  http_complete(req, code);
  return NULL;
}

// 关掉连接池里的空闲连接。可能写网络（TLS 的关闭通知），不能在主线程上做。
static void *ok_evict(void *arg) {
  jobject client = (jobject)arg;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return NULL;
  jobject pool = (*env)->CallObjectMethod(env, client, ok.connection_pool);
  if (pool != NULL) (*env)->CallVoidMethod(env, pool, ok.evict_all);
  ok_take_exception(env);
  (*env)->DeleteGlobalRef(env, client);
  moonbow_jni_detach(attached);
  return NULL;
}

static int ok_spawn(void *(*run)(void *), void *arg) {
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_t thread;
  int rc = pthread_create(&thread, &attr, run, arg);
  pthread_attr_destroy(&attr);
  return rc;
}

static void ok_session_destroy(http_session *session) {
  if (session->handle == NULL) return;
  if (ok_spawn(ok_evict, session->handle) != 0) {
    int attached;
    JNIEnv *env = moonbow_jni_attach(&attached);
    if (env != NULL) (*env)->DeleteGlobalRef(env, (jobject)session->handle);
    moonbow_jni_detach(attached);
  }
}

MOONBIT_FFI_EXPORT void *moonbow_okhttp_session_new(void) {
  pthread_once(&ok_once, ok_load);
  jobject client = NULL;
  int attached;
  JNIEnv *env = ok.ready ? moonbow_jni_attach(&attached) : NULL;
  if (env != NULL) {
    // OkHttp 默认就不缓存、不保存 Cookie
    jobject local = (*env)->NewObject(env, ok.client, ok.client_new);
    if (ok_take_exception(env) == NULL && local != NULL) {
      client = (*env)->NewGlobalRef(env, local);
      (*env)->DeleteLocalRef(env, local);
    }
    moonbow_jni_detach(attached);
  }
  return http_session_object(client, ok_session_destroy);
}

MOONBIT_FFI_EXPORT int32_t moonbow_okhttp_available(void) {
  pthread_once(&ok_once, ok_load);
  return ok.ready;
}

MOONBIT_FFI_EXPORT void moonbow_okhttp_session_close(void *session) {
  http_session_close(session);
}

static void ok_free(http_req *req) {
  ok_state *state = (ok_state *)req->platform;
  http_session_release(state->session);
  free(state);
}

MOONBIT_FFI_EXPORT void *moonbow_okhttp_start(void *session_object, moonbit_bytes_t url,
                                              moonbit_bytes_t verb, moonbit_bytes_t headers,
                                              moonbit_bytes_t body, int32_t timeout_ms,
                                              int32_t max_bytes, int32_t follow) {
  http_req *req;
  void *object = http_req_object(url, verb, headers, body, timeout_ms, max_bytes, follow, &req);
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    req->canceled = 1;
  } else if (session->handle != NULL) {
    ok_state *state = (ok_state *)http_alloc(sizeof(ok_state));
    state->session = session;
    http_session_retain(session);
    req->platform = state;
    req->platform_free = ok_free;
  }
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_okhttp_stream(void *object) {
  http_req *req = http_req_of(object);
  void *stream = http_open_stream(req);
  if (req->platform == NULL) {
    http_complete(req, req->canceled ? HTTP_CANCELED : HTTP_UNAVAILABLE);
  } else if (ok_spawn(ok_run, req) != 0) {
    http_complete(req, HTTP_UNAVAILABLE);
  }
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_okhttp_cancel(void *object) {
  http_req *req = http_req_of(object);
  req->canceled = 1;
  ok_state *state = (ok_state *)req->platform;
  if (state == NULL) return;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  // 取全局引用的一份局部引用，执行线程随时可能放掉它
  http_lock();
  jobject call = state->call != NULL ? (*env)->NewLocalRef(env, state->call) : NULL;
  http_unlock();
  if (call != NULL) {
    // 只关掉原始套接字，不写网络，可以在主线程上调用
    (*env)->CallVoidMethod(env, call, ok.cancel);
    ok_take_exception(env);
    (*env)->DeleteLocalRef(env, call);
  }
  moonbow_jni_detach(attached);
}

// 应用信息取自 ActivityThread.currentApplication()（没有公开的替代，取不到时退回
// 进程名）。
MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_okhttp_info(void) {
  char process[256] = "";
  FILE *cmdline = fopen("/proc/self/cmdline", "r");
  if (cmdline != NULL) {
    size_t n = fread(process, 1, sizeof(process) - 1, cmdline);
    process[n] = 0;
    fclose(cmdline);
  }
  http_buf label = {0}, package = {0}, version = {0}, release = {0};
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env != NULL) {
    (*env)->PushLocalFrame(env, 32);
    jclass thread = moonbow_jni_class(env, "android.app.ActivityThread");
    jmethodID current = thread == NULL ? NULL
                                       : (*env)->GetStaticMethodID(env, thread, "currentApplication",
                                                                   "()Landroid/app/Application;");
    jobject app = current == NULL ? NULL : (*env)->CallStaticObjectMethod(env, thread, current);
    ok_take_exception(env);
    if (app != NULL) {
      jclass context = (*env)->GetObjectClass(env, app);
      jmethodID get_name =
          (*env)->GetMethodID(env, context, "getPackageName", "()Ljava/lang/String;");
      jmethodID get_pm = (*env)->GetMethodID(env, context, "getPackageManager",
                                             "()Landroid/content/pm/PackageManager;");
      jmethodID get_info = (*env)->GetMethodID(env, context, "getApplicationInfo",
                                               "()Landroid/content/pm/ApplicationInfo;");
      jstring name = (jstring)(*env)->CallObjectMethod(env, app, get_name);
      jobject pm = (*env)->CallObjectMethod(env, app, get_pm);
      jobject info = (*env)->CallObjectMethod(env, app, get_info);
      if (ok_take_exception(env) == NULL && name != NULL && pm != NULL && info != NULL) {
        ok_append_utf8(env, name, &package);
        jclass pm_class = (*env)->GetObjectClass(env, pm);
        jmethodID get_package = (*env)->GetMethodID(
            env, pm_class, "getPackageInfo",
            "(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;");
        jobject package_info = (*env)->CallObjectMethod(env, pm, get_package, name, 0);
        if (ok_take_exception(env) == NULL && package_info != NULL) {
          jfieldID field = (*env)->GetFieldID(env, (*env)->GetObjectClass(env, package_info),
                                              "versionName", "Ljava/lang/String;");
          if (field != NULL) {
            ok_append_utf8(env, (jstring)(*env)->GetObjectField(env, package_info, field),
                           &version);
          }
          ok_take_exception(env);
        }
        jmethodID load_label =
            (*env)->GetMethodID(env, (*env)->GetObjectClass(env, info), "loadLabel",
                                "(Landroid/content/pm/PackageManager;)Ljava/lang/CharSequence;");
        jobject text = load_label == NULL ? NULL : (*env)->CallObjectMethod(env, info, load_label, pm);
        if (ok_take_exception(env) == NULL && text != NULL) {
          jmethodID to_string = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, text),
                                                    "toString", "()Ljava/lang/String;");
          ok_append_utf8(env, (jstring)(*env)->CallObjectMethod(env, text, to_string), &label);
          ok_take_exception(env);
        }
      }
    }
    jclass build = moonbow_jni_class(env, "android.os.Build$VERSION");
    if (build != NULL) {
      jfieldID field = (*env)->GetStaticFieldID(env, build, "RELEASE", "Ljava/lang/String;");
      if (field != NULL) {
        ok_append_utf8(env, (jstring)(*env)->GetStaticObjectField(env, build, field), &release);
      }
      ok_take_exception(env);
    }
    (*env)->PopLocalFrame(env, NULL);
    moonbow_jni_detach(attached);
  }
  http_buf_append(&label, "", 1);
  http_buf_append(&package, "", 1);
  http_buf_append(&version, "", 1);
  http_buf_append(&release, "", 1);
  const char *fields[5] = {(const char *)label.data,
                           package.len > 1 ? (const char *)package.data : process,
                           (const char *)version.data, "Android", (const char *)release.data};
  moonbit_bytes_t bytes = http_info_bytes(fields);
  http_buf_free(&label);
  http_buf_free(&package);
  http_buf_free(&version);
  http_buf_free(&release);
  return bytes;
}

#else

HTTP_EXPORT_UNAVAILABLE(moonbow_okhttp)

MOONBIT_FFI_EXPORT int32_t moonbow_okhttp_available(void) { return 0; }

#endif
