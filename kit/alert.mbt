// 提示条，移植自 gpui-kit 的 `alert.rs`（Apache-2.0）：图标、标题、正文，
// 可以带关闭按钮；`banner` 是贴边的横幅样式（没有圆角、不显示标题）。
// 正文是纯文字，也可以当作 Markdown 渲染（`Alert::markdown`）。

///|
#derive(Eq, Debug)
pub(all) enum AlertVariant {
  Default
  Info
  Success
  Warning
  Error
}

///|
fn AlertVariant::fg(self : AlertVariant) -> @scene.Rgba {
  let c = Theme::global().colors
  match self {
    Default => c.foreground
    Info => c.info
    Success => c.success
    Warning => c.warning
    Error => c.danger
  }
}

///|
fn AlertVariant::bg(self : AlertVariant) -> @scene.Rgba {
  let c = Theme::global().colors
  match self {
    Default => c.background
    Info => mix_oklab(c.info, transparent_white, 0.04)
    Success => mix_oklab(c.success, transparent_white, 0.04)
    Warning => mix_oklab(c.warning, transparent_white, 0.04)
    Error => mix_oklab(c.danger, transparent_white, 0.04)
  }
}

///|
fn AlertVariant::border(self : AlertVariant) -> @scene.Rgba {
  let c = Theme::global().colors
  match self {
    Default => c.border
    Info => mix_oklab(c.info, transparent_white, 0.3)
    Success => mix_oklab(c.success, transparent_white, 0.3)
    Warning => mix_oklab(c.warning, transparent_white, 0.3)
    Error => mix_oklab(c.danger, transparent_white, 0.3)
  }
}

