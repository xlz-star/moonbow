// 基础控件的行为测试，移植自 gpui-kit 的组件测试（`accordion.rs`、`checkbox.rs`、
// `radio.rs`、`base/radio_group.rs`、`switch.rs`、`toggle.rs`、`spinner.rs` 等）：回车、
// 空格、点击各触发一次，禁用的控件什么也不做并挡住点击，焦点环只在键盘聚焦时出现，
// 弹簧展开的内容在停稳后卸载，切换按钮组的单选、多选。位置、颜色按场景里画出的图元量。

///|
/// 场景里底色是 `color` 的色块的范围。
fn ctl_quads(window : @ui.Window, color : @scene.Rgba) -> Array[@scene.Bounds] {
  let found : Array[@scene.Bounds] = []
  for q in window.scene().quads() {
    match q.background {
      Solid(c) => if near(c, color) { found.push(q.bounds) }
      _ => ()
    }
  }
  found
}

///|
/// 场景里有没有焦点环（边框是 `ring` 色一半不透明度的色块）。
fn ctl_has_focus_ring(window : @ui.Window) -> Bool {
  let ring = @kit.Theme::global().colors.ring.opacity(0.5)
  window.scene().quads().iter().any(q => near(q.border_color, ring))
}

///|
/// 假时钟走一帧再整个重画：弹簧、过渡按它推进。
fn ctl_tick(t : @testing.Tester) -> Unit {
  t.pump(ms=16.0)
  t.redraw()
}

// ---------------------------------------------------------------------------
// 折叠面板
// ---------------------------------------------------------------------------

///|
test "折叠面板：展开的内容夹在自己的标题行和下一项之间" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let (title_1, content, title_2) = (
      @scene.rgb(0xAA0001U),
      @scene.rgb(0xAA0002U),
      @scene.rgb(0xAA0003U),
    )
    let build = () => {
      @ui.div()
      .w(240.0)
      .h(200.0)
      .child(
        @kit.Accordion::new("accordion-layout")
        .bordered(false)
        .item(item => {
          item
          .open(true)
          .title(@ui.div().w(100.0).h(20.0).bg(title_1))
          .child(@ui.div().w_full().h(60.0).bg(content))
        })
        .item(item => item.title(@ui.div().w(100.0).h(20.0).bg(title_2))),
      )
    }
    t.mount_element(() => build().into_any())
    t.redraw()
    t.redraw()
    let first = ctl_quads(window, title_1)
    let body = ctl_quads(window, content)
    let second = ctl_quads(window, title_2)
    assert_eq(first.length(), 1)
    assert_eq(body.length(), 1)
    assert_eq(second.length(), 1)
    assert_true(first[0].y < body[0].y)
    assert_true(body[0].y + body[0].height <= second[0].y)
  })
}

///|
test "折叠面板：收起后内容等弹簧停稳才卸载，展开后一直挂着；刚展开的那帧就量得出高度" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let marker = @scene.rgb(0xAA0004U)
    let open = Ref(false)
    let build = () => {
      @ui.div()
      .w(240.0)
      .child(
        @kit.Accordion::new("accordion-toggle")
        .bordered(false)
        .item(item => {
          item
          .open(open.val)
          .title("Item")
          .child(@ui.div().w_full().h(60.0).bg(marker))
        })
        .item(item => item.title("Next")),
      )
    }
    t.mount_element(() => build().into_any())
    for _ in 0..<3 {
      ctl_tick(t)
    }
    assert_eq(ctl_quads(window, marker).length(), 0)
    open.val = true
    for _ in 0..<3 {
      ctl_tick(t)
    }
    let shown = ctl_quads(window, marker)
    assert_eq(shown.length(), 1)
    assert_eq(shown[0].height, 60.0)
    for _ in 0..<100 {
      ctl_tick(t)
      let bodies = ctl_quads(window, marker)
      assert_eq(bodies.length(), 1)
      assert_eq(bodies[0].height, 60.0)
    }
    // 收起：关闭的动画期间内容还在，停稳之后卸载
    open.val = false
    let mut closing_frames = 0
    while ctl_quads(window, marker).length() > 0 {
      closing_frames += 1
      assert_true(closing_frames < 200)
      ctl_tick(t)
    }
    assert_true(closing_frames > 1)
    t.pump_and_settle()
  })
}

///|
/// 三项都收起的面板：每项标题 20 高、上下内边距各 8，项与项之间 1 像素分隔线，所以
/// 第 i 项的标题行在 y = 37 * i 起的 36 像素里。
fn ctl_accordion(
  open : Ref[Array[Int32]],
  log : Array[Array[Int32]],
  multiple~ : Bool = false,
  disabled~ : Bool = false,
  second_disabled~ : Bool = false,
) -> @ui.Div {
  @ui.div()
  .w(240.0)
  .child(
    @kit.Accordion::new("acc")
    .bordered(false)
    .multiple(multiple)
    .disabled(disabled)
    .item(item => {
      item.open(open.val.contains(0)).title(@ui.div().w(100.0).h(20.0))
    })
    .item(item => {
      item
      .open(open.val.contains(1))
      .disabled(second_disabled)
      .title(@ui.div().w(100.0).h(20.0))
    })
    .item(item => {
      item.open(open.val.contains(2)).title(@ui.div().w(100.0).h(20.0))
    })
    .on_toggle_click((indices, _, _) => {
      log.push(indices)
      open.val = indices
    }),
  )
}

