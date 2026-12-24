#ifdef __APPLE__
// 读屏：把 MoonBit 一侧交来的语义树（`ui` 的 `TreeUpdate`，已翻译成 NSAccessibility 的角色
// 和属性）做成 `NSAccessibilityElement` 树，挂在窗口的内容视图下面。
//
// - 只在辅助技术访问时才生成：内容视图收到第一次无障碍查询（`accessibilityChildren`、
//   焦点、命中测试）时记下“有人要”，`about_to_wait` 里 MoonBit 读到后订阅
//   `Window::observe_accessibility`；VoiceOver 或开关控制开着时一直要；最近一次查询过去一分钟、
//   两者都没开，就不要了，MoonBit 取消订阅并释放整棵树。
// - 树是增量更新：节点按编号存在字典里，每次更新只替换变化的节点；子节点用编号引用，
//   被隐藏的节点在查询时跳过。
// - 边界按查询时的窗口位置换算成屏幕坐标，窗口移动不用重发。
// - 动作经 MoonBit 注册的回调同步执行（需要知道成败），文本参数通过 `gpui_mbt_ax_action_text`
//   取。回调在 AppKit 处理无障碍请求时调用，和别的输入事件一样在主线程。
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include "macos_host.h"

// 动作编码，和 `macos_accessibility.mbt` 的 `ax_action_*` 一致。
enum {
  MB_AX_PRESS = 0,
  MB_AX_FOCUS = 1,
  MB_AX_INCREMENT = 2,
  MB_AX_DECREMENT = 3,
  MB_AX_SET_NUMBER = 4,
  MB_AX_SET_TEXT = 5,
  MB_AX_SHOW_MENU = 6,
  MB_AX_CANCEL = 7,
  MB_AX_SCROLL_INTO_VIEW = 8,
  MB_AX_EXPAND = 9,
  MB_AX_COLLAPSE = 10,
  MB_AX_CUSTOM = 11,
};

typedef int32_t (*mb_ax_caller)(void *closure, uint64_t view, uint64_t node, int32_t code,
                                double number);
static mb_ax_caller mb_ax_call;
static void *mb_ax_closure;
static NSString *mb_ax_text;

void gpui_mbt_ax_install_action(mb_ax_caller caller, void *closure) {
  mb_ax_call = caller;
  mb_ax_closure = closure;
}

// 动作带的文字（设值）；`gpui_mbt_ax_perform` 调回调之前放进去。
moonbit_bytes_t gpui_mbt_ax_action_text(void) {
  return gpui_mbt_bytes_from_string(mb_ax_text ?: @"");
}

@class MBAXState;

@interface MBAXElement : NSAccessibilityElement {
 @public
  uint64_t nodeId;
  uint64_t parentId;
  MBAXState *state;  // 不持有
  NSDictionary *props;
  NSArray<NSNumber *> *childIds;
  BOOL dead;
}
@end

@interface MBAXState : NSObject {
 @public
  NSView *view;  // 不持有：状态挂在视图上，随视图释放
  NSMutableDictionary<NSNumber *, MBAXElement *> *elements;
  uint64_t rootId;
  uint64_t focusId;
  CFAbsoluteTime lastQuery;
  BOOL fed;
}
- (NSArray *)rootChildren;
- (MBAXElement *)elementAtScreenPoint:(NSPoint)point;
@end

static const void *mb_ax_state_key = &mb_ax_state_key;

