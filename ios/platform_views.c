#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
// 原生视图嵌入：Metal 画布之上的容器视图、按 kind 登记的工厂、JSON 同步。
// 协议见 docs/touch-and-platform-views.md 第 3 节。
//
// 每个原生视图装在一个槽里：
//   槽（frame = 视图位置；layer.mask = 可见区域减去被 Moonbow 内容盖住的部分）
//     └ 圆角层（layer.mask = 带圆角的裁剪形状，没有圆角时不设）
//         └ 原生视图（铺满）
// 可见区域和挖空是两个独立的形状，各自精确；两层遮罩的交集就是最终显示的部分。
#import "GPUIInternal.h"

@interface GPUIPlatformViewRequest ()
@property(nonatomic, readwrite, copy) NSString *viewId;
@property(nonatomic, readwrite, copy) NSString *kind;
@property(nonatomic, readwrite, copy) NSString *channel;
@property(nonatomic, readwrite, strong, nullable) id params;
@property(nonatomic, strong) NSMutableArray<void (^)(id _Nullable)> *paramsHandlers;
@property(nonatomic, strong) NSMutableArray<void (^)(void)> *disposeHandlers;
- (void)disposeAll;
@end

@implementation GPUIPlatformViewRequest
- (instancetype)init {
  if ((self = [super init])) {
    _paramsHandlers = [NSMutableArray array];
    _disposeHandlers = [NSMutableArray array];
  }
  return self;
}

- (void)onParams:(void (^)(id _Nullable))handler { [_paramsHandlers addObject:[handler copy]]; }
- (void)onDispose:(void (^)(void))handler { [_disposeHandlers addObject:[handler copy]]; }

// 销毁：后登记的先执行，和创建的顺序相反。只执行一次。
- (void)disposeAll {
  NSArray<void (^)(void)> *handlers = _disposeHandlers.reverseObjectEnumerator.allObjects;
  [_disposeHandlers removeAllObjects];
  [_paramsHandlers removeAllObjects];
  for (void (^handler)(void) in handlers) handler();
}
@end

static NSMutableDictionary<NSString *, GPUIPlatformViewFactory> *factories(void) {
  static NSMutableDictionary *table;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ table = [NSMutableDictionary dictionary]; });
  return table;
}

void gpui_ios_register_platform_view(NSString *kind, GPUIPlatformViewFactory factory) {
  NSCAssert(NSThread.isMainThread, @"platform view factories are registered on the main thread");
  factories()[kind] = [factory copy];
}

void gpui_ios_unregister_platform_view(NSString *kind) {
  NSCAssert(NSThread.isMainThread, @"platform view factories are registered on the main thread");
  [factories() removeObjectForKey:kind];
}

static CGRect rect_of(id value) {
  NSArray *numbers = [value isKindOfClass:NSArray.class] ? value : nil;
  if (numbers.count != 4) return CGRectZero;
  return CGRectMake([numbers[0] doubleValue], [numbers[1] doubleValue], [numbers[2] doubleValue], [numbers[3] doubleValue]);
}

// 从 pieces 里挖掉 cut：每块和 cut 相交的矩形拆成最多四块不相交的条。
static NSArray<NSValue *> *subtract(NSArray<NSValue *> *pieces, CGRect cut) {
  NSMutableArray<NSValue *> *result = [NSMutableArray array];
  for (NSValue *value in pieces) {
    CGRect piece = value.CGRectValue;
    CGRect common = CGRectIntersection(piece, cut);
    if (CGRectIsNull(common) || common.size.width <= 0 || common.size.height <= 0) {
      [result addObject:value];
      continue;
    }
    if (common.origin.y > piece.origin.y)
      [result addObject:@(CGRectMake(piece.origin.x, piece.origin.y, piece.size.width, common.origin.y - piece.origin.y))];
    if (CGRectGetMaxY(common) < CGRectGetMaxY(piece))
      [result addObject:@(CGRectMake(piece.origin.x, CGRectGetMaxY(common), piece.size.width, CGRectGetMaxY(piece) - CGRectGetMaxY(common)))];
    if (common.origin.x > piece.origin.x)
      [result addObject:@(CGRectMake(piece.origin.x, common.origin.y, common.origin.x - piece.origin.x, common.size.height))];
    if (CGRectGetMaxX(common) < CGRectGetMaxX(piece))
      [result addObject:@(CGRectMake(CGRectGetMaxX(common), common.origin.y, CGRectGetMaxX(piece) - CGRectGetMaxX(common), common.size.height))];
  }
  return result;
}

