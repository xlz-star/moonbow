// 桌面自定义标题栏，移植自 gpui-kit 的 `title_bar.rs`（Apache-2.0）：窗口顶部 34 像素高的
// 一条栏，里面放应用自己的内容；用它代替系统标题栏，所以窗口要用“透明标题栏、内容铺满
// 整个窗口”的方式创建（见下面“宿主接口”）。
//
// - macOS：系统自己画红绿灯，标题栏在起点边留出 80 像素（物理左边，从右往左时也一样；
//   全屏时没有红绿灯，只留 12 像素）；
// - Windows、Linux：标题栏在终点边自己画最小化、最大化（还原）、关闭三个按钮，每个 34
//   像素宽，关闭的悬停色是危险色；Windows 的按钮跟着布局方向，Linux 的总在物理右边；
// - 其余平台（手机）：只有一条栏，没有窗口按钮；
// - 栏上没被控件占用的地方是拖动区域：按住左键移动超过 2 像素开始拖动窗口，双击缩放。
//
// 宿主接口：窗口的拖动、最小化、最大化、关闭这些系统操作框架的 `Window` 没有提供，由平台层
// 在创建窗口后设置 `@ui.WindowChrome::global()` 的字段（见 `@ui.WindowChrome`）。没设置时拖动、
// 最小化、缩放什么也不做，关闭走 `Window::request_close`。
//
// 与 gpui-kit 的不同：
//
// - 窗口按钮不依赖 GPUI 的 `WindowControlArea`（窗口系统的命中测试）；按钮和拖动都用
//   `@ui.WindowChrome` 的回调实现；
// - 没有 Linux 的窗口按钮布局设置（gpui-kit 读桌面的按钮顺序），固定最小化、最大化、
//   关闭三个；没有“窗口菜单”（Linux 右键标题栏）；
// - 栏上的交互控件要用 `TitleBar::control` 加（挡住下面的拖动层），直接 `child` 加的
//   元素按下后拖动会移动窗口（gpui-kit 靠按钮阻止默认行为来区分）；
// - 读屏：整条栏是一个 `TitleBar`；窗口按钮是有名字的 `Button`（“最小化”“最大化”或“还原”
//   “关闭”，名字跟着界面语言走，和悬停提示独立）；拖动层没有语义，macOS 的红绿灯归系统。

///|
/// 标题栏的高度。
pub let title_bar_height : Float = 34.0

///|
/// 标题栏里文字缩放的上限：栏高跟系统的窗口按钮配套，不能跟着长，再大小号按钮就放不下。
let title_bar_max_text_scale : Float = 1.4

///|
/// 非 macOS 平台标题栏起点边的内边距。
let title_bar_start_padding : Float = 12.0

///|
/// 开始拖动窗口前鼠标要移动的距离（逻辑像素）。
let title_bar_drag_threshold : Float = 2.0

///|
/// 标题栏按哪个平台的习惯排布。
#derive(Eq, Debug)
pub(all) enum TitleBarPlatform {
  /// 系统自己画红绿灯，标题栏留位
  MacOS
  /// 标题栏自己在终点边画窗口按钮，按钮跟着布局方向
  Windows
  /// 标题栏自己在物理右边画窗口按钮
  Linux
  /// 没有窗口按钮，也不留位（手机、应用自己处理）
  Plain
}

///|
/// 当前编译的目标平台对应的排布。
pub fn TitleBarPlatform::current() -> TitleBarPlatform {
  if @host.MACOS {
    MacOS
  } else if @host.WINDOWS {
    Windows
  } else if @host.LINUX {
    Linux
  } else {
    Plain
  }
}

///|
/// 标题栏的拖动状态：左键在栏上按下的位置，没按下时为空。
priv struct TitleBarDrag {
  mut down : @ui.Point?
}

///|
let title_bar_drags : @ui.KeyedState[TitleBarDrag] = @ui.KeyedState::new()

///|
priv enum TitleBarButton {
  Minimize
  Maximize
  Restore
  Close
}

///|
fn TitleBarButton::id(self : TitleBarButton) -> String {
  match self {
    Minimize => "minimize"
    Maximize => "maximize"
    Restore => "restore"
    Close => "close"
  }
}

