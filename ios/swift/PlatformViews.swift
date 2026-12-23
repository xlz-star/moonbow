import UIKit

// 原生视图嵌入的 Swift 接口（ObjC 实现在 ios/platform_views.c，协议见
// docs/touch-and-platform-views.md，用法见 docs/host-ios.md）。
//
// MoonBit 里 `@ui.platform_view("map", "home-map", params={...})` 第一次绘制时，框架按 kind
// 找这里登记的工厂创建 UIView；视图盖在 Metal 画布上面，位置、裁剪和被 Moonbow 内容盖住的部分
// 由宿主维护。应用启动时登记，例如在 `registerNativeServices` 里：
//
//     GPUIPlatformViews.register("map") { context in
//         let map = MKMapView()
//         context.messenger.setMethodHandler(context.channel) { method, _ in
//             switch method {
//             case "center": return .string("\(map.centerCoordinate)")
//             default: throw GPUIChannelError("not_implemented", method)
//             }
//         }
//         context.onParams { params in /* 参数变了：更新，不重建 */ }
//         return map
//     }

/// 工厂创建视图时拿到的信息。
@MainActor
struct GPUIPlatformViewContext {
    /// `platform_view` 的 id，同一窗口里唯一。
    let id: String
    let kind: String
    /// 这个实例专用的通道名 `moonbow/platform_view/<kind>/<id>`。视图销毁时框架自动清掉
    /// 登记在这个名字上的处理器。
    let channel: String
    /// 创建时的参数；没有参数时是 `.null`。
    let params: GPUIValue
    let messenger: GPUIMessenger
    fileprivate let request: GPUIPlatformViewRequest

    /// 参数变化时回调（不重建视图）。
    func onParams(_ handler: @escaping @MainActor (GPUIValue) -> Void) {
        request.onParams { params in
            MainActor.assumeIsolated { handler(GPUIValue(json: params)) }
        }
    }

    /// 视图被销毁（元素不再绘制、页面离开）时回调，用来释放观察者和网络请求。
    func onDispose(_ handler: @escaping @MainActor () -> Void) {
        request.onDispose { MainActor.assumeIsolated { handler() } }
    }
}

/// 工厂用它说明创建失败的原因；MoonBit 一侧收到 `Failed(原因)`。
struct GPUIPlatformViewError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@MainActor
enum GPUIPlatformViews {
    /// 登记 kind 对应的工厂；同名的覆盖旧的。框架不预先登记任何 kind。
    static func register(
        _ kind: String,
        factory: @escaping @MainActor (GPUIPlatformViewContext) throws -> UIView
    ) {
        gpui_ios_register_platform_view(kind) { request in
            MainActor.assumeIsolated {
                let messenger = GPUIEngine.shared.messenger
                let context = GPUIPlatformViewContext(
                    id: request.viewId, kind: request.kind, channel: request.channel,
                    params: GPUIValue(json: request.params), messenger: messenger, request: request)
                // 先登记清理：视图销毁时清掉这个实例通道上的全部处理器。
                let channel = request.channel
                request.onDispose {
                    MainActor.assumeIsolated {
                        messenger.setMethodHandler(channel, nil)
                        messenger.setBinaryHandler(channel, nil)
                        messenger.setStreamHandler(channel, nil)
                    }
                }
                do {
                    return try factory(context)
                } catch {
                    request.failure = String(describing: error)
                    return nil
                }
            }
        }
    }

    static func unregister(_ kind: String) {
        gpui_ios_unregister_platform_view(kind)
    }
}

extension GPUIValue {
    /// 把 JSON 解析出来的对象（NSDictionary、NSArray、NSString、NSNumber、NSNull、nil）转成通道值。
    init(json: Any?) {
        switch json {
        case nil, is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if CFNumberIsFloatType(number) {
                self = .double(number.doubleValue)
            } else {
                self = .int(number.int64Value)
            }
        case let text as String:
            self = .string(text)
        case let list as [Any]:
            self = .list(list.map { GPUIValue(json: $0) })
        case let map as [String: Any]:
            self = .map(map.mapValues { GPUIValue(json: $0) })
        default:
            self = .null
        }
    }
}
