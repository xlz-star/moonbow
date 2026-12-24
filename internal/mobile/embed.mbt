// 触屏选择菜单、放大镜和原生视图的宿主接口。协议见
// `docs/touch-and-platform-views.md`。
//
// 出口（框架通知宿主）是宿主平台包在启动时登记的回调：iOS、Android、鸿蒙各自把
// 回调接到自己的 C 函数或 JNI 方法上，这里不直接声明 C 符号，没有登记时什么都
// 不做。入口（宿主通知框架）是下面的 `pub fn`，都在主线程调用。

///|
priv struct Sinks {
  mut platform_views : ((String) -> Unit)?
  mut show_edit_menu : ((Int32, Float, Float, Float, Float, Int32) -> Unit)?
  mut hide_edit_menu : (() -> Unit)?
  mut magnifier : ((Bool, Float, Float, Float, Float, Float, Float, Float) -> Unit)?
  mut background : ((@scene.Rgba) -> Unit)?
  /// 上次告诉宿主的底色
  mut shown_background : @scene.Rgba?
  mut render_unavailable : ((Bool) -> Unit)?
  /// 系统编辑菜单正显示着：之后没有菜单了才需要通知宿主关闭
  mut menu_shown : Bool
  /// 放大镜正显示着
  mut magnifier_shown : Bool
}

///|
let sinks : Sinks = {
  platform_views: None,
  show_edit_menu: None,
  hide_edit_menu: None,
  magnifier: None,
  background: None,
  shown_background: None,
  render_unavailable: None,
  menu_shown: false,
  magnifier_shown: false,
}

///|
/// 登记原生视图同步的出口：每次有变化时收到一份 JSON（见
/// `@ui.PlatformViewSync::to_json`），在新一帧提交画面之前调用，宿主应在同一次
/// 界面事务里应用。
pub fn set_platform_view_sink(sink : (String) -> Unit) -> Unit {
  sinks.platform_views = Some(sink)
}

///|
/// 登记系统编辑菜单的出口。`show(token, x, y, width, height, available)` 请求显示
/// （或更新）菜单：`x`、`y`、`width`、`height` 是要避开的选区矩形，窗口逻辑像素；
/// `available` 是可用动作的位掩码，第 `@ui.EditAction::code` 位为 1 表示可用。
/// `hide()` 请求关闭。登记后框架不再自己画菜单。
pub fn set_edit_menu_sink(
  show : (Int32, Float, Float, Float, Float, Int32) -> Unit,
  hide : () -> Unit,
) -> Unit {
  sinks.show_edit_menu = Some(show)
  sinks.hide_edit_menu = Some(hide)
  if running.val is Some(host) {
    host.window.set_system_edit_menu(true)
  }
}

///|
/// 登记放大镜的出口：`magnifier(visible, focus_x, focus_y, finger_x, finger_y,
/// center_x, center_y, scale)`。`visible` 为假时关闭放大镜，其余参数无意义。
pub fn set_magnifier_sink(
  sink : (Bool, Float, Float, Float, Float, Float, Float, Float) -> Unit,
) -> Unit {
  sinks.magnifier = Some(sink)
}

///|
/// 登记窗口底色的出口：第一帧和之后底色变了时调用，在提交画面之前。宿主把画布外的条带
/// （状态栏、导航栏、键盘后面）和系统栏图标的明暗换成这个颜色，并记住它，页面重建时沿用。
pub fn set_background_sink(sink : (@scene.Rgba) -> Unit) -> Unit {
  sinks.background = Some(sink)
}

///|
/// 登记“无法显示应用界面”的出口。这个进程里从来没有画出过画面、立即重建也失败时传真，之后画出来了
/// 传假；画出过一次之后不再调用。在 `frame` 里调用，宿主要等它返回之后再弹出提示。提示显示期间照常
/// 调用 `frame`，框架会继续重试；窗口断开时宿主自己关掉提示。
pub fn set_render_unavailable_sink(sink : (Bool) -> Unit) -> Unit {
  sinks.render_unavailable = Some(sink)
}

