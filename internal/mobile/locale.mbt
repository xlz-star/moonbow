// 系统语言：宿主在启动和系统语言变化时调用。协议见 `docs/i18n.md`。

///|
/// 把系统语言偏好（从高到低，标签原样用操作系统的写法）交给应用。界面语言、kit 文案和
/// 布局方向随之变化；解析、去重和跳过不合法的标签由框架负责。重复传同样的标签没有代价。
pub fn set_system_locale_tags(tags : Array[String]) -> Unit {
  guard running.val is Some(host) else { return }
  host.window.app().set_system_locale_tags(tags)
}
