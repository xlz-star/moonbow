// 菜单的测试：弹出菜单、下拉菜单、右键菜单、菜单栏。都走真实的输入路径（鼠标
// 移动、按下、松开，按键），画在 400x300 的窗口里。gpui-kit 里 menu 目录的测试
// 移植成对应的行为测试。

///|
let menu_open : @ui.Action = @ui.action("menu_test::Open")

///|
let menu_copy : @ui.Action = @ui.action("menu_test::Copy")

///|
let menu_paste : @ui.Action = @ui.action("menu_test::Paste")

///|
let menu_delete : @ui.Action = @ui.action("menu_test::Delete")

///|
/// 第 `ix` 项的中心。
fn menu_center(
  menu : @ui.Entity[@kit.PopupMenu],
  app : @ui.App,
  ix : Int32,
) -> (Float, Float) {
  match menu.read(app).item_bounds(ix) {
    Some(b) => (b.x + b.width / 2.0, b.y + b.height / 2.0)
    None => abort("菜单还没画过第 \{ix} 项")
  }
}

///|
/// 鼠标移到第 `ix` 项上。
fn menu_hover_item(
  t : @testing.Tester,
  menu : @ui.Entity[@kit.PopupMenu],
  ix : Int32,
) -> Unit {
  let (x, y) = menu_center(menu, t.app(), ix)
  t.hover_at({ x, y, })
}

///|
/// 点第 `ix` 项（鼠标先移过去）。
fn menu_click_item(
  t : @testing.Tester,
  menu : @ui.Entity[@kit.PopupMenu],
  ix : Int32,
) -> Unit {
  let (x, y) = menu_center(menu, t.app(), ix)
  t.tap_at({ x, y, })
}

///|
/// 一个常用的菜单：0 甲、1 分隔线、2 乙（禁用）、3 丙、4 小标题、5 丁。
fn menu_sample(
  window : @ui.Window,
  log : Array[String],
) -> @ui.Entity[@kit.PopupMenu] {
  let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
    menu
    .menu("甲", menu_open)
    .separator()
    .menu_with_disabled("乙", menu_copy, true)
    .menu("丙", menu_paste)
    .label("小标题")
    .menu("丁", menu_delete)
  })
  menu.update(window.app(), (menu, _) => {
    menu.on_dismiss((_, _) => log.push("dismiss")) |> ignore
  })
  menu
}

///|
/// 只有菜单的窗口：菜单在左上角，祖先上登记了几个动作，记到 `log` 里。
fn menu_root(menu : @ui.Entity[@kit.PopupMenu], log : Array[String]) -> @ui.Div {
  @ui.div()
  .size_full()
  .on_action(menu_open, (_, _) => log.push("open"))
  .on_action(menu_copy, (_, _) => log.push("copy"))
  .on_action(menu_paste, (_, _) => log.push("paste"))
  .on_action(menu_delete, (_, _) => log.push("delete"))
  .flex()
  .flex_row()
  .items_start()
  .child(menu)
}

///|
/// 画出菜单、把焦点交给它。
fn menu_show(
  t : @testing.Tester,
  menu : @ui.Entity[@kit.PopupMenu],
  log : Array[String],
) -> Unit {
  t.read(menu).focus_handle().focus(t.window())
  t.mount_element(() => menu_root(menu, log).into_any())
}

///|
fn menu_selected(
  menu : @ui.Entity[@kit.PopupMenu],
  window : @ui.Window,
) -> Int32? {
  menu.read(window.app()).selected_index()
}

///|
test "菜单：方向键跳过分隔线、禁用项和小标题，到头绕回" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    assert_eq(menu_selected(menu, window), None)
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(0))
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(3))
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(5))
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(0))
    t.press("up")
    assert_eq(menu_selected(menu, window), Some(5))
    t.press("up")
    assert_eq(menu_selected(menu, window), Some(3))
    t.press("up")
    assert_eq(menu_selected(menu, window), Some(0))
  })
}

///|
test "菜单：什么都没选时按上，选中最后一项" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    t.press("up")
    assert_eq(menu_selected(menu, window), Some(5))
  })
}

///|
test "菜单：回车发出选中项的动作，动作从菜单的焦点路径冒泡到触发元素的祖先，然后关闭" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    t.press("down")
    t.press("down")
    t.press("enter")
    assert_eq(log, ["paste", "dismiss"])
    assert_eq(menu_selected(menu, window), None)
  })
}

///|
test "菜单：鼠标移到哪一项就选中哪一项，移出去取消选中；禁用项、分隔线、小标题不能点" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    menu_hover_item(t, menu, 3)
    assert_eq(menu_selected(menu, window), Some(3))
    menu_hover_item(t, menu, 5)
    assert_eq(menu_selected(menu, window), Some(5))
    // 移到菜单外面：选中的取消
    t.hover_at({ x: 390.0, y: 290.0, })
    assert_eq(menu_selected(menu, window), None)
    // 点禁用项、分隔线、小标题：什么也不发生，菜单不关
    menu_click_item(t, menu, 2)
    menu_click_item(t, menu, 1)
    menu_click_item(t, menu, 4)
    assert_eq(log, [])
    t.redraw()
    menu_click_item(t, menu, 0)
    assert_eq(log, ["open", "dismiss"])
  })
}

///|
test "菜单：选中项画强调色底色；键盘接着移动后，鼠标停着的那一项不再亮着" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    let accent = @kit.Theme::global().tokens.accent.background
    let lit = () => {
      window.scene().quads().iter().filter(q => q.background == accent).count()
    }
    assert_eq(lit(), 0)
    menu_hover_item(t, menu, 0)
    t.redraw()
    assert_eq(lit(), 1)
    t.press("down")
    t.redraw()
    assert_eq(menu_selected(menu, window), Some(3))
    assert_eq(lit(), 1)
    // 禁用项被鼠标悬停时选中状态移过去，但不亮
    menu_hover_item(t, menu, 2)
    t.redraw()
    assert_eq(menu_selected(menu, window), Some(2))
    assert_eq(lit(), 0)
  })
}

///|
test "菜单：危险项选中时画 12% 的危险色底，禁用的危险项不亮" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu
      .item(@kit.PopupMenuItem::new("删除").danger().action(menu_delete))
      .item(@kit.PopupMenuItem::new("清空").danger().disabled(true))
    })
    let log : Array[String] = []
    menu_show(t, menu, log)
    let danger = @kit.Theme::global().colors.danger.opacity(0.12)
    let lit = () => {
      window
      .scene()
      .quads()
      .iter()
      .filter(q => q.background == Solid(danger))
      .count()
    }
    t.press("down")
    t.redraw()
    assert_eq(lit(), 1)
    menu_hover_item(t, menu, 1)
    t.redraw()
    assert_eq(lit(), 0)
  })
}

///|
test "菜单：快捷键提示按动作反查按键绑定，菜单项带动作才有" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    app.bind_keys([@ui.KeyBinding::new("cmd-shift-v", menu_paste)])
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    let popup = menu.read(app)
    assert_eq(
      popup.shortcut_for(menu_paste, window, app),
      Some(@kit.Kbd::parse("cmd-shift-v").text()),
    )
    assert_eq(popup.shortcut_for(menu_delete, window, app), None)
  })
}

