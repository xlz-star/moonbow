// macOS 的显示器、窗口位置和状态、窗口种类、弹层窗口。坐标约定见 docs/windows.md：桌面坐标的原点
// 是主显示器左上角，y 向下，单位是点；AppKit 的原点在主显示器左下角，只在这个文件里换算。
#ifdef __APPLE__
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <float.h>
#include <stdint.h>

#include "moonbit.h"
#include "macos_host.h"

// 窗口库的窗口子类（vendor/window/macos/native_appkit_window.m）。
@protocol MBWKeyControl
@property(nonatomic, assign) BOOL mbwKeyBlocked;
@property(nonatomic, readonly) BOOL mbwZooming;
@end

static NSWindow *mb_window(uint64_t ns_view) {
  return ((NSView *)(uintptr_t)ns_view).window;
}

static id<MBWKeyControl> mb_key_control(NSWindow *window) {
  return [window conformsToProtocol:@protocol(MBWKeyControl)] ? (id<MBWKeyControl>)window : nil;
}

// 主显示器的高度，换算 y 用。`screens` 的第一个总是主显示器（有菜单栏的那台）。
static CGFloat mb_desktop_height(void) {
  NSArray<NSScreen *> *screens = [NSScreen screens];
  return screens.count > 0 ? NSHeight(screens[0].frame) : 0;
}

// ---- 显示器 ----

static NSArray *mb_top_left_rect(NSRect rect, CGFloat height) {
  return @[ @(NSMinX(rect)), @(height - NSMaxY(rect)), @(NSWidth(rect)), @(NSHeight(rect)) ];
}

// 显示器列表，JSON：[{id, name, bounds, work, scale}]，主显示器在最前。
moonbit_bytes_t gpui_mbt_macos_displays(void) {
  @autoreleasepool {
    CGFloat height = mb_desktop_height();
    NSMutableArray *list = [NSMutableArray array];
    for (NSScreen *screen in [NSScreen screens]) {
      CGDirectDisplayID display =
          [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
      NSString *identifier = nil;
      // 编号每次启动、插拔都可能变，UUID 不变
      CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
      if (uuid != NULL) {
        identifier = [(NSString *)CFUUIDCreateString(NULL, uuid) autorelease];
        CFRelease(uuid);
      }
      if (identifier == nil) {
        identifier = [NSString stringWithFormat:@"%u", display];
      }
      [list addObject:@{
        @"id" : identifier,
        @"name" : screen.localizedName ?: @"",
        @"bounds" : mb_top_left_rect(screen.frame, height),
        @"work" : mb_top_left_rect(screen.visibleFrame, height),
        @"scale" : @(screen.backingScaleFactor),
      }];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:list options:0 error:NULL];
    NSString *json = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    return gpui_mbt_bytes_from_string(json ?: @"[]");
  }
}

static const void *mb_transition_key = &mb_transition_key;

// 正在进入或退出全屏：动画期间的位置、大小和状态都是中间值，窗口也不接受别的操作。失败时没有
// 通知，超过 3 秒就当作已经结束。
static BOOL mb_in_transition(NSWindow *window) {
  NSNumber *since = objc_getAssociatedObject(window, mb_transition_key);
  return since != nil && CFAbsoluteTimeGetCurrent() - since.doubleValue < 3.0;
}

static void mb_set_transition(NSWindow *window, BOOL active) {
  objc_setAssociatedObject(window, mb_transition_key,
                           active ? @(CFAbsoluteTimeGetCurrent()) : nil,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 显示器变化（插拔、分辨率、缩放、程序坞挪动）时投递 `displays`，并开始记录全屏动画。
void gpui_mbt_macos_observe_windows(void) {
  static BOOL installed;
  if (installed) {
    return;
  }
  installed = YES;
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserverForName:NSApplicationDidChangeScreenParametersNotification
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification *note) {
                    gpui_mbt_host_post(@"displays", @"");
                  }];
  NSDictionary<NSNotificationName, NSNumber *> *names = @{
    NSWindowWillEnterFullScreenNotification : @YES,
    NSWindowWillExitFullScreenNotification : @YES,
    NSWindowDidEnterFullScreenNotification : @NO,
    NSWindowDidExitFullScreenNotification : @NO,
  };
  for (NSNotificationName name in names) {
    BOOL active = names[name].boolValue;
    [center addObserverForName:name
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification *note) {
                      mb_set_transition(note.object, active);
                      // 结束后要重新上报位置和状态
                      if (!active) {
                        gpui_mbt_host_post(@"geometry", @"");
                      }
                    }];
  }
}

