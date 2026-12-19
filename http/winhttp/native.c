// Windows：WinHTTP。每个客户端一个 WinHTTP 会话（连接池），每个请求在自己的
// 线程上用同步接口收发；取消时关掉请求句柄，进行中的调用随即失败。其他平台只留
// 空实现供链接。

#include "../transport.h"

#if defined(_WIN32)

#include <process.h>
#include <stdio.h>
#include <winhttp.h>
#pragma comment(lib, "winhttp.lib")

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif

static void winhttp_session_destroy(http_session *session) {
  if (session->handle != NULL) WinHttpCloseHandle((HINTERNET)session->handle);
}

MOONBIT_FFI_EXPORT void *moonbow_winhttp_session_new(void) {
  // Windows 8.1 之前不支持自动代理，退回系统默认代理设置
  HINTERNET handle = WinHttpOpen(L"", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME,
                                 WINHTTP_NO_PROXY_BYPASS, 0);
  if (handle == NULL) {
    handle = WinHttpOpen(L"", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME,
                         WINHTTP_NO_PROXY_BYPASS, 0);
  }
  return http_session_object(handle, winhttp_session_destroy);
}

MOONBIT_FFI_EXPORT void moonbow_winhttp_session_close(void *session) {
  http_session_close(session);
}

typedef struct {
  http_session *session;
  HINTERNET request;
} winhttp_state;

static wchar_t *winhttp_wide(const char *text, size_t len) {
  int n = MultiByteToWideChar(CP_UTF8, 0, text, (int)len, NULL, 0);
  wchar_t *wide = (wchar_t *)http_alloc(((size_t)n + 1) * sizeof(wchar_t));
  if (n > 0) MultiByteToWideChar(CP_UTF8, 0, text, (int)len, wide, n);
  wide[n] = 0;
  return wide;
}

// 关掉请求句柄：其他线程上正在进行的同步调用随即失败。只关一次。
static void winhttp_close_request(http_req *req) {
  winhttp_state *state = (winhttp_state *)req->platform;
  http_lock();
  HINTERNET request = state->request;
  state->request = NULL;
  http_unlock();
  if (request != NULL) WinHttpCloseHandle(request);
}

static int32_t winhttp_error(DWORD error) {
  switch (error) {
  case ERROR_WINHTTP_TIMEOUT:
    return HTTP_TIMEOUT;
  case ERROR_WINHTTP_INVALID_URL:
  case ERROR_WINHTTP_UNRECOGNIZED_SCHEME:
    return HTTP_INVALID;
  case ERROR_WINHTTP_SECURE_FAILURE:
  case ERROR_WINHTTP_SECURE_CERT_DATE_INVALID:
  case ERROR_WINHTTP_SECURE_CERT_CN_INVALID:
  case ERROR_WINHTTP_SECURE_INVALID_CA:
  case ERROR_WINHTTP_SECURE_CERT_REV_FAILED:
  case ERROR_WINHTTP_SECURE_INVALID_CERT:
  case ERROR_WINHTTP_SECURE_CERT_REVOKED:
  case ERROR_WINHTTP_SECURE_CERT_WRONG_USAGE:
  case ERROR_WINHTTP_SECURE_CHANNEL_ERROR:
  case ERROR_WINHTTP_CLIENT_AUTH_CERT_NEEDED:
    return HTTP_TLS;
  default:
    return HTTP_UNAVAILABLE;
  }
}

