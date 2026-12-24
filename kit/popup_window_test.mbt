// 弹层超出窗口（`App::set_popup_windows`）：什么时候放进弹层窗口、位置、键盘、鼠标、多级子菜单、关闭、
// 读屏。窗口系统用 `Tester::set_displays` 模拟。

///|
let pw_main : @ui.DisplayInfo = @testing.fake_display(
  "main",
  0.0,
  0.0,
  1440.0,
  900.0,
  top_bar=25.0,
  primary=true,
)

///|
/// 300x160 的窗口，内容区左上角在桌面 (400, 228)。`on` 是应用级开关。
fn pw_run(
  body : (@testing.Tester) -> Unit raise,
  on~ : Bool = true,
  positioned~ : Bool = true,
) -> Unit raise {
  kit_run(width=300.0, height=160.0, t => {
    t.set_displays([pw_main], positioned~)
    t.app().set_popup_windows(on)
    t.move_window(400.0, 200.0)
    body(t)
  })
}

///|
/// 窗口左上角一个“菜单”按钮，菜单有 6 项，第 3 项打开子菜单，子菜单的第 2 项再打开一级。
fn pw_menu(t : @testing.Tester, log : Array[String]) -> Unit {
  let pick = (label : String) => {
    @kit.PopupMenuItem::new(label).on_click((_, _, _) => log.push(label))
  }
  t.mount_element(() => {
    @ui.div()
    .id("root")
    .size_full()
    .flex()
    .items_start()
    .on_click((_, _, _) => log.push("外面"))
    .child(
      @kit.DropdownMenu::new(
        "menu",
        _ => @ui.component(@kit.Button::new("open").label("菜单")),
        (menu, window, cx) => {
          menu
          .item(pick("新建"))
          .item(pick("打开"))
          .submenu("最近", window, cx, (menu, window, cx) => {
            menu
            .item(pick("文档一"))
            .submenu("更早", window, cx, (menu, _, _) => {
              menu.item(pick("旧文档一")).item(pick("旧文档二"))
            })
            .item(pick("文档三"))
          })
          .item(pick("保存"))
          .item(pick("导出"))
          .item(pick("退出"))
        },
      ),
    )
    .into_any()
  })
}

///|
fn pw_open_menu(t : @testing.Tester) -> Unit raise {
  t.tap(@testing.by_text("菜单").first())
  t.pump_and_settle()
}

///|
fn pw_surfaces(t : @testing.Tester) -> Int32 {
  t.window().popup_surfaces().length()
}

///|
/// 正好一个元素的范围，窗口坐标。
fn pw_bounds(t : @testing.Tester, text : String) -> @scene.Bounds raise {
  t.one(@testing.by_text(text)).node.bounds
}

///|
test "开关关着、或者平台不支持：菜单收在窗口里" {
  for on in [false, true] {
    pw_run(on~, t => {
      if on {
        t.app().set_window_features([MultipleWindows, Position, Resize, State])
      }
      pw_menu(t, [])
      pw_open_menu(t)
      assert_eq(pw_surfaces(t), 0)
      assert_true(pw_bounds(t, "新建").y >= 0.0)
    })
  }
}

///|
test "窗口里放得下的菜单仍画在窗口里" {
  pw_run(t => {
    t.resize(600.0, 500.0)
    pw_menu(t, [])
    pw_open_menu(t)
    t.press("down down down right")
    t.pump_and_settle()
    t.expect_one(@testing.by_text("文档一"))
    assert_eq(pw_surfaces(t), 0)
  })
}

///|
test "放不下的菜单超出窗口：贴着按钮往下展开，鼠标点得到，点完关闭" {
  pw_run(t => {
    let log = []
    pw_menu(t, log)
    pw_open_menu(t)
    assert_eq(pw_surfaces(t), 1)
    let surface = t.window().popup_surfaces()[0]
    assert_true(surface.interactive)
    assert_eq(surface.owner, None)
    // 图元搬进了这一层自己的场景，窗口里没有菜单的文字
    assert_false(surface.scene.sprites().is_empty())
    let last = pw_bounds(t, "退出")
    assert_true(last.bottom() > 160.0)
    assert_true(surface.bounds.bottom() > last.bottom())
    t.tap(@testing.by_text("退出"))
    t.pump_and_settle()
    assert_eq(log, ["退出"])
    assert_eq(pw_surfaces(t), 0)
  })
}

