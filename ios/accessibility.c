#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
// 读屏：语义树 → UIAccessibilityElement。协议见 docs/accessibility.md，行为见 docs/host-ios.md。
//
// 节点到 UIKit 属性（名字、值、特征、分组、表格、自定义动作）的映射在
// internal/mobile/accessibility_ios.mbt，这里只照着填，并处理要查整张节点表的部分：名字和说明
// 来自别的节点、表格按行列找单元格。
//
// 画布视图（GPUISurfaceView）的 `accessibilityElements` 返回顶层元素。分组、列表、滚动视图是
// 嵌套的容器元素（自己不是读屏焦点，只带语义分组信息），其余节点是叶子元素。元素按节点编号
// 复用：读屏记住的焦点不会因为一次树更新就丢，只在节点消失时才释放。
#import "GPUIInternal.h"

// 与 ios/accessibility.mbt 的动作编号对应。
enum { ActClick, ActFocus, ActIncrement, ActDecrement, ActScrollUp, ActScrollDown,
       ActScrollLeft, ActScrollRight, ActCustom, ActShowContextMenu, ActExpand, ActCollapse,
       ActScrollIntoView };

// 与 internal/mobile/accessibility_ios.mbt 的特征位对应。
enum {
  TraitButton = 1, TraitLink = 2, TraitHeader = 4, TraitImage = 8, TraitStatic = 16, TraitAdjustable = 32,
  TraitFrequent = 64, TraitSearch = 128, TraitTabBar = 256, TraitSelected = 512, TraitNotEnabled = 1024,
  TraitToggle = 2048
};

moonbit_string_t gpui_to_moon(NSString *text) {
  if (!text.length) return moonbit_empty_int16_array;
  moonbit_string_t result = moonbit_make_string_raw((int32_t)text.length);
  [text getCharacters:result range:NSMakeRange(0, text.length)];
  return result;
}

NSString *gpui_from_moon(moonbit_string_t text) {
  if (!Moonbit_array_length(text)) return @"";
  return [NSString stringWithCharacters:text length:Moonbit_array_length(text)];
}

NSString *gpui_take_moon(moonbit_string_t text) {
  NSString *result = gpui_from_moon(text);
  if (Moonbit_array_length(text)) moonbit_decref(text);
  return result;
}

