import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let engine = GPUIEngine.shared
        // 冷启动带来的链接先交给插件（插件声明了 open_url 时需要）。
        engine.plugins.open(connectionOptions.urlContexts)
        let root = engine.makeViewController()
        registerNativeServices(engine.messenger, root: root)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        self.window = window
        window.makeKeyAndVisible()
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        // 插件没有处理的链接留给应用自己处理。
        _ = contexts.subtracting(GPUIEngine.shared.plugins.open(contexts))
    }
}
