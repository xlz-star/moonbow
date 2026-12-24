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
) -> Unit = "gpui_ohos_run"

///|
/// 原生视图、触点、读屏、系统语言、系统字体大小的入口。和 `application_main` 分开登记，宿主在
/// 页面加载之前就能保存这些函数指针。
#borrow(pointer, hit_test, embed_event, embed_reset, accessibility, access_action, locale, text_scale)
extern "C" fn application_hooks(
  pointer : FuncRef[(Int32, Int32, Float, Float, Double, Bool) -> Bool],
  hit_test : FuncRef[(Float, Float) -> String],
  embed_event : FuncRef[(String, Int32, String) -> Unit],
  embed_reset : FuncRef[() -> Unit],
  accessibility : FuncRef[(Bool) -> Unit],
  access_action : FuncRef[(Int64, Int32, String, Int32, Int32) -> Bool],
  locale : FuncRef[(String) -> Unit],
  text_scale : FuncRef[(Float) -> Unit],
) -> Unit = "gpui_ohos_hooks"

///|
/// 原生视图的同步（JSON，格式见 `docs/touch-and-platform-views.md`）。
#borrow(json)
extern "C" fn sync_platform_views(json : String) -> Unit = "gpui_mobile_sync_platform_views"

///|
/// 窗口底色（第一帧和 `Window::set_background` 换色时）：宿主记住最新值，页面重建时沿用，
/// XComponent 的底色随之变。
extern "C" fn set_background(
  r : Float,
  g : Float,
  b : Float,
  a : Float,
) -> Unit = "gpui_mobile_set_background"

///|
/// 系统语言列表以逗号连接传入（语言标签不含逗号）。
fn split_locale_tags(tags : String) -> Array[String] {
  let result = []
  for tag in tags.split(",") {
    let tag = tag.to_owned()
    if !tag.is_empty() {
      result.push(tag)
    }
  }
  result
}

///|
/// 在 ArkUI 主线程注册单窗口应用。首次获得 XComponent 表面时载入字体，
/// 调用一次 `init`，重建表面时保留实体。视口以 vp 表示，已避开系统栏和键盘。`edge_to_edge`
/// 为真时视口铺满屏幕，被系统栏和键盘盖住的尺寸由应用从 `Window::insets` 读取并留出。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
  edge_to_edge~ : Bool = false,
) -> Unit {
  if @worker_host.refuse_ui() {
    return
  }
  guard @host.OHOS else {
    abort("请使用 scripts/ohos.sh 为 HarmonyOS NEXT 构建应用")
  }
  @mobile.start(app, init, background, edge_to_edge~)
  // 普通应用没有读剪贴板的权限，别的应用复制的内容要用户点系统的粘贴按钮
  app.set_paste_request((window, input) => {
    request_paste(window, input) |> ignore
  })
  // 原生视图叠在 XComponent 之上，随每帧的同步增删改。鸿蒙没有适合自绘内容的系统编辑菜单
  // 和放大镜，不登记 `set_edit_menu_sink`、`set_magnifier_sink`，框架自己画选择菜单。
  @mobile.set_platform_view_sink(json => sync_platform_views(json))
  @mobile.set_background_sink(color => {
    set_background(color.r, color.g, color.b, color.a)
  })
  @mobile.set_accessibility_sink(publish)
  application_hooks(
    (phase, id, x, y, time, more) => {
      @mobile.pointer(phase, id, x, y, time, more)
    },
    (x, y) => @mobile.platform_view_hit_test(x, y),
    (id, kind, message) => @mobile.platform_view_event(id, kind, message),
    () => @mobile.platform_views_reset(),
    active => {
      @mobile.accessibility_set_active(active, announce_live_regions=true)
    },
    (id, action, text, first, second) => {
      perform(id, action, text, first, second)
    },
    tags => @mobile.set_system_locale_tags(split_locale_tags(tags)),
    scale => @mobile.set_system_text_scale(scale),
  )
  application_main(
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
}
