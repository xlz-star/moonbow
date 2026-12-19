// 菜单的白盒测试：菜单项构造方法“只对哪几种项有效”的约定（移植自 gpui-kit 的
// `PopupMenuItem` 文档和测试）、危险项的颜色、能不能选中的判断、选中项的高亮色。

///|
let menu_wb_action : @ui.Action = @ui.action("menu_wbtest::Do")

///|
test "危险项的文字和图标：可用时用危险色，禁用时退回灰色，不是危险项时没有（移植自 gpui-kit）" {
  let theme = Theme::global()
  assert_eq(danger_text_color(false, false), None)
  assert_eq(danger_text_color(false, true), None)
  assert_eq(danger_text_color(true, false), Some(theme.colors.danger))
  assert_eq(danger_text_color(true, true), Some(theme.colors.muted_foreground))
}

///|
test "选中项的高亮：危险项是 12% 的危险色加危险色文字，其余是强调色令牌加强调前景色" {
  let theme = Theme::global()
  let (danger_bg, danger_fg) = menu_highlight(true)
  assert_eq(danger_bg, Solid(theme.colors.danger.opacity(0.12)))
  assert_eq(danger_fg, theme.colors.danger)
  let (bg, fg) = menu_highlight(false)
  assert_eq(bg, theme.tokens.accent.background)
  assert_eq(fg, theme.colors.accent_foreground)
}

///|
test "菜单项：危险只对普通项有效，分隔线、小标题、自定义项、子菜单项忽略（移植自 gpui-kit）" {
  assert_true(PopupMenuItem::new("删除").danger().danger)
  assert_true(
    PopupMenuItem::link("文档", "https://example.com").danger().danger,
  )
  assert_false(PopupMenuItem::separator().danger().danger)
  assert_true(PopupMenuItem::separator().danger().kind is Separator)
  assert_false(PopupMenuItem::label("小标题").danger().danger)
  assert_false(PopupMenuItem::element((_, _) => @ui.div()).danger().danger)
}

///|
test "菜单项：图标、禁用对普通项、自定义项、子菜单项有效，对分隔线和小标题无效" {
  let sub = @ui.App::new().new_entity(cx => PopupMenu::new(cx.app()))
  for
    item in [
      PopupMenuItem::new("普通"),
      PopupMenuItem::element((_, _) => @ui.div()),
      PopupMenuItem::submenu("子菜单", sub),
    ] {
    let item = item.icon(Plus).disabled(true)
    assert_eq(item.icon, Some(Plus))
    assert_true(item.disabled)
  }
  for item in [PopupMenuItem::separator(), PopupMenuItem::label("小标题")] {
    let item = item.icon(Plus).disabled(true)
    assert_eq(item.icon, None)
    assert_false(item.disabled)
  }
}

///|
test "菜单项：动作、点击回调、勾选只对普通项和自定义项有效，子菜单项忽略" {
  let sub = @ui.App::new().new_entity(cx => PopupMenu::new(cx.app()))
  for
    item in [
      PopupMenuItem::new("普通"),
      PopupMenuItem::element((_, _) => @ui.div()),
    ] {
    let item = item
      .action(menu_wb_action)
      .checked(true)
      .on_click((_, _, _) => ())
    assert_eq(item.action, Some(menu_wb_action))
    assert_true(item.checked)
    assert_true(item.handler is Some(_))
  }
  let item = PopupMenuItem::submenu("子菜单", sub)
    .action(menu_wb_action)
    .checked(true)
    .on_click((_, _, _) => ())
  assert_eq(item.action, None)
  assert_false(item.checked)
  assert_true(item.handler is None)
}

///|
test "菜单项：能选中的只有没禁用的普通项、自定义项、子菜单项" {
  let sub = @ui.App::new().new_entity(cx => PopupMenu::new(cx.app()))
  assert_true(PopupMenuItem::new("普通").is_clickable())
  assert_false(PopupMenuItem::new("普通").disabled(true).is_clickable())
  assert_true(PopupMenuItem::element((_, _) => @ui.div()).is_clickable())
  assert_true(PopupMenuItem::submenu("子菜单", sub).is_clickable())
  assert_false(
    PopupMenuItem::submenu("子菜单", sub).disabled(true).is_clickable(),
  )
  assert_false(PopupMenuItem::separator().is_clickable())
  assert_false(PopupMenuItem::label("小标题").is_clickable())
}

///|
test "菜单项：左边的图标栏——有图标，或者勾选画在左边且这一项勾选了" {
  let checked = PopupMenuItem::new("勾选").checked(true)
  assert_true(checked.has_left_icon(Left))
  assert_false(checked.has_left_icon(Right))
  assert_true(PopupMenuItem::new("图标").icon(Plus).has_left_icon(Right))
  assert_false(PopupMenuItem::new("普通").has_left_icon(Left))
  assert_false(PopupMenuItem::separator().has_left_icon(Left))
  assert_false(PopupMenuItem::label("小标题").has_left_icon(Left))
}

///|
test "菜单项：链接是带打开回调的普通项" {
  let item = PopupMenuItem::link("文档", "https://example.com")
  assert_true(item.kind is Item("文档", true))
  assert_true(item.handler is Some(_))
  assert_true(PopupMenuItem::new("普通").kind is Item("普通", false))
}

///|
test "子菜单挂的角：贴着窗口右边放不下时在左边；菜单底部伸出窗口时往上对齐" {
  kit_run(width=400.0, height=300.0, t => {
    let window = t.window()
    let app = t.app()
    t.mount_element(() => @ui.div().into_any())
    let menu = PopupMenu::build(window, app, (menu, window, cx) => {
      menu.submenu("更多", window, cx, (sub, _, _) => {
        sub.menu("子项", menu_wb_action)
      })
    })
    let state = t.read(menu)
    // 选中子菜单项；菜单量出来的范围还没有，宽度按 0 算：放得下，开在右边
    state.selected_index = Some(0)
    state.update_submenu_anchor(window, app)
    assert_true(state.submenu_anchor is TopLeft)
    // 菜单量出来右边贴着窗口右边：放不下，开在左边
    let (width, height) = window.viewport_size()
    state.bounds = @scene.Bounds::new(width - 100.0, 10.0, 100.0, 40.0)
    state.update_submenu_anchor(window, app)
    assert_true(state.submenu_anchor is TopRight)
    // 同时底部伸出窗口：往上对齐
    state.bounds = @scene.Bounds::new(width - 100.0, height - 10.0, 100.0, 40.0)
    state.update_submenu_anchor(window, app)
    assert_true(state.submenu_anchor is BottomRight)
    // 回到窗口里面：右边、上对齐
    state.bounds = @scene.Bounds::new(0.0, 0.0, 100.0, 40.0)
    state.update_submenu_anchor(window, app)
    assert_true(state.submenu_anchor is TopLeft)
  })
}
