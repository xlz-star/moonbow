// Linux：运行时加载 libcurl，只用它建立 TCP、TLS 和代理连接（CONNECT_ONLY），之后在自己的线程
// 上收发原始字节。WebSocket 的握手和帧在主线程上处理（internal/ws_session）。不用 libcurl 的
// curl_ws_*：很多发行版的 libcurl 没有编进它。
//
// 送给 MoonBit 的消息：字节 0 表示已经连上，字节 1 后面是收到的一段字节。结束码见
// `http/transport.h`，0 是对方断开或者按要求发完后断开。
//
// macOS 也能用（系统自带 libcurl），用来在开发机上测试。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if (defined(__linux__) && !defined(__ANDROID__) && !defined(__OHOS__)) || \
    (defined(__APPLE__) && TARGET_OS_OSX)

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>

#include "../../http/curl/api.h"

enum { CURL_WS_CONNECTED = 0, CURL_WS_DATA = 1 };

// 一次最多读这么多字节。
#define CURL_WS_CHUNK (64 * 1024)
// 主线程还没处理的字节超过它就先不读，靠 TCP 的流量控制让对方慢下来。
#define CURL_WS_MAX_UNREAD (4 * 1024 * 1024)
// 要求发完后断开时，对方一直不收也最多等这么久。
#define CURL_WS_DRAIN_MS 2000

// 一帧。整帧排队，所以插到前面的控制帧只会在两帧之间。
typedef struct curl_ws_frame {
  struct curl_ws_frame *next;
  size_t len;
  size_t sent;
  // 还没发的消息字节数，不含帧头，控制帧是 0
  int32_t payload;
  uint8_t data[];
} curl_ws_frame;

// 由 http_lock 保护，`thread_*` 除外
typedef struct {
  curl_ws_frame *head;
  curl_ws_frame *tail;
  int32_t buffered;
  int64_t unread;
  // 发完队列后断开
  int32_t ending;
  // 唤醒线程用的管道；线程结束后是 -1
  int wake[2];
} curl_ws_state;

static void curl_ws_wake_locked(curl_ws_state *state) {
  if (state->wake[1] < 0) return;
  // 管道写满说明已经有唤醒在等着处理
  ssize_t n = write(state->wake[1], "", 1);
  (void)n;
}

static void curl_ws_close_pipe(curl_ws_state *state) {
  http_lock();
  for (int i = 0; i < 2; i++) {
    if (state->wake[i] >= 0) close(state->wake[i]);
    state->wake[i] = -1;
  }
  http_unlock();
}

static void curl_ws_free(http_req *conn) {
  curl_ws_state *state = (curl_ws_state *)conn->platform;
  curl_ws_frame *frame = state->head;
  while (frame != NULL) {
    curl_ws_frame *next = frame->next;
    free(frame);
    frame = next;
  }
  free(state);
}

static int curl_ws_open_pipe(int wake[2]) {
  if (pipe(wake) != 0) {
    wake[0] = wake[1] = -1;
    return 0;
  }
  for (int i = 0; i < 2; i++) {
    fcntl(wake[i], F_SETFD, FD_CLOEXEC);
    fcntl(wake[i], F_SETFL, O_NONBLOCK);
  }
  return 1;
}

// 发送排队的帧，直到发完或者要等套接字可写（`*blocked`）。
static int curl_ws_flush(CURL *easy, curl_ws_state *state, int *blocked) {
  *blocked = 0;
  for (;;) {
    http_lock();
    curl_ws_frame *frame = state->head;
    http_unlock();
    if (frame == NULL) return CURLE_OK;
    size_t n = 0;
    int rc = curl.send(easy, frame->data + frame->sent, frame->len - frame->sent, &n);
    if (rc == CURLE_AGAIN) {
      *blocked = 1;
      return CURLE_OK;
    }
    if (rc != CURLE_OK) return rc;
    http_lock();
    frame->sent += n;
    // 大消息边发边扣，关闭时才看得出还有进展
    int32_t part = n < (size_t)frame->payload ? (int32_t)n : frame->payload;
    frame->payload -= part;
    state->buffered -= part;
    if (frame->sent == frame->len) {
      state->head = frame->next;
      if (state->head == NULL) state->tail = NULL;
    } else {
      frame = NULL;
    }
    http_unlock();
    free(frame);
  }
}