///|
test "键盘：上下键选择、右键进子菜单、回车执行、Esc 关闭并还回焦点" {
  pw_run(t => {
    let log = []
    pw_menu(t, log)
    pw_open_menu(t)
    t.press("down down down right")
    t.pump_and_settle()
    t.press("down right")
    t.pump_and_settle()
    // 三级菜单，每一层从上一层里打开
    let layers = t.window().popup_surfaces()
    assert_eq(layers.length(), 3)
    assert_eq(layers[1].owner, Some(layers[0].id))
    assert_eq(layers[2].owner, Some(layers[1].id))
    let ids = layers.map(l => l.id)
    t.press("down enter")
    t.pump_and_settle()
    assert_eq(log, ["旧文档二"])
    assert_eq(pw_surfaces(t), 0)
    pw_open_menu(t)
    // 重新打开是新的一层
    assert_false(ids.contains(t.window().popup_surfaces()[0].id))
    t.press("escape")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    t.press("enter")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 1)
  })
}

///|
test "同一个菜单在连续几帧里是同一层" {
  pw_run(t => {
    pw_menu(t, [])
    pw_open_menu(t)
    let id = t.window().popup_surfaces()[0].id
    t.hover(@testing.by_text("保存"))
    t.press("down")
    t.redraw()
    assert_eq(t.window().popup_surfaces()[0].id, id)
  })
}

///|
test "点窗口里的其他地方关闭菜单" {
  pw_run(t => {
    let log = []
    pw_menu(t, log)
    pw_open_menu(t)
    t.tap_at({ x: 280.0, y: 20.0, })
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    t.expect_none(@testing.by_text("新建"))
  })
}

///|
test "窗口失去激活、最小化时关闭" {
  pw_run(t => {
    pw_menu(t, [])
    pw_open_menu(t)
    t.window().set_active(false)
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    t.window().set_active(true)
    t.pump_and_settle()
    pw_open_menu(t)
    t.press("down down down right")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 2)
    t.window().minimize() |> ignore
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    t.expect_none(@testing.by_text("新建"))
  })
}

///|
test "父窗口移动后按屏幕重新定位：下面放不下就往上收，右边放不下子菜单开在左边" {
  pw_run(t => {
    pw_menu(t, [])
    pw_open_menu(t)
    let below = pw_bounds(t, "新建").y
    assert_true(below > 0.0)
    // 按钮贴近屏幕底部
    t.move_window(400.0, 820.0)
    t.pump_and_settle()
    // 内容区顶边在桌面 848，菜单底边不超过屏幕底边 900
    let surface = t.window().popup_surfaces()[0]
    assert_true(pw_bounds(t, "退出").bottom() <= 900.0 - 848.0)
    assert_true(surface.bounds.y < 0.0)
    // 贴近屏幕右边：子菜单开在菜单左边
    t.move_window(1300.0, 200.0)
    t.press("down down down right")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 2)
    assert_true(pw_bounds(t, "文档一").x < pw_bounds(t, "最近").x)
  })
}

///|
test "负坐标、缩放不同的副屏：弹层留在按钮所在的那台显示器上" {
  pw_run(t => {
    let left = @testing.fake_display(
      "left",
      -1600.0,
      -100.0,
      1600.0,
      1000.0,
      scale=2.0,
      unit=2.0,
    )
    t.set_displays([pw_main, left])
    // 内容区 300x160 逻辑像素在桌面上是 600x320，贴着副屏的右下角
    t.move_window(-620.0, 700.0)
    pw_menu(t, [])
    pw_open_menu(t)
    t.press("down down down right")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 2)
    let geometry = t.window().geometry().unwrap()
    let content = geometry.content_bounds().unwrap()
    for text in ["退出", "文档三"] {
      let b = pw_bounds(t, text)
      assert_true(content.y + b.bottom() * 2.0 <= left.bounds.bottom())
      assert_true(content.x + b.right() * 2.0 <= left.bounds.right())
    }
  })
}

