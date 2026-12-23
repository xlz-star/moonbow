#ifdef __APPLE__
// 原生视图嵌入（platform view）：`NSView` 子视图叠在 Metal 画布上面。协议见
// `docs/touch-and-platform-views.md` 第 3 节。
//
// - 窗口内容视图上加一个透明的容器视图 `MBViewHost`（翻转坐标，左上角为原点，和窗口逻辑坐标
//   一致），原生视图是它的子视图。
// - MoonBit 一侧每帧画完把 `Window::take_platform_view_sync()` 的 JSON 交过来：先销毁、再创建、
//   再更新参数、最后更新布局。布局包括位置、可见区域（圆角矩形）、Moonbow 内容盖住的地方
//   （`covers`，用 `CAShapeLayer` 蒙版挖掉）、不透明度、显隐、层叠顺序。
// - 触摸转交：容器的 `hitTest:` 同步调用 MoonBit 的 `Window::platform_view_at`，返回视图编号
//   才把点击交给原生视图，否则返回 nil，事件落到下面的 Moonbow 画布。
// - 原生视图的工厂用 C 接口注册（`gpui_mbt_view_register_factory`），应用的原生代码在启动时
//   （`__attribute__((constructor))`）调用；视图创建成功、失败通过宿主事件 `view_event` 报告。
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

#include "macos_host.h"

typedef NSView *(*gpui_view_create_fn)(const char *id, const char *params_json,
                                       const char *channel);
typedef void (*gpui_view_params_fn)(NSView *view, const char *params_json);

typedef struct {
  gpui_view_create_fn create;
  gpui_view_params_fn update;
} MBViewFactory;

static NSMutableDictionary<NSString *, NSValue *> *mb_factories;

// 注册 `kind` 对应的原生视图工厂。`create` 返回新建的视图（失败返回 NULL），`update` 在参数
// 变化时调用（可以是 NULL）。可以在 `__attribute__((constructor))` 里调用。
void gpui_mbt_view_register_factory(const char *kind, gpui_view_create_fn create,
                                    gpui_view_params_fn update) {
  if (mb_factories == nil) {
    mb_factories = [[NSMutableDictionary alloc] init];
  }
  MBViewFactory factory = {create, update};
  mb_factories[@(kind)] = [NSValue valueWithBytes:&factory objCType:@encode(MBViewFactory)];
}

typedef int32_t (*mb_hit_caller)(void *closure, uint64_t view, double x, double y);
static mb_hit_caller mb_hit_call;
static void *mb_hit_closure;
static NSString *mb_hit_result;

void gpui_mbt_views_install_hit(mb_hit_caller caller, void *closure) {
  mb_hit_call = caller;
  mb_hit_closure = closure;
}

// MoonBit 的命中回调在返回 1 之前用它交出命中的视图编号。
void gpui_mbt_views_hit_result(moonbit_bytes_t identifier) {
  [mb_hit_result release];
  mb_hit_result = [gpui_mbt_ns_string(identifier) copy];
}

@interface MBViewHost : NSView {
 @public
  NSMutableDictionary<NSString *, NSView *> *views;
  NSView *owner;  // 内容视图，不持有
}
@end

static const void *mb_z_key = &mb_z_key;
static const void *mb_kind_key = &mb_kind_key;

@implementation MBViewHost
- (void)dealloc {
  [views release];
  [super dealloc];
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)isOpaque {
  return NO;
}

// 只有 Moonbow 说“这一点是原生视图的”才命中，其余落到下面的画布。
- (NSView *)hitTest:(NSPoint)point {
  if (mb_hit_call == NULL || views.count == 0) {
    return nil;
  }
  NSPoint local = [self convertPoint:point fromView:self.superview];
  [mb_hit_result release];
  mb_hit_result = nil;
  moonbit_incref(mb_hit_closure);
  int32_t hit = mb_hit_call(mb_hit_closure, (uint64_t)(uintptr_t)owner, local.x, local.y);
  moonbit_decref(mb_hit_closure);
  if (!hit || mb_hit_result == nil) {
    return nil;
  }
  NSView *view = views[mb_hit_result];
  if (view == nil || view.isHidden) {
    return nil;
  }
  return [view hitTest:local] ?: view;
}
@end

