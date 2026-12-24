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
/// Android 单指滚动。默认遵循系统手势阈值和惯性曲线。
pub(all) enum ScrollPhysics {
  Android
  Cupertino
}

///|
#borrow(frame, event, edit, key, deliver, pointer, menu, views, hit, access, locale, text_scale)
extern "C" fn application_main(
  frame : FuncRef[(UInt64, UInt32, UInt32, Float, Int32) -> Double],
  event : FuncRef[(Int32, Float, Float, Float, Float) -> Bool],
  edit : FuncRef[(String, Int32, Int32, Int32, Int32) -> Unit],
  key : FuncRef[(String, Int32) -> Bool],
  deliver : FuncRef[(Int32, Int64, String, String, Bytes) -> Unit],
  // 原始触点：阶段、触点编号、x、y、毫秒时间戳、同一次回调里是否还有后续触点
  pointer : FuncRef[(Int32, Int32, Float, Float, Double, Bool) -> Bool],
  // 系统编辑菜单：操作（0 选了动作、1 被系统关闭）、令牌、动作编号
  menu : FuncRef[(Int32, Int32, Int32) -> Bool],
  // 原生视图：操作（0 已创建、1 创建失败、2 全部丢失）、视图编号、失败原因
  views : FuncRef[(Int32, String, String) -> Unit],
  hit : FuncRef[(Float, Float) -> String],
  // 读屏：见 `accessibility_entry`
  access : FuncRef[(Int32, Int64, Int32, Double, Double, String) -> Bool],
  // 系统语言偏好，标签之间用换行分隔
  locale : FuncRef[(String) -> Unit],
  // 系统字体大小（`Configuration.fontScale`）
  text_scale : FuncRef[(Float) -> Unit],
  cupertino : Bool,
  r : Float,
  g : Float,
  b : Float,
  a : Float,
) -> Unit = "gpui_android_run"

///|
// 原生视图、编辑菜单和放大镜的出口，由 `jni.c` 转给 `GPUIActivity`。
#borrow(json)
extern "C" fn sync_platform_views(json : String) -> Unit = "gpui_mobile_sync_platform_views"

///|
extern "C" fn show_edit_menu(
  token : Int32,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  available : Int32,
) -> Unit = "gpui_mobile_show_edit_menu"

///|
extern "C" fn hide_edit_menu() -> Unit = "gpui_mobile_hide_edit_menu"

///|
extern "C" fn show_magnifier(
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
// 窗口底色（应用用 `Window::set_background` 换）：宿主换掉画布外的条带和系统栏图标的明暗。
extern "C" fn set_background(
  r : Float,
  g : Float,
  b : Float,
  a : Float,
) -> Unit = "gpui_mobile_set_background"

///|
// 应用从来没有画出过画面时显示系统提示，画出来之后关掉，见 `@mobile.set_render_unavailable_sink`。
extern "C" fn render_unavailable(visible : Bool) -> Unit = "gpui_android_render_unavailable"

///|
/// 从 GPUIActivity 的主线程注册单窗口应用。首次获得绘制表面时加载系统字体并
/// 调用一次 `init`，重建 Surface 时保留应用状态。视口以 dp 表示，已避开系统栏和键盘。
/// `background` 是启动时的窗口底色，画布外的条带（状态栏、导航栏、键盘后面）用它。应用用
/// `Window::set_background` 在运行中换底色（例如跟着深浅色主题）时，宿主同步换掉条带的颜色
/// 和系统栏图标的明暗，并在 Activity 重建时沿用最新的颜色。`edge_to_edge` 为真时视口铺满屏幕，
/// 被系统栏和键盘盖住的尺寸由应用从 `Window::insets` 读取并留出。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
  scroll_physics~ : ScrollPhysics = Android,
  edge_to_edge~ : Bool = false,
) -> Unit {
  if @worker_host.refuse_ui() {
    return
  }
  guard @host.ANDROID else {
    abort("请使用 scripts/android.sh 为 Android 构建应用")
  }
  // JNI_OnLoad 初始化应用类加载器，供第三方插件的后台线程使用。
  guard @jni.ready() else { abort("Android 应用类加载器初始化失败") }
  @mobile.set_platform_view_sink(sync_platform_views)
  @mobile.set_edit_menu_sink(show_edit_menu, hide_edit_menu)
  @mobile.set_magnifier_sink(show_magnifier)
  @mobile.set_background_sink(color => {
    set_background(color.r, color.g, color.b, color.a)
  })
  @mobile.set_render_unavailable_sink(render_unavailable)
  setup_accessibility()
  @mobile.start(
    app,
    (window, app) => {
      init(window, app)
      attach_accessibility(window)
    },
    background,
    edge_to_edge~,
  )
  application_main(
    (view, w, h, scale, traits) => @mobile.frame(view, w, h, scale, traits),
    (kind, x, y, dx, dy) => @mobile.android_event(kind, x, y, dx, dy),
    (text, start, end, lo, hi) => @mobile.edit(text, start, end, lo, hi),
    (name, flags) => @mobile.key(name, flags),
    (kind, token, name, message, payload) => {
      @channel.deliver(kind, token, name, message, payload)
    },
    (phase, id, x, y, time, more) => {
      @mobile.pointer(phase, id, x, y, time, more)
    },
    (op, token, action) => {
      if op == 0 {
        @mobile.edit_menu_action(token, action)
      } else {
        @mobile.edit_menu_dismissed(token)
        true
      }
    },
    (op, id, message) => {
      match op {
        0 => @mobile.platform_view_event(id, 0, "")
        1 => @mobile.platform_view_event(id, 1, message)
        _ => @mobile.platform_views_reset()
      }
    },
    (x, y) => @mobile.platform_view_hit_test(x, y),
    (op, node, action, a, b, text) => {
      accessibility_entry(op, node, action, a, b, text)
    },
    tags => {
      @mobile.set_system_locale_tags(
        if tags.is_empty() {
          []
        } else {
          tags.split("\n").map(tag => tag.to_owned()).collect()
        },
      )
    },
    scale => @mobile.set_system_text_scale(scale),
    scroll_physics is Cupertino,
    background.r,
    background.g,
    background.b,
    background.a,
  )
}