///|
test "菜单：快捷键提示在触发元素的按键上下文里解析，不带上下文的全局绑定也能找到" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    app.bind_keys([
      @ui.KeyBinding::new("cmd-c", menu_copy, context="MenuTestEditor"),
      @ui.KeyBinding::new("cmd-v", menu_paste),
    ])
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    let trigger = app.focus_handle()
    menu.update(app, (menu, _) => menu.trigger_focus(trigger) |> ignore)
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @ui.div()
        .key_context("MenuTestEditor")
        .on_action(menu_copy, (_, _) => ())
        .child(@ui.div().absolute().w(0.0).h(0.0).track_focus(trigger)),
      )
      .child(menu)
    }
    menu.read(app).focus_handle().focus(window)
    t.mount_element(() => root().into_any())
    t.redraw()
    let popup = menu.read(app)
    assert_eq(
      popup.shortcut_for(menu_copy, window, app),
      Some(@kit.Kbd::parse("cmd-c").text()),
    )
    assert_eq(
      popup.shortcut_for(menu_paste, window, app),
      Some(@kit.Kbd::parse("cmd-v").text()),
    )
  })
}

///|
/// 带子菜单的菜单：0 甲、1 更多（子菜单：0 子一、1 再深（子菜单：深一）、2 子二）、2 丁。
fn menu_nested(
  window : @ui.Window,
  log : Array[String],
) -> @ui.Entity[@kit.PopupMenu] {
  let menu = @kit.PopupMenu::build(window, window.app(), (menu, window, cx) => {
    menu
    .menu("甲", menu_open)
    .submenu("更多", window, cx, (sub, window, cx) => {
      sub
      .menu("子一", menu_copy)
      .submenu("再深", window, cx, (deep, _, _) => {
        deep.menu("深一", menu_delete)
      })
      .menu("子二", menu_paste)
    })
    .menu("丁", menu_delete)
  })
  menu.update(window.app(), (menu, _) => {
    menu.on_dismiss((_, _) => log.push("dismiss")) |> ignore
  })
  menu
}

///|
fn menu_close(a : Float, b : Float) -> Bool {
  (a - b).abs() < 0.6
}

///|
fn menu_sub(
  menu : @ui.Entity[@kit.PopupMenu],
  window : @ui.Window,
) -> @ui.Entity[@kit.PopupMenu] {
  menu.read(window.app()).active_submenu().unwrap()
}

///|
test "子菜单：鼠标移到子菜单项上打开，画在父菜单右边 4 像素，第一项和选中项对齐；移到别的项上收起" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu_show(t, menu, log)
    assert_true(menu.read(window.app()).active_submenu() is None)
    menu_hover_item(t, menu, 1)
    t.redraw()
    let sub = menu_sub(menu, window)
    let parent_bounds = menu.read(window.app()).bounds()
    let sub_bounds = sub.read(window.app()).bounds()
    assert_true(sub_bounds.width > 0.0)
    assert_true(menu_close(sub_bounds.x, parent_bounds.right() + 4.0))
    let parent_item = menu.read(window.app()).item_bounds(1).unwrap()
    let sub_item = sub.read(window.app()).item_bounds(0).unwrap()
    assert_true(menu_close(sub_item.y, parent_item.y))
    menu_hover_item(t, menu, 2)
    t.redraw()
    assert_true(menu.read(window.app()).active_submenu() is None)
    assert_eq(menu_selected(menu, window), Some(2))
  })
}

///|
test "子菜单：鼠标从父菜单项走进子菜单，子菜单保持打开；子菜单里的选中跟着鼠标" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu_show(t, menu, log)
    menu_hover_item(t, menu, 1)
    t.redraw()
    let sub = menu_sub(menu, window)
    menu_hover_item(t, sub, 2)
    t.redraw()
    assert_eq(menu_selected(menu, window), Some(1))
    assert_eq(menu_selected(sub, window), Some(2))
    assert_true(menu.read(window.app()).active_submenu() is Some(_))
  })
}

///|
test "子菜单：点子菜单里的项，发出动作，整条菜单链关闭；点子菜单里的空白处不关" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu_show(t, menu, log)
    menu_hover_item(t, menu, 1)
    t.redraw()
    let sub = menu_sub(menu, window)
    let b = sub.read(window.app()).bounds()
    // 子菜单的内边距：不是任何一项
    t.tap_at({ x: b.x + 1.0, y: b.y + 1.0, })
    assert_eq(log, [])
    t.redraw()
    menu_click_item(t, sub, 0)
    assert_eq(log, ["copy", "dismiss"])
    assert_eq(menu_selected(menu, window), None)
  })
}

///|
test "子菜单：点窗口里别处，整条菜单链关闭" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu_show(t, menu, log)
    menu_hover_item(t, menu, 1)
    t.redraw()
    t.tap_at({ x: 390.0, y: 290.0, })
    assert_eq(log, ["dismiss"])
    assert_eq(menu_selected(menu, window), None)
  })
}

///|
test "子菜单：右键打开并把焦点交给子菜单，选中它的第一项；左键回到父菜单；回车发出动作后整条链关闭" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu_show(t, menu, log)
    t.press("down")
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(1))
    t.press("right")
    t.redraw()
    let sub = menu_sub(menu, window)
    assert_true(sub.read(window.app()).focus_handle().is_focused(window))
    assert_eq(menu_selected(sub, window), Some(0))
    // 左键：焦点回到父菜单，子菜单的选中取消，父菜单仍选着“更多”
    t.press("left")
    t.redraw()
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
    assert_eq(menu_selected(sub, window), None)
    assert_eq(menu_selected(menu, window), Some(1))
    // 再右键，在子菜单里下移，再右键打开更深的一层，回车选中
    t.press("right")
    t.redraw()
    t.press("down")
    assert_eq(menu_selected(sub, window), Some(1))
    t.press("right")
    t.redraw()
    let deep = menu_sub(sub, window)
    assert_true(deep.read(window.app()).focus_handle().is_focused(window))
    t.press("enter")
    assert_eq(log, ["delete", "dismiss"])
  })
}

///|
test "子菜单：Esc 关闭整条菜单链" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu_show(t, menu, log)
    t.press("down")
    t.press("down")
    t.press("right")
    t.redraw()
    let sub = menu_sub(menu, window)
    t.press("escape")
    assert_eq(log, ["dismiss"])
    assert_eq(menu_selected(sub, window), None)
    assert_eq(menu_selected(menu, window), None)
  })
}

///|
test "子菜单：贴着窗口右边放不下时开在父菜单左边，同样隔 4 像素；放得下时开在右边" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu.read(window.app()).focus_handle().focus(window)
    let at_right = () => menu_root(menu, log).justify_end()
    t.mount_element(() => at_right().into_any())
    menu_hover_item(t, menu, 1)
    t.redraw()
    t.redraw()
    let parent_bounds = menu.read(window.app()).bounds()
    let sub_bounds = menu_sub(menu, window).read(window.app()).bounds()
    assert_true(parent_bounds.right() > 399.0)
    assert_true(menu_close(sub_bounds.right(), parent_bounds.x - 4.0))
    // 左边的子菜单：左键打开（进入子菜单），右键回到父菜单
    t.press("left")
    t.redraw()
    assert_true(
      menu_sub(menu, window)
      .read(window.app())
      .focus_handle()
      .is_focused(window),
    )
    t.press("right")
    t.redraw()
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
  })
}

///|
test "子菜单：禁用的子菜单项悬停时不打开，键盘也跳过它" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let sub = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu.menu("子一", menu_copy)
    })
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu
      .item(@kit.PopupMenuItem::submenu("更多", sub).disabled(true))
      .menu("丁", menu_delete)
    })
    menu_show(t, menu, log)
    menu_hover_item(t, menu, 0)
    t.redraw()
    assert_true(menu.read(window.app()).active_submenu() is None)
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(1))
  })
}

