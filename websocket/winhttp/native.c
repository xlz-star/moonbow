// Windows：WinHTTP 的 WebSocket 接口（Windows 8 起）。每个客户端一个 WinHTTP 会话，每条连接两个
// 线程：读线程负责握手和接收，写线程依次发送排队的消息，都用同步接口。断开时关掉句柄，进行中的
// 调用随即失败。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(_WIN32)

#include <process.h>

#include "../../http/winhttp/session.h"

// 对方已经关闭后，最多等写线程这么久发完手头的消息。
#define WS_DRAIN_MS 2000

typedef struct ws_item {
  struct ws_item *next;
  // 关闭帧时是关闭码，否则是 0
  USHORT close_code;
  int32_t text;
  DWORD len;
  uint8_t data[];
} ws_item;

typedef struct {
  http_session *session;
  int32_t ping_ms;
  // 以下由 http_lock 保护
  HINTERNET request;
  HINTERNET socket;
  ws_item *head;
  ws_item *tail;
  int32_t buffered;
  // 写线程应当退出
  int32_t stopping;
  // 写线程已经发出关闭帧
  int32_t close_sent;
  CONDITION_VARIABLE changed;
} ws_state;

MOONBIT_FFI_EXPORT void *moonbow_ws_winhttp_session_new(void) { return winhttp_session_object(); }

MOONBIT_FFI_EXPORT void moonbow_ws_winhttp_session_close(void *session) {
  http_session_close(session);
}

// 关掉两个句柄：其他线程上正在进行的同步调用随即失败。各只关一次。
static void ws_close_handles(ws_state *state) {
  http_lock();
  HINTERNET request = state->request;
  HINTERNET socket = state->socket;
  state->request = NULL;
  state->socket = NULL;
  http_unlock();
  if (socket != NULL) WinHttpCloseHandle(socket);
  if (request != NULL) WinHttpCloseHandle(request);
}

static void ws_free(http_req *conn) {
  ws_state *state = (ws_state *)conn->platform;
  ws_item *item = state->head;
  while (item != NULL) {
    ws_item *next = item->next;
    free(item);
    item = next;
  }
  http_session_release(state->session);
  free(state);
}

// 依次发送排队的消息，发出关闭帧或者出错后退出。出错时接收也会失败，由读线程收尾。
static unsigned __stdcall ws_write(void *arg) {
  ws_state *state = (ws_state *)arg;
  for (;;) {
    http_lock();
    while (state->head == NULL && !state->stopping) {
      SleepConditionVariableSRW(&state->changed, &http_mutex, INFINITE, 0);
    }
    ws_item *item = state->stopping ? NULL : state->head;
    HINTERNET socket = state->socket;
    http_unlock();
    if (item == NULL || socket == NULL) return 0;
    DWORD error;
    if (item->close_code != 0) {
      error = WinHttpWebSocketShutdown(socket, item->close_code, item->len > 0 ? item->data : NULL,
                                       item->len);
    } else {
      error = WinHttpWebSocketSend(socket,
                                   item->text ? WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE
                                              : WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE,
                                   item->len > 0 ? item->data : NULL, item->len);
    }
    http_lock();
    state->head = item->next;
    if (state->head == NULL) state->tail = NULL;
    int closed = item->close_code != 0;
    if (closed) {
      state->close_sent = error == NO_ERROR;
    } else {
      state->buffered -= (int32_t)item->len;
    }
    http_unlock();
    free(item);
    if (closed || error != NO_ERROR) return 0;
  }
}

static int32_t ws_send_request(http_req *conn, HINTERNET request) {
  ws_state *state = (ws_state *)conn->platform;
  DWORD disabled = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_REDIRECTS;
  WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled));
  DWORD logon = WINHTTP_AUTOLOGON_SECURITY_LEVEL_HIGH;
  WinHttpSetOption(request, WINHTTP_OPTION_AUTOLOGON_POLICY, &logon, sizeof(logon));
  // 0 表示不限：连接时限由 MoonBit 一侧计算，连上之后可以一直没有消息
  WinHttpSetTimeouts(request, 0, 0, 0, 0);
  // Windows 8 之前没有这个选项
  if (!WinHttpSetOption(request, WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET, NULL, 0)) {
    return WS_UNSUPPORTED;
  }
  http_buf text = {0};
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(conn, &at, &name, &value)) {
    http_buf_append(&text, name, strlen(name));
    http_buf_append(&text, ": ", 2);
    http_buf_append(&text, value, strlen(value));
    http_buf_append(&text, "\r\n", 2);
  }
  BOOL ok = TRUE;
  if (text.len > 0) {
    wchar_t *extra = winhttp_wide((const char *)text.data, text.len);
    ok = WinHttpAddRequestHeaders(request, extra, (DWORD)-1L, WINHTTP_ADDREQ_FLAG_ADD);
    free(extra);
  }
  http_buf_free(&text);
  if (!ok ||
      !WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0,
                          0) ||
      !WinHttpReceiveResponse(request, NULL)) {
    return winhttp_error(GetLastError());
  }
  DWORD status = 0, size = sizeof(status);
  if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                           WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX)) {
    return winhttp_error(GetLastError());
  }
  if (status != 101) return WS_REJECTED + (int32_t)status;
  HINTERNET socket = WinHttpWebSocketCompleteUpgrade(request, 0);
  if (socket == NULL) return HTTP_UNAVAILABLE;
  if (state->ping_ms > 0) {
    // 系统按间隔发不要求回应的 PONG，只有网络断开、得不到 TCP 确认时才会断开。最小间隔是 15 秒
    DWORD interval = state->ping_ms < 15000 ? 15000 : (DWORD)state->ping_ms;
    WinHttpSetOption(socket, WINHTTP_OPTION_WEB_SOCKET_KEEPALIVE_INTERVAL, &interval,
                     sizeof(interval));
  }
  http_lock();
  // 握手期间已经断开时，句柄没有交出去，要在这里关掉
  int canceled = conn->canceled;
  if (!canceled) state->socket = socket;
  http_unlock();
  if (canceled) {
    WinHttpCloseHandle(socket);
    return HTTP_CANCELED;
  }
  return HTTP_OK;
}

