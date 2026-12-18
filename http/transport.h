// 各平台 HTTP 实现（http/cupertino、http/okhttp、http/rcp、http/winhttp、
// http/curl）共用的 C 部分：请求的生命周期、请求头遍历、把响应按统一格式推进
// `@background.Stream`（由 transport.mbt 的 `Sink::listen` 在主线程上解码）。
//
// 消息：
// - 状态码和响应头：字节 0，大端 u32 状态码，u32 条数，每条是 u32 长度加名字、
//   u32 长度加值；
// - 一段正文：字节 1，后面是正文。
// 结束码：0 成功，1 请求不合法，2 超时，3 不可用，4 TLS，5 正文过大，6 取消。
//
// 平台代码在自己的线程上运行，只用纯 C 和系统 API，不碰 MoonBit 对象；不输出
// 任何日志。

#ifndef MOONBOW_HTTP_TRANSPORT_H
#define MOONBOW_HTTP_TRANSPORT_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "moonbit.h"
#include "../background/background.h"

#ifdef _WIN32
#include <windows.h>
#else
#include <pthread.h>
#endif

enum {
  HTTP_OK = 0,
  HTTP_INVALID = 1,
  HTTP_TIMEOUT = 2,
  HTTP_UNAVAILABLE = 3,
  HTTP_TLS = 4,
  HTTP_TOO_LARGE = 5,
  HTTP_CANCELED = 6,
};

typedef struct {
  uint8_t *data;
  size_t len;
  size_t cap;
} http_buf;

static inline void *http_alloc(size_t size) {
  void *p = calloc(1, size == 0 ? 1 : size);
  if (p == NULL) abort();
  return p;
}

static inline void http_buf_append(http_buf *b, const void *data, size_t len) {
  if (len == 0) return;
  if (b->len + len > b->cap) {
    size_t cap = b->cap == 0 ? 256 : b->cap;
    while (cap < b->len + len) cap *= 2;
    uint8_t *grown = (uint8_t *)realloc(b->data, cap);
    if (grown == NULL) abort();
    b->data = grown;
    b->cap = cap;
  }
  memcpy(b->data + b->len, data, len);
  b->len += len;
}

static inline void http_buf_u32(http_buf *b, uint32_t v) {
  uint8_t bytes[4] = {(uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8), (uint8_t)v};
  http_buf_append(b, bytes, 4);
}

static inline void http_buf_free(http_buf *b) {
  free(b->data);
  b->data = NULL;
  b->len = b->cap = 0;
}

// 进程内所有请求共用一把锁，只保护引用计数和平台句柄的交接，持有时间很短。
#ifdef _WIN32
static SRWLOCK http_mutex = SRWLOCK_INIT;
static inline void http_lock(void) { AcquireSRWLockExclusive(&http_mutex); }
static inline void http_unlock(void) { ReleaseSRWLockExclusive(&http_mutex); }
#else
static pthread_mutex_t http_mutex = PTHREAD_MUTEX_INITIALIZER;
static inline void http_lock(void) { pthread_mutex_lock(&http_mutex); }
static inline void http_unlock(void) { pthread_mutex_unlock(&http_mutex); }
#endif

typedef struct http_req http_req;

struct http_req {
  // MoonBit 句柄一份，平台执行一份；都放掉后释放
  int32_t refs;
  // 由主线程设置，平台线程读
  volatile int32_t canceled;
  volatile int32_t too_large;
  int32_t head_sent;
  gpui_bg_stream *stream;
  char *url;
  char *verb;
  // `名字\0值\0` 依次排列
  char *headers;
  size_t headers_len;
  uint8_t *body;
  size_t body_len;
  int32_t timeout_ms;
  int32_t max_bytes;
  int32_t follow;
  uint64_t received;
  // 收集中的响应头
  uint32_t status;
  uint32_t header_count;
  http_buf header_data;
  // 平台数据和释放它的函数
  void *platform;
  void (*platform_free)(http_req *req);
};

static inline void http_retain(http_req *req) {
  http_lock();
  req->refs += 1;
  http_unlock();
}

static inline void http_release(http_req *req) {
  http_lock();
  int32_t last = --req->refs == 0;
  http_unlock();
  if (!last) return;
  if (req->platform_free != NULL) req->platform_free(req);
  free(req->url);
  free(req->verb);
  free(req->headers);
  free(req->body);
  http_buf_free(&req->header_data);
  free(req);
}

static inline char *http_copy_text(moonbit_bytes_t text) {
  size_t len = strlen((const char *)text);
  char *copy = (char *)http_alloc(len + 1);
  memcpy(copy, text, len);
  return copy;
}

static inline void http_req_finalize(void *payload) { http_release(*(http_req **)payload); }

