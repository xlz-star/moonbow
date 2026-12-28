// 加载转圈，移植自 gpui-kit 的 `spinner.rs`（Apache-2.0）：图标按缓入缓出
// 每 0.8 秒转一圈。系统开了“减少动态效果”时停在起点，不请求重绘。

///|
pub struct Spinner {
  priv mut size : Size
  priv mut icon : @icons.IconName
  priv mut color : @scene.Rgba?
  /// 转一圈的毫秒数
  priv mut speed : Double
  /// 缓动，默认缓入缓出
  priv mut easing : (Float) -> Float
  /// 不给读屏登记（按钮里的转圈，按钮自己已经标成忙碌）
  priv mut silent : Bool
}

///|
pub fn Spinner::new() -> Spinner {
  {
    size: Medium,
    icon: Loader,
    color: None,
    speed: 800.0,
    easing: @ui.ease_in_out,
    silent: false,
  }
}

///|
pub fn Spinner::with_size(self : Spinner, size : Size) -> Spinner {
  self.size = size
  self
}

///|
pub fn Spinner::xsmall(self : Spinner) -> Spinner {
  self.with_size(XSmall)
}

///|
pub fn Spinner::small(self : Spinner) -> Spinner {
  self.with_size(Small)
}

///|
pub fn Spinner::large(self : Spinner) -> Spinner {
  self.with_size(Large)
}

///|
/// 换一个图标，默认是 Lucide 的 `loader`。
pub fn Spinner::icon(self : Spinner, icon : @icons.IconName) -> Spinner {
  self.icon = icon
  self
}

///|
/// 颜色，默认继承文字颜色。
pub fn Spinner::color(self : Spinner, color : @scene.Rgba) -> Spinner {
  self.color = Some(color)
  self
}

///|
/// 转一圈的毫秒数，默认 800。
pub fn Spinner::speed(self : Spinner, millis : Double) -> Spinner {
  self.speed = millis
  self
}

///|
/// 缓动函数，默认缓入缓出。
pub fn Spinner::ease(self : Spinner, easing : (Float) -> Float) -> Spinner {
  self.easing = easing
  self
}

///|
pub impl @ui.IntoElement for Spinner with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Spinner with fn render(self, window, _app) {
  let size = self.size.icon_size()
  let icon = @icons.icon(self.icon).size(size).decorative()
  if self.color is Some(color) {
    icon.text_color(color) |> ignore
  }
  let full_turn = Float::from_double(@math.PI * 2.0)
  let root = @ui.div().flex_none().size(size).child(icon)
  if !self.silent && window.accessibility_recording() {
    root
    .a11y_role(ProgressIndicator)
    .a11y_label(KitStrings::of(window).loading)
    .a11y_busy()
    |> ignore
  }
  root
  |> @ui.with_animation(
    @ui.Animation::new(self.speed).repeat().with_easing(self.easing),
    (d, t) => d.rotate(t * full_turn),
    id="spinner",
  )
}