// 原始响应头（CRLF 分隔，第一行是状态行）逐条登记。
static void winhttp_headers(http_req *req, HINTERNET request) {
  DWORD size = 0;
  WinHttpQueryHeaders(request, WINHTTP_QUERY_RAW_HEADERS_CRLF, WINHTTP_HEADER_NAME_BY_INDEX, NULL,
                      &size, WINHTTP_NO_HEADER_INDEX);
  if (GetLastError() != ERROR_INSUFFICIENT_BUFFER || size == 0) return;
  wchar_t *raw = (wchar_t *)http_alloc(size + sizeof(wchar_t));
  if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_RAW_HEADERS_CRLF, WINHTTP_HEADER_NAME_BY_INDEX,
                           raw, &size, WINHTTP_NO_HEADER_INDEX)) {
    free(raw);
    return;
  }
  int units = (int)(size / sizeof(wchar_t));
  int n = WideCharToMultiByte(CP_UTF8, 0, raw, units, NULL, 0, NULL, NULL);
  char *text = (char *)http_alloc((size_t)n + 1);
  WideCharToMultiByte(CP_UTF8, 0, raw, units, text, n, NULL, NULL);
  free(raw);
  char *line = strstr(text, "\r\n");
  while (line != NULL) {
    line += 2;
    char *end = strstr(line, "\r\n");
    size_t len = end != NULL ? (size_t)(end - line) : strlen(line);
    char *colon = (char *)memchr(line, ':', len);
    if (colon != NULL && colon > line) {
      char *value = colon + 1;
      char *stop = line + len;
      while (value < stop && (*value == ' ' || *value == '\t')) value++;
      while (stop > value && (stop[-1] == ' ' || stop[-1] == '\t')) stop--;
      http_add_header(req, line, (size_t)(colon - line), value, (size_t)(stop - value));
    }
    line = end;
  }
  free(text);
}

static unsigned __stdcall winhttp_run(void *arg) {
  http_req *req = (http_req *)arg;
  winhttp_state *state = (winhttp_state *)req->platform;
  int32_t code = HTTP_UNAVAILABLE;
  HINTERNET connect = NULL;
  wchar_t *url = winhttp_wide(req->url, strlen(req->url));
  wchar_t *verb = winhttp_wide(req->verb, strlen(req->verb));
  wchar_t *host = NULL;
  http_buf header_text = {0};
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
  if (connect == NULL) goto fail;
  // 路径和查询串在 URL 里是连续的，一起作为请求目标
  HINTERNET request = WinHttpOpenRequest(
      connect, verb, parts.dwUrlPathLength > 0 ? parts.lpszUrlPath : L"/", NULL,
      WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
      parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
  if (request == NULL) goto fail;
  http_lock();
  state->request = request;
  http_unlock();
  if (req->canceled) goto done;
  DWORD disabled = WINHTTP_DISABLE_COOKIES | (req->follow ? 0 : WINHTTP_DISABLE_REDIRECTS);
  WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled));
  DWORD policy = req->follow ? WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP
                             : WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
  WinHttpSetOption(request, WINHTTP_OPTION_REDIRECT_POLICY, &policy, sizeof(policy));
  DWORD logon = WINHTTP_AUTOLOGON_SECURITY_LEVEL_HIGH;
  WinHttpSetOption(request, WINHTTP_OPTION_AUTOLOGON_POLICY, &logon, sizeof(logon));
  WinHttpSetTimeouts(request, req->timeout_ms, req->timeout_ms, req->timeout_ms, req->timeout_ms);
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(req, &at, &name, &value)) {
    http_buf_append(&header_text, name, strlen(name));
    http_buf_append(&header_text, ": ", 2);
    http_buf_append(&header_text, value, strlen(value));
    http_buf_append(&header_text, "\r\n", 2);
  }
  if (http_sends_body(req) && req->body_len == 0) {
    http_buf_append(&header_text, "Content-Length: 0\r\n", 19);
  }
  if (header_text.len > 0) {
    wchar_t *extra = winhttp_wide((const char *)header_text.data, header_text.len);
    BOOL added = WinHttpAddRequestHeaders(request, extra, (DWORD)-1L, WINHTTP_ADDREQ_FLAG_ADD);
    free(extra);
    if (!added) goto fail;
  }
  DWORD body_len = (DWORD)req->body_len;
  if (!WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                          body_len > 0 ? req->body : WINHTTP_NO_REQUEST_DATA, body_len, body_len,
                          0) ||
      !WinHttpReceiveResponse(request, NULL)) {
    goto fail;
  }
  DWORD status = 0, size = sizeof(status);
  if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                           WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX)) {
    goto fail;
  }
  req->status = status;
  winhttp_headers(req, request);
  http_push_head(req);
  if (!http_method_is(req, "HEAD")) {
    uint8_t chunk[16384];
    for (;;) {
      DWORD read = 0;
      if (!WinHttpReadData(request, chunk, sizeof(chunk), &read)) goto fail;
      if (read == 0) break;
      if (!http_push_body(req, chunk, read)) goto done;
    }
  }
  code = HTTP_OK;
  goto done;
