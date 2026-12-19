///|
/// 组件测试的环境设置：登记组件按键、浅色主题、gpui-kit 默认的提示设置（这几样
/// 是全局的，每个测试重新装一遍）。`motion` 为假时关掉动态效果，动画在第一帧
/// 就到终点。
fn kit_setup(motion~ : Bool = false) -> (@ui.App) -> Unit {
  app => {
    @kit.setup(app)
    @kit.Theme::change(Light, app)
    @kit.TooltipDefaults::new().install(app)
    app.set_reduce_motion(!motion)
  }
}

///|
/// 在组件测试环境里跑 `body`（见 `@testing.run`）：默认 300x200 的窗口、方块
/// 测试字体、关掉动态效果。
fn kit_run(
  body : (@testing.Tester) -> Unit raise,
  width~ : Float = 300.0,
  height~ : Float = 200.0,
  motion~ : Bool = false,
  fonts~ : @testing.Fonts = Block,
  input~ : @testing.InputMode = Mouse,
  direction~ : @ui.LayoutDirection = Ltr,
) -> Unit raise {
  @testing.run(
    body,
    width~,
    height~,
    fonts~,
    input~,
    direction~,
    setup=kit_setup(motion~),
  )
}

///|
/// 同 `kit_run`，返回 `body` 的结果（量一下界面再在外面比较时用）。
fn[T] kit_eval(
  body : (@testing.Tester) -> T raise,
  width~ : Float = 300.0,
  height~ : Float = 200.0,
  motion~ : Bool = false,
  fonts~ : @testing.Fonts = Block,
  input~ : @testing.InputMode = Mouse,
  direction~ : @ui.LayoutDirection = Ltr,
) -> T raise {
  let result : Ref[T?] = Ref(None)
  kit_run(width~, height~, motion~, fonts~, input~, direction~, t => {
    result.val = Some(body(t))
  })
  match result.val {
    Some(value) => value
    None => fail("kit_eval：没有结果")
  }
}

///|
fn frame(window : @ui.Window, root : @ui.Div) -> Unit {
  window.draw(root.into_any(), 300.0, 200.0, 1.0)
}

///|
fn pt(x : Float, y : Float) -> @ui.Point {
  { x, y, }
}

///|
fn press_at(window : @ui.Window, x : Float, y : Float) -> Unit {
  window.dispatch_mouse_event(
    Down({ button: Left, position: pt(x, y), modifiers: @ui.Modifiers::none(), }),
  )
}

///|
fn release_at(window : @ui.Window, x : Float, y : Float) -> Unit {
  window.dispatch_mouse_event(
    Up({ button: Left, position: pt(x, y), modifiers: @ui.Modifiers::none(), }),
  )
}

///|
fn click(window : @ui.Window, x : Float, y : Float) -> Unit {
  press_at(window, x, y)
  release_at(window, x, y)
}

///|
fn key(window : @ui.Window, keys : String) -> Unit {
  window.dispatch_key_down({
    keystroke: @ui.Keystroke::parse(keys),
    is_held: false,
  })
  |> ignore
}

///|
/// 登记了组件按键、用默认浅色主题的窗口。
fn kit_window() -> @ui.Window {
  let app = @ui.App::new()
  @kit.setup(app)
  @kit.Theme::change(Light, app)
  @ui.Window::new(app)
}

///|
fn near(a : @scene.Rgba, b : @scene.Rgba) -> Bool {
  (a.r - b.r).abs() < 0.0001 &&
  (a.g - b.g).abs() < 0.0001 &&
  (a.b - b.b).abs() < 0.0001 &&
  (a.a - b.a).abs() < 0.0001
}

///|
fn parsed(source : String) -> @scene.Rgba {
  match @kit.parse_color(source) {
    Some(color) => color
    None => abort("认不出颜色 \{source}")
  }
}

