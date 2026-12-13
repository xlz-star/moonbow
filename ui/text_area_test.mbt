///|
/// 多行输入框：宽 300（文字区域约 278），最多 3 行，行高 20。
struct Area {
  input : @ui.Entity[@ui.TextInput]
  log : Array[String]
}

///|
let area_send : @ui.Action = @ui.action("test_area::send")

///|
impl @ui.Render for Area with fn render(self, _window, _cx) {
  let log = self.log
  @ui.div()
  .w(300.0)
  .line_height(20.0)
  .key_context("Area")
  .on_action(area_send, (_, _) => log.push("send"))
  .child(self.input)
  .into_any()
}

///|
fn area_window() -> (
  @ui.App,
  @ui.Window,
  @ui.Entity[@ui.TextInput],
  Array[String],
) {
  let app = fonts()
  app.bind_keys([@ui.KeyBinding::new("enter", area_send, context="Area")])
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, multiline=true, max_lines=3)
  })
  let log = []
  window.set_root(app.new_entity(_ => Area::{ input, log, }))
  redraw_form(window)
  input.read(app).focus_handle().focus(window)
  redraw_form(window)
  (app, window, input, log)
}

///|
fn area_height(window : @ui.Window) -> Float {
  // 输入框的背景是最大的那个矩形
  let mut height : Float = 0.0
  for quad in window.scene().quads() {
    height = height.max(quad.bounds.height)
  }
  height
}

///|
test "预留多行编辑区：占位符撑高时空光标居中，输入或清空后恢复预留高度" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, multiline=true, min_lines=2, max_lines=3, style={
      ..@ui.TextInputStyle::default(),
      padding_y: 12.0,
    })
  })
  window.set_root(app.new_entity(_ => Area::{ input, log: [], }))
  redraw_form(window)
  input.read(app).focus_handle().focus(window)
  redraw_form(window)
  let empty = window.ime_cursor_bounds().unwrap()
  let height = area_height(window)
  assert_eq(height, empty.y * 2.0 + 40.0)
  input.update(app, (state, cx) => {
    state.set_placeholder("one\ntwo\nthree\nfour", cx)
  })
  redraw_form(window)
  assert_eq(area_height(window), height + 20.0)
  assert_eq(window.ime_cursor_bounds().unwrap().y, empty.y + 10.0)
  type_text(window, "x")
  redraw_form(window)
  assert_eq(area_height(window), height)
  assert_eq(window.ime_cursor_bounds().unwrap().y, empty.y)
  input.update(app, (state, cx) => {
    state.set_placeholder("short", cx)
    state.set_text("", cx)
  })
  redraw_form(window)
  assert_eq(area_height(window), height)
  assert_eq(window.ime_cursor_bounds().unwrap(), empty)
}

///|
test "多行首行基线：占位符换成正文后保留首行，高度、点击和候选框随编辑区变化" {
  let app = fonts()
  let window = @ui.Window::new(app)
  window.set_layout_rounding(false)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(
      cx,
      multiline=true,
      min_lines=5,
      max_lines=10,
      auto_line_height=true,
      align_placeholder_baseline=true,
      placeholder="你希望我们改进什么？",
    )
  })
  let redraw = () => {
    frame(
      window,
      @ui.div().w(300.0).text_size(17.0).line_height(20.0).child(input),
    )
  }
  let style = { ..@ui.default_text.style, font_size: 17.0, line_height: 20.0, }
  let hint = app
    .text_system()
    .layout("你希望我们改进什么？", style, auto_line_height=true)
  let body = app.text_system().layout("abc\ndef", style, auto_line_height=true)
  let primary = app.text_system().layout(" ", style).first_baseline().unwrap()
  let delta = (hint.first_baseline().unwrap() - primary).max(0.0)
  let body_delta = (hint.first_baseline().unwrap() -
  body.first_baseline().unwrap()).max(0.0)
  input.read(app).focus_handle().focus(window)
  redraw()
  let empty = window.ime_cursor_bounds().unwrap()
  assert_true((empty.y - 7.0 - delta * 0.5).abs() < 0.001)
  assert_eq(empty.height, 20.0)
  let height = area_height(window)
  assert_true((height - 114.0 - delta).abs() < 0.001)
  input.update(app, (state, cx) => state.set_text("abc\ndef", cx))
  redraw()
  assert_true((area_height(window) - 114.0 - body_delta).abs() < 0.001)
  let end = window.ime_cursor_bounds().unwrap()
  assert_true(
    (end.y - 7.0 - body_delta * 0.5 - body.line_metrics(1).0).abs() < 0.001,
  )
  press_at(window, empty.x, end.y + 0.25)
  release_at(window, empty.x, end.y + 0.25)
  assert_eq(input.read(app).selected_range(), (4, 4))
  input.update(app, (state, cx) => {
    state.set_placeholder("abc\n一\n二\n三\n四\n五", cx)
  })
  redraw()
  assert_eq(area_height(window), 114.0)
  input.update(app, (state, cx) => state.set_text("", cx))
  redraw()
  assert_true(area_height(window) > 114.0)
  input.update(app, (state, cx) => state.set_placeholder("", cx))
  redraw()
  assert_eq(window.ime_cursor_bounds().unwrap().y, 7.0)
}