static MBAXState *mb_ax_state(NSView *view, BOOL create) {
  MBAXState *state = objc_getAssociatedObject(view, mb_ax_state_key);
  if (state == nil && create) {
    state = [[[MBAXState alloc] init] autorelease];
    state->view = view;
    state->elements = [[NSMutableDictionary alloc] init];
    objc_setAssociatedObject(view, mb_ax_state_key, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  return state;
}

static NSString *mb_str(id value) {
  return [value isKindOfClass:[NSString class]] ? value : nil;
}

static BOOL mb_flag(id value, BOOL fallback) {
  return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : fallback;
}

@implementation MBAXState
- (void)dealloc {
  [elements release];
  [super dealloc];
}

- (BOOL)hidden:(MBAXElement *)element {
  return element == nil || element->dead || mb_flag(element->props[@"hidden"], NO);
}

- (NSArray *)childrenOf:(MBAXElement *)element {
  NSMutableArray *result = [NSMutableArray array];
  for (NSNumber *childId in element->childIds) {
    MBAXElement *child = elements[childId];
    if (![self hidden:child]) {
      [result addObject:child];
    }
  }
  return result;
}

- (NSArray *)rootChildren {
  lastQuery = CFAbsoluteTimeGetCurrent();
  MBAXElement *root = elements[@(rootId)];
  return root == nil ? @[] : [self childrenOf:root];
}

// 逻辑坐标（窗口左上角为原点）换成屏幕坐标的矩形。
- (NSRect)screenRect:(NSRect)logical {
  NSRect local = logical;
  if (!view.isFlipped) {
    local.origin.y = NSHeight(view.bounds) - NSMaxY(logical);
  }
  NSRect inWindow = [view convertRect:local toView:nil];
  return [view.window convertRectToScreen:inWindow];
}

- (MBAXElement *)deepestAt:(NSPoint)logical in:(NSArray *)candidates {
  for (MBAXElement *element in [candidates reverseObjectEnumerator]) {
    NSArray *frame = element->props[@"frame"];
    if (![frame isKindOfClass:[NSArray class]] || frame.count < 4) {
      continue;
    }
    NSRect rect = NSMakeRect([frame[0] doubleValue], [frame[1] doubleValue],
                             [frame[2] doubleValue], [frame[3] doubleValue]);
    MBAXElement *inner = [self deepestAt:logical in:[self childrenOf:element]];
    if (inner != nil) {
      return inner;
    }
    if (NSPointInRect(logical, rect)) {
      return element;
    }
  }
  return nil;
}

- (MBAXElement *)elementAtScreenPoint:(NSPoint)point {
  lastQuery = CFAbsoluteTimeGetCurrent();
  NSRect screen = NSMakeRect(point.x, point.y, 0, 0);
  NSPoint inWindow = [view.window convertRectFromScreen:screen].origin;
  NSPoint local = [view convertPoint:inWindow fromView:nil];
  if (!view.isFlipped) {
    local.y = NSHeight(view.bounds) - local.y;
  }
  return [self deepestAt:local in:[self rootChildren]];
}
@end

@implementation MBAXElement
- (void)dealloc {
  [props release];
  [childIds release];
  [super dealloc];
}

- (NSString *)text:(NSString *)key {
  NSString *value = mb_str(props[key]);
  return value.length > 0 ? value : nil;
}

- (BOOL)isAccessibilityElement {
  return !dead;
}

- (NSAccessibilityRole)accessibilityRole {
  return [self text:@"role"] ?: NSAccessibilityGroupRole;
}

- (NSAccessibilitySubrole)accessibilitySubrole {
  return [self text:@"subrole"];
}

- (NSString *)accessibilityRoleDescription {
  return [self text:@"roledesc"];
}

- (NSString *)accessibilityTitle {
  state->lastQuery = CFAbsoluteTimeGetCurrent();
  return [self text:@"title"];
}

- (NSString *)accessibilityLabel {
  return [self text:@"label"];
}

- (NSString *)accessibilityHelp {
  return [self text:@"help"] ?: [self mb_relatedText:@"db"];
}

- (NSString *)accessibilityPlaceholderValue {
  return [self text:@"placeholder"];
}

- (NSString *)accessibilityIdentifier {
  return [NSString stringWithFormat:@"moonbow-%llu", (unsigned long long)nodeId];
}

- (NSURL *)accessibilityURL {
  NSString *url = [self text:@"url"];
  return url == nil ? nil : [NSURL URLWithString:url];
}

- (id)accessibilityValue {
  id value = props[@"value"];
  if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
    return value;
  }
  return nil;
}

- (NSNumber *)accessibilityMinValue {
  id value = props[@"min"];
  return [value isKindOfClass:[NSNumber class]] ? value : nil;
}

- (NSNumber *)accessibilityMaxValue {
  id value = props[@"max"];
  return [value isKindOfClass:[NSNumber class]] ? value : nil;
}

- (BOOL)isAccessibilityEnabled {
  return mb_flag(props[@"enabled"], YES);
}

- (BOOL)isAccessibilitySelected {
  return mb_flag(props[@"selected"], NO);
}

- (BOOL)isAccessibilityFocused {
  return state->focusId == nodeId;
}

- (BOOL)isAccessibilityExpanded {
  return mb_flag(props[@"expanded"], NO);
}

- (BOOL)isAccessibilityRequired {
  return mb_flag(props[@"required"], NO);
}

- (BOOL)isAccessibilityModal {
  return mb_flag(props[@"modal"], NO);
}

- (NSString *)accessibilityValueDescription {
  return [self text:@"valuedesc"];
}

- (NSAccessibilitySortDirection)accessibilitySortDirection {
  return (NSAccessibilitySortDirection)[props[@"sort"] integerValue];
}

// ── 关系：查询时按编号解析，增量更新里只发变化的节点也不会过时 ──

- (NSArray *)mb_related:(NSString *)key {
  NSMutableArray *result = [NSMutableArray array];
  for (NSString *ref in props[key]) {
    MBAXElement *element = state->elements[@(strtoull(ref.UTF8String, NULL, 10))];
    if (element != nil && !element->dead) {
      [result addObject:element];
    }
  }
  return result;
}

// 被引用节点的文字：名字，没有名字时是值（说明文字节点的内容在值里）。
- (NSString *)mb_relatedText:(NSString *)key {
  NSMutableArray *texts = [NSMutableArray array];
  for (MBAXElement *element in [self mb_related:key]) {
    NSString *text = [element text:@"title"] ?: [element text:@"label"] ?: [element text:@"value"];
    if (text != nil) {
      [texts addObject:text];
    }
  }
  return texts.count > 0 ? [texts componentsJoinedByString:@" "] : nil;
}

- (id)accessibilityTitleUIElement {
  return [self mb_related:@"lb"].firstObject;
}

- (NSArray *)accessibilityLinkedUIElements {
  return [self mb_related:@"controls"];
}

// ── 树节点：展开走 AXDisclosing，层级走 AXDisclosureLevel ──

- (BOOL)isAccessibilityDisclosed {
  return mb_flag(props[@"expanded"], NO);
}

- (void)setAccessibilityDisclosed:(BOOL)disclosed {
  [self setAccessibilityExpanded:disclosed];
}

- (NSInteger)accessibilityDisclosureLevel {
  return [props[@"level"] integerValue];
}

// ── 表格 ──

- (NSInteger)accessibilityIndex {
  return [props[@"index"] integerValue];
}

- (NSInteger)accessibilityRowCount {
  return [props[@"rows"] integerValue];
}

- (NSInteger)accessibilityColumnCount {
  return [props[@"columns"] integerValue];
}

// 子孙里满足条件的元素，按树的顺序。
- (void)mb_collect:(NSMutableArray *)out matching:(BOOL (^)(MBAXElement *))matches {
  for (MBAXElement *child in [state childrenOf:self]) {
    if (matches(child)) {
      [out addObject:child];
    }
    [child mb_collect:out matching:matches];
  }
}

- (NSArray *)accessibilityRows {
  NSMutableArray *rows = [NSMutableArray array];
  [self mb_collect:rows matching:^BOOL(MBAXElement *element) {
    return [[element text:@"role"] isEqualToString:NSAccessibilityRowRole];
  }];
  return rows;
}

- (id)accessibilityCellForColumn:(NSInteger)column row:(NSInteger)row {
  NSMutableArray *cells = [NSMutableArray array];
  [self mb_collect:cells matching:^BOOL(MBAXElement *element) {
    NSArray *cell = element->props[@"cell"];
    if (cell.count != 4) {
      return NO;
    }
    NSInteger r = [cell[0] integerValue], c = [cell[1] integerValue];
    return row >= r && row < r + [cell[2] integerValue] && column >= c && column < c + [cell[3] integerValue];
  }];
  return cells.firstObject;
}

- (NSRange)accessibilityRowIndexRange {
  NSArray *cell = props[@"cell"];
  return NSMakeRange([cell[0] integerValue], [cell[2] integerValue]);
}

- (NSRange)accessibilityColumnIndexRange {
  NSArray *cell = props[@"cell"];
  return NSMakeRange([cell[1] integerValue], [cell[3] integerValue]);
}

// ── 自定义动作（关闭走 AXCancel，不在这里） ──

- (NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions {
  NSMutableArray *actions = [NSMutableArray array];
  for (NSArray *entry in props[@"custom"]) {
    int32_t code = [entry[0] intValue];
    [actions addObject:[[[NSAccessibilityCustomAction alloc] initWithName:entry[1]
                                                                  handler:^BOOL {
                                                                    return [self mb_perform:MB_AX_CUSTOM number:code text:nil];
                                                                  }] autorelease]];
  }
  return actions.count > 0 ? actions : nil;
}

// 只报节点真有的属性：否则每个元素都像能展开、能排序、是表格。
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
  BOOL outline = mb_flag(props[@"outline"], NO);
  if (selector == @selector(isAccessibilityExpanded) || selector == @selector(setAccessibilityExpanded:)) {
    return !outline && props[@"expanded"] != nil;
  }
  if (selector == @selector(isAccessibilityDisclosed) || selector == @selector(setAccessibilityDisclosed:)) {
    return outline && props[@"expanded"] != nil;
  }
  if (selector == @selector(setAccessibilityValue:)) {
    return !mb_flag(props[@"readOnly"], NO);
  }
  if (selector == @selector(accessibilityRows) &&
      [[self text:@"role"] isEqualToString:NSAccessibilityOutlineRole]) {
    return YES;
  }
  static NSDictionary<NSString *, NSString *> *needs;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    needs = [@{
      @"accessibilityDisclosureLevel" : @"level",
      @"accessibilitySortDirection" : @"sort",
      @"accessibilityTitleUIElement" : @"lb",
      @"accessibilityLinkedUIElements" : @"controls",
      @"accessibilityValueDescription" : @"valuedesc",
      @"accessibilityIndex" : @"index",
      @"accessibilityRowCount" : @"rows",
      @"accessibilityColumnCount" : @"columns",
      @"accessibilityRows" : @"rows",
      @"accessibilityCellForColumn:row:" : @"rows",
      @"accessibilityRowIndexRange" : @"cell",
      @"accessibilityColumnIndexRange" : @"cell",
      @"accessibilityCustomActions" : @"custom",
    } retain];
  });
  NSString *key = needs[NSStringFromSelector(selector)];
  if (key != nil) {
    return props[key] != nil;
  }
  return [super isAccessibilitySelectorAllowed:selector];
}