///|
test "平台不告诉窗口位置（Wayland）：照样超出，由系统推回屏幕" {
  pw_run(positioned=false, t => {
    pw_menu(t, [])
    pw_open_menu(t)
    assert_eq(pw_surfaces(t), 1)
    assert_true(pw_bounds(t, "退出").bottom() > 160.0)
  })
}

///|
test "读屏：弹层里的菜单在窗口的语义树里，动作有效" {
  pw_run(t => {
    let log = []
    pw_menu(t, log)
    pw_open_menu(t)
    assert_eq(pw_surfaces(t), 1)
    t.semantic_tap(@testing.by_role(MenuItem, name="退出"))
    t.pump_and_settle()
    assert_eq(log, ["退出"])
  })
}

///|
test "选择框、组合框、右键菜单、日期弹出框、提示气泡都能超出窗口" {
  pw_run(t => {
    let window = t.window()
    let items = () => {
      @kit.SearchableVec::new(
        @kit.SearchableItem::of_strings([
          "北京", "上海", "广州", "深圳", "杭州", "成都", "武汉", "西安",
        ]),
      ).delegate()
    }
    let select = t
      .app()
      .new_entity(cx => @kit.SelectState::new(items(), None, window, cx))
    let combo = t
      .app()
      .new_entity(cx => @kit.ComboboxState::new(items(), [], window, cx))
    let picked = []
    t.mount_element(() => {
      @ui.component(
        @kit.ContextMenu::new(
          "context",
          @ui.div()
          .size_full()
          .child(
            @ui.div().w(120.0).child(@kit.Select::new(select).id("select")),
          )
          .child(@ui.div().w(120.0).child(@kit.Combobox::new(combo)))
          .child(
            @kit.Popover::new("date")
            .trigger(@kit.Button::new("date-trigger").label("日期"))
            .content((window, _) => {
              @kit.DatePicker::new("calendar", 19000, (day, _, _) => {
                picked.push(day)
              })
              .render(32.0, 32.0, window~)
              .into_any()
            }),
          )
          .child(
            @kit.with_tooltip(
              @ui.div().id("tip").w(60.0).child("悬停"),
              "tip",
              "这一段提示比三百像素宽的窗口还要长一些，放不下的时候要伸到外面去",
              window,
            ),
          ),
        ).menu((menu, _, _) => {
          for i in 1..<=8 {
            menu.item(@kit.PopupMenuItem::new("第 \{i} 项")) |> ignore
          }
          menu
        }),
      )
    })
    // 选择框
    t.tap(@testing.by_id("select"))
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 1)
    t.press("down down enter")
    t.pump_and_settle()
    assert_eq(t.read(select).selected_value(), Some("上海"))
    assert_eq(pw_surfaces(t), 0)
    // 组合框
    t.tap_at({ x: 40.0, y: 50.0, })
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 1)
    t.tap(@testing.by_text("成都"))
    t.press("escape")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    // 日期
    t.tap(@testing.by_text("日期").first())
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 1)
    t.tap(@testing.by_text("28").last())
    assert_eq(picked.length(), 1)
    t.press("escape")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    // 右键菜单
    t.tap_at({ x: 200.0, y: 80.0, }, button=Right)
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 1)
    t.press("escape")
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 0)
    // 提示气泡不接收鼠标
    t.hover(@testing.by_text("悬停"))
    t.pump(ms=1000.0)
    t.pump_and_settle()
    assert_eq(pw_surfaces(t), 1)
    assert_false(window.popup_surfaces()[0].interactive)
  })
}