///|
fn flush_background(color : @scene.Rgba) -> Unit {
  if sinks.background is Some(sink) && sinks.shown_background != Some(color) {
    sinks.shown_background = Some(color)
    sink(color)
  }
}

///|
/// 取出框架要宿主做的原生视图变化并交给出口。
fn flush_platform_views(window : @ui.Window) -> Unit {
  if sinks.platform_views is Some(sink) &&
    window.take_platform_view_sync() is Some(sync) {
    sink(sync.to_json().stringify())
  }
}

///|
/// 取出触屏选择需要宿主呈现的内容（系统菜单、放大镜）并交给出口。
fn flush_selection(window : @ui.Window) -> Unit {
  guard window.take_selection_sync() is Some(sync) else { return }
  match sync.menu {
    Some(menu) =>
      if sinks.show_edit_menu is Some(show) {
        sinks.menu_shown = true
        show(
          menu.token,
          menu.anchor.x,
          menu.anchor.y,
          menu.anchor.width,
          menu.anchor.height,
          menu.available_mask(),
        )
      }
    None =>
      if sinks.menu_shown {
        sinks.menu_shown = false
        if sinks.hide_edit_menu is Some(hide) {
          hide()
        }
      }
  }
  if sinks.magnifier is Some(magnifier) {
    match sync.magnifier {
      Some(m) => {
        sinks.magnifier_shown = true
        magnifier(
          true,
          m.focus.x,
          m.focus.y,
          m.finger.x,
          m.finger.y,
          m.center.x,
          m.center.y,
          m.scale,
        )
      }
      None =>
        if sinks.magnifier_shown {
          sinks.magnifier_shown = false
          magnifier(false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0)
        }
    }
  }
}

///|
/// 用户在系统编辑菜单里选了动作（`action` 是 `@ui.EditAction::code`）。`token`
/// 不是当前菜单的实例（菜单已经换了或关了）时忽略，返回是否执行了。
pub fn edit_menu_action(token : Int32, action : Int32) -> Bool {
  dispatch_edit_menu_action(running.val.unwrap().window, token, action)
}

///|
fn dispatch_edit_menu_action(
  window : @ui.Window,
  token : Int32,
  action : Int32,
) -> Bool {
  guard token == window.edit_menu_token() else { return false }
  match @ui.EditAction::from_code(action) {
    Some(action) => window.perform_edit_action(action)
    None => false
  }
}

///|
/// 系统编辑菜单被关闭（点到别处、滚动、系统收起）。
pub fn edit_menu_dismissed(token : Int32) -> Unit {
  running.val.unwrap().window.dismiss_edit_menu(token)
}

///|
/// 原生视图的事件：`kind` 0 是已创建，1 是创建失败（`message` 是原因）。
pub fn platform_view_event(id : String, kind : Int32, message : String) -> Unit {
  dispatch_platform_view_event(running.val.unwrap().window, id, kind, message)
}

///|
fn dispatch_platform_view_event(
  window : @ui.Window,
  id : String,
  kind : Int32,
  message : String,
) -> Unit {
  match kind {
    0 => window.dispatch_platform_view_event(id, Created)
    1 => window.dispatch_platform_view_event(id, Failed(message))
    _ => abort("未知的原生视图事件")
  }
}

///|
/// 触摸落在窗口逻辑像素的 (`x`, `y`) 时，应交给哪个原生视图：返回它的编号，空字符串
/// 表示留给 Moonbow（没有视图、被弹层盖住、视图不接收触摸）。宿主的容器视图在
/// 命中测试时调用，只有返回编号才把触摸交给对应的原生视图。
pub fn platform_view_hit_test(x : Float, y : Float) -> String {
  running.val.unwrap().window.platform_view_at({ x, y, }).unwrap_or("")
}

///|
/// 宿主丢掉了所有原生视图（宿主窗口被销毁重建）：之后的同步把现有视图重新创建。
pub fn platform_views_reset() -> Unit {
  running.val.unwrap().window.reset_platform_views()
}
