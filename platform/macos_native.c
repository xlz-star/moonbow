#ifdef __APPLE__
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <stdint.h>
#include <string.h>

#include "moonbit.h"

// Cmd-Q 和 Dock 退出交给事件循环统一检查所有窗口，避免嵌套菜单回调。
static int32_t quit_requested;
int32_t gpui_mbt_macos_take_quit(void) {
  int32_t requested = quit_requested;
  quit_requested = 0;
  return requested;
}
@interface MoonbowQuitDelegate : NSObject <NSApplicationDelegate>
@end

@implementation MoonbowQuitDelegate
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
  if (app.modalWindow == nil) {
    quit_requested = 1;
    CFRunLoopWakeUp(CFRunLoopGetMain());
  }
  return NSTerminateCancel;
}
@end

// 改尺寸时窗口先变大，新尺寸的一帧要等下一次呈现才上屏。这段时间里露出的
// 区域显示图层底色：把视图图层和 CAMetalLayer 的底色设成窗口背景色，并让旧
// 帧贴在左上角而不是被拉伸，改尺寸时就不会闪黑边。
void gpui_mbt_macos_configure_layer(uint64_t ns_view, double r, double g,
                                    double b, double a) {
  NSView *view = (NSView *)(uintptr_t)ns_view;
  if (view.window && NSApp.delegate == nil) {
    MoonbowQuitDelegate *delegate = [[MoonbowQuitDelegate alloc] init];
    objc_setAssociatedObject(NSApp, @selector(applicationShouldTerminate:),
                             delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSApp.delegate = delegate;
    [delegate release];
  }
  CALayer *root = view.layer;
  if (root == nil) {
    return;
  }
  CGColorRef color = CGColorCreateSRGB(r, g, b, a);
  root.backgroundColor = color;
  for (CALayer *layer in root.sublayers) {
    if ([layer isKindOfClass:[CAMetalLayer class]]) {
      layer.backgroundColor = color;
      layer.contentsGravity = kCAGravityTopLeft;
    }
  }
  CGColorRelease(color);
}

// 与窗口库的 `ControlFlow::WaitUntil` 同一时间基（CFAbsoluteTime，毫秒）。
double gpui_mbt_macos_now_ms(void) {
  return CFAbsoluteTimeGetCurrent() * 1000.0;
}

// 系统设置里的“减少动态效果”（辅助功能 > 显示）。
int32_t gpui_mbt_macos_reduce_motion(void) {
  return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion]
             ? 1
             : 0;
}

// 后台任务完成时由工作线程调用，唤醒主线程的事件循环。不能用窗口库的
// `EventLoopProxy::wake_up`：它会执行 MoonBit 代码，只能在主线程调用。
// 这里只发信号给一个什么也不做的 run loop source，事件循环醒来处理完它，
// 进入等待前照常调用 `about_to_wait`，在那里取后台任务的结果。
extern void gpui_bg_set_waker(void (*waker)(void));

static CFRunLoopSourceRef gpui_mbt_wake_source = NULL;

static void gpui_mbt_wake_perform(void *info) { (void)info; }

static void gpui_mbt_wake_main(void) {
  CFRunLoopSourceSignal(gpui_mbt_wake_source);
  CFRunLoopWakeUp(CFRunLoopGetMain());
}

void gpui_mbt_macos_install_background_waker(void) {
  if (gpui_mbt_wake_source != NULL) {
    return;
  }
  CFRunLoopSourceContext context = {0};
  context.perform = gpui_mbt_wake_perform;
  gpui_mbt_wake_source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context);
  CFRunLoopAddSource(CFRunLoopGetMain(), gpui_mbt_wake_source, kCFRunLoopCommonModes);
  gpui_bg_set_waker(gpui_mbt_wake_main);
}

// ---- 剪贴板里的图片和文件 ----

static moonbit_bytes_t gpui_mbt_bytes_from(const void *data, NSUInteger length) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)length, 0);
  if (length > 0) {
    memcpy(out, data, length);
  }
  return out;
}

// 剪贴板里的图片，统一成 PNG 字节；没有图片时返回长度为 0 的 Bytes。已经是 PNG
// 的原样返回；否则按剪贴板声明的顺序，取第一个 NSBitmapImageRep 读得出来的
// 图片类型（TIFF、JPEG、GIF、HEIC 等）转成 PNG。PDF 等矢量格式读不成位图，
// 跳过。
moonbit_bytes_t gpui_mbt_clipboard_png(void) {
  @autoreleasepool {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    NSData *png = [pasteboard dataForType:NSPasteboardTypePNG];
    if (png == nil) {
      NSArray<NSString *> *image_types = [NSImage imageTypes];
      for (NSPasteboardType type in [pasteboard types]) {
        if (![image_types containsObject:type]) {
          continue;
        }
        NSData *data = [pasteboard dataForType:type];
        NSBitmapImageRep *rep = data == nil ? nil : [NSBitmapImageRep imageRepWithData:data];
        if (rep == nil) {
          continue;
        }
        png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (png != nil) {
          break;
        }
      }
    }
    if (png == nil) {
      return gpui_mbt_bytes_from(NULL, 0);
    }
    return gpui_mbt_bytes_from(png.bytes, png.length);
  }
}