static void ws_push_opened(http_req *conn, HINTERNET request) {
  wchar_t wide[256];
  char text[768];
  DWORD size = sizeof(wide);
  int len = 0;
  if (WinHttpQueryHeaders(request, WINHTTP_QUERY_CUSTOM, L"Sec-WebSocket-Protocol", wide, &size,
                          WINHTTP_NO_HEADER_INDEX)) {
    len = WideCharToMultiByte(CP_UTF8, 0, wide, (int)(size / sizeof(wchar_t)), text, sizeof(text),
                              NULL, NULL);
  }
  ws_push(conn, WS_OPENED, text, (size_t)len);
}

// 收消息直到对方关闭或出错。对方关闭时返回 HTTP_OK，关闭码在 `*code`。
static int32_t ws_receive(http_req *conn, HINTERNET socket, USHORT *code) {
  http_buf message = {0};
  uint8_t *chunk = (uint8_t *)http_alloc(65536);
  int32_t result = HTTP_UNAVAILABLE;
  while (!conn->canceled) {
    DWORD read = 0;
    WINHTTP_WEB_SOCKET_BUFFER_TYPE type;
    if (WinHttpWebSocketReceive(socket, chunk, 65536, &read, &type) != NO_ERROR) break;
    if (type == WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE) {
      uint8_t reason[WINHTTP_WEB_SOCKET_MAX_CLOSE_REASON_LENGTH];
      DWORD len = 0;
      *code = WINHTTP_WEB_SOCKET_EMPTY_CLOSE_STATUS;
      if (WinHttpWebSocketQueryCloseStatus(socket, code, reason, sizeof(reason), &len) !=
          NO_ERROR) {
        len = 0;
      }
      ws_push_closed(conn, *code, reason, len);
      result = HTTP_OK;
      break;
    }
    if (message.len + read > (size_t)conn->max_bytes) {
      result = HTTP_TOO_LARGE;
      break;
    }
    http_buf_append(&message, chunk, read);
    if (type == WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE ||
        type == WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE) {
      ws_push(conn, type == WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE ? WS_TEXT : WS_BINARY,
              message.data, message.len);
      message.len = 0;
    }
  }
  free(chunk);
  http_buf_free(&message);
  return result;
}

static int32_t ws_talk(http_req *conn, HINTERNET request) {
  ws_state *state = (ws_state *)conn->platform;
  int32_t result = ws_send_request(conn, request);
  if (result != HTTP_OK) return result;
  http_lock();
  HINTERNET socket = state->socket;
  http_unlock();
  if (socket == NULL) return HTTP_CANCELED;
  HANDLE writer = (HANDLE)_beginthreadex(NULL, 0, ws_write, state, 0, NULL);
  if (writer == NULL) return HTTP_UNAVAILABLE;
  ws_push_opened(conn, request);
  USHORT code = 0;
  result = ws_receive(conn, socket, &code);
  http_lock();
  state->stopping = 1;
  http_unlock();
  WakeAllConditionVariable(&state->changed);
  // 写线程可能正卡在对方不收的消息上。正常关闭时等一会儿，其他情况直接关掉句柄让它返回
  if (result != HTTP_OK || WaitForSingleObject(writer, WS_DRAIN_MS) != WAIT_OBJECT_0) {
    ws_close_handles(state);
    WaitForSingleObject(writer, INFINITE);
  } else if (!state->close_sent) {
    // 对方先关闭：回应同样的码，没有码时按正常关闭回应
    WinHttpWebSocketClose(socket,
                          code == WINHTTP_WEB_SOCKET_EMPTY_CLOSE_STATUS
                              ? WINHTTP_WEB_SOCKET_SUCCESS_CLOSE_STATUS
                              : code,
                          NULL, 0);
  }
  CloseHandle(writer);
  return result;
}

