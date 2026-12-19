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
#borrow(frame, event, edit, key, deliver)
extern "C" fn application_main(
  frame : FuncRef[(UInt64, UInt32, UInt32, Float, Int32) -> Double],
  event : FuncRef[(Int32, Float, Float, Float, Float) -> Bool],
  edit : FuncRef[(String, Int32, Int32, Int32, Int32) -> Unit],
  key : FuncRef[(String, Int32) -> Bool],
  deliver : FuncRef[(Int32, Int64, String, String, Bytes) -> Unit],
  cupertino : Bool,
  r : Float,
  g : Float,
  b : Float,
  a : Float,
) -> Unit = "gpui_android_run"

///|
#borrow(message)
extern "C" fn render_error(message : String) -> Unit = "gpui_android_render_error"

///|
/// 从 GPUIActivity 的主线程注册单窗口应用。首次获得绘制表面时加载系统字体并
/// 调用一次 `init`，重建 Surface 时保留应用状态。视口以 dp 表示，已避开系统栏和键盘。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
  scroll_physics~ : ScrollPhysics = Android,
) -> Unit {
  guard @host.ANDROID else {
    abort("请使用 scripts/android.sh 为 Android 构建应用")
  }
  // JNI_OnLoad 初始化应用类加载器，供第三方插件的后台线程使用。
  guard @jni.ready() else { abort("Android 应用类加载器初始化失败") }
  @mobile.start(app, init, background, on_render_error=render_error)
  application_main(
    (view, w, h, scale, traits) => @mobile.frame(view, w, h, scale, traits),
    (kind, x, y, dx, dy) => @mobile.android_event(kind, x, y, dx, dy),
    (text, start, end, lo, hi) => @mobile.edit(text, start, end, lo, hi),
    (name, flags) => @mobile.key(name, flags),
    (kind, token, name, message, payload) => {
      @channel.deliver(kind, token, name, message, payload)
    },
    scroll_physics is Cupertino,
    background.r,
    background.g,
    background.b,
    background.a,
  )
}
