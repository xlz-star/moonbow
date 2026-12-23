// 触屏和鼠标的不同：触屏上点弹层外面只关闭弹层，不触发下面的元素，鼠标点击照常传下去；
// 触屏上正在输入时点控件，软键盘不收。

///|
/// 左上角放 `top`，窗口底部放一个记点击次数的元素。
fn dismiss_page(top : @ui.AnyElement, clicks : Ref[Int32]) -> @ui.AnyElement {
  @ui.div()
  .size_full()
  .child(@ui.div().absolute().left(20.0).top(20.0).w(200.0).child(top))
  .child(
    @ui.div()
    .id("below")
    .absolute()
    .left(0.0)
    .bottom(0.0)
    .w(400.0)
    .h(40.0)
    .on_click((_, _, _) => clicks.val += 1),
  )
  .into_any()
}

///|
test "触屏：常驻在页面里的菜单不吞外面的点按；开着它的子菜单时先收起子菜单" {
  kit_run(width=400.0, height=400.0, input=Touch, t => {
    let window = t.window()
    let clicks : Ref[Int32] = Ref(0)
    let menu = @kit.PopupMenu::build(window, t.app(), (menu, window, cx) => {
      menu.with_menu_items(menu_bar_menus()[0].items, window, cx)
    })
    t.mount_element(() => dismiss_page(@ui.div().child(menu).into_any(), clicks))
    let below = @testing.by_id("below")
    t.tap(below)
    assert_eq(clicks.val, 1)
    t.tap(@testing.by_text("最近"))
    t.pump_and_settle()
    t.expect_one(@testing.by_text("文件甲"))
    t.tap(below)
    t.pump_and_settle()
    t.expect_none(@testing.by_text("文件甲"))
    assert_eq(clicks.val, 1)
    t.tap(below)
    assert_eq(clicks.val, 2)
  })
}

///|
/// 点 `trigger` 打开弹层（里面有文字 `content`），再点两次底部的元素：第一次关闭弹层，
/// 触屏上不触发它，鼠标触发；第二次都触发。点触发元素自己能关闭，不会又打开。
fn check_dismiss(
  name : String,
  build : (@testing.Tester) -> () -> @ui.AnyElement,
  trigger~ : @testing.Finder = @testing.by_id("trigger"),
  content~ : String = "内容",
) -> Unit raise {
  for case in [(@testing.InputMode::Touch, 0), (Mouse, 1)] {
    let (input, passed) = case
    kit_run(width=400.0, height=400.0, input~, t => {
      let clicks : Ref[Int32] = Ref(0)
      let top = build(t)
      t.mount_element(() => dismiss_page(top(), clicks))
      let shown = () => {
        t.pump_and_settle()
        t.exists(@testing.by_text(content))
      }
      let below = @testing.by_id("below")
      t.tap(trigger)
      assert_eq((name, shown()), (name, true))
      t.tap(below)
      assert_eq((name, shown()), (name, false))
      assert_eq((name, clicks.val), (name, passed))
      t.tap(below)
      assert_eq((name, clicks.val), (name, passed + 1))
      t.tap(trigger)
      assert_eq((name, shown()), (name, true))
      t.tap(trigger)
      assert_eq((name, shown()), (name, false))
    })
  }
}

///|
fn dismiss_trigger() -> @ui.Div {
  @ui.div().id("trigger").w(40.0).h(20.0)
}

///|
test "点弹层外面：触屏上只关闭弹层，不触发下面的元素；鼠标点击照常传下去" {
  check_dismiss("弹出框", _ => {
    () => {
      @ui.div()
      .child(
        @kit.Popover::new("p")
        .trigger(dismiss_trigger())
        .content((_, _) => @ui.div().child("内容").into_any()),
      )
      .into_any()
    }
  })
  check_dismiss("悬停卡片", _ => {
    () => {
      @kit.HoverCard::new("h")
      .tap_to_open(true)
      .trigger(dismiss_trigger())
      .content((_, _, _) => @ui.div().child("内容").into_any())
      .into_any()
    }
  })
  check_dismiss("下拉菜单", _ => {
    () => {
      @ui.div()
      .child(
        @kit.DropdownMenu::new("m", _ => dismiss_trigger().into_any(), (
          menu,
          _,
          _,
        ) => menu.item(@kit.PopupMenuItem::new("内容"))),
      )
      .into_any()
    }
  })
  check_dismiss(
    "下拉框",
    t => {
      let window = t.window()
      let select = t
        .app()
        .new_entity(cx => {
          @kit.SelectState::new(sel_items(["内容"]), None, window, cx)
        })
      () => {
        @ui.div()
        .child(@kit.Select::new(select).w(200.0).placeholder("选一个"))
        .into_any()
      }
    },
    trigger=sel_trigger_finder,
  )
}