// 从 MoonBit 的参数建立请求，返回给 MoonBit 的句柄（持有一份引用）。
static inline void *http_req_object(moonbit_bytes_t url, moonbit_bytes_t verb,
                                    moonbit_bytes_t headers, moonbit_bytes_t body,
                                    int32_t timeout_ms, int32_t max_bytes, int32_t follow,
                                    http_req **out) {
  http_req **payload =
      (http_req **)moonbit_make_external_object(http_req_finalize, sizeof(http_req *));
  http_req *req = (http_req *)http_alloc(sizeof(http_req));
  req->refs = 1;
  req->url = http_copy_text(url);
  req->verb = http_copy_text(verb);
  req->headers_len = (size_t)Moonbit_array_length(headers);
  req->headers = (char *)http_alloc(req->headers_len);
  memcpy(req->headers, headers, req->headers_len);
  req->body_len = (size_t)Moonbit_array_length(body);
  req->body = (uint8_t *)http_alloc(req->body_len);
  memcpy(req->body, body, req->body_len);
  req->timeout_ms = timeout_ms;
  req->max_bytes = max_bytes;
  req->follow = follow;
  *payload = req;
  *out = req;
  return payload;
}

static inline http_req *http_req_of(void *object) { return *(http_req **)object; }

// 建立消息流，交给 MoonBit；平台执行持有一份引用，由 `http_complete` 放掉。
// 消息流对象必须在平台开始执行之前交给 MoonBit，请求可能立刻结束。
static inline void *http_open_stream(http_req *req) {
  req->stream = gpui_bg_stream_create();
  void *stream = gpui_bg_stream_object(req->stream);
  http_retain(req);
  return stream;
}

// 依次取出请求头 `名字\0值\0`，没有了返回 0。
static inline int http_next_header(http_req *req, size_t *at, const char **name,
                                   const char **value) {
  if (*at >= req->headers_len) return 0;
  *name = req->headers + *at;
  *at += strlen(*name) + 1;
  *value = req->headers + *at;
  *at += strlen(*value) + 1;
  return 1;
}

static inline int http_name_equal(const char *a, size_t a_len, const char *b) {
  size_t i = 0;
  for (; i < a_len && b[i]; i++) {
    char x = a[i], y = b[i];
    if (x >= 'A' && x <= 'Z') x = (char)(x + 32);
    if (y >= 'A' && y <= 'Z') y = (char)(y + 32);
    if (x != y) return 0;
  }
  return i == a_len && b[i] == 0;
}

static inline int http_has_header(http_req *req, const char *wanted) {
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(req, &at, &name, &value)) {
    if (http_name_equal(name, strlen(name), wanted)) return 1;
  }
  return 0;
}

static inline int http_method_is(http_req *req, const char *verb) {
  return strcmp(req->verb, verb) == 0;
}

// POST、PUT、PATCH 即使正文为空也发送 0 字节正文；其他方法只在有正文时发送。
static inline int http_sends_body(http_req *req) {
  return req->body_len > 0 || http_method_is(req, "POST") || http_method_is(req, "PUT") ||
         http_method_is(req, "PATCH");
}

// 收集一条响应头，`http_push_head` 时一起送出。
static inline void http_add_header(http_req *req, const char *name, size_t name_len,
                                   const char *value, size_t value_len) {
  http_buf_u32(&req->header_data, (uint32_t)name_len);
  http_buf_append(&req->header_data, name, name_len);
  http_buf_u32(&req->header_data, (uint32_t)value_len);
  http_buf_append(&req->header_data, value, value_len);
  req->header_count += 1;
}

// 丢掉收集到的响应头（新的响应开始了，例如跟随重定向）。
static inline void http_clear_headers(http_req *req) {
  req->header_data.len = 0;
  req->header_count = 0;
}

// 送出状态码 `req->status` 和收集到的响应头。
static inline void http_push_head(http_req *req) {
  http_buf message = {0};
  uint8_t tag = 0;
  http_buf_append(&message, &tag, 1);
  http_buf_u32(&message, req->status);
  http_buf_u32(&message, req->header_count);
  http_buf_append(&message, req->header_data.data, req->header_data.len);
  gpui_bg_stream_push(req->stream, message.data, message.len);
  http_buf_free(&message);
  req->head_sent = 1;
}

// 送出一段正文。累计超过上限时不送出、返回 0，平台代码应当中止传输。
static inline int http_push_body(http_req *req, const void *data, size_t len) {
  if (req->too_large || req->canceled) return 0;
  if (len == 0) return 1;
  if (req->received + len > (uint64_t)req->max_bytes) {
    req->too_large = 1;
    return 0;
  }
  req->received += len;
  uint8_t *message = (uint8_t *)http_alloc(len + 1);
  message[0] = 1;
  memcpy(message + 1, data, len);
  gpui_bg_stream_push(req->stream, message, len + 1);
  free(message);
  return 1;
}

