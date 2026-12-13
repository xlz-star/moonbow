///|
/// 从自绘菜单打开鸿蒙系统粘贴按钮。`input` 必须仍在窗口中，允许尚未聚焦。
/// 成功后默认替换预编辑区或选区。提供 `on_text` 时，由回调决定如何处理原文。
/// 取消、拒绝、空文本或编辑目标改变时不交付。页面退出时可取消返回的任务。
pub fn request_paste(
  window : @ui.Window,
  input : @ui.Entity[@ui.TextInput],
  on_text? : (String) -> Unit,
) -> ChannelTask? {
  guard window.is_active() &&
    window.is_focus_rendered(input.read(window.app()).focus_handle().id()) else {
    return None
  }
  let reply = paste_reply(window, input, on_text)
  Some(@channel.MessageChannel("gpui.ohos.paste").send(Null, reply))
}

///|
fn paste_reply(
  window : @ui.Window,
  input : @ui.Entity[@ui.TextInput],
  on_text : ((String) -> Unit)?,
) -> (Result[Value, ChannelError]) -> Unit {
  let app = window.app()
  let field = input.read(app)
  let revision = field.edit_revision(window)
  let marked = field.marked_range()
  result => {
    guard result is Ok(String(text)) && !text.is_empty() else { return }
    guard window.is_active() &&
      window.is_focus_rendered(field.focus_handle().id()) &&
      field.edit_revision(window) == revision &&
      field.marked_range() == marked else {
      return
    }
    match on_text {
      Some(handle) => app.update(() => handle(text))
      None => input.update(app, (state, cx) => state.paste_text(text, cx))
    }
    // 下一次输入法事件可能早于下一帧，立即交还新的 UTF-16 选区。
    if @host.OHOS {
      @mobile.flush_input()
    }
  }
}
