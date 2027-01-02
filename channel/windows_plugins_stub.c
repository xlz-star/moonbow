// channel 包的最小 C 桩：保证只用 @channel 而不导入 platform 的 Windows 程序/测试也能链接。
// Windows 桌面应用导入 platform 时，platform/windows_plugins.c 提供真正的宿主实现，
// 链接器优先选它；没有 platform 时这些符号落到返回 unavailable 的桩。
#ifdef _WIN32
#include "moonbit.h"
#include <stdint.h>

int32_t moonbow_channel_windows_fallback_send(
  int32_t kind, int64_t id, moonbit_string_t name, moonbit_string_t action,
  moonbit_bytes_t data) {
  (void)kind;
  (void)id;
  (void)name;
  (void)action;
  (void)data;
  return 0;
}

int32_t moonbow_channel_windows_fallback_init(void) { return 0; }

void moonbow_channel_windows_fallback_shutdown(void) {}

moonbit_bytes_t moonbow_channel_windows_fallback_next(void) {
  return moonbit_empty_int8_array;
}

#if defined(_MSC_VER)
#pragma comment(linker, "/alternatename:gpui_windows_channel_send=moonbow_channel_windows_fallback_send")
#pragma comment(linker, "/alternatename:gpui_windows_plugins_init=moonbow_channel_windows_fallback_init")
#pragma comment(linker, "/alternatename:gpui_windows_plugins_shutdown=moonbow_channel_windows_fallback_shutdown")
#pragma comment(linker, "/alternatename:gpui_windows_plugins_next=moonbow_channel_windows_fallback_next")
#elif defined(__GNUC__) || defined(__clang__)
__attribute__((weak)) int32_t gpui_windows_channel_send(
  int32_t kind, int64_t id, moonbit_string_t name, moonbit_string_t action,
  moonbit_bytes_t data) {
  return moonbow_channel_windows_fallback_send(kind, id, name, action, data);
}
__attribute__((weak)) int32_t gpui_windows_plugins_init(void) {
  return moonbow_channel_windows_fallback_init();
}
__attribute__((weak)) void gpui_windows_plugins_shutdown(void) {
  moonbow_channel_windows_fallback_shutdown();
}
__attribute__((weak)) moonbit_bytes_t gpui_windows_plugins_next(void) {
  return moonbow_channel_windows_fallback_next();
}
#endif
#else
// 非 Windows 平台 channel_native.mbt 不会调用这些入口，保留一个空符号。
void moonbow_channel_windows_stub(void) {}
#endif