///|
test "颜色解析：Tailwind 色名和色阶、省略色阶取 500、不透明度百分比、十六进制；认不出的为 None" {
  assert_true(near(parsed("neutral-200"), @scene.rgb(0xE5E5E5U)))
  assert_true(near(parsed("blue"), @scene.rgb(0x3B82F6U)))
  assert_true(near(parsed(" white "), @scene.rgb(0xFFFFFFU)))
  assert_true(
    near(parsed("neutral-200/60"), { ..@scene.rgb(0xE5E5E5U), a: 0.6, }),
  )
  assert_true(near(parsed("#fff"), @scene.rgb(0xFFFFFFU)))
  assert_true(near(parsed("#1a2B3c"), @scene.rgb(0x1A2B3CU)))
  assert_true(
    near(parsed("#1a2b3c80"), { ..@scene.rgb(0x1A2B3CU), a: 128.0 / 255.0, }),
  )
  assert_true(near(parsed("transparent"), @scene.transparent))
  for
    bad in [
      "", "foo-200", "neutral-250", "neutral-x", "neutral-200/150", "#12345", "#ggg",
    ] {
    assert_true(@kit.parse_color(bad) is None)
  }
}

///|
test "默认主题：基础色取自 gpui-kit 的主题文件，没给的颜色按规则推出；切到深色换成深色配色" {
  let app = @ui.App::new()
  @kit.Theme::change(Light, app)
  let light = @kit.Theme::global().colors
  assert_false(@kit.Theme::global().is_dark())
  assert_true(near(light.background, @scene.rgb(0xFFFFFFU)))
  assert_true(near(light.foreground, @scene.rgb(0x0A0A0AU)))
  assert_true(near(light.border, @scene.rgb(0xE5E5E5U)))
  assert_true(near(light.primary, @scene.rgb(0x171717U)))
  // 主题文件没给按钮的主色，按规则取 primary
  assert_eq(light.button_primary, light.primary)
  @kit.Theme::change(Dark, app)
  let theme = @kit.Theme::global()
  assert_true(theme.is_dark())
  assert_true(near(theme.colors.background, @scene.rgb(0x0A0A0AU)))
  assert_true(near(theme.colors.border, @scene.rgb(0x262626U)))
  assert_true(near(theme.colors.primary, @scene.rgb(0xFAFAFAU)))
  @kit.Theme::change(Light, app)
}

///|
test "快捷键提示：默认格式跟随桌面平台，字母大写" {
  let format = (source : String) => {
    @kit.Kbd::format(@ui.Keystroke::parse(source))
  }
  assert_eq(
    format("cmd-shift-p"),
    if @host.MACOS {
      "⇧⌘P"
    } else {
      "Shift+Win+P"
    },
  )
  assert_eq(
    format("cmd-ctrl-a"),
    if @host.MACOS {
      "⌃⌘A"
    } else {
      "Ctrl+Win+A"
    },
  )
  assert_eq(format("alt-left"), if @host.MACOS { "⌥←" } else { "Alt+Left" })
  assert_eq(
    format("cmd-enter"),
    if @host.MACOS {
      "⌘⏎"
    } else {
      "Win+Enter"
    },
  )
  assert_eq(format("space"), "Space")
  assert_eq(format("f12"), "F12")
}

///|
test "按钮：Tab 聚焦后回车、空格都等同点击；禁用的按钮不进 Tab 顺序，点它也不会落到后面的元素上" {
  kit_run(t => {
    let log : Array[String] = []
    t.mount_element(() => {
      @kit.h_flex()
      .child(@kit.Button::new("a").label("A").on_click((_, _) => log.push("a")))
      .child(
        @kit.Button::new("b")
        .label("B")
        .disabled(true)
        .on_click((_, _) => log.push("b")),
      )
      .child(@kit.Button::new("c").label("C").on_click((_, _) => log.push("c")))
      .into_any()
    })
    t.press("tab enter space tab enter")
    assert_eq(log, ["a", "a", "c"])
    let parent : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .id("parent")
      .size(200.0)
      .on_click((_, _, _) => parent.push("parent"))
      .child(
        @kit.Button::new("off")
        .label("禁用")
        .disabled(true)
        .on_click((_, _) => log.push("off")),
      )
      .into_any()
    })
    t.tap(@testing.by_id("off"))
    assert_eq(parent, [])
    assert_eq(log, ["a", "a", "c"])
  })
}

///|
test "复选框、开关：点击或空格调用 on_click，参数是下一个状态；半选的复选框下一个状态是选中" {
  kit_run(t => {
    let got : Array[(String, Bool)] = []
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.Checkbox::new("mixed")
        .label("全选")
        .indeterminate(true)
        .on_click((next, _, _) => got.push(("mixed", next))),
      )
      .child(
        @kit.Switch::new("on")
        .label("开")
        .checked(true)
        .on_click((next, _, _) => got.push(("on", next))),
      )
      .into_any()
    })
    // 点击调用 on_click，但不让复选框拿到焦点（参考实现：鼠标按下不移焦点），所以空格没人接
    t.tap(@testing.by_id("mixed"))
    t.press("space")
    assert_eq(got, [("mixed", true)])
    t.expect_none(@testing.focused())
    // Tab 先落在复选框上，再到开关
    t.press("tab space tab space")
    assert_eq(got, [("mixed", true), ("mixed", true), ("on", false)])
  })
}