- (NSAccessibilityOrientation)accessibilityOrientation {
  switch ([props[@"orientation"] intValue]) {
    case 1:
      return NSAccessibilityOrientationHorizontal;
    case 2:
      return NSAccessibilityOrientationVertical;
    default:
      return NSAccessibilityOrientationUnknown;
  }
}

- (NSInteger)accessibilityInsertionPointLineNumber {
  return 0;
}

- (NSRect)accessibilityFrame {
  NSArray *frame = props[@"frame"];
  if (![frame isKindOfClass:[NSArray class]] || frame.count < 4) {
    return NSZeroRect;
  }
  return [state screenRect:NSMakeRect([frame[0] doubleValue], [frame[1] doubleValue],
                                      [frame[2] doubleValue], [frame[3] doubleValue])];
}

- (id)accessibilityParent {
  state->lastQuery = CFAbsoluteTimeGetCurrent();
  MBAXElement *parent = state->elements[@(parentId)];
  if (parent != nil && parentId != state->rootId) {
    return parent;
  }
  return state->view;
}

- (NSArray *)accessibilityChildren {
  state->lastQuery = CFAbsoluteTimeGetCurrent();
  return [state childrenOf:self];
}

- (id)accessibilityHitTest:(NSPoint)point {
  MBAXElement *hit = [state elementAtScreenPoint:point];
  return hit ?: self;
}

