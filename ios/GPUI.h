#pragma once

#import <UIKit/UIKit.h>
#include "buffer/GPUIBuffer.h"

NS_ASSUME_NONNULL_BEGIN

// Xcode 链接的 MoonBit 应用入口。只有 Swift 宿主调用它。
int gpui_moon_main(int argc, char * _Nullable * _Nonnull argv);

@interface GPUIViewController : UIViewController
@end

// 与 channel.mbt 约定的消息方向。回调和入口都在主线程运行。
typedef NS_ENUM(int32_t, GPUIRequest) {
  GPUIRequestBinary, GPUIRequestMethod, GPUIRequestListen, GPUIRequestCancel,
  GPUIRequestReply, GPUIRequestFailure
};
typedef NS_ENUM(int32_t, GPUIDelivery) {
  GPUIDeliverySuccess, GPUIDeliveryFailure, GPUIDeliveryEvent, GPUIDeliveryEnd,
  GPUIDeliveryMessage
};
void gpui_ios_bind(void (^send)(GPUIRequest, int64_t, NSString *, NSString *, NSData *),
                   void (^active)(BOOL));
void gpui_ios_deliver(GPUIDelivery kind, int64_t token, NSString *name, NSString *message, NSData *payload);

// 应用级事件：链接和状态恢复。Swift 宿主用 `GPUIEngine` 的同名封装（ios/swift/AppEvents.swift），
// 用法见 docs/links.md 和 docs/lifecycle.md。
/// 应用收到的链接，MoonBit 还没启动时先存着。
void gpui_ios_open_link(NSURL *url);
/// 场景连接时调用，参数是 `session.stateRestorationActivity`。
void gpui_ios_restore_state(NSUserActivity *_Nullable activity);
/// `stateRestorationActivityForScene:` 的返回值。
NSUserActivity *_Nullable gpui_ios_saved_state(void);
/// 应用有没有接入上面两个场景回调。
BOOL gpui_ios_scene_connected(void);

// 原生视图嵌入。协议见 docs/touch-and-platform-views.md，iOS 一侧的用法见 docs/host-ios.md。
// 应用启动时按 kind 登记工厂；MoonBit 里 `@ui.platform_view(kind, id, ...)` 第一次绘制时
// 宿主调用工厂创建视图，视图作为 Metal 画布之上的子视图，位置、裁剪和被 Moonbow 内容
// 盖住的部分（covers）都由宿主维护。所有回调都在主线程运行。
@interface GPUIPlatformViewRequest : NSObject
/// `platform_view` 的 id，同一窗口里唯一。
@property(nonatomic, readonly, copy) NSString *viewId;
@property(nonatomic, readonly, copy) NSString *kind;
/// 这个实例专用的通道名 `moonbow/platform_view/<kind>/<id>`，MoonBit 里用
/// `@ui.platform_view_channel(kind, id)` 得到同一个名字。
@property(nonatomic, readonly, copy) NSString *channel;
/// 交给工厂的 JSON（NSDictionary、NSArray、NSString、NSNumber），没有参数时为 nil。
@property(nonatomic, readonly, strong, nullable) id params;
/// 工厂无法创建视图时，先写下原因再返回 nil；MoonBit 一侧收到 `Failed(原因)`。
@property(nonatomic, copy, nullable) NSString *failure;
/// `params` 变化时回调（不重建视图）。可以多次登记，按登记顺序回调。
- (void)onParams:(void (^)(id _Nullable params))handler;
/// 视图被销毁（元素不再绘制、窗口断开）时回调，用来释放通道订阅和观察者。可以多次登记，
/// 销毁时后登记的先回调。
- (void)onDispose:(void (^)(void))handler;
@end

typedef UIView *_Nullable (^GPUIPlatformViewFactory)(GPUIPlatformViewRequest *request);
/// 登记 kind 对应的工厂；同名的覆盖旧的。框架不预先登记任何 kind。
void gpui_ios_register_platform_view(NSString *kind, GPUIPlatformViewFactory factory);
void gpui_ios_unregister_platform_view(NSString *kind);

NS_ASSUME_NONNULL_END
