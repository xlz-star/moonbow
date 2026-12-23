#ifdef __APPLE__
// 应用菜单栏（NSMenu）和状态栏托盘（NSStatusItem）。
//
// MoonBit 一侧把解析后的菜单（`ui` 的 `ResolvedMenuItem`）序列化成 JSON 交过来，这里
// 翻译成 AppKit 的控件；用户选中菜单项、点击托盘图标时只往宿主事件队列里投递事件
// （`menu`、`tray_menu`、`tray_click`），由 MoonBit 在 `about_to_wait` 里取走处理，AppKit
// 的回调里不执行 MoonBit 代码。
//
// 菜单项的 JSON：
//   id, kind（normal | separator | submenu）, label, enabled, checked,
//   standard（标准项的名字或 null）, native（标准项交给系统）,
//   key（快捷键的字符）, mods（NSEventModifierFlags 的数值）, children
//
// 菜单的结构（编号、种类、层次）没变时只更新标题、可用、勾选和快捷键，不重建，这样菜单
// 打开着的时候不会被换掉。
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include "macos_host.h"

static const void *mb_enabled_key = &mb_enabled_key;
static const void *mb_native_key = &mb_native_key;

// source：0 菜单栏，1 托盘菜单
@interface MBMenuTarget : NSObject <NSMenuItemValidation>
- (void)menuItemSelected:(NSMenuItem *)item;
- (void)trayClicked:(id)sender;
@end

static MBMenuTarget *mb_target;
static NSMutableDictionary<NSString *, NSMenuItem *> *mb_bar_items;
static NSString *mb_bar_signature;
static NSStatusItem *mb_status_item;
static NSMenu *mb_tray_menu;
static NSMutableDictionary<NSString *, NSMenuItem *> *mb_tray_items;
static NSString *mb_tray_signature;
static BOOL mb_tray_clickable;

@implementation MBMenuTarget
- (void)menuItemSelected:(NSMenuItem *)item {
  NSString *identifier = item.representedObject;
  if (identifier.length == 0) {
    return;
  }
  gpui_mbt_host_post(item.tag == 1 ? @"tray_menu" : @"menu", identifier);
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
  NSNumber *enabled = objc_getAssociatedObject(item, mb_enabled_key);
  return enabled == nil ? YES : enabled.boolValue;
}

- (void)trayClicked:(id)sender {
  NSEvent *event = NSApp.currentEvent;
  BOOL right = event.type == NSEventTypeRightMouseUp ||
               (event.modifierFlags & NSEventModifierFlagControl) != 0;
  if (mb_tray_clickable && !right) {
    gpui_mbt_host_post(@"tray_click", @"left");
    return;
  }
  if (mb_tray_menu.numberOfItems > 0) {
    // 点击回调和菜单都有：右键弹菜单。临时挂上菜单让系统在图标下面弹出
    mb_status_item.menu = mb_tray_menu;
    [mb_status_item.button performClick:nil];
    mb_status_item.menu = nil;
  } else {
    gpui_mbt_host_post(@"tray_click", right ? @"right" : @"left");
  }
}
@end

static MBMenuTarget *mb_menu_target(void) {
  if (mb_target == nil) {
    mb_target = [[MBMenuTarget alloc] init];
  }
  return mb_target;
}

// 标准项：系统的选择器、默认快捷键。名字和 `ui` 的 `StandardMenuItem` 一一对应。
typedef struct {
  const char *name;
  const char *action;  // 选择器名；NULL 表示不是交给系统的标准项
  const char *key;
  NSEventModifierFlags mods;
} MBStandard;

