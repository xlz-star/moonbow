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
/// 通道的用法见 Moonbow README 的“平台通道”。
@MainActor
func registerNativeServices(_ messenger: GPUIMessenger, root: UIViewController) {}