// 请求结束：成功时补发还没送出的响应头，结束消息流，放掉平台执行的引用。
static inline void http_complete(http_req *req, int32_t code) {
  if (req->canceled) {
    code = HTTP_CANCELED;
  } else if (req->too_large) {
    code = HTTP_TOO_LARGE;
  }
  if (code == HTTP_OK && !req->head_sent) http_push_head(req);
  gpui_bg_stream_finish(req->stream, code);
  http_release(req);
}

static inline moonbit_bytes_t http_bytes(const void *data, size_t len) {
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)len);
  if (len > 0) memcpy(bytes, data, len);
  return bytes;
}

// 应用和系统信息：显示名、标识、版本、系统名、系统版本，依次用 NUL 分隔
// （`@http.AppInfo::decode`）。
static inline moonbit_bytes_t http_info_bytes(const char *fields[5]) {
  http_buf b = {0};
  for (int i = 0; i < 5; i++) {
    if (i > 0) http_buf_append(&b, "", 1);
    const char *field = fields[i] == NULL ? "" : fields[i];
    http_buf_append(&b, field, strlen(field));
  }
  moonbit_bytes_t bytes = http_bytes(b.data, b.len);
  http_buf_free(&b);
  return bytes;
}

// 引用计数的会话（连接池）。`handle` 由平台代码管理，最后一份引用放掉时
// 调用 `destroy`。客户端关闭时放掉 MoonBit 那一份，进行中的请求各持一份。
typedef struct http_session {
  int32_t refs;
  int32_t closed;
  void *handle;
  void (*destroy)(struct http_session *session);
} http_session;

static inline void http_session_retain(http_session *session) {
  http_lock();
  session->refs += 1;
  http_unlock();
}

static inline void http_session_release(http_session *session) {
  http_lock();
  int32_t last = --session->refs == 0;
  http_unlock();
  if (!last) return;
  if (session->destroy != NULL) session->destroy(session);
  free(session);
}

static inline void http_session_finalize(void *payload) {
  http_session **slot = (http_session **)payload;
  if (*slot != NULL) http_session_release(*slot);
}

static inline void *http_session_object(void *handle, void (*destroy)(http_session *)) {
  http_session **payload =
      (http_session **)moonbit_make_external_object(http_session_finalize, sizeof(http_session *));
  http_session *session = (http_session *)http_alloc(sizeof(http_session));
  session->refs = 1;
  session->handle = handle;
  session->destroy = destroy;
  *payload = session;
  return payload;
}

// 客户端关闭：放掉 MoonBit 持有的引用，句柄对象随后被回收时不再重复释放。
static inline void http_session_close(void *object) {
  http_session **slot = (http_session **)object;
  http_session *session = *slot;
  if (session == NULL) return;
  *slot = NULL;
  session->closed = 1;
  http_session_release(session);
}

// 客户端关闭之后是 NULL。
static inline http_session *http_session_of(void *object) { return *(http_session **)object; }

// 不支持本平台的实现：请求都以不可用结束。`prefix` 是各包导出函数的前缀。
#define HTTP_EXPORT_UNAVAILABLE(prefix)                                                       \
  MOONBIT_FFI_EXPORT void *prefix##_session_new(void) { return http_session_object(NULL, NULL); } \
  MOONBIT_FFI_EXPORT void prefix##_session_close(void *session) { http_session_close(session); } \
  MOONBIT_FFI_EXPORT void *prefix##_start(void *session, moonbit_bytes_t url,                  \
                                          moonbit_bytes_t verb, moonbit_bytes_t headers,       \
                                          moonbit_bytes_t body, int32_t timeout_ms,            \
                                          int32_t max_bytes, int32_t follow) {                 \
    (void)session;                                                                             \
    http_req *req;                                                                             \
    return http_req_object(url, verb, headers, body, timeout_ms, max_bytes, follow, &req);     \
  }                                                                                            \
  MOONBIT_FFI_EXPORT void *prefix##_stream(void *object) {                                     \
    http_req *req = http_req_of(object);                                                       \
    void *stream = http_open_stream(req);                                                      \
    http_complete(req, HTTP_UNAVAILABLE);                                                      \
    return stream;                                                                             \
  }                                                                                            \
  MOONBIT_FFI_EXPORT void prefix##_cancel(void *object) { http_req_of(object)->canceled = 1; } \
  MOONBIT_FFI_EXPORT moonbit_bytes_t prefix##_info(void) {                                    \
    const char *fields[5] = {"", "", "", "", ""};                                              \
    return http_info_bytes(fields);                                                            \
  }

#endif
