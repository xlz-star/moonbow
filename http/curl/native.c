// Linux：运行时加载 libcurl。没有安装时请求以不可用结束，其他功能照常；不在
// 链接时依赖它。每个客户端一个 share 句柄，共享连接、DNS 和 TLS 会话缓存；每个
// 请求在自己的线程上跑一个 easy 句柄。常量取自 curl.h，在各版本之间保持不变。
// 其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__linux__) && !defined(__ANDROID__) && !defined(__OHOS__)

#include <dlfcn.h>
#include <sys/utsname.h>
#include <unistd.h>

typedef void CURL;
typedef void CURLSH;
struct curl_slist;

enum {
  CURLOPT_WRITEDATA = 10001,
  CURLOPT_URL = 10002,
  CURLOPT_POSTFIELDS = 10015,
  CURLOPT_HTTPHEADER = 10023,
  CURLOPT_HEADERDATA = 10029,
  CURLOPT_CUSTOMREQUEST = 10036,
  CURLOPT_XFERINFODATA = 10057,
  CURLOPT_SHARE = 10100,
  CURLOPT_WRITEFUNCTION = 20011,
  CURLOPT_HEADERFUNCTION = 20079,
  CURLOPT_XFERINFOFUNCTION = 20219,
  CURLOPT_POSTFIELDSIZE_LARGE = 30120,
  CURLOPT_NOPROGRESS = 43,
  CURLOPT_NOBODY = 44,
  CURLOPT_FOLLOWLOCATION = 52,
  CURLOPT_MAXREDIRS = 68,
  CURLOPT_NOSIGNAL = 99,
  CURLOPT_TIMEOUT_MS = 155,
  CURLOPT_CONNECTTIMEOUT_MS = 156,
  CURLOPT_PROTOCOLS = 181,
  CURLOPT_REDIR_PROTOCOLS = 182,
  CURLINFO_RESPONSE_CODE = 0x200002,
  CURLPROTO_HTTP = 1,
  CURLPROTO_HTTPS = 2,
  CURL_GLOBAL_ALL = 3,
  CURLSHOPT_SHARE = 1,
  CURLSHOPT_LOCKFUNC = 3,
  CURLSHOPT_UNLOCKFUNC = 4,
  CURLSHOPT_USERDATA = 5,
  CURL_LOCK_DATA_DNS = 3,
  CURL_LOCK_DATA_SSL_SESSION = 4,
  CURL_LOCK_DATA_CONNECT = 5,
  CURL_LOCK_DATA_LAST = 8,
};

enum {
  CURLE_OK = 0,
  CURLE_OPERATION_TIMEDOUT = 28,
  CURLE_ABORTED_BY_CALLBACK = 42,
};

static struct {
  int ready;
  int (*global_init)(long);
  CURL *(*init)(void);
  int (*setopt)(CURL *, int, ...);
  int (*perform)(CURL *);
  void (*cleanup)(CURL *);
  int (*getinfo)(CURL *, int, ...);
  struct curl_slist *(*append)(struct curl_slist *, const char *);
  void (*free_all)(struct curl_slist *);
  CURLSH *(*share_init)(void);
  int (*share_setopt)(CURLSH *, int, ...);
  int (*share_cleanup)(CURLSH *);
} curl;

static pthread_once_t curl_once = PTHREAD_ONCE_INIT;

static void curl_load(void) {
  void *lib = dlopen("libcurl.so.4", RTLD_NOW | RTLD_LOCAL);
  if (lib == NULL) lib = dlopen("libcurl.so", RTLD_NOW | RTLD_LOCAL);
  if (lib == NULL) return;
  curl.global_init = (int (*)(long))dlsym(lib, "curl_global_init");
  curl.init = (CURL * (*)(void)) dlsym(lib, "curl_easy_init");
  curl.setopt = (int (*)(CURL *, int, ...))dlsym(lib, "curl_easy_setopt");
  curl.perform = (int (*)(CURL *))dlsym(lib, "curl_easy_perform");
  curl.cleanup = (void (*)(CURL *))dlsym(lib, "curl_easy_cleanup");
  curl.getinfo = (int (*)(CURL *, int, ...))dlsym(lib, "curl_easy_getinfo");
  curl.append =
      (struct curl_slist * (*)(struct curl_slist *, const char *)) dlsym(lib, "curl_slist_append");
  curl.free_all = (void (*)(struct curl_slist *))dlsym(lib, "curl_slist_free_all");
  curl.share_init = (CURLSH * (*)(void)) dlsym(lib, "curl_share_init");
  curl.share_setopt = (int (*)(CURLSH *, int, ...))dlsym(lib, "curl_share_setopt");
  curl.share_cleanup = (int (*)(CURLSH *))dlsym(lib, "curl_share_cleanup");
  curl.ready = curl.global_init && curl.init && curl.setopt && curl.perform && curl.cleanup &&
               curl.getinfo && curl.append && curl.free_all && curl.share_init &&
               curl.share_setopt && curl.share_cleanup &&
               curl.global_init(CURL_GLOBAL_ALL) == CURLE_OK;
}