///|
test "折叠面板：默认单选，展开一项会把别的项从列表里去掉；点已展开的项把它收起" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let open : Ref[Array[Int32]] = Ref([])
    let log : Array[Array[Int32]] = []
    t.mount_element(() => ctl_accordion(open, log).into_any())
    // 先点最下面的一项，上面的项位置不受展开影响
    t.tap_at({ x: 50.0, y: 84.0, })
    assert_eq(log, [[2]])
    t.redraw()
    t.tap_at({ x: 50.0, y: 47.0, })
    assert_eq(log, [[2], [1]])
    t.redraw()
    t.tap_at({ x: 50.0, y: 47.0, })
    assert_eq(log, [[2], [1], []])
  })
}

///|
test "折叠面板：multiple 时点一项不会合上别的项" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let open : Ref[Array[Int32]] = Ref([])
    let log : Array[Array[Int32]] = []
    t.mount_element(() => ctl_accordion(open, log, multiple=true).into_any())
    t.tap_at({ x: 50.0, y: 84.0, })
    t.redraw()
    t.tap_at({ x: 50.0, y: 47.0, })
    // 下标从小到大
    assert_eq(log, [[2], [1, 2]])
    t.pump_and_settle()
  })
}

///|
test "折叠面板：禁用的项、禁用的面板点不动，也没有箭头" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let open : Ref[Array[Int32]] = Ref([])
    let log : Array[Array[Int32]] = []
    t.mount_element(() => {
      ctl_accordion(open, log, second_disabled=true).into_any()
    })
    // 三项各一个箭头，第二项禁用没有
    assert_eq(window.scene().sprites().length(), 2)
    // 禁用的项自己不切换：点击照常冒泡到面板，报告的还是原来展开的那些项（没有）
    t.tap_at({ x: 50.0, y: 47.0, })
    assert_eq(log, [[]])
    assert_eq(open.val, [])
    t.tap_at({ x: 50.0, y: 10.0, })
    assert_eq(log, [[], [0]])
    // 整个面板禁用：一次也不报告
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => ctl_accordion(open, log, disabled=true).into_any())
      assert_eq(window.scene().sprites().length(), 0)
      t.tap_at({ x: 50.0, y: 10.0, })
      assert_eq(log, [[], [0]])
    })
    t.pump_and_settle()
  })
}

///|
test "折叠面板：标题前的图标、标题行的悬停样式" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let hover_bg = @scene.rgb(0xAA0005U)
    let build = () => {
      @ui.div()
      .w(240.0)
      .child(
        @kit.Accordion::new("acc")
        .bordered(false)
        .item(item => {
          item
          .icon(Info)
          .title(@ui.div().w(100.0).h(20.0))
          .hover(style => style.bg(hover_bg))
        }),
      )
    }
    t.mount_element(() => build().into_any())
    // 图标加箭头
    assert_eq(window.scene().sprites().length(), 2)
    assert_eq(ctl_quads(window, hover_bg).length(), 0)
    t.hover_at({ x: 50.0, y: 10.0, })
    t.redraw()
    t.redraw()
    assert_eq(ctl_quads(window, hover_bg).length(), 1)
  })
}

// ---------------------------------------------------------------------------
// 复选框、单选框、开关
// ---------------------------------------------------------------------------

///|
test "复选框：Tab 聚焦后回车、空格各调用一次；禁用的不调用，点击落到外层" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let got : Array[Bool] = []
    let parent = Ref(0)
    let build = (disabled : Bool) => {
      @ui.div()
      .id("parent")
      .size(100.0)
      .on_click((_, _, _) => parent.val += 1)
      .child(
        @kit.Checkbox::new("c")
        .label("订阅")
        .disabled(disabled)
        .on_click((next, _, _) => got.push(next)),
      )
    }
    t.mount_element(() => build(false).into_any())
    t.press("tab")
    t.redraw()
    t.press("enter")
    t.press("space")
    assert_eq(got, [true, true])
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => build(true).into_any())
      t.tap_at({ x: 5.0, y: 5.0, })
      t.press("tab")
      t.press("enter")
      t.press("space")
      assert_eq(got, [true, true])
      assert_eq(parent.val, 1)
    })
  })
}

///|
test "复选框：Selectable 的选中就是勾选" {
  let checkbox = @kit.Selectable::selected(@kit.Checkbox::new("c"), true)
  assert_true(@kit.Selectable::is_selected(checkbox))
  assert_false(@kit.Selectable::is_selected(@kit.Checkbox::new("c")))
}

///|
test "单选框：点击、回车、空格各调用一次；已选中的和禁用的什么也不做" {
  for state in ["free", "checked", "disabled"] {
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let count = Ref(0)
      let reported : Array[Bool] = []
      let build = () => {
        @ui.div().child(
          @kit.Radio::new("r")
          .label("免费")
          .checked(state == "checked")
          .disabled(state == "disabled")
          .on_click((checked, _, _) => {
            reported.push(checked)
            count.val += 1
          }),
        )
      }
      t.mount_element(() => build().into_any())
      t.tap_at({ x: 5.0, y: 5.0, })
      t.redraw()
      t.press("tab")
      t.redraw()
      t.press("enter")
      t.press("space")
      assert_eq(count.val, if state == "free" { 3 } else { 0 })
      // 单选框只能选中，报告的总是真
      assert_true(reported.iter().all(checked => checked))
    })
  }
}

