// 状态栏，移植自 gpui-kit 的 `status_bar.rs`（Apache-2.0）：窗口或面板底部的一条横栏，
// 分左、中、右三个区域，对应原生框架里的状态栏（Windows `StatusStrip`、WPF
// `StatusBar`、macOS 状态栏）。`left`、`right` 把内容钉在两端（从右往左时镜像），
// `child` 加到中间区域，中间区域的对齐跟着两端有没有内容走：左右都有时居中，只有左边
// 时靠终点边，其余靠起点边（像一个普通容器）。每个区域放什么元素都行：文字、图标、
// 幽灵按钮、竖分隔线。
//
// 读屏：整个状态栏是一个 `Status`，名字取里面的文字（“第 1 行，第 1 列 UTF-8”）。它不是
// 实时区域，内容变化时读屏不会自己念出来（光标位置、行号这类频繁变化的内容念出来是
// 噪音）；需要播报的状态在 `refine` 里给根元素加 `a11y_live(Polite)`，或者用
// `Window::announce`。里面的按钮、链接仍是各自的节点。

///|
/// 状态栏。
///
/// ```mbt nocheck
/// StatusBar::new().left("第 1 行，第 1 列").right("UTF-8")
/// ```
pub struct StatusBar {
  priv left : Array[@ui.AnyElement]
  priv right : Array[@ui.AnyElement]
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn StatusBar::new() -> StatusBar {
  { left: [], right: [], children: [], refine: None, }
}

///|
/// 在起点边的区域末尾加一个元素，可以调用多次。
pub fn[E : @ui.IntoElement] StatusBar::left(
  self : StatusBar,
  child : E,
) -> StatusBar {
  self.left.push(child.into_any())
  self
}

///|
/// 在终点边的区域末尾加一个元素，可以调用多次。
pub fn[E : @ui.IntoElement] StatusBar::right(
  self : StatusBar,
  child : E,
) -> StatusBar {
  self.right.push(child.into_any())
  self
}

///|
/// 在中间区域加一个元素。
pub fn[E : @ui.IntoElement] StatusBar::child(
  self : StatusBar,
  child : E,
) -> StatusBar {
  self.children.push(child.into_any())
  self
}

///|
/// 在状态栏自己的样式之后再追加样式（高度、外边距）。
pub fn StatusBar::refine(
  self : StatusBar,
  f : (@ui.Div) -> @ui.Div,
) -> StatusBar {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for StatusBar with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for StatusBar with fn render(self, window, app) {
  let theme = Theme::global()
  let has_left = !self.left.is_empty()
  let has_right = !self.right.is_empty()
  // 左、右区域是起点、终点区域：从右往左时镜像
  let region = () => h_flex().flex_row_dir(app).overflow_hidden().gap(rem(0.5))
  let root = h_flex()
    .flex_row_dir(app)
    .gap(rem(0.5))
    .py(rem(0.25))
    .px(rem(0.5))
    .border_t(1.0)
    .border_color(theme.colors.status_bar_border)
    .bg(theme.tokens.status_bar)
    .text_size(rem(0.75))
    .text_color(theme.colors.muted_foreground)
  if window.accessibility_recording() {
    root.a11y_role(Status) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if has_left {
    root.child(region().children(self.left)) |> ignore
  }
  let middle = region().flex_1()
  if has_left && has_right {
    middle.justify_center() |> ignore
  } else if has_left {
    middle.justify_flex_end() |> ignore
  }
  root.child(middle.children(self.children)) |> ignore
  if has_right {
    root.child(region().children(self.right)) |> ignore
  }
  root.into_any()
}