// ---- 位置和状态 ----

static NSRect mb_content_screen_rect(NSWindow *window) {
  NSView *view = window.contentView;
  return [window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
}

static BOOL mb_is_zoomed(NSWindow *window) {
  if (window.styleMask & NSWindowStyleMaskResizable) {
    return window.isZoomed;
  }
  // 不可缩放的窗口 `isZoomed` 总是 YES
  return window.screen != nil && NSEqualRects(window.frame, window.screen.visibleFrame);
}

// 窗口现在的样子。out：外框左上角 x、y，边框左、上、右、下，内容区宽、高，所在显示器在
// `[NSScreen screens]` 里的下标（没有时 -1）。返回状态：0 普通，1 最小化，2 最大化，3 全屏；
// -1 表示正在播放动画，这次不要上报。
int32_t gpui_mbt_macos_geometry(uint64_t ns_view, double *out) {
  @autoreleasepool {
    NSWindow *window = mb_window(ns_view);
    if (window == nil || mb_in_transition(window) || mb_key_control(window).mbwZooming) {
      return -1;
    }
    NSRect frame = window.frame;
    NSRect content = mb_content_screen_rect(window);
    out[0] = NSMinX(frame);
    out[1] = mb_desktop_height() - NSMaxY(frame);
    out[2] = NSMinX(content) - NSMinX(frame);
    out[3] = NSMaxY(frame) - NSMaxY(content);
    out[4] = NSMaxX(frame) - NSMaxX(content);
    out[5] = NSMinY(content) - NSMinY(frame);
    out[6] = NSWidth(content);
    out[7] = NSHeight(content);
    out[8] = -1;
    NSScreen *screen = window.screen;
    if (screen != nil) {
      NSUInteger index = [[NSScreen screens] indexOfObject:screen];
      out[8] = index == NSNotFound ? -1 : (double)index;
    }
    if (window.styleMask & NSWindowStyleMaskFullScreen) {
      return 3;
    }
    if (window.miniaturized) {
      return 1;
    }
    return mb_is_zoomed(window) ? 2 : 0;
  }
}

// 正在播放全屏动画，窗口操作要等它结束。
int32_t gpui_mbt_macos_window_busy(uint64_t ns_view) {
  return mb_in_transition(mb_window(ns_view)) ? 1 : 0;
}

enum {
  MB_WINDOW_MOVE = 0,
  MB_WINDOW_RESIZE = 1,
  MB_WINDOW_MIN_SIZE = 2,
  MB_WINDOW_MAX_SIZE = 3,
  MB_WINDOW_ON_TOP = 4,
  MB_WINDOW_MINIMIZE = 5,
  MB_WINDOW_MAXIMIZE = 6,
  MB_WINDOW_FULLSCREEN = 7,
  MB_WINDOW_RESTORE = 8,
};

static void mb_resize(NSWindow *window, CGFloat width, CGFloat height) {
  NSRect old = window.frame;
  NSRect frame = [window frameRectForContentRect:NSMakeRect(0, 0, width, height)];
  // 左上角不动
  frame.origin = NSMakePoint(NSMinX(old), NSMaxY(old) - NSHeight(frame));
  [window setFrame:frame display:YES];
}

static void mb_clamp_size(NSWindow *window) {
  NSSize size = mb_content_screen_rect(window).size;
  NSSize min = window.contentMinSize;
  NSSize max = window.contentMaxSize;
  CGFloat width = MAX(MIN(size.width, max.width), min.width);
  CGFloat height = MAX(MIN(size.height, max.height), min.height);
  if (width != size.width || height != size.height) {
    mb_resize(window, width, height);
  }
}

static void mb_toggle_fullscreen(NSWindow *window) {
  mb_set_transition(window, YES);
  [window toggleFullScreen:nil];
}

void gpui_mbt_macos_window_command(uint64_t ns_view, int32_t op, double a, double b) {
  @autoreleasepool {
    NSWindow *window = mb_window(ns_view);
    if (window == nil) {
      return;
    }
    BOOL fullscreen = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
    switch (op) {
    case MB_WINDOW_MOVE:
      if (!fullscreen) {
        [window setFrameTopLeftPoint:NSMakePoint(a, mb_desktop_height() - b)];
      }
      break;
    case MB_WINDOW_RESIZE:
      if (!fullscreen) {
        mb_resize(window, MAX(a, 1), MAX(b, 1));
      }
      break;
    case MB_WINDOW_MIN_SIZE:
      window.contentMinSize = NSMakeSize(MAX(a, 0), MAX(b, 0));
      if (!fullscreen) {
        mb_clamp_size(window);
      }
      break;
    case MB_WINDOW_MAX_SIZE:
      // 不大于 0 表示没有限制
      window.contentMaxSize = NSMakeSize(a > 0 ? a : FLT_MAX, b > 0 ? b : FLT_MAX);
      if (!fullscreen) {
        mb_clamp_size(window);
      }
      break;
    case MB_WINDOW_ON_TOP:
      window.level = a != 0 ? NSFloatingWindowLevel : NSNormalWindowLevel;
      break;
    case MB_WINDOW_MINIMIZE:
      if (!fullscreen) {
        [window miniaturize:nil];
      }
      break;
    case MB_WINDOW_MAXIMIZE:
      if (window.miniaturized) {
        [window deminiaturize:nil];
      }
      if (!fullscreen && !mb_is_zoomed(window)) {
        if (window.styleMask & NSWindowStyleMaskResizable) {
          [window zoom:nil];
        } else if (window.screen != nil) {
          [window setFrame:window.screen.visibleFrame display:YES];
        }
      }
      break;
    case MB_WINDOW_FULLSCREEN:
      if (window.miniaturized) {
        [window deminiaturize:nil];
      }
      if (fullscreen != (a != 0)) {
        mb_toggle_fullscreen(window);
      }
      break;
    case MB_WINDOW_RESTORE:
      if (window.miniaturized) {
        [window deminiaturize:nil];
      } else if (fullscreen) {
        mb_toggle_fullscreen(window);
      } else if ((window.styleMask & NSWindowStyleMaskResizable) && window.isZoomed) {
        [window zoom:nil];
      }
      break;
    }
  }
}

// ---- 窗口种类 ----

enum {
  MB_KIND_NORMAL = 0,
  MB_KIND_FLOATING = 1,
  // 点它也不抢焦点的浮动面板
  MB_KIND_FLOATING_PASSIVE = 2,
  MB_KIND_MODAL = 3,
  MB_KIND_POPUP = 4,
  // 超出窗口的弹层（ui/popup_surface.mbt），画面透明、没有系统阴影
  MB_KIND_SURFACE = 5,
};

// 创建之后、显示之前按种类设置窗口。
void gpui_mbt_macos_setup_window(uint64_t ns_view, int32_t kind, int32_t on_top, int32_t transparent) {
  @autoreleasepool {
    NSWindow *window = mb_window(ns_view);
    if (window == nil) {
      return;
    }
    if (on_top) {
      window.level = NSFloatingWindowLevel;
    }
    if (transparent) {
      window.opaque = NO;
      window.backgroundColor = [NSColor clearColor];
    }
    if (kind == MB_KIND_NORMAL) {
      return;
    }
    window.excludedFromWindowsMenu = YES;
    // 父窗口全屏时也能显示在它上面
    window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenAuxiliary;
    if ([window isKindOfClass:[NSPanel class]]) {
      // 面板默认在应用退到后台时隐藏
      window.hidesOnDeactivate = NO;
    }
    switch (kind) {
    case MB_KIND_FLOATING:
    case MB_KIND_FLOATING_PASSIVE:
      window.level = NSFloatingWindowLevel;
      [window standardWindowButton:NSWindowMiniaturizeButton].enabled = NO;
      break;
    case MB_KIND_MODAL:
      [window standardWindowButton:NSWindowMiniaturizeButton].enabled = NO;
      break;
    default:
      // 保留创建时的 NonactivatingPanel
      window.styleMask = NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel;
      window.collectionBehavior |=
          NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle;
      window.animationBehavior = NSWindowAnimationBehaviorNone;
      window.level = NSPopUpMenuWindowLevel;
      window.hasShadow = kind == MB_KIND_POPUP && !transparent;
      break;
    }
    if (kind != MB_KIND_FLOATING && kind != MB_KIND_MODAL) {
      mb_key_control(window).mbwKeyBlocked = YES;
    }
  }
}

// 显示窗口。`parent` 不为 0 时挂在它上面：跟着它移动，始终在它前面。
void gpui_mbt_macos_show_window(uint64_t ns_view, uint64_t parent, int32_t activate) {
  @autoreleasepool {
    NSWindow *window = mb_window(ns_view);
    NSWindow *owner = parent != 0 ? mb_window(parent) : nil;
    if (owner != nil && window.parentWindow != owner) {
      // 挂上去时系统会把子窗口改到父窗口的层级
      NSInteger level = MAX(window.level, owner.level);
      [owner addChildWindow:window ordered:NSWindowAbove];
      window.level = level;
    }
    if (activate) {
      [window makeKeyAndOrderFront:nil];
    } else if (owner == nil) {
      [window orderFront:nil];
    }
  }
}

// 收起窗口，和父窗口脱开。
void gpui_mbt_macos_hide_window(uint64_t ns_view) {
  @autoreleasepool {
    NSWindow *window = mb_window(ns_view);
    [window.parentWindow removeChildWindow:window];
    [window orderOut:nil];
  }
}

// 被模态子窗口挡住的窗口不能成为键盘窗口：点它时焦点留在子窗口上。
void gpui_mbt_macos_block_window(uint64_t ns_view, int32_t blocked) {
  mb_key_control(mb_window(ns_view)).mbwKeyBlocked = blocked != 0;
}

// ---- 弹层窗口 ----

// 按父窗口内容区的坐标（左上角为原点）摆放弹层窗口。
void gpui_mbt_macos_place_surface(uint64_t ns_view, uint64_t parent, double x, double y,
                                  double width, double height) {
  @autoreleasepool {
    NSWindow *window = mb_window(ns_view);
    NSRect content = mb_content_screen_rect(mb_window(parent));
    NSRect frame = NSMakeRect(NSMinX(content) + x, NSMaxY(content) - y - height, width, height);
    if (!NSEqualRects(window.frame, frame)) {
      [window setFrame:frame display:NO];
    }
  }
}

// 不接收鼠标的弹层（提示气泡）让事件落到它下面的窗口上。
void gpui_mbt_macos_surface_interactive(uint64_t ns_view, int32_t interactive) {
  mb_window(ns_view).ignoresMouseEvents = interactive == 0;
}

// 鼠标指针下面最上层的窗口；是本应用的窗口时返回它的内容视图，否则返回 0。
uint64_t gpui_mbt_macos_view_under_mouse(void) {
  @autoreleasepool {
    NSInteger number = [NSWindow windowNumberAtPoint:[NSEvent mouseLocation]
                        belowWindowWithWindowNumber:0];
    NSWindow *window = [NSApp windowWithWindowNumber:number];
    return (uint64_t)(uintptr_t)window.contentView;
  }
}
#endif