- (BOOL)mb_perform:(int32_t)code number:(double)number text:(NSString *)text {
  state->lastQuery = CFAbsoluteTimeGetCurrent();
  if (mb_ax_call == NULL) {
    return NO;
  }
  [mb_ax_text release];
  mb_ax_text = [text copy];
  return mb_ax_call(mb_ax_closure, (uint64_t)(uintptr_t)state->view, nodeId, code, number) != 0;
}

- (void)setAccessibilityFocused:(BOOL)focused {
  if (focused) {
    [self mb_perform:MB_AX_FOCUS number:0 text:nil];
  }
}

- (void)setAccessibilityValue:(id)value {
  if ([value isKindOfClass:[NSString class]]) {
    [self mb_perform:MB_AX_SET_TEXT number:0 text:value];
  } else if ([value isKindOfClass:[NSNumber class]]) {
    [self mb_perform:MB_AX_SET_NUMBER number:[value doubleValue] text:nil];
  }
}

- (void)setAccessibilityExpanded:(BOOL)expanded {
  [self mb_perform:expanded ? MB_AX_EXPAND : MB_AX_COLLAPSE number:0 text:nil];
}
@end

// ---- 按动作集合生成的子类 ----
//
// 外部的辅助技术看到的动作列表，是 AppKit 按“类有没有实现 `accessibilityPerformXxx`”推出来的，
// 所以这些方法不能放在公共基类上（否则每个元素都会被说成能增减、能取消），而是按节点真正支持的
// 动作集合生成子类，节点的动作变了就换类（`object_setClass`，子类没有新增实例变量）。
// `accessibilityPerformScrollToVisible` 没有公开声明，AppKit 自己的元素用它实现
// `AXScrollToVisible`（macOS 26 起有公开的动作名）。
enum {
  MB_ACT_PRESS = 1,
  MB_ACT_INCREMENT = 2,
  MB_ACT_DECREMENT = 4,
  MB_ACT_SHOW_MENU = 8,
  MB_ACT_CANCEL = 16,
  MB_ACT_SCROLL = 32,
};