static const MBStandard mb_standards[] = {
    {"about", "orderFrontStandardAboutPanel:", "", 0},
    {"services", NULL, "", 0},
    {"hide", "hide:", "h", NSEventModifierFlagCommand},
    {"hide_others", "hideOtherApplications:", "h",
     NSEventModifierFlagCommand | NSEventModifierFlagOption},
    {"show_all", "unhideAllApplications:", "", 0},
    {"quit", "terminate:", "q", NSEventModifierFlagCommand},
    {"undo", NULL, "z", NSEventModifierFlagCommand},
    {"redo", NULL, "z", NSEventModifierFlagCommand | NSEventModifierFlagShift},
    {"cut", NULL, "x", NSEventModifierFlagCommand},
    {"copy", NULL, "c", NSEventModifierFlagCommand},
    {"paste", NULL, "v", NSEventModifierFlagCommand},
    {"select_all", NULL, "a", NSEventModifierFlagCommand},
    {"minimize", "performMiniaturize:", "m", NSEventModifierFlagCommand},
    {"zoom", "performZoom:", "", 0},
    {"fullscreen", "toggleFullScreen:", "f",
     NSEventModifierFlagCommand | NSEventModifierFlagControl},
    {"close_window", "performClose:", "w", NSEventModifierFlagCommand},
    {"bring_all_to_front", "arrangeInFront:", "", 0},
};

static const MBStandard *mb_standard(NSString *name) {
  if (![name isKindOfClass:[NSString class]]) {
    return NULL;
  }
  for (size_t i = 0; i < sizeof(mb_standards) / sizeof(mb_standards[0]); i++) {
    if ([name isEqualToString:@(mb_standards[i].name)]) {
      return &mb_standards[i];
    }
  }
  return NULL;
}

static NSString *mb_string(id value) {
  return [value isKindOfClass:[NSString class]] ? value : @"";
}

static BOOL mb_bool(id value, BOOL fallback) {
  return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : fallback;
}

// 菜单的结构签名：编号、种类、标准项、层次。签名相同才原地更新。
static void mb_signature(NSArray *items, NSMutableString *out) {
  for (NSDictionary *item in items) {
    [out appendFormat:@"%@|%@|%@|%d(", mb_string(item[@"id"]), mb_string(item[@"kind"]),
                      mb_string(item[@"standard"]), mb_bool(item[@"native"], NO)];
    mb_signature(item[@"children"], out);
    [out appendString:@")"];
  }
}

static void mb_apply(NSMenuItem *item, NSDictionary *d, const MBStandard *standard) {
  NSString *label = mb_string(d[@"label"]);
  item.title = label;
  BOOL native = mb_bool(d[@"native"], NO);
  objc_setAssociatedObject(item, mb_enabled_key, @(mb_bool(d[@"enabled"], YES)),
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (!native) {
    item.enabled = mb_bool(d[@"enabled"], YES);
  }
  item.state = mb_bool(d[@"checked"], NO) ? NSControlStateValueOn : NSControlStateValueOff;
  NSString *key = mb_string(d[@"key"]);
  NSEventModifierFlags mods = [d[@"mods"] unsignedIntegerValue];
  if (key.length == 0 && standard != NULL) {
    key = @(standard->key);
    mods = standard->mods;
  }
  item.keyEquivalent = key;
  item.keyEquivalentModifierMask = key.length > 0 ? mods : 0;
  if (item.submenu != nil) {
    item.submenu.title = label;
  }
}

static NSMenu *mb_build_menu(NSArray *items, NSString *title, NSInteger source,
                             NSMutableDictionary<NSString *, NSMenuItem *> *registry);

static NSMenuItem *mb_build_item(NSDictionary *d, NSInteger source,
                                 NSMutableDictionary<NSString *, NSMenuItem *> *registry) {
  NSString *kind = mb_string(d[@"kind"]);
  if ([kind isEqualToString:@"separator"]) {
    return [NSMenuItem separatorItem];
  }
  NSString *identifier = mb_string(d[@"id"]);
  const MBStandard *standard = mb_standard(d[@"standard"]);
  NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:mb_string(d[@"label"])
                                                 action:NULL
                                          keyEquivalent:@""] autorelease];
  item.representedObject = identifier;
  item.tag = source;
  if ([kind isEqualToString:@"submenu"]) {
    NSMenu *submenu = mb_build_menu(d[@"children"], mb_string(d[@"label"]), source, registry);
    item.submenu = submenu;
  } else if (mb_bool(d[@"native"], NO) && standard != NULL && standard->action != NULL) {
    // 标准项交给系统：目标留空，沿响应链找（应用、窗口），系统自己判断可不可用
    item.action = NSSelectorFromString(@(standard->action));
    item.target = nil;
  } else if (standard != NULL && strcmp(standard->name, "services") == 0) {
    NSMenu *services = [[[NSMenu alloc] initWithTitle:@"Services"] autorelease];
    item.submenu = services;
    [NSApp setServicesMenu:services];
  } else {
    item.action = @selector(menuItemSelected:);
    item.target = mb_menu_target();
  }
  mb_apply(item, d, standard);
  if (identifier.length > 0) {
    registry[identifier] = item;
  }
  return item;
}

