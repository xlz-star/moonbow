// Android：OkHttp 4.12 的 WebSocket。OkHttp 的回调是抽象类，JNI 不能直接继承，由插件自带的
// Java 类 MoonbowWebSocket 接收后转到这里。类按名字查找，开启 R8 的应用要保留它（见
// proguard-rules.pro）。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__ANDROID__)

#include <android/log.h>

#include "../../include/moonbow/jni.h"

static struct {
  int ready;
  jclass socket;
  jclass string;
  jmethodID new_client, close_client;
  jmethodID init, connect, send, buffered, close, cancel;
} ws;

static pthread_once_t ws_once = PTHREAD_ONCE_INIT;

// ---- Java 调用的函数，在 OkHttp 的线程上 ----

static void JNICALL ws_java_push(JNIEnv *env, jclass type, jlong connection, jint kind, jint code,
                                 jbyteArray data) {
  (void)type;
  http_req *conn = (http_req *)(intptr_t)connection;
  jsize len = (*env)->GetArrayLength(env, data);
  jbyte *bytes = (*env)->GetByteArrayElements(env, data, NULL);
  if (bytes == NULL) {
    (*env)->ExceptionClear(env);
    return;
  }
  if (kind == WS_CLOSED) {
    ws_push_closed(conn, (uint32_t)code, bytes, (size_t)len);
  } else {
    ws_push(conn, (uint8_t)kind, bytes, (size_t)len);
  }
  (*env)->ReleaseByteArrayElements(env, data, bytes, JNI_ABORT);
}

static void JNICALL ws_java_finish(JNIEnv *env, jclass type, jlong connection, jint code) {
  (void)env;
  (void)type;
  http_complete((http_req *)(intptr_t)connection, code);
}

// 调用 Java 后有异常时取走它，返回有没有。
static int ws_failed(JNIEnv *env) {
  if (!(*env)->ExceptionCheck(env)) return 0;
  (*env)->ExceptionClear(env);
  return 1;
}

static void ws_load(void) {
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  jclass local = moonbow_jni_class(env, "dev.moonbow.websocket.MoonbowWebSocket");
  if (local != NULL) {
    ws.socket = (jclass)(*env)->NewGlobalRef(env, local);
    jclass string = (*env)->FindClass(env, "java/lang/String");
    ws.string = (jclass)(*env)->NewGlobalRef(env, string);
    static const JNINativeMethod natives[] = {
        {"push", "(JII[B)V", (void *)ws_java_push},
        {"finish", "(JI)V", (void *)ws_java_finish},
    };
    ws.new_client = (*env)->GetStaticMethodID(env, local, "newClient", "()Lokhttp3/OkHttpClient;");
    // 找不到方法时有异常未处理，不能再调用别的 JNI 函数
    if (!ws_failed(env)) {
      ws.close_client = (*env)->GetStaticMethodID(env, local, "closeClient",
                                                  "(Lokhttp3/OkHttpClient;)V");
      ws.init = (*env)->GetMethodID(env, local, "<init>", "(JI)V");
      ws.connect = (*env)->GetMethodID(
          env, local, "connect",
          "(Lokhttp3/OkHttpClient;Ljava/lang/String;[Ljava/lang/String;I)V");
      ws.send = (*env)->GetMethodID(env, local, "send", "([BZ)V");
      ws.buffered = (*env)->GetMethodID(env, local, "buffered", "()J");
      ws.close = (*env)->GetMethodID(env, local, "close", "(I[B)V");
      ws.cancel = (*env)->GetMethodID(env, local, "cancel", "()V");
      ws.ready = (*env)->RegisterNatives(env, local, natives, 2) == JNI_OK;
    }
    if (ws_failed(env)) ws.ready = 0;
  }
  if (!ws.ready) {
    // 只说明缺依赖，不含任何连接信息
    __android_log_print(ANDROID_LOG_ERROR, "Moonbow",
                        "找不到 dev.moonbow.websocket.MoonbowWebSocket 或 OkHttp 4.12，WebSocket "
                        "不可用。用 mb 打包时由插件清单自动带上；自建 Gradle 工程见 "
                        "docs/websocket.md");
  }
  moonbow_jni_detach(attached);
}

typedef struct {
  http_session *session;
  // MoonbowWebSocket 的全局引用
  jobject socket;
  int32_t ping_ms;
} ws_state;

static void ws_session_destroy(http_session *session) {
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  (*env)->CallStaticVoidMethod(env, ws.socket, ws.close_client, (jobject)session->handle);
  ws_failed(env);
  (*env)->DeleteGlobalRef(env, (jobject)session->handle);
  moonbow_jni_detach(attached);
}

MOONBIT_FFI_EXPORT void *moonbow_ws_okhttp_session_new(void) {
  pthread_once(&ws_once, ws_load);
  jobject client = NULL;
  int attached;
  JNIEnv *env = ws.ready ? moonbow_jni_attach(&attached) : NULL;
  if (env != NULL) {
    jobject local = (*env)->CallStaticObjectMethod(env, ws.socket, ws.new_client);
    if (!ws_failed(env) && local != NULL) {
      client = (*env)->NewGlobalRef(env, local);
      (*env)->DeleteLocalRef(env, local);
    }
    moonbow_jni_detach(attached);
  }
  return http_session_object(client, client == NULL ? NULL : ws_session_destroy);
}

MOONBIT_FFI_EXPORT void moonbow_ws_okhttp_session_close(void *session) {
  http_session_close(session);
}

static void ws_free(http_req *conn) {
  ws_state *state = (ws_state *)conn->platform;
  if (state->socket != NULL) {
    int attached;
    JNIEnv *env = moonbow_jni_attach(&attached);
    if (env != NULL) {
      (*env)->DeleteGlobalRef(env, state->socket);
      moonbow_jni_detach(attached);
    }
  }
  http_session_release(state->session);
  free(state);
}

