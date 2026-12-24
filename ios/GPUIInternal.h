#pragma once

// 宿主内部的几个 Objective-C 文件共享的声明。不属于公开接口。

#import "GPUI.h"
#include "moonbit.h"

// MoonBit 的字符串是裸指针，不标注空性。
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"

// MoonBit 入口。`ios/run.mbt` 的 bind_host 在启动时登记，都在主线程调用。
extern int32_t (*gpui_host_pointer)(int32_t phase, int32_t id, float x, float y, double time, int32_t more);
extern int32_t (*gpui_host_edit_menu_action)(int32_t token, int32_t action);
extern void (*gpui_host_edit_menu_dismissed)(int32_t token);
extern void (*gpui_host_view_event)(moonbit_string_t id, int32_t kind, moonbit_string_t message);
extern moonbit_string_t (*gpui_host_view_hit_test)(float x, float y);
extern void (*gpui_host_views_reset)(void);
extern void (*gpui_host_accessibility_active)(int32_t active);
extern int32_t (*gpui_host_accessibility_action)(moonbit_string_t node, int32_t code, int32_t arg, moonbit_string_t text);
extern int32_t (*gpui_host_accessibility_dismiss)(void);
extern void (*gpui_host_locales)(moonbit_string_t tags);

moonbit_string_t gpui_to_moon(NSString *text);
NSString *gpui_from_moon(moonbit_string_t text);
/// 把入口返回的（已转移所有权的）MoonBit 字符串转成 NSString 并释放。
NSString *gpui_take_moon(moonbit_string_t text);

#pragma clang diagnostic pop

NS_ASSUME_NONNULL_BEGIN

/// 让正在显示的页面排一帧。
void gpui_ios_wake(void);

// ── 读屏 ──

/// 读屏用的元素容器：保存最近的语义树，按节点编号复用 UIAccessibilityElement。
@interface GPUIAccessibility : NSObject
@property(nonatomic, weak, readonly) UIView *surface;
/// 画布的顶层元素（嵌套的容器元素在里面）。
@property(nonatomic, readonly, copy) NSArray *elements;
/// 动作后让宿主排一帧。
@property(nonatomic, copy, nullable) void (^wake)(void);
- (instancetype)initWithSurface:(UIView *)surface;
/// 应用一次树更新（ios/accessibility.mbt 的 tree_json）。
- (void)applyUpdate:(NSString *)json;
/// 读屏关闭或页面离开：丢掉全部节点。
- (void)reset;
- (BOOL)perform:(int32_t)code node:(NSString *)node arg:(int32_t)arg;
@end

/// 承载 Metal 图层的画布视图：读屏元素挂在它上面。
@interface GPUISurfaceView : UIView
@property(nonatomic, strong) GPUIAccessibility *accessibility;
/// 任何无障碍客户端第一次查询元素时调用（读屏、切换控制、Accessibility Inspector、UI 测试）。
@property(nonatomic, copy, nullable) void (^onAccessibilityQuery)(void);
@end

void gpui_accessibility_announce(NSString *text, BOOL assertive);

// ── 系统编辑菜单和放大镜 ──

@interface GPUIEditMenu : NSObject
- (instancetype)initWithView:(UIView *)view wake:(void (^)(void))wake;
- (void)showToken:(int32_t)token rect:(CGRect)rect available:(int32_t)available;
- (void)hide;
- (void)showMagnifierFocus:(CGPoint)focus finger:(CGPoint)finger;
- (void)hideMagnifier;
@end

// ── 原生视图 ──

@interface GPUIPlatformViewContainer : UIView
/// `surface` 是画布视图：容器和它同样大，盖在它上面。
- (void)applySync:(NSString *)json;
/// 销毁全部原生视图（页面离开）。
- (void)destroyAll;
@end

NS_ASSUME_NONNULL_END
