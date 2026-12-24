///|
struct Form {
  input : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for Form with fn render(self, _window, _cx) {
  @ui.div().w(300.0).child(self.input).into_any()
}

///|
/// 300 宽的输入框放在窗口左上角，已获得焦点；文字区域从 (11, 7) 开始（边框 1 + 内边距）。
fn input_window() -> (@ui.App, @ui.Window, @ui.Entity[@ui.TextInput]) {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  window.set_root(app.new_entity(_ => Form::{ input, }))
  redraw_form(window)
  input.read(app).focus_handle().focus(window)
  redraw_form(window)
  (app, window, input)
}

///|
fn redraw_form(window : @ui.Window) -> Unit {
  window.render_root(400.0, 300.0, 1.0) |> ignore
}

///|
/// 逐个字符键入，和平台层转来的按键一样带 `key_char`。
fn type_text(window : @ui.Window, text : String) -> Unit {
  for c in text {
    let s = c.to_string()
    window.dispatch_key_down({
      keystroke: {
        modifiers: @ui.Modifiers::none(),
        key: s,
        key_char: Some(s),
        code: None,
      },
      is_held: false,
    })
    |> ignore
  }
}

///|
fn press_keys(window : @ui.Window, keys : String) -> Unit {
  window.dispatch_key_down({
    keystroke: @ui.Keystroke::parse(keys),
    is_held: false,
  })
  |> ignore
}

///|
fn mouse(window : @ui.Window, event : @ui.MouseEvent) -> Unit {
  window.dispatch_mouse_event(event)
}

///|
fn left_down(x : Float, shift~ : Bool = false) -> @ui.MouseEvent {
  Down({
    button: Left,
    position: { x, y: 15.0, },
    modifiers: { ..@ui.Modifiers::none(), shift, },
  })
}

///|
test "输入框：键入的字符插到光标处，退格和左右键按字形簇处理" {
  let (app, window, input) = input_window()
  type_text(window, "ab")
  press_keys(window, "left")
  type_text(window, "X")
  assert_eq(input.read(app).text(), "aXb")
  press_keys(window, "end")
  // 带肤色的表情占 4 个 UTF-16 单元、组合附加符占 2 个，都是一个字形簇
  window.dispatch_ime_commit("👍🏽e\u{301}")
  assert_eq(input.read(app).selected_range(), (9, 9))
  press_keys(window, "left")
  assert_eq(input.read(app).selected_range(), (7, 7))
  press_keys(window, "backspace")
  assert_eq(input.read(app).text(), "aXbe\u{301}")
  press_keys(window, "delete")
  assert_eq(input.read(app).text(), "aXb")
  // 修饰键组合和控制字符不插入
  press_keys(window, "ctrl-q")
  press_keys(window, "enter")
  assert_eq(input.read(app).text(), "aXb")
}

///|
test "输入框：Shift 扩选后键入替换选区；有选区时左右键收拢到选区边缘" {
  let (app, window, input) = input_window()
  type_text(window, "hello")
  press_keys(window, "shift-left")
  press_keys(window, "shift-left")
  assert_eq(input.read(app).selected_range(), (3, 5))
  type_text(window, "p")
  assert_eq(input.read(app).text(), "help")
  press_keys(window, "cmd-a")
  assert_eq(input.read(app).selected_range(), (0, 4))
  press_keys(window, "right")
  assert_eq(input.read(app).selected_range(), (4, 4))
  // 先向左再向右扩选，选区跨过光标原位置时方向翻转
  press_keys(window, "shift-left")
  press_keys(window, "shift-left")
  press_keys(window, "cmd-shift-right")
  assert_eq(input.read(app).selected_range(), (4, 4))
  press_keys(window, "shift-home")
  assert_eq(input.read(app).selected_range(), (0, 4))
}

///|
test "输入框：复制、剪切、粘贴经过 App 剪贴板，粘贴的换行变成空格" {
  let (app, window, input) = input_window()
  type_text(window, "hello world")
  press_keys(window, "shift-left")
  press_keys(window, "shift-left")
  press_keys(window, "cmd-c")
  assert_eq(app.read_clipboard(), Some("ld"))
  press_keys(window, "cmd-a")
  press_keys(window, "cmd-x")
  assert_eq(app.read_clipboard(), Some("hello world"))
  assert_eq(input.read(app).text(), "")
  app.write_clipboard("第一行\r\n第二行\n")
  press_keys(window, "cmd-v")
  assert_eq(input.read(app).text(), "第一行 第二行 ")
  assert_eq(input.read(app).selected_range(), (8, 8))
}

///|
test "输入框：输入法预编辑写进内容并标记，提交时替换预编辑区" {
  let (app, window, input) = input_window()
  type_text(window, "A")
  window.dispatch_ime_preedit("ni", Some((2, 2)))
  assert_eq(input.read(app).text(), "Ani")
  assert_eq(input.read(app).marked_range(), Some((1, 3)))
  window.dispatch_ime_preedit("ni hao", Some((1, 1)))
  assert_eq(input.read(app).text(), "Ani hao")
  assert_eq(input.read(app).selected_range(), (2, 2))
  // macOS 提交时先清空预编辑再提交
  window.dispatch_ime_preedit("", None)
  window.dispatch_ime_commit("你好")
  assert_eq(input.read(app).text(), "A你好")
  assert_eq(input.read(app).marked_range(), None)
  assert_eq(input.read(app).selected_range(), (3, 3))
  // 取消预编辑：预编辑文字被删掉，原内容不变
  window.dispatch_ime_preedit("ma", None)
  window.dispatch_ime_preedit("", None)
  assert_eq(input.read(app).text(), "A你好")
}

///|
test "输入框：候选框位置在预编辑区起点，随内容右移" {
  let (app, window, input) = input_window()
  let start = window.ime_cursor_bounds().unwrap()
  assert_eq(start.x, 11.0)
  assert_eq(start.y, 7.0)
  window.dispatch_ime_commit("你好")
  redraw_form(window)
  window.dispatch_ime_preedit("shi jie", None)
  redraw_form(window)
  let area = window.ime_cursor_bounds().unwrap()
  assert_true(area.x > start.x + 20.0)
  assert_eq(area.height, start.height)
  // 预编辑期间光标在预编辑文字末尾，但候选框仍对齐预编辑区起点
  assert_eq(input.read(app).selected_range(), (9, 9))
  window.dispatch_ime_preedit("shi jie", Some((0, 0)))
  redraw_form(window)
  assert_eq(window.ime_cursor_bounds().unwrap().x, area.x)
}

///|
test "输入框：点击定位光标，拖动扩选（移出输入框也跟随），Shift 点击扩选" {
  let (app, window, input) = input_window()
  // 两次按下相隔 1 秒，不算双击
  let clock = Ref(0.0)
  app.set_clock(() => clock.val)
  type_text(window, "hello world")
  redraw_form(window)
  mouse(window, left_down(12.0))
  mouse(
    window,
    Up({
      button: Left,
      position: { x: 12.0, y: 15.0, },
      modifiers: @ui.Modifiers::none(),
    }),
  )
  assert_eq(input.read(app).selected_range(), (0, 0))
  mouse(window, left_down(250.0, shift=true))
  assert_eq(input.read(app).selected_range(), (0, 11))
  // 从中间拖到输入框外的左侧
  clock.val += 1000.0
  mouse(window, left_down(250.0))
  mouse(
    window,
    Move({ position: { x: -50.0, y: 15.0, }, modifiers: @ui.Modifiers::none(), }),
  )
  assert_eq(input.read(app).selected_range(), (0, 11))
  mouse(
    window,
    Up({
      button: Left,
      position: { x: -50.0, y: 15.0, },
      modifiers: @ui.Modifiers::none(),
    }),
  )
  // 松开后移动不再改变选区
  mouse(
    window,
    Move({ position: { x: 250.0, y: 15.0, }, modifiers: @ui.Modifiers::none(), }),
  )
  assert_eq(input.read(app).selected_range(), (0, 11))
}

///|
test "输入框：失去焦点后不再接收键入和输入法，也不再请求输入法" {
  let (app, window, input) = input_window()
  assert_true(window.accepts_text_input())
  type_text(window, "a")
  window.blur()
  redraw_form(window)
  assert_false(window.accepts_text_input())
  assert_eq(window.ime_cursor_bounds(), None)
  type_text(window, "b")
  window.dispatch_ime_commit("c")
  assert_eq(input.read(app).text(), "a")
}

///|
test "输入框：内容比输入框宽时滚动，光标保持可见" {
  let (app, window, input) = input_window()
  type_text(window, "The quick brown fox jumps over the lazy dog, twice over")
  redraw_form(window)
  let area = window.ime_cursor_bounds().unwrap()
  // 文字区域右边缘 = 300 - 边框 1 - 内边距 10
  assert_true(area.x <= 289.0 && area.x > 200.0)
  press_keys(window, "home")
  redraw_form(window)
  assert_eq(window.ime_cursor_bounds().unwrap().x, 11.0)
  ignore(input.read(app))
}

///|
test "单行输入框继承右对齐，空白点击、拖选、预编辑和候选框跟随正文" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx, placeholder="3600"))
  let style = { ..@ui.default_text.style, letter_spacing: Some(-0.41), }
  let render = () => {
    frame(
      window,
      @ui.div().w(300.0).text_right().letter_spacing(-0.41).child(input),
    )
  }
  // 文字区从 11 到 289，行尾留出 2 像素的光标。
  render()
  let hint = text_align_extent(
    window,
    input.read(app).style().placeholder_color,
  )
  assert_true((hint.1 - 287.0).abs() < 3.0)
  press_at(window, 120.0, 15.0)
  release_at(window, 120.0, 15.0)
  render()
  assert_eq(window.ime_cursor_bounds().unwrap().right(), 289.0)
  window.dispatch_ime_commit("3600")
  render()
  let layout = app.text_system().layout("3600", style)
  let start : Float = 287.0 - layout.width()
  assert_eq(window.scene().sprites()[0].bounds.x, hint.0)
  assert_true((window.ime_cursor_bounds().unwrap().x - 287.0).abs() < 0.01)
  press_at(window, 180.0, 15.0)
  render()
  assert_eq(input.read(app).selected_range(), (0, 0))
  let leading = window.ime_cursor_bounds().unwrap()
  assert_true((leading.right() - start).abs() < 0.01)
  assert_eq(bounds_of(window, input.read(app).style().caret_color), leading)
  let mid = start + layout.position_for_index(2).0
  move_to(window, mid, 15.0)
  release_at(window, mid, 15.0)
  render()
  assert_eq(input.read(app).selected_range(), (0, 2))
  let selection = bounds_of(window, input.read(app).style().selection_color)
  assert_true((selection.x - start).abs() <= 0.5)
  assert_true((selection.right() - mid).abs() <= 0.5)
  window.dispatch_ime_preedit("12", None)
  render()
  assert_eq(input.read(app).text(), "1200")
  let marked = app.text_system().layout("1200", style)
  let ime = window.ime_cursor_bounds().unwrap()
  assert_true((ime.right() + marked.width() - 287.0).abs() < 0.01)
  let caret = bounds_of(window, input.read(app).style().caret_color)
  assert_true(
    (caret.x - ime.right() - marked.position_for_index(2).0).abs() <= 0.5,
  )
}