///|
test "菜单：点外面关闭；点菜单里不会关" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    let b = menu.read(window.app()).bounds()
    t.tap_at({ x: b.x + 1.0, y: b.y + 1.0, })
    assert_eq(log, [])
    t.tap_at({ x: 390.0, y: 290.0, })
    assert_eq(log, ["dismiss"])
  })
}

///|
test "菜单：Esc 关闭" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    t.press("down")
    t.press("escape")
    assert_eq(log, ["dismiss"])
    assert_eq(menu_selected(menu, window), None)
    // 打开之前没有焦点：关闭后也不留焦点在已经不在的菜单上
    assert_eq(window.focused_id(), None)
  })
}

///|
test "菜单：自定义内容的项点击时拿到原始的鼠标位置和修饰键（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let got : Array[@ui.ClickEvent] = []
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu.item(
        @kit.PopupMenuItem::element((_, _) => {
          @ui.div().w(100.0).h(20.0).child("自定义")
        }).on_click((event, _, _) => got.push(event)),
      )
    })
    let log : Array[String] = []
    menu_show(t, menu, log)
    let (x, y) = menu_center(menu, window.app(), 0)
    let shift : @ui.Modifiers = {
      control: false,
      alt: false,
      shift: true,
      platform: false,
    }
    t.tap_at({ x, y, }, modifiers=shift)
    assert_eq(got.length(), 1)
    assert_eq(got[0].position, pt(x, y))
    assert_true(got[0].modifiers.shift)
  })
}

///|
test "菜单：链接项选中后用给定的函数打开链接，然后关闭；没有回调时不发动作" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu.item(
        @kit.PopupMenuItem::link("文档", "https://example.com/docs", open=(
          url,
          _,
          _,
        ) => log.push("open " + url)),
      )
    })
    menu.update(window.app(), (menu, _) => {
      menu.on_dismiss((_, _) => log.push("dismiss")) |> ignore
    })
    menu_show(t, menu, log)
    menu_click_item(t, menu, 0)
    assert_eq(log, ["open https://example.com/docs", "dismiss"])
  })
}

///|
test "菜单：重新构造菜单项，菜单本身和焦点不变，选中取消" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = menu_sample(window, log)
    menu_show(t, menu, log)
    t.press("down")
    let handle = menu.read(window.app()).focus_handle()
    menu.update(window.app(), (menu, cx) => {
      menu.rebuild(window, cx, (menu, _, _) => menu.menu("新的", menu_open))
    })
    assert_eq(menu.read(window.app()).length(), 1)
    assert_eq(menu_selected(menu, window), None)
    assert_true(handle.is_focused(window))
    t.redraw()
    menu_click_item(t, menu, 0)
    assert_eq(log, ["open", "dismiss"])
  })
}

///|
test "菜单：分隔线不会出现在开头、连着出现，末尾的分隔线不画；没有可选项时按键没有效果" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu.separator().label("小标题").separator().separator()
    })
    assert_eq(menu.read(window.app()).length(), 2)
    assert_false(menu.read(window.app()).has_enabled_items())
    let log : Array[String] = []
    menu_show(t, menu, log)
    t.press("down")
    assert_eq(menu_selected(menu, window), None)
    t.press("up")
    assert_eq(menu_selected(menu, window), None)
  })
}

///|
test "菜单：可滚动的菜单有最大高度，滚轮滚动；键盘移到看不见的项时滚进视野" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      for i in 0..<20 {
        menu.menu("项\{i}", menu_open) |> ignore
      }
      menu.scrollable(true).max_h(100.0)
    })
    menu_show(t, menu, log)
    t.redraw()
    let b = menu.read(window.app()).bounds()
    assert_true(menu_close(b.height, 100.0))
    let (x, y) = menu_center(menu, window.app(), 0)
    t.scroll_at({ x, y, }, dy=40.0)
    t.redraw()
    assert_true(menu_close(menu.read(window.app()).scroll_offset(), 40.0))
    // 从头往下按：选中项总在可见范围里
    for _ in 0..<12 {
      t.press("down")
      t.redraw()
    }
    let selected = menu_selected(menu, window).unwrap()
    let item = menu.read(window.app()).item_bounds(selected).unwrap()
    let view = menu.read(window.app()).bounds()
    assert_true(item.y >= view.y - 0.5)
    assert_true(item.bottom() <= view.bottom() + 0.5)
  })
}

///|
test "菜单：可滚动的菜单打开时，勾选的项滚到最前（移植自 gpui-kit 的打开时滚到当前值）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      for i in 0..<20 {
        menu.menu_with_check("项\{i}", i == 12, menu_open) |> ignore
      }
      menu.scrollable(true).max_h(100.0)
    })
    menu_show(t, menu, log)
    for _ in 0..<4 {
      t.redraw()
    }
    let first = menu.read(window.app()).item_bounds(0).unwrap()
    let checked = menu.read(window.app()).item_bounds(12).unwrap()
    let view = menu.read(window.app()).bounds()
    // 勾选项在可见范围的最上面
    assert_true(menu_close(checked.y, view.y + 4.0))
    assert_true(first.bottom() <= view.y)
  })
}

///|
test "菜单：可滚动但装得下的菜单没有东西可滚（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu
      .scrollable(true)
      .menu("一", menu_open)
      .menu("二", menu_copy)
      .menu("三", menu_paste)
    })
    menu_show(t, menu, log)
    t.redraw()
    let (x, y) = menu_center(menu, window.app(), 0)
    t.scroll_at({ x, y, }, dy=40.0)
    t.redraw()
    assert_eq(menu.read(window.app()).scroll_offset(), 0.0)
  })
}

///|
test "菜单：应用菜单描述建出来的菜单：动作、分隔线、子菜单、勾选和禁用；项数多于 20 时可滚动" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, window, cx) => {
      menu.with_menu_items(
        [
          @kit.OwnedMenuItem::action("新建", menu_open),
          Separator,
          @kit.OwnedMenuItem::action("粘贴", menu_paste, disabled=true),
          @kit.OwnedMenuItem::action("置顶", menu_copy, checked=true),
          Submenu({
            name: "最近",
            items: [@kit.OwnedMenuItem::action("文件甲", menu_delete)],
          }),
        ],
        window,
        cx,
      )
    })
    assert_eq(menu.read(window.app()).length(), 5)
    menu_show(t, menu, log)
    t.press("down")
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(3))
    t.press("enter")
    assert_eq(log, ["copy"])
    // 项数多：自动可滚动
    let long = @kit.PopupMenu::build(window, window.app(), (menu, window, cx) => {
      menu.with_menu_items(
        Array::makei(25, i => @kit.OwnedMenuItem::action("项\{i}", menu_open)),
        window,
        cx,
      )
    })
    let log2 : Array[String] = []
    menu_show(t, long, log2)
    t.redraw()
    let (x, y) = menu_center(long, window.app(), 0)
    t.scroll_at({ x, y, }, dy=40.0)
    t.redraw()
    assert_true(long.read(window.app()).scroll_offset() > 0.0)
  })
}

///|
/// 范围是 `b` 的菜单这一帧有没有画出来：有没有一个底色是弹层色、范围和它一样的
/// 图元。关闭的菜单实体会被释放，不能再读，所以按打开时量到的范围来问。
fn menu_painted_at(window : @ui.Window, b : @scene.Bounds) -> Bool {
  let popover = @scene.Background::Solid(@kit.Theme::global().colors.popover)
  b.width > 0.0 &&
  window
  .scene()
  .quads()
  .iter()
  .any(q => {
    q.background == popover &&
    menu_close(q.bounds.x, b.x) &&
    menu_close(q.bounds.y, b.y) &&
    menu_close(q.bounds.width, b.width) &&
    menu_close(q.bounds.height, b.height)
  })
}