static NSString *text_of(id value) {
  return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static NSString *join(NSString *a, NSString *b, NSString *separator) {
  if (!a.length) return b.length ? b : nil;
  if (!b.length) return a;
  return [NSString stringWithFormat:@"%@%@%@", a, separator, b];
}

@class GPUIA11yElement;

@interface GPUIA11yElement : UIAccessibilityElement <UIAccessibilityContainerDataTable, UIAccessibilityContainerDataTableCell>
@property(nonatomic, weak) GPUIAccessibility *owner;
@property(nonatomic, copy) NSString *nodeId;
@property(nonatomic, copy) NSDictionary *node;
@property(nonatomic) CGRect localFrame;
// 祖先里裁剪内容的容器合起来的可见范围；没有时是 CGRectInfinite。
@property(nonatomic) CGRect clip;
@property(nonatomic) BOOL group;
@property(nonatomic, copy) NSArray *children;
@end

@interface GPUIAccessibility ()
- (BOOL)act:(int32_t)code node:(NSString *)node arg:(int32_t)arg;
- (BOOL)scrollFrom:(NSString *)node direction:(UIAccessibilityScrollDirection)direction;
@end

static BOOL has_action(NSDictionary *node, NSString *action) {
  return [node[@"actions"] containsObject:action];
}

// 容器子孙里第一个满足条件的元素。
static GPUIA11yElement *find_element(NSArray *elements, BOOL (^matches)(GPUIA11yElement *)) {
  for (GPUIA11yElement *element in elements) {
    if (matches(element)) return element;
    GPUIA11yElement *inner = find_element(element.children, matches);
    if (inner) return inner;
  }
  return nil;
}

// 把边界收进裁剪范围。整个在范围外的贴着近的那条边留 1 pt：读屏还能移到它上面，再滚进来。
static CGRect clipped(CGRect frame, CGRect clip) {
  if (CGRectIsInfinite(clip)) return frame;
  CGFloat left = MIN(MAX(CGRectGetMinX(frame), CGRectGetMinX(clip)), CGRectGetMaxX(clip) - 1);
  CGFloat top = MIN(MAX(CGRectGetMinY(frame), CGRectGetMinY(clip)), CGRectGetMaxY(clip) - 1);
  CGFloat right = MAX(MIN(CGRectGetMaxX(frame), CGRectGetMaxX(clip)), left + 1);
  CGFloat bottom = MAX(MIN(CGRectGetMaxY(frame), CGRectGetMaxY(clip)), top + 1);
  return CGRectMake(left, top, right - left, bottom - top);
}

// `cell` 是 [行, 列, 行跨, 列跨]。
static BOOL covers(NSArray *cell, NSInteger row, NSInteger column) {
  if (cell.count != 4) return NO;
  NSInteger r = [cell[0] integerValue], c = [cell[1] integerValue];
  return (row < 0 || (row >= r && row < r + [cell[2] integerValue])) &&
         (column < 0 || (column >= c && column < c + [cell[3] integerValue]));
}

@implementation GPUIA11yElement
- (BOOL)isAccessibilityElement { return !self.group; }

- (CGRect)accessibilityFrame {
  UIView *surface = self.owner.surface;
  if (!surface.window) return CGRectZero;
  return UIAccessibilityConvertFrameToScreenCoordinates(clipped(self.localFrame, self.clip), surface);
}

- (CGPoint)accessibilityActivationPoint {
  CGRect frame = self.accessibilityFrame;
  return CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
}

- (NSArray *)accessibilityElements { return self.group ? self.children : nil; }

// 嵌套的容器元素（UIAccessibilityElement 不是 UIView）：系统和 Accessibility Inspector 有时走
// 容器协议的三个方法而不是 `accessibilityElements`，两种都给。
- (NSInteger)accessibilityElementCount { return self.group ? (NSInteger)self.children.count : 0; }

- (id)accessibilityElementAtIndex:(NSInteger)index {
  return self.group && index >= 0 && index < (NSInteger)self.children.count ? self.children[index] : nil;
}

- (NSInteger)indexOfAccessibilityElement:(id)element {
  NSUInteger index = self.group ? [self.children indexOfObjectIdenticalTo:element] : NSNotFound;
  return index == NSNotFound ? NSNotFound : (NSInteger)index;
}

// 读屏光标移到滚出视口的元素上时把它滚进来。
- (void)accessibilityElementDidBecomeFocused {
  UIView *surface = self.owner.surface;
  if (surface && has_action(self.node, @"scrollIntoView") &&
      !CGRectContainsRect(CGRectIntersection(surface.bounds, self.clip), self.localFrame))
    [self.owner act:ActScrollIntoView node:self.nodeId arg:0];
}

- (BOOL)accessibilityActivate {
  if (has_action(self.node, @"click")) return [self.owner act:ActClick node:self.nodeId arg:0];
  if (has_action(self.node, @"focus")) return [self.owner act:ActFocus node:self.nodeId arg:0];
  if ([self.node[@"expanded"] boolValue] && has_action(self.node, @"collapse"))
    return [self.owner act:ActCollapse node:self.nodeId arg:0];
  if (self.node[@"expanded"] && has_action(self.node, @"expand"))
    return [self.owner act:ActExpand node:self.nodeId arg:0];
  // 没有可调用的动作时返回 NO，读屏改在激活点合成一次轻点。
  return NO;
}

- (void)accessibilityIncrement { [self.owner act:ActIncrement node:self.nodeId arg:0]; }
- (void)accessibilityDecrement { [self.owner act:ActDecrement node:self.nodeId arg:0]; }

- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {
  return [self.owner scrollFrom:self.nodeId direction:direction];
}

// ── 表格（容器类型是 DataTable 时读屏按行列朗读） ──

- (NSUInteger)accessibilityRowCount {
  NSArray *table = self.node[@"table"];
  return table.count == 2 ? [table[0] unsignedIntegerValue] : 0;
}

- (NSUInteger)accessibilityColumnCount {
  NSArray *table = self.node[@"table"];
  return table.count == 2 ? [table[1] unsignedIntegerValue] : 0;
}

- (id<UIAccessibilityContainerDataTableCell>)accessibilityDataTableCellElementForRow:(NSUInteger)row
                                                                              column:(NSUInteger)column {
  return find_element(self.children, ^BOOL(GPUIA11yElement *element) {
    return covers(element.node[@"cell"], (NSInteger)row, (NSInteger)column);
  });
}

- (NSArray<id<UIAccessibilityContainerDataTableCell>> *)accessibilityHeaderElementsForColumn:(NSUInteger)column {
  GPUIA11yElement *header = find_element(self.children, ^BOOL(GPUIA11yElement *element) {
    return [element.node[@"header"] intValue] == 1 && covers(element.node[@"cell"], -1, (NSInteger)column);
  });
  return header ? @[ header ] : nil;
}

- (NSArray<id<UIAccessibilityContainerDataTableCell>> *)accessibilityHeaderElementsForRow:(NSUInteger)row {
  GPUIA11yElement *header = find_element(self.children, ^BOOL(GPUIA11yElement *element) {
    return [element.node[@"header"] intValue] == 2 && covers(element.node[@"cell"], (NSInteger)row, -1);
  });
  return header ? @[ header ] : nil;
}

- (NSRange)accessibilityRowRange {
  NSArray *cell = self.node[@"cell"];
  return cell.count == 4 ? NSMakeRange([cell[0] unsignedIntegerValue], [cell[2] unsignedIntegerValue])
                         : NSMakeRange(NSNotFound, 0);
}

- (NSRange)accessibilityColumnRange {
  NSArray *cell = self.node[@"cell"];
  return cell.count == 4 ? NSMakeRange([cell[1] unsignedIntegerValue], [cell[3] unsignedIntegerValue])
                         : NSMakeRange(NSNotFound, 0);
}
@end

@implementation GPUIAccessibility {
  __weak UIView *_surface;
  NSMutableDictionary<NSString *, NSDictionary *> *_nodes;
  NSMutableDictionary<NSString *, GPUIA11yElement *> *_pool;
  NSMutableDictionary<NSString *, NSString *> *_parents;
  NSArray *_elements;
  NSString *_focus;
  NSSet<NSString *> *_shown;
  /// 被别的节点的 labelled_by、described_by 引用的节点：文字已经并进那个节点的名字、说明里。
  NSSet<NSString *> *_consumed;
  BOOL _notifyPending;
}

- (instancetype)initWithSurface:(UIView *)surface {
  if ((self = [super init])) {
    _surface = surface;
    _nodes = [NSMutableDictionary dictionary];
    _pool = [NSMutableDictionary dictionary];
    _parents = [NSMutableDictionary dictionary];
    _elements = @[];
    _shown = [NSSet set];
  }
  return self;
}

- (UIView *)surface { return _surface; }
- (NSArray *)elements { return _elements; }

- (void)reset {
  [_nodes removeAllObjects];
  [_pool removeAllObjects];
  [_parents removeAllObjects];
  _elements = @[];
  _focus = nil;
  _shown = [NSSet set];
  _consumed = [NSSet set];
}

- (GPUIA11yElement *)element:(NSString *)nid {
  GPUIA11yElement *element = _pool[nid];
  if (!element) {
    element = [[GPUIA11yElement alloc] initWithAccessibilityContainer:_surface];
    element.owner = self;
    element.nodeId = nid;
    _pool[nid] = element;
  }
  return element;
}

// ── 节点到 UIKit 属性 ──

// `ids` 列出节点的文字，名字来自别的元素（labelled_by）、错误说明（described_by）时用。
- (NSString *)textOfNodes:(NSArray *)ids {
  NSString *text = nil;
  for (NSString *nid in ids) {
    NSDictionary *node = _nodes[nid];
    text = join(text, text_of(node[@"name"]) ?: text_of(node[@"value"]), @" ");
  }
  return text;
}

static UIAccessibilityTraits traits_of(int bits) {
  UIAccessibilityTraits traits = UIAccessibilityTraitNone;
  if (bits & TraitButton) traits |= UIAccessibilityTraitButton;
  if (bits & TraitLink) traits |= UIAccessibilityTraitLink;
  if (bits & TraitHeader) traits |= UIAccessibilityTraitHeader;
  if (bits & TraitImage) traits |= UIAccessibilityTraitImage;
  if (bits & TraitStatic) traits |= UIAccessibilityTraitStaticText;
  if (bits & TraitAdjustable) traits |= UIAccessibilityTraitAdjustable;
  if (bits & TraitFrequent) traits |= UIAccessibilityTraitUpdatesFrequently;
  if (bits & TraitSearch) traits |= UIAccessibilityTraitSearchField;
  if (bits & TraitTabBar) traits |= UIAccessibilityTraitTabBar;
  if (bits & TraitSelected) traits |= UIAccessibilityTraitSelected;
  if (bits & TraitNotEnabled) traits |= UIAccessibilityTraitNotEnabled;
  return traits;
}

- (void)configure:(GPUIA11yElement *)element node:(NSDictionary *)node group:(BOOL)group {
  element.node = node;
  element.group = group;
  NSArray *bounds = node[@"bounds"];
  element.localFrame = bounds.count == 4
    ? CGRectMake([bounds[0] doubleValue], [bounds[1] doubleValue], [bounds[2] doubleValue], [bounds[3] doubleValue])
    : CGRectZero;

  NSString *label = text_of(node[@"name"]) ?: [self textOfNodes:node[@"lb"]];
  label = join(label, text_of(node[@"suffix"]), @", ");
  NSString *value = text_of(node[@"value"]);
  int bits = [node[@"traits"] intValue];
  UIAccessibilityTraits traits = traits_of(bits);
  if (bits & TraitToggle) {
    if (@available(iOS 17.0, *)) traits |= UIAccessibilityTraitToggleButton;
    else value = node[@"toggleWord"];
  }
  if (@available(iOS 18.0, *)) {
    element.accessibilityExpandedStatus = !node[@"expanded"] ? UIAccessibilityExpandedStatusUnsupported
      : [node[@"expanded"] boolValue] ? UIAccessibilityExpandedStatusExpanded : UIAccessibilityExpandedStatusCollapsed;
  } else if (node[@"expanded"]) {
    value = join(value, node[@"expandedWord"], @", ");
  }

  element.accessibilityLabel = label;
  element.accessibilityValue = value;
  element.accessibilityHint = join(text_of(node[@"hint"]), [self textOfNodes:node[@"db"]], @". ");
  element.accessibilityTraits = traits;
  if (node[@"level"] && label) {
    element.accessibilityAttributedLabel = [[NSAttributedString alloc]
      initWithString:label attributes:@{ UIAccessibilityTextAttributeHeadingLevel : node[@"level"] }];
  }
  int kind = [node[@"group"] intValue];
  if (group) {
    element.accessibilityContainerType = kind == 1 ? UIAccessibilityContainerTypeList
      : kind == 3 ? UIAccessibilityContainerTypeDataTable : UIAccessibilityContainerTypeSemanticGroup;
  } else {
    element.accessibilityContainerType = UIAccessibilityContainerTypeNone;
  }

  NSMutableArray<UIAccessibilityCustomAction *> *custom = [NSMutableArray array];
  __weak GPUIAccessibility *weakSelf = self;
  NSString *nid = element.nodeId;
  for (NSArray *entry in node[@"custom"]) {
    int32_t code = [entry[0] intValue], arg = [entry[1] intValue];
    [custom addObject:[[UIAccessibilityCustomAction alloc] initWithName:entry[2] actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
      return [weakSelf act:code node:nid arg:arg];
    }]];
  }
  element.accessibilityCustomActions = custom.count ? custom : nil;
}

