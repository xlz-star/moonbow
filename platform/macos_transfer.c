#ifdef __APPLE__
// macOS：多格式剪贴板、文件对话框、拖到别的应用、键盘布局。和 MoonBit 的接口见 `desktop_io.mbt`，
// Windows、Linux 的实现在 `windows_io.h.inc`、`linux_io.h.inc`。都在主线程调用。
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#include <stdint.h>
#include <string.h>

#include "moonbit.h"
#include "macos_host.h"

static moonbit_bytes_t io_bytes(NSData *data) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)data.length, 0);
  if (data.length > 0) {
    memcpy(out, data.bytes, data.length);
  }
  return out;
}

// ---- 要写进剪贴板或拖出去的内容 ----

// 种类和 `desktop_io.mbt` 的 `put_item` 一致
enum { IO_TEXT, IO_HTML, IO_PNG, IO_FILE, IO_CUSTOM, IO_PROMISE, IO_PREVIEW };

// 应用内拖回来时靠它认出是自己的拖放，窗口也为它登记（见 vendor/window/macos/native_appkit_window.m）
static NSString *const io_drag_type = @"dev.moonbow.drag";

static NSMutableDictionary<NSPasteboardType, NSData *> *io_data;
static NSMutableArray<NSString *> *io_files;
static NSMutableArray<NSString *> *io_promises;
static NSData *io_preview;

void gpui_io_item_reset(void) {
  [io_data release];
  [io_files release];
  [io_promises release];
  [io_preview release];
  io_data = [[NSMutableDictionary alloc] init];
  io_files = [[NSMutableArray alloc] init];
  io_promises = [[NSMutableArray alloc] init];
  io_preview = nil;
}

// `name` 是自定义格式名、文件路径或承诺的文件名，以 NUL 结尾
void gpui_io_item_put(int32_t kind, moonbit_bytes_t name, moonbit_bytes_t data) {
  @autoreleasepool {
    NSData *value = [NSData dataWithBytes:data length:Moonbit_array_length(data)];
    NSString *text = gpui_mbt_ns_string(name);
    switch (kind) {
    case IO_TEXT: io_data[NSPasteboardTypeString] = value; break;
    case IO_HTML: io_data[NSPasteboardTypeHTML] = value; break;
    case IO_PNG: io_data[NSPasteboardTypePNG] = value; break;
    case IO_FILE: [io_files addObject:text]; break;
    case IO_CUSTOM: io_data[text] = value; break;
    case IO_PROMISE: [io_promises addObject:text]; break;
    case IO_PREVIEW: io_preview = [value retain]; break;
    default: break;
    }
  }
}

// 剪贴板项：每个文件一项，其余格式放在第一项里
static NSArray<NSPasteboardItem *> *io_items(void) {
  NSMutableArray<NSPasteboardItem *> *items = [NSMutableArray array];
  for (NSString *path in io_files) {
    NSPasteboardItem *item = [[[NSPasteboardItem alloc] init] autorelease];
    [item setString:[NSURL fileURLWithPath:path].absoluteString forType:NSPasteboardTypeFileURL];
    [items addObject:item];
  }
  if (io_data.count > 0) {
    if (items.count == 0) {
      [items addObject:[[[NSPasteboardItem alloc] init] autorelease]];
    }
    for (NSPasteboardType type in io_data) {
      [items[0] setData:io_data[type] forType:type];
    }
  }
  return items;
}

// ---- 剪贴板 ----

// 返回错误信息，成功时为空
moonbit_bytes_t gpui_io_clipboard_write(void) {
  @autoreleasepool {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    BOOL written = [pasteboard writeObjects:io_items()];
    gpui_io_item_reset();
    return written ? moonbit_empty_int8_array
                   : gpui_mbt_bytes_from_string(@"系统没有接受剪贴板的内容");
  }
}

static BOOL io_system_type(NSString *type) {
  for (NSString *prefix in @[ @"public.", @"com.apple.", @"dyn.", @"NS", @"Apple ", @"CorePasteboard" ]) {
    if ([type hasPrefix:prefix]) {
      return YES;
    }
  }
  return NO;
}