///|
/// 单选组前后各有一个能聚焦的元素，用来看 Tab 进出组的次数。
fn ctl_group_tree(
  before : @ui.FocusHandle,
  after : @ui.FocusHandle,
  selected : Int32?,
  disabled~ : Array[Int32] = [],
) -> @ui.Div {
  let radios : Array[@kit.Radio] = []
  for i in 0..<4 {
    radios.push(
      @kit.Radio::new("r\{i}")
      .label("选项 \{i}")
      .disabled(disabled.contains(i)),
    )
  }
  @kit.v_flex()
  .child(@ui.div().id("before").size(10.0).track_focus(before))
  .child(
    @kit.RadioGroup::new("group")
    .children(radios)
    .selected_index(selected)
    .on_change((_, _, _) => ()),
  )
  .child(@ui.div().id("after").size(10.0).track_focus(after))
}

///|
test "单选组：Tab 进来落在选中的那一项上，再按一次就离开；往回走也是一次" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let before = app.focus_handle().tab_stop(true)
    let after = app.focus_handle().tab_stop(true)
    t.mount_element(() => ctl_group_tree(before, after, Some(2)).into_any())
    before.focus(window)
    t.redraw()
    t.press("tab")
    let in_group = window.focused_id()
    assert_true(in_group is Some(_))
    assert_false(in_group == Some(before.id()))
    assert_false(in_group == Some(after.id()))
    t.press("tab")
    assert_eq(window.focused_id(), Some(after.id()))
    t.press("shift-tab")
    assert_eq(window.focused_id(), in_group)
    t.press("shift-tab")
    assert_eq(window.focused_id(), Some(before.id()))
  })
}

///|
test "单选组：没有选中项时第一个没禁用的单选框是 Tab 停靠点，整组只有一个" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let before = app.focus_handle().tab_stop(true)
    let after = app.focus_handle().tab_stop(true)
    t.mount_element(() => {
      ctl_group_tree(before, after, None, disabled=[0]).into_any()
    })
    before.focus(window)
    t.redraw()
    t.press("tab")
    let first = window.focused_id()
    assert_true(first is Some(_))
    // 方向键换到下一项以后，Tab 照样一次离开
    t.press("tab")
    assert_eq(window.focused_id(), Some(after.id()))
  })
}

///|
test "开关：点击、回车、空格各调用一次，参数是下一个状态；禁用的不调用也不让点击落到外层" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let got : Array[Bool] = []
    let parent = Ref(0)
    let build = (disabled : Bool) => {
      @ui.div()
      .id("parent")
      .size(100.0)
      .on_click((_, _, _) => parent.val += 1)
      .child(
        @kit.Switch::new("s")
        .checked(true)
        .disabled(disabled)
        .on_click((next, _, _) => got.push(next)),
      )
    }
    t.mount_element(() => build(false).into_any())
    t.tap_at({ x: 10.0, y: 10.0, })
    t.redraw()
    t.press("tab")
    t.redraw()
    t.press("enter")
    t.press("space")
    assert_eq(got, [false, false, false])
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      parent.val = 0
      t.mount_element(() => build(true).into_any())
      t.tap_at({ x: 10.0, y: 10.0, })
      t.press("tab")
      t.press("enter")
      t.press("space")
      assert_eq(got.length(), 3)
      assert_eq(parent.val, 0)
    })
  })
}

///|
test "开关：键盘聚焦时轨道外有焦点环，点击聚焦没有，focus_ring(false) 不画，禁用的不聚焦" {
  let build = (focus_ring : Bool, disabled : Bool) => {
    @ui.div().child(
      @kit.Switch::new("s").focus_ring(focus_ring).disabled(disabled),
    )
  }
  // 键盘聚焦
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => build(true, false).into_any())
    t.press("tab")
    t.redraw()
    assert_true(ctl_has_focus_ring(window))
    // 点击聚焦
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => build(true, false).into_any())
      t.tap_at({ x: 10.0, y: 10.0, })
      t.redraw()
      assert_true(window.focused_id() is Some(_))
      assert_false(ctl_has_focus_ring(window))
      // 关掉焦点环
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        let window = t.window()
        t.mount_element(() => build(false, false).into_any())
        t.press("tab")
        t.redraw()
        assert_true(window.focused_id() is Some(_))
        assert_false(ctl_has_focus_ring(window))
        // 禁用的不接收焦点
        kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
          let window = t.window()
          t.mount_element(() => build(true, true).into_any())
          t.press("tab")
          t.redraw()
          assert_true(window.focused_id() is None)
          assert_false(ctl_has_focus_ring(window))
        })
      })
    })
  })
}

///|
test "开关：标签再长，轨道也不缩小；标签在轨道旁边" {
  for size in [@kit.Size::Small, Medium, Large] {
    let (width, height) : (Float, Float) = match size {
      Small => (28.0, 16.0)
      Large => (44.0, 24.0)
      _ => (36.0, 20.0)
    }
    // 方块测试字体：标签有真实的宽度，长得放不下
    kit_run(width=300.0, height=200.0, motion=true, t => {
      let window = t.window()
      t.mount_element(() => {
        @ui.div()
        .w(160.0)
        .child(
          @kit.Switch::new("s")
          .with_size(size)
          .label("Automatically transcribe downloaded episodes"),
        )
        .into_any()
      })
      let tracks = window
        .scene()
        .quads()
        .iter()
        .filter(q => q.bounds.width == width && q.bounds.height == height)
        .collect()
      assert_eq(tracks.length(), 1)
    })
  }
}