///|
/// 同 `menu_painted_at`，用菜单实体当前的范围（菜单还没关闭时用）。
fn menu_painted(window : @ui.Window, menu : @ui.Entity[@kit.PopupMenu]) -> Bool {
  menu_painted_at(window, menu.read(window.app()).bounds())
}

///|
/// 下拉菜单测试的根：按钮在 `left` 处，菜单构造时把菜单实体记进 `slot`。
fn menu_dropdown_root(
  slot : Ref[@ui.Entity[@kit.PopupMenu]?],
  builds : Ref[Int32],
  log : Array[String],
  left~ : Float = 0.0,
  anchor~ : @ui.Anchor = TopLeft,
) -> @ui.Div {
  // 触发元素放在横排的容器里，宽度按内容定（块级、竖排的容器里它会占满整行）
  @ui.div()
  .size_full()
  .flex()
  .flex_row()
  .items_start()
  .pl(left)
  .on_action(menu_open, (_, _) => log.push("open"))
  .on_action(menu_copy, (_, _) => log.push("copy"))
  .on_action(menu_paste, (_, _) => log.push("paste"))
  .child(
    @kit.Button::new("trigger")
    .label("编辑")
    .dropdown_menu_with_anchor(anchor, (menu, _, cx) => {
      builds.val += 1
      slot.val = Some(cx.entity())
      menu.menu("复制", menu_copy).menu("粘贴", menu_paste)
    })
    .on_open_change((open, _, _) => log.push("open=\{open}")),
  )
}

///|
test "下拉菜单：点按钮打开，菜单在按钮下方左对齐并拿到焦点；再点按钮关闭而不是又打开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let builds = Ref(0)
    let log : Array[String] = []
    let root = () => menu_dropdown_root(slot, builds, log)
    t.mount_element(() => root().into_any())
    assert_true(slot.val is None)
    t.tap_at({ x: 10.0, y: 16.0, })
    t.redraw()
    let menu = slot.val.unwrap()
    assert_eq(log, ["open=true"])
    assert_true(menu_painted(window, menu))
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
    let b = menu.read(window.app()).bounds()
    // 按钮贴着窗口左边：菜单和窗口边缘至少隔 8 像素
    assert_true(menu_close(b.x, 8.0))
    assert_true(menu_close(b.y, 32.0 + 4.0))
    t.tap_at({ x: 10.0, y: 16.0, })
    t.redraw()
    assert_eq(log, ["open=true", "open=false"])
    assert_false(menu_painted_at(window, b))
    assert_eq(builds.val, 1)
  })
}

///|
test "下拉菜单：选一项发出动作并关闭，焦点回到按钮；每次打开都重新构造菜单" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let builds = Ref(0)
    let log : Array[String] = []
    let root = () => menu_dropdown_root(slot, builds, log)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 10.0, y: 16.0, })
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    menu_click_item(t, slot.val.unwrap(), 1)
    t.redraw()
    assert_eq(log, ["open=true", "paste", "open=false"])
    assert_false(menu_painted_at(window, b))
    // 焦点回到按钮：按回车又能打开，菜单是新构造的
    t.press("enter")
    t.redraw()
    assert_eq(builds.val, 2)
    assert_true(menu_painted(window, slot.val.unwrap()))
  })
}

///|
test "下拉菜单：点菜单外面、按 Esc 关闭；Esc 后焦点回到按钮，回车、空格能再打开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let builds = Ref(0)
    let log : Array[String] = []
    let root = () => menu_dropdown_root(slot, builds, log)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 10.0, y: 16.0, })
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    t.tap_at({ x: 350.0, y: 250.0, })
    t.redraw()
    assert_false(menu_painted_at(window, b))
    // 键盘：Tab 聚焦按钮，回车打开
    t.press("tab")
    t.redraw()
    t.press("enter")
    t.redraw()
    assert_true(menu_painted(window, slot.val.unwrap()))
    t.press("down")
    t.press("escape")
    t.redraw()
    assert_false(menu_painted_at(window, b))
    t.press("space")
    t.redraw()
    assert_true(menu_painted(window, slot.val.unwrap()))
    assert_eq(log, [
      "open=true", "open=false", "open=true", "open=false", "open=true",
    ])
  })
}

///|
test "下拉菜单：键盘选一项，动作冒泡到按钮的祖先" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let slot = Ref(None)
    let builds = Ref(0)
    let log : Array[String] = []
    let root = () => menu_dropdown_root(slot, builds, log)
    t.mount_element(() => root().into_any())
    t.press("tab")
    t.redraw()
    t.press("enter")
    t.redraw()
    t.press("down")
    t.press("enter")
    assert_eq(log, ["open=true", "copy", "open=false"])
  })
}

///|
test "下拉菜单：锚角决定菜单在按钮的哪一侧：右对齐时菜单往左伸，在上方的锚角画在按钮上方" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let builds = Ref(0)
    let log : Array[String] = []
    let right = () => {
      menu_dropdown_root(slot, builds, log, left=200.0, anchor=TopRight)
    }
    t.mount_element(() => right().into_any())
    t.tap_at({ x: 210.0, y: 16.0, })
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    assert_true(b.x < 200.0)
    assert_true(menu_close(b.y, 36.0))
    t.tap_at({ x: 350.0, y: 250.0, })
    // 按钮在窗口底部：BottomLeft 画在按钮上方
    let slot2 = Ref(None)
    let log2 : Array[String] = []
    let above = () => {
      @ui.div()
      .size_full()
      .flex()
      .flex_col()
      .justify_end()
      .child(
        @kit.Button::new("trigger")
        .label("编辑")
        .dropdown_menu_with_anchor(BottomLeft, (menu, _, cx) => {
          slot2.val = Some(cx.entity())
          menu.menu("复制", menu_copy)
        }),
      )
    }
    t.mount_element(() => above().into_any())
    t.tap_at({ x: 10.0, y: 284.0, })
    t.redraw()
    let ab = slot2.val.unwrap().read(window.app()).bounds()
    assert_true(ab.bottom() < 300.0 - 32.0)
    assert_true(log2.is_empty())
  })
}

///|
test "下拉菜单：快捷键提示在菜单打开的这一帧就按触发元素的按键上下文解析" {
  let measure = (bound : Bool) => {
    kit_eval(width=400.0, height=300.0, motion=true, t => {
      let window = t.window()
      let app = window.app()
      if bound {
        app.bind_keys([
          @ui.KeyBinding::new(
            "cmd-shift-c",
            menu_copy,
            context="MenuTestEditor",
          ),
        ])
      }
      let slot = Ref(None)
      let builds = Ref(0)
      let log : Array[String] = []
      let root = () => {
        @ui.div()
        .size_full()
        .key_context("MenuTestEditor")
        .on_action(menu_copy, (_, _) => ())
        .child(menu_dropdown_root(slot, builds, log))
      }
      t.mount_element(() => root().into_any())
      t.tap_at({ x: 10.0, y: 16.0, })
      // 按下之后只画了这一帧
      t.redraw()
      window.scene().sprites().length()
    })
  }
  // 有绑定时多画出快捷键的字形
  assert_true(measure(true) > measure(false))
}

