///|
pub using @buffer {type Buffer}

///|
pub using @channel {
  type ChannelError,
  type ChannelTask,
  type EventChannel,
  type MessageChannel,
  type MethodChannel,
  type Value,
  send_binary,
  set_binary_handler,
}

///|
#borrow(frame, event, edit, key, deliver)
extern "C" fn application_main(
  frame : FuncRef[(UInt64, UInt32, UInt32, Float, Int32) -> Double],
  event : FuncRef[(Int32, Float, Float, Float, Float) -> Bool],
  edit : FuncRef[(String, Int32, Int32, Int32, Int32) -> Unit],
  key : FuncRef[(String, Int32) -> Bool],
  deliver : FuncRef[(Int32, Int64, String, String, Bytes) -> Unit],
  r : Float,
  g : Float,
  b : Float,
  a : Float,
) -> Bool = "gpui_ios_run"

///|
/// 把新增的入口登记给 UIKit 宿主：原始触点、系统编辑菜单、原生视图、读屏动作、系统语言、
/// 系统文字大小。必须在 `application_main` 之前调用；回调都在主线程运行。
#borrow(pointer, menu_action, menu_dismissed, view_event, view_hit_test, views_reset, accessibility_active, accessibility_action, accessibility_dismiss, locales, text_scale)
extern "C" fn bind_host(
  pointer : FuncRef[(Int32, Int32, Float, Float, Double, Bool) -> Bool],
  menu_action : FuncRef[(Int32, Int32) -> Bool],
  menu_dismissed : FuncRef[(Int32) -> Unit],
  view_event : FuncRef[(String, Int32, String) -> Unit],
  view_hit_test : FuncRef[(Float, Float) -> String],
  views_reset : FuncRef[() -> Unit],
  accessibility_active : FuncRef[(Bool) -> Unit],
  accessibility_action : FuncRef[(String, Int32, Int32, String) -> Bool],
  accessibility_dismiss : FuncRef[() -> Bool],
  locales : FuncRef[(String) -> Unit],
  text_scale : FuncRef[(Float) -> Unit],
) -> Unit = "gpui_ios_bind_host"

///|
#borrow(json)
extern "C" fn sync_platform_views_native(json : String) -> Unit = "gpui_mobile_sync_platform_views"

///|
extern "C" fn show_edit_menu_native(
  token : Int32,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  available : Int32,
) -> Unit = "gpui_mobile_show_edit_menu"

///|
extern "C" fn hide_edit_menu_native() -> Unit = "gpui_mobile_hide_edit_menu"

///|
extern "C" fn set_background_native(
  r : Float,
  g : Float,
  b : Float,
  a : Float,
) -> Unit = "gpui_mobile_set_background"

///|
extern "C" fn magnifier_native(
  visible : Bool,
  focus_x : Float,
  focus_y : Float,
  finger_x : Float,
  finger_y : Float,
  center_x : Float,
  center_y : Float,
  scale : Float,
) -> Unit = "gpui_mobile_magnifier"

///|
/// `NSLocale.preferredLanguages`，每行一个标签，从高到低。
fn set_system_locales(tags : String) -> Unit {
  @mobile.set_system_locale_tags(
    tags.split("\n").map(tag => tag.to_owned()).collect(),
  )
}

///|
/// 从主线程启动单窗口 UIKit 应用，载入系统字体后调用一次 `init` 设置根视图。
/// Swift 宿主下登记回调后立即返回，由 GPUIViewController 驱动后续帧。
/// `window.viewport_size()` 的单位为点，已扣除安全区和底部键盘。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
  edge_to_edge~ : Bool = false,
) -> Unit {
  if @worker_host.refuse_ui() {
    return
  }
  guard @host.IOS else {
    abort("请使用 scripts/ios.sh 为 iOS 构建应用")
  }
  // 出口先登记，`start` 创建窗口时就能知道有没有系统编辑菜单
  @mobile.set_platform_view_sink(sync_platform_views_native)
  @mobile.set_edit_menu_sink(show_edit_menu_native, hide_edit_menu_native)
  @mobile.set_magnifier_sink(magnifier_native)
  @mobile.set_background_sink(color => {
    set_background_native(color.r, color.g, color.b, color.a)
  })
  register_accessibility()
  @mobile.start(app, init, background, edge_to_edge~)
  install_clipboard(app)
  bind_host(
    (phase, id, x, y, time, more) => {
      @mobile.pointer(phase, id, x, y, time, more)
    },
    (token, action) => @mobile.edit_menu_action(token, action),
    token => @mobile.edit_menu_dismissed(token),
    (id, kind, message) => @mobile.platform_view_event(id, kind, message),
    (x, y) => @mobile.platform_view_hit_test(x, y),
    () => @mobile.platform_views_reset(),
    active => accessibility_active(active),
    (id, code, arg, text) => accessibility_action(id, code, arg, text),
    () => accessibility_dismiss(),
    tags => set_system_locales(tags),
    scale => @mobile.set_system_text_scale(scale),
  )
  let embedded = application_main(
    (view, w, h, scale, traits) => @mobile.frame(view, w, h, scale, traits),
    (kind, x, y, dx, dy) => @mobile.event(kind, x, y, dx, dy),
    (text, start, end, lo, hi) => @mobile.edit(text, start, end, lo, hi),
    (name, flags) => @mobile.key(name, flags),
    (kind, token, name, message, payload) => {
      @channel.deliver(kind, token, name, message, payload)
    },
    background.r,
    background.g,
    background.b,
    background.a,
  )
  if !embedded {
    @mobile.stop()
  }
}