// share 句柄的数据按种类各一把锁，由 curl 在各个请求线程上调用
typedef struct {
  CURLSH *share;
  pthread_mutex_t locks[CURL_LOCK_DATA_LAST];
} curl_pool;

static void curl_share_lock(CURL *handle, int data, int access, void *user) {
  (void)handle;
  (void)access;
  curl_pool *pool = (curl_pool *)user;
  if (data >= 0 && data < CURL_LOCK_DATA_LAST) pthread_mutex_lock(&pool->locks[data]);
}

static void curl_share_unlock(CURL *handle, int data, void *user) {
  (void)handle;
  curl_pool *pool = (curl_pool *)user;
  if (data >= 0 && data < CURL_LOCK_DATA_LAST) pthread_mutex_unlock(&pool->locks[data]);
}

static void curl_pool_destroy(http_session *session) {
  curl_pool *pool = (curl_pool *)session->handle;
  if (pool == NULL) return;
  curl.share_cleanup(pool->share);
  for (int i = 0; i < CURL_LOCK_DATA_LAST; i++) pthread_mutex_destroy(&pool->locks[i]);
  free(pool);
}

MOONBIT_FFI_EXPORT void *moonbow_curl_session_new(void) {
  pthread_once(&curl_once, curl_load);
  curl_pool *pool = NULL;
  CURLSH *share = curl.ready ? curl.share_init() : NULL;
  if (share != NULL) {
    pool = (curl_pool *)http_alloc(sizeof(curl_pool));
    pool->share = share;
    for (int i = 0; i < CURL_LOCK_DATA_LAST; i++) pthread_mutex_init(&pool->locks[i], NULL);
    curl.share_setopt(share, CURLSHOPT_LOCKFUNC, curl_share_lock);
    curl.share_setopt(share, CURLSHOPT_UNLOCKFUNC, curl_share_unlock);
    curl.share_setopt(share, CURLSHOPT_USERDATA, pool);
    curl.share_setopt(share, CURLSHOPT_SHARE, (int)CURL_LOCK_DATA_DNS);
    curl.share_setopt(share, CURLSHOPT_SHARE, (int)CURL_LOCK_DATA_SSL_SESSION);
    // 7.57 之前不支持共享连接，退回每个请求各自连接
    curl.share_setopt(share, CURLSHOPT_SHARE, (int)CURL_LOCK_DATA_CONNECT);
  }
  return http_session_object(pool, curl_pool_destroy);
}

MOONBIT_FFI_EXPORT void moonbow_curl_session_close(void *session) { http_session_close(session); }

static size_t curl_on_body(char *data, size_t size, size_t count, void *user) {
  http_req *req = (http_req *)user;
  size_t len = size * count;
  if (!req->head_sent) http_push_head(req);
  // 返回值不等于 len 时 curl 以写入错误中止
  return http_push_body(req, data, len) ? len : 0;
}