///|
test "单行右对齐在溢出时跟随光标滚动，收短和改宽后重新对齐，行尾空格可编辑" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  let render = (width : Float) => {
    frame(window, @ui.div().w(width).text_right().child(input))
  }
  let cursor = () => window.ime_cursor_bounds().unwrap().x
  render(100.0)
  input.read(app).focus_handle().focus(window)
  render(100.0)
  let long = "0123456789".repeat(10)
  window.dispatch_ime_commit(long)
  render(100.0)
  assert_true((cursor() - 87.0).abs() < 0.01)
  let layout = app.text_system().layout(long, @ui.default_text.style)
  let x : Float = 87.0 - layout.width() + layout.position_for_index(98).0
  press_at(window, x, 15.0)
  release_at(window, x, 15.0)
  assert_eq(input.read(app).selected_range(), (98, 98))
  press_keys(window, "home")
  render(100.0)
  assert_eq(cursor(), 11.0)
  press_keys(window, "end")
  render(100.0)
  assert_true((cursor() - 87.0).abs() < 0.01)
  input.update(app, (state, cx) => state.set_text("12 ", cx))
  render(100.0)
  assert_true((cursor() - 87.0).abs() < 0.01)
  let first = window.scene().sprites()[0].bounds.x
  press_keys(window, "left")
  render(100.0)
  assert_true(cursor() < 87.0)
  assert_eq(window.scene().sprites()[0].bounds.x, first)
  let before = cursor()
  render(300.0)
  assert_true((cursor() - before - 200.0).abs() < 0.01)
  frame(window, @ui.div().w(300.0).text_center().child(input))
  press_keys(window, "cmd-a")
  press_keys(window, "backspace")
  frame(window, @ui.div().w(300.0).text_center().child(input))
  assert_eq(cursor(), 149.0)
}