// 四个角半径各不相同的圆角矩形：左上、右上、右下、左下。
static CGPathRef rounded_path(CGRect rect, const CGFloat radii[4]) {
  CGFloat limit = MIN(rect.size.width, rect.size.height) / 2;
  CGFloat tl = MIN(radii[0], limit), tr = MIN(radii[1], limit), br = MIN(radii[2], limit), bl = MIN(radii[3], limit);
  CGFloat minX = CGRectGetMinX(rect), minY = CGRectGetMinY(rect), maxX = CGRectGetMaxX(rect), maxY = CGRectGetMaxY(rect);
  CGMutablePathRef path = CGPathCreateMutable();
  CGPathMoveToPoint(path, NULL, minX + tl, minY);
  CGPathAddLineToPoint(path, NULL, maxX - tr, minY);
  CGPathAddArcToPoint(path, NULL, maxX, minY, maxX, minY + tr, tr);
  CGPathAddLineToPoint(path, NULL, maxX, maxY - br);
  CGPathAddArcToPoint(path, NULL, maxX, maxY, maxX - br, maxY, br);
  CGPathAddLineToPoint(path, NULL, minX + bl, maxY);
  CGPathAddArcToPoint(path, NULL, minX, maxY, minX, maxY - bl, bl);
  CGPathAddLineToPoint(path, NULL, minX, minY + tl);
  CGPathAddArcToPoint(path, NULL, minX, minY, minX + tl, minY, tl);
  CGPathCloseSubpath(path);
  return path;
}

@interface GPUIPlatformSlot : UIView
@property(nonatomic, copy) NSString *viewId;
@property(nonatomic, strong) UIView *shape;
@property(nonatomic, strong) UIView *content;
@property(nonatomic, strong) GPUIPlatformViewRequest *request;
// 遮罩的输入没变就不重建路径：滚动时多数帧只是位置在动。
@property(nonatomic, copy) NSString *maskKey;
@property(nonatomic, copy) NSString *shapeKey;
@end

@implementation GPUIPlatformSlot
@end

@implementation GPUIPlatformViewContainer {
  NSMutableDictionary<NSString *, GPUIPlatformSlot *> *_slots;
  NSArray<NSString *> *_order;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _slots = [NSMutableDictionary dictionary];
    _order = @[];
    self.backgroundColor = UIColor.clearColor;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    // 视图自己不抢触摸：命中测试交给 Moonbow 判断，没有原生视图的地方穿透到画布。
    self.isAccessibilityElement = NO;
  }
  return self;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  if (!_slots.count || self.hidden || !self.userInteractionEnabled || !gpui_host_view_hit_test) return nil;
  NSString *viewId = gpui_take_moon(gpui_host_view_hit_test((float)point.x, (float)point.y));
  GPUIPlatformSlot *slot = viewId.length ? _slots[viewId] : nil;
  if (!slot || slot.hidden || !slot.userInteractionEnabled) return nil;
  return [slot hitTest:[slot convertPoint:point fromView:self] withEvent:event] ?: slot;
}

- (void)report:(NSString *)viewId kind:(int32_t)kind message:(NSString *)message {
  // 创建发生在 `frame` 的同步里，入口不能在出口回调里同步调用。
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!gpui_host_view_event) return;
    gpui_host_view_event(gpui_to_moon(viewId), kind, gpui_to_moon(message));
  });
}

- (void)destroy:(NSString *)viewId {
  GPUIPlatformSlot *slot = _slots[viewId];
  if (!slot) return;
  [_slots removeObjectForKey:viewId];
  [slot removeFromSuperview];
  [slot.request disposeAll];
}

- (void)destroyAll {
  for (NSString *viewId in _slots.allKeys) [self destroy:viewId];
  _order = @[];
}

- (void)create:(NSDictionary *)item {
  NSString *viewId = item[@"id"], *kind = item[@"kind"], *channel = item[@"channel"];
  if (![viewId isKindOfClass:NSString.class] || ![kind isKindOfClass:NSString.class]) return;
  // 框架重置后重新创建的视图：旧的先销毁。
  [self destroy:viewId];
  GPUIPlatformViewRequest *request = [[GPUIPlatformViewRequest alloc] init];
  request.viewId = viewId;
  request.kind = kind;
  request.channel = [channel isKindOfClass:NSString.class] ? channel
    : [NSString stringWithFormat:@"moonbow/platform_view/%@/%@", kind, viewId];
  id params = item[@"params"];
  request.params = [params isKindOfClass:NSNull.class] ? nil : params;
  GPUIPlatformViewFactory factory = factories()[kind];
  if (!factory) {
    [self report:viewId kind:1 message:[NSString stringWithFormat:@"没有注册原生视图 %@", kind]];
    return;
  }
  UIView *view = factory(request);
  if (!view) {
    [request disposeAll];
    [self report:viewId kind:1 message:request.failure.length ? request.failure : [NSString stringWithFormat:@"原生视图 %@ 创建失败", kind]];
    return;
  }
  GPUIPlatformSlot *slot = [[GPUIPlatformSlot alloc] init];
  slot.viewId = viewId;
  slot.request = request;
  slot.content = view;
  slot.shape = [[UIView alloc] init];
  slot.shape.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [slot.shape addSubview:view];
  [slot addSubview:slot.shape];
  // 第一份布局到来之前不显示：先创建后布局，同一次同步里一定有 layout。
  slot.hidden = YES;
  [self addSubview:slot];
  _slots[viewId] = slot;
  [self report:viewId kind:0 message:@""];
}

