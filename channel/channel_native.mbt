///|
// 与 GPUI.h、GPUIMessenger.java 约定的请求类型。结果延后到主线程交付。
#borrow(name, action, data)
extern "C" fn send_native(
  kind : Int32,
  id : Int64,
  name : String,
  action : String,
  data : Bytes,
) -> Bool = "gpui_mobile_send"

///|
// Windows 桌面的插件宿主（platform/windows_plugins.c）。没有宿主或没有插件时返回 false。
#borrow(name, action, data)
extern "C" fn send_windows(
  kind : Int32,
  id : Int64,
  name : String,
  action : String,
  data : Bytes,
) -> Bool = "gpui_windows_channel_send"

///|
fn send(
  kind : Int32,
  id : Int64,
  name : String,
  action : String,
  data : Bytes,
) -> Bool {
  if @host.WINDOWS {
    send_windows(kind, id, name, action, data)
  } else {
    (@host.IOS || @host.ANDROID || @host.OHOS) &&
    send_native(kind, id, name, action, data)
  }
}

///|
fn later(f : () -> Unit) -> Unit {
  match mock_scheduler.val {
    Some(schedule) => schedule(f)
    None => @mobile.defer_reply(f)
  }
}
