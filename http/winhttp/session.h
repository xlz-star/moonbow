// http/winhttp 和 websocket/winhttp 共用：WinHTTP 会话、字符串转换和错误分类。
#ifndef MOONBOW_WINHTTP_SESSION_H
#define MOONBOW_WINHTTP_SESSION_H

#include "../transport.h"

#include <winhttp.h>
#pragma comment(lib, "winhttp.lib")

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif

static void winhttp_session_destroy(http_session *session) {
  if (session->handle != NULL) WinHttpCloseHandle((HINTERNET)session->handle);
}

// 新建会话，返回给 MoonBit 的句柄。
static void *winhttp_session_object(void) {
  // Windows 8.1 之前不支持自动代理，退回系统默认代理设置
  HINTERNET handle = WinHttpOpen(L"", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME,
                                 WINHTTP_NO_PROXY_BYPASS, 0);
  if (handle == NULL) {
    handle = WinHttpOpen(L"", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME,
                         WINHTTP_NO_PROXY_BYPASS, 0);
  }
  return http_session_object(handle, winhttp_session_destroy);
}

static wchar_t *winhttp_wide(const char *text, size_t len) {
  int n = MultiByteToWideChar(CP_UTF8, 0, text, (int)len, NULL, 0);
  wchar_t *wide = (wchar_t *)http_alloc(((size_t)n + 1) * sizeof(wchar_t));
  if (n > 0) MultiByteToWideChar(CP_UTF8, 0, text, (int)len, wide, n);
  wide[n] = 0;
  return wide;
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

#endif