///|
test "多行首行基线：超出行数时只滚动编辑区，清空后恢复占位符" {
  let app = fonts()
  let window = @ui.Window::new(app)
  window.set_layout_rounding(false)
  window.set_text_baseline_rounding(true)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(
      cx,
      multiline=true,
      min_lines=2,
      max_lines=2,
      auto_line_height=true,
      align_placeholder_baseline=true,
      placeholder="请输入",
    )
  })
  let redraw = () => {
    frame(
      window,
      @ui.div().w(300.0).text_size(17.0).line_height(20.0).child(input),
    )
  }
  input.read(app).focus_handle().focus(window)
  redraw()
  let empty = window.ime_cursor_bounds().unwrap()
  let glyph_y = window.scene().sprites()[0].bounds.y
  input.update(app, (state, cx) => state.set_text("a\nb\nc", cx))
  redraw()
  let end = window.ime_cursor_bounds().unwrap()
  let first_y = (area_height(window) - 2.0 * end.height) * 0.5
  assert_true((end.y - first_y - end.height).abs() < 0.001)
  press_keys(window, "cmd-up")
  redraw()
  assert_true((window.ime_cursor_bounds().unwrap().y - first_y).abs() < 0.001)
  input.update(app, (state, cx) => state.set_text("", cx))
  redraw()
  assert_eq(window.ime_cursor_bounds().unwrap(), empty)
  assert_eq(window.scene().sprites()[0].bounds.y, glyph_y)
}

///|
test "自动行高输入框：占位符和正文等高，点击、上下键与候选框都跟随实际行界" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let content = "A中\n\nB"
  let input = app.new_entity(cx => {
    @ui.TextInput::new(
      cx,
      multiline=true,
      auto_line_height=true,
      placeholder=content,
      max_lines=2,
    )
  })
  let redraw = () => {
    frame(
      window,
      @ui.div().w(300.0).text_size(24.0).line_height(8.0).child(input),
    )
  }
  redraw()
  input.read(app).focus_handle().focus(window)
  redraw()
  let placeholder = window.ime_cursor_bounds().unwrap()
  assert_true(placeholder.height > 8.0)
  let field = area_height(window)
  assert_eq(field, placeholder.height + 8.0 + 2.0 * placeholder.y)
  input.update(app, (state, cx) => state.set_text(content, cx))
  redraw()
  assert_eq(area_height(window), field)
  let end = window.ime_cursor_bounds().unwrap()
  assert_true(end.height > 8.0)
  assert_eq(end.bottom(), field - placeholder.y)
  press_keys(window, "cmd-up")
  redraw()
  assert_eq(window.ime_cursor_bounds().unwrap(), placeholder)
  let x = placeholder.x + 1.0
  let y = placeholder.bottom() - 1.0
  press_at(window, x, y)
  release_at(window, x, y)
  assert_eq(input.read(app).selected_range(), (0, 0))
  press_keys(window, "down")
  redraw()
  assert_eq(input.read(app).selected_range(), (3, 3))
  let blank = window.ime_cursor_bounds().unwrap()
  assert_eq(blank.y, placeholder.bottom())
  assert_eq(blank.height, 8.0)
  press_keys(window, "down")
  redraw()
  assert_eq(input.read(app).selected_range(), (4, 4))
  assert_eq(window.ime_cursor_bounds().unwrap().bottom(), end.bottom())
  press_keys(window, "up")
  assert_eq(input.read(app).selected_range(), (3, 3))
}