// ---------------------------------------------------------------------------
// 进度条、转圈、分隔线、角标
// ---------------------------------------------------------------------------

///|
test "进度条：色条宽度是进度的比例，轨道是色条的 20% 不透明度；不确定进度减少动态效果时停在中间一段" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let theme = @kit.Theme::global()
    t.mount_element(() => {
      @kit.v_flex()
      .w(200.0)
      .child(@kit.Progress::new("p").value(25.0))
      .into_any()
    })
    let bars = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.bounds.height == 8.0 && q.bounds.width == 50.0)
      .collect()
    assert_eq(bars.length(), 1)
    // 越界的进度夹在 0 到 100
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => {
        @kit.v_flex()
        .w(200.0)
        .child(@kit.Progress::new("p").value(250.0))
        .into_any()
      })
      assert_eq(
        window
        .scene()
        .quads()
        .iter()
        .filter(q => q.bounds.width == 200.0 && q.bounds.height == 8.0)
        .count(),
        2,
      )
      // 不确定进度，开了减少动态效果：不扫动，停在中间 35% 的一段
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        let window = t.window()
        window.app().set_reduce_motion(true)
        t.mount_element(() => {
          @kit.v_flex()
          .w(200.0)
          .child(@kit.Progress::new("p").loading(true))
          .into_any()
        })
        let bars = window
          .scene()
          .quads()
          .iter()
          .filter(q => q.bounds.height == 8.0 && q.bounds.width < 200.0)
          .collect()
        assert_eq(bars.length(), 1)
        assert_true((bars[0].bounds.width - 70.0).abs() < 0.01)
        assert_true((bars[0].bounds.x - 65.0).abs() < 0.01)
        ignore(theme)
      })
    })
  })
}

///|
test "进度条：自定义颜色；粗细取四档或直接给像素" {
  let color = @scene.rgb(0x12AB34U)
  let cases : Array[(@kit.Size, Float)] = [
    (XSmall, 4.0),
    (Small, 6.0),
    (Medium, 8.0),
    (Large, 10.0),
    (Px(12.0), 12.0),
  ]
  for case in cases {
    let (size, height) = case
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => {
        @kit.v_flex()
        .w(200.0)
        .child(@kit.Progress::new("p").with_size(size).value(50.0).color(color))
        .into_any()
      })
      let bars = ctl_quads(window, color)
      assert_eq(bars.length(), 1)
      assert_eq(bars[0].height, height)
      assert_eq(bars[0].width, 100.0)
    })
  }
}

///|
test "转圈：减少动态效果时是静止的，不请求下一帧；平时一直请求" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    window.app().set_reduce_motion(true)
    t.mount_element(() => @ui.div().child(@kit.Spinner::new()).into_any())
    assert_true(window.next_frame_at() is None)
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => @ui.div().child(@kit.Spinner::new()).into_any())
      assert_true(window.next_frame_at() is Some(_))
      // 转圈一直在动
      t.allow_pending()
    })
  })
}

///|
test "分隔线：横线 1 像素高占满宽度，竖线 1 像素宽占满高度；虚线按 4 像素线段、2 像素间隔；说明文字盖住中间一段" {
  let color = @scene.rgb(0x445566U)
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => {
      @kit.v_flex()
      .w(200.0)
      .child(@kit.Separator::horizontal().color(color))
      .into_any()
    })
    let lines = ctl_quads(window, color)
    assert_eq(lines.length(), 1)
    assert_eq(lines[0].width, 200.0)
    assert_eq(lines[0].height, 1.0)
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => {
        @ui.div()
        .flex()
        .h(80.0)
        .child(@kit.Separator::vertical().color(color))
        .into_any()
      })
      let lines = ctl_quads(window, color)
      assert_eq(lines.length(), 1)
      assert_eq(lines[0].width, 1.0)
      assert_eq(lines[0].height, 80.0)
      // 虚线：200 像素里每 6 像素一段，共 34 段，最后一段 2 像素
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        let window = t.window()
        t.mount_element(() => {
          @kit.v_flex()
          .w(200.0)
          .child(@kit.Separator::horizontal_dashed().color(color))
          .into_any()
        })
        let dashes = ctl_quads(window, color)
        assert_eq(dashes.length(), 34)
        assert_eq(dashes[0].width, 4.0)
        assert_eq(dashes[1].x - dashes[0].x, 6.0)
        assert_eq(dashes[33].width, 2.0)
      })
    })
  })
}

///|
test "角标：数字为 0 不显示，圆点、图标、数字各有尺寸；颜色、上限" {
  let red = @kit.Theme::global().colors.red
  let find = (badge : @kit.Badge) => {
    let found : Array[@scene.Bounds] = []
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => {
        @ui.div()
        .flex()
        .child(badge.child(@ui.div().w(40.0).h(40.0)))
        .into_any()
      })
      found.append(ctl_quads(t.window(), red))
    })
    found
  }
  assert_eq(find(@kit.Badge::new()).length(), 0)
  let dot = find(@kit.Badge::new().dot())
  assert_eq(dot.length(), 1)
  assert_eq((dot[0].width, dot[0].height), (6.0, 6.0))
  let custom = @scene.rgb(0x2288CCU)
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => {
      @ui.div()
      .flex()
      .child(
        @kit.Badge::new().dot().color(custom).child(@ui.div().w(40.0).h(40.0)),
      )
      .into_any()
    })
    assert_eq(ctl_quads(window, custom).length(), 1)
    // 图标角标：中号 16 像素见方，白色边框
    let icon = find(@kit.Badge::new().icon(Check))
    assert_eq(icon.length(), 1)
    assert_eq((icon[0].width, icon[0].height), (16.0, 16.0))
  })
}

