///|
test "键盘移动：横排用左右方向键，右到左时相反；竖排用上下方向键；Home End 到两头；带修饰键、别的键没有" {
  let step = (axis : @ui.Axis, rtl : Bool, text : String) => {
    tab_step(axis, rtl, @ui.Keystroke::parse(text))
  }
  assert_true(step(Horizontal, false, "right") is Some(Next))
  assert_true(step(Horizontal, false, "left") is Some(Previous))
  assert_true(step(Horizontal, true, "left") is Some(Next))
  assert_true(step(Horizontal, true, "right") is Some(Previous))
  // 横排不理会上下，竖排不理会左右
  assert_true(step(Horizontal, false, "down") is None)
  assert_true(step(Vertical, false, "right") is None)
  assert_true(step(Vertical, false, "down") is Some(Next))
  assert_true(step(Vertical, false, "up") is Some(Previous))
  // 竖排不受右到左影响
  assert_true(step(Vertical, true, "down") is Some(Next))
  for axis in [@ui.Axis::Horizontal, Vertical] {
    assert_true(step(axis, false, "home") is Some(First))
    assert_true(step(axis, false, "end") is Some(Last))
    assert_true(step(axis, false, "ctrl-home") is None)
    assert_true(step(axis, false, "shift-right") is None)
    assert_true(step(axis, false, "a") is None)
  }
}

///|
test "移到哪个标签：跳过禁用的，到头绕回，没有没禁用的标签就不动" {
  // 0 1 2 3，第 2 个禁用
  let disabled = [false, false, true, false]
  assert_eq(tab_target(disabled, 1, Next), Some(3))
  assert_eq(tab_target(disabled, 3, Next), Some(0))
  assert_eq(tab_target(disabled, 0, Previous), Some(3))
  assert_eq(tab_target(disabled, 3, Previous), Some(1))
  assert_eq(tab_target(disabled, 1, First), Some(0))
  assert_eq(tab_target(disabled, 1, Last), Some(3))
  assert_eq(tab_target([true, true], 0, Next), None)
  assert_eq(tab_target([], 0, Next), None)
}

///|
test "Tab 停靠点：有焦点的标签，没有就是选中的，选中的禁用或没有选中就是第一个没禁用的" {
  let disabled = [true, false, false, true]
  assert_eq(tab_stop_index(disabled, Some(2), 1), Some(2))
  assert_eq(tab_stop_index(disabled, None, 2), Some(2))
  // 选中的禁用：第一个没禁用的
  assert_eq(tab_stop_index(disabled, None, 3), Some(1))
  assert_eq(tab_stop_index(disabled, None, -1), Some(1))
  assert_eq(tab_stop_index(disabled, None, 9), Some(1))
  assert_eq(tab_stop_index([true, true], None, 0), None)
}