static BOOL mb_act_press(MBAXElement *self, SEL _cmd) {
  return [self mb_perform:MB_AX_PRESS number:0 text:nil];
}
static BOOL mb_act_increment(MBAXElement *self, SEL _cmd) {
  return [self mb_perform:MB_AX_INCREMENT number:0 text:nil];
}
static BOOL mb_act_decrement(MBAXElement *self, SEL _cmd) {
  return [self mb_perform:MB_AX_DECREMENT number:0 text:nil];
}
static BOOL mb_act_show_menu(MBAXElement *self, SEL _cmd) {
  return [self mb_perform:MB_AX_SHOW_MENU number:0 text:nil];
}
static BOOL mb_act_cancel(MBAXElement *self, SEL _cmd) {
  return [self mb_perform:MB_AX_CANCEL number:0 text:nil];
}
static BOOL mb_act_scroll(MBAXElement *self, SEL _cmd) {
  return [self mb_perform:MB_AX_SCROLL_INTO_VIEW number:0 text:nil];
}

static unsigned mb_actions_mask(NSArray *actions) {
  unsigned mask = 0;
  if (![actions isKindOfClass:[NSArray class]]) {
    return 0;
  }
  for (NSString *action in actions) {
    if ([action isEqualToString:@"press"]) mask |= MB_ACT_PRESS;
    else if ([action isEqualToString:@"increment"]) mask |= MB_ACT_INCREMENT;
    else if ([action isEqualToString:@"decrement"]) mask |= MB_ACT_DECREMENT;
    else if ([action isEqualToString:@"show_menu"]) mask |= MB_ACT_SHOW_MENU;
    else if ([action isEqualToString:@"cancel"]) mask |= MB_ACT_CANCEL;
    else if ([action isEqualToString:@"scroll_to_visible"]) mask |= MB_ACT_SCROLL;
  }
  return mask;
}

static Class mb_element_class(unsigned mask) {
  if (mask == 0) {
    return [MBAXElement class];
  }
  static NSMutableDictionary<NSNumber *, Class> *cache;
  if (cache == nil) {
    cache = [[NSMutableDictionary alloc] init];
  }
  Class cls = cache[@(mask)];
  if (cls != Nil) {
    return cls;
  }
  NSString *name = [NSString stringWithFormat:@"MBAXElement_%u", mask];
  cls = objc_allocateClassPair([MBAXElement class], name.UTF8String, 0);
  if (mask & MB_ACT_PRESS) class_addMethod(cls, @selector(accessibilityPerformPress), (IMP)mb_act_press, "c@:");
  if (mask & MB_ACT_INCREMENT) class_addMethod(cls, @selector(accessibilityPerformIncrement), (IMP)mb_act_increment, "c@:");
  if (mask & MB_ACT_DECREMENT) class_addMethod(cls, @selector(accessibilityPerformDecrement), (IMP)mb_act_decrement, "c@:");
  if (mask & MB_ACT_SHOW_MENU) class_addMethod(cls, @selector(accessibilityPerformShowMenu), (IMP)mb_act_show_menu, "c@:");
  if (mask & MB_ACT_CANCEL) class_addMethod(cls, @selector(accessibilityPerformCancel), (IMP)mb_act_cancel, "c@:");
  if (mask & MB_ACT_SCROLL) class_addMethod(cls, sel_registerName("accessibilityPerformScrollToVisible"), (IMP)mb_act_scroll, "c@:");
  objc_registerClassPair(cls);
  cache[@(mask)] = cls;
  return cls;
}