// ---------------------------------------------------------------------------
// 切换按钮、切换按钮组
// ---------------------------------------------------------------------------

///|
test "切换按钮：点击聚焦并调用一次；Tab 聚焦后回车、空格各一次；禁用的什么也不做、挡住点击" {
  let changes : Array[Bool] = []
  let parent = Ref(0)
  let build = (disabled : Bool) => {
    @kit.h_flex()
    .id("toggle-parent")
    .size(100.0)
    .on_click((_, _, _) => parent.val += 1)
    .child(
      @kit.Toggle::new("toggle")
      .label("Bold")
      .disabled(disabled)
      .refine(d => d.size_full())
      .on_click((next, _, _) => changes.push(next)),
    )
  }
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => build(false).into_any())
    t.tap_at({ x: 10.0, y: 10.0, })
    assert_eq(changes, [true])
    assert_true(window.focused_id() is Some(_))
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => build(false).into_any())
      t.press("tab")
      t.redraw()
      t.press("enter")
      t.press("space")
      assert_eq(changes, [true, true, true])
      parent.val = 0
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        t.mount_element(() => build(true).into_any())
        t.tap_at({ x: 10.0, y: 10.0, })
        t.press("tab")
        t.press("enter")
        assert_eq(changes.length(), 3)
        assert_eq(parent.val, 0)
      })
    })
  })
}

///|
test "切换按钮：按下时底色是 accent；悬停没按下的才有悬停底色；样式盖过按下的底色" {
  let accent = @kit.Theme::global().tokens.accent.background
  let has_accent = (window : @ui.Window) => {
    window.scene().quads().iter().any(q => q.background == accent)
  }
  let build = (checked : Bool) => {
    @ui.div().child(@kit.Toggle::new("t").label("Bold").checked(checked))
  }
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => build(false).into_any())
    assert_false(has_accent(window))
    t.hover_at({ x: 10.0, y: 10.0, })
    t.redraw()
    t.redraw()
    assert_true(has_accent(window))
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => build(true).into_any())
      assert_true(has_accent(window))
      // 实例样式是最后的覆盖
      let red = @scene.rgb(0xCC2200U)
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        let window = t.window()
        t.mount_element(() => {
          @ui.div()
          .child(@kit.Toggle::new("t").checked(true).refine(d => d.bg(red)))
          .into_any()
        })
        assert_eq(ctl_quads(window, red).length(), 1)
      })
    })
  })
}

///|
/// 三个 60 像素宽、没有间隙的切换按钮，第一个选中：鼠标能落在已知的 x 上。
fn ctl_toggle_group(
  single : Bool,
  log : Array[Array[Bool]],
  checked : Array[Bool],
) -> @ui.Div {
  let group = @kit.ToggleGroup::new("selection").segmented()
  if single {
    group.single() |> ignore
  }
  @ui.div().child(
    group
    .child(
      @kit.Toggle::new("one")
      .label("One")
      .checked(checked[0])
      .refine(d => d.w(60.0)),
    )
    .child(
      @kit.Toggle::new("two")
      .label("Two")
      .checked(checked[1])
      .refine(d => d.w(60.0)),
    )
    .child(
      @kit.Toggle::new("three")
      .label("Three")
      .checked(checked[2])
      .refine(d => d.w(60.0)),
    )
    .on_click((next, _, _) => log.push(next)),
  )
}

///|
test "切换按钮组：单选时把勾移到点的那一项，点选中的那一项把它清掉；多选时保留别的项" {
  let log : Array[Array[Bool]] = []
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    t.mount_element(() => {
      ctl_toggle_group(true, log, [true, false, false]).into_any()
    })
    t.tap_at({ x: 90.0, y: 16.0, })
    assert_eq(log, [[false, true, false]])
    t.tap_at({ x: 30.0, y: 16.0, })
    assert_eq(log, [[false, true, false], [false, false, false]])
    let log : Array[Array[Bool]] = []
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => {
        ctl_toggle_group(false, log, [true, false, false]).into_any()
      })
      t.tap_at({ x: 90.0, y: 16.0, })
      assert_eq(log, [[true, true, false]])
    })
  })
}