///|
/// 右键菜单测试的根：整个窗口是触发元素，菜单构造时把实体记进 `slot`。
fn menu_context_root(
  slot : Ref[@ui.Entity[@kit.PopupMenu]?],
  log : Array[String],
  content : @ui.FocusHandle,
  occlude~ : Bool = false,
  fit~ : @ui.FitMode = SwitchAnchor,
) -> @ui.Div {
  @ui.div()
  .size_full()
  .on_action(menu_copy, (_, _) => log.push("copy"))
  .on_action(menu_paste, (_, _) => log.push("paste"))
  .child(@ui.div().id("content").h(40.0).track_focus(content))
  .child(
    @kit.context_menu(@ui.div().id("area").h(260.0), "ctx", (menu, _, cx) => {
      slot.val = Some(cx.entity())
      menu.menu("复制", menu_copy).menu("粘贴", menu_paste)
    })
    .occlude(occlude)
    .fit(fit),
  )
}

///|
test "右键菜单：右键在鼠标位置打开，菜单左上角贴着鼠标，拿到焦点" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    let root = () => menu_context_root(slot, log, content)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 100.0, y: 80.0, }, button=Right)
    t.redraw()
    let menu = slot.val.unwrap()
    let b = menu.read(window.app()).bounds()
    assert_true(menu_close(b.x, 100.0))
    assert_true(menu_close(b.y, 80.0))
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
  })
}

///|
test "右键菜单：靠近窗口右下角时翻到鼠标的左上方，整个菜单留在窗口里" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    let root = () => menu_context_root(slot, log, content)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 390.0, y: 290.0, }, button=Right)
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    // 菜单的右下角贴着鼠标
    assert_true(menu_close(b.right(), 390.0))
    assert_true(menu_close(b.bottom(), 290.0))
    assert_true(b.x >= 8.0 && b.y >= 8.0)
  })
}

///|
test "右键菜单：`Snap` 时平移进窗口，和 gpui-kit 一样压在鼠标上，离窗口边缘 8 像素" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    let root = () => menu_context_root(slot, log, content, fit=Snap)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 390.0, y: 290.0, }, button=Right)
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    assert_true(menu_close(b.right(), 400.0 - 8.0))
    assert_true(menu_close(b.bottom(), 300.0 - 8.0))
  })
}

///|
test "右键菜单：选一项发出动作，动作到得了触发元素的祖先；关闭后焦点回到打开前的位置" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    content.focus(window)
    let root = () => menu_context_root(slot, log, content)
    t.mount_element(() => root().into_any())
    assert_true(content.is_focused(window))
    t.tap_at({ x: 100.0, y: 80.0, }, button=Right)
    // 菜单在它画出第一帧之前就拿到了焦点
    assert_false(content.is_focused(window))
    t.redraw()
    t.press("down")
    t.press("down")
    t.press("enter")
    assert_eq(log, ["paste"])
    assert_true(content.is_focused(window))
  })
}

///|
test "右键菜单：Esc、点外面都能关闭，关闭后焦点回到原处；再右键又能在新位置打开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    content.focus(window)
    let root = () => menu_context_root(slot, log, content)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 100.0, y: 80.0, }, button=Right)
    t.redraw()
    let first = slot.val.unwrap().read(window.app()).bounds()
    t.press("escape")
    t.redraw()
    assert_false(menu_painted_at(window, first))
    assert_true(content.is_focused(window))
    t.tap_at({ x: 200.0, y: 120.0, }, button=Right)
    t.redraw()
    let second = slot.val.unwrap().read(window.app()).bounds()
    assert_true(menu_close(second.x, 200.0))
    // 点窗口里别处：关闭
    t.tap_at({ x: 20.0, y: 150.0, })
    t.redraw()
    assert_false(menu_painted_at(window, second))
    assert_true(content.is_focused(window))
  })
}

///|
test "右键菜单：菜单开着时在别处再点右键，旧菜单关掉，新菜单在新位置打开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    content.focus(window)
    let root = () => menu_context_root(slot, log, content)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 100.0, y: 80.0, }, button=Right)
    t.redraw()
    let first = slot.val.unwrap().read(window.app()).bounds()
    t.tap_at({ x: 250.0, y: 150.0, }, button=Right)
    t.redraw()
    let second = slot.val.unwrap().read(window.app()).bounds()
    assert_false(menu_painted_at(window, first))
    assert_true(menu_close(second.x, 250.0))
    t.press("escape")
    assert_true(content.is_focused(window))
  })
}

///|
test "右键菜单：构造出来的菜单是空的，不打开也不抢焦点，右键落到外层的右键菜单上" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let content = window.app().focus_handle()
    content.focus(window)
    let outer_slot : Ref[@ui.Entity[@kit.PopupMenu]?] = Ref(None)
    let root = () => {
      @ui.div()
      .size_full()
      .child(@ui.div().id("content").h(40.0).track_focus(content))
      .child(
        @kit.context_menu(
          @ui.div()
          .id("outer")
          .h(200.0)
          .child(
            @kit.context_menu(@ui.div().id("inner").size_full(), "inner-ctx", (
              menu,
              _,
              _,
            ) => menu),
          ),
          "outer-ctx",
          (menu, _, cx) => {
            outer_slot.val = Some(cx.entity())
            menu.menu("外层", menu_copy)
          },
        ),
      )
    }
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 100.0, y: 80.0, }, button=Right)
    t.redraw()
    assert_true(outer_slot.val is Some(_))
    assert_true(menu_painted(window, outer_slot.val.unwrap()))
    // 只有空菜单的右键菜单：什么也不发生，焦点不动
    kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
      let window2 = t.window()
      let content2 = window2.app().focus_handle()
      content2.focus(window2)
      t.mount_element(() => {
        @ui.div()
        .size_full()
        .child(@ui.div().id("content").h(40.0).track_focus(content2))
        .child(
          @kit.context_menu(@ui.div().id("tab").h(60.0), "empty", (menu, _, _) =>
            menu),
        )
        .into_any()
      })
      t.tap_at({ x: 50.0, y: 70.0, }, button=Right)
      t.redraw()
      assert_true(content2.is_focused(window2))
    })
  })
}

///|
test "右键菜单：焦点在触发元素里时按 Shift+F10，菜单在触发元素左下角打开，选一项发出动作（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let log : Array[String] = []
    let field = window.app().focus_handle()
    field.focus(window)
    let root = () => {
      @ui.div()
      .size_full()
      .on_action(menu_copy, (_, _) => log.push("copy"))
      .on_action(menu_paste, (_, _) => log.push("paste"))
      .child(
        @kit.context_menu(
          @ui.div()
          .id("tab")
          .w(100.0)
          .h(30.0)
          .child(@ui.div().id("field").size_full().track_focus(field)),
          "ctx",
          (menu, _, cx) => {
            slot.val = Some(cx.entity())
            menu.menu("复制", menu_copy).menu("粘贴", menu_paste)
          },
        ),
      )
    }
    t.mount_element(() => root().into_any())
    t.press("shift-f10")
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    assert_true(menu_close(b.x, 8.0))
    assert_true(menu_close(b.y, 29.0))
    t.press("down")
    t.press("enter")
    assert_eq(log, ["copy"])
    assert_true(field.is_focused(window))
  })
}

///|
/// 触发元素下面有一个会记下鼠标按下的区域，用来看关闭菜单的那一下点击到没到它。
fn menu_click_below(t : @testing.Tester, occlude : Bool) -> Bool {
  let clicked = Ref(false)
  let slot = Ref(None)
  let log : Array[String] = []
  let content = t.app().focus_handle()
  let root = () => {
    @ui.div()
    .size_full()
    .child(
      @kit.context_menu(@ui.div().id("trigger").h(30.0), "ctx", (menu, _, cx) => {
        slot.val = Some(cx.entity())
        menu.menu("复制", menu_copy)
      }).occlude(occlude),
    )
    .child(
      @ui.div()
      .id("below")
      .h(100.0)
      .on_mouse_down(Left, (_, _, _) => clicked.val = true),
    )
  }
  ignore(log)
  ignore(content)
  t.mount_element(() => root().into_any())
  t.tap_at({ x: 50.0, y: 15.0, }, button=Right)
  t.redraw()
  t.tap_at({ x: 300.0, y: 100.0, })
  clicked.val
}