static NSMenu *mb_build_menu(NSArray *items, NSString *title, NSInteger source,
                             NSMutableDictionary<NSString *, NSMenuItem *> *registry) {
  NSMenu *menu = [[[NSMenu alloc] initWithTitle:title] autorelease];
  menu.autoenablesItems = YES;
  for (NSDictionary *d in items) {
    if (![d isKindOfClass:[NSDictionary class]]) {
      continue;
    }
    NSMenuItem *item = mb_build_item(d, source, registry);
    [menu addItem:item];
    if ([mb_string(d[@"kind"]) isEqualToString:@"submenu"]) {
      // 含“最小化”的子菜单是窗口菜单：系统往里面补窗口列表
      for (NSDictionary *child in d[@"children"]) {
        if ([mb_string(child[@"standard"]) isEqualToString:@"minimize"]) {
          [NSApp setWindowsMenu:item.submenu];
          break;
        }
      }
    }
  }
  return menu;
}

static void mb_update_items(NSArray *items,
                            NSDictionary<NSString *, NSMenuItem *> *registry) {
  for (NSDictionary *d in items) {
    NSString *identifier = mb_string(d[@"id"]);
    NSMenuItem *item = registry[identifier];
    if (item != nil) {
      mb_apply(item, d, mb_standard(d[@"standard"]));
    }
    mb_update_items(d[@"children"], registry);
  }
}

// 设置菜单栏；JSON 是菜单项数组，第一项是应用菜单（macOS 把它的标题换成应用名）。
void gpui_mbt_menu_set_bar(moonbit_bytes_t json) {
  @autoreleasepool {
    NSArray *items = gpui_mbt_parse_json(json);
    if (![items isKindOfClass:[NSArray class]]) {
      return;
    }
    NSMutableString *signature = [NSMutableString string];
    mb_signature(items, signature);
    if (mb_bar_signature != nil && [mb_bar_signature isEqualToString:signature]) {
      mb_update_items(items, mb_bar_items);
      return;
    }
    NSMutableDictionary *registry = [NSMutableDictionary dictionary];
    NSMenu *bar = mb_build_menu(items, @"", 0, registry);
    [NSApp setMainMenu:bar];
    [mb_bar_items release];
    mb_bar_items = [registry retain];
    [mb_bar_signature release];
    mb_bar_signature = [signature copy];
  }
}

// 恢复没有设置菜单栏时的状态：丢掉记录，系统默认的菜单由窗口库在启动时装好，这里不重建。
void gpui_mbt_menu_clear_bar(void) {
  [mb_bar_items release];
  mb_bar_items = nil;
  [mb_bar_signature release];
  mb_bar_signature = nil;
}

// ---- 托盘 ----

void gpui_mbt_tray_remove(void) {
  @autoreleasepool {
    if (mb_status_item != nil) {
      [[NSStatusBar systemStatusBar] removeStatusItem:mb_status_item];
      [mb_status_item release];
      mb_status_item = nil;
    }
    [mb_tray_menu release];
    mb_tray_menu = nil;
    [mb_tray_items release];
    mb_tray_items = nil;
    [mb_tray_signature release];
    mb_tray_signature = nil;
  }
}