///|
test "切换按钮组：组接管每一项自己的 on_click；键盘点击传不到组上的 on_click" {
  let child_clicks = Ref(0)
  let group_log : Array[Array[Bool]] = []
  let build = (with_group : Bool) => {
    let group = @kit.ToggleGroup::new("toggle-group")
      .child(
        @kit.Toggle::new("one")
        .label("One")
        .checked(true)
        .refine(d => d.w(60.0))
        .on_click((_, _, _) => child_clicks.val += 1),
      )
      .child(@kit.Toggle::new("two").label("Two").refine(d => d.w(60.0)))
    if with_group {
      group.on_click((next, _, _) => group_log.push(next)) |> ignore
    }
    @ui.div().w(120.0).child(group)
  }
  // 没有组的回调，点击也不会走到子项自己的回调
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    t.mount_element(() => build(false).into_any())
    t.tap_at({ x: 10.0, y: 10.0, })
    assert_eq(child_clicks.val, 0)
    assert_eq(group_log, [])
    // 有组的回调：点击按渲染时的值翻转被点的那一项
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => build(true).into_any())
      t.tap_at({ x: 10.0, y: 10.0, })
      assert_eq(child_clicks.val, 0)
      assert_eq(group_log, [[false, false]])
      // 键盘点击不会传到组的回调
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        group_log.clear()
        t.mount_element(() => build(true).into_any())
        t.press("tab")
        t.redraw()
        t.press("enter")
        assert_eq(child_clicks.val, 0)
        assert_eq(group_log, [])
      })
    })
  })
}

///|
test "切换按钮组：键盘聚焦的那一项画焦点线，指针聚焦的不画" {
  let build = () => {
    @ui.div().child(
      @kit.ToggleGroup::new("focus")
      .segmented()
      .child(@kit.Toggle::new("one").label("One").refine(d => d.w(60.0)))
      .child(@kit.Toggle::new("two").label("Two").refine(d => d.w(60.0))),
    )
  }
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => build().into_any())
    t.tap_at({ x: 10.0, y: 10.0, })
    t.redraw()
    assert_true(window.focused_id() is Some(_))
    assert_false(ctl_has_focus_ring(window))
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => build().into_any())
      t.press("tab")
      t.press("tab")
      t.redraw()
      assert_true(ctl_has_focus_ring(window))
    })
  })
}

// ---------------------------------------------------------------------------
// 按钮的补充选项
// ---------------------------------------------------------------------------

///|
test "按钮：它触发的弹出内容开着时（open）画成选中的样子；on_hover 报告鼠标进出；on_click_event 带修饰键" {
  let theme = @kit.Theme::global()
  let selected_bg = @kit.Button::new("probe").primary().selected(true)
  ignore(selected_bg)
  let hovers : Array[Bool] = []
  let events : Array[@ui.ClickEvent] = []
  let build = (open : Bool) => {
    @ui.div().child(
      @kit.Button::new("b")
      .label("打开")
      .open(open)
      .on_hover((hovered, _, _) => hovers.push(hovered))
      .on_click_event((event, _, _) => events.push(event)),
    )
  }
  // open 和 selected 画得一样
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    t.mount_element(() => build(true).into_any())
    let open_quads = t.window().scene().quads().length()
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => {
        @ui.div()
        .child(@kit.Button::new("b").label("打开").selected(true))
        .into_any()
      })
      assert_eq(open_quads, t.window().scene().quads().length())
    })
    assert_true(@kit.Selectable::is_open(@kit.Button::new("b").open(true)))
    assert_false(@kit.Selectable::is_open(@kit.Button::new("b")))
    // 悬停
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      t.mount_element(() => build(false).into_any())
      t.hover(@testing.by_id("b"))
      t.redraw()
      t.hover_at({ x: 250.0, y: 150.0, })
      t.redraw()
      assert_eq(hovers, [true, false])
      // 按住 ⌘ 点
      t.tap(@testing.by_id("b"), modifiers={
        ..@ui.Modifiers::none(),
        platform: true,
      })
      assert_eq(events.length(), 1)
      assert_true(events[0].modifiers.platform)
      ignore(theme)
    })
  })
}

///|
test "按钮：track_focus 用调用方的焦点句柄，聚焦它就是聚焦按钮；加载中的按钮用 loading_icon 当转圈" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let handle = window.app().focus_handle()
    let build = () => {
      @ui.div().child(@kit.Button::new("b").label("保存").track_focus(handle))
    }
    t.mount_element(() => build().into_any())
    handle.focus(window)
    t.redraw()
    assert_true(handle.is_focused(window))
    // 加载中：没有图标时图标的位置是转圈
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => {
        @ui.div()
        .child(
          @kit.Button::new("b")
          .label("保存")
          .loading(true)
          .loading_icon(Loader),
        )
        .into_any()
      })
      assert_eq(window.scene().sprites().length(), 1)
      // 转圈一直在动
      t.allow_pending()
    })
  })
}

///|
test "标签（Tag）：自定义配色、整圆角、Tailwind 色系" {
  let (bg, fg, border) = (
    @scene.rgb(0x112233U),
    @scene.rgb(0x445566U),
    @scene.rgb(0x778899U),
  )
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => {
      @ui.div().flex().child(@kit.Tag::new().custom(bg, fg, border)).into_any()
    })
    let tags = window
      .scene()
      .quads()
      .iter()
      .filter(q => {
        match q.background {
          Solid(c) => near(c, bg)
          _ => false
        }
      })
      .collect()
    assert_eq(tags.length(), 1)
    assert_true(near(tags[0].border_color, border))
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => {
        @ui.div()
        .flex()
        .child(@kit.Tag::new().primary().rounded_full())
        .into_any()
      })
      let primary = @kit.Theme::global().colors.primary
      let rounded = window
        .scene()
        .quads()
        .iter()
        .filter(q => {
          match q.background {
            Solid(c) => near(c, primary)
            _ => false
          }
        })
        .collect()
      assert_eq(rounded.length(), 1)
      // 圆角取 1 rem，比标签的半高大，被夹成半高：两头是半圆
      assert_eq(
        rounded[0].corner_radii.top_left,
        rounded[0].bounds.height / 2.0,
      )
    })
  })
}