// 剪贴板里的格式，一行一个：`text`、`html`、`image`、`files`，其余是 `custom:格式名`
moonbit_bytes_t gpui_io_clipboard_formats(void) {
  @autoreleasepool {
    NSArray<NSPasteboardType> *types = [NSPasteboard generalPasteboard].types;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if ([types containsObject:NSPasteboardTypeString]) [names addObject:@"text"];
    if ([types containsObject:NSPasteboardTypeHTML]) [names addObject:@"html"];
    NSArray<NSString *> *images = [NSImage imageTypes];
    BOOL files = [types containsObject:NSPasteboardTypeFileURL];
    // 复制文件时访达会附上文件图标，那不是图片内容
    if (!files && [types firstObjectCommonWithArray:images] != nil) [names addObject:@"image"];
    if (files) [names addObject:@"files"];
    for (NSPasteboardType type in types) {
      if (!io_system_type(type) && ![images containsObject:type]) {
        [names addObject:[@"custom:" stringByAppendingString:type]];
      }
    }
    return gpui_mbt_bytes_from_string([names componentsJoinedByString:@"\n"]);
  }
}

// 没有这种格式时返回长度为 0 的 Bytes，有时第一个字节是 1，后面是内容
static moonbit_bytes_t io_read(NSPasteboardType type) {
  NSData *data = [[NSPasteboard generalPasteboard] dataForType:type];
  if (data == nil) {
    return moonbit_empty_int8_array;
  }
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)data.length + 1, 1);
  memcpy(out + 1, data.bytes, data.length);
  return out;
}

moonbit_bytes_t gpui_io_clipboard_html(void) {
  @autoreleasepool {
    return io_read(NSPasteboardTypeHTML);
  }
}

moonbit_bytes_t gpui_io_clipboard_custom(moonbit_bytes_t name) {
  @autoreleasepool {
    return io_read(gpui_mbt_ns_string(name));
  }
}

// ---- 文件对话框 ----

// 几种文件类型时放在对话框底部的下拉框
@interface MoonbowTypePopup : NSObject {
 @public
  NSSavePanel *panel;  // 不持有，面板持有它
  NSArray<NSArray<UTType *> *> *types;
}
- (void)select:(NSPopUpButton *)sender;
@end

@implementation MoonbowTypePopup
- (void)dealloc {
  [types release];
  [super dealloc];
}
- (void)select:(NSPopUpButton *)sender {
  panel.allowedContentTypes = types[sender.indexOfSelectedItem];
}
@end

static NSArray<UTType *> *io_content_types(NSArray<NSString *> *extensions) {
  NSMutableArray<UTType *> *types = [NSMutableArray array];
  for (NSString *extension in extensions) {
    UTType *type = [UTType typeWithFilenameExtension:extension];
    if (type != nil) [types addObject:type];
  }
  return types;
}

static void io_set_filters(NSSavePanel *panel, NSArray<NSDictionary *> *filters) {
  if (filters.count == 0) {
    return;
  }
  NSMutableArray<NSArray<UTType *> *> *types = [NSMutableArray array];
  for (NSDictionary *filter in filters) {
    [types addObject:io_content_types(filter[@"extensions"])];
  }
  panel.allowedContentTypes = types[0];
  if (filters.count == 1) {
    return;
  }
  MoonbowTypePopup *target = [[[MoonbowTypePopup alloc] init] autorelease];
  target->panel = panel;
  target->types = [types copy];
  NSPopUpButton *popup = [[[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 8, 260, 26) pullsDown:NO] autorelease];
  for (NSDictionary *filter in filters) {
    // `addItemWithTitle:` 会去掉重名的项，直接加菜单项
    [popup.menu addItemWithTitle:filter[@"name"] action:nil keyEquivalent:@""];
  }
  popup.target = target;
  popup.action = @selector(select:);
  popup.accessibilityLabel = filters[0][@"name"];
  objc_setAssociatedObject(panel, @selector(select:), target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  NSView *accessory = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 42)] autorelease];
  [accessory addSubview:popup];
  panel.accessoryView = accessory;
  if ([panel isKindOfClass:[NSOpenPanel class]]) {
    ((NSOpenPanel *)panel).accessoryViewDisclosed = YES;
  }
}

