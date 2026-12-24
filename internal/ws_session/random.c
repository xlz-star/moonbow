// 掩码和握手用的随机数。只有用到 ws_session 的平台（Linux、鸿蒙，以及测试用的 macOS）有实现。

#include <moonbit.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if (defined(__linux__) && !defined(__ANDROID__)) || (defined(__APPLE__) && TARGET_OS_OSX)

#include <sys/random.h>
#include <unistd.h>

// `len` 不超过 256。取不到时返回空，不能退回可以预测的数。
MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_ws_random(int32_t len) {
  moonbit_bytes_t bytes = moonbit_make_bytes(len, 0);
  if (getentropy(bytes, (size_t)len) == 0) return bytes;
  moonbit_decref(bytes);
  return moonbit_make_bytes(0, 0);
}

#else

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_ws_random(int32_t len) {
  (void)len;
  return moonbit_make_bytes(0, 0);
}

#endif