// ── 树 → 元素 ──

// 把节点放进 `out`：叶子元素直接放入，分组放一个容器元素，透明节点只放它的子节点。
- (void)collect:(NSString *)nid parent:(NSString *)parent into:(NSMutableArray *)out
      container:(id)container clip:(CGRect)clip live:(NSMutableSet<NSString *> *)live {
  NSDictionary *node = _nodes[nid];
  if (!node || [node[@"hidden"] boolValue]) return;
  NSArray *children = node[@"children"];
  _parents[nid] = parent;
  NSArray *bounds = node[@"bounds"];
  CGRect inner = [node[@"clips"] boolValue] && bounds.count == 4
    ? clipped(CGRectMake([bounds[0] doubleValue], [bounds[1] doubleValue], [bounds[2] doubleValue], [bounds[3] doubleValue]), clip)
    : clip;

  if ([node[@"group"] intValue]) {
    GPUIA11yElement *element = [self element:nid];
    NSMutableArray *kids = [NSMutableArray array];
    element.accessibilityContainer = container;
    element.clip = clip;
    [live addObject:nid];
    for (NSString *child in children) [self collect:child parent:nid into:kids container:element clip:inner live:live];
    if (!kids.count) { [live removeObject:nid]; return; }
    // 只包着一个读屏元素、自己没有名字的分组（列表项里的一个按钮）不单独成容器：它的状态词
    // （“第 2 项，共 4 项”）并进那个元素的值，读屏少停一次。
    GPUIA11yElement *only = kids.count == 1 ? kids.firstObject : nil;
    BOOL named = text_of(node[@"name"]) || [(NSArray *)node[@"lb"] count];
    if (only && !only.group && !named && [node[@"group"] intValue] == 2) {
      [live removeObject:nid];
      only.accessibilityContainer = container;
      NSString *suffix = text_of(node[@"suffix"]);
      if (suffix) only.accessibilityValue = join(only.accessibilityValue, suffix, @", ");
      [out addObject:only];
      return;
    }
    [self configure:element node:node group:YES];
    // 带名字的语义分组，系统的无障碍树（Accessibility Inspector、UI 测试）不展开它的子元素，
    // 所以容器自己不带名字，名字放进紧挨在子元素之前的一个静态文字元素里；前一个兄弟已经是
    // 同样的文字（可见的小标题）时不重复。
    NSString *header = element.accessibilityLabel;
    element.accessibilityLabel = nil;
    NSString *hint = element.accessibilityHint;
    // 名字本身（不含状态词）和前一个兄弟、第一个子元素比较
    NSString *name = text_of(node[@"name"]) ?: [self textOfNodes:node[@"lb"]];
    NSString *suffix = text_of(node[@"suffix"]);
    GPUIA11yElement *same = nil;
    for (GPUIA11yElement *candidate in @[ out.lastObject ?: NSNull.null, kids.firstObject ?: NSNull.null ]) {
      if ([candidate isKindOfClass:GPUIA11yElement.class] && !candidate.group && name && [candidate.accessibilityLabel isEqual:name]) {
        same = candidate;
        break;
      }
    }
    if (header.length && same) {
      // 已经有同样文字的小标题：不重复。说明（如“第 5 页，共 20 页”）并进它的提示，状态词（如“可多选”）并进它的值。
      if (hint.length) same.accessibilityHint = join(same.accessibilityHint, hint, @". ");
      if (suffix) same.accessibilityValue = join(same.accessibilityValue, suffix, @", ");
    } else if (header.length) {
      NSString *key = [nid stringByAppendingString:@"#name"];
      GPUIA11yElement *title = [self element:key];
      title.accessibilityContainer = element;
      title.node = @{};
      title.group = NO;
      title.localFrame = element.localFrame;
      title.clip = element.clip;
      title.accessibilityLabel = header;
      title.accessibilityValue = nil;
      title.accessibilityHint = element.accessibilityHint;
      title.accessibilityTraits = UIAccessibilityTraitStaticText;
      title.accessibilityCustomActions = nil;
      title.children = nil;
      [live addObject:key];
      [kids insertObject:title atIndex:0];
    }
    element.children = kids;
    [out addObject:element];
    return;
  }
  BOOL interactive = has_action(node, @"click") || has_action(node, @"focus") || has_action(node, @"increment");
  if ([node[@"leaf"] boolValue] && !([_consumed containsObject:nid] && !interactive)) {
    GPUIA11yElement *element = [self element:nid];
    element.accessibilityContainer = container;
    element.clip = clip;
    [live addObject:nid];
    [self configure:element node:node group:NO];
    element.children = nil;
    [out addObject:element];
    // 可调节的元素（步进器、滑块）本身就能增减，里面的“减少”“增加”按钮和数值文字只会重复一遍
    if ([node[@"traits"] intValue] & TraitAdjustable) return;
  }
  for (NSString *child in children) [self collect:child parent:nid into:out container:container clip:inner live:live];
}