// 每个响应（重定向中间的、100 Continue）都从状态行开始，只保留最后一个的头。
static size_t curl_on_header(char *data, size_t size, size_t count, void *user) {
  http_req *req = (http_req *)user;
  size_t len = size * count;
  size_t end = len;
  while (end > 0 && (data[end - 1] == '\r' || data[end - 1] == '\n')) end--;
  if (end >= 5 && memcmp(data, "HTTP/", 5) == 0) {
    http_clear_headers(req);
    const char *space = memchr(data, ' ', end);
    req->status = space != NULL ? (uint32_t)strtoul(space + 1, NULL, 10) : 0;
    return len;
  }
  char *colon = memchr(data, ':', end);
  if (colon == NULL || colon == data) return len;
  char *value = colon + 1;
  char *stop = data + end;
  while (value < stop && (*value == ' ' || *value == '\t')) value++;
  while (stop > value && (stop[-1] == ' ' || stop[-1] == '\t')) stop--;
  http_add_header(req, data, (size_t)(colon - data), value, (size_t)(stop - value));
  return len;
}

// curl 在传输中（空闲时大约每秒一次）调用，看到取消标记后中止
static int curl_on_progress(void *user, int64_t a, int64_t b, int64_t c, int64_t d) {
  (void)a;
  (void)b;
  (void)c;
  (void)d;
  return ((http_req *)user)->canceled ? 1 : 0;
}

static int32_t curl_error(int rc) {
  switch (rc) {
  case CURLE_OPERATION_TIMEDOUT:
    return HTTP_TIMEOUT;
  case CURLE_ABORTED_BY_CALLBACK:
    return HTTP_CANCELED;
  case 1:  // UNSUPPORTED_PROTOCOL
  case 3:  // URL_MALFORMAT
    return HTTP_INVALID;
  case 35: // SSL_CONNECT_ERROR
  case 51: // PEER_FAILED_VERIFICATION（旧版本）
  case 53: // SSL_ENGINE_NOTFOUND
  case 54: // SSL_ENGINE_SETFAILED
  case 58: // SSL_CERTPROBLEM
  case 59: // SSL_CIPHER
  case 60: // PEER_FAILED_VERIFICATION
  case 64: // USE_SSL_FAILED
  case 66: // SSL_ENGINE_INITFAILED
  case 77: // SSL_CACERT_BADFILE
  case 80: // SSL_SHUTDOWN_FAILED
  case 82: // SSL_CRL_BADFILE
  case 83: // SSL_ISSUER_ERROR
  case 90: // SSL_PINNEDPUBKEYNOTMATCH
  case 91: // SSL_INVALIDCERTSTATUS
  case 98: // SSL_CLIENTCERT
    return HTTP_TLS;
  default:
    return HTTP_UNAVAILABLE;
  }
}

typedef struct {
  http_req *req;
  http_session *session;
} curl_job;

static void *curl_run(void *arg) {
  curl_job *job = (curl_job *)arg;
  http_req *req = job->req;
  curl_pool *pool = (curl_pool *)job->session->handle;
  CURL *easy = curl.init();
  if (easy == NULL) {
    http_session_release(job->session);
    free(job);
    http_complete(req, HTTP_UNAVAILABLE);
    return NULL;
  }
  struct curl_slist *list = NULL;
  http_buf line = {0};
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(req, &at, &name, &value)) {
    line.len = 0;
    http_buf_append(&line, name, strlen(name));
    // 空值写成 `名字;`，curl 才会发出这个头而不是删掉它
    if (value[0] == 0) {
      http_buf_append(&line, ";", 2);
    } else {
      http_buf_append(&line, ": ", 2);
      http_buf_append(&line, value, strlen(value) + 1);
    }
    list = curl.append(list, (const char *)line.data);
  }
  http_buf_free(&line);
  // 去掉 curl 自己加的 Expect 和表单类型
  list = curl.append(list, "Expect:");
  if (!http_has_header(req, "Content-Type")) list = curl.append(list, "Content-Type:");
  curl.setopt(easy, CURLOPT_URL, req->url);
  curl.setopt(easy, CURLOPT_HTTPHEADER, list);
  curl.setopt(easy, CURLOPT_SHARE, pool->share);
  curl.setopt(easy, CURLOPT_NOSIGNAL, 1L);
  curl.setopt(easy, CURLOPT_PROTOCOLS, (long)(CURLPROTO_HTTP | CURLPROTO_HTTPS));
  curl.setopt(easy, CURLOPT_REDIR_PROTOCOLS, (long)(CURLPROTO_HTTP | CURLPROTO_HTTPS));
  curl.setopt(easy, CURLOPT_FOLLOWLOCATION, req->follow ? 1L : 0L);
  curl.setopt(easy, CURLOPT_MAXREDIRS, 20L);
  curl.setopt(easy, CURLOPT_TIMEOUT_MS, (long)req->timeout_ms);
  curl.setopt(easy, CURLOPT_CONNECTTIMEOUT_MS, (long)req->timeout_ms);
  curl.setopt(easy, CURLOPT_WRITEFUNCTION, curl_on_body);
  curl.setopt(easy, CURLOPT_WRITEDATA, req);
  curl.setopt(easy, CURLOPT_HEADERFUNCTION, curl_on_header);
  curl.setopt(easy, CURLOPT_HEADERDATA, req);
  curl.setopt(easy, CURLOPT_NOPROGRESS, 0L);
  curl.setopt(easy, CURLOPT_XFERINFOFUNCTION, curl_on_progress);
  curl.setopt(easy, CURLOPT_XFERINFODATA, req);
  if (http_method_is(req, "HEAD")) {
    curl.setopt(easy, CURLOPT_NOBODY, 1L);
  } else if (!http_method_is(req, "GET")) {
    if (http_sends_body(req)) {
      curl.setopt(easy, CURLOPT_POSTFIELDSIZE_LARGE, (int64_t)req->body_len);
      curl.setopt(easy, CURLOPT_POSTFIELDS, (const char *)req->body);
    }
    curl.setopt(easy, CURLOPT_CUSTOMREQUEST, req->verb);
  }
  int rc = curl.perform(easy);
  int32_t code = HTTP_OK;
  if (rc == CURLE_OK) {
    long status = 0;
    curl.getinfo(easy, CURLINFO_RESPONSE_CODE, &status);
    req->status = (uint32_t)status;
  } else {
    code = curl_error(rc);
  }
  curl.cleanup(easy);
  curl.free_all(list);
  http_session_release(job->session);
  free(job);
  http_complete(req, code);
  return NULL;
}

