// macOS 宿主的几个 C 文件共用的声明。只在 Apple 平台编译。
#ifndef MOONBOW_MACOS_HOST_H
#define MOONBOW_MACOS_HOST_H
#ifdef __APPLE__
#import <Foundation/Foundation.h>
#include <stdint.h>

#include "moonbit.h"

// 向宿主事件队列投递一条事件，可以在任意线程调用；投递后唤醒主线程的事件循环，
// `about_to_wait` 里由 MoonBit 用 `gpui_mbt_host_next_event` 取走。
// kind：menu、tray_menu、tray_click、notification、locale、scrollers、displays、geometry、open_link，
// 以及 `desktop_io.mbt` 里的几种。
void gpui_mbt_host_post(NSString *kind, NSString *payload);

// 以 NUL 结尾的 UTF-8 的 Bytes 转成 NSString（空指针得到空串）。
NSString *gpui_mbt_ns_string(moonbit_bytes_t bytes);

// 以 NUL 结尾的 UTF-8 的 JSON 文本解析成 Foundation 对象；解析失败返回 nil。
id gpui_mbt_parse_json(moonbit_bytes_t bytes);

// 把 NSString 转成 Bytes（UTF-8，不带结尾 NUL）。
moonbit_bytes_t gpui_mbt_bytes_from_string(NSString *string);
#endif
#endif