MOONBIT_FFI_EXPORT void *moonbow_ws_okhttp_connect(void *session_object, moonbit_bytes_t url,
                                                   moonbit_bytes_t headers, int32_t max_bytes,
                                                   int32_t ping_ms) {
  http_req *conn;
  void *object = ws_conn_object(url, headers, max_bytes, &conn);
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    conn->canceled = 1;
  } else if (session->handle != NULL) {
    ws_state *state = (ws_state *)http_alloc(sizeof(ws_state));
    state->session = session;
    state->ping_ms = ping_ms;
    http_session_retain(session);
    conn->platform = state;
    conn->platform_free = ws_free;
  }
  return object;
}

// 建立 Java 一侧的对象并开始连接，成功后由它调用 ws_java_finish 结束。
static int ws_start(JNIEnv *env, http_req *conn) {
  ws_state *state = (ws_state *)conn->platform;
  jint count = 0;
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(conn, &at, &name, &value)) count += 2;
  // 校验过的网址、名字和值都是 ASCII，NewStringUTF 可以直接用
  jstring url = (*env)->NewStringUTF(env, conn->url);
  jobjectArray headers = (*env)->NewObjectArray(env, count, ws.string, NULL);
  if (ws_failed(env)) return 0;
  at = 0;
  for (jint i = 0; http_next_header(conn, &at, &name, &value); i += 2) {
    jstring n = (*env)->NewStringUTF(env, name);
    jstring v = (*env)->NewStringUTF(env, value);
    (*env)->SetObjectArrayElement(env, headers, i, n);
    (*env)->SetObjectArrayElement(env, headers, i + 1, v);
    (*env)->DeleteLocalRef(env, n);
    (*env)->DeleteLocalRef(env, v);
  }
  jobject socket = (*env)->NewObject(env, ws.socket, ws.init, (jlong)(intptr_t)conn,
                                     (jint)conn->max_bytes);
  if (ws_failed(env)) return 0;
  state->socket = (*env)->NewGlobalRef(env, socket);
  (*env)->CallVoidMethod(env, socket, ws.connect, (jobject)state->session->handle, url, headers,
                         (jint)state->ping_ms);
  // connect 自己处理参数错误；其他异常说明还没有交给 OkHttp
  return !ws_failed(env);
}

MOONBIT_FFI_EXPORT void *moonbow_ws_okhttp_stream(void *object) {
  http_req *conn = http_req_of(object);
  void *stream = http_open_stream(conn);
  if (conn->platform == NULL) {
    http_complete(conn, conn->canceled ? HTTP_CANCELED : WS_UNSUPPORTED);
    return stream;
  }
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  int started = 0;
  if (env != NULL) {
    (*env)->PushLocalFrame(env, 16);
    started = ws_start(env, conn);
    (*env)->PopLocalFrame(env, NULL);
    moonbow_jni_detach(attached);
  }
  if (!started) http_complete(conn, HTTP_UNAVAILABLE);
  return stream;
}

static jbyteArray ws_bytes(JNIEnv *env, moonbit_bytes_t data) {
  jsize len = (jsize)Moonbit_array_length(data);
  jbyteArray bytes = (*env)->NewByteArray(env, len);
  if (bytes != NULL) (*env)->SetByteArrayRegion(env, bytes, 0, len, (const jbyte *)data);
  return bytes;
}

MOONBIT_FFI_EXPORT void moonbow_ws_okhttp_send(void *object, moonbit_bytes_t data, int32_t text) {
  ws_state *state = (ws_state *)http_req_of(object)->platform;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  jbyteArray bytes = ws_bytes(env, data);
  if (bytes != NULL) {
    (*env)->CallVoidMethod(env, state->socket, ws.send, bytes, text ? JNI_TRUE : JNI_FALSE);
    (*env)->DeleteLocalRef(env, bytes);
  }
  // 内存不足等：消息发不出去，断开连接，不能悄悄丢掉
  if (ws_failed(env)) {
    (*env)->CallVoidMethod(env, state->socket, ws.cancel);
    ws_failed(env);
  }
  moonbow_jni_detach(attached);
}

MOONBIT_FFI_EXPORT int32_t moonbow_ws_okhttp_buffered(void *object) {
  ws_state *state = (ws_state *)http_req_of(object)->platform;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return 0;
  jlong size = (*env)->CallLongMethod(env, state->socket, ws.buffered);
  if (ws_failed(env)) size = 0;
  moonbow_jni_detach(attached);
  return (int32_t)size;
}

MOONBIT_FFI_EXPORT void moonbow_ws_okhttp_close(void *object, int32_t code,
                                                moonbit_bytes_t reason) {
  ws_state *state = (ws_state *)http_req_of(object)->platform;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  jbyteArray bytes = ws_bytes(env, reason);
  if (bytes != NULL) {
    (*env)->CallVoidMethod(env, state->socket, ws.close, (jint)code, bytes);
    (*env)->DeleteLocalRef(env, bytes);
  }
  ws_failed(env);
  moonbow_jni_detach(attached);
}

MOONBIT_FFI_EXPORT void moonbow_ws_okhttp_abort(void *object) {
  http_req *conn = http_req_of(object);
  conn->canceled = 1;
  ws_state *state = (ws_state *)conn->platform;
  if (state == NULL || state->socket == NULL) return;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return;
  // 只关掉原始套接字，不写网络，可以在主线程上调用
  (*env)->CallVoidMethod(env, state->socket, ws.cancel);
  ws_failed(env);
  moonbow_jni_detach(attached);
}

#else

WS_EXPORT_UNSUPPORTED(moonbow_ws_okhttp)

#endif
