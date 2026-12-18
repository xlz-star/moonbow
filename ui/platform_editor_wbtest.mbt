///|
test "系统编辑保留整对 UTF-16 代理和重复字的预编辑范围" {
  assert_eq(replacement("甲𠮷乙", "甲𠮶乙", None, None), (1, 3, 3))
  assert_eq(replacement("甲𠮷乙", "甲𡂷乙", None, None), (1, 3, 3))
  assert_eq(replacement("aaaa", "aaa", Some((1, 2)), None), (1, 2, 1))
}

///|
test "拼音预编辑、分段提交、取消和原样接受都只改动组字区" {
  let app = App::new()
  app.text_system().load_system_fonts() |> ignore
  let input = app.new_entity(cx => TextInput::new(cx))
  let window = Window::new(app)
  window.set_root(input)
  input.read(app).focus_handle().focus(window)
  window.render_root(320.0, 100.0, 2.0) |> ignore
  let handler = window.active_input_handler().unwrap()
  window.dispatch_ime_commit("甲乙")
  window.dispatch_ime_selection((1, 1))
  apply_edit(handler, "甲nihao乙", (6, 6), None, Some((1, 6)))
  assert_eq(input.read(app).marked_range(), Some((1, 6)))
  apply_edit(handler, "甲你hao乙", (5, 5), Some((1, 6)), Some((2, 5)))
  assert_eq(input.read(app).marked_range(), Some((2, 5)))
  apply_edit(handler, "甲你好乙", (3, 3), Some((2, 5)), None)
  assert_eq(input.read(app).text(), "甲你好乙")
  assert_eq(input.read(app).marked_range(), None)
  apply_edit(handler, "甲你好a乙", (4, 4), None, Some((3, 4)))
  apply_edit(handler, "甲你好乙", (3, 3), Some((3, 4)), None)
  assert_eq(input.read(app).text(), "甲你好乙")
  apply_edit(handler, "甲你好b乙", (4, 4), None, Some((3, 4)))
  apply_edit(handler, "甲你好b乙", (4, 4), Some((3, 4)), None)
  assert_eq(input.read(app).text(), "甲你好b乙")
  assert_eq(input.read(app).marked_range(), None)
}