// ---- 内容视图的无障碍方法 ----
//
// 窗口库的内容视图类里没有无障碍实现。把读屏要问的几个方法加到这个类上（只对挂了状态的
// 视图生效，没有状态或没有人订阅时走原来的实现），树就挂在内容视图下面。

static const void *mb_ax_owner_key = &mb_ax_owner_key;

// 弹层窗口（macos_windows.c）的内容视图：它的内容在父窗口的语义树里，自己不出现在读屏里，指针
// 停在上面时交给父窗口去找。返回父窗口的内容视图，不是弹层窗口时返回 nil。
static NSView *mb_ax_owner(NSView *view) {
  return [objc_getAssociatedObject(view, mb_ax_owner_key) nonretainedObjectValue];
}

static IMP mb_orig_children;
static IMP mb_orig_is_element;
static IMP mb_orig_role;
static IMP mb_orig_focused;
static IMP mb_orig_hit;
static IMP mb_orig_enabled;

static BOOL mb_view_enabled(id self, SEL _cmd) {
  if (mb_ax_state(self, NO) != nil) {
    return YES;
  }
  return mb_orig_enabled ? ((BOOL (*)(id, SEL))mb_orig_enabled)(self, _cmd) : NO;
}

static BOOL mb_view_is_element(id self, SEL _cmd) {
  if (mb_ax_owner(self) != nil) {
    return NO;
  }
  MBAXState *state = mb_ax_state(self, NO);
  if (state != nil) {
    return YES;
  }
  return mb_orig_is_element ? ((BOOL (*)(id, SEL))mb_orig_is_element)(self, _cmd) : NO;
}

static NSAccessibilityRole mb_view_role(id self, SEL _cmd) {
  if (mb_ax_state(self, NO) != nil) {
    return NSAccessibilityGroupRole;
  }
  return mb_orig_role ? ((NSAccessibilityRole(*)(id, SEL))mb_orig_role)(self, _cmd) : nil;
}

static NSArray *mb_view_children(id self, SEL _cmd) {
  MBAXState *state = mb_ax_state(self, NO);
  if (state != nil) {
    return [state rootChildren];
  }
  return mb_orig_children ? ((NSArray * (*)(id, SEL))mb_orig_children)(self, _cmd) : nil;
}

static id mb_view_focused(id self, SEL _cmd) {
  MBAXState *state = mb_ax_state(self, NO);
  if (state != nil) {
    state->lastQuery = CFAbsoluteTimeGetCurrent();
    MBAXElement *focused = state->elements[@(state->focusId)];
    if (focused != nil && !focused->dead && focused->nodeId != state->rootId) {
      return focused;
    }
    return self;
  }
  return mb_orig_focused ? ((id(*)(id, SEL))mb_orig_focused)(self, _cmd) : nil;
}

static id mb_view_hit(id self, SEL _cmd, NSPoint point) {
  NSView *owner = mb_ax_owner(self);
  if (owner != nil) {
    return [mb_ax_state(owner, NO) elementAtScreenPoint:point];
  }
  MBAXState *state = mb_ax_state(self, NO);
  if (state != nil) {
    MBAXElement *hit = [state elementAtScreenPoint:point];
    return hit ?: self;
  }
  return mb_orig_hit ? ((id(*)(id, SEL, NSPoint))mb_orig_hit)(self, _cmd, point) : nil;
}

// 把 `imp` 装到 `cls` 的 `sel` 上，返回原来的实现；类自己没有、继承来的也算（没状态的视图
// 走原来的实现）。
static IMP mb_replace(Class cls, SEL sel, IMP imp, const char *types) {
  IMP previous = class_replaceMethod(cls, sel, imp, types);
  if (previous == NULL) {
    Method inherited = class_getInstanceMethod(class_getSuperclass(cls), sel);
    if (inherited != NULL) {
      previous = method_getImplementation(inherited);
    }
  }
  return previous;
}

