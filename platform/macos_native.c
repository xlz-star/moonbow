#ifdef __APPLE__
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <stdint.h>
#include <string.h>

#include "moonbit.h"
#include "macos_host.h"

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

// 系统的全部语言偏好（BCP 47 标签，从高到低），UTF-8，换行分隔；读不到时返回长度为 0
// 的 Bytes。
moonbit_bytes_t gpui_mbt_preferred_languages(void) {
  @autoreleasepool {
    NSString *joined = [[NSLocale preferredLanguages] componentsJoinedByString:@"\n"];
    const char *utf8 = joined.UTF8String;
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

// ---- 宿主事件队列 ----

// 菜单、托盘、通知、系统设置的变化在这里排队，事件循环的 `about_to_wait` 里由 MoonBit 用
// `gpui_mbt_host_next_event` 取走，所以 AppKit 的回调里不会执行 MoonBit 代码。通知中心的回调
// 不在主线程，队列加锁。每条事件是 "kind\npayload"。
static NSMutableArray<NSString *> *gpui_mbt_events;

static NSObject *gpui_mbt_events_lock(void) {
  static NSObject *lock;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    lock = [[NSObject alloc] init];
    gpui_mbt_events = [[NSMutableArray alloc] init];
  });
  return lock;
}

void gpui_mbt_host_post(NSString *kind, NSString *payload) {
  @autoreleasepool {
    NSString *line = [NSString stringWithFormat:@"%@\n%@", kind, payload ?: @""];
    @synchronized(gpui_mbt_events_lock()) {
      [gpui_mbt_events addObject:line];
    }
    if (gpui_mbt_wake_source != NULL) {
      gpui_mbt_wake_main();
    } else {
      CFRunLoopWakeUp(CFRunLoopGetMain());
    }
  }
}

// 取走最早的一条事件；没有时返回长度为 0 的 Bytes。
moonbit_bytes_t gpui_mbt_host_next_event(void) {
  @autoreleasepool {
    NSString *line = nil;
    @synchronized(gpui_mbt_events_lock()) {
      if (gpui_mbt_events.count > 0) {
        line = [[gpui_mbt_events objectAtIndex:0] retain];
        [gpui_mbt_events removeObjectAtIndex:0];
      }
    }
    if (line == nil) {
      return gpui_mbt_bytes_from(NULL, 0);
    }
    moonbit_bytes_t out = gpui_mbt_bytes_from_string(line);
    [line release];
    return out;
  }
}

NSString *gpui_mbt_ns_string(moonbit_bytes_t bytes) {
  if (bytes == NULL) {
    return @"";
  }
  return [NSString stringWithUTF8String:(const char *)bytes] ?: @"";
}

id gpui_mbt_parse_json(moonbit_bytes_t bytes) {
  if (bytes == NULL) {
    return nil;
  }
  NSData *data = [NSData dataWithBytes:bytes length:strlen((const char *)bytes)];
  NSError *error = nil;
  id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
  if (parsed == nil) {
    NSLog(@"Moonbow: JSON 解析失败：%@", error);
  }
  return parsed;
}

moonbit_bytes_t gpui_mbt_bytes_from_string(NSString *string) {
  const char *utf8 = string.UTF8String;
  if (utf8 == NULL) {
    return gpui_mbt_bytes_from(NULL, 0);
  }
  return gpui_mbt_bytes_from(utf8, strlen(utf8));
}

// ---- 系统设置变化 ----

// 语言、滚动条样式变化时投递事件（`locale`、`scrollers`）。系统语言变化时 Foundation 发
// `NSCurrentLocaleDidChangeNotification`；`NSLocale.preferredLanguages` 随偏好实时更新，
// MoonBit 一侧收到事件后重新读取。
void gpui_mbt_macos_observe_system(void) {
  static BOOL installed;
  if (installed) {
    return;
  }
  installed = YES;
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserverForName:NSCurrentLocaleDidChangeNotification
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification *note) {
                    gpui_mbt_host_post(@"locale", @"");
                  }];
  [center addObserverForName:NSPreferredScrollerStyleDidChangeNotification
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification *note) {
                    gpui_mbt_host_post(@"scrollers", @"");
                  }];
}

// 系统设置“显示滚动条”是不是“总是”（旧式滚动条）；“滚动时显示”和“自动”下，没接鼠标时是
// 叠加式滚动条。
int32_t gpui_mbt_macos_scrollers_legacy(void) {
  return [NSScroller preferredScrollerStyle] == NSScrollerStyleLegacy ? 1 : 0;
}

