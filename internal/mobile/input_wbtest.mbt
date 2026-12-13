///|
test "系统编辑保留整对 UTF-16 代理和重复字的预编辑范围" {
  assert_eq(replacement("甲𠮷乙", "甲𠮶乙", None, None), (1, 3, 3))
  assert_eq(replacement("甲𠮷乙", "甲𡂷乙", None, None), (1, 3, 3))
  assert_eq(replacement("aaaa", "aaa", Some((1, 2)), None), (1, 2, 1))
}

///|
test "拼音预编辑、分段提交、取消和原样接受都只改动组字区" {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  let window = @ui.Window::new(app)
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

///|
test "完成只在没有人消费普通回车时失焦，切换输入框不会带入验证码提示" {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let window = @ui.Window::new(app)
  let code = app.new_entity(cx => {
    @ui.TextInput::new(
      cx,
      keyboard_type=Number,
      return_key=Done,
      one_time_code=true,
    )
  })
  let amount = app.new_entity(cx => @ui.TextInput::new(cx, keyboard_type=Number))
  let plain = app.new_entity(cx => @ui.TextInput::new(cx))
  let focus = fn(input : @ui.Entity[@ui.TextInput]) {
    window.set_root(input)
    input.read(app).focus_handle().focus(window)
    window.render_root(320.0, 100.0, 2.0) |> ignore
  }
  focus(code)
  assert_true(
    window.keyboard_options()
    is Some({ keyboard_type: Number, return_key: Done, one_time_code: true, }),
  )
  window.dispatch_ime_commit("01A2")
  dispatch_key(window, "enter", 4) |> ignore
  assert_true(window.accepts_text_input())
  assert_true(dispatch_key(window, "enter", 0))
  assert_eq(code.read(app).text(), "01A2")
  assert_eq(window.focused_id(), None)
  assert_eq(window.keyboard_options(), None)
  focus(amount)
  assert_true(
    window.keyboard_options()
    is Some(
      { keyboard_type: Number, return_key: Default, one_time_code: false, },
    ),
  )
  assert_false(dispatch_key(window, "enter", 0))
  assert_true(window.accepts_text_input())
  focus(plain)
  assert_true(
    window.keyboard_options()
    is Some({ keyboard_type: Text, return_key: Default, one_time_code: false, }),
  )
}

///|
priv struct CodeForm {
  input : @ui.Entity[@ui.TextInput]
  submit : @ui.Action
  submitted : Array[String]
}

///|
impl @ui.Render for CodeForm with fn render(self, _window, _cx) {
  @ui.div()
  .key_context("CodeForm")
  .on_action(self.submit, (_, app) => {
    self.submitted.push(self.input.read(app).text())
  })
  .child(self.input)
  .into_any()
}

///|
test "文本一次性码可以独立启用，父表单消费完成键后可保留焦点" {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let submit = @ui.action("code::submit")
  app.bind_keys([@ui.KeyBinding::new("enter", submit, context="CodeForm")])
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, return_key=Done, one_time_code=true)
  })
  let submitted = []
  window.set_root(app.new_entity(_ => CodeForm::{ input, submit, submitted, }))
  input.read(app).focus_handle().focus(window)
  window.render_root(320.0, 100.0, 2.0) |> ignore
  assert_true(
    window.keyboard_options()
    is Some({ keyboard_type: Text, return_key: Done, one_time_code: true, }),
  )
  window.dispatch_ime_commit("XZ19")
  assert_true(dispatch_key(window, "enter", 0))
  assert_eq(submitted, ["XZ19"])
  assert_true(input.read(app).focus_handle().is_focused(window))
}

///|
priv struct LoginForm {
  email : @ui.Entity[@ui.TextInput]
  password : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for LoginForm with fn render(self, _window, _cx) {
  @ui.div().flex_col().child(self.email).child(self.password).into_any()
}

///|
test "邮箱 Next 按 Tab 顺序进入密码框，密码优先于一次性码，完成时收键盘" {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let window = @ui.Window::new(app)
  let email = app.new_entity(cx => {
    @ui.TextInput::new(cx, keyboard_type=Email, return_key=Next)
  })
  let password = app.new_entity(cx => {
    @ui.TextInput::new(
      cx,
      keyboard_type=Password,
      return_key=Done,
      one_time_code=true,
    )
  })
  window.set_root(app.new_entity(_ => LoginForm::{ email, password, }))
  email.read(app).focus_handle().focus(window)
  window.render_root(320.0, 140.0, 2.0) |> ignore
  window.dispatch_ime_commit("name+tag@example.org")
  dispatch_key(window, "enter", 4) |> ignore
  assert_true(email.read(app).focus_handle().is_focused(window))
  assert_true(dispatch_key(window, "enter", 0))
  assert_true(password.read(app).focus_handle().is_focused(window))
  window.render_root(320.0, 140.0, 2.0) |> ignore
  assert_true(
    window.keyboard_options()
    is Some({ keyboard_type: Password, one_time_code: false, .. }),
  )
  window.dispatch_ime_commit("密𠮷")
  assert_true(dispatch_key(window, "enter", 0))
  assert_eq(email.read(app).text(), "name+tag@example.org")
  assert_eq(password.read(app).text(), "密𠮷")
  assert_eq(window.focused_id(), None)
}

///|
test "显式多行换行替换选区并保留焦点，不触发表单的 Enter 提交" {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let submit = @ui.action("feedback::submit")
  app.bind_keys([@ui.KeyBinding::new("enter", submit, context="CodeForm")])
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, multiline=true, return_key=Newline)
  })
  let submitted = []
  window.set_root(app.new_entity(_ => CodeForm::{ input, submit, submitted, }))
  input.read(app).focus_handle().focus(window)
  window.render_root(320.0, 140.0, 2.0) |> ignore
  window.dispatch_ime_commit("甲𠮷乙")
  window.dispatch_ime_selection((1, 3))
  assert_true(dispatch_key(window, "enter", 0))
  assert_eq(input.read(app).text(), "甲\n乙")
  assert_eq(input.read(app).selected_range(), (2, 2))
  assert_true(submitted.is_empty())
  assert_true(window.accepts_text_input())
}

///|
test "小数键盘允许逐段输入 IPv4，网址键盘保留 IPv6、端口和路径" {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let window = @ui.Window::new(app)
  let address = app.new_entity(cx => {
    @ui.TextInput::new(cx, keyboard_type=Decimal, return_key=Done)
  })
  window.set_root(address)
  address.read(app).focus_handle().focus(window)
  window.render_root(320.0, 100.0, 2.0) |> ignore
  for part in ["198", ".", "51", ".", "100", ".", "9"] {
    window.dispatch_ime_commit(part)
  }
  assert_true(dispatch_key(window, "enter", 0))
  assert_eq(address.read(app).text(), "198.51.100.9")
  let url = app.new_entity(cx => {
    @ui.TextInput::new(cx, keyboard_type=Url, return_key=Done)
  })
  window.set_root(url)
  url.read(app).focus_handle().focus(window)
  window.render_root(320.0, 100.0, 2.0) |> ignore
  window.dispatch_ime_commit("https://[2001:db8::9]:443")
  window.dispatch_ime_commit("/dns-query")
  assert_true(dispatch_key(window, "enter", 0))
  assert_eq(url.read(app).text(), "https://[2001:db8::9]:443/dns-query")
}
