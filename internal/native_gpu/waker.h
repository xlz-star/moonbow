#pragma once

// 有些错误在提交之后才由 GPU 或渲染线程报告，这时静止的窗口已经没有下一帧。宿主在打开窗口之前
// 登记唤醒函数，渲染器从任意线程调用它，主线程醒来后用 `Renderer::frame_ready` 取走错误。
void gpui_native_set_waker(void (*wake)(void));
void gpui_native_wake(void);
