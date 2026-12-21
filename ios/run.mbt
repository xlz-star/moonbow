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
/// 从主线程启动单窗口 UIKit 应用，载入系统字体后调用一次 `init` 设置根视图。
/// Swift 宿主下登记回调后立即返回，由 GPUIViewController 驱动后续帧。
/// `window.viewport_size()` 的单位为点，已扣除安全区和底部键盘。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
) -> Unit {
  guard @host.IOS else {
    abort("请使用 scripts/ios.sh 为 iOS 构建应用")
  }
  @mobile.start(app, init, background)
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