- (void)applyUpdate:(NSString *)json {
  NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
  NSDictionary *update = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![update isKindOfClass:NSDictionary.class]) return;
  if ([update[@"full"] boolValue]) [_nodes removeAllObjects];
  for (NSDictionary *node in update[@"nodes"]) {
    NSString *nid = node[@"id"];
    if (nid) _nodes[nid] = node;
  }
  NSMutableSet<NSString *> *consumed = [NSMutableSet set];
  for (NSDictionary *node in _nodes.allValues) {
    if ([node[@"hidden"] boolValue]) continue;
    [consumed addObjectsFromArray:node[@"lb"] ?: @[]];
    [consumed addObjectsFromArray:node[@"db"] ?: @[]];
  }
  _consumed = consumed;
  NSMutableSet<NSString *> *live = [NSMutableSet set];
  NSMutableArray *top = [NSMutableArray array];
  NSDictionary *root = _nodes[@"0"];
  [_parents removeAllObjects];
  for (NSString *child in root[@"children"])
    [self collect:child parent:@"0" into:top container:_surface clip:CGRectInfinite live:live];
  for (NSString *nid in _pool.allKeys) if (![live containsObject:nid]) [_pool removeObjectForKey:nid];
  _elements = top;
  BOOL structural = ![_shown isEqualToSet:live];
  _shown = live;
  NSString *focus = update[@"focus"];
  BOOL focusChanged = focus && ![focus isEqualToString:_focus];
  if (focus) _focus = focus;
  [self scheduleNotifications:structural focusChanged:focusChanged];
}

