import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let engine = GPUIEngine.shared
        // 放回系统保存的状态，收下启动应用的链接。
        engine.connect(session, connectionOptions)
        let root = engine.makeViewController()
        registerNativeServices(engine.messenger, root: root)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        self.window = window
        window.makeKeyAndVisible()
    }

    // 应用已在运行时收到的链接：自定义协议，和关联域名的 Universal Links。
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        GPUIEngine.shared.open(contexts)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        GPUIEngine.shared.open(userActivity)
    }

    // 退到后台时系统保存它，被系统回收后再打开时经 connect 放回来。
    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        GPUIEngine.shared.stateRestorationActivity
    }
}
