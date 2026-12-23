// 窗口外壳的宿主接口。自绘标题栏（`kit` 的 `TitleBar`）要拖动窗口、最小化、最大化，这些系统操作
// 框架的 `Window` 没有提供，由平台层在创建窗口后设置 `WindowChrome::global()` 的字段。放在
// `ui` 里是为了让平台层（`platform`）不必依赖组件库：两边都只依赖这一份平台无关的数据。

///|
/// macOS 上给红绿灯留的宽度（`WindowChrome::traffic_light_inset` 的初始值）。
let window_chrome_traffic_light_inset : Float = 80.0

///|
/// 窗口外壳的宿主接口：平台层在创建（或每次打开）窗口后设置这里的字段，标题栏据此拖动窗口、
/// 响应窗口按钮。全应用共用一份（`WindowChrome::global`），回调都带上操作的 `Window`。
///
/// 平台层需要提供的能力：
///
/// - 窗口创建选项：标题栏透明、内容铺满整个窗口（macOS：`titlebarAppearsTransparent`、
///   `NSWindowStyleMaskFullSizeContentView`、隐藏标题；红绿灯位置约在 (9, 9)）；Windows、
///   Linux：无边框窗口（保留缩放边框和阴影）；
/// - `start_move`：开始系统的窗口拖动（macOS `performWindowDragWithEvent:`，Windows 向窗口
///   发 `WM_NCLBUTTONDOWN` 加 `HTCAPTION`，X11/Wayland 的 `_NET_WM_MOVERESIZE`、
///   `xdg_toplevel.move`）；
/// - `minimize`、`toggle_maximize`（macOS 的缩放 zoom）、`close`；
/// - `is_maximized`、`is_fullscreen`：标题栏据此换“最大化 / 还原”图标、macOS 全屏时收回
///   红绿灯留位。
///
/// 没设置时拖动、最小化、缩放什么也不做，关闭走 `Window::request_close`。
pub(all) struct WindowChrome {
  /// macOS 上红绿灯占的宽度，从窗口物理左边算起，默认 80；宿主的红绿灯位置不同时改它
  mut traffic_light_inset : Float
  /// 开始拖动窗口：标题栏上按下左键并移动后调用一次
  mut start_move : (Window, App) -> Unit
  mut minimize : (Window, App) -> Unit
  /// 最大化或还原（macOS 是缩放）
  mut toggle_maximize : (Window, App) -> Unit
  /// 双击标题栏的空白处：macOS 按系统偏好缩放或最小化，其余平台最大化或还原；默认同
  /// `toggle_maximize` 之前由宿主设置的值，所以宿主只需要设置一次 `toggle_maximize` 时，
  /// 这里要一起设置
  mut double_click : (Window, App) -> Unit
  /// 关闭窗口，默认 `window.request_close()`
  mut close : (Window, App) -> Unit
  mut is_maximized : (Window) -> Bool
  mut is_fullscreen : (Window) -> Bool
  /// 窗口能不能最小化、最大化（平铺式窗口管理器可能两者都不行）：不能的按钮不画
  mut can_minimize : Bool
  mut can_maximize : Bool
}

///|
fn WindowChrome::default() -> WindowChrome {
  {
    traffic_light_inset: window_chrome_traffic_light_inset,
    start_move: (_, _) => (),
    minimize: (_, _) => (),
    toggle_maximize: (_, _) => (),
    double_click: (_, _) => (),
    close: (window, _) => window.request_close() |> ignore,
    is_maximized: _ => false,
    is_fullscreen: _ => false,
    can_minimize: true,
    can_maximize: true,
  }
}

///|
let window_chrome : WindowChrome = WindowChrome::default()

///|
/// 应用的窗口外壳宿主接口，平台层设置它的字段。
pub fn WindowChrome::global() -> WindowChrome {
  window_chrome
}