///|
/// 本帧画出的光标（蓝色、2 像素宽的矩形）。
fn caret_visible(window : @ui.Window) -> Bool {
  window
  .scene()
  .quads()
  .iter()
  .any(q => {
    q.background == Solid(@scene.rgb(0x2563EBU)) && q.bounds.width == 2.0
  })
}

///|
test "输入框：光标编辑后先亮半秒再亮灭交替，并请求在切换时重绘" {
  let (app, window, _) = input_window()
  let clock = Ref(1000.0)
  app.set_clock(() => clock.val)
  type_text(window, "a")
  redraw_form(window)
  assert_true(caret_visible(window))
  assert_eq(window.next_frame_at(), Some(1500.0))
  // 没到时间不重绘
  clock.val = 1400.0
  assert_true(!window.advance_time())
  clock.val = 1500.0
  assert_true(window.advance_time())
  redraw_form(window)
  assert_true(!caret_visible(window))
  assert_eq(window.next_frame_at(), Some(2000.0))
  clock.val = 2000.0
  assert_true(window.advance_time())
  redraw_form(window)
  assert_true(caret_visible(window))
  // 熄灭期间再键入：立即重新亮起
  clock.val = 2600.0
  assert_true(window.advance_time())
  redraw_form(window)
  assert_true(!caret_visible(window))
  type_text(window, "b")
  redraw_form(window)
  assert_true(caret_visible(window))
  assert_eq(window.next_frame_at(), Some(3100.0))
}

