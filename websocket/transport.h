// Apple、Android 和 Windows 的 WebSocket 实现共用的 C 部分。连接沿用 `http/transport.h`
// 的请求对象：引用计数、请求头遍历、取消标记、消息流都一样，方法固定是 GET，没有正文。
//
// 送给 MoonBit 的消息（由 transport.mbt 的 `Sink::listen` 在主线程上解码）：
// - 字节 0：握手完成，后面是选中的子协议，没有时为空；
// - 字节 1：一条文字消息；字节 2：一条二进制消息；
// - 字节 3：正常关闭，后面是大端 u16 的关闭码和 UTF-8 的原因。
// 结束码：`http/transport.h` 的 1 到 6，7 不支持，1000 加状态码表示握手被拒绝。正常关闭时
// 先送关闭的消息，再以 0 结束。
//
// 和 http 一样，平台代码在自己的线程上运行，只用纯 C 和系统 API，不碰 MoonBit 对象，不输出
// 任何日志。

#ifndef MOONBOW_WEBSOCKET_TRANSPORT_H
#define MOONBOW_WEBSOCKET_TRANSPORT_H

#include "../http/transport.h"

enum {
  WS_UNSUPPORTED = 7,
  WS_REJECTED = 1000,
};

enum { WS_OPENED = 0, WS_TEXT = 1, WS_BINARY = 2, WS_CLOSED = 3 };

static inline void *ws_conn_object(moonbit_bytes_t url, moonbit_bytes_t headers,
                                   int32_t max_bytes, http_req **out) {
  moonbit_bytes_t body = moonbit_make_bytes(0, 0);
  void *object =
      http_req_object(url, (moonbit_bytes_t) "GET", headers, body, 0, max_bytes, 0, out);
  moonbit_decref(body);
  // 结束时不要按 http 的格式补发响应头
  (*out)->head_sent = 1;
  return object;
}

// 送出一个事件。取消之后不再送出。
static inline void ws_push(http_req *conn, uint8_t tag, const void *data, size_t len) {
  if (conn->canceled) return;
  uint8_t *message = (uint8_t *)http_alloc(len + 1);
  message[0] = tag;
  if (len > 0) memcpy(message + 1, data, len);
  gpui_bg_stream_push(conn->stream, message, len + 1);
  free(message);
}

static inline void ws_push_closed(http_req *conn, uint32_t code, const void *reason, size_t len) {
  http_buf body = {0};
  uint8_t head[2] = {(uint8_t)(code >> 8), (uint8_t)code};
  http_buf_append(&body, head, 2);
  http_buf_append(&body, reason, len);
  ws_push(conn, WS_CLOSED, body.data, body.len);
  http_buf_free(&body);
}

// 不支持本平台的实现：连接都以不支持结束。`prefix` 是各包导出函数的前缀。
#define WS_EXPORT_UNSUPPORTED(prefix)                                                             \
  MOONBIT_FFI_EXPORT void *prefix##_session_new(void) { return http_session_object(NULL, NULL); } \
  MOONBIT_FFI_EXPORT void prefix##_session_close(void *session) { http_session_close(session); }  \
  MOONBIT_FFI_EXPORT void *prefix##_connect(void *session, moonbit_bytes_t url,                   \
                                            moonbit_bytes_t headers, int32_t max_bytes,           \
                                            int32_t ping_ms) {                                    \
    (void)session;                                                                                \
    (void)ping_ms;                                                                                \
    http_req *conn;                                                                               \
    return ws_conn_object(url, headers, max_bytes, &conn);                                        \
  }                                                                                               \
  MOONBIT_FFI_EXPORT void *prefix##_stream(void *object) {                                        \
    http_req *conn = http_req_of(object);                                                         \
    void *stream = http_open_stream(conn);                                                        \
    http_complete(conn, WS_UNSUPPORTED);                                                          \
    return stream;                                                                                \
  }                                                                                               \
  MOONBIT_FFI_EXPORT void prefix##_send(void *object, moonbit_bytes_t data, int32_t text) {       \
    (void)object;                                                                                 \
    (void)data;                                                                                   \
    (void)text;                                                                                   \
  }                                                                                               \
  MOONBIT_FFI_EXPORT int32_t prefix##_buffered(void *object) {                                    \
    (void)object;                                                                                 \
    return 0;                                                                                     \
  }                                                                                               \
  MOONBIT_FFI_EXPORT void prefix##_close(void *object, int32_t code, moonbit_bytes_t reason) {    \
    (void)object;                                                                                 \
    (void)code;                                                                                   \
    (void)reason;                                                                                 \
  }                                                                                               \
  MOONBIT_FFI_EXPORT void prefix##_abort(void *object) { http_req_of(object)->canceled = 1; }

#endif
