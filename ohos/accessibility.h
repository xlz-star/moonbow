#ifndef GPUI_OHOS_ACCESSIBILITY_H
#define GPUI_OHOS_ACCESSIBILITY_H
#ifdef __OHOS__
#include <stdbool.h>
#include <stdint.h>
#include <arkui/native_interface_accessibility.h>
#include "moonbit.h"

// MoonBit 一侧翻译读屏动作的入口：(节点编号, ArkUI 动作位, 设值文字, 参数一, 参数二) -> 是否处理。
typedef int32_t (*GpuiAccessAction)(int64_t, int32_t, moonbit_string_t, int32_t, int32_t);

// UI 线程，启动时调用一次。`wake` 可以在任意线程调用并让 UI 线程尽快跑一帧，`touched` 在 UI 线程
// 执行读屏动作之前调用（宿主据此在读屏聚焦文本框时弹出键盘）。
void gpui_ohos_a11y_setup(void (*wake)(void), void (*touched)(void), GpuiAccessAction action);
// 模块初始化时从 XComponent 取得的无障碍 provider：注册查询和动作回调。XComponent 的头文件在
// 每个编译单元里都会定义同名全局常量，只能由 napi.c 包含，所以 provider 由它取出后交进来。
int32_t gpui_ohos_a11y_provide(ArkUI_AccessibilityProvider *provider);
// 表面销毁：provider 随 XComponent 失效。
void gpui_ohos_a11y_release(void);
// 画布在屏幕里的位置（像素）和 vp 到像素的缩放。
void gpui_ohos_a11y_geometry(double x, double y, double scale);
// 已经注册了 provider。
int32_t gpui_ohos_a11y_available(void);
// UI 线程，每帧之前：执行别的线程排进来的读屏动作。
void gpui_ohos_a11y_drain(void);
#endif
#endif
