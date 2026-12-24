// 窗口里被系统占住的地方：状态栏、刘海、手势条和软键盘。移动端打开 `edge_to_edge` 之后画面铺满
// 整个屏幕，由应用按这里的尺寸留出位置；没打开时宿主已经把它们扣在画布外面，全是 0。

///|
/// 窗口四边被系统占住的宽度（逻辑像素），与 GPUI 的 `WindowInsets` 相同。
#derive(Eq, Debug)
pub(all) struct WindowInsets {
  /// 状态栏、刘海、导航栏和手势条
  safe_area : @scene.Edges
  /// 软键盘。从屏幕底边量起，已经包含它盖住的手势条
  ime : @scene.Edges
}

///|
/// 四边都没有被占住。
pub fn WindowInsets::none() -> WindowInsets {
  { safe_area: @scene.Edges::all(0.0), ime: @scene.Edges::all(0.0), }
}

///|
/// 内容要避开的宽度：每一边取 `safe_area` 和 `ime` 里较大的。两者从同一条边量起，不能相加。
pub fn WindowInsets::effective(self : WindowInsets) -> @scene.Edges {
  let { safe_area: a, ime: b, } = self
  {
    top: a.top.max(b.top),
    right: a.right.max(b.right),
    bottom: a.bottom.max(b.bottom),
    left: a.left.max(b.left),
  }
}

///|
/// 窗口里被系统占住的地方。软键盘弹出、收起的过程中每帧更新，变化时整窗重绘，所以在 `render` 里
/// 直接读：
///
/// ```mbt nocheck
/// let insets = window.insets().effective()
/// @ui.div().size_full().pt(insets.top).pb(insets.bottom)
/// ```
///
/// 桌面、浏览器和没打开 `edge_to_edge` 的移动端应用总是 0。
pub fn Window::insets(self : Window) -> WindowInsets {
  self.insets
}

///|
/// 平台层在系统栏、刘海或软键盘变化时调用。
pub fn Window::set_insets(self : Window, insets : WindowInsets) -> Unit {
  if self.insets != insets {
    self.insets = insets
    self.refresh()
  }
}

///|
/// 内容区里没有被系统占住的部分（窗口坐标）。弹层默认收在它里面，见 `Positioner`。
pub fn Window::safe_bounds(self : Window) -> @scene.Bounds {
  let (width, height) = self.viewport_size()
  let edges = self.insets.effective()
  @scene.Bounds::new(
    edges.left,
    edges.top,
    (width - edges.left - edges.right).max(0.0),
    (height - edges.top - edges.bottom).max(0.0),
  )
}

///|
/// 系统栏上时间、电量和按钮的颜色。
#derive(Eq, Debug)
pub(all) enum SystemBarIcons {
  /// 浅色，用在深色背景上
  Light
  /// 深色，用在浅色背景上
  Dark
}

///|
/// 指定系统栏图标的颜色。不传的那一栏跟着窗口底色（`Window::set_background`）的明暗走，
/// 每次调用都重新决定两栏。
///
/// 画面铺满屏幕时，状态栏后面是应用自己画的内容，明暗可能和窗口底色不同，例如顶部是一张深色图片。
/// iOS 的手势条由系统决定颜色，`navigation` 只对 Android 和鸿蒙有效。
pub fn Window::set_system_bars(
  self : Window,
  status? : SystemBarIcons,
  navigation? : SystemBarIcons,
) -> Unit {
  if self.system_bars != (status, navigation) {
    self.system_bars = (status, navigation)
    self.request_redraw()
  }
}

///|
/// `set_system_bars` 指定的（状态栏, 导航栏）图标颜色。宿主每次呈现时读它。
pub fn Window::system_bars(self : Window) -> (SystemBarIcons?, SystemBarIcons?) {
  self.system_bars
}