///|
/// 弹出框或悬停卡片（`outer`）里放一个能再打开弹层的控件，`id` 是 `trigger` 的元素打开它。
fn nested_page(
  outer : String,
  inner : () -> @ui.AnyElement,
  clicks : Ref[Int32],
) -> @ui.AnyElement {
  let panel = () => {
    @ui.div().id("panel").w(160.0).h(40.0).child(inner()).into_any()
  }
  let top = @ui.div()
  if outer == "弹出框" {
    top.child(
      @kit.Popover::new("p")
      .trigger(dismiss_trigger())
      .content((_, _) => panel()),
    )
    |> ignore
  } else {
    top.child(
      @kit.HoverCard::new("p")
      .tap_to_open(true)
      .trigger(dismiss_trigger())
      .content((_, _, _) => panel()),
    )
    |> ignore
  }
  dismiss_page(top.into_any(), clicks)
}

///|
test "嵌套的弹层：点里面那个的选项能选中，外层不关；点两者之外都关掉，都报告关闭" {
  for input in [@testing.InputMode::Mouse, Touch] {
    for outer in ["弹出框", "悬停卡片"] {
      for inner in ["下拉框", "组合框", "菜单"] {
        kit_run(width=400.0, height=500.0, input~, t => {
          let name = "\{input is Touch} \{outer} \{inner}"
          let window = t.window()
          let picked : Array[String] = []
          let open = Ref(false)
          let clicks : Ref[Int32] = Ref(0)
          let select = t
            .app()
            .new_entity(cx => {
              @kit.SelectState::new(
                sel_items(["甲", "乙乙"]),
                None,
                window,
                cx,
              )
            })
          let combobox = t
            .app()
            .new_entity(cx => {
              @kit.ComboboxState::new(
                sel_items(["甲", "乙乙"]),
                [],
                window,
                cx,
              )
            })
          let control = () => {
            let slot = @ui.div()
            let filled = match inner {
              "下拉框" => slot.child(@kit.Select::new(select).w(160.0))
              "组合框" => slot.child(@kit.Combobox::new(combobox))
              _ =>
                slot.child(
                  @kit.DropdownMenu::new(
                    "m",
                    _ => @ui.div().w(40.0).h(20.0).into_any(),
                    (menu, _, _) => {
                      menu.item(
                        @kit.PopupMenuItem::new("乙乙").on_click((_, _, _) => {
                          picked.push("乙乙")
                        }),
                      )
                    },
                  ).on_open_change((value, _, _) => open.val = value),
                )
            }
            filled.into_any()
          }
          t.mount_element(() => nested_page(outer, control, clicks))
          let is_open = () => {
            match inner {
              "下拉框" => t.read(select).is_open()
              "组合框" => t.read(combobox).is_open()
              _ => open.val
            }
          }
          let open_inner = () => {
            let panel = t.one(@testing.by_id("panel")).node.bounds
            t.tap_at({ x: panel.x + 20.0, y: panel.y + 10.0, })
            t.pump_and_settle()
            assert_eq((name, is_open()), (name, true))
          }
          t.tap(@testing.by_id("trigger"))
          t.pump_and_settle()
          open_inner()
          t.tap(@testing.by_text("乙乙"))
          t.pump_and_settle()
          let value = match inner {
            "下拉框" => t.read(select).selected_value().unwrap_or("")
            "组合框" => t.read(combobox).selected_values().join(",")
            _ => picked.join(",")
          }
          assert_eq((name, value), (name, "乙乙"))
          assert_eq((name, t.exists(@testing.by_id("panel"))), (name, true))
          if !is_open() {
            open_inner()
          }
          t.tap(@testing.by_id("below"))
          t.pump_and_settle()
          assert_eq((name, is_open()), (name, false))
          assert_eq((name, t.exists(@testing.by_id("panel"))), (name, false))
          if input is Touch {
            assert_eq((name, clicks.val), (name, 0))
          }
        })
      }
    }
  }
}