// 参数是 JSON：kind（open、open_many、folder、folders、save）、title、directory、name、filters
static NSSavePanel *io_make_panel(moonbit_bytes_t json) {
  NSDictionary *request = gpui_mbt_parse_json(json);
  if (request == nil) {
    return nil;
  }
  NSString *kind = request[@"kind"];
  NSSavePanel *panel;
  if ([kind isEqualToString:@"save"]) {
    panel = [NSSavePanel savePanel];
    NSString *name = request[@"name"];
    if (name.length > 0) panel.nameFieldStringValue = name;
    panel.canCreateDirectories = YES;
  } else {
    NSOpenPanel *open = [NSOpenPanel openPanel];
    BOOL folders = [kind hasPrefix:@"folder"];
    open.canChooseDirectories = folders;
    open.canChooseFiles = !folders;
    open.canCreateDirectories = folders;
    open.allowsMultipleSelection = [kind isEqualToString:@"open_many"] || [kind isEqualToString:@"folders"];
    panel = open;
  }
  NSString *title = request[@"title"];
  if (title.length > 0) {
    panel.title = title;
    // 附着在窗口上时没有标题栏，标题显示成说明文字
    panel.message = title;
  }
  NSString *directory = request[@"directory"];
  if (directory.length > 0) {
    panel.directoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
  }
  if (![kind hasPrefix:@"folder"]) {
    io_set_filters(panel, request[@"filters"]);
  }
  return panel;
}

// 结果：第一个字节 0 取消、1 选中、2 不可用；选中时后面是以 NUL 结尾的各个路径
static NSData *io_panel_result(NSSavePanel *panel, NSModalResponse response) {
  NSMutableData *out = [NSMutableData data];
  char status = response == NSModalResponseOK ? 1 : 0;
  [out appendBytes:&status length:1];
  if (status == 1) {
    NSArray<NSURL *> *urls = [panel isKindOfClass:[NSOpenPanel class]] ? ((NSOpenPanel *)panel).URLs : @[ panel.URL ];
    for (NSURL *url in urls) {
      const char *path = (url.filePathURL.path ?: url.path).UTF8String;
      if (path != NULL) [out appendBytes:path length:strlen(path) + 1];
    }
  }
  return out;
}

static moonbit_bytes_t io_unavailable(void) {
  return moonbit_make_bytes(1, 2);
}

// 阻塞到选完
moonbit_bytes_t gpui_io_dialog_run(moonbit_bytes_t json) {
  @autoreleasepool {
    NSSavePanel *panel = io_make_panel(json);
    if (panel == nil) {
      return io_unavailable();
    }
    NSModalResponse response = [panel runModal];
    return io_bytes(io_panel_result(panel, response));
  }
}

static NSMutableDictionary<NSNumber *, NSSavePanel *> *io_panels;
static NSMutableDictionary<NSNumber *, NSData *> *io_results;

// 附着在窗口上打开，立即返回。选完后投递 `file_dialog` 事件，内容是 `id`，再用
// `gpui_io_dialog_result` 取结果。返回 0 表示打不开
int32_t gpui_io_dialog_open(int32_t id, uint64_t window, moonbit_bytes_t json) {
  @autoreleasepool {
    NSWindow *owner = ((NSView *)(uintptr_t)window).window;
    NSSavePanel *panel = owner == nil ? nil : io_make_panel(json);
    if (panel == nil) {
      return 0;
    }
    if (io_panels == nil) {
      io_panels = [[NSMutableDictionary alloc] init];
      io_results = [[NSMutableDictionary alloc] init];
    }
    NSNumber *key = @(id);
    io_panels[key] = panel;
    [panel beginSheetModalForWindow:owner
                  completionHandler:^(NSModalResponse response) {
                    // 已经被 `gpui_io_dialog_close` 关掉的不再报告
                    if (io_panels[key] != nil) {
                      io_results[key] = io_panel_result(panel, response);
                      [io_panels removeObjectForKey:key];
                      gpui_mbt_host_post(@"file_dialog", key.stringValue);
                    }
                  }];
    return 1;
  }
}

moonbit_bytes_t gpui_io_dialog_result(int32_t id) {
  @autoreleasepool {
    NSData *result = [[io_results[@(id)] retain] autorelease];
    [io_results removeObjectForKey:@(id)];
    return result == nil ? io_unavailable() : io_bytes(result);
  }
}

void gpui_io_dialog_close(int32_t id) {
  @autoreleasepool {
    NSSavePanel *panel = [[io_panels[@(id)] retain] autorelease];
    [io_panels removeObjectForKey:@(id)];
    [io_results removeObjectForKey:@(id)];
    if (panel != nil) {
      [panel cancel:nil];
    }
  }
}

// ---- 拖到别的应用 ----

typedef int32_t (*io_promise_caller)(void *closure, int32_t index);
static io_promise_caller io_promise_call;
static void *io_promise_closure;
static NSData *io_promise_data;