///|
test "右键菜单：`occlude` 时关闭菜单的那一下点击不会落到下面的界面；不挡时会（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    assert_false(menu_click_below(t, true))
  })
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    assert_true(menu_click_below(t, false))
  })
}

///|
test "右键菜单：快捷键提示在菜单打开的这一帧就按触发元素的按键上下文解析（移植自 gpui-kit）" {
  let measure = (bound : Bool) => {
    kit_eval(width=400.0, height=300.0, motion=true, t => {
      let window = t.window()
      let app = window.app()
      if bound {
        app.bind_keys([
          @ui.KeyBinding::new(
            "cmd-shift-c",
            menu_copy,
            context="MenuTestEditor",
          ),
        ])
      }
      let slot = Ref(None)
      let log : Array[String] = []
      let content = app.focus_handle()
      let root = () => {
        @ui.div()
        .size_full()
        .key_context("MenuTestEditor")
        .child(menu_context_root(slot, log, content))
      }
      t.mount_element(() => root().into_any())
      t.tap_at({ x: 100.0, y: 80.0, }, button=Right)
      t.redraw()
      window.scene().sprites().length()
    })
  }
  assert_true(measure(true) > measure(false))
}

///|
/// 菜单栏测试的根：编辑区（有焦点句柄）加一个 30 高的菜单栏。
fn menu_bar_root(
  bar : @ui.Entity[@kit.AppMenuBar],
  editor : @ui.FocusHandle,
  log : Array[String],
) -> @ui.Div {
  @ui.div()
  .size_full()
  .on_action(menu_open, (_, _) => log.push("open"))
  .on_action(menu_copy, (_, _) => log.push("copy"))
  .on_action(menu_paste, (_, _) => log.push("paste"))
  .on_action(menu_delete, (_, _) => log.push("delete"))
  .child(@ui.div().id("bar").h(30.0).child(bar))
  .child(@ui.div().id("editor").h(100.0).track_focus(editor))
}

///|
fn menu_bar_menus() -> Array[@kit.OwnedMenu] {
  [
    {
      name: "文件",
      items: [
        @kit.OwnedMenuItem::action("新建", menu_open),
        Separator,
        Submenu({
          name: "最近",
          items: [@kit.OwnedMenuItem::action("文件甲", menu_paste)],
        }),
        @kit.OwnedMenuItem::action("退出", menu_delete),
      ],
    },
    {
      name: "编辑",
      items: [
        @kit.OwnedMenuItem::action("复制", menu_copy),
        @kit.OwnedMenuItem::action("粘贴", menu_paste),
      ],
    },
    {
      name: "视图",
      items: [@kit.OwnedMenuItem::action("缩放", menu_open)],
    },
  ]
}

///|
/// 点第 `ix` 个菜单名（先把鼠标移上去）。
fn menu_bar_click_name(
  t : @testing.Tester,
  bar : @ui.Entity[@kit.AppMenuBar],
  ix : Int32,
) -> Unit {
  let b = t.read(bar).menu_bounds(t.app(), ix)
  t.tap_at({ x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, })
}

///|
fn menu_bar_selected(
  bar : @ui.Entity[@kit.AppMenuBar],
  window : @ui.Window,
) -> Int32? {
  bar.read(window.app()).selected_index()
}

///|
test "菜单栏：点菜单名打开它的菜单，菜单在名字下面，拿到焦点；再点一次关闭，不会又打开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => menu_bar_root(bar, editor, log)
    t.mount_element(() => root().into_any())
    assert_eq(menu_bar_selected(bar, window), None)
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(0))
    let menu = bar.read(window.app()).open_menu(window.app()).unwrap()
    // 关闭后菜单实体会被释放，先取下焦点句柄
    let menu_focus = menu.read(window.app()).focus_handle()
    assert_true(menu_focus.is_focused(window))
    let name = bar.read(window.app()).menu_bounds(window.app(), 0)
    let b = menu.read(window.app()).bounds()
    assert_true(menu_close(b.y, name.bottom() + 4.0))
    assert_true(menu_close(b.x, 8.0))
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), None)
    assert_false(menu_focus.is_focused(window))
  })
}

///|
test "菜单栏：打开着菜单时，鼠标移到别的菜单名上就换成那个菜单；没打开菜单时移上去不打开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => menu_bar_root(bar, editor, log)
    t.mount_element(() => root().into_any())
    let hover = (ix : Int32) => {
      let b = bar.read(window.app()).menu_bounds(window.app(), ix)
      t.hover_at({ x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, })
      t.redraw()
    }
    hover(1)
    assert_eq(menu_bar_selected(bar, window), None)
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    hover(1)
    assert_eq(menu_bar_selected(bar, window), Some(1))
    let menu = bar.read(window.app()).open_menu(window.app()).unwrap()
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
    hover(2)
    assert_eq(menu_bar_selected(bar, window), Some(2))
  })
}

///|
test "菜单栏：菜单里按左右键（没有子菜单可开合时）换到相邻的菜单，到头绕回；Esc 关闭并把焦点还给打开前的位置" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => menu_bar_root(bar, editor, log)
    t.mount_element(() => root().into_any())
    menu_bar_click_name(t, bar, 1)
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(1))
    t.press("right")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(2))
    t.press("right")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(0))
    t.press("left")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(2))
    t.press("left")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(1))
    // 切换后的菜单拿到焦点，键盘继续可用
    let menu = bar.read(window.app()).open_menu(window.app()).unwrap()
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
    t.press("escape")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), None)
    assert_true(editor.is_focused(window))
  })
}

///|
test "菜单栏：第一个菜单里有子菜单时，右键先进入子菜单；回到最外层再按右键才换菜单" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => menu_bar_root(bar, editor, log)
    t.mount_element(() => root().into_any())
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    let menu = bar.read(window.app()).open_menu(window.app()).unwrap()
    // 0 新建、1 分隔线、2 最近（子菜单）、3 退出：往下两项选中“最近”
    t.press("down")
    t.press("down")
    assert_eq(menu_selected(menu, window), Some(2))
    t.press("right")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(0))
    let sub = menu_sub(menu, window)
    assert_true(sub.read(window.app()).focus_handle().is_focused(window))
    t.press("enter")
    assert_eq(log, ["paste"])
    assert_eq(menu_bar_selected(bar, window), None)
  })
}

///|
test "菜单栏：选一项发出动作，动作从打开菜单前的焦点（编辑区）发出，到得了编辑区的祖先；然后关闭并还焦点" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => menu_bar_root(bar, editor, log)
    t.mount_element(() => root().into_any())
    menu_bar_click_name(t, bar, 1)
    t.redraw()
    let menu = bar.read(window.app()).open_menu(window.app()).unwrap()
    menu_click_item(t, menu, 1)
    assert_eq(log, ["paste"])
    assert_eq(menu_bar_selected(bar, window), None)
    t.redraw()
    assert_true(editor.is_focused(window))
  })
}

