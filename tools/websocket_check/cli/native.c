// 自检用：睡眠，以及数出本进程的线程和打开的文件。
#include "moonbit.h"

#ifdef _WIN32
#include <windows.h>
MOONBIT_FFI_EXPORT void moonbow_websocket_check_sleep_ms(int32_t ms) { Sleep((DWORD)ms); }
#else
#include <unistd.h>
MOONBIT_FFI_EXPORT void moonbow_websocket_check_sleep_ms(int32_t ms) {
  usleep((useconds_t)ms * 1000);
}
#endif

#if defined(__APPLE__)
#include <dirent.h>
#include <mach/mach.h>
#elif !defined(_WIN32)
#include <dirent.h>
#endif

#ifndef _WIN32
static int32_t count_entries(const char *path) {
  DIR *dir = opendir(path);
  if (dir == NULL) return -1;
  int32_t n = 0;
  for (struct dirent *entry = readdir(dir); entry != NULL; entry = readdir(dir)) {
    if (entry->d_name[0] != '.') n++;
  }
  closedir(dir);
  return n;
}
#endif

MOONBIT_FFI_EXPORT int32_t moonbow_websocket_check_threads(void) {
#if defined(__APPLE__)
  thread_act_array_t threads;
  mach_msg_type_number_t count = 0;
  if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return -1;
  for (mach_msg_type_number_t i = 0; i < count; i++) {
    mach_port_deallocate(mach_task_self(), threads[i]);
  }
  vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_act_t));
  return (int32_t)count;
#elif defined(_WIN32)
  return 0;
#else
  return count_entries("/proc/self/task");
#endif
}

MOONBIT_FFI_EXPORT int32_t moonbow_websocket_check_handles(void) {
#if defined(_WIN32)
  DWORD count = 0;
  return GetProcessHandleCount(GetCurrentProcess(), &count) ? (int32_t)count : -1;
#elif defined(__APPLE__)
  return count_entries("/dev/fd");
#else
  return count_entries("/proc/self/fd");
#endif
}
