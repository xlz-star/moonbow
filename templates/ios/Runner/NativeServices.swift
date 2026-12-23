import UIKit

/// 在这里登记 MoonBit 调用的原生通道，例如：
///
///     messenger.setMethodHandler("device") { method, _ in
///         switch method {
///         case "model": return .string(UIDevice.current.model)
///         default: throw GPUIChannelError("not_implemented", method)
///         }
///     }
///
/// 也在这里登记原生视图工厂（MoonBit 里 `@ui.platform_view("webview", id, params=...)` 嵌入它），例如：
///
///     GPUIPlatformViews.register("webview") { context in
///         let web = WKWebView()
///         if case .map(let params) = context.params, case .string(let url)? = params["url"] {
///             web.load(URLRequest(url: URL(string: url)!))
///         }
///         return web
///     }
///
/// 框架不预先登记任何 kind；用法见 docs/host-ios.md。
///
/// 通道的用法见 Moonbow README 的“平台通道”。
@MainActor
func registerNativeServices(_ messenger: GPUIMessenger, root: UIViewController) {}