///|
test "菜单栏：在菜单之间切换时，动作的发出位置仍是最初的焦点；关闭时焦点回到它（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let first = window.app().focus_handle()
    let second = window.app().focus_handle()
    first.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => {
      menu_bar_root(bar, first, log).child(
        @ui.div().id("second").h(40.0).track_focus(second),
      )
    }
    t.mount_element(() => root().into_any())
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    // 焦点被别处拿走后切换菜单：仍记着最初的那个
    second.focus(window)
    t.redraw()
    let b = bar.read(window.app()).menu_bounds(window.app(), 1)
    t.hover_at({ x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, })
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(1))
    t.press("escape")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), None)
    assert_true(first.is_focused(window))
    // 关闭后再从 second 打开，就记着 second
    second.focus(window)
    t.redraw()
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    t.press("escape")
    t.redraw()
    assert_true(second.is_focused(window))
  })
}

///|
test "菜单栏：Tab 聚焦菜单名后回车、空格打开菜单，Esc 关闭后焦点回到菜单名" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    let root = () => menu_bar_root(bar, editor, log)
    t.mount_element(() => root().into_any())
    t.press("tab")
    t.redraw()
    t.press("enter")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(0))
    t.press("escape")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), None)
    t.press("space")
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(0))
  })
}

///|
test "菜单栏：快捷键提示按打开菜单时的焦点解析" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    app.bind_keys([
      @ui.KeyBinding::new("cmd-shift-c", menu_copy, context="MenuTestEditor"),
      @ui.KeyBinding::new("cmd-n", menu_open),
    ])
    let log : Array[String] = []
    let editor = app.focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(app, menu_bar_menus())
    let root = () => {
      @ui.div()
      .size_full()
      .on_action(menu_open, (_, _) => log.push("open"))
      .on_action(menu_copy, (_, _) => log.push("copy"))
      .child(@ui.div().id("bar").h(30.0).child(bar))
      .child(
        @ui.div()
        .id("editor-area")
        .h(100.0)
        .key_context("MenuTestEditor")
        .child(@ui.div().id("editor").size_full().track_focus(editor)),
      )
    }
    t.mount_element(() => root().into_any())
    // 打开“文件”：没有上下文的 cmd-n 对得上
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    let file = bar.read(app).open_menu(app).unwrap()
    assert_eq(
      file.read(app).shortcut_for(menu_open, window, app),
      Some(@kit.Kbd::parse("cmd-n").text()),
    )
    // 换到“编辑”：焦点最初在编辑区，上下文里的 cmd-shift-c 对得上
    let b = bar.read(app).menu_bounds(app, 1)
    t.hover_at({ x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, })
    t.redraw()
    let edit = bar.read(app).open_menu(app).unwrap()
    assert_eq(
      edit.read(app).shortcut_for(menu_copy, window, app),
      Some(@kit.Kbd::parse("cmd-shift-c").text()),
    )
    assert_eq(edit.read(app).shortcut_for(menu_paste, window, app), None)
  })
}

///|
test "右键菜单：外部句柄在触发元素左下角打开菜单；元素还没画出来时打不开" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let slot = Ref(None)
    let handle = @kit.ContextMenuHandle::new()
    let log : Array[String] = []
    let root = () => {
      @ui.div()
      .size_full()
      .on_action(menu_copy, (_, _) => log.push("copy"))
      .child(
        @kit.context_menu(@ui.div().id("tab").w(100.0).h(30.0), "ctx", (
          menu,
          _,
          cx,
        ) => {
          slot.val = Some(cx.entity())
          menu.menu("复制", menu_copy)
        }).handle(handle),
      )
    }
    assert_false(handle.open(window, window.app()))
    t.mount_element(() => root().into_any())
    assert_true(handle.open(window, window.app()))
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    assert_true(menu_close(b.y, 29.0))
    t.press("down")
    t.press("enter")
    assert_eq(log, ["copy"])
  })
}

///|
test "菜单栏：选中某项的动作里换了一套菜单（重新加载），菜单栏回到没有打开菜单的状态，继续可用" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let log : Array[String] = []
    let editor = app.focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(app, menu_bar_menus())
    let root = () => {
      @ui.div()
      .size_full()
      .on_action(menu_copy, (_, _) => log.push("copy"))
      .on_action(menu_delete, (_, app) => {
        log.push("reload")
        bar.update(app, (bar, cx) => bar.reload(menu_bar_menus(), cx))
      })
      .child(@ui.div().id("bar").h(30.0).child(bar))
      .child(@ui.div().id("editor").h(100.0).track_focus(editor))
    }
    t.mount_element(() => root().into_any())
    menu_bar_click_name(t, bar, 0)
    t.redraw()
    // “退出”（动作 delete）是文件菜单的第 4 项
    let menu = bar.read(app).open_menu(app).unwrap()
    menu_click_item(t, menu, 3)
    assert_eq(log, ["reload"])
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), None)
    // 新的菜单还能打开
    menu_bar_click_name(t, bar, 1)
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(1))
    t.redraw()
    t.press("down")
    t.press("enter")
    assert_eq(log, ["reload", "copy"])
  })
}

///|
test "菜单：小尺寸的菜单项更矮" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let height = (small : Bool) => {
      let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
        if small {
          menu.small() |> ignore
        }
        menu
        .menu("一", menu_open)
        .menu("二", menu_copy)
        .menu("三", menu_paste)
      })
      let log : Array[String] = []
      menu_show(t, menu, log)
      menu.read(window.app()).bounds().height
    }
    // 三项：中号 26 高，小号 20 高，项间距 2，内边距 4
    assert_true(menu_close(height(false), 3.0 * 26.0 + 2.0 * 2.0 + 8.0))
    assert_true(menu_close(height(true), 3.0 * 20.0 + 2.0 * 2.0 + 8.0))
  })
}

///|
test "菜单：很长的标签按最大宽度截断成一行，不折行（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, t => {
    let window = t.window()
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu
      .max_w(160.0)
      .item(
        @kit.PopupMenuItem::new(
          "A very long menu item label that should truncate with an ellipsis",
        ).icon(Trash),
      )
      .item(
        @kit.PopupMenuItem::link(
          "A very long external link label that should also truncate cleanly", "https://example.com",
        ),
      )
    })
    let log : Array[String] = []
    menu_show(t, menu, log)
    let b = menu.read(window.app()).bounds()
    assert_true(b.width > 0.0 && b.width <= 160.5)
    // 两个单行的项（各 26）加间距和内边距，不会折成多行
    assert_true(b.height < 80.0)
  })
}

///|
test "菜单：很长的子菜单标签同样截断，留出右边的箭头位置（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, t => {
    let window = t.window()
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, window, cx) => {
      menu
      .max_w(160.0)
      .submenu(
        "Left: a-repository-name@e6b8a2bdbded8e6fe9b76f8273dd77d278c679df",
        window,
        cx,
        (sub, _, _) => sub.menu("Copy Path", menu_copy),
      )
    })
    let log : Array[String] = []
    menu_show(t, menu, log)
    let b = menu.read(window.app()).bounds()
    assert_true(b.width <= 160.5)
    assert_true(b.height < 48.0)
  })
}

///|
test "菜单：标签宽的时候菜单跟着变宽（不受最小宽度限制），最宽不超过 31.25rem" {
  kit_run(width=400.0, height=300.0, motion=true, t => {
    let window = t.window()
    let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
      menu
      .menu(
        "这是一个相当长的菜单项标签，用来撑开整个菜单的宽度",
        menu_open,
      )
      .menu("短", menu_copy)
    })
    let log : Array[String] = []
    menu_show(t, menu, log)
    let b = menu.read(window.app()).bounds()
    assert_true(b.width > 200.0)
    assert_true(b.width <= 500.5)
  })
}