static void curl_job_free(http_req *req) {
  curl_job *job = (curl_job *)req->platform;
  if (job == NULL) return;
  http_session_release(job->session);
  free(job);
}

MOONBIT_FFI_EXPORT void *moonbow_curl_start(void *session_object, moonbit_bytes_t url,
                                            moonbit_bytes_t verb, moonbit_bytes_t headers,
                                            moonbit_bytes_t body, int32_t timeout_ms,
                                            int32_t max_bytes, int32_t follow) {
  http_req *req;
  void *object = http_req_object(url, verb, headers, body, timeout_ms, max_bytes, follow, &req);
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    req->canceled = 1;
  } else if (session->handle != NULL) {
    // 线程启动前由请求持有，启动后交给线程
    curl_job *job = (curl_job *)http_alloc(sizeof(curl_job));
    job->req = req;
    job->session = session;
    http_session_retain(session);
    req->platform = job;
    req->platform_free = curl_job_free;
  }
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_curl_stream(void *object) {
  http_req *req = http_req_of(object);
  void *stream = http_open_stream(req);
  curl_job *job = (curl_job *)req->platform;
  if (job == NULL) {
    http_complete(req, req->canceled ? HTTP_CANCELED : HTTP_UNAVAILABLE);
    return stream;
  }
  req->platform = NULL;
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_t thread;
  int rc = pthread_create(&thread, &attr, curl_run, job);
  pthread_attr_destroy(&attr);
  if (rc != 0) {
    http_session_release(job->session);
    free(job);
    http_complete(req, HTTP_UNAVAILABLE);
  }
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_curl_cancel(void *object) { http_req_of(object)->canceled = 1; }

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_curl_info(void) {
  char path[4096];
  ssize_t n = readlink("/proc/self/exe", path, sizeof(path) - 1);
  path[n > 0 ? n : 0] = 0;
  char *base = strrchr(path, '/');
  base = base != NULL ? base + 1 : path;
  size_t len = strlen(base);
  if (len > 4 && strcmp(base + len - 4, ".exe") == 0) base[len - 4] = 0;
  struct utsname uts;
  const char *release = uname(&uts) == 0 ? uts.release : "";
  const char *fields[5] = {base, base, "", "Linux", release};
  return http_info_bytes(fields);
}

#else

HTTP_EXPORT_UNAVAILABLE(moonbow_curl)

#endif
