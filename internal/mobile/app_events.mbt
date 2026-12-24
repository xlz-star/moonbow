// 应用级事件：生命周期、链接、状态恢复。和 `run.mbt` 的帧、输入分开登记，旧的宿主文件不调用它们，
// 其余功能照常。整体说明见 `docs/lifecycle.md` 和 `docs/links.md`。

///|
/// 把入口交给宿主。都在主线程调用。
#borrow(lifecycle, open_link, saved_state, restore)
extern "C" fn bind_app_events(
  lifecycle : FuncRef[(Int32) -> Unit],
  open_link : FuncRef[(String) -> Unit],
  saved_state : FuncRef[() -> String],
  restore : FuncRef[(String) -> Unit],
) -> Unit = "gpui_mobile_bind_app_events"

///|
/// 应用的状态：0 在前台、1 不能操作、2 在后台、3 即将结束。
fn lifecycle(state : Int32) -> Unit {
  guard running.val is Some(host) else { return }
  host.window
  .app()
  .set_lifecycle(
    match state {
      0 => Active
      1 => Inactive
      2 => Background
      3 => Terminating
      _ => abort("未知的应用状态 \{state}")
    },
  )
}

///|
/// 收到一个链接，包括启动应用的那个。插件已经处理的不要再交来。
fn open_link(url : String) -> Unit {
  guard running.val is Some(host) else { return }
  host.window.app().open_link(url)
}

///|
/// 系统要保存状态时调用，返回空字符串表示没有要保存的。
fn saved_state() -> String {
  guard running.val is Some(host) else { return "" }
  host.window.app().saved_state()
}

///|
/// 应用重新启动时放回系统保存的文字，每次启动在第一帧之前调用一次，没有时传空字符串。应用已经在
/// 运行（只是界面重建）时忽略。
fn restore(text : String) -> Unit {
  guard running.val is Some(host) && host.init is Some(_) else { return }
  host.window.app().restore_state(text)
}