fail:
  code = winhttp_error(GetLastError());
done:
  winhttp_close_request(req);
  if (connect != NULL) WinHttpCloseHandle(connect);
  http_buf_free(&header_text);
  free(host);
  free(url);
  free(verb);
  http_complete(req, code);
  return 0;
}

static void winhttp_free(http_req *req) {
  winhttp_state *state = (winhttp_state *)req->platform;
  http_session_release(state->session);
  free(state);
}

MOONBIT_FFI_EXPORT void *moonbow_winhttp_start(void *session_object, moonbit_bytes_t url,
                                               moonbit_bytes_t verb, moonbit_bytes_t headers,
                                               moonbit_bytes_t body, int32_t timeout_ms,
                                               int32_t max_bytes, int32_t follow) {
  http_req *req;
  void *object = http_req_object(url, verb, headers, body, timeout_ms, max_bytes, follow, &req);
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    req->canceled = 1;
    return object;
  }
  winhttp_state *state = (winhttp_state *)http_alloc(sizeof(winhttp_state));
  state->session = session;
  http_session_retain(session);
  req->platform = state;
  req->platform_free = winhttp_free;
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_winhttp_stream(void *object) {
  http_req *req = http_req_of(object);
  void *stream = http_open_stream(req);
  if (req->platform == NULL) {
    http_complete(req, HTTP_CANCELED);
    return stream;
  }
  uintptr_t thread = _beginthreadex(NULL, 0, winhttp_run, req, 0, NULL);
  if (thread == 0) {
    http_complete(req, HTTP_UNAVAILABLE);
  } else {
    CloseHandle((HANDLE)thread);
  }
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_winhttp_cancel(void *object) {
  http_req *req = http_req_of(object);
  req->canceled = 1;
  if (req->platform != NULL) winhttp_close_request(req);
}

typedef LONG(WINAPI *winhttp_rtl_get_version)(OSVERSIONINFOW *);

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_winhttp_info(void) {
  wchar_t path[MAX_PATH];
  DWORD n = GetModuleFileNameW(NULL, path, MAX_PATH);
  wchar_t *base = path;
  for (DWORD i = 0; i < n; i++) {
    if (path[i] == L'\\' || path[i] == L'/') base = path + i + 1;
  }
  size_t len = wcslen(base);
  if (len > 4 && _wcsicmp(base + len - 4, L".exe") == 0) base[len - 4] = 0;
  char name[MAX_PATH * 3];
  if (WideCharToMultiByte(CP_UTF8, 0, base, -1, name, sizeof(name), NULL, NULL) == 0) name[0] = 0;
  char version[64] = "";
  OSVERSIONINFOW os;
  memset(&os, 0, sizeof(os));
  os.dwOSVersionInfoSize = sizeof(os);
  // GetVersionEx 受兼容性清单影响，RtlGetVersion 报告真实版本
  winhttp_rtl_get_version get = (winhttp_rtl_get_version)(void *)GetProcAddress(
      GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion");
  if (get != NULL && get(&os) == 0) {
    snprintf(version, sizeof(version), "%lu.%lu.%lu", os.dwMajorVersion, os.dwMinorVersion,
              os.dwBuildNumber);
  }
  const char *fields[5] = {name, name, "", "Windows", version};
  return http_info_bytes(fields);
}

#else

HTTP_EXPORT_UNAVAILABLE(moonbow_winhttp)

#endif