///|
/// 提示气泡和读屏读出的名字，跟着界面语言走。
fn TitleBarButton::label(self : TitleBarButton, text : KitStrings) -> String {
  match self {
    Minimize => text.minimize
    Maximize => text.maximize
    Restore => text.restore
    Close => text.close
  }
}

///|
fn TitleBarButton::icon(self : TitleBarButton) -> @icons.IconName {
  match self {
    Minimize => Minus
    Maximize => Square
    Restore => Copy
    Close => X
  }
}

///|
/// 标题栏。
///
/// ```mbt nocheck
/// TitleBar::new()
///   .child("我的应用")
///   .control(Button::new("share").label("分享").ghost())
/// ```
pub struct TitleBar {
  priv children : Array[@ui.AnyElement]
  priv mut window_controls : Bool
  priv mut platform : TitleBarPlatform?
  priv mut on_close_window : ((@ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn TitleBar::new() -> TitleBar {
  {
    children: [],
    window_controls: true,
    platform: None,
    on_close_window: None,
    refine: None,
  }
}

///|
/// 在栏里加内容。按下它们拖动窗口（栏上空白处也一样）；交互控件用 `control`。
pub fn[E : @ui.IntoElement] TitleBar::child(
  self : TitleBar,
  child : E,
) -> TitleBar {
  self.children.push(child.into_any())
  self
}

///|
/// 在栏里加交互控件（按钮、下拉框、标签栏）：它挡住下面的拖动层，在它上面按下不会拖动窗口。
pub fn[E : @ui.IntoElement] TitleBar::control(
  self : TitleBar,
  control : E,
) -> TitleBar {
  self.children.push(@ui.div().occlude().child(control).into_any())
  self
}

///|
/// Windows、Linux 上是不是画最小化、最大化、关闭按钮，默认画。窗口自己在栏里放了窗口按钮时
/// 关掉。macOS 的红绿灯归系统，留位不受它影响。
pub fn TitleBar::window_controls(self : TitleBar, visible : Bool) -> TitleBar {
  self.window_controls = visible
  self
}

///|
/// 指定按哪个平台排布，默认按编译的目标平台。
pub fn TitleBar::platform(
  self : TitleBar,
  platform : TitleBarPlatform,
) -> TitleBar {
  self.platform = Some(platform)
  self
}

///|
/// 点关闭按钮时调用，代替 `@ui.WindowChrome::close`（例如先询问是否保存）。
pub fn TitleBar::on_close_window(
  self : TitleBar,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> TitleBar {
  self.on_close_window = Some(handler)
  self
}

///|
/// 在标题栏自己的样式之后再追加样式。
pub fn TitleBar::refine(self : TitleBar, f : (@ui.Div) -> @ui.Div) -> TitleBar {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for TitleBar with fn into_any(self) {
  @ui.component(self)
}

///|
/// 标题栏底色：标题栏色和背景色按 55:45 混合，到标题栏色的竖向渐变。
fn title_bar_background() -> @scene.Background {
  let theme = Theme::global()
  let bar = theme.colors.title_bar
  let page = theme.colors.background
  let mixed : @scene.Rgba = {
    r: bar.r * 0.55 + page.r * 0.45,
    g: bar.g * 0.55 + page.g * 0.45,
    b: bar.b * 0.55 + page.b * 0.45,
    a: bar.a * 0.55 + page.a * 0.45,
  }
  @scene.linear_gradient(
    180.0,
    @scene.linear_color_stop(mixed, 0.0),
    @scene.linear_color_stop(bar, 1.0),
  )
}

///|
/// 一个窗口按钮：34 像素宽、占满栏高，悬停变色，点击调用 `handler`。
fn title_bar_button(
  button : TitleBarButton,
  window : @ui.Window,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  let c = Theme::global().colors
  let close = button is Close
  let (hover_bg, hover_fg, active_bg) = if close {
    (c.danger, c.danger_foreground, c.danger_active)
  } else {
    (c.secondary_hover, c.secondary_foreground, c.secondary_active)
  }
  let root = h_flex()
    .id(button.id())
    .w(title_bar_height)
    .h_full()
    .flex_none()
    .justify_center()
    .occlude()
    .hover(style => style.bg(hover_bg).text_color(hover_fg))
    .active(style => style.bg(active_bg).text_color(hover_fg))
    .on_click((_, window, app) => {
      window.stop_propagation()
      handler(window, app)
    })
    .child(@icons.icon(button.icon()).size(rem(0.875)).decorative())
  let label = button.label(KitStrings::of(window))
  if window.accessibility_recording() {
    root.a11y_role(Button).a11y_label(label) |> ignore
  }
  with_tooltip_content(
    root,
    "\{button.id()}-tooltip",
    Tooltip::new(label),
    window,
  )
}

///|
/// 栏终点边的窗口按钮：最小化、最大化（或还原）、关闭；窗口不支持的不画。
fn TitleBar::window_buttons(
  self : TitleBar,
  chrome : @ui.WindowChrome,
  window : @ui.Window,
  app : @ui.App,
  physical : Bool,
) -> @ui.Div {
  let row = h_flex().h_full().flex_none()
  if physical {
    row.flex_row() |> ignore
  } else {
    row.flex_row_dir(app) |> ignore
  }
  if chrome.can_minimize {
    row.child(title_bar_button(Minimize, window, chrome.minimize)) |> ignore
  }
  if chrome.can_maximize {
    let button = if (chrome.is_maximized)(window) { Restore } else { Maximize }
    row.child(title_bar_button(button, window, chrome.toggle_maximize))
    |> ignore
  }
  let close = match self.on_close_window {
    Some(handler) => handler
    None => chrome.close
  }
  row.child(title_bar_button(Close, window, close)) |> ignore
  row
}

///|
pub impl @ui.RenderOnce for TitleBar with fn render(self, window, app) {
  let theme = Theme::global()
  let chrome = @ui.WindowChrome::global()
  let platform = self.platform.unwrap_or(TitleBarPlatform::current())
  let fullscreen = (chrome.is_fullscreen)(window)
  // macOS 和 Linux 的栏按物理方向排：红绿灯、Linux 的窗口按钮不跟着布局方向走
  let physical = platform is (MacOS | Linux)
  let root = h_flex()
    .id("title-bar")
    .h(title_bar_height)
    .max_text_scale(title_bar_max_text_scale)
    .justify_between()
    .border_b(1.0)
    .border_color(theme.colors.title_bar_border)
    .bg(title_bar_background())
    .text_color(theme.colors.foreground)
  if window.accessibility_recording() {
    root.a11y_role(TitleBar) |> ignore
  }
  if physical {
    root.flex_row() |> ignore
  } else {
    root.flex_row_dir(app) |> ignore
  }
  match platform {
    MacOS =>
      root.pl(
        if fullscreen {
          title_bar_start_padding
        } else {
          chrome.traffic_light_inset
        },
      )
      |> ignore
    Linux => root.pl(title_bar_start_padding) |> ignore
    Windows | Plain => root.ps(title_bar_start_padding, app) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  // 拖动：左键在栏上按下，移动超过阈值开始拖动窗口；双击缩放。栏上的拖动层铺满整个栏，
  // 在子元素下面，`control` 加的控件挡住它
  let drag = window.use_keyed_state(title_bar_drags, "title-bar", () => {
    down: None,
  })
  let layer = @ui.div()
    .absolute()
    .top(0.0)
    .left(0.0)
    .right(0.0)
    .bottom(0.0)
    .window_drag_area()
    .on_mouse_down(Left, (event, window, app) => {
      if window.click_count() >= 2 {
        drag.down = None
        (chrome.double_click)(window, app)
      } else {
        drag.down = Some(event.position)
      }
    })
    .on_mouse_move((event, window, app) => {
      if drag.down is Some(origin) {
        let dx = event.position.x - origin.x
        let dy = event.position.y - origin.y
        if dx.abs() > title_bar_drag_threshold ||
          dy.abs() > title_bar_drag_threshold {
          drag.down = None
          (chrome.start_move)(window, app)
        }
      }
    })
    .on_mouse_up(Left, (_, _, _) => drag.down = None)
  root.child(layer) |> ignore
  let bar = h_flex()
    .flex_row_dir(app)
    .h_full()
    .flex_1()
    .min_w(0.0)
    .gap(8.0)
    .justify_between()
    .children(self.children)
  root.child(bar) |> ignore
  let controls = self.window_controls &&
    platform is (Windows | Linux) &&
    !fullscreen
  if controls {
    root.child(self.window_buttons(chrome, window, app, platform is Linux))
    |> ignore
  }
  @ui.div().flex_none().child(root).into_any()
}