// 接收方来取承诺的文件时同步调用 MoonBit 生成内容：成功返回 1，内容事先用 `gpui_io_promise_data` 交出
void gpui_io_install_promise(io_promise_caller caller, void *closure) {
  io_promise_call = caller;
  io_promise_closure = closure;
}

void gpui_io_promise_data(moonbit_bytes_t data) {
  [io_promise_data release];
  io_promise_data = [[NSData alloc] initWithBytes:data length:Moonbit_array_length(data)];
}

@interface MoonbowFilePromise : NSFilePromiseProvider
@end

@implementation MoonbowFilePromise
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
  return [[super writableTypesForPasteboard:pasteboard] arrayByAddingObject:io_drag_type];
}
- (NSPasteboardWritingOptions)writingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard {
  return [type isEqualToString:io_drag_type] ? 0 : [super writingOptionsForType:type pasteboard:pasteboard];
}
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
  return [type isEqualToString:io_drag_type] ? [NSData data] : [super pasteboardPropertyListForType:type];
}
@end

// 一次拖动的来源，系统在拖动期间持有它，承诺的文件写完之前由各个 provider 的关联对象持有
@interface MoonbowDragSource : NSObject <NSDraggingSource, NSFilePromiseProviderDelegate> {
 @public
  NSArray<NSString *> *promises;
  BOOL allowMove;
}
@end

@implementation MoonbowDragSource
- (void)dealloc {
  [promises release];
  [super dealloc];
}

// 窗口库据此认出是自己的拖放，内容不是文件时也接受
- (BOOL)moonbowReturnsToWindow {
  return YES;
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session
    sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
  if (context == NSDraggingContextWithinApplication || allowMove) {
    return NSDragOperationCopy | NSDragOperationMove | NSDragOperationGeneric | NSDragOperationDelete;
  }
  return NSDragOperationCopy;
}

- (void)draggingSession:(NSDraggingSession *)session
           endedAtPoint:(NSPoint)point
              operation:(NSDragOperation)operation {
  NSString *result = @"cancelled";
  if (operation & (NSDragOperationMove | NSDragOperationDelete)) {
    result = @"moved";
  } else if (operation != NSDragOperationNone) {
    result = @"copied";
  }
  gpui_mbt_host_post(@"drag_out", result);
}

- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type {
  return promises[[provider.userInfo integerValue]];
}

- (NSOperationQueue *)operationQueueForFilePromiseProvider:(NSFilePromiseProvider *)provider {
  return [NSOperationQueue mainQueue];
}

- (void)filePromiseProvider:(NSFilePromiseProvider *)provider
          writePromiseToURL:(NSURL *)url
          completionHandler:(void (^)(NSError *))done {
  int32_t index = [provider.userInfo intValue];
  NSError *error = nil;
  if (io_promise_call == NULL || io_promise_call(io_promise_closure, index) == 0) {
    // 原因已经由 MoonBit 报告给应用
    error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
  } else if (![io_promise_data writeToURL:url options:NSDataWritingAtomic error:&error]) {
    gpui_mbt_host_post(@"drag_file_failed",
                       [NSString stringWithFormat:@"%d\t%@", index, error.localizedDescription]);
  }
  [io_promise_data release];
  io_promise_data = nil;
  done(error);
}
@end

static UTType *io_type_of_name(NSString *name) {
  return [UTType typeWithFilenameExtension:name.pathExtension] ?: UTTypeData;
}