///|
test "输入框：双击选词、三击全选，间隔太久或位置离得远不算连击" {
  let (app, window, input) = input_window()
  let clock = Ref(0.0)
  app.set_clock(() => clock.val)
  type_text(window, "hello world")
  redraw_form(window)
  let click = (x : Float) => {
    mouse(window, left_down(x))
    mouse(
      window,
      Up({
        button: Left,
        position: { x, y: 15.0, },
        modifiers: @ui.Modifiers::none(),
      }),
    )
  }
  // 在开头双击选中 hello
  click(12.0)
  clock.val += 100.0
  click(12.0)
  assert_eq(input.read(app).selected_range(), (0, 5))
  clock.val += 100.0
  click(12.0)
  assert_eq(input.read(app).selected_range(), (0, 11))
  // 隔了 1 秒：重新从单击算起
  clock.val += 1000.0
  click(250.0)
  assert_eq(input.read(app).selected_range(), (11, 11))
  clock.val += 100.0
  click(250.0)
  assert_eq(input.read(app).selected_range(), (6, 11))
  // 两次按下离得远：单击
  clock.val += 100.0
  click(12.0)
  assert_eq(input.read(app).selected_range(), (0, 0))
}

///|
test "输入框：Option-方向键按词移动和扩选，Option-退格删词，Cmd-退格删到开头" {
  let (app, window, input) = input_window()
  type_text(window, "foo bar, baz")
  press_keys(window, "alt-left")
  assert_eq(input.read(app).selected_range(), (9, 9))
  press_keys(window, "alt-left")
  assert_eq(input.read(app).selected_range(), (4, 4))
  // 越过逗号和空格停在 baz 末尾
  press_keys(window, "alt-right")
  assert_eq(input.read(app).selected_range(), (7, 7))
  press_keys(window, "alt-right")
  assert_eq(input.read(app).selected_range(), (12, 12))
  press_keys(window, "alt-shift-left")
  assert_eq(input.read(app).selected_range(), (9, 12))
  press_keys(window, "end")
  press_keys(window, "alt-backspace")
  assert_eq(input.read(app).text(), "foo bar, ")
  press_keys(window, "alt-backspace")
  assert_eq(input.read(app).text(), "foo ")
  press_keys(window, "home")
  press_keys(window, "alt-delete")
  assert_eq(input.read(app).text(), " ")
  type_text(window, "中文 word")
  press_keys(window, "cmd-backspace")
  assert_eq(input.read(app).text(), " ")
}