static moonbit_bytes_t file_paths(NSArray<NSURL *> *urls) {
    NSMutableData *out = [NSMutableData data];
    for (NSURL *url in urls) {
      // 访达有时给文件引用（file:///.file/id=…），换成真正的路径
      NSString *path = url.filePathURL.path ?: url.path;
      const char *utf8 = path.UTF8String;
      if (utf8 == NULL || utf8[0] == '\0') {
        continue;
      }
      [out appendBytes:utf8 length:strlen(utf8) + 1];
    }
    return gpui_mbt_bytes_from(out.bytes, out.length);
}

// 使用应用自己的模态窗口，让菜单和键盘事件由 AppKit 路由到文件面板。
moonbit_bytes_t gpui_mbt_macos_pick_files(moonbit_bytes_t title, moonbit_bytes_t name,
                                         int32_t save, int32_t multiple) {
  @autoreleasepool {
    NSSavePanel *panel;
    if (save) {
      panel = [NSSavePanel savePanel];
      NSString *path = [NSString stringWithUTF8String:(const char *)name];
      if (path.length) panel.nameFieldStringValue = path.lastPathComponent;
      if (path.isAbsolutePath) {
        panel.directoryURL = [NSURL fileURLWithPath:path.stringByDeletingLastPathComponent isDirectory:YES];
      }
    } else {
      NSOpenPanel *open = [NSOpenPanel openPanel];
      open.allowsMultipleSelection = multiple != 0;
      panel = open;
    }
    if (title[0]) panel.title = [NSString stringWithUTF8String:(const char *)title];
    NSModalResponse response = [panel runModal];
    if (response == NSModalResponseCancel) return moonbit_empty_int8_array;
    if (response != NSModalResponseOK) return gpui_mbt_bytes_from("", 1);
    return file_paths(save ? @[panel.URL] : ((NSOpenPanel *)panel).URLs);
  }
}

// 剪贴板里的文件路径（访达里复制的文件、文件夹）：UTF-8，每条路径后跟一个
// NUL。没有文件时返回长度为 0 的 Bytes。
moonbit_bytes_t gpui_mbt_clipboard_files(void) {
  @autoreleasepool {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    NSArray *urls = [pasteboard
        readObjectsForClasses:@[ [NSURL class] ]
                      options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
    return file_paths(urls);
  }
}

// ---- 系统语言 ----

// 系统最优先的语言（`ar-EG`、`zh-Hans-CN` 这样的 BCP 47 标签），UTF-8；读不到时
// 返回长度为 0 的 Bytes。
moonbit_bytes_t gpui_mbt_preferred_language(void) {
  @autoreleasepool {
    NSString *language = [NSLocale preferredLanguages].firstObject;
    const char *utf8 = language.UTF8String;
    if (utf8 == NULL) {
      return gpui_mbt_bytes_from(NULL, 0);
    }
    return gpui_mbt_bytes_from(utf8, strlen(utf8));
  }
}

// ---- 系统通知、Dock 角标和跳动 ----

// 用 osascript 发通知：标题和正文作为参数传给脚本（`--` 之后的参数不会被
// 当成选项），不拼进脚本文本，不需要转义引号和反斜杠。通知显示在“脚本编辑
// 器”名下，点击会打开脚本编辑器：没有 bundle id 的进程只能这样。
static void gpui_mbt_notify_osascript(NSString *title, NSString *body) {
  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
  task.arguments = @[
    @"-e", @"on run argv", @"-e",
    @"display notification (item 2 of argv) with title (item 1 of argv)", @"-e",
    @"end run", @"--", title, body
  ];
  task.standardInput = [NSFileHandle fileHandleWithNullDevice];
  task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
  task.standardError = [NSFileHandle fileHandleWithNullDevice];
  // 子进程结束时收尸并释放，不阻塞主线程
  task.terminationHandler = ^(NSTask *finished) {
    if (finished.terminationStatus != 0) {
      NSLog(@"Moonbow: osascript 发通知失败，退出码 %d", finished.terminationStatus);
    }
    [finished release];
  };
  NSError *error = nil;
  if (![task launchAndReturnError:&error]) {
    NSLog(@"Moonbow: 发通知失败：%@", error);
    [task release];
  }
}

// `title`、`body` 是以 0 结尾的 UTF-8。必须在主线程调用。
void gpui_mbt_notify(moonbit_bytes_t title, moonbit_bytes_t body) {
  @autoreleasepool {
    NSString *title_string = [NSString stringWithUTF8String:(const char *)title] ?: @"";
    NSString *body_string = [NSString stringWithUTF8String:(const char *)body] ?: @"";
    gpui_mbt_notify_osascript(title_string, body_string);
  }
}

void gpui_mbt_badge(moonbit_bytes_t text) {
  @autoreleasepool {
    NSString *label = [NSString stringWithUTF8String:(const char *)text];
    [[NSApplication sharedApplication].dockTile
        setBadgeLabel:label.length > 0 ? label : nil];
  }
}

// 让 Dock 图标跳动；应用在前台时系统忽略。`critical` 非 0 时一直跳到用户切回
// 应用，否则只跳一下。必须在主线程调用。
void gpui_mbt_attention(int32_t critical) {
  [[NSApplication sharedApplication]
      requestUserAttention:critical != 0 ? NSCriticalRequest : NSInformationalRequest];
}
#endif