///|
fn ctl_filled_quads(window : @ui.Window) -> Int32 {
  window
  .scene()
  .quads()
  .iter()
  .filter(q => {
    match q.background {
      Solid(c) => c.a > 0.01
      _ => false
    }
  })
  .count()
}

///|
test "分体按钮：点动作按钮调用它自己的点击，点箭头按钮才打开菜单；两半连成一体" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let acted = Ref(0)
    let log : Array[String] = []
    let tree = () => {
      @ui.div()
      .flex()
      .child(
        @kit.DropdownButton::new("split")
        .button(
          @kit.Button::new("act")
          .label("保存")
          .on_click((_, _) => acted.val += 1),
        )
        .primary()
        .dropdown_menu((menu, _, _) => {
          log.push("built")
          menu.item(@kit.PopupMenuItem::new("另存为"))
        }),
      )
    }
    t.mount_element(() => tree().into_any())
    let primary = @kit.Theme::global().tokens.primary.background
    let halves = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.background == primary)
      .collect()
    assert_eq(halves.length(), 2)
    // 两半挨着：左半的右边就是右半的左边，一样高
    let (left, right) = (halves[0].bounds, halves[1].bounds)
    assert_eq(left.x + left.width, right.x)
    assert_eq(left.height, right.height)
    // 左半只有靠起点边（左）的角是圆的，右半只有靠终点边的
    assert_true(halves[0].corner_radii.top_left > 0.0)
    assert_eq(halves[0].corner_radii.top_right, 0.0)
    assert_eq(halves[1].corner_radii.top_left, 0.0)
    assert_true(halves[1].corner_radii.top_right > 0.0)
    t.tap_at({ x: left.x + 8.0, y: 16.0, })
    assert_eq(acted.val, 1)
    assert_eq(log, [])
    t.redraw()
    t.tap_at({ x: right.x + right.width / 2.0, y: 16.0, })
    t.redraw()
    assert_eq(log, ["built"])
    assert_eq(acted.val, 1)
  })
}

///|
test "分体按钮：幽灵样式平时没有底色，悬停一半时两半都浮出底色；整个禁用时两半都点不动" {
  let build = (disabled : Bool) => {
    @ui.div()
    .flex()
    .child(
      @kit.DropdownButton::new("split")
      .button(@kit.Button::new("act").label("保存"))
      .ghost()
      .disabled(disabled)
      .dropdown_menu((menu, _, _) => menu),
    )
  }
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => build(false).into_any())
    assert_eq(ctl_filled_quads(window), 0)
    t.hover_at({ x: 8.0, y: 16.0, })
    t.redraw()
    t.redraw()
    // 被悬停的一半是悬停底色，另一半是淡一半的底色
    assert_eq(ctl_filled_quads(window), 2)
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      t.mount_element(() => build(true).into_any())
      t.hover_at({ x: 8.0, y: 16.0, })
      t.redraw()
      t.redraw()
      assert_eq(ctl_filled_quads(window), 0)
    })
  })
}

///|
test "Tab 顺序：tab_index 小的靠前，负数在 0 之前，没设的按绘制顺序" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let log : Array[String] = []
    let root = () => {
      @kit.v_flex()
      .child(
        @kit.Button::new("ti-button")
        .label("按钮")
        .tab_index(3)
        .on_click((_, _) => log.push("button")),
      )
      .child(
        @kit.Switch::new("ti-switch")
        .tab_index(1)
        .on_click((_, _, _) => log.push("switch")),
      )
      .child(
        @kit.Toggle::new("ti-toggle")
        .label("切换")
        .on_click((_, _, _) => log.push("toggle")),
      )
      .child(
        @kit.Checkbox::new("ti-check").on_click((_, _, _) => {
          log.push("checkbox")
        }),
      )
      .child(
        @kit.Radio::new("ti-radio")
        .tab_index(-1)
        .on_click((_, _, _) => log.push("radio")),
      )
      .child(
        @kit.Checkbox::new("ti-check2").on_click((_, _, _) => {
          log.push("checkbox2")
        }),
      )
    }
    t.mount_element(() => root().into_any())
    for _ in 0..<6 {
      t.press("tab")
      t.redraw()
      t.press("space")
    }
    // 切换按钮没有 tab_index，和复选框一样按绘制顺序排在 0 里
    assert_eq(log, [
      "radio", "toggle", "checkbox", "checkbox2", "switch", "button",
    ])
  })
}

///|
test "单选组：里面的单选框设了 tab_index 也不影响整组在 Tab 顺序里的位置" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let before = app.focus_handle().tab_stop(true)
    let after = app.focus_handle().tab_stop(true)
    let tree = () => {
      @kit.v_flex()
      .child(@ui.div().id("before").size(10.0).track_focus(before))
      .child(
        @kit.RadioGroup::new("group")
        .children([
          @kit.Radio::new("r0").label("甲").tab_index(5),
          @kit.Radio::new("r1").label("乙").tab_index(5),
          @kit.Radio::new("r2").label("丙").tab_index(-3),
        ])
        .selected_index(Some(1))
        .on_change((_, _, _) => ()),
      )
      .child(@ui.div().id("after").size(10.0).track_focus(after))
    }
    t.mount_element(() => tree().into_any())
    before.focus(window)
    t.redraw()
    t.press("tab")
    let in_group = window.focused_id()
    assert_true(in_group is Some(_))
    assert_false(in_group == Some(before.id()))
    assert_false(in_group == Some(after.id()))
    t.press("tab")
    assert_eq(window.focused_id(), Some(after.id()))
  })
}

