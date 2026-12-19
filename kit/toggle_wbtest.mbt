// 切换按钮、切换按钮组、分体按钮的构造器白盒测试，移植自 gpui-kit 的
// `test_toggle_builder`、`test_toggle_group_builder`、`test_dropdown_button_builder`。

///|
test "切换按钮：构造器设的状态" {
  let toggle = Toggle::new("complex-toggle")
    .label("Enable Feature")
    .icon(Check)
    .checked(true)
    .outline()
    .large()
    .disabled(false)
    .on_click((_, _, _) => ())
  // 文字加图标
  assert_eq(toggle.children.length(), 2)
  assert_true(toggle.checked)
  assert_eq(toggle.variant, Outline)
  assert_eq(toggle.size, Large)
  assert_false(toggle.disabled)
  assert_true(toggle.on_click is Some(_))
}

///|
test "切换按钮组：构造器设的状态" {
  let group = ToggleGroup::new("complex-group")
    .child(Toggle::new("toggle1").label("Option 1"))
    .child(Toggle::new("toggle2").label("Option 2").checked(true))
    .child(Toggle::new("toggle3").label("Option 3"))
    .outline()
    .large()
    .segmented()
    .single()
    .disabled(false)
    .on_click((_, _, _) => ())
  assert_eq(group.items.length(), 3)
  assert_eq(group.variant, Outline)
  assert_eq(group.size, Large)
  assert_true(group.segmented)
  assert_true(group.single)
  assert_false(group.disabled)
  assert_true(group.on_click is Some(_))
}

///|
test "分体按钮：构造器设的状态" {
  let button = Button::new("inner").label("Action")
  let dropdown = DropdownButton::new("complex-dropdown")
    .button(button)
    .primary()
    .outline()
    .large()
    .disabled(false)
    .selected(false)
    .dropdown_menu_with_anchor(BottomLeft, (menu, _, _) => menu)
  assert_eq(dropdown.variant, Some(Primary))
  assert_true(dropdown.outline)
  assert_eq(dropdown.size, Some(Large))
  assert_false(dropdown.disabled)
  assert_false(dropdown.selected)
  assert_eq(dropdown.anchor, @ui.Anchor::BottomLeft)
  assert_true(dropdown.menu is Some(_))
  assert_true(dropdown.button is Some(_))
}

///|
test "按钮组：layout 和变体、尺寸的简写" {
  let group = ButtonGroup::new("g").layout(Vertical).primary().xsmall()
  assert_true(group.vertical)
  assert_eq(group.variant, Some(Primary))
  assert_eq(group.size, Some(XSmall))
  let horizontal = ButtonGroup::new("h").layout(Horizontal)
  assert_false(horizontal.vertical)
}

///|
test "单选组：竖排、横排的构造器；on_click 和 on_change 共用一个回调" {
  let vertical = RadioGroup::vertical("v")
  let horizontal = RadioGroup::horizontal("h")
  assert_eq(vertical.layout, Vertical)
  assert_eq(horizontal.layout, Horizontal)
  let calls = Ref(0)
  let group = RadioGroup::new("g")
    .on_change((_, _, _) => calls.val += 10)
    .on_click((_, _, _) => calls.val += 1)
  guard group.on_change is Some(handler) else { fail("没有回调") }
  // 后设的盖掉先设的
  kit_run(t => handler(0, t.window(), t.app()))
  assert_eq(calls.val, 1)
}
