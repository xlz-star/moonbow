// MoonBit 的 native-stub 列表是跨系统共享的，仅在 Apple 平台按 Objective-C 编译。
// moon 只看本文件有没有变化：改了下面被包含的 `.m` 后要同时改这里，否则沿用旧的目标文件。
// Moonbow 补丁记录：内容视图的 `mouseDownCanMoveWindow`（自绘标题栏里的控件能点到）；窗口子类和面板
// （浮动面板、弹层窗口、模态子窗口）。
#ifdef __APPLE__
#include "native_monitor.c"
#import "native_monitor_appkit.m"
#import "native_appkit_main_thread.m"
#import "native_appkit_callbacks.m"
#import "native_appkit_observers.m"
#import "native_appkit_window.m"
#import "native_appkit.m"
#endif
