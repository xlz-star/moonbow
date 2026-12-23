// 中文按词移动：UAX #29 把每个汉字切成一段，这里按词典合并成词（`cjk_words.mbt`），
// 只用于文本输入框的词边界：Option / Ctrl + 方向键、双击选词、按词删除。非汉字的切分
// 仍是 UAX #29。偏移都是 UTF-16 偏移，下面的汉字都在基本平面，一个字算 1。

///|
priv struct CjkForm {
  input : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for CjkForm with fn render(self, _window, _cx) {
  @ui.div().w(400.0).child(self.input).into_any()
}

///|
/// 输入框里已经有 `text`，光标在开头。
fn cjk_input(
  text : String,
) -> (@ui.App, @ui.Window, @ui.Entity[@ui.TextInput], Ref[Double]) {
  let app = fonts()
  let clock = Ref(0.0)
  app.set_clock(() => clock.val)
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  window.set_root(app.new_entity(_ => CjkForm::{ input, }))
  window.render_root(400.0, 300.0, 1.0) |> ignore
  input.read(app).focus_handle().focus(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  window.dispatch_ime_commit(text)
  cjk_press(window, "home")
  window.render_root(400.0, 300.0, 1.0) |> ignore
  (app, window, input, clock)
}

///|
fn cjk_press(window : @ui.Window, keys : String) -> Unit {
  window.dispatch_key_down({
    keystroke: @ui.Keystroke::parse(keys),
    is_held: false,
  })
  |> ignore
}

///|
/// 连续按 `keys` `times` 次，记录每次之后选区的 (起点, 终点)。
fn cjk_trace(
  app : @ui.App,
  window : @ui.Window,
  input : @ui.Entity[@ui.TextInput],
  keys : String,
  times : Int32,
) -> Array[(Int32, Int32)] {
  let trace = []
  for _ in 0..<times {
    cjk_press(window, keys)
    trace.push(input.read(app).selected_range())
  }
  trace
}

///|
/// 光标现在所在位置的 x 坐标（逻辑像素）。
fn cjk_caret_x(window : @ui.Window) -> Float {
  window.render_root(400.0, 300.0, 1.0) |> ignore
  match window.ime_cursor_bounds() {
    Some(bounds) => bounds.x
    None => abort("输入框没有光标")
  }
}

///|
/// 在第 `index` 个字符的左边缘往右一点连点两下（双击选词选的是它所在的词）。
fn cjk_double_click_at(
  app : @ui.App,
  window : @ui.Window,
  input : @ui.Entity[@ui.TextInput],
  clock : Ref[Double],
  index : Int32,
) -> (Int32, Int32) {
  cjk_press(window, "home")
  for _ in 0..<index {
    cjk_press(window, "right")
  }
  let x = cjk_caret_x(window) + 2.0
  // 先把光标挪开，免得单击落在原位置时分不清是点击的效果
  cjk_press(window, "end")
  let click = () => {
    window.dispatch_mouse_event(
      Down({
        button: Left,
        position: { x, y: 15.0, },
        modifiers: @ui.Modifiers::none(),
      }),
    )
    window.dispatch_mouse_event(
      Up({
        button: Left,
        position: { x, y: 15.0, },
        modifiers: @ui.Modifiers::none(),
      }),
    )
  }
  clock.val += 5000.0
  click()
  clock.val += 100.0
  click()
  input.read(app).selected_range()
}

///|
test "中文按词移动：Option-右方向键依次停在词尾，Option-左方向键依次停在词头" {
  // 我们 | 今天 | 去 | 北京大学
  let (app, window, input, _) = cjk_input("我们今天去北京大学")
  assert_eq(cjk_trace(app, window, input, "alt-right", 5), [
    (2, 2),
    (4, 4),
    (5, 5),
    (9, 9),
    (9, 9),
  ])
  assert_eq(cjk_trace(app, window, input, "alt-left", 5), [
    (5, 5),
    (4, 4),
    (2, 2),
    (0, 0),
    (0, 0),
  ])
}

///|
test "中文按词移动：Option-Shift-方向键按词扩选，选区方向可以翻转" {
  let (app, window, input, _) = cjk_input("我们今天去北京大学")
  assert_eq(cjk_trace(app, window, input, "alt-shift-right", 3), [
    (0, 2),
    (0, 4),
    (0, 5),
  ])
  // 反方向收缩：回到 4、2
  assert_eq(cjk_trace(app, window, input, "alt-shift-left", 2), [(0, 4), (0, 2)])
}

///|
test "中文按词删除：Option-退格删光标前的词，Option-Delete 删光标后的词" {
  let (app, window, input, _) = cjk_input("我们今天去北京大学")
  cjk_press(window, "end")
  cjk_press(window, "alt-backspace")
  assert_eq(input.read(app).text(), "我们今天去")
  cjk_press(window, "alt-backspace")
  assert_eq(input.read(app).text(), "我们今天")
  cjk_press(window, "home")
  cjk_press(window, "alt-delete")
  assert_eq(input.read(app).text(), "今天")
  // 光标在词中间：只删到词头
  cjk_press(window, "right")
  cjk_press(window, "alt-backspace")
  assert_eq(input.read(app).text(), "天")
}

///|
test "中文按词移动：标点和空白不算词，连续的汉字被它们隔成几段分别切词" {
  // 今天 | 天气 | 很 | 好 | ， | 我们 | 去 | 北京大学 | 。
  let text = "今天天气很好，我们去北京大学。"
  let (app, window, input, _) = cjk_input(text)
  assert_eq(cjk_trace(app, window, input, "alt-right", 8), [
    (2, 2),
    (4, 4),
    (5, 5),
    (6, 6),
    // 越过逗号
    (9, 9),
    (10, 10),
    (14, 14),
    // 后面只有句号：停在末尾
    (15, 15),
  ])
  cjk_press(window, "end")
  assert_eq(cjk_trace(app, window, input, "alt-left", 4), [
    (10, 10),
    (9, 9),
    (7, 7),
    (5, 5),
  ])
}

///|
test "中英混排：英文单词按 UAX #29 切，汉字按词典切，互不影响" {
  // 我们 | 用 | Moonbit | 开发 | 界面
  let text = "我们用Moonbit开发界面"
  let (app, window, input, _) = cjk_input(text)
  assert_eq(cjk_trace(app, window, input, "alt-right", 5), [
    (2, 2),
    (3, 3),
    (10, 10),
    (12, 12),
    (14, 14),
  ])
  // 数字、空格和连字符的行为和纯英文时一样
  let (app2, window2, input2, _) = cjk_input("测试123 中文 foo-bar")
  assert_eq(cjk_trace(app2, window2, input2, "alt-right", 5), [
    (2, 2),
    (5, 5),
    (8, 8),
    (12, 12),
    (16, 16),
  ])
}

///|
test "中文双击选词：选中点击处所在的整个词，英文单词和汉字词互不吞并" {
  let (app, window, input, clock) = cjk_input("我们今天去北京大学")
  // 点在“今”上：今天
  assert_eq(cjk_double_click_at(app, window, input, clock, 2), (2, 4))
  // 点在“北”上：北京大学
  assert_eq(cjk_double_click_at(app, window, input, clock, 5), (5, 9))
  // 点在“我”上：我们
  assert_eq(cjk_double_click_at(app, window, input, clock, 0), (0, 2))
  // 中英混排：Moonbit 前后紧挨着汉字，选中的只有它自己
  let (app2, window2, input2, clock2) = cjk_input(
    "我们用Moonbit开发界面",
  )
  assert_eq(cjk_double_click_at(app2, window2, input2, clock2, 3), (3, 10))
  assert_eq(cjk_double_click_at(app2, window2, input2, clock2, 10), (10, 12))
  assert_eq(cjk_double_click_at(app2, window2, input2, clock2, 12), (12, 14))
}

///|
test "中文按词移动：词典里没有的字单字成词，不会吞掉后面的词" {
  // 䶮 不在词典里，单独一段；后面的词照常
  let (app, window, input, _) = cjk_input("䶮北京大学")
  assert_eq(cjk_trace(app, window, input, "alt-right", 3), [
    (1, 1),
    (5, 5),
    (5, 5),
  ])
}

///|
test "中文按词移动：夹在英文里的单个汉字不查词典，自己成词" {
  let (app, window, input, _) = cjk_input("abc好def")
  assert_eq(cjk_trace(app, window, input, "alt-right", 3), [
    (3, 3),
    (4, 4),
    (7, 7),
  ])
}