///|
test "单选组：方向键跳过禁用项换选中、到头绕回，焦点跟着选中项走" {
  kit_run(t => {
    let selected = Ref(0)
    let changes : Array[Int32] = []
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.RadioGroup::new("plan")
        .children([
          @kit.Radio::new("a").label("A"),
          @kit.Radio::new("b").label("B").disabled(true),
          @kit.Radio::new("c").label("C"),
        ])
        .selected_index(Some(selected.val))
        .on_change((index, _, _) => {
          changes.push(index)
          selected.val = index
        }),
      )
      .into_any()
    })
    // 只有选中的一项参与 Tab
    for keys in ["tab", "down", "down", "up"] {
      t.press(keys)
      t.redraw()
    }
    // 焦点在已选中的 c 上：空格不再报告（选中了的单选框点不掉，也不再报告）
    t.press("space")
    assert_eq(changes, [2, 0, 2])
  })
}

///|
test "滑块：方向键按步长增减并夹在范围内；在轨道上按下、拖动按位置取值" {
  kit_run(t => {
    let value = Ref(95.0)
    let changes : Array[Double] = []
    t.mount_element(() => {
      @ui.div()
      .w(200.0)
      .child(
        @kit.Slider::new("volume")
        .value(value.val)
        .step(10.0)
        .on_change((v, _, _) => {
          changes.push(v)
          value.val = v
        }),
      )
      .into_any()
    })
    // 第二次向右时已经到最大值，不再报告
    for keys in ["tab", "right", "right", "left"] {
      t.press(keys)
      t.redraw()
    }
    // 轨道占满 200 宽：按在 60 处是 30，拖到 160 处是 80
    let y = t.center(@testing.by_id("volume")).y
    let drag = t.start_gesture({ x: 60.0, y, })
    defer drag.cancel()
    // 离开按下的点超过 2 像素才开始拖动，开始的这一下不取值
    drag.move_to({ x: 63.0, y, })
    drag.move_to({ x: 160.0, y, })
    drag.up()
    assert_eq(changes, [100.0, 90.0, 30.0, 80.0])
  })
}

///|
test "按钮组：单选时点哪个选哪个；多选时在已选的基础上切换被点的那个" {
  kit_run(t => {
    let got : Array[Array[Int32]] = []
    let multiple = Ref(false)
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.ButtonGroup::new("group")
        .multiple(multiple.val)
        .children(
          [0, 1, 2].map(i => {
            @kit.Button::new("b\{i}").icon(Plus).selected(i == 0)
          }),
        )
        .on_click((next, _, _) => got.push(next)),
      )
      .into_any()
    })
    t.tap(@testing.by_id("b2"))
    multiple.val = true
    t.redraw()
    // 选中的还是第 0 个（测试没有把报告的结果写回去）
    t.tap(@testing.by_id("b1"))
    t.tap(@testing.by_id("b0"))
    assert_eq(got, [[2], [0, 1], []])
  })
}

///|
test "弹出框：点触发元素打开、再点关闭；打开后点外面关闭" {
  // 关掉动态效果：弹出框的入场动画直接到终点，画出来的底色才是原样的
  kit_run(t => {
    let marker = @scene.rgb(0x123456U)
    t.mount_element(() => {
      @ui.div()
      .size(300.0)
      .child(
        @kit.Popover::new("popover")
        .trigger(@kit.Button::new("trigger").label("打开"))
        .content((_, _) => @ui.div().w(100.0).h(40.0).bg(marker).into_any()),
      )
      .into_any()
    })
    let shown = () => {
      t.window().scene().quads().iter().any(q => q.background == Solid(marker))
    }
    let trigger = @testing.by_id("trigger")
    assert_false(shown())
    t.tap(trigger)
    assert_true(shown())
    // 再点触发元素：“点外面关闭”不算这一下，切换后是关
    t.tap(trigger)
    assert_false(shown())
    t.tap(trigger)
    assert_true(shown())
    t.tap_at({ x: 250.0, y: 180.0, })
    assert_false(shown())
  })
}