// 通知合并到下一个运行循环：一次更新里可能连续改好几次。
- (void)scheduleNotifications:(BOOL)structural focusChanged:(BOOL)focusChanged {
  // 没有客户端在听时这些通知什么也不做；第一次查询触发订阅的客户端靠它得知树已经就绪。
  if (_notifyPending || (!structural && !focusChanged)) return;
  _notifyPending = YES;
  dispatch_async(dispatch_get_main_queue(), ^{
    self->_notifyPending = NO;
    GPUIA11yElement *target = ![self->_focus isEqual:@"0"] ? self->_pool[self->_focus] : nil;
    // 键盘焦点移到别处（硬件键盘、动作）时把读屏光标带过去，已经在那里就不重复朗读。
    if (target && UIAccessibilityFocusedElement(UIAccessibilityNotificationVoiceOverIdentifier) != target) {
      UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, target);
    } else if (structural) {
      UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, nil);
    }
  });
}

// ── 动作 ──

- (BOOL)act:(int32_t)code node:(NSString *)node arg:(int32_t)arg {
  if (!gpui_host_accessibility_action) return NO;
  BOOL done = gpui_host_accessibility_action(gpui_to_moon(node), code, arg, gpui_to_moon(@""));
  if (self.wake) self.wake();
  return done;
}

