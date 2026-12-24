// 画面铺满屏幕（`run` 的 `edge_to_edge`）：宿主把系统栏、刘海和软键盘占住的尺寸交进来，应用指定的
// 系统栏图标颜色交出去。没打开时宿主照旧把这些地方扣在画布外面，不调用 `set_insets`。

///|
/// 告诉宿主画布要不要铺满屏幕，并登记尺寸的入口：四边安全区和从屏幕底边量起的键盘高度，都是逻辑
/// 像素，在主线程调用。
#borrow(insets)
extern "C" fn bind_insets(
  edge_to_edge : Bool,
  insets : FuncRef[(Float, Float, Float, Float, Float) -> Unit],
) -> Unit = "gpui_mobile_bind_insets"

///|
/// 状态栏和导航栏图标的颜色：0 跟着窗口底色，1 浅色，2 深色。
extern "C" fn show_system_bars(status : Int32, navigation : Int32) -> Unit = "gpui_mobile_set_system_bars"

///|
priv struct SystemBars {
  mut sink : ((Int32, Int32) -> Unit)?
  mut shown : (Int32, Int32)
}

///|
let system_bars : SystemBars = { sink: None, shown: (0, 0), }

///|
fn set_insets(
  top : Float,
  right : Float,
  bottom : Float,
  left : Float,
  ime : Float,
) -> Unit {
  guard running.val is Some(host) else { return }
  host.window.set_insets({
    safe_area: { top, right, bottom, left, },
    ime: { ..@scene.Edges::all(0.0), bottom: ime, },
  })
}

///|
/// 应用换了系统栏图标的颜色时通知宿主，在提交画面之前。
fn flush_system_bars(window : @ui.Window) -> Unit {
  guard system_bars.sink is Some(sink) else { return }
  let code = (icons : @ui.SystemBarIcons?) => {
    match icons {
      None => 0
      Some(Light) => 1
      Some(Dark) => 2
    }
  }
  let (status, navigation) = window.system_bars()
  let wanted = (code(status), code(navigation))
  if system_bars.shown != wanted {
    system_bars.shown = wanted
    sink(wanted.0, wanted.1)
  }
}