static int32_t curl_ws_talk(http_req *conn, CURL *easy, uint8_t *chunk) {
  curl_ws_state *state = (curl_ws_state *)conn->platform;
  // CURLINFO_ACTIVESOCKET 从 7.45 起提供
  int sock = -1;
  if (curl.getinfo(easy, CURLINFO_ACTIVESOCKET, &sock) != CURLE_OK || sock < 0) {
    return WS_UNSUPPORTED;
  }
  ws_push(conn, CURL_WS_CONNECTED, NULL, 0);
  int drained_ms = 0;
  while (!conn->canceled) {
    int blocked;
    if (curl_ws_flush(easy, state, &blocked) != CURLE_OK) return HTTP_UNAVAILABLE;
    http_lock();
    int ending = state->ending;
    int idle = state->head == NULL;
    int readable = state->unread < CURL_WS_MAX_UNREAD;
    http_unlock();
    if (ending && (idle || drained_ms >= CURL_WS_DRAIN_MS)) return HTTP_OK;
    // TLS 层里可能还有解开的数据，套接字不会再变成可读，所以要一直读到 AGAIN 再等待
    size_t len = 0;
    int more = 0;
    if (readable && !ending) {
      for (;;) {
        size_t n = 0;
        int rc = curl.recv(easy, chunk + len, CURL_WS_CHUNK - len, &n);
        if (rc == CURLE_AGAIN) break;
        if (rc != CURLE_OK || n == 0) {
          // 先交出已经读到的，对方的关闭帧常常和断开一起到
          ws_push(conn, CURL_WS_DATA, chunk, len);
          return rc == CURLE_OK ? HTTP_OK : HTTP_UNAVAILABLE;
        }
        len += n;
        if (len == CURL_WS_CHUNK) {
          more = 1;
          break;
        }
      }
    }
    if (len > 0) {
      http_lock();
      state->unread += (int64_t)len;
      http_unlock();
      ws_push(conn, CURL_WS_DATA, chunk, len);
    }
    struct pollfd fds[2] = {
        {sock, (short)((readable && !ending ? POLLIN : 0) | (blocked ? POLLOUT : 0)), 0},
        {state->wake[0], POLLIN, 0},
    };
    int ready = poll(fds, 2, more ? 0 : ending ? 100 : -1);
    if (ready < 0 && errno != EINTR) return HTTP_UNAVAILABLE;
    if (ending && ready == 0) drained_ms += 100;
    if (fds[1].revents != 0) {
      uint8_t bytes[64];
      while (read(state->wake[0], bytes, sizeof(bytes)) > 0) {
      }
    }
  }
  return HTTP_CANCELED;
}

