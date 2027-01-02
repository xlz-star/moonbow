// @channel 在 Windows 上的原生入口与插件宿主胶水。真正的队列、线程、取消和交付逻辑在
// platform/windows_plugins.h.inc（由本文件在 Windows 下包含）；放在 channel 包保证只用
// @channel 而不导入 platform 的程序/测试也能链接，platform 应用则自动共用同一份实现。
#include "moonbit.h"
#include "../include/moonbow/plugin.h"

#ifdef _WIN32
#include "../platform/windows_plugins.h.inc"

extern void gpui_sdl_wake(void);

// 没有生成插件对象或没有 platform 原生层时（例如直接 moon test）的兜底；
// mb build 通过 _LINK_ 链接 GeneratedWindowsPlugins.obj，platform 应用链接 platform/native.c，
// 真正的定义优先。
int32_t moonbow_channel_builtin_wake_ready(void) { return 0; }
void moonbow_channel_builtin_wake(void) {}

int32_t moonbow_windows_plugins_builtin_count(void) { return 0; }
int32_t moonbow_windows_plugins_builtin_register(const MoonbowPluginApi *api) {
  (void)api;
  return 0;
}
#if defined(_MSC_VER)
#pragma comment(linker, "/alternatename:moonbow_generated_windows_plugins_count=moonbow_windows_plugins_builtin_count")
#pragma comment(linker, "/alternatename:moonbow_generated_windows_plugins_register=moonbow_windows_plugins_builtin_register")
#pragma comment(linker, "/alternatename:gpui_sdl_wake=moonbow_channel_builtin_wake")
#elif defined(__GNUC__) || defined(__clang__)
__attribute__((weak)) int32_t moonbow_generated_windows_plugins_count(void) { return 0; }
__attribute__((weak)) int32_t moonbow_generated_windows_plugins_register(
  const MoonbowPluginApi *api) {
  (void)api;
  return 0;
}
__attribute__((weak)) void gpui_sdl_wake(void) {}
#endif

void moonbow_host_wake_impl(void) { gpui_sdl_wake(); }

static char *utf16_to_utf8(moonbit_string_t text) {
  int32_t units = Moonbit_array_length(text);
  if (units <= 0) {
    char *empty = (char *)malloc(1);
    if (empty) empty[0] = '\0';
    return empty;
  }
  int32_t size = WideCharToMultiByte(
    CP_UTF8, WC_ERR_INVALID_CHARS, (const wchar_t *)text, units, NULL, 0, NULL, NULL);
  if (size <= 0) size = WideCharToMultiByte(
    CP_UTF8, 0, (const wchar_t *)text, units, NULL, 0, NULL, NULL);
  if (size < 0) size = 0;
  char *result = (char *)malloc((size_t)size + 1);
  if (!result) return NULL;
  if (size > 0) {
    int32_t written = WideCharToMultiByte(
      CP_UTF8, 0, (const wchar_t *)text, units, result, size, NULL, NULL);
    if (written < 0) written = 0;
    result[written] = '\0';
  } else {
    result[0] = '\0';
  }
  return result;
}

int32_t gpui_windows_channel_send(
  int32_t kind, int64_t id, moonbit_string_t name, moonbit_string_t action,
  moonbit_bytes_t data) {
  char *name8 = utf16_to_utf8(name);
  char *action8 = utf16_to_utf8(action);
  if (!name8 || !action8) {
    free(name8);
    free(action8);
    return 0;
  }
  int32_t length = Moonbit_array_length(data);
  int32_t result = moonbow_host_send(
    kind, id, name8, action8, length > 0 ? (const uint8_t *)data : NULL, length);
  free(name8);
  free(action8);
  return result;
}

int32_t gpui_windows_plugins_init(void) { return moonbow_host_init(); }

void gpui_windows_plugins_shutdown(void) { moonbow_host_shutdown(); }

moonbit_bytes_t gpui_windows_plugins_next(void) {
  uint8_t *record = NULL;
  int32_t length = 0;
  if (!moonbow_host_next_record(&record, &length)) return moonbit_empty_int8_array;
  moonbit_bytes_t result = moonbit_make_bytes_raw(length);
  if (length > 0 && record) memcpy(result, record, (size_t)length);
  free(record);
  return result;
}

#else

int32_t gpui_windows_channel_send(
  int32_t kind, int64_t id, moonbit_string_t name, moonbit_string_t action,
  moonbit_bytes_t data) {
  (void)kind;
  (void)id;
  (void)name;
  (void)action;
  (void)data;
  return 0;
}

int32_t gpui_windows_plugins_init(void) { return 0; }

void gpui_windows_plugins_shutdown(void) {}

moonbit_bytes_t gpui_windows_plugins_next(void) { return moonbit_empty_int8_array; }

#endif