///|
test "输入框：撤销 / 重做，连续输入、连续删除和一次输入法组字各算一步" {
  let (app, window, input) = input_window()
  let clock = Ref(0.0)
  app.set_clock(() => clock.val)
  let text = () => input.read(app).text()
  type_text(window, "hello ")
  clock.val += 2000.0
  type_text(window, "world")
  press_keys(window, "cmd-z")
  assert_eq(text(), "hello ")
  press_keys(window, "cmd-z")
  assert_eq(text(), "")
  // 没有可撤销的了
  press_keys(window, "cmd-z")
  assert_eq(text(), "")
  press_keys(window, "cmd-shift-z")
  assert_eq(text(), "hello ")
  press_keys(window, "cmd-shift-z")
  assert_eq(text(), "hello world")
  // 连续退格合并
  clock.val += 2000.0
  for _ in 0..<3 {
    press_keys(window, "backspace")
  }
  assert_eq(text(), "hello wo")
  press_keys(window, "cmd-z")
  assert_eq(text(), "hello world")
  assert_eq(input.read(app).selected_range(), (11, 11))
  // 输入法组字：预编辑的每次变化不单独记步
  clock.val += 2000.0
  window.dispatch_ime_preedit("ni", Some((2, 2)))
  window.dispatch_ime_preedit("ni hao", Some((6, 6)))
  window.dispatch_ime_commit("你好")
  assert_eq(text(), "hello world你好")
  press_keys(window, "cmd-z")
  assert_eq(text(), "hello world")
  // 撤销后再编辑，重做历史作废
  type_text(window, "!")
  press_keys(window, "cmd-shift-z")
  assert_eq(text(), "hello world!")
}

///|
test "输入框：粘贴单独算一步撤销，不和前后的连续输入合并" {
  let (app, window, input) = input_window()
  let clock = Ref(0.0)
  app.set_clock(() => clock.val)
  type_text(window, "ab")
  app.write_clipboard("CD")
  press_keys(window, "cmd-v")
  type_text(window, "ef")
  press_keys(window, "cmd-z")
  assert_eq(input.read(app).text(), "abCD")
  press_keys(window, "cmd-z")
  assert_eq(input.read(app).text(), "ab")
}

///|
test "输入框：输入法按 UTF-8 字节删除光标前后的文字，落在字符中间时删整个字符" {
  let (app, window, input) = input_window()
  window.dispatch_ime_commit("ab你好cd")
  press_keys(window, "left")
  press_keys(window, "left")
  press_keys(window, "left")
  // 光标在“你”和“好”之间：前 3 字节是“你”，后 1 字节落在“好”中间
  window.dispatch_ime_delete_surrounding(3, 1)
  assert_eq(input.read(app).text(), "abcd")
  assert_eq(input.read(app).selected_range(), (2, 2))
  // emoji 占 4 个字节、2 个 UTF-16 单元
  window.dispatch_ime_commit("👍")
  window.dispatch_ime_delete_surrounding(4, 0)
  assert_eq(input.read(app).text(), "abcd")
  // 有选区时选区保留，只删两边
  press_keys(window, "home")
  press_keys(window, "right")
  press_keys(window, "shift-right")
  window.dispatch_ime_delete_surrounding(1, 1)
  assert_eq(input.read(app).text(), "bd")
  assert_eq(input.read(app).selected_range(), (0, 1))
}

