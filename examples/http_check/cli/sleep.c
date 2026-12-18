#include "moonbit.h"

#ifdef _WIN32
#include <windows.h>
MOONBIT_FFI_EXPORT void moonbow_example_sleep_ms(int32_t ms) { Sleep((DWORD)ms); }
#else
#include <unistd.h>
MOONBIT_FFI_EXPORT void moonbow_example_sleep_ms(int32_t ms) { usleep((useconds_t)ms * 1000); }
#endif
