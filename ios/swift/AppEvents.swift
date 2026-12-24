import UIKit

/// 应用级的事件。SceneDelegate 收到链接、系统要保存或恢复状态时调用这里，先交给插件，其余交给
/// MoonBit 的 `App::on_open_link` 和 `App::take_restored`。生命周期由框架自己监听，不用转发。
extension GPUIEngine {
    /// 在 `scene(_:willConnectTo:options:)` 里、创建 GPUIViewController 之前调用：放回系统保存的
    /// 状态，收下启动应用的链接。
    func connect(_ session: UISceneSession, _ options: UIScene.ConnectionOptions) {
        gpui_ios_restore_state(session.stateRestorationActivity)
        open(options.urlContexts)
        options.userActivities.forEach { open($0) }
    }

    /// 自定义协议的链接，在 `scene(_:openURLContexts:)` 里调用。
    func open(_ contexts: Set<UIOpenURLContext>) {
        contexts.forEach { open($0.url) }
    }

    /// Universal Links，在 `scene(_:continue:)` 里调用。返回是不是链接，不是的由应用自己处理。
    @discardableResult
    func open(_ activity: NSUserActivity) -> Bool {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL else { return false }
        open(url)
        return true
    }

    func open(_ url: URL) {
        if !plugins.open(url) { gpui_ios_open_link(url) }
    }

    /// 在 `stateRestorationActivity(for:)` 里返回它。没有要保存的内容时是 nil。应用自己也要保存
    /// 时，往它的 userInfo 里加。
    var stateRestorationActivity: NSUserActivity? { gpui_ios_saved_state() }
}