static void *curl_ws_run(void *arg) {
  http_req *conn = (http_req *)arg;
  int32_t code = HTTP_UNAVAILABLE;
  CURL *easy = curl.init();
  uint8_t *chunk = (uint8_t *)http_alloc(CURL_WS_CHUNK);
  if (easy != NULL) {
    curl.setopt(easy, CURLOPT_URL, conn->url);
    curl.setopt(easy, CURLOPT_CONNECT_ONLY, 1L);
    // WebSocket 的握手只有 HTTP/1.1 的形式，TLS 协商时不能选中 h2
    curl.setopt(easy, CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
    // 经过 HTTP 代理时一律用 CONNECT 打通，普通的 http 代理不会转发升级请求
    curl.setopt(easy, CURLOPT_HTTPPROXYTUNNEL, 1L);
    curl.setopt(easy, CURLOPT_NOSIGNAL, 1L);
    curl.setopt(easy, CURLOPT_PROTOCOLS, (long)(CURLPROTO_HTTP | CURLPROTO_HTTPS));
    curl.setopt(easy, CURLOPT_NOPROGRESS, 0L);
    curl.setopt(easy, CURLOPT_XFERINFOFUNCTION, curl_on_progress);
    curl.setopt(easy, CURLOPT_XFERINFODATA, conn);
    int rc = curl.perform(easy);
    code = rc == CURLE_OK ? curl_ws_talk(conn, easy, chunk) : curl_error(rc);
    curl.cleanup(easy);
  }
  free(chunk);
  curl_ws_close_pipe((curl_ws_state *)conn->platform);
  http_complete(conn, code);
  return NULL;
}

// 能用 libcurl 建立连接。
MOONBIT_FFI_EXPORT int32_t moonbow_ws_curl_available(void) {
  pthread_once(&curl_once, curl_load);
  return curl.ready;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_curl_connect(moonbit_bytes_t url) {
  http_req *conn;
  moonbit_bytes_t headers = moonbit_make_bytes(0, 0);
  void *object = ws_conn_object(url, headers, 0, &conn);
  moonbit_decref(headers);
  curl_ws_state *state = (curl_ws_state *)http_alloc(sizeof(curl_ws_state));
  state->wake[0] = state->wake[1] = -1;
  conn->platform = state;
  conn->platform_free = curl_ws_free;
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_curl_stream(void *object) {
  http_req *conn = http_req_of(object);
  curl_ws_state *state = (curl_ws_state *)conn->platform;
  void *stream = http_open_stream(conn);
  if (!moonbow_ws_curl_available()) {
    http_complete(conn, WS_UNSUPPORTED);
    return stream;
  }
  int started = 0;
  if (curl_ws_open_pipe(state->wake)) {
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t thread;
    started = pthread_create(&thread, &attr, curl_ws_run, conn) == 0;
    pthread_attr_destroy(&attr);
  }
  if (!started) {
    curl_ws_close_pipe(state);
    http_complete(conn, HTTP_UNAVAILABLE);
  }
  return stream;
}

// 排队发送一帧。`urgent` 的帧插到所有还没开始发的帧前面。
MOONBIT_FFI_EXPORT void moonbow_ws_curl_send(void *object, moonbit_bytes_t data, int32_t payload,
                                             int32_t urgent) {
  curl_ws_state *state = (curl_ws_state *)http_req_of(object)->platform;
  size_t len = (size_t)Moonbit_array_length(data);
  curl_ws_frame *frame = (curl_ws_frame *)http_alloc(sizeof(curl_ws_frame) + len);
  frame->len = len;
  frame->payload = payload;
  memcpy(frame->data, data, len);
  http_lock();
  state->buffered += payload;
  if (state->head == NULL) {
    state->head = state->tail = frame;
  } else if (urgent) {
    // 队首可能正在发送，插在它后面
    frame->next = state->head->next;
    state->head->next = frame;
    if (frame->next == NULL) state->tail = frame;
  } else {
    state->tail->next = frame;
    state->tail = frame;
  }
  curl_ws_wake_locked(state);
  http_unlock();
}

MOONBIT_FFI_EXPORT int32_t moonbow_ws_curl_buffered(void *object) {
  curl_ws_state *state = (curl_ws_state *)http_req_of(object)->platform;
  http_lock();
  int32_t buffered = state->buffered;
  http_unlock();
  return buffered;
}

// 主线程处理完了 `len` 个收到的字节。
MOONBIT_FFI_EXPORT void moonbow_ws_curl_consumed(void *object, int32_t len) {
  curl_ws_state *state = (curl_ws_state *)http_req_of(object)->platform;
  http_lock();
  int paused = state->unread >= CURL_WS_MAX_UNREAD;
  state->unread -= len;
  if (paused && state->unread < CURL_WS_MAX_UNREAD) curl_ws_wake_locked(state);
  http_unlock();
}

// 发完排队的帧后断开。
MOONBIT_FFI_EXPORT void moonbow_ws_curl_end(void *object) {
  curl_ws_state *state = (curl_ws_state *)http_req_of(object)->platform;
  http_lock();
  state->ending = 1;
  curl_ws_wake_locked(state);
  http_unlock();
}

MOONBIT_FFI_EXPORT void moonbow_ws_curl_abort(void *object) {
  http_req *conn = http_req_of(object);
  http_lock();
  conn->canceled = 1;
  curl_ws_wake_locked((curl_ws_state *)conn->platform);
  http_unlock();
}

#else

MOONBIT_FFI_EXPORT int32_t moonbow_ws_curl_available(void) { return 0; }

MOONBIT_FFI_EXPORT void *moonbow_ws_curl_connect(moonbit_bytes_t url) {
  http_req *conn;
  moonbit_bytes_t headers = moonbit_make_bytes(0, 0);
  void *object = ws_conn_object(url, headers, 0, &conn);
  moonbit_decref(headers);
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_curl_stream(void *object) {
  http_req *conn = http_req_of(object);
  void *stream = http_open_stream(conn);
  http_complete(conn, WS_UNSUPPORTED);
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_ws_curl_send(void *object, moonbit_bytes_t data, int32_t payload,
                                             int32_t urgent) {
  (void)object;
  (void)data;
  (void)payload;
  (void)urgent;
}

MOONBIT_FFI_EXPORT int32_t moonbow_ws_curl_buffered(void *object) {
  (void)object;
  return 0;
}

MOONBIT_FFI_EXPORT void moonbow_ws_curl_consumed(void *object, int32_t len) {
  (void)object;
  (void)len;
}

MOONBIT_FFI_EXPORT void moonbow_ws_curl_end(void *object) { (void)object; }

MOONBIT_FFI_EXPORT void moonbow_ws_curl_abort(void *object) { http_req_of(object)->canceled = 1; }

#endif