///|
test "输入框：组字时点击或失去焦点按原样接受预编辑文字；没有预编辑时的空预编辑不删选区" {
  let (app, window, input) = input_window()
  window.dispatch_ime_commit("ab")
  press_keys(window, "cmd-a")
  // 输入法重置发来的空预编辑：选区保留
  window.dispatch_ime_preedit("", None)
  assert_eq(input.read(app).text(), "ab")
  assert_eq(input.read(app).selected_range(), (0, 2))
  press_keys(window, "end")
  window.dispatch_ime_preedit("ni hao", Some((6, 6)))
  redraw_form(window)
  mouse(window, left_down(12.0))
  assert_eq(input.read(app).text(), "abni hao")
  assert_eq(input.read(app).marked_range(), None)
  assert_true(window.take_ime_reset())
  assert_true(!window.take_ime_reset())
  // 失去焦点：预编辑区在下一帧被接受，不会被下一次组字替换掉
  window.dispatch_ime_preedit("shi", Some((3, 3)))
  window.blur()
  redraw_form(window)
  assert_eq(input.read(app).marked_range(), None)
  input.read(app).focus_handle().focus(window)
  redraw_form(window)
  window.dispatch_ime_commit("世")
  // 点击把光标移到了开头，“shi”被接受后“世”接在它后面
  assert_eq(input.read(app).text(), "shi世abni hao")
}

///|
test "输入框：外观可定制，背景、焦点描边、内边距、文字和光标颜色按样式绘制" {
  let (app, window, input) = input_window()
  let style : @ui.TextInputStyle = {
    ..@ui.TextInputStyle::default(),
    padding_x: 4.0,
    padding_y: 2.0,
    border_width: 2.0,
    background: @scene.rgb(0x111827U),
    focus_border_color: @scene.rgb(0xF59E0BU),
    text_color: Some(@scene.rgb(0xF9FAFBU)),
    caret_color: @scene.rgb(0xEF4444U),
  }
  input.update(app, (this, cx) => this.set_style(style, cx))
  type_text(window, "hi")
  redraw_form(window)
  let quads = window.scene().quads()
  let frame = quads
    .iter()
    .find_first(q => q.background == Solid(@scene.rgb(0x111827U)))
    .unwrap()
  // 获得焦点：描边用焦点颜色；高度 = 行高 + 上下内边距 + 上下边框
  assert_eq(frame.border_color, @scene.rgb(0xF59E0BU))
  let line_height = @ui.default_text.style.line_height
  // 布局尺寸会取整到整像素
  assert_true(
    (frame.bounds.height - (line_height + 2.0 * 2.0 + 2.0 * 2.0)).abs() < 1.0,
  )
  assert_true(
    quads.iter().any(q => q.background == Solid(@scene.rgb(0xEF4444U))),
  )
  assert_true(
    window.scene().sprites().iter().all(s => s.color == @scene.rgb(0xF9FAFBU)),
  )
  assert_eq(input.read(app).style(), style)
}

///|
test "输入框：style_fn 的外观在窗口重画时跟着变，set_style 换回固定的外观" {
  let (app, window, input) = input_window()
  let background = Ref(@scene.rgb(0x111827U))
  let style = () => {
    ..@ui.TextInputStyle::default(),
    background: background.val,
  }
  let painted = (color : @scene.Rgba) => {
    redraw_form(window)
    window.scene().quads().iter().any(q => q.background == Solid(color))
  }
  input.update(app, (this, cx) => this.set_style_fn(style, cx))
  assert_true(painted(@scene.rgb(0x111827U)))
  background.val = @scene.rgb(0xF1F5F9U)
  app.refresh_windows()
  assert_true(painted(@scene.rgb(0xF1F5F9U)))
  assert_false(painted(@scene.rgb(0x111827U)))
  input.update(app, (this, cx) => {
    this.set_style(
      { ..@ui.TextInputStyle::default(), background: @scene.rgb(0xFEF3C7U), },
      cx,
    )
  })
  background.val = @scene.rgb(0x111827U)
  app.refresh_windows()
  assert_true(painted(@scene.rgb(0xFEF3C7U)))
  assert_false(painted(@scene.rgb(0x111827U)))
}

