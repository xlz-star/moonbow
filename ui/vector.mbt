///|
/// SVG 图标元素：把 SVG 文档缩放到元素大小画出来，按 alpha 通道着色，颜色
/// 默认继承文字颜色（与 GPUI 的 `svg()` 一致）。尺寸需要用 `size` / `w` / `h`
/// 给出，否则为 0。
struct Svg {
  source : String
  style : Style
  mut color : @scene.Rgba?
  mut resolved_color : @scene.Rgba
  /// 给读屏读的描述，见 `Svg::alt`
  mut alt : String?
  /// 纯装饰，读屏跳过，见 `Svg::decorative`
  mut decorative : Bool
}

///|
/// `source` 是 SVG 文档的内容。
pub fn svg(source : String) -> Svg {
  {
    source,
    style: Style::new(),
    color: None,
    resolved_color: default_text.color,
    alt: None,
    decorative: false,
  }
}

///|
/// 图标的描述，读屏读它；放在按钮里时成为按钮名字的一部分（图标按钮的名字）。
pub fn Svg::alt(self : Svg, description : String) -> Svg {
  self.alt = Some(description)
  self
}

///|
/// 标记为纯装饰：读屏跳过，语义树里没有它。
pub fn Svg::decorative(self : Svg) -> Svg {
  self.decorative = true
  self
}

///|
pub fn Svg::size(self : Svg, size : Float) -> Svg {
  self.style.width = Px(size)
  self.style.height = Px(size)
  self
}

///|
pub fn Svg::w(self : Svg, width : Float) -> Svg {
  self.style.width = Px(width)
  self
}

///|
pub fn Svg::h(self : Svg, height : Float) -> Svg {
  self.style.height = Px(height)
  self
}

///|
/// 不随 flex 容器伸缩。
pub fn Svg::flex_none(self : Svg) -> Svg {
  self.style.flex_grow = 0.0
  self.style.flex_shrink = 0.0
  self
}

///|
/// 图标颜色；不设置时用继承的文字颜色。
pub fn Svg::text_color(self : Svg, color : @scene.Rgba) -> Svg {
  self.color = Some(color)
  self
}

///|
pub impl IntoElement for Svg with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend Svg with IntoElement::{into_any}

///|
pub impl Element for Svg with fn request_layout(self, window) {
  self.resolved_color = self.color.unwrap_or(window.text_style().color)
  window.request_layout(self.style, [])
}

///|
pub impl Element for Svg with fn prepaint(self, bounds, window) {
  if window.a11y_on {
    window.a11y_image(self.alt, self.decorative, bounds)
  }
  if window.inspecting {
    window.inspect_record(Svg, bounds, color=self.resolved_color) |> ignore
  }
}

///|
pub impl Element for Svg with fn paint(self, bounds, window) {
  // 没自己设颜色时跟着外层的文字颜色（悬停等状态样式可能改了它）
  let color = match self.color {
    Some(color) => color
    None => window.inherited_text_color(self.resolved_color)
  }
  window.paint_svg(self.source, bounds, color)
}

///|
/// 自绘元素：绘制阶段用元素的位置调用 `paint`，在里面用 `Window::paint_path`、
/// `paint_quad` 等直接输出图元（与 GPUI 的 `canvas()` 一致）。
struct Canvas {
  paint : (@scene.Bounds, Window) -> Unit
  style : Style
}

///|
pub fn canvas(paint : (@scene.Bounds, Window) -> Unit) -> Canvas {
  { paint, style: Style::new(), }
}

///|
pub fn Canvas::size(self : Canvas, size : Float) -> Canvas {
  self.style.width = Px(size)
  self.style.height = Px(size)
  self
}

///|
pub fn Canvas::w(self : Canvas, width : Float) -> Canvas {
  self.style.width = Px(width)
  self
}

///|
pub fn Canvas::h(self : Canvas, height : Float) -> Canvas {
  self.style.height = Px(height)
  self
}

///|
/// 占满 flex 容器的剩余空间。
pub fn Canvas::flex_1(self : Canvas) -> Canvas {
  self.style.flex_grow = 1.0
  self.style.flex_shrink = 1.0
  self.style.flex_basis = Fraction(0.0)
  self
}

///|
pub impl IntoElement for Canvas with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend Canvas with IntoElement::{into_any}

///|
pub impl Element for Canvas with fn request_layout(self, window) {
  window.request_layout(self.style, [])
}

///|
pub impl Element for Canvas with fn prepaint(_, _, _) {

}

///|
pub impl Element for Canvas with fn paint(self, bounds, window) {
  (self.paint)(bounds, window)
}