- (BOOL)perform:(int32_t)code node:(NSString *)node arg:(int32_t)arg { return [self act:code node:node arg:arg]; }

// 三指扫动的方向是内容移动的方向：向上扫让内容上移，露出下面的内容，对应框架的向下滚动。
- (BOOL)scrollFrom:(NSString *)nid direction:(UIAccessibilityScrollDirection)direction {
  int32_t code;
  NSString *name;
  switch (direction) {
    case UIAccessibilityScrollDirectionUp: code = ActScrollDown; name = @"scrollDown"; break;
    case UIAccessibilityScrollDirectionDown: code = ActScrollUp; name = @"scrollUp"; break;
    case UIAccessibilityScrollDirectionLeft: code = ActScrollRight; name = @"scrollRight"; break;
    case UIAccessibilityScrollDirectionRight: code = ActScrollLeft; name = @"scrollLeft"; break;
    default: return NO;
  }
  // 从焦点元素向外找第一个能向这个方向滚动的祖先。
  for (NSString *walk = nid; walk && ![walk isEqual:@"0"]; walk = _parents[walk]) {
    if (has_action(_nodes[walk], name)) return [self act:code node:walk arg:0];
  }
  return NO;
}
@end

@implementation GPUISurfaceView
- (BOOL)isAccessibilityElement { return NO; }

- (NSArray *)accessibilityElements {
  if (self.onAccessibilityQuery) self.onAccessibilityQuery();
  return self.accessibility.elements ?: @[];
}

// 双指搓擦：关闭最上层可关闭的节点（对话框、菜单）。没有可关闭的就交还系统（返回上一页）。
- (BOOL)accessibilityPerformEscape {
  if (!gpui_host_accessibility_dismiss) return NO;
  BOOL done = gpui_host_accessibility_dismiss();
  if (self.accessibility.wake) self.accessibility.wake();
  return done;
}
@end

void gpui_accessibility_announce(NSString *text, BOOL assertive) {
  if (!text.length) return;
  // 礼貌公告排在读屏正在读的内容后面，不打断；强制公告立即打断。
  if (!assertive) {
    NSAttributedString *queued = [[NSAttributedString alloc] initWithString:text attributes:@{
      UIAccessibilitySpeechAttributeQueueAnnouncement: @YES }];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, queued);
  } else {
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
  }
}
#endif
#endif