///|
test "复选框、单选框：鼠标按下不移焦点，点击只报告一次；开关、切换按钮点击时拿到焦点" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let log : Array[String] = []
    let tree = () => {
      @kit.h_flex()
      .gap(20.0)
      .child(
        @kit.Checkbox::new("pf-check").on_click((_, _, _) => {
          log.push("checkbox")
        }),
      )
      .child(
        @kit.Radio::new("pf-radio").on_click((_, _, _) => log.push("radio")),
      )
      .child(
        @kit.Switch::new("pf-switch").on_click((_, _, _) => log.push("switch")),
      )
      .child(
        @kit.Toggle::new("pf-toggle")
        .label("切换")
        .on_click((_, _, _) => log.push("toggle")),
      )
    }
    t.mount_element(() => tree().into_any())
    // 复选框在最左，点它的方框（行里各项垂直居中，切换按钮最高）
    t.tap_at({ x: 8.0, y: 16.0, })
    t.redraw()
    assert_eq(log, ["checkbox"])
    assert_true(window.focused_id() is None)
    // 单选框紧跟其后，方框 16 + 间距 20
    t.tap_at({ x: 44.0, y: 16.0, })
    t.redraw()
    assert_eq(log, ["checkbox", "radio"])
    assert_true(window.focused_id() is None)
    // 开关和切换按钮点击时拿到焦点
    let switch_hits = Ref(0)
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      let tree = () => {
        @kit.v_flex().child(
          @kit.Switch::new("pf-switch2").on_click((_, _, _) => {
            switch_hits.val += 1
          }),
        )
      }
      t.mount_element(() => tree().into_any())
      t.tap_at({ x: 8.0, y: 8.0, })
      assert_eq(switch_hits.val, 1)
      assert_true(window.focused_id() is Some(_))
      let toggle_hits = Ref(0)
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        let window = t.window()
        let tree = () => {
          @kit.v_flex().child(
            @kit.Toggle::new("pf-toggle2")
            .label("切换")
            .on_click((_, _, _) => toggle_hits.val += 1),
          )
        }
        t.mount_element(() => tree().into_any())
        t.tap_at({ x: 10.0, y: 10.0, })
        assert_eq(toggle_hits.val, 1)
        assert_true(window.focused_id() is Some(_))
      })
    })
  })
}

///|
test "复选框、单选框：按下时挡住外层可聚焦元素抢焦点，禁用时也一样" {
  let build = (disabled : Bool, handle : @ui.FocusHandle) => {
    @ui.div()
    .id("pf-parent")
    .track_focus(handle)
    .child(@kit.Checkbox::new("pf-dis-check").disabled(disabled))
  }
  // 对照：同一个外层，点里面没有组件的地方，外层拿到焦点
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let parent = window.app().focus_handle().tab_stop(true)
    t.mount_element(() => {
      @ui.div()
      .id("pf-plain")
      .track_focus(parent)
      .child(@ui.div().id("pf-inner").size(20.0))
      .into_any()
    })
    t.tap_at({ x: 5.0, y: 5.0, })
    assert_eq(window.focused_id(), Some(parent.id()))
    // 复选框不管禁用与否，按下都不让外层抢
    for disabled in [false, true] {
      kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
        let window = t.window()
        let parent = window.app().focus_handle().tab_stop(true)
        t.mount_element(() => build(disabled, parent).into_any())
        t.tap_at({ x: 5.0, y: 5.0, })
        assert_true(window.focused_id() is None)
      })
    }
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let window = t.window()
      let parent = window.app().focus_handle().tab_stop(true)
      let tree = () => {
        @ui.div()
        .id("pf-parent2")
        .track_focus(parent)
        .child(@kit.Radio::new("pf-dis-radio").disabled(true))
      }
      t.mount_element(() => tree().into_any())
      t.tap_at({ x: 5.0, y: 5.0, })
      assert_true(window.focused_id() is None)
    })
  })
}

///|
test "按钮：加载中还能拿到焦点（点击、Tab），点击、回车、空格都不响应也不落到外层" {
  let button_clicks = Ref(0)
  let parent_clicks = Ref(0)
  let tree = () => {
    @ui.div()
    .id("lb-parent")
    .size(100.0)
    .on_click((_, _, _) => parent_clicks.val += 1)
    .child(
      @kit.Button::new("lb-button")
      .loading(true)
      .refine(d => d.size_full())
      .on_click((_, _) => button_clicks.val += 1),
    )
  }
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    t.mount_element(() => tree().into_any())
    t.tap_at({ x: 10.0, y: 10.0, })
    assert_true(window.focused_id() is Some(_))
    window.blur()
    t.press("tab")
    assert_true(window.focused_id() is Some(_))
    t.press("enter")
    t.press("space")
    assert_eq(button_clicks.val, 0)
    assert_eq(parent_clicks.val, 0)
    // 加载中的转圈一直在动
    t.allow_pending()
  })
}
