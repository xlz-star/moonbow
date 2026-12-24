#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include "waker.h"

// 原生句柄的空值和判空，各平台共用，不依赖任何平台头文件。
void *gpui_native_null(void) { return NULL; }

int32_t gpui_native_is_null(void *p) { return p == NULL; }

// 唤醒函数。用整数存函数指针，不依赖编译器对函数指针原子类型的支持。
static atomic_uintptr_t waker = 0;

void gpui_native_set_waker(void (*wake)(void)) { atomic_store(&waker, (uintptr_t)wake); }

void gpui_native_wake(void) {
  void (*wake)(void) = (void (*)(void))atomic_load(&waker);
  if (wake) wake();
}
