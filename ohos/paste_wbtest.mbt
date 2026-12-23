///|
fn paste_input() -> (@ui.Window, @ui.Entity[@ui.TextInput]) {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  let window = @ui.Window::new(app)
  window.set_root(input)
  input.read(app).focus_handle().focus(window)
  window.render_root(320.0, 100.0, 2.0) |> ignore
  window.dispatch_ime_commit("甲乙丙")
  window.dispatch_ime_selection((1, 2))
  (window, input)
}

///|
test "安全粘贴只用授权回传的文本，替换 UTF-16 选区并支持单独撤销" {
  let (window, input) = paste_input()
  let app = window.app()
  app.write_clipboard("另外复制的文字")
  let reply = paste_reply(window, input, None)
  reply(Ok(String("𠮷\r\n中")))
  assert_eq(input.read(app).text(), "甲𠮷 中丙")
  assert_eq(input.read(app).selected_range(), (5, 5))
  assert_eq(app.read_clipboard(), Some("另外复制的文字"))
  input.update(app, (state, cx) => state.undo(cx))
  assert_eq(input.read(app).text(), "甲乙丙")
  assert_eq(input.read(app).selected_range(), (1, 2))
  window.dispatch_ime_selection((3, 3))
  window.dispatch_ime_commit("前")
  paste_reply(window, input, None)(Ok(String("粘贴")))
  window.dispatch_ime_commit("后")
  input.update(app, (state, cx) => state.undo(cx))
  assert_eq(input.read(app).text(), "甲乙丙前粘贴")
  input.update(app, (state, cx) => state.undo(cx))
  assert_eq(input.read(app).text(), "甲乙丙前")
}

///|
test "拒绝、取消、空文本和非文本不删除选区，也不交付给应用" {
  let (window, input) = paste_input()
  let received : Array[String] = []
  let results : Array[Result[Value, ChannelError]] = [
    Err({ code: "denied", message: "", }),
    Ok(Null),
    Ok(String("")),
    Ok(Bytes(b"image")),
  ]
  for result in results {
    paste_reply(window, input, None)(result)
    paste_reply(window, input, Some(text => received.push(text)))(result)
  }
  assert_eq(received, [])
  assert_eq(input.read(window.app()).text(), "甲乙丙")
  assert_eq(input.read(window.app()).selected_range(), (1, 2))
}

///|
test "授权期间移动选区再还原、修改内容或切换输入框都丢弃旧结果" {
  let (window, input) = paste_input()
  let app = window.app()
  let selection = paste_reply(window, input, None)
  window.dispatch_ime_selection((2, 2))
  window.dispatch_ime_selection((1, 2))
  selection(Ok(String("过期")))
  assert_eq(input.read(app).text(), "甲乙丙")
  let content = paste_reply(window, input, None)
  window.dispatch_ime_commit("新")
  window.dispatch_ime_selection((1, 2))
  content(Ok(String("过期")))
  assert_eq(input.read(app).text(), "甲新丙")
  let focus = paste_reply(window, input, None)
  let received : Array[String] = []
  let custom = paste_reply(window, input, Some(text => received.push(text)))
  let restored = paste_reply(window, input, None)
  let other = app.new_entity(cx => @ui.TextInput::new(cx))
  other.read(app).focus_handle().focus(window)
  focus(Ok(String("过期")))
  custom(Ok(String("过期")))
  assert_eq(received, [])
  input.read(app).focus_handle().focus(window)
  restored(Ok(String("过期")))
  assert_eq(input.read(app).selected_range(), (1, 2))
  assert_eq(input.read(app).text(), "甲新丙")
  assert_eq(other.read(app).text(), "")
}

///|
test "窗口失活和输入框移除后，迟到的授权不再有效" {
  let (window, input) = paste_input()
  let app = window.app()
  let inactive = paste_reply(window, input, None)
  let resumed = paste_reply(window, input, None)
  window.set_active(false)
  inactive(Ok(String("过期")))
  assert_true(request_paste(window, input) is None)
  window.set_active(true)
  resumed(Ok(String("过期")))
  window.blur()
  let removed = paste_reply(window, input, None)
  window.set_root(app.new_entity(cx => @ui.TextInput::new(cx)))
  window.render_root(320.0, 100.0, 2.0) |> ignore
  removed(Ok(String("过期")))
  assert_true(request_paste(window, input) is None)
  assert_eq(input.read(app).text(), "甲乙丙")
  assert_eq(input.read(app).selected_range(), (1, 2))
}

///|
test "未聚焦的菜单可接管原文，保留前导零且不自动写入" {
  let (window, input) = paste_input()
  window.blur()
  window.render_root(320.0, 100.0, 2.0) |> ignore
  let received : Array[String] = []
  let reply = paste_reply(window, input, Some(text => received.push(text)))
  reply(Ok(String("001234\r\n")))
  assert_eq(received, ["001234\r\n"])
  assert_eq(input.read(window.app()).text(), "甲乙丙")
  assert_eq(input.read(window.app()).selected_range(), (1, 2))
  assert_eq(window.focused_id(), None)
}

///|
test "拒绝粘贴保留中文预编辑区，成功时按输入框规则替换" {
  let (window, input) = paste_input()
  window.dispatch_ime_preedit("ni", None)
  paste_reply(window, input, None)(Ok(Null))
  assert_eq(input.read(window.app()).marked_range(), Some((1, 3)))
  assert_eq(input.read(window.app()).text(), "甲ni丙")
  paste_reply(window, input, None)(Ok(String("你")))
  assert_eq(input.read(window.app()).marked_range(), None)
  assert_eq(input.read(window.app()).text(), "甲你丙")
}

///|
test "菜单的粘贴收起选择后，授权回来的文字仍然替换原来的选区" {
  let (window, input) = paste_input()
  let app = window.app()
  let reply : Ref[((Result[Value, ChannelError]) -> Unit)?] = Ref(None)
  app.set_clipboard(() => None, _ => (), has_text=() => true)
  app.set_paste_request((window, input) => {
    reply.val = Some(paste_reply(window, input, None))
  })
  window.render_root(320.0, 100.0, 2.0) |> ignore
  window.dispatch_long_press({ x: 20.0, y: 12.0, })
  window.render_root(320.0, 100.0, 2.0) |> ignore
  let range = input.read(app).selected_range()
  assert_true(window.perform_edit_action(Paste))
  window.render_root(320.0, 100.0, 2.0) |> ignore
  assert_false(window.touch_selection_active())
  assert_eq(input.read(app).selected_range(), range)
  guard reply.val is Some(deliver) else { fail("没有请求授权") }
  deliver(Ok(String("别处复制的")))
  let kept = "甲乙丙"[:range.0].to_owned() +
    "别处复制的" +
    "甲乙丙"[range.1:].to_owned()
  assert_eq(input.read(app).text(), kept)
}