///|
test "触屏：在弹出框的输入框里点框架画的编辑菜单，动作生效，弹出框不关" {
  kit_run(width=400.0, height=500.0, input=Touch, t => {
    let clicks : Ref[Int32] = Ref(0)
    let field = t.app().new_entity(cx => @ui.TextInput::new(cx))
    field.update(t.app(), (input, cx) => input.set_text("hello", cx))
    t.mount_element(() => {
      nested_page("弹出框", () => @ui.div().child(field).into_any(), clicks)
    })
    t.tap(@testing.by_id("trigger"))
    t.pump_and_settle()
    let panel = t.one(@testing.by_id("panel")).node.bounds
    t.touch_long_press_at({ x: panel.x + 30.0, y: panel.y + 15.0, })
    t.pump_and_settle()
    guard t
      .window()
      .edit_menu_buttons()
      .iter()
      .find_first(button => button.0 is Copy)
      is Some((_, copy)) else {
      fail("编辑菜单里没有复制")
    }
    // 菜单画在弹出框外面
    assert_true(copy.bottom() < panel.y || copy.y > panel.bottom())
    t.tap_at({ x: copy.x + 10.0, y: copy.y + 10.0, })
    t.pump_and_settle()
    assert_eq(t.clipboard(), Some("hello"))
    t.expect_one(@testing.by_id("panel"))
  })
}

///|
test "触屏：菜单栏开着菜单（含子菜单）时点别的菜单名直接换过去，点别处只关闭" {
  for submenu in [false, true] {
    kit_run(width=400.0, height=400.0, input=Touch, t => {
      let window = t.window()
      let clicks : Ref[Int32] = Ref(0)
      let bar = @kit.AppMenuBar::new(t.app(), menu_bar_menus())
      t.mount_element(() => {
        dismiss_page(@ui.div().h(30.0).child(bar).into_any(), clicks)
      })
      menu_bar_click_name(t, bar, 0)
      t.pump_and_settle()
      assert_eq(menu_bar_selected(bar, window), Some(0))
      if submenu {
        t.tap(@testing.by_text("最近"))
        t.pump_and_settle()
        t.expect_one(@testing.by_text("文件甲"))
      }
      menu_bar_click_name(t, bar, 1)
      t.pump_and_settle()
      assert_eq(menu_bar_selected(bar, window), Some(1))
      t.expect_one(@testing.by_text("粘贴"))
      t.tap(@testing.by_id("below"))
      t.pump_and_settle()
      assert_eq(menu_bar_selected(bar, window), None)
      assert_eq(clicks.val, 0)
    })
  }
}

///|
test "触屏：正在输入时点按钮、开关、滑块、页签，控件生效，输入框不失焦；鼠标点照常移焦点" {
  for input in [@testing.InputMode::Touch, Mouse] {
    for
      name in [
        "按钮", "开关", "切换按钮", "滑块", "页签", "复选框", "单选框",
      ] {
      kit_run(width=400.0, height=300.0, input~, t => {
        let field = t.app().new_entity(cx => @ui.TextInput::new(cx))
        let count : Ref[Int32] = Ref(0)
        let hit = () => count.val += 1
        t.mount_element(() => {
          let slot = @ui.div()
            .id("control")
            .absolute()
            .left(20.0)
            .top(100.0)
            .w(200.0)
          let control = match name {
            "按钮" =>
              slot.child(
                @kit.Button::new("c").label("x").on_click((_, _) => hit()),
              )
            "开关" =>
              slot.child(@kit.Switch::new("c").on_click((_, _, _) => hit()))
            "切换按钮" =>
              slot.child(
                @kit.Toggle::new("c").label("x").on_click((_, _, _) => hit()),
              )
            "滑块" =>
              slot.child(@kit.Slider::new("c").on_change((_, _, _) => hit()))
            "页签" =>
              slot.child(
                @kit.TabBar::new("c")
                .children([@kit.Tab::new("a"), @kit.Tab::new("b")])
                .selected_index(1)
                .on_click((_, _, _) => hit()),
              )
            "复选框" =>
              slot.child(@kit.Checkbox::new("c").on_click((_, _, _) => hit()))
            _ => slot.child(@kit.Radio::new("c").on_click((_, _, _) => hit()))
          }
          @ui.div()
          .size_full()
          .child(@ui.div().w(200.0).child(field))
          .child(control)
          .into_any()
        })
        let focused = () => t.read(field).focus_handle().is_focused(t.window())
        t.read(field).focus_handle().focus(t.window())
        t.redraw()
        let b = t.one(@testing.by_id("control")).node.bounds
        t.tap_at({ x: b.x + 8.0, y: b.y + b.height / 2.0, })
        t.pump_and_settle()
        assert_eq((name, count.val), (name, 1))
        // 复选框和单选框用鼠标点也不移焦点
        let keeps = input is Touch || name is ("复选框" | "单选框")
        assert_eq((name, focused()), (name, keeps))
      })
    }
  }
}