///|
test "菜单：勾选画在右边时，左边没有图标栏" {
  kit_run(width=400.0, height=300.0, motion=true, t => {
    let window = t.window()
    // 最左边的字形位置：勾选在左边时，勾选的项占了左边的图标栏，标签往右让
    let leftmost = (side : @kit.MenuCheckSide) => {
      let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
        menu
        .check_side(side)
        .menu_with_check("甲", true, menu_open)
        .menu("乙", menu_copy)
      })
      let log : Array[String] = []
      menu_show(t, menu, log)
      let mut min_x : Float = 1000.0
      for sprite in window.scene().sprites() {
        // 乙那一行的字形（第二项，y 在 26 以下）
        if sprite.bounds.y > 36.0 && sprite.bounds.x < min_x {
          min_x = sprite.bounds.x
        }
      }
      min_x
    }
    assert_true(leftmost(Left) > leftmost(Right) + 8.0)
  })
}

///|
test "下拉菜单：禁用的按钮点击、回车都打不开菜单" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let log : Array[String] = []
    let root = () => {
      @ui.div()
      .size_full()
      .flex()
      .flex_row()
      .items_start()
      .child(
        @kit.Button::new("trigger")
        .label("编辑")
        .disabled(true)
        .dropdown_menu((menu, _, _) => {
          log.push("built")
          menu.menu("复制", menu_copy)
        })
        .on_open_change((open, _, _) => log.push("open=\{open}")),
      )
    }
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 10.0, y: 16.0, })
    t.redraw()
    t.press("tab")
    t.press("enter")
    t.redraw()
    assert_eq(log, [])
  })
}

///|
test "右键菜单：一列行各有自己的右键菜单，右键第二行，点菜单里的项只触发一次（移植自 gpui-kit）" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let clicked = Ref(0)
    let opened : Array[Int32] = []
    let root = () => {
      @ui.div()
      .size_full()
      .children(
        Array::makei(3, i => {
          @kit.context_menu(
            @ui.div().id("row\{i}").w(100.0).h(30.0),
            "row-ctx\{i}",
            (menu, _, _) => {
              opened.push(i)
              menu.item(
                @kit.PopupMenuItem::new("收藏").on_click((_, _, _) => {
                  clicked.val += 1
                }),
              )
            },
          )
        }),
      )
    }
    t.mount_element(() => root().into_any())
    // 右键第二行（y 在 30 到 60 之间）：菜单在鼠标位置打开
    t.tap_at({ x: 10.0, y: 40.0, }, button=Right)
    t.redraw()
    assert_eq(opened, [1])
    // 菜单左上角在鼠标位置，往里第一项的中心
    t.tap_at({ x: 10.0 + 30.0, y: 40.0 + 17.0, })
    assert_eq(clicked.val, 1)
  })
}

///|
/// 全局布局方向设成从右往左。
fn menu_rtl(window : @ui.Window) -> Unit {
  @ui.LayoutDirection::Rtl.set_global(window.app())
}

///|
test "RTL：勾选的图标栏在起点边（右边），从左往右时在左边" {
  let center_x = (rtl : Bool) => {
    kit_eval(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      if rtl {
        menu_rtl(window)
      }
      let log : Array[String] = []
      let menu = @kit.PopupMenu::build(window, window.app(), (menu, _, _) => {
        menu.menu_with_check("甲", true, menu_open).menu("乙", menu_copy)
      })
      menu_show(t, menu, log)
      let b = menu.read(window.app()).bounds()
      let sprites = window.scene().sprites()
      assert_eq(sprites.length(), 1)
      (sprites[0].bounds.x + sprites[0].bounds.width / 2.0 - b.x) / b.width
    })
  }
  assert_true(center_x(false) < 0.2)
  assert_true(center_x(true) > 0.8)
}

///|
test "RTL：子菜单开在父菜单左边，同样隔 4 像素；左边放不下时开在右边" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    menu_rtl(window)
    let log : Array[String] = []
    let menu = menu_nested(window, log)
    menu.read(window.app()).focus_handle().focus(window)
    let at = () => menu_root(menu, log).pl(150.0)
    t.mount_element(() => at().into_any())
    menu_hover_item(t, menu, 1)
    t.redraw()
    t.redraw()
    let parent_bounds = menu.read(window.app()).bounds()
    let sub_bounds = menu_sub(menu, window).read(window.app()).bounds()
    assert_true(menu_close(parent_bounds.x, 150.0))
    assert_true(menu_close(sub_bounds.right(), parent_bounds.x - 4.0))
    // 子菜单在左边：左键进入子菜单，右键回到父菜单
    t.press("left")
    t.redraw()
    assert_true(
      menu_sub(menu, window)
      .read(window.app())
      .focus_handle()
      .is_focused(window),
    )
    t.press("right")
    t.redraw()
    assert_true(menu.read(window.app()).focus_handle().is_focused(window))
    // 菜单贴着窗口左边：左边放不下，子菜单开在右边，方向键也跟着换
    kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      menu_rtl(window)
      let log : Array[String] = []
      let menu = menu_nested(window, log)
      menu.read(window.app()).focus_handle().focus(window)
      let flush = () => menu_root(menu, log)
      t.mount_element(() => flush().into_any())
      menu_hover_item(t, menu, 1)
      t.redraw()
      t.redraw()
      let parent_bounds = menu.read(window.app()).bounds()
      let sub_bounds = menu_sub(menu, window).read(window.app()).bounds()
      assert_true(menu_close(sub_bounds.x, parent_bounds.right() + 4.0))
      t.press("right")
      t.redraw()
      assert_true(
        menu_sub(menu, window)
        .read(window.app())
        .focus_handle()
        .is_focused(window),
      )
      t.press("left")
      t.redraw()
      assert_true(menu.read(window.app()).focus_handle().is_focused(window))
    })
  })
}

///|
test "RTL：右键菜单往鼠标的左边展开（右上角贴着鼠标），左边放不下时翻到右边" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    menu_rtl(window)
    let slot = Ref(None)
    let log : Array[String] = []
    let content = window.app().focus_handle()
    let root = () => menu_context_root(slot, log, content)
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 250.0, y: 80.0, }, button=Right)
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    assert_true(menu_close(b.right(), 250.0))
    assert_true(menu_close(b.y, 80.0))
    // 鼠标离左边只有 10：菜单放不下，翻到鼠标的右边
    t.tap_at({ x: 10.0, y: 80.0, }, button=Right)
    t.redraw()
    let b = slot.val.unwrap().read(window.app()).bounds()
    assert_true(menu_close(b.x, 10.0))
    assert_true(menu_close(b.y, 80.0))
  })
}

///|
test "RTL：下拉菜单默认和按钮的右边缘对齐，往左伸" {
  let open_bounds = (rtl : Bool) => {
    kit_eval(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      if rtl {
        menu_rtl(window)
      }
      let slot = Ref(None)
      let builds = Ref(0)
      let log : Array[String] = []
      let root = () => menu_dropdown_root(slot, builds, log, left=200.0)
      t.mount_element(() => root().into_any())
      t.tap_at({ x: 210.0, y: 16.0, })
      t.redraw()
      slot.val.unwrap().read(window.app()).bounds()
    })
  }
  let ltr = open_bounds(false)
  let rtl = open_bounds(true)
  assert_true(menu_close(ltr.x, 200.0))
  // 按钮窄，菜单（最小宽度 8rem）比它宽：右对齐时菜单的左边在按钮左边的左侧
  assert_true(rtl.x < 200.0 - 20.0)
  assert_true(rtl.right() > 200.0)
  assert_true(menu_close(rtl.y, ltr.y))
}