- (void)updateParams:(NSDictionary *)item {
  GPUIPlatformSlot *slot = _slots[item[@"id"]];
  if (!slot) return;
  id params = item[@"params"];
  slot.request.params = [params isKindOfClass:NSNull.class] ? nil : params;
  for (void (^handler)(id) in [slot.request.paramsHandlers copy]) handler(slot.request.params);
}

- (void)layout:(NSDictionary *)item {
  GPUIPlatformSlot *slot = _slots[item[@"id"]];
  if (!slot) return;
  CGRect frame = rect_of(item[@"frame"]);
  CGRect clip = rect_of(item[@"clip"]);
  BOOL visible = [item[@"visible"] boolValue] && clip.size.width > 0 && clip.size.height > 0;
  slot.hidden = !visible;
  slot.alpha = [item[@"opacity"] doubleValue];
  slot.userInteractionEnabled = [item[@"interactive"] boolValue];
  if (!visible) return;
  if (!CGRectEqualToRect(slot.frame, frame)) slot.frame = frame;
  slot.shape.frame = slot.bounds;

  // 遮罩的坐标原点是槽的左上角。
  CGRect local = CGRectOffset(clip, -frame.origin.x, -frame.origin.y);
  NSArray *covers = [item[@"covers"] isKindOfClass:NSArray.class] ? item[@"covers"] : @[];
  NSString *maskKey = [NSString stringWithFormat:@"%@|%@|%@", NSStringFromCGRect(local), covers, NSStringFromCGRect(slot.bounds)];
  if (![maskKey isEqualToString:slot.maskKey]) {
    slot.maskKey = maskKey;
    NSArray<NSValue *> *pieces = @[@(local)];
    for (id cover in covers) {
      CGRect cut = CGRectOffset(rect_of(cover), -frame.origin.x, -frame.origin.y);
      pieces = subtract(pieces, cut);
    }
    if (pieces.count == 1 && CGRectContainsRect(pieces[0].CGRectValue, slot.bounds)) {
      slot.layer.mask = nil;
    } else {
      CAShapeLayer *mask = [CAShapeLayer layer];
      CGMutablePathRef path = CGPathCreateMutable();
      for (NSValue *piece in pieces) CGPathAddRect(path, NULL, piece.CGRectValue);
      mask.path = path;
      CGPathRelease(path);
      mask.frame = slot.bounds;
      slot.layer.mask = mask;
    }
  }

  BOOL rounded = [item[@"clip_rounded"] boolValue];
  NSArray *radii = [item[@"clip_radii"] isKindOfClass:NSArray.class] ? item[@"clip_radii"] : nil;
  NSString *shapeKey = rounded && radii.count == 4
    ? [NSString stringWithFormat:@"%@|%@|%@", NSStringFromCGRect(local), radii, NSStringFromCGRect(slot.bounds)] : nil;
  if (![(shapeKey ?: @"") isEqualToString:(slot.shapeKey ?: @"")]) {
    slot.shapeKey = shapeKey;
    if (!shapeKey) {
      slot.shape.layer.mask = nil;
    } else {
      CGFloat r[4] = { [radii[0] doubleValue], [radii[1] doubleValue], [radii[2] doubleValue], [radii[3] doubleValue] };
      CAShapeLayer *mask = [CAShapeLayer layer];
      CGPathRef path = rounded_path(local, r);
      mask.path = path;
      CGPathRelease(path);
      mask.frame = slot.shape.bounds;
      slot.shape.layer.mask = mask;
    }
  }
}

- (void)applySync:(NSString *)json {
  NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
  NSDictionary *sync = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![sync isKindOfClass:NSDictionary.class]) return;
  // 销毁、创建、参数、布局一气呵成，并且和这一帧画面在同一个事务里生效，不触发隐式动画。
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSString *viewId in sync[@"destroy"]) [self destroy:viewId];
  for (NSDictionary *item in sync[@"create"]) [self create:item];
  for (NSDictionary *item in sync[@"params"]) [self updateParams:item];
  NSArray<NSDictionary *> *layouts = sync[@"layout"];
  for (NSDictionary *item in layouts) [self layout:item];
  NSArray<NSDictionary *> *sorted = [layouts sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
    return [a[@"z"] compare:b[@"z"]];
  }];
  NSMutableArray<NSString *> *order = [NSMutableArray array];
  for (NSDictionary *item in sorted) if (_slots[item[@"id"]]) [order addObject:item[@"id"]];
  if (![order isEqualToArray:_order]) {
    _order = order;
    for (NSString *viewId in order) [self bringSubviewToFront:_slots[viewId]];
  }
  [CATransaction commit];
}
@end
#endif
#endif