// 托盘图标的 PNG 数据：图像比较大，不放进 JSON，由 `gpui_mbt_tray_set_image` 单独交来，
// 图标变化时先于 `gpui_mbt_tray_set` 调用。
static NSData *mb_tray_png;

void gpui_mbt_tray_set_image(moonbit_bytes_t png) {
  @autoreleasepool {
    [mb_tray_png release];
    mb_tray_png = [[NSData alloc] initWithBytes:png length:Moonbit_array_length(png)];
  }
}

static NSImage *mb_tray_image(NSDictionary *icon, NSString *tooltip) {
  NSString *kind = mb_string(icon[@"kind"]);
  if ([kind isEqualToString:@"image"]) {
    NSImage *image = mb_tray_png == nil ? nil : [[[NSImage alloc] initWithData:mb_tray_png] autorelease];
    if (image == nil) {
      return nil;
    }
    // 菜单栏图标高 18 点，按比例缩放
    NSSize size = image.size;
    if (size.height > 0) {
      image.size = NSMakeSize(size.width * 18.0 / size.height, 18.0);
    }
    image.template = mb_bool(icon[@"template"], YES);
    return image;
  }
  if ([kind isEqualToString:@"symbol"]) {
    NSImage *image = [NSImage imageWithSystemSymbolName:mb_string(icon[@"name"])
                               accessibilityDescription:tooltip];
    image.template = YES;
    return image;
  }
  return nil;
}

// 设置托盘图标；JSON 是 {id, icon, tooltip, title, clickable, menu}。
void gpui_mbt_tray_set(moonbit_bytes_t json) {
  @autoreleasepool {
    NSDictionary *d = gpui_mbt_parse_json(json);
    if (![d isKindOfClass:[NSDictionary class]]) {
      return;
    }
    if (mb_status_item == nil) {
      mb_status_item = [[[NSStatusBar systemStatusBar]
          statusItemWithLength:NSVariableStatusItemLength] retain];
    }
    NSStatusBarButton *button = mb_status_item.button;
    NSDictionary *icon = d[@"icon"];
    NSString *tooltip = mb_string(d[@"tooltip"]);
    NSString *title = mb_string(d[@"title"]);
    NSImage *image = [icon isKindOfClass:[NSDictionary class]] ? mb_tray_image(icon, tooltip) : nil;
    button.image = image;
    if (image == nil && [mb_string(icon[@"kind"]) isEqualToString:@"text"]) {
      title = [mb_string(icon[@"text"]) stringByAppendingString:title.length > 0
                                                                    ? [@" " stringByAppendingString:title]
                                                                    : @""];
    } else if (image == nil && [mb_string(icon[@"kind"]) isEqualToString:@"symbol"]) {
      // 系统没有这个符号：显示符号名
      title = mb_string(icon[@"name"]);
    }
    button.title = title;
    button.imagePosition = title.length > 0 && image != nil ? NSImageLeft : NSImageOnly;
    button.toolTip = tooltip.length > 0 ? tooltip : nil;
    mb_tray_clickable = mb_bool(d[@"clickable"], NO);

    NSArray *items = d[@"menu"];
    NSMutableString *signature = [NSMutableString string];
    mb_signature(items, signature);
    if (mb_tray_signature != nil && [mb_tray_signature isEqualToString:signature]) {
      mb_update_items(items, mb_tray_items);
    } else {
      NSMutableDictionary *registry = [NSMutableDictionary dictionary];
      NSMenu *menu = mb_build_menu(items, @"", 1, registry);
      [mb_tray_menu release];
      mb_tray_menu = [menu retain];
      [mb_tray_items release];
      mb_tray_items = [registry retain];
      [mb_tray_signature release];
      mb_tray_signature = [signature copy];
    }
    button.target = mb_menu_target();
    button.action = @selector(trayClicked:);
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    // 只有菜单、没有点击回调：交给系统，点击就弹出菜单
    mb_status_item.menu = (!mb_tray_clickable && mb_tray_menu.numberOfItems > 0) ? mb_tray_menu : nil;
  }
}
#endif