static const void *mb_host_key = &mb_host_key;

static MBViewHost *mb_host(NSView *owner) {
  return objc_getAssociatedObject(owner, mb_host_key);
}

// 在内容视图上装容器；已经装过的不重复装。
void gpui_mbt_views_attach(uint64_t ns_view) {
  @autoreleasepool {
    NSView *owner = (NSView *)(uintptr_t)ns_view;
    if (mb_host(owner) != nil) {
      return;
    }
    MBViewHost *host = [[[MBViewHost alloc] initWithFrame:owner.bounds] autorelease];
    host->views = [[NSMutableDictionary alloc] init];
    host->owner = owner;
    host.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [owner addSubview:host positioned:NSWindowAbove relativeTo:nil];
    objc_setAssociatedObject(owner, mb_host_key, host, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
}

static void mb_post_view_event(NSView *owner, NSString *identifier, int kind, NSString *message) {
  gpui_mbt_host_post(@"view_event", [NSString stringWithFormat:@"%llx\t%@\t%d\t%@",
                                                               (unsigned long long)(uintptr_t)owner,
                                                               identifier, kind, message ?: @""]);
}

static NSString *mb_json_text(id object) {
  if (object == nil || object == [NSNull null]) {
    return @"null";
  }
  NSData *data = [NSJSONSerialization dataWithJSONObject:object
                                                 options:NSJSONWritingFragmentsAllowed
                                                   error:nil];
  return data == nil ? @"null" : [[[NSString alloc] initWithData:data
                                                        encoding:NSUTF8StringEncoding] autorelease];
}

static CGRect mb_rect(id value) {
  if (![value isKindOfClass:[NSArray class]] || [value count] < 4) {
    return CGRectZero;
  }
  return CGRectMake([value[0] doubleValue], [value[1] doubleValue], [value[2] doubleValue],
                    [value[3] doubleValue]);
}

// 把一批矩形（可能互相重叠）拆成互不重叠的矩形，even-odd 填充才不会把重叠的地方又填上。
static NSArray<NSValue *> *mb_disjoint(NSArray<NSValue *> *rects) {
  if (rects.count <= 1) {
    return rects;
  }
  NSMutableArray<NSNumber *> *xs = [NSMutableArray array];
  NSMutableArray<NSNumber *> *ys = [NSMutableArray array];
  for (NSValue *value in rects) {
    CGRect r = value.rectValue;
    [xs addObject:@(CGRectGetMinX(r))];
    [xs addObject:@(CGRectGetMaxX(r))];
    [ys addObject:@(CGRectGetMinY(r))];
    [ys addObject:@(CGRectGetMaxY(r))];
  }
  NSArray *sorted_x = [[[NSSet setWithArray:xs] allObjects]
      sortedArrayUsingSelector:@selector(compare:)];
  NSArray *sorted_y = [[[NSSet setWithArray:ys] allObjects]
      sortedArrayUsingSelector:@selector(compare:)];
  NSMutableArray<NSValue *> *out = [NSMutableArray array];
  for (NSUInteger j = 0; j + 1 < sorted_y.count; j++) {
    double y0 = [sorted_y[j] doubleValue], y1 = [sorted_y[j + 1] doubleValue];
    double run_start = 0;
    BOOL running = NO;
    for (NSUInteger i = 0; i + 1 < sorted_x.count; i++) {
      double x0 = [sorted_x[i] doubleValue], x1 = [sorted_x[i + 1] doubleValue];
      BOOL covered = NO;
      for (NSValue *value in rects) {
        CGRect r = value.rectValue;
        if (x0 >= CGRectGetMinX(r) && x1 <= CGRectGetMaxX(r) && y0 >= CGRectGetMinY(r) &&
            y1 <= CGRectGetMaxY(r)) {
          covered = YES;
          break;
        }
      }
      if (covered && !running) {
        running = YES;
        run_start = x0;
      }
      if (running && (!covered || i + 2 == sorted_x.count)) {
        double end = covered ? x1 : x0;
        [out addObject:[NSValue valueWithRect:CGRectMake(run_start, y0, end - run_start, y1 - y0)]];
        running = NO;
      }
    }
  }
  return out;
}

// 圆角矩形，四个角的半径不同：左上、右上、右下、左下。
static void mb_add_rounded_rect(CGMutablePathRef path, CGRect r, const CGFloat radii[4]) {
  CGFloat maxr = MIN(CGRectGetWidth(r), CGRectGetHeight(r)) / 2;
  CGFloat tl = MIN(radii[0], maxr), tr = MIN(radii[1], maxr), br = MIN(radii[2], maxr),
          bl = MIN(radii[3], maxr);
  CGFloat x0 = CGRectGetMinX(r), y0 = CGRectGetMinY(r), x1 = CGRectGetMaxX(r),
          y1 = CGRectGetMaxY(r);
  CGPathMoveToPoint(path, NULL, x0 + tl, y0);
  CGPathAddLineToPoint(path, NULL, x1 - tr, y0);
  CGPathAddArc(path, NULL, x1 - tr, y0 + tr, tr, -M_PI_2, 0, NO);
  CGPathAddLineToPoint(path, NULL, x1, y1 - br);
  CGPathAddArc(path, NULL, x1 - br, y1 - br, br, 0, M_PI_2, NO);
  CGPathAddLineToPoint(path, NULL, x0 + bl, y1);
  CGPathAddArc(path, NULL, x0 + bl, y1 - bl, bl, M_PI_2, M_PI, NO);
  CGPathAddLineToPoint(path, NULL, x0, y0 + tl);
  CGPathAddArc(path, NULL, x0 + tl, y0 + tl, tl, M_PI, M_PI * 1.5, NO);
  CGPathCloseSubpath(path);
}

// 视图的蒙版：可见区域（`clip`，可带圆角）减去盖在上面的 Moonbow 内容（`covers`）。
// 窗口逻辑坐标换成视图自己的坐标。图层与视图坐标一致，所以按 `view.isFlipped` 决定要不要把
// 路径翻过来；`layer.isGeometryFlipped` 不行：翻转可能来自祖先图层，这时它是 NO。
static void mb_apply_mask(NSView *view, NSDictionary *layout, CGRect frame) {
  view.wantsLayer = YES;
  CGRect clip = mb_rect(layout[@"clip"]);
  BOOL rounded = [layout[@"clip_rounded"] boolValue];
  NSArray *covers_raw = layout[@"covers"];
  NSMutableArray<NSValue *> *covers = [NSMutableArray array];
  for (id raw in covers_raw) {
    CGRect cover = CGRectIntersection(mb_rect(raw), clip);
    if (!CGRectIsNull(cover) && cover.size.width > 0 && cover.size.height > 0) {
      [covers addObject:[NSValue valueWithRect:cover]];
    }
  }
  BOOL full = CGRectEqualToRect(clip, frame) || CGRectContainsRect(clip, frame);
  if (!rounded && covers.count == 0 && full) {
    view.layer.mask = nil;
    return;
  }
  CGMutablePathRef path = CGPathCreateMutable();
  CGRect local_clip = CGRectOffset(clip, -frame.origin.x, -frame.origin.y);
  if (rounded) {
    NSArray *radii_raw = layout[@"clip_radii"];
    CGFloat radii[4] = {0, 0, 0, 0};
    for (int i = 0; i < 4 && i < (int)radii_raw.count; i++) {
      radii[i] = [radii_raw[i] doubleValue];
    }
    mb_add_rounded_rect(path, local_clip, radii);
  } else {
    CGPathAddRect(path, NULL, local_clip);
  }
  for (NSValue *cover in mb_disjoint(covers)) {
    CGPathAddRect(path, NULL, CGRectOffset(cover.rectValue, -frame.origin.x, -frame.origin.y));
  }
  CGPathRef final = path;
  if (!view.isFlipped) {
    CGAffineTransform flip = CGAffineTransformMake(1, 0, 0, -1, 0, frame.size.height);
    final = CGPathCreateCopyByTransformingPath(path, &flip);
    CGPathRelease(path);
  }
  CAShapeLayer *mask = [CAShapeLayer layer];
  mask.frame = view.layer.bounds;
  mask.path = final;
  mask.fillRule = kCAFillRuleEvenOdd;
  CGPathRelease(final);
  view.layer.mask = mask;
}

static NSComparisonResult mb_z_compare(NSView *a, NSView *b, void *context) {
  NSInteger za = [objc_getAssociatedObject(a, mb_z_key) integerValue];
  NSInteger zb = [objc_getAssociatedObject(b, mb_z_key) integerValue];
  return za < zb ? NSOrderedAscending : (za > zb ? NSOrderedDescending : NSOrderedSame);
}

// 应用一次同步。JSON 见协议文档：destroy、create、params、layout。
void gpui_mbt_views_sync(uint64_t ns_view, moonbit_bytes_t json) {
  @autoreleasepool {
    NSView *owner = (NSView *)(uintptr_t)ns_view;
    MBViewHost *host = mb_host(owner);
    NSDictionary *sync = gpui_mbt_parse_json(json);
    if (host == nil || ![sync isKindOfClass:[NSDictionary class]]) {
      return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSString *identifier in sync[@"destroy"]) {
      NSView *view = host->views[identifier];
      [view removeFromSuperview];
      [host->views removeObjectForKey:identifier];
    }
    for (NSDictionary *create in sync[@"create"]) {
      NSString *identifier = create[@"id"];
      NSString *kind = create[@"kind"];
      NSValue *entry = mb_factories[kind];
      if (entry == nil) {
        mb_post_view_event(owner, identifier, 1,
                           [NSString stringWithFormat:@"没有注册原生视图 \"%@\"", kind]);
        continue;
      }
      MBViewFactory factory;
      [entry getValue:&factory];
      NSView *view = factory.create(identifier.UTF8String, mb_json_text(create[@"params"]).UTF8String,
                                    [create[@"channel"] UTF8String]);
      if (view == nil) {
        mb_post_view_event(owner, identifier, 1,
                           [NSString stringWithFormat:@"原生视图 \"%@\" 创建失败", kind]);
        continue;
      }
      view.wantsLayer = YES;
      objc_setAssociatedObject(view, mb_kind_key, kind, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      host->views[identifier] = view;
      [host addSubview:view];
      mb_post_view_event(owner, identifier, 0, @"");
    }
    for (NSDictionary *params in sync[@"params"]) {
      NSView *view = host->views[params[@"id"]];
      NSValue *entry = mb_factories[objc_getAssociatedObject(view, mb_kind_key)];
      if (view == nil || entry == nil) {
        continue;
      }
      MBViewFactory factory;
      [entry getValue:&factory];
      if (factory.update != NULL) {
        factory.update(view, mb_json_text(params[@"params"]).UTF8String);
      }
    }
    for (NSDictionary *layout in sync[@"layout"]) {
      NSView *view = host->views[layout[@"id"]];
      if (view == nil) {
        continue;
      }
      CGRect frame = mb_rect(layout[@"frame"]);
      CGRect clip = mb_rect(layout[@"clip"]);
      view.frame = frame;
      view.hidden = ![layout[@"visible"] boolValue] || clip.size.width <= 0 || clip.size.height <= 0;
      view.alphaValue = [layout[@"opacity"] respondsToSelector:@selector(doubleValue)]
                            ? [layout[@"opacity"] doubleValue]
                            : 1.0;
      objc_setAssociatedObject(view, mb_z_key, layout[@"z"], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      mb_apply_mask(view, layout, frame);
    }
    if ([sync[@"layout"] count] > 0) {
      [host sortSubviewsUsingFunction:mb_z_compare context:NULL];
    }
    [CATransaction commit];
  }
}

#endif