///|
/// 提示条：图标、可选的标题、正文，可选的关闭按钮。
pub struct Alert {
  priv id : String
  priv mut message : RichText
  priv mut variant : AlertVariant
  priv mut icon : @icons.IconName
  priv mut title : String?
  priv mut size : Size
  priv mut banner : Bool
  priv mut visible : Bool
  priv mut on_close : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建提示条，正文是纯文字。`id` 在同一个父元素下要唯一。
pub fn Alert::new(id : String, message : String) -> Alert {
  {
    id,
    message: Plain(message),
    variant: Default,
    icon: Info,
    title: None,
    size: Medium,
    banner: false,
    visible: true,
    on_close: None,
    refine: None,
  }
}

///|
/// 信息：蓝色，信息图标。
pub fn Alert::info(id : String, message : String) -> Alert {
  Alert::new(id, message).with_variant(Info).icon(Info)
}

///|
/// 成功：绿色，对勾图标。
pub fn Alert::success(id : String, message : String) -> Alert {
  Alert::new(id, message).with_variant(Success).icon(CircleCheck)
}

///|
/// 警告：黄色，三角图标。
pub fn Alert::warning(id : String, message : String) -> Alert {
  Alert::new(id, message).with_variant(Warning).icon(TriangleExclamationPoint)
}

///|
/// 错误：红色，叉图标。
pub fn Alert::error(id : String, message : String) -> Alert {
  Alert::new(id, message).with_variant(Error).icon(CircleX)
}

///|
/// 换样式（颜色）；图标不跟着变，用 `Alert::icon` 换。
pub fn Alert::with_variant(self : Alert, variant : AlertVariant) -> Alert {
  self.variant = variant
  self
}

///|
/// 换图标。
pub fn Alert::icon(self : Alert, icon : @icons.IconName) -> Alert {
  self.icon = icon
  self
}

///|
pub fn Alert::title(self : Alert, title : String) -> Alert {
  self.title = Some(title)
  self
}

///|
/// 换正文：纯文字或 Markdown。
pub fn Alert::message(self : Alert, message : RichText) -> Alert {
  self.message = message
  self
}

///|
/// 把正文当作 Markdown 渲染：标题、列表、行内代码、链接等。
pub fn Alert::markdown(self : Alert) -> Alert {
  self.message = Markdown(self.message.source())
  self
}

///|
/// 尺寸：决定内边距、间距和圆角（大号用大圆角），以及关闭图标的大小。
pub fn Alert::with_size(self : Alert, size : Size) -> Alert {
  self.size = size
  self
}

///|
pub fn Alert::xsmall(self : Alert) -> Alert {
  self.with_size(XSmall)
}

///|
pub fn Alert::small(self : Alert) -> Alert {
  self.with_size(Small)
}

///|
pub fn Alert::large(self : Alert) -> Alert {
  self.with_size(Large)
}

///|
/// 横幅样式：占满容器宽度，没有圆角，内容垂直居中，不显示标题。
pub fn Alert::banner(self : Alert) -> Alert {
  self.banner = true
  self
}

///|
/// 是否显示，默认显示。不显示时不占位置。
pub fn Alert::visible(self : Alert, visible : Bool) -> Alert {
  self.visible = visible
  self
}

///|
/// 显示关闭按钮，点了调用 `handler`（参数是点击事件、窗口和应用；由调用方把
/// 提示条去掉，或者用 `Alert::visible(false)` 藏起来）。
pub fn Alert::on_close(
  self : Alert,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> Alert {
  self.on_close = Some(handler)
  self
}

///|
/// 在提示条根元素上追加样式，在它自己的样式之后调用。
pub fn Alert::refine(self : Alert, f : (@ui.Div) -> @ui.Div) -> Alert {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Alert with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Alert with fn render(self, window, app) {
  if !self.visible {
    return @ui.div().hidden().into_any()
  }
  let theme = Theme::global()
  let (radius, padding_x, padding_y, gap) : (Float, Float, Float, Float) = match
    self.size {
    XSmall => (theme.radius, 12.0, 6.0, 6.0)
    Small => (theme.radius, 12.0, 8.0, 6.0)
    Large => (theme.radius_lg, 20.0, 14.0, 12.0)
    _ => (theme.radius, 16.0, 10.0, 12.0)
  }
  let bg = self.variant.bg()
  let fg = self.variant.fg()
  let text_size = rem(0.875)
  let line_height = text_size * 1.5
  let root = h_flex()
    .flex_row_dir(app)
    .id(self.id)
    .w_full()
    .text_color(fg)
    .bg(bg)
    .px(padding_x)
    .py(padding_y)
    .gap(gap)
    .justify_between()
    .text_size(text_size)
    .line_height(line_height)
    .border(1.0)
    .border_color(self.variant.border())
  if !self.banner {
    root.rounded(radius).items_start() |> ignore
  }
  let icon = @ui.div().flex_none().child(@icons.icon(self.icon).decorative())
  if !self.banner {
    // 图标和第一行文字对齐
    let shift = text_line_shift(window, line_height)
    icon.mt((line_height - 16.0) / 2.0 + shift) |> ignore
  }
  let body = v_flex().flex_1().min_w(0.0).overflow_hidden()
  if !self.banner && self.title is Some(title) {
    body.child(@ui.div().w_full().truncate().font_weight(600).child(title))
    |> ignore
  }
  body.child(
    self.message.render(window, self.id, fg, text_size, line_height, rem(0.2)),
  )
  |> ignore
  let content = h_flex()
    .flex_row_dir(app)
    .flex_1()
    .min_w(0.0)
    .overflow_hidden()
    .gap(gap)
    .child(icon)
    .child(body)
  if self.banner {
    content.items_center() |> ignore
  } else {
    content.items_start() |> ignore
  }
  root.child(content) |> ignore
  if window.accessibility_recording() {
    // 错误、警告是要立刻让人知道的警告（`Alert`，打断式播报）；其余是状态（`Status`，
    // 等读完当前这句再播报）。名字取里面的标题和正文
    let urgent = self.variant is (Error | Warning)
    root
    .a11y_role(if urgent { Alert } else { Status })
    .a11y_live(if urgent { Assertive } else { Polite })
    |> ignore
  }
  if self.on_close is Some(handler) {
    let close_size = match self.size {
      Large => Size::Large
      _ => Size::Medium
    }
    let close_button = @ui.div()
      .id("close")
      .flex_none()
      .p(rem(0.125))
      .rounded(theme.radius)
      .cursor_pointer()
      .hover(s => s.bg(bg.opacity(0.8)))
      .active(s => s.bg(bg.opacity(0.9)))
      .on_click((event, window, app) => handler(event, window, app))
      .child(@icons.icon(X).size(close_size.icon_size()).decorative())
    if window.accessibility_recording() {
      close_button.a11y_role(Button).a11y_label(KitStrings::of(window).close)
      |> ignore
    }
    root.child(close_button) |> ignore
  }
  match self.refine {
    Some(f) => f(root).into_any()
    None => root.into_any()
  }
}
