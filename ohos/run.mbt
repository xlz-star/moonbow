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
/// 在 ArkUI 主线程注册单窗口应用。首次获得 XComponent 表面时载入字体，
/// 调用一次 `init`，重建表面时保留实体。视口以 vp 表示，已避开系统栏和键盘。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
) -> Unit {
  guard @host.OHOS else {
    abort("请使用 scripts/ohos.sh 为 HarmonyOS NEXT 构建应用")
  }
  @mobile.start(app, init, background)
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