///|
test "多行输入框：Shift+Enter 换行，回车交给外层；高度随行数增加，最多 3 行" {
  let (app, window, input, log) = area_window()
  let one_line = area_height(window)
  type_text(window, "第一行")
  press_keys(window, "shift-enter")
  type_text(window, "第二行")
  press_keys(window, "enter")
  redraw_form(window)
  assert_eq(input.read(app).text(), "第一行\n第二行")
  assert_eq(log, ["send"])
  assert_eq(area_height(window), one_line + 20.0)
  press_keys(window, "alt-enter")
  press_keys(window, "shift-enter")
  press_keys(window, "shift-enter")
  redraw_form(window)
  assert_eq(input.read(app).text(), "第一行\n第二行\n\n\n")
  // 5 行内容只显示 3 行
  assert_eq(area_height(window), one_line + 40.0)
  // 粘贴的换行保留，\r\n 统一成 \n
  app.write_clipboard("a\r\nb")
  press_keys(window, "cmd-v")
  assert_eq(input.read(app).text(), "第一行\n第二行\n\n\na\nb")
}

///|
test "多行输入框：长行按宽度折行；上下键在行间移动并保持列，首行上移到开头" {
  let (app, window, input, _) = area_window()
  let long = "The quick brown fox jumps over the lazy dog and keeps running"
  input.update(app, (this, cx) => this.set_text("abc\n\{long}", cx))
  redraw_form(window)
  // 一行 abc，长行折成至少两行
  assert_true(area_height(window) > 0.0)
  press_keys(window, "cmd-up")
  press_keys(window, "right")
  press_keys(window, "right")
  // 在 abc 的 c 前面，下移到长行同一列附近
  press_keys(window, "down")
  let (down, _) = input.read(app).selected_range()
  assert_true(down > 4 && down < 8)
  // 再下移进入长行折出来的第二行，再上移回到原来那一列
  press_keys(window, "down")
  let (second, _) = input.read(app).selected_range()
  assert_true(second > 4 + 10)
  press_keys(window, "up")
  assert_eq(input.read(app).selected_range(), (down, down))
  press_keys(window, "up")
  assert_eq(input.read(app).selected_range(), (2, 2))
  press_keys(window, "up")
  assert_eq(input.read(app).selected_range(), (0, 0))
  // Shift+下 扩选到下一行
  press_keys(window, "shift-down")
  let (s, e) = input.read(app).selected_range()
  assert_true(s == 0 && e > 3)
  // Home / End 在多行时按当前段
  press_keys(window, "cmd-down")
  press_keys(window, "home")
  assert_eq(input.read(app).selected_range(), (4, 4))
}

///|
test "单行输入框不处理上下键，按键交给外层的监听者" {
  let (_, window, _) = input_window()
  assert_false(
    window.dispatch_key_down({
      keystroke: @ui.Keystroke::parse("up"),
      is_held: false,
    }),
  )
}

///|
test "按键上下文可以有多个；同一元素上冲突时后登记的绑定优先，没人处理时轮到下一个" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let log = []
  let first = @ui.action("test::first")
  let second = @ui.action("test::second")
  let unhandled = @ui.action("test::unhandled")
  app.bind_keys([
    @ui.KeyBinding::new("up", first, context="A"),
    @ui.KeyBinding::new("up", second, context="B"),
    @ui.KeyBinding::new("down", first, context="A"),
    @ui.KeyBinding::new("down", unhandled, context="B"),
  ])
  let focus = app.focus_handle()
  let tree = (context : String) => {
    @ui.div()
    .size(100.0)
    .track_focus(focus)
    .key_context(context)
    .on_action(first, (_, _) => log.push("first"))
    .on_action(second, (_, _) => log.push("second"))
  }
  frame(window, tree("A B"))
  focus.focus(window)
  frame(window, tree("A B"))
  key(window, "up") |> ignore
  // B 后登记，优先；B 的动作没人处理时轮到 A 的
  key(window, "down") |> ignore
  frame(window, tree("A"))
  key(window, "up") |> ignore
  assert_eq(log, ["second", "first", "first"])
}

///|
test "bottom_full：弹出层的底边贴着父元素的顶边" {
  let window = draw(
    @ui.div()
    .pt(200.0)
    .child(
      @ui.div()
      .w(100.0)
      .h(40.0)
      .child(
        @ui.div().absolute().left(0.0).bottom_full().size(30.0).bg(color(1)),
      ),
    ),
  )
  let popup = bounds_of(window, color(1))
  assert_eq(popup.y, 200.0 - 30.0)
}