///|
test "系统选区按 UTF-16 替换，组字期间可移动，失焦后不再接收编辑" {
  let (app, window, input) = input_window()
  window.dispatch_ime_commit("甲𠮷乙")
  window.dispatch_ime_selection((1, 3))
  window.dispatch_ime_preedit("pin", None)
  assert_eq(input.read(app).text(), "甲pin乙")
  window.dispatch_ime_selection((2, 2))
  assert_eq(input.read(app).marked_range(), Some((1, 4)))
  window.dispatch_ime_commit("拼")
  assert_eq(input.read(app).text(), "甲拼乙")
  window.blur()
  window.dispatch_ime_selection((0, 3))
  assert_eq(input.read(app).selected_range(), (2, 2))
}

///|
test "密码按字素遮罩，光标、点击、拖选和组字使用相同的圆点排版" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, keyboard_type=Password)
  })
  let render = () => frame(window, @ui.div().w(300.0).child(input))
  render()
  input.read(app).focus_handle().focus(window)
  render()
  let raw = "W𠮷e\u{301}i"
  window.dispatch_ime_commit(raw)
  render()
  let mask = app.text_system().layout("••••", @ui.default_text.style)
  let x = (n : Int32) => 11.0F + mask.position_for_index(n).0
  assert_eq(window.scene().sprites().length(), 4)
  assert_true((window.ime_cursor_bounds().unwrap().x - x(4)).abs() < 0.01)
  press_at(window, x(1), 15.0)
  move_to(window, x(3), 15.0)
  release_at(window, x(3), 15.0)
  render()
  assert_eq(input.read(app).selected_range(), (1, 5))
  let selection = bounds_of(window, input.read(app).style().selection_color)
  assert_true((selection.x - x(1)).abs() <= 0.5)
  assert_true((selection.right() - x(3)).abs() <= 0.5)
  window.dispatch_ime_preedit("𠮷", None)
  render()
  assert_eq(input.read(app).marked_range(), Some((1, 3)))
  assert_eq(window.scene().sprites().length(), 3)
  assert_true((window.ime_cursor_bounds().unwrap().x - x(1)).abs() < 0.01)
  let caret = bounds_of(window, input.read(app).style().caret_color)
  assert_true((caret.x - x(2)).abs() <= 0.5)
  window.dispatch_ime_commit("甲")
  assert_eq(input.read(app).text(), "W甲i")
}

///|
test "超过 24 个字素的密码可滚动、粘贴，不能复制、剪切或撤销找回" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, keyboard_type=Password)
  })
  let render = (width : Float) => frame(window, @ui.div().w(width).child(input))
  input.read(app).focus_handle().focus(window)
  let raw = "𠮷W".repeat(16)
  input.update(app, (state, cx) => state.set_text(raw, cx))
  render(600.0)
  assert_eq(window.scene().sprites().length(), 32)
  render(100.0)
  assert_true((window.ime_cursor_bounds().unwrap().x - 87.0).abs() < 0.01)
  let mask = app.text_system().layout("•".repeat(32), @ui.default_text.style)
  let x = 87.0F - mask.width() + mask.position_for_index(30).0
  press_at(window, x, 15.0)
  release_at(window, x, 15.0)
  assert_eq(input.read(app).selected_range(), (45, 45))
  app.write_clipboard("new\nvalue")
  press_keys(window, "cmd-a")
  press_keys(window, "cmd-c")
  assert_eq(app.read_clipboard(), Some("new\nvalue"))
  press_keys(window, "cmd-x")
  assert_eq(app.read_clipboard(), Some("new\nvalue"))
  assert_eq(input.read(app).text(), raw)
  assert_eq(input.read(app).selected_range(), (0, raw.length()))
  press_keys(window, "cmd-v")
  press_keys(window, "cmd-z")
  assert_eq(input.read(app).text(), "new value")
  input.update(app, (state, cx) => state.set_text("", cx))
  press_keys(window, "cmd-z")
  render(100.0)
  assert_eq(input.read(app).text(), "")
  assert_eq(window.scene().sprites().length(), 0)
}
