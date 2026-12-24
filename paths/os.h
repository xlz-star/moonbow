// paths 和 prefs 的 C 代码共用：路径按系统的编码复制，系统错误码转成说明。
#ifndef MOONBOW_PATHS_OS_H
#define MOONBOW_PATHS_OS_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
typedef wchar_t os_char;
#else
#include <errno.h>
typedef char os_char;
#endif

static inline void *os_alloc(size_t size) {
  void *p = calloc(1, size);
  if (p == NULL) {
    fprintf(stderr, "Moonbow: out of memory\n");
    abort();
  }
  return p;
}

// UTF-8 的 `path` 加上 `suffix`（ASCII），以 0 结尾，用 free 释放。
static inline os_char *os_path(moonbit_bytes_t path, const char *suffix) {
  int n = Moonbit_array_length(path);
  size_t extra = strlen(suffix);
#ifdef _WIN32
  int wide = n ? MultiByteToWideChar(CP_UTF8, 0, (const char *)path, n, NULL, 0) : 0;
  wchar_t *out = os_alloc(((size_t)wide + extra + 1) * sizeof(wchar_t));
  if (n) MultiByteToWideChar(CP_UTF8, 0, (const char *)path, n, out, wide);
  for (size_t i = 0; i < extra; i++) out[wide + i] = (wchar_t)suffix[i];
#else
  char *out = os_alloc((size_t)n + extra + 1);
  memcpy(out, path, (size_t)n);
  memcpy(out + n, suffix, extra);
#endif
  return out;
}

static inline moonbit_bytes_t os_bytes(const void *data, size_t len) {
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)len);
  if (len) memcpy(bytes, data, len);
  return bytes;
}

#ifdef _WIN32
static inline moonbit_bytes_t os_bytes_from_wide(const wchar_t *text, int n) {
  int len = n > 0 ? WideCharToMultiByte(CP_UTF8, 0, text, n, NULL, 0, NULL, NULL) : 0;
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(len);
  if (len > 0) WideCharToMultiByte(CP_UTF8, 0, text, n, (char *)bytes, len, NULL, NULL);
  return bytes;
}
#endif

// 错误码的说明：POSIX 是 errno，Windows 是 GetLastError。
static inline moonbit_bytes_t os_error_text(int32_t error) {
#ifdef _WIN32
  wchar_t text[512];
  DWORD n = FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, NULL,
                           (DWORD)error, 0, text, 512, NULL);
  while (n > 0 && (text[n - 1] == L'\r' || text[n - 1] == L'\n' || text[n - 1] == L' ')) n--;
  if (n > 0) return os_bytes_from_wide(text, (int)n);
  char fallback[32];
  int len = snprintf(fallback, sizeof(fallback), "error %lu", (unsigned long)(DWORD)error);
  return os_bytes(fallback, (size_t)len);
#else
  const char *text = strerror(error);
  return os_bytes(text, strlen(text));
#endif
}

#endif