///|
test "露出标签：只动到刚好需要，最后一个标签滚到末端；右到左时前后邻居的物理位置互换" {
  let scroll = TabScroll::new()
  scroll.items.append([
    @scene.Bounds::new(0.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(60.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(120.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(180.0, 0.0, 60.0, 32.0),
  ])
  scroll.viewport = @scene.Bounds::new(0.0, 0.0, 100.0, 32.0)
  // 内容 240 宽、可视 100 宽，最多滚 140
  let reveal = (index : Int32, offset : Float, rtl : Bool) => {
    scroll.offset_revealing(index, 32.0, rtl, offset~, max=140.0)
  }
  // 第一个标签：已经看得见
  assert_eq(reveal(0, 0.0, false), Some(0.0))
  // 第二个：它在 60 到 120，邻居 2 露出 32，所以右边要到 152
  assert_eq(reveal(1, 0.0, false), Some(52.0))
  // 最后一个：到末端
  assert_eq(reveal(3, 0.0, false), Some(140.0))
  // 从右往左滚回：偏移 140 时点第二个，左边的邻居露出 32，滚回 28
  assert_eq(reveal(1, 140.0, false), Some(28.0))
  // 右到左：标签从右往左排，标签 0 在最右（180 到 240）。点标签 1（120 到 180）时，
  // 它物理上右边的邻居是标签 0，露出 32
  let rtl = TabScroll::new()
  rtl.items.append([
    @scene.Bounds::new(180.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(120.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(60.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(0.0, 0.0, 60.0, 32.0),
  ])
  rtl.viewport = @scene.Bounds::new(0.0, 0.0, 100.0, 32.0)
  assert_eq(
    rtl.offset_revealing(1, 32.0, true, offset=0.0, max=140.0),
    Some(112.0),
  )
  // 没有这个标签
  assert_eq(reveal(9, 0.0, false), None)
}

///|
test "滑动指示器的目标：按标签的位置算，切换一个还在的标签才让 epoch 加一" {
  let scroll = TabScroll::new()
  scroll.items.append([
    @scene.Bounds::new(10.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(70.0, 0.0, 80.0, 32.0),
    @scene.Bounds::new(150.0, 0.0, 60.0, 32.0),
  ])
  scroll.viewport = @scene.Bounds::new(10.0, 0.0, 200.0, 32.0)
  let state = TabBarState::new(0)
  state.update_indicator_target(0, scroll)
  assert_eq((state.to_left, state.to_width, state.epoch), (0.0, 60.0, 0))
  state.update_indicator_target(1, scroll)
  assert_eq((state.to_left, state.to_width, state.epoch), (60.0, 80.0, 1))
  state.update_indicator_target(2, scroll)
  assert_eq((state.to_left, state.to_width, state.epoch), (140.0, 60.0, 2))
  // 选中的标签量出的位置变了（标签变宽），跟着变，epoch 不变
  scroll.items[2] = @scene.Bounds::new(150.0, 0.0, 70.0, 32.0)
  state.update_indicator_target(2, scroll)
  assert_eq((state.to_left, state.to_width, state.epoch), (140.0, 70.0, 2))
  // 之前选中的标签已经没有了（关掉了）：目标换了，epoch 不变
  let closed = TabBarState::new(7)
  closed.update_indicator_target(1, scroll)
  assert_eq((closed.to_left, closed.to_width, closed.epoch), (60.0, 80.0, 0))
  // 位置从可视区域的左边量起，和哪个标签在最左边无关：右到左时第 0 个标签在
  // 最右边，标签条两端留着空（20）
  let rtl_scroll = TabScroll::new()
  rtl_scroll.items.append([
    @scene.Bounds::new(150.0, 0.0, 60.0, 32.0),
    @scene.Bounds::new(70.0, 0.0, 80.0, 32.0),
    @scene.Bounds::new(30.0, 0.0, 40.0, 32.0),
  ])
  rtl_scroll.viewport = @scene.Bounds::new(10.0, 0.0, 220.0, 32.0)
  let rtl_state = TabBarState::new(0)
  rtl_state.update_indicator_target(0, rtl_scroll)
  assert_eq((rtl_state.to_left, rtl_state.to_width), (140.0, 60.0))
  rtl_state.update_indicator_target(1, rtl_scroll)
  assert_eq((rtl_state.to_left, rtl_state.to_width), (60.0, 80.0))
  rtl_state.update_indicator_target(2, rtl_scroll)
  assert_eq((rtl_state.to_left, rtl_state.to_width), (20.0, 40.0))
  // 标签栏还没有宽度：量不出位置，只记下选中项
  let blank = TabScroll::new()
  blank.items.push(@scene.Bounds::new(0.0, 0.0, 0.0, 0.0))
  let fresh = TabBarState::new(0)
  fresh.update_indicator_target(0, blank)
  assert_eq(fresh.to_width, 0.0)
}

///|
test "标签菜单的项：完整的文字、没有文字的标签用图标、两样都没有的显示“未命名”；选中的打勾，禁用的灰掉，有处理的才有点击回调；菜单可滚动" {
  kit_run(t => {
    let window = t.window()
    let app = t.app()
    let handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit = (_, _, _) => {
      ()
    }
    app.set_locale(@i18n.Locale::of("zh"))
    let long = "一个特别特别特别长的标签的完整文字，不能被截断"
    let metas : Array[TabMenuMeta] = [
      (Some(long), None, false, Some(handler)),
      (Some("Two"), None, true, None),
      (None, Some(Eye), false, Some(handler)),
      (None, None, false, None),
    ]
    let menu = PopupMenu::build(window, app, tab_menu_builder(metas, 0))
    let view = t.read(menu)
    assert_eq(view.menu_items.length(), 4)
    assert_true(view.scrollable)
    // 完整的文字
    assert_true(view.menu_items[0].kind is Item(text, false) && text == long)
    assert_true(view.menu_items[1].kind is Item("Two", false))
    assert_true(view.menu_items[2].kind is Element(_))
    assert_true(view.menu_items[3].kind is Item("未命名", false))
    // 选中的打勾（第 0 个），禁用的灰掉（第 1 个）
    assert_eq(view.menu_items.map(item => item.checked), [
      true, false, false, false,
    ])
    assert_eq(view.menu_items.map(item => item.disabled), [
      false, true, false, false,
    ])
    assert_eq(view.menu_items.map(item => item.handler is Some(_)), [
      true, false, true, false,
    ])
    // 选中项换了，勾也跟着换
    let other = PopupMenu::build(window, app, tab_menu_builder(metas, 2))
    assert_eq(t.read(other).menu_items.map(item => item.checked), [
      false, false, true, false,
    ])
  })
}
