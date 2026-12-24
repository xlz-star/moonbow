// 键盘布局。`Keystroke::key` 已经是当前布局下的字符，绑定不用管布局；这里只提供查询和变化
// 通知，给显示快捷键、按布局选默认键位的界面用。

///|
/// 系统当前的键盘布局。
#derive(Eq, Debug)
pub(all) struct KeyboardLayout {
  /// 系统给的标识：macOS 是输入源编号（`com.apple.keylayout.German`），Windows 是布局
  /// 编号（`00000407`），X11 是 XKB 布局名（`de`）；Wayland 只有显示名，和 `name` 相同
  id : String
  /// 给用户看的名字（`German`）
  name : String
}

///|
/// 当前的键盘布局；宿主拿不到时为 `None`（浏览器、iOS、Android、鸿蒙）。
pub fn App::keyboard_layout(self : App) -> KeyboardLayout? {
  self.keyboard_layout
}

///|
/// 宿主启动时和系统布局变化时调用。变化时所有窗口重绘，并通知
/// `App::observe_keyboard_layout` 登记的回调。
pub fn App::set_keyboard_layout(self : App, layout : KeyboardLayout?) -> Unit {
  guard self.keyboard_layout != layout else { return }
  self.keyboard_layout = layout
  self.update(() => {
    self.refresh_windows()
    for entry in self.keyboard_layout_observers.copy() {
      (entry.1)(layout, self)
    }
  })
}

///|
/// 键盘布局变化时调用 `f`，参数是新的布局。
pub fn App::observe_keyboard_layout(
  self : App,
  f : (KeyboardLayout?, App) -> Unit,
) -> Subscription {
  let key = self.next_id()
  self.keyboard_layout_observers.push((key, f))
  {
    cancel: Some(() => {
      self.keyboard_layout_observers.retain(entry => entry.0 != key)
    }),
  }
}
