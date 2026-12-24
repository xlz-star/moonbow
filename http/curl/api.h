// http/curl 和 websocket/curl 共用：运行时加载 libcurl 和错误分类。常量取自 curl.h，在各版本
// 之间保持不变。
#ifndef MOONBOW_CURL_API_H
#define MOONBOW_CURL_API_H

#include <dlfcn.h>

#include "../transport.h"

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
  CURLOPT_HTTPPROXYTUNNEL = 61,
  CURLOPT_MAXREDIRS = 68,
  CURLOPT_HTTP_VERSION = 84,
  CURLOPT_NOSIGNAL = 99,
  CURLOPT_CONNECT_ONLY = 141,
  CURLOPT_TIMEOUT_MS = 155,
  CURLOPT_CONNECTTIMEOUT_MS = 156,
  CURLOPT_PROTOCOLS = 181,
  CURLOPT_REDIR_PROTOCOLS = 182,
  CURLINFO_RESPONSE_CODE = 0x200002,
  CURLINFO_ACTIVESOCKET = 0x50002C,
  CURL_HTTP_VERSION_1_1 = 2,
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
  CURLE_AGAIN = 81,
};

static struct {
  int ready;
  int (*global_init)(long);
  CURL *(*init)(void);
  int (*setopt)(CURL *, int, ...);
  int (*perform)(CURL *);
  void (*cleanup)(CURL *);
  int (*getinfo)(CURL *, int, ...);
  int (*send)(CURL *, const void *, size_t, size_t *);
  int (*recv)(CURL *, void *, size_t, size_t *);
  struct curl_slist *(*append)(struct curl_slist *, const char *);
  void (*free_all)(struct curl_slist *);
  CURLSH *(*share_init)(void);
  int (*share_setopt)(CURLSH *, int, ...);
  int (*share_cleanup)(CURLSH *);
} curl;

static pthread_once_t curl_once = PTHREAD_ONCE_INIT;

static void curl_load(void) {
#if defined(__APPLE__)
  // 只有 websocket/curl 在 macOS 上可用，用来在开发机上测试
  void *lib = dlopen("/usr/lib/libcurl.4.dylib", RTLD_NOW | RTLD_LOCAL);
#else
  void *lib = dlopen("libcurl.so.4", RTLD_NOW | RTLD_LOCAL);
  if (lib == NULL) lib = dlopen("libcurl.so", RTLD_NOW | RTLD_LOCAL);
#endif
  if (lib == NULL) return;
  curl.global_init = (int (*)(long))dlsym(lib, "curl_global_init");
  curl.init = (CURL * (*)(void)) dlsym(lib, "curl_easy_init");
  curl.setopt = (int (*)(CURL *, int, ...))dlsym(lib, "curl_easy_setopt");
  curl.perform = (int (*)(CURL *))dlsym(lib, "curl_easy_perform");
  curl.cleanup = (void (*)(CURL *))dlsym(lib, "curl_easy_cleanup");
  curl.getinfo = (int (*)(CURL *, int, ...))dlsym(lib, "curl_easy_getinfo");
  curl.send = (int (*)(CURL *, const void *, size_t, size_t *))dlsym(lib, "curl_easy_send");
  curl.recv = (int (*)(CURL *, void *, size_t, size_t *))dlsym(lib, "curl_easy_recv");
  curl.append =
      (struct curl_slist * (*)(struct curl_slist *, const char *)) dlsym(lib, "curl_slist_append");
  curl.free_all = (void (*)(struct curl_slist *))dlsym(lib, "curl_slist_free_all");
  curl.share_init = (CURLSH * (*)(void)) dlsym(lib, "curl_share_init");
  curl.share_setopt = (int (*)(CURLSH *, int, ...))dlsym(lib, "curl_share_setopt");
  curl.share_cleanup = (int (*)(CURLSH *))dlsym(lib, "curl_share_cleanup");
  curl.ready = curl.global_init && curl.init && curl.setopt && curl.perform && curl.cleanup &&
               curl.getinfo && curl.send && curl.recv && curl.append && curl.free_all && curl.share_init &&
               curl.share_setopt && curl.share_cleanup &&
               curl.global_init(CURL_GLOBAL_ALL) == CURLE_OK;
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

#endif