static void mb_install_view_methods(NSView *view) {
  static Class installed;
  Class cls = object_getClass(view);
  if (installed == cls) {
    return;
  }
  installed = cls;
  mb_orig_is_element =
      mb_replace(cls, @selector(isAccessibilityElement), (IMP)mb_view_is_element, "c@:");
  mb_orig_enabled =
      mb_replace(cls, @selector(isAccessibilityEnabled), (IMP)mb_view_enabled, "c@:");
  mb_orig_role = mb_replace(cls, @selector(accessibilityRole), (IMP)mb_view_role, "@@:");
  mb_orig_children =
      mb_replace(cls, @selector(accessibilityChildren), (IMP)mb_view_children, "@@:");
  mb_orig_focused = mb_replace(cls, @selector(accessibilityFocusedUIElement),
                               (IMP)mb_view_focused, "@@:");
  mb_orig_hit =
      mb_replace(cls, @selector(accessibilityHitTest:), (IMP)mb_view_hit, "@@:{CGPoint=dd}");
}

// 给内容视图装上无障碍；之后读屏的查询会记下“有人要”。
void gpui_mbt_ax_attach(uint64_t ns_view) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)ns_view;
    mb_install_view_methods(view);
    mb_ax_state(view, YES);
  }
}

// 弹层窗口的内容视图，`owner` 是父窗口的内容视图。收起后传 0。
void gpui_mbt_ax_attach_surface(uint64_t ns_view, uint64_t owner) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)ns_view;
    mb_install_view_methods(view);
    NSView *target = (NSView *)(uintptr_t)owner;
    objc_setAssociatedObject(view, mb_ax_owner_key,
                             target == nil ? nil : [NSValue valueWithNonretainedObject:target],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.window.accessibilityElement = NO;
  }
}

// 有没有辅助技术在用：VoiceOver、开关控制开着，或者最近一分钟里有无障碍查询（Accessibility
// Inspector、自动化工具）。
int32_t gpui_mbt_ax_wanted(uint64_t ns_view) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)ns_view;
    MBAXState *state = mb_ax_state(view, NO);
    if (state == nil) {
      return 0;
    }
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    if (workspace.voiceOverEnabled || workspace.switchControlEnabled) {
      return 1;
    }
    return CFAbsoluteTimeGetCurrent() - state->lastQuery < 60.0 && state->lastQuery > 0 ? 1 : 0;
  }
}

static NSArray<NSNumber *> *mb_ids(id value) {
  NSMutableArray *ids = [NSMutableArray array];
  if ([value isKindOfClass:[NSArray class]]) {
    for (id item in value) {
      if ([item isKindOfClass:[NSString class]]) {
        [ids addObject:@(strtoull([item UTF8String], NULL, 10))];
      }
    }
  }
  return ids;
}