// 应用名：包里的显示名，没有包时是进程名。
moonbit_bytes_t gpui_mbt_macos_app_name(void) {
  @autoreleasepool {
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
    if (name.length == 0) {
      name = [bundle objectForInfoDictionaryKey:@"CFBundleName"];
    }
    if (name.length == 0) {
      name = [[NSProcessInfo processInfo] processName];
    }
    return gpui_mbt_bytes_from_string(name);
  }
}

// ---- 窗口外壳（自绘标题栏用）----

// 系统设置里“双击窗口的标题栏”的偏好：0 缩放，1 最小化，2 什么也不做。
int32_t gpui_mbt_macos_title_double_click_action(void) {
  NSString *action =
      [[NSUserDefaults standardUserDefaults] stringForKey:@"AppleActionOnDoubleClick"];
  if ([action isEqualToString:@"Minimize"]) {
    return 1;
  }
  if ([action isEqualToString:@"None"]) {
    return 2;
  }
  return 0;
}

static const void *gpui_mbt_lights_key = &gpui_mbt_lights_key;
static const void *gpui_mbt_lights_spacing_key = &gpui_mbt_lights_spacing_key;

// 把红绿灯摆到标题栏（高 `bar_height`）里垂直居中，第一颗按钮的左边离窗口左边 x。做法是把
// 标题栏容器改成 `bar_height` 高，按钮在里面垂直居中；容器的结构和预期不同
// （系统换了实现）时什么也不做，红绿灯留在系统的默认位置。
static void gpui_mbt_apply_traffic_lights(NSWindow *window) {
  NSValue *wanted = objc_getAssociatedObject(window, gpui_mbt_lights_key);
  if (wanted == nil || window.styleMask & NSWindowStyleMaskFullScreen) {
    return;
  }
  NSButton *close = [window standardWindowButton:NSWindowCloseButton];
  NSButton *mini = [window standardWindowButton:NSWindowMiniaturizeButton];
  NSButton *zoom = [window standardWindowButton:NSWindowZoomButton];
  NSView *bar = close.superview;
  NSView *container = bar.superview;
  if (close == nil || mini == nil || zoom == nil || bar == nil || container == nil ||
      container.superview == nil || container.superview != window.contentView.superview) {
    return;
  }
  NSPoint origin = wanted.pointValue;
  NSNumber *saved = objc_getAssociatedObject(window, gpui_mbt_lights_spacing_key);
  if (saved == nil) {
    saved = @(NSMinX(mini.frame) - NSMinX(close.frame));
    objc_setAssociatedObject(window, gpui_mbt_lights_spacing_key, saved,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  CGFloat spacing = saved.doubleValue;
  CGFloat height = NSHeight(close.frame);
  CGFloat bar_height = origin.y;
  NSRect frame = container.frame;
  frame.size.height = bar_height;
  frame.origin.y = NSHeight(container.superview.bounds) - bar_height;
  if (!NSEqualRects(container.frame, frame)) {
    container.frame = frame;
  }
  if (!NSEqualRects(bar.frame, container.bounds)) {
    bar.frame = container.bounds;
  }
  NSButton *buttons[3] = {close, mini, zoom};
  for (int i = 0; i < 3; i++) {
    NSPoint wanted_origin = NSMakePoint(origin.x + i * spacing, (bar_height - height) / 2);
    if (!NSEqualPoints(buttons[i].frame.origin, wanted_origin)) {
      [buttons[i] setFrameOrigin:wanted_origin];
    }
  }
}

void gpui_mbt_macos_position_traffic_lights(uint64_t ns_view, double x, double bar_height) {
  NSView *view = (NSView *)(uintptr_t)ns_view;
  NSWindow *window = view.window;
  if (window == nil) {
    return;
  }
  objc_setAssociatedObject(window, gpui_mbt_lights_key, [NSValue valueWithPoint:NSMakePoint(x, bar_height)],
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  static BOOL observing;
  if (!observing) {
    observing = YES;
    // 系统在布局、改尺寸、退出全屏、窗口变成主窗口时会重排标题栏。`DidUpdate` 每轮事件循环都
    // 发，系统把标题栏改回去之后在显示前再摆一次；摆好的位置没变时什么也不做
    NSArray<NSString *> *names = @[
      NSWindowDidUpdateNotification, NSWindowDidResizeNotification, NSWindowDidEndLiveResizeNotification,
      NSWindowDidExitFullScreenNotification, NSWindowDidBecomeKeyNotification,
      NSWindowDidBecomeMainNotification, NSWindowDidDeminiaturizeNotification
    ];
    for (NSString *name in names) {
      [[NSNotificationCenter defaultCenter]
          addObserverForName:name
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification *note) {
                    if ([note.object isKindOfClass:[NSWindow class]]) {
                      gpui_mbt_apply_traffic_lights(note.object);
                    }
                  }];
    }
  }
  gpui_mbt_apply_traffic_lights(window);
}
#endif