static NSFilePromiseProvider *io_provider(MoonbowDragSource *source, NSInteger index) {
  NSString *type = io_type_of_name(source->promises[index]).identifier;
  NSFilePromiseProvider *provider = [[[MoonbowFilePromise alloc] initWithFileType:type delegate:source] autorelease];
  provider.userInfo = @(index);
  // `delegate` 是弱引用，拖动结束后接收方才来取文件时来源还要在
  objc_setAssociatedObject(provider, io_drag_type, source, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return provider;
}

static NSDraggingItem *io_dragging_item(id<NSPasteboardWriting> writer, NSImage *image, NSRect frame) {
  NSDraggingItem *item = [[[NSDraggingItem alloc] initWithPasteboardWriter:writer] autorelease];
  [item setDraggingFrame:frame contents:image];
  return item;
}

// 拖动项和它们的图：给了预览图时画在第一项上，其余项不画；没有时文件用图标，文字用文字文件的图标
static NSArray<NSDraggingItem *> *io_dragging_items(MoonbowDragSource *source, NSImage *preview, NSRect frame) {
  NSMutableArray<NSDraggingItem *> *items = [NSMutableArray array];
  NSArray<NSPasteboardItem *> *contents = io_items();
  if (contents.count > 0) {
    [contents[0] setData:[NSData data] forType:io_drag_type];
  }
  NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
  for (NSUInteger i = 0; i < contents.count; i++) {
    NSImage *icon = i < io_files.count ? [workspace iconForFile:io_files[i]] : [workspace iconForContentType:UTTypePlainText];
    [items addObject:io_dragging_item(contents[i], preview ? (items.count ? nil : preview) : icon, frame)];
  }
  for (NSUInteger i = 0; i < source->promises.count; i++) {
    NSImage *icon = [workspace iconForContentType:io_type_of_name(source->promises[i])];
    [items addObject:io_dragging_item(io_provider(source, i), preview ? (items.count ? nil : preview) : icon, frame)];
  }
  return items;
}

// 开始拖动，`window` 是内容视图，尺寸和热点是逻辑像素。返回 0 表示没有开始（左键已经松开，或没有内容）
int32_t gpui_io_drag_start(uint64_t window, int32_t allow_move, double width, double height,
                           double hot_x, double hot_y) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)window;
    if (view.window == nil || ([NSEvent pressedMouseButtons] & 1) == 0) {
      return 0;
    }
    NSPoint at = view.window.mouseLocationOutsideOfEventStream;
    NSEvent *event = NSApp.currentEvent;
    if (event.type != NSEventTypeLeftMouseDragged || event.window != view.window) {
      event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
                                 location:at
                            modifierFlags:[NSEvent modifierFlags]
                                timestamp:[NSProcessInfo processInfo].systemUptime
                             windowNumber:view.window.windowNumber
                                  context:nil
                              eventNumber:0
                               clickCount:1
                                 pressure:1];
    }
    NSImage *preview = io_preview == nil ? nil : [[[NSImage alloc] initWithData:io_preview] autorelease];
    if (preview == nil) {
      width = height = 48;
      hot_x = hot_y = 24;
    } else {
      preview.size = NSMakeSize(width, height);
    }
    NSPoint p = [view convertPoint:event.locationInWindow fromView:nil];
    NSRect frame = NSMakeRect(p.x - hot_x, view.isFlipped ? p.y - hot_y : p.y - (height - hot_y), width, height);
    MoonbowDragSource *source = [[[MoonbowDragSource alloc] init] autorelease];
    source->promises = [io_promises copy];
    source->allowMove = allow_move != 0;
    NSArray<NSDraggingItem *> *items = io_dragging_items(source, preview, frame);
    gpui_io_item_reset();
    if (items.count == 0) {
      return 0;
    }
    NSDraggingSession *session = [view beginDraggingSessionWithItems:items event:event source:source];
    // 系统对来源只有弱引用
    objc_setAssociatedObject(session, io_drag_type, source, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    session.animatesToStartingPositionsOnCancelOrFail = YES;
    return 1;
  }
}

// 系统拖放由 AppKit 驱动，窗口关闭后自己结束
void gpui_io_drag_cancel(uint64_t window) { (void)window; }

// ---- 键盘布局 ----

// `标识\n显示名`；拿不到时为空
moonbit_bytes_t gpui_io_keyboard_layout(void) {
  @autoreleasepool {
    // 用着输入法时返回输入法底下的键盘布局
    TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
    if (source == NULL) {
      return moonbit_empty_int8_array;
    }
    NSString *identifier = (NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceID);
    NSString *name = (NSString *)TISGetInputSourceProperty(source, kTISPropertyLocalizedName);
    moonbit_bytes_t out =
        identifier == nil ? moonbit_empty_int8_array
                          : gpui_mbt_bytes_from_string([NSString stringWithFormat:@"%@\n%@", identifier, name ?: identifier]);
    CFRelease(source);
    return out;
  }
}

// 布局变化时投递 `keyboard_layout` 事件
void gpui_io_observe_keyboard_layout(void) {
  static BOOL installed;
  if (installed) {
    return;
  }
  installed = YES;
  [[NSDistributedNotificationCenter defaultCenter]
      addObserverForName:(NSString *)kTISNotifySelectedKeyboardInputSourceChanged
                  object:nil
                   queue:[NSOperationQueue mainQueue]
              usingBlock:^(NSNotification *note) {
                gpui_mbt_host_post(@"keyboard_layout", @"");
              }];
}
#endif