// 应用一次树更新。JSON：{root, focus, full, nodes: [{id, role, ..., children}]}。
void gpui_mbt_ax_update(uint64_t ns_view, moonbit_bytes_t json) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)ns_view;
    MBAXState *state = mb_ax_state(view, NO);
    NSDictionary *update = gpui_mbt_parse_json(json);
    if (state == nil || ![update isKindOfClass:[NSDictionary class]]) {
      return;
    }
    if (mb_flag(update[@"full"], NO)) {
      for (MBAXElement *element in state->elements.allValues) {
        element->dead = YES;
      }
      [state->elements removeAllObjects];
    }
    state->rootId = strtoull([mb_str(update[@"root"]) ?: @"0" UTF8String], NULL, 10);
    uint64_t previous_focus = state->focusId;
    state->focusId = strtoull([mb_str(update[@"focus"]) ?: @"0" UTF8String], NULL, 10);
    BOOL structural = mb_flag(update[@"full"], NO);
    NSMutableArray<MBAXElement *> *value_changed = [NSMutableArray array];
    NSMutableArray<MBAXElement *> *title_changed = [NSMutableArray array];
    for (NSDictionary *node in update[@"nodes"]) {
      uint64_t identifier = strtoull([mb_str(node[@"id"]) ?: @"0" UTF8String], NULL, 10);
      MBAXElement *element = state->elements[@(identifier)];
      NSArray<NSNumber *> *children = mb_ids(node[@"children"]);
      if (element == nil) {
        element = [[[MBAXElement alloc] init] autorelease];
        element->nodeId = identifier;
        element->state = state;
        state->elements[@(identifier)] = element;
        structural = YES;
      } else {
        if (![element->props[@"value"] ?: @"" isEqual:node[@"value"] ?: @""]) {
          [value_changed addObject:element];
        }
        if (![element->props[@"title"] ?: @"" isEqual:node[@"title"] ?: @""] ||
            ![element->props[@"label"] ?: @"" isEqual:node[@"label"] ?: @""]) {
          [title_changed addObject:element];
        }
        if (![element->childIds ?: @[] isEqualToArray:children]) {
          structural = YES;
        }
      }
      [element->props release];
      element->props = [node copy];
      Class wanted_class = mb_element_class(mb_actions_mask(node[@"actions"]));
      if (object_getClass(element) != wanted_class) {
        object_setClass(element, wanted_class);
      }
      [element->childIds release];
      element->childIds = [children retain];
    }
    // 父节点：只有本次更新里出现的子节点列表会变，按它们重新标记
    for (NSDictionary *node in update[@"nodes"]) {
      uint64_t identifier = strtoull([mb_str(node[@"id"]) ?: @"0" UTF8String], NULL, 10);
      MBAXElement *element = state->elements[@(identifier)];
      for (NSNumber *childId in element->childIds) {
        MBAXElement *child = state->elements[childId];
        if (child != nil) {
          child->parentId = identifier;
        }
      }
    }
    if (structural) {
      // 从根出发取不到的节点已经消失
      NSMutableSet<NSNumber *> *reachable = [NSMutableSet set];
      NSMutableArray<NSNumber *> *pending = [NSMutableArray arrayWithObject:@(state->rootId)];
      while (pending.count > 0) {
        NSNumber *current = pending.lastObject;
        [pending removeLastObject];
        if ([reachable containsObject:current]) {
          continue;
        }
        [reachable addObject:current];
        [pending addObjectsFromArray:state->elements[current]->childIds ?: @[]];
      }
      for (NSNumber *identifier in state->elements.allKeys) {
        if (![reachable containsObject:identifier]) {
          state->elements[identifier]->dead = YES;
          [state->elements removeObjectForKey:identifier];
        }
      }
    }
    state->fed = YES;
    state->lastQuery = state->lastQuery > 0 ? state->lastQuery : CFAbsoluteTimeGetCurrent();
    if (structural) {
      NSAccessibilityPostNotification(view, NSAccessibilityLayoutChangedNotification);
    }
    for (MBAXElement *element in value_changed) {
      NSAccessibilityPostNotification(element, NSAccessibilityValueChangedNotification);
    }
    for (MBAXElement *element in title_changed) {
      NSAccessibilityPostNotification(element, NSAccessibilityTitleChangedNotification);
    }
    if (state->focusId != previous_focus || structural) {
      MBAXElement *focused = state->elements[@(state->focusId)];
      if (focused != nil && state->focusId != state->rootId) {
        NSAccessibilityPostNotification(focused, NSAccessibilityFocusedUIElementChangedNotification);
      } else {
        NSAccessibilityPostNotification(view, NSAccessibilityFocusedUIElementChangedNotification);
      }
    }
  }
}

// 不再有辅助技术在用：释放整棵树。
void gpui_mbt_ax_reset(uint64_t ns_view) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)ns_view;
    MBAXState *state = mb_ax_state(view, NO);
    if (state == nil) {
      return;
    }
    for (MBAXElement *element in state->elements.allValues) {
      element->dead = YES;
    }
    [state->elements removeAllObjects];
    state->fed = NO;
    state->focusId = 0;
    state->lastQuery = 0;
  }
}

// 读屏公告。
void gpui_mbt_ax_announce(uint64_t ns_view, moonbit_bytes_t text, int32_t assertive) {
  @autoreleasepool {
    NSView *view = (NSView *)(uintptr_t)ns_view;
    NSString *message = gpui_mbt_ns_string(text);
    if (message.length == 0) {
      return;
    }
    NSDictionary *info = @{
      NSAccessibilityAnnouncementKey : message,
      NSAccessibilityPriorityKey :
          @(assertive ? NSAccessibilityPriorityHigh : NSAccessibilityPriorityMedium),
    };
    NSAccessibilityPostNotificationWithUserInfo(
        view.window ?: (id)NSApp, NSAccessibilityAnnouncementRequestedNotification, info);
  }
}
#endif
