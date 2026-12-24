///|
priv struct TouchForm {
  input : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for TouchForm with fn render(self, _window, _cx) {
  @ui.div().w(300.0).child(self.input).into_any()
}

///|
/// 触屏测试环境：窗口左上角一个 300 宽的输入框，已获得焦点，内容是 `text`。
/// 方块字体下每个字符宽 14，文字区域从 (11, 7) 开始，行高 19.6。
fn touch_input(
  text : String,
  multiline~ : Bool = false,
  keyboard_type~ : @ui.KeyboardType = Text,
  mode~ : @testing.InputMode = Touch,
  text_scale~ : Float = 1.0,
) -> (@testing.Tester, @ui.Entity[@ui.TextInput]) {
  let tester = @testing.Tester::new(
    input=mode,
    width=300.0,
    height=300.0,
    text_scale~,
  )
  let input = tester
    .app()
    .new_entity(cx => @ui.TextInput::new(cx, multiline~, keyboard_type~))
  input.update(tester.app(), (t, cx) => t.set_text(text, cx))
  tester.window().set_root(tester.app().new_entity(_ => TouchForm::{ input, }))
  tester.pump()
  input.read(tester.app()).focus_handle().focus(tester.window())
  tester.pump()
  (tester, input)
}

///|
test "长按选中词并显示两个手柄；点到别处收起" {
  let (tester, input) = touch_input("hello world")
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  assert_eq(input.read(tester.app()).selected_range(), (6, 11))
  assert_true(tester.window().touch_selection_active())
  let handles = tester.window().selection_handles()
  assert_eq(handles.map(h => h.role), [RangeStart, RangeEnd])
  // 起点手柄贴着 "w" 的左边，终点手柄贴着 "d" 的右边：差 5 个字符宽
  assert_true(
    (handles[1].caret.x - handles[0].caret.x - 5.0 * 14.0).abs() < 1.0,
  )
  // 起点圆头在竖线上方，终点圆头在竖线下方
  assert_true(handles[0].knob.y < handles[0].caret.y)
  assert_true(handles[1].knob.y > handles[1].caret.bottom())
  tester.touch_tap_at({ x: 20.0, y: 17.0, })
  assert_false(tester.window().touch_selection_active())
  assert_eq(tester.window().selection_handles(), [])
  let (start, end) = input.read(tester.app()).selected_range()
  assert_eq(start, end)
}

///|
test "鼠标右键不触发触屏选择" {
  let (tester, input) = touch_input("hello world", mode=Mouse)
  tester.tap_at({ x: 130.0, y: 17.0, }, button=Right)
  assert_false(tester.window().touch_selection_active())
  assert_eq(input.read(tester.app()).selected_range(), (11, 11))
}

///|
test "触屏双击选词同样显示手柄" {
  let (tester, input) = touch_input("hello world")
  tester.touch_tap_at({ x: 30.0, y: 17.0, })
  tester.touch_tap_at({ x: 30.0, y: 17.0, })
  assert_eq(input.read(tester.app()).selected_range(), (0, 5))
  assert_eq(tester.window().selection_handles().length(), 2)
}

///|
test "拖动终点手柄改选区；拖过起点时两个手柄互换角色；至少保留一个字符" {
  let (tester, input) = touch_input("hello world")
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  let end = tester.window().selection_handles()[1]
  let touches = tester.start_touches([end.knob])
  defer touches.cancel()
  assert_false(touches.claimed())
  // 向左拖两个字符：终点从 11 回到 9
  touches.move_to(0, { x: end.knob.x - 28.0, y: end.knob.y, })
  assert_true(touches.claimed())
  assert_eq(input.read(tester.app()).selected_range(), (6, 9))
  // 继续拖到起点之外：选区变成 (3, 6)，被拖的手柄变成起点手柄
  touches.move_to(0, { x: end.knob.x - 28.0 - 42.0 - 42.0, y: end.knob.y, })
  assert_eq(input.read(tester.app()).selected_range(), (3, 6))
  // 拖回正好和另一端重合：不折叠，保持上一次的位置
  touches.move_to(0, { x: end.knob.x - 28.0 - 42.0, y: end.knob.y, })
  assert_eq(input.read(tester.app()).selected_range(), (3, 6))
  touches.up_all()
  assert_true(tester.window().touch_selection_active())
  assert_eq(tester.window().selection_handles().length(), 2)
}

///|
test "拖动手柄可以跨行" {
  let (tester, input) = touch_input(
    "first line\nsecond line\nthird",
    multiline=true,
  )
  // 第一行的 "first"
  tester.touch_long_press_at({ x: 30.0, y: 17.0, })
  assert_eq(input.read(tester.app()).selected_range(), (0, 5))
  let end = tester.window().selection_handles()[1]
  let line = end.caret.height
  let touches = tester.start_touches([end.knob])
  defer touches.cancel()
  // 下移两行，水平位置不变：落在第三行 "third" 的末尾
  touches.move_to(0, { x: end.knob.x, y: end.knob.y + 2.0 * line, })
  assert_eq(input.read(tester.app()).selected_range(), (0, 28))
  // 选区跨三行，手柄随之移到第三行
  touches.up_all()
  let handles = tester.window().selection_handles()
  assert_true(handles[1].caret.y > handles[0].caret.y + 1.5 * line)
}

///|
test "编辑菜单的动作按状态启用：无选区、有选区、剪贴板有无文字" {
  let (tester, _) = touch_input("hello world")
  let window = tester.window()
  // 空白处长按：只放光标，可以选词、全选；剪贴板为空不能粘贴
  tester.touch_long_press_at({ x: 280.0, y: 17.0, })
  assert_true(window.touch_selection_active())
  assert_eq(window.selection_handles(), [])
  assert_false(window.edit_action_enabled(Cut))
  assert_false(window.edit_action_enabled(Copy))
  assert_false(window.edit_action_enabled(Paste))
  assert_true(window.edit_action_enabled(Select))
  assert_true(window.edit_action_enabled(SelectAll))
  // 剪贴板有文字之后重新显示菜单：可以粘贴
  tester.set_clipboard(Some("X"))
  tester.touch_tap_at({ x: 20.0, y: 40.0, })
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  assert_true(window.edit_action_enabled(Cut))
  assert_true(window.edit_action_enabled(Copy))
  assert_true(window.edit_action_enabled(Paste))
  assert_false(window.edit_action_enabled(Select))
  assert_true(window.edit_action_enabled(SelectAll))
}

///|
test "菜单动作：复制和剪切写假剪贴板，粘贴替换选区，全选扩大选区" {
  let (tester, input) = touch_input("hello world")
  let window = tester.window()
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  assert_true(window.perform_edit_action(Copy))
  assert_eq(tester.clipboard(), Some("world"))
  // 复制后手柄还在，可以继续调整
  assert_eq(window.selection_handles().length(), 2)
  assert_true(window.perform_edit_action(SelectAll))
  assert_eq(input.read(tester.app()).selected_range(), (0, 11))
  assert_false(window.edit_action_enabled(SelectAll))
  // 剪切全部：文字清空，收起选择
  assert_true(window.perform_edit_action(Cut))
  assert_eq(tester.clipboard(), Some("hello world"))
  assert_eq(input.read(tester.app()).text(), "")
  assert_false(window.touch_selection_active())
  // 粘贴
  input.update(tester.app(), (t, cx) => t.set_text("ab cd", cx))
  tester.pump()
  tester.touch_long_press_at({ x: 11.0 + 14.0 * 3.5, y: 17.0, })
  assert_eq(input.read(tester.app()).selected_range(), (3, 5))
  tester.set_clipboard(Some("XYZ"))
  window.end_touch_selection()
  tester.pump()
  tester.touch_long_press_at({ x: 11.0 + 14.0 * 3.5, y: 17.0, })
  assert_true(window.perform_edit_action(Paste))
  assert_eq(input.read(tester.app()).text(), "ab XYZ")
  assert_false(window.touch_selection_active())
  // 不可用的动作被拒绝
  assert_false(window.perform_edit_action(Copy))
}

///|
test "密码框：长按选中全部但不能复制和剪切" {
  let (tester, input) = touch_input("s3cret pw", keyboard_type=Password)
  let window = tester.window()
  tester.set_clipboard(Some("old"))
  tester.touch_long_press_at({ x: 40.0, y: 17.0, })
  assert_eq(input.read(tester.app()).selected_range(), (0, 9))
  assert_false(window.edit_action_enabled(Cut))
  assert_false(window.edit_action_enabled(Copy))
  assert_false(window.perform_edit_action(Copy))
  assert_false(window.perform_edit_action(Cut))
  assert_eq(tester.clipboard(), Some("old"))
  assert_eq(input.read(tester.app()).text(), "s3cret pw")
  // 可以粘贴替换
  assert_true(window.edit_action_enabled(Paste))
  assert_true(window.perform_edit_action(Paste))
  assert_eq(input.read(tester.app()).text(), "old")
}

///|
test "系统编辑菜单：同步锚点和可用动作；拖动时收起并给出放大镜位置；松手后换新令牌" {
  let (tester, _) = touch_input("hello world")
  let window = tester.window()
  window.set_system_edit_menu(true)
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  guard window.take_selection_sync()
    is Some({ menu: Some(menu), magnifier: None, }) else {
    fail("长按后应请求系统菜单")
  }
  // 锚点是选区 "world" 的矩形
  assert_true((menu.anchor.x - 95.0).abs() < 1.0)
  assert_true((menu.anchor.width - 70.0).abs() < 1.0)
  assert_eq(menu.items, [
    { action: Cut, enabled: true, },
    { action: Copy, enabled: true, },
    { action: Paste, enabled: false, },
    { action: Select, enabled: false, },
    { action: SelectAll, enabled: true, },
  ])
  assert_eq(menu.available_mask(), 0b10011)
  // 没有变化时不重复发
  assert_true(window.take_selection_sync() is None)
  // 拖动终点手柄：菜单收起，放大镜出现
  let end = window.selection_handles()[1]
  let touches = tester.start_touches([end.knob])
  defer touches.cancel()
  touches.move_to(0, { x: end.knob.x - 28.0, y: end.knob.y, })
  guard window.take_selection_sync()
    is Some({ menu: None, magnifier: Some(m), }) else {
    fail("拖动时应只有放大镜")
  }
  // 被放大的是终点（偏移 9）所在行的中点，放大镜在它上方
  assert_true((m.focus.x - (11.0 + 9.0 * 14.0)).abs() < 1.0)
  // 输入框贴着窗口顶部：放大镜中心收在窗口里，不会跑出屏幕上沿
  assert_eq(m.center.y, 40.0)
  assert_true(m.center.x >= 40.0)
  assert_eq(m.finger, { x: end.knob.x - 28.0, y: end.knob.y, })
  touches.up_all()
  guard window.take_selection_sync()
    is Some({ menu: Some(again), magnifier: None, }) else {
    fail("松手后应重新请求菜单")
  }
  assert_true(again.token != menu.token)
  assert_true(again.anchor.width < menu.anchor.width)
  // 宿主回传菜单动作
  assert_true(window.perform_edit_action(Copy))
  assert_eq(tester.clipboard(), Some("wor"))
}

///|
test "框架自绘菜单：宿主没有系统菜单时画按钮，点按钮执行动作" {
  let (tester, input) = touch_input("hello world")
  let window = tester.window()
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  let buttons = window.edit_menu_buttons()
  // 无剪贴板文字：剪切、复制、全选
  assert_eq(buttons.map(b => b.0), [Cut, Copy, SelectAll])
  // 菜单画在选区上方（输入框顶部放不下时在下方），点复制
  let copy = buttons[1].1
  tester.touch_tap_at({
    x: copy.x + copy.width / 2.0,
    y: copy.y + copy.height / 2.0,
  })
  assert_eq(tester.clipboard(), Some("world"))
  // 点菜单按钮不会收起选择、不会改选区
  assert_eq(input.read(tester.app()).selected_range(), (6, 11))
  assert_true(window.touch_selection_active())
  // 菜单收起，手柄留着
  assert_eq(window.edit_menu_buttons(), [])
  assert_eq(window.selection_handles().length(), 2)
}

///|
test "文字放大后：长按、手柄和自绘菜单都按放大后的文字定位，菜单变高，按钮不出窗口" {
  let heights = [1.0F, 1.3, 2.0, 3.1].map(text_scale => {
    let (tester, input) = touch_input("hello", text_scale~)
    let window = tester.window()
    // 每个字符宽 14 乘倍数，行高 19.6 乘倍数：按第二个字符，选中整个词
    tester.touch_long_press_at({
      x: 11.0 + 21.0 * text_scale,
      y: 7.0 + 10.0 * text_scale,
    })
    assert_eq(input.read(tester.app()).selected_range(), (0, 5))
    let handles = window.selection_handles()
    let width = handles[1].caret.x - handles[0].caret.x
    assert_true((width - 70.0 * text_scale).abs() < 1.0)
    assert_true((handles[0].caret.height - 19.6 * text_scale).abs() < 1.5)
    let buttons = window.edit_menu_buttons()
    assert_eq(buttons.map(b => b.0), [Cut, Copy])
    let last = buttons[buttons.length() - 1].1
    assert_true(buttons[0].1.x >= 0.0 && last.right() <= 300.0)
    tester.touch_tap_at({
      x: last.x + last.width / 2.0,
      y: last.y + last.height / 2.0,
    })
    assert_eq(tester.clipboard(), Some("hello"))
    last.height
  })
  assert_eq(heights[0], 36.0)
  assert_true(heights[1] > heights[0] && heights[2] > heights[1])
}

///|
test "可选文本：长按选词，拖动手柄调整，菜单只能复制和全选" {
  let tester = @testing.Tester::new(input=Touch, width=300.0, height=300.0)
  tester.mount_element(() => {
    @ui.div()
    .id("page")
    .w(300.0)
    .p(10.0)
    .child(@ui.text("alpha beta gamma").selectable(id="body"))
    .into_any()
  })
  let window = tester.window()
  // "beta" 在第 6 到 10 个字符：x = 10 + 6*14 ..
  tester.touch_long_press_at({ x: 10.0 + 14.0 * 7.5, y: 20.0, })
  assert_true(window.touch_selection_active())
  assert_eq(window.selection_handles().length(), 2)
  assert_false(window.edit_action_enabled(Cut))
  assert_false(window.edit_action_enabled(Paste))
  assert_true(window.edit_action_enabled(Copy))
  // 拖终点手柄到 "gamma" 的第 3 个字符之后
  let end = window.selection_handles()[1]
  let touches = tester.start_touches([end.knob])
  defer touches.cancel()
  touches.move_to(0, { x: end.knob.x + 14.0 * 4.0, y: end.knob.y, })
  touches.up_all()
  assert_true(window.perform_edit_action(Copy))
  assert_eq(tester.clipboard(), Some("beta gam"))
}

///|
test "编辑菜单只问剪贴板有没有文字，点了粘贴才读内容" {
  let (tester, input) = touch_input("hello world")
  let window = tester.window()
  let reads = Ref(0)
  tester
  .app()
  .set_clipboard(
    () => {
      reads.val += 1
      Some("XYZ")
    },
    _ => (),
    has_text=() => true,
  )
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  assert_true(window.edit_action_enabled(Paste))
  assert_eq(reads.val, 0)
  assert_true(window.perform_edit_action(Paste))
  assert_eq(reads.val, 1)
  assert_eq(input.read(tester.app()).text(), "hello XYZ")
}

///|
test "粘贴时读不到内容：剪贴板里有文字才请系统授权，授权后替换原来的选区" {
  let (tester, input) = touch_input("hello world")
  let app = tester.app()
  let window = tester.window()
  let has_text = Ref(true)
  let requests : Array[@ui.Entity[@ui.TextInput]] = []
  app.set_clipboard(() => None, _ => (), has_text=() => has_text.val)
  app.set_paste_request((_, target) => requests.push(target))
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  assert_true(window.perform_edit_action(Paste))
  assert_eq(input.read(app).text(), "hello world")
  assert_eq(requests.length(), 1)
  requests[0].update(app, (target, cx) => target.paste_text("授权的", cx))
  assert_eq(input.read(app).text(), "hello 授权的")
  // 剪贴板是空的：菜单里没有粘贴，快捷键也不弹授权
  has_text.val = false
  tester.touch_long_press_at({ x: 30.0, y: 17.0, })
  assert_false(window.edit_action_enabled(Paste))
  tester.press("cmd-v")
  tester.press("ctrl-v")
  assert_eq(requests.length(), 1)
}

///|
struct InputAndText {
  input : @ui.Entity[@ui.TextInput]
  mut covered : Bool
}

///|
impl @ui.Render for InputAndText with fn render(self, _window, _cx) {
  let root = @ui.div()
    .size_full()
    .child(self.input)
    .child(
      @ui.div()
      .absolute()
      .top(150.0)
      .left(0.0)
      .child(@ui.text("static words").selectable(id="words")),
    )
  if self.covered {
    root.child(
      @ui.div().id("cover").absolute().top(0.0).left(0.0).size(300.0).occlude(),
    )
    |> ignore
  }
  root.into_any()
}

///|
test "点是不是在正在输入的框上：内边距、手柄和菜单算，静态文字和它的手柄、被挡住的不算" {
  let tester = @testing.Tester::new(input=Touch, width=300.0, height=300.0)
  let app = tester.app()
  let window = tester.window()
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  input.update(app, (t, cx) => t.set_text("hello world", cx))
  let form = app.new_entity(_ => InputAndText::{ input, covered: false, })
  window.set_root(form)
  tester.pump()
  let on_text : @ui.Point = { x: 40.0, y: 17.0, }
  // 左上角是边框和内边距
  let on_edge : @ui.Point = { x: 2.0, y: 2.0, }
  let on_static : @ui.Point = { x: 20.0, y: 158.0, }
  // 没有获得焦点
  assert_false(window.text_input_contains(on_text))
  input.read(app).focus_handle().focus(window)
  tester.pump()
  assert_true(window.text_input_contains(on_text))
  assert_true(window.text_input_contains(on_edge))
  assert_false(window.text_input_contains(on_static))
  assert_false(window.text_input_contains({ x: 150.0, y: 250.0, }))
  // 输入框的手柄和菜单伸到框外，也算
  tester.touch_long_press_at({ x: 130.0, y: 17.0, })
  let knob = window.selection_handles()[1].knob
  assert_true(window.text_input_contains(knob))
  let menu = window.edit_menu_buttons()[0].1
  let on_menu : @ui.Point = {
    x: menu.x + menu.width / 2.0,
    y: menu.y + menu.height / 2.0,
  }
  assert_true(window.text_input_contains(on_menu))
  // 静态文字的手柄不算
  window.end_touch_selection()
  tester.pump()
  tester.touch_long_press_at(on_static)
  assert_true(window.touch_selection_active())
  assert_false(window.text_input_contains(window.selection_handles()[1].knob))
  window.end_touch_selection()
  // 被挡住
  input.read(app).focus_handle().focus(window)
  form.update(app, (f, cx) => {
    f.covered = true
    cx.notify()
  })
  tester.pump()
  assert_false(window.text_input_contains(on_text))
}

///|
/// 从上到下每 30 高一行：按钮、静态文字、只能聚焦的块、只拦截按下的块、滑块一样的块，
/// 最后一行是盖着遮罩的按钮。
struct TouchTargets {
  focus : @ui.FocusHandle
}

///|
impl @ui.Render for TouchTargets with fn render(self, _window, _cx) {
  let row = () => @ui.div().w(300.0).h(30.0)
  @ui.div()
  .size_full()
  .child(row().id("button").on_click((_, _, _) => ()).child("button"))
  .child(row().child(@ui.text("static").selectable(id="static")))
  .child(row().track_focus(self.focus))
  .child(row().on_mouse_down(Left, (_, window, _) => window.stop_propagation()))
  .child(row().cursor_pointer().on_mouse_down(Left, (_, _, _) => ()))
  .child(
    row()
    .id("covered")
    .on_click((_, _, _) => ())
    .child(row().absolute().top(0.0).left(0.0).occlude()),
  )
  .into_any()
}

///|
test "点是不是在能点的元素上：声明点击的和指定了指针的按下处理算，其余不算" {
  let tester = @testing.Tester::new(input=Touch, width=300.0, height=300.0)
  let window = tester.window()
  let focus = tester.app().focus_handle()
  window.set_root(tester.app().new_entity(_ => TouchTargets::{ focus, }))
  tester.pump()
  let found = []
  for i in 0..<7 {
    let y = Float::from_int(i) * 30.0 + 15.0
    found.push(window.clickable_contains({ x: 20.0, y, }))
  }
  assert_eq(found, [true, false, false, false, true, false, false])
}
