import UIKit

/// Moonbow 插件的宿主部分。插件包的 moonbow-plugin.json 在 ios.plugin 里写出实现类，mb 把
/// 插件的 Swift 源码和框架宿主编进同一个 Runner 模块，并生成注册代码：`GPUIEngine.start()`
/// 启动 MoonBit 之前创建每个插件，每个进程一次。插件在 init 里注册自己的通道，通道名以插件的
/// 模块名开头。
@MainActor
protocol GPUIPlugin: AnyObject {
    init(registrar: GPUIPluginRegistrar) throws
}

/// 插件拿到的宿主环境。监听都在主线程调用。
@MainActor
final class GPUIPluginRegistrar {
    let id: String
    let messenger: GPUIMessenger
    fileprivate var urlHandlers: [(URL) -> Bool] = []
    fileprivate var foregroundHandlers: [() -> Void] = []
    fileprivate var backgroundHandlers: [() -> Void] = []

    fileprivate init(id: String, messenger: GPUIMessenger) {
        self.id = id
        self.messenger = messenger
    }

    /// 前台窗口最上层的视图控制器，用作 Apple 登录、分享面板等系统界面的展示锚点。
    var viewController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// 应用收到的链接，自定义协议和 Universal Links 都有（需要 SceneDelegate 转发，见
    /// `GPUIEngine.open`）。返回 true 表示已处理，不再交给 MoonBit。
    /// 清单里要声明 `"hooks": ["open_url"]`，mb 才会检查应用是否转发。
    func onOpenURL(_ handler: @escaping (URL) -> Bool) { urlHandlers.append(handler) }

    func onForeground(_ handler: @escaping () -> Void) { foregroundHandlers.append(handler) }

    func onBackground(_ handler: @escaping () -> Void) { backgroundHandlers.append(handler) }
}

/// mb 生成的 GeneratedPlugins.swift 里的类实现这个协议。框架按名字查找它：工程还没有接入
/// 插件（同步组仍指向框架的 ios/swift）时找不到，框架照常运行。
@MainActor
protocol GPUIPluginList: AnyObject {
    static func register(_ registry: GPUIPlugins)
}

@MainActor
final class GPUIPlugins: NSObject {
    private let messenger: GPUIMessenger
    private var registrars: [GPUIPluginRegistrar] = []
    private var plugins: [AnyObject] = []

    fileprivate init(messenger: GPUIMessenger) {
        self.messenger = messenger
    }

    /// 由生成的注册代码调用。一个插件初始化失败只跳过它，不影响其他插件。
    func add<P: GPUIPlugin>(_ id: String, _ type: P.Type) {
        let registrar = GPUIPluginRegistrar(id: id, messenger: messenger)
        do {
            plugins.append(try type.init(registrar: registrar))
            registrars.append(registrar)
        } catch {
            NSLog("GPUIPlugins: 插件 %@ 注册失败：%@", id, String(describing: error))
        }
    }

    /// 只把场景收到的链接交给插件，返回插件处理过的，其余由应用自己处理。要连同 MoonBit 一起
    /// 转发，改用 `GPUIEngine.connect` 和 `GPUIEngine.open`。
    @discardableResult
    func open(_ contexts: Set<UIOpenURLContext>) -> Set<UIOpenURLContext> {
        contexts.filter { open($0.url) }
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        for registrar in registrars {
            for handler in registrar.urlHandlers where handler(url) { return true }
        }
        return false
    }

    fileprivate func attach() {
        (NSClassFromString("GPUIGeneratedPlugins") as? GPUIPluginList.Type)?.register(self)
        guard !registrars.isEmpty else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(foreground),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(background),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @objc private func foreground() {
        for registrar in registrars { registrar.foregroundHandlers.forEach { $0() } }
    }

    @objc private func background() {
        for registrar in registrars { registrar.backgroundHandlers.forEach { $0() } }
    }
}

extension GPUIEngine {
    /// 注册插件，在启动 MoonBit 之前调用，MoonBit 首帧就能用插件的通道。
    func attachPlugins() -> GPUIPlugins {
        let registry = GPUIPlugins(messenger: messenger)
        registry.attach()
        return registry
    }
}