static unsigned __stdcall ws_run(void *arg) {
  http_req *conn = (http_req *)arg;
  ws_state *state = (ws_state *)conn->platform;
  int32_t code = HTTP_UNAVAILABLE;
  HINTERNET connect = NULL;
  wchar_t *url = winhttp_wide(conn->url, strlen(conn->url));
  wchar_t *host = NULL;
  URL_COMPONENTS parts;
  memset(&parts, 0, sizeof(parts));
  parts.dwStructSize = sizeof(parts);
  parts.dwSchemeLength = parts.dwHostNameLength = (DWORD)-1;
  parts.dwUrlPathLength = parts.dwExtraInfoLength = (DWORD)-1;
  if (state->session->handle == NULL) goto done;
  if (!WinHttpCrackUrl(url, 0, 0, &parts)) {
    code = HTTP_INVALID;
    goto done;
  }
  host = (wchar_t *)http_alloc(((size_t)parts.dwHostNameLength + 1) * sizeof(wchar_t));
  memcpy(host, parts.lpszHostName, parts.dwHostNameLength * sizeof(wchar_t));
  connect = WinHttpConnect((HINTERNET)state->session->handle, host, parts.nPort, 0);
  if (connect == NULL) goto done;
  HINTERNET request = WinHttpOpenRequest(
      connect, L"GET", parts.dwUrlPathLength > 0 ? parts.lpszUrlPath : L"/", NULL,
      WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
      parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
  if (request == NULL) goto done;
  http_lock();
  state->request = request;
  http_unlock();
  // 句柄交出去之前就取消了，取消时没有东西可关
  if (!conn->canceled) code = ws_talk(conn, request);
done:
  ws_close_handles(state);
  if (connect != NULL) WinHttpCloseHandle(connect);
  free(host);
  free(url);
  http_complete(conn, code);
  return 0;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_winhttp_connect(void *session_object, moonbit_bytes_t url,
                                                    moonbit_bytes_t headers, int32_t max_bytes,
                                                    int32_t ping_ms) {
  http_req *conn;
  void *object = ws_conn_object(url, headers, max_bytes, &conn);
  // WinHttpCrackUrl 只认 http 和 https
  size_t len = strlen(conn->url);
  char *http = (char *)http_alloc(len + 3);
  memcpy(http, "http", 4);
  memcpy(http + 4, conn->url + 2, len - 2);
  free(conn->url);
  conn->url = http;
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    conn->canceled = 1;
    return object;
  }
  ws_state *state = (ws_state *)http_alloc(sizeof(ws_state));
  state->session = session;
  state->ping_ms = ping_ms;
  InitializeConditionVariable(&state->changed);
  http_session_retain(session);
  conn->platform = state;
  conn->platform_free = ws_free;
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_winhttp_stream(void *object) {
  http_req *conn = http_req_of(object);
  void *stream = http_open_stream(conn);
  if (conn->platform == NULL) {
    http_complete(conn, HTTP_CANCELED);
    return stream;
  }
  uintptr_t thread = _beginthreadex(NULL, 0, ws_run, conn, 0, NULL);
  if (thread == 0) {
    http_complete(conn, HTTP_UNAVAILABLE);
  } else {
    CloseHandle((HANDLE)thread);
  }
  return stream;
}

static void ws_enqueue(ws_state *state, const void *data, size_t len, int32_t text,
                       USHORT close_code) {
  ws_item *item = (ws_item *)http_alloc(sizeof(ws_item) + len);
  item->text = text;
  item->close_code = close_code;
  item->len = (DWORD)len;
  if (len > 0) memcpy(item->data, data, len);
  http_lock();
  if (state->tail == NULL) {
    state->head = item;
  } else {
    state->tail->next = item;
  }
  state->tail = item;
  if (close_code == 0) state->buffered += (int32_t)len;
  http_unlock();
  WakeAllConditionVariable(&state->changed);
}

MOONBIT_FFI_EXPORT void moonbow_ws_winhttp_send(void *object, moonbit_bytes_t data, int32_t text) {
  ws_enqueue((ws_state *)http_req_of(object)->platform, data, (size_t)Moonbit_array_length(data),
             text, 0);
}

MOONBIT_FFI_EXPORT int32_t moonbow_ws_winhttp_buffered(void *object) {
  ws_state *state = (ws_state *)http_req_of(object)->platform;
  http_lock();
  int32_t buffered = state->buffered;
  http_unlock();
  return buffered;
}

MOONBIT_FFI_EXPORT void moonbow_ws_winhttp_close(void *object, int32_t code,
                                                 moonbit_bytes_t reason) {
  ws_enqueue((ws_state *)http_req_of(object)->platform, reason,
             (size_t)Moonbit_array_length(reason), 0, (USHORT)code);
}

MOONBIT_FFI_EXPORT void moonbow_ws_winhttp_abort(void *object) {
  http_req *conn = http_req_of(object);
  ws_state *state = (ws_state *)conn->platform;
  if (state == NULL) return;
  http_lock();
  conn->canceled = 1;
  state->stopping = 1;
  http_unlock();
  WakeAllConditionVariable(&state->changed);
  ws_close_handles(state);
}

#else

WS_EXPORT_UNSUPPORTED(moonbow_ws_winhttp)

#endif
