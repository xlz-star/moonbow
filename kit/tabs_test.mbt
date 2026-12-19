///|
/// 测试环境里的应用和窗口：动画走到哪里由测试推进时钟决定。
fn tabs_env(t : @testing.Tester) -> (@ui.App, @ui.Window) {
  (t.app(), t.window())
}

///|
/// 窗口里宽 `width`、放着 `bar` 的根元素。
fn tabs_root(bar : @kit.TabBar, width~ : Float = 300.0) -> @ui.Div {
  @ui.div().w(width).child(bar)
}

///|
/// 连画几帧，让上一帧量出的位置、请求的下一帧都落定。
fn tabs_settle(t : @testing.Tester) -> Unit {
  for _ in 0..<4 {
    t.redraw()
  }
}

///|
/// 图元在屏幕上的位置：图元自己的位置加上它的平移（标签条滚动时整体平移）。
fn tabs_screen(q : @scene.Quad) -> @scene.Bounds {
  q.transform.map_bounds(q.bounds)
}

///|
/// 底色是 `color` 的矩形的屏幕位置。
fn tabs_quads_of(
  window : @ui.Window,
  color : @scene.Rgba,
) -> Array[@scene.Bounds] {
  let found = []
  for q in window.scene().quads() {
    if q.background == Solid(color) {
      found.push(tabs_screen(q))
    }
  }
  found
}

///|
/// 竖着的滚轮（按行滚动的鼠标）滚一下，不重画。
fn tabs_wheel(t : @testing.Tester, x : Float, y : Float, dy : Float) -> Unit {
  t
  .window()
  .dispatch_mouse_event(
    ScrollWheel({
      position: { x, y, },
      delta_x: 0.0,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: false,
      touch_phase: Moved,
    }),
  )
}

///|
/// 三个标签：每个标签的位置由 `scroll` 量出来。
fn tabs_three(
  variant : @kit.TabVariant,
  selected : Int32,
  scroll : @kit.TabScroll,
) -> @kit.TabBar {
  @kit.TabBar::new("bar")
  .with_variant(variant)
  .w(300.0)
  .track_scroll(scroll)
  .children([
    @kit.Tab::new("Alpha"),
    @kit.Tab::new("Beta"),
    @kit.Tab::new("Gamma"),
  ])
  .selected_index(selected)
}

///|
test "标签栏：标签栏的点击处理取代标签自己的；没有标签栏的处理时用标签自己的；禁用的标签两个都不调用" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let log : Array[String] = []
    let root = (bar_handler : Bool) => {
      let bar = @kit.TabBar::new("bar")
        .w(240.0)
        .children([
          @kit.Tab::new("First").on_click((_, _, _) => log.push("tab")),
          @kit.Tab::new("Off")
          .disabled(true)
          .on_click((_, _, _) => log.push("off")),
        ])
      if bar_handler {
        bar.on_click((i, _, _) => log.push("bar \{i}")) |> ignore
      }
      @ui.div().child(bar)
    }
    t.mount_element(() => root(false).into_any())
    t.tap_at({ x: 20.0, y: 16.0, })
    t.mount_element(() => root(true).into_any())
    t.tap_at({ x: 20.0, y: 16.0, })
    // 第二个标签禁用：两种处理都不调用
    t.tap_at({ x: 100.0, y: 16.0, })
    t.mount_element(() => root(false).into_any())
    t.tap_at({ x: 100.0, y: 16.0, })
    assert_eq(log, ["tab", "bar 0"])
  })
}

///|
test "标签栏：键盘移焦点不选中，回车、空格才激活；整个标签栏是一个 Tab 停靠点，进入时落在选中的标签上" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let log : Array[Int32] = []
    let after : Array[String] = []
    let selected = Ref(1)
    let root = () => {
      @ui.div()
      .child(
        @kit.TabBar::new("bar")
        .w(300.0)
        .children([
          @kit.Tab::new("A"),
          @kit.Tab::new("B"),
          @kit.Tab::new("C").disabled(true),
          @kit.Tab::new("D"),
        ])
        .selected_index(selected.val)
        .on_click((i, _, _) => {
          log.push(i)
          selected.val = i
        }),
      )
      .child(
        @kit.Button::new("after")
        .label("after")
        .on_click((_, _) => after.push("after")),
      )
    }
    let step = (keys : String) => {
      t.press(keys)
      t.redraw()
    }
    t.mount_element(() => root().into_any())
    // Tab 进入：落在选中的 B 上
    step("tab")
    step("enter")
    assert_eq(log, [1])
    // 右方向键移到 D，跳过禁用的 C；只移动焦点，不选中
    step("right")
    assert_eq(selected.val, 1)
    step("enter")
    assert_eq(log, [1, 3])
    // 到头绕回
    step("right")
    step("space")
    assert_eq(log, [1, 3, 0])
    step("left")
    step("enter")
    assert_eq(log, [1, 3, 0, 3])
    // Home、End
    step("home")
    step("enter")
    step("end")
    step("enter")
    assert_eq(log, [1, 3, 0, 3, 0, 3])
    // 上下方向键对横排的标签栏不起作用
    step("up")
    step("enter")
    assert_eq(log, [1, 3, 0, 3, 0, 3, 3])
    // 一次 Tab 就离开标签栏，到后面的按钮
    step("tab")
    step("enter")
    assert_eq(after, ["after"])
  })
}

///|
test "滑动指示器（分段）：切换选中后先留在原处，弹簧推进到一半在两个标签之间，最后正好落在新标签上；减弱动效时立刻到位" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let selected = Ref(0)
    let root = () => tabs_root(tabs_three(Segmented, selected.val, scroll))
    let theme = @kit.Theme::global()
    let pill = () => {
      // 凸起的那一格是唯一用 `background` 令牌、高度等于内层高度的矩形
      tabs_quads_of(window, theme.colors.background).filter(b => {
        b.height == 24.0
      })
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    assert_eq(pill().length(), 1)
    let first = scroll.item_bounds(0).unwrap()
    assert_eq(pill()[0].x, first.x)
    assert_eq(pill()[0].width, first.width)
    // 切到最后一个：这一帧弹簧刚起步，指示器还在原处
    selected.val = 2
    t.redraw()
    t.redraw()
    assert_eq(pill().length(), 1)
    let last = scroll.item_bounds(2).unwrap()
    assert_true(pill()[0].x < 1.0 + first.x)
    // 推进一小段时间：已经动了，还没到
    t.pump(ms=80.0)
    t.redraw()
    let mid = pill()[0]
    assert_true(mid.x > first.x + 1.0)
    assert_true(mid.x < last.x)
    assert_true(mid.width > first.width.min(last.width) - 0.5)
    // 足够久之后落在新标签上
    t.pump(ms=3000.0)
    t.redraw()
    t.redraw()
    assert_eq(pill().length(), 1)
    assert_true((pill()[0].x - last.x).abs() < 0.5)
    assert_true((pill()[0].width - last.width).abs() < 0.5)
    // 减弱动效：直接到位
    app.set_reduce_motion(true)
    selected.val = 1
    t.redraw()
    t.redraw()
    let second = scroll.item_bounds(1).unwrap()
    assert_eq(pill().length(), 1)
    assert_true((pill()[0].x - second.x).abs() < 0.5)
  })
}

///|
test "滑动指示器（胶囊、下划线）：选中的标签自己不再画选中的底色或下划线，只有指示器一个；切换时指示器跟着弹簧走" {
  let theme = @kit.Theme::global()
  for variant in [@kit.TabVariant::Pill, Underline] {
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let (_, window) = tabs_env(t)
      let scroll = @kit.TabScroll::new()
      let selected = Ref(0)
      let root = () => tabs_root(tabs_three(variant, selected.val, scroll))
      let marks = () => {
        // 胶囊的指示器是和标签一样高的主色矩形，下划线的是 2 像素高的主色条
        tabs_quads_of(window, theme.colors.primary).filter(b => {
          if variant is Pill {
            b.height == 32.0
          } else {
            b.height == 2.0
          }
        })
      }
      t.mount_element(() => root().into_any())
      tabs_settle(t)
      assert_eq(marks().length(), 1)
      let first = scroll.item_bounds(0).unwrap()
      assert_eq(marks()[0].x, first.x)
      selected.val = 1
      t.redraw()
      t.redraw()
      t.pump(ms=60.0)
      t.redraw()
      let target = scroll.item_bounds(1).unwrap()
      assert_eq(marks().length(), 1)
      assert_true(marks()[0].x > first.x)
      assert_true(marks()[0].x < target.x)
      t.pump(ms=3000.0)
      tabs_settle(t)
      assert_eq(marks().length(), 1)
      assert_true((marks()[0].x - target.x).abs() < 0.5)
      assert_true((marks()[0].width - target.width).abs() < 0.5)
    })
  }
}

///|
/// 没有文字的标签：20 x 10 的方块，宽度不受字体影响。
fn tabs_block() -> @kit.Tab {
  @kit.Tab::empty().child(@ui.div().w(20.0).h(10.0))
}

///|
test "折叠夹样式：标签条两端留出曲线的位置，标签之间隔 4 像素，选中的标签用路径画底，分隔线只画在没有选中、没有悬停的标签之间" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let selected = Ref(0)
    let theme = @kit.Theme::global()
    let root = () => {
      tabs_root(
        @kit.TabBar::new("folder")
        .folder()
        .w(300.0)
        .track_scroll(scroll)
        .children([tabs_block(), tabs_block(), tabs_block()])
        .selected_index(selected.val),
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    // 圆角取 8（大号圆角，不超过高度 32 的三分之一），标签条顶上留 4 像素
    let t0 = scroll.item_bounds(0).unwrap()
    let t1 = scroll.item_bounds(1).unwrap()
    let t2 = scroll.item_bounds(2).unwrap()
    assert_eq(t0.x, 8.0)
    assert_eq(t0.y, 4.0)
    assert_eq(t0.width, 44.0)
    assert_eq(t0.height, 32.0)
    assert_eq(t1.x, t0.right() + 4.0)
    assert_eq(t2.x, t1.right() + 4.0)
    // 选中的是第 0 个：标签 0 的后面（紧挨着选中的）没有分隔线，1 和 2 之间有一条
    let separators = () => {
      tabs_quads_of(window, theme.colors.border).filter(b => {
        b.width == 1.0 && b.height == 16.0
      })
    }
    assert_eq(separators().length(), 1)
    assert_eq(separators()[0].x, t1.right() + 1.0)
    assert_eq(separators()[0].y, t1.y + 6.0)
    // 选中的路径底：图元里没有文字，唯一的精灵就是它，两侧各伸出 8 像素的曲线
    let sprites = window.scene().sprites()
    assert_eq(sprites.length(), 1)
    assert_true((sprites[0].bounds.x - (t0.x - 8.0)).abs() <= 1.0)
    assert_true((sprites[0].bounds.width - (t0.width + 16.0)).abs() <= 2.0)
    assert_true((sprites[0].bounds.height - 32.0).abs() <= 1.0)
    // 选中第 1 个：它两边都不画分隔线
    selected.val = 1
    tabs_settle(t)
    assert_eq(separators().length(), 0)
    // 选中第 0 个，鼠标移到第 2 个上：第 2 个有一层缩进的圆角底色，分隔线也让开
    selected.val = 0
    tabs_settle(t)
    t.hover_at({ x: t2.x + 5.0, y: t2.y + 5.0, })
    tabs_settle(t)
    assert_eq(separators().length(), 0)
    let hover_fills = tabs_quads_of(window, theme.colors.secondary)
    assert_eq(hover_fills.length(), 1)
    assert_eq(hover_fills[0].x, t2.x)
    assert_eq(hover_fills[0].height, 28.0)
    // 鼠标移开，分隔线回来
    t.hover_at({ x: 290.0, y: 100.0, })
    tabs_settle(t)
    assert_eq(separators().length(), 1)
  })
}

///|
test "折叠夹样式：小号、大号的留白、圆角随尺寸变；曲线不超过高度的三分之一" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let theme = @kit.Theme::global()
    let cases : Array[(@kit.Size, Float, Float, Float)] = [
      (XSmall, 2.0, 8.0, 20.0),
      (Small, 4.0, 8.0, 24.0),
      (Medium, 4.0, 12.0, 32.0),
      (Large, 8.0, 16.0, 36.0),
    ]
    for case in cases {
      let (size, top, padding, height) = case
      let scroll = @kit.TabScroll::new()
      let root = () => {
        tabs_root(
          @kit.TabBar::new("folder-\{size.as_str()}")
          .folder()
          .with_size(size)
          .w(300.0)
          .track_scroll(scroll)
          .children([tabs_block(), tabs_block()])
          .selected_index(0),
        )
      }
      t.mount_element(() => root().into_any())
      tabs_settle(t)
      let t0 = scroll.item_bounds(0).unwrap()
      let t1 = scroll.item_bounds(1).unwrap()
      let radius = if size is (XSmall | Small) {
        theme.radius
      } else {
        theme.radius_lg
      }
      let curve = radius.min(height / 3.0)
      assert_eq(t0.x, curve)
      assert_eq(t0.y, top)
      assert_eq(t0.height, height)
      assert_eq(t0.width, padding * 2.0 + 20.0)
      assert_eq(t1.x, t0.right() + 4.0)
    }
  })
}

///|
/// 100 像素宽的标签栏里放五个 60 像素宽的标签，用来试滚动。
fn tabs_overflow_bar(
  scroll : @kit.TabScroll,
  selected : Int32,
  log~ : Array[Int32] = [],
) -> @kit.TabBar {
  @kit.TabBar::new("flow")
  .w_full()
  .track_scroll(scroll)
  .selected_index(selected)
  .on_click((i, _, _) => log.push(i))
  .children([0, 1, 2, 3, 4].map(i => @kit.Tab::new("T\{i}").w(60.0)))
}

///|
test "滚动：放不下的标签可以用滚轮横向滚，位置夹在 0 到最大值之间；改选中项不动位置" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let selected = Ref(0)
    let root = () => {
      tabs_root(tabs_overflow_bar(scroll, selected.val), width=100.0)
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    assert_eq(scroll.viewport().width, 100.0)
    assert_eq(scroll.max_offset(), 200.0)
    assert_eq(scroll.item_count(), 5)
    assert_eq(scroll.offset(), 0.0)
    // 竖着的滚轮滚动标签条：和纵向滚动一样，delta 为负是往后滚
    tabs_wheel(t, 50.0, 16.0, -30.0)
    tabs_settle(t)
    assert_eq(scroll.offset(), 30.0)
    // 画面整体左移 30
    let t1 = scroll.item_bounds(1).unwrap()
    assert_eq(t1.x, 60.0)
    let shifted = tabs_quads_of(window, @kit.Theme::global().colors.tab_active)
    assert_true(shifted.iter().all(b => b.x < 100.0))
    // 滚过头夹在最大值，往回滚夹在 0
    tabs_wheel(t, 50.0, 16.0, -1000.0)
    tabs_settle(t)
    assert_eq(scroll.offset(), 200.0)
    tabs_wheel(t, 50.0, 16.0, 1000.0)
    tabs_settle(t)
    assert_eq(scroll.offset(), 0.0)
    // 改选中项、标签的内容，都不会改滚动位置
    scroll.scroll_to(100.0)
    tabs_settle(t)
    selected.val = 4
    tabs_settle(t)
    assert_eq(scroll.offset(), 100.0)
    // 想要的时候显式滚：整个标签都看得见
    scroll.scroll_to_item(0)
    assert_eq(scroll.offset(), 0.0)
    scroll.scroll_to_item(4)
    assert_eq(scroll.offset(), 200.0)
    // 标签条的宽度够用就不能滚
    let wide = () => tabs_root(tabs_overflow_bar(scroll, 0), width=400.0)
    t.mount_element(() => wide().into_any())
    tabs_settle(t)
    assert_eq(scroll.max_offset(), 0.0)
    assert_eq(scroll.offset(), 0.0)
  })
}

///|
test "滚动：点击被裁掉的标签，把它和旁边 32 像素的邻居一起滚进可见区域；最后一个标签滚到末端；滚过的位置在可视范围内" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _) = tabs_env(t)
    app.set_reduce_motion(true)
    let scroll = @kit.TabScroll::new()
    let log : Array[Int32] = []
    let root = () => tabs_root(tabs_overflow_bar(scroll, 0, log~), width=100.0)
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    // 标签 1 在 60 到 120，右边被裁掉：点它，标签 1 整个露出来，标签 2 露出 32
    t.tap_at({ x: 90.0, y: 16.0, })
    tabs_settle(t)
    assert_eq(log, [1])
    assert_eq(scroll.offset(), 52.0)
    let t1 = scroll.item_bounds(1).unwrap()
    let t2 = scroll.item_bounds(2).unwrap()
    assert_true(t1.x - 52.0 >= 0.0 && t1.right() - 52.0 <= 100.0)
    assert_eq(t2.x - 52.0, 68.0)
    // 点最后一个标签：滚到末端。滚到 160 时它在 240 到 300，屏幕上 80 到 140，
    // 右边被裁掉
    scroll.scroll_to(160.0)
    tabs_settle(t)
    t.tap_at({ x: 90.0, y: 16.0, })
    tabs_settle(t)
    assert_eq(log[log.length() - 1], 4)
    assert_eq(scroll.offset(), scroll.max_offset())
    // 已经完整可见的标签，点它不用动
    scroll.scroll_to(0.0)
    tabs_settle(t)
    t.tap_at({ x: 20.0, y: 16.0, })
    tabs_settle(t)
    assert_eq(scroll.offset(), 0.0)
  })
}

///|
test "滚动：点击后弹簧推着滚动，中途用滚轮就让给用户；再点一次又从头滚到位" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let root = () => tabs_root(tabs_overflow_bar(scroll, 0), width=100.0)
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    t.tap_at({ x: 90.0, y: 16.0, })
    t.redraw()
    t.pump(ms=40.0)
    t.redraw()
    let moving = scroll.offset()
    assert_true(moving > 0.0 && moving < 52.0)
    // 用户滚轮：滚轮改的位置，弹簧不再拉回去
    tabs_wheel(t, 50.0, 16.0, 10.0)
    let manual = scroll.offset()
    assert_true(manual < moving)
    for _ in 0..<30 {
      t.pump(ms=16.0)
      t.redraw()
    }
    assert_eq(scroll.offset(), manual)
    // 再点一次：一路滚到位
    t.tap_at({ x: 90.0 - manual, y: 16.0, })
    for _ in 0..<80 {
      t.pump(ms=16.0)
      t.redraw()
    }
    assert_eq(scroll.offset(), 52.0)
  })
}

///|
test "几个 flex_1 的标签平分标签条的宽度，两端只剩标签栏自己的内边距" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    for variant in [@kit.TabVariant::Tab, Outline, Segmented, Pill, Underline] {
      let scroll = @kit.TabScroll::new()
      let root = () => {
        tabs_root(
          @kit.TabBar::new(
            "flex-\{variant is Tab}\{variant is Outline}\{variant is Segmented}\{variant is Pill}",
          )
          .with_variant(variant)
          .w_full()
          .track_scroll(scroll)
          .selected_index(0)
          .children([@kit.Tab::new("A").flex_1(), @kit.Tab::new("B").flex_1()]),
          width=200.0,
        )
      }
      t.mount_element(() => root().into_any())
      tabs_settle(t)
      let first = scroll.item_bounds(0).unwrap()
      let second = scroll.item_bounds(1).unwrap()
      assert_eq(first.width, second.width)
      // 只剩标签栏自己的内边距
      assert_eq(first.x, 200.0 - second.right())
      assert_true(second.right() >= 196.0)
    }
  })
}

///|
/// 一个 16 x 16 的块，画出来后把位置记在 `slot` 里。
fn tabs_tracked(slot : Ref[@scene.Bounds?]) -> @ui.Canvas {
  @ui.canvas((bounds, _) => slot.val = Some(bounds)).w(16.0).h(16.0)
}

///|
test "最大宽度：太长的文字被截短，标签不超过上限；短标签不受影响；只有图标的标签不受限制；前缀和后缀保持原大小" {
  let long = "Account Settings & Preferences Account Settings"
  let variants = [
    @kit.TabVariant::Tab,
    Outline,
    Pill,
    Segmented,
    Underline,
    Folder,
  ]
  for variant in variants {
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let (_, _) = tabs_env(t)
      let width_of = (label : String, max_width : Float?) => {
        let scroll = @kit.TabScroll::new()
        let root = () => {
          let bar = @kit.TabBar::new("cap")
            .with_variant(variant)
            .w(600.0)
            .track_scroll(scroll)
            .selected_index(0)
            .children([@kit.Tab::new(label)])
          if max_width is Some(max) {
            bar.max_width(max) |> ignore
          }
          tabs_root(bar, width=600.0)
        }
        t.mount_element(() => root().into_any())
        tabs_settle(t)
        scroll.item_bounds(0).unwrap().width
      }
      // 短标签：有没有上限，宽度都一样
      assert_eq(width_of("Go", None), width_of("Go", Some(200.0)))
      // 长标签：不设上限很宽，设了就不超过
      let uncapped = width_of(long, None)
      assert_true(uncapped > 120.0)
      assert_true(width_of(long, Some(120.0)) <= 120.0)
    })
  }
  // 前缀、后缀保持原大小，留在标签里面，文字让步
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let prefix : Ref[@scene.Bounds?] = Ref(None)
    let suffix : Ref[@scene.Bounds?] = Ref(None)
    let root = () => {
      tabs_root(
        @kit.TabBar::new("cap-slots")
        .segmented()
        .w(600.0)
        .track_scroll(scroll)
        .max_width(140.0)
        .children([
          @kit.Tab::new(long)
          .prefix(tabs_tracked(prefix))
          .suffix(tabs_tracked(suffix)),
        ]),
        width=600.0,
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    let tab = scroll.item_bounds(0).unwrap()
    let p = prefix.val.unwrap()
    let s = suffix.val.unwrap()
    assert_true(tab.width <= 140.0)
    assert_eq(p.width, 16.0)
    assert_eq(s.width, 16.0)
    assert_true(s.right() <= tab.right())
    // 后缀在文字后面，没有被挤到前面去
    assert_true(s.x > tab.x + tab.width / 2.0)
    assert_true(p.x < tab.x + tab.width / 2.0)
    // 只有图标的标签：多窄的上限都不管
    let icon_width = (max_width : Float?) => {
      let scroll = @kit.TabScroll::new()
      let root = () => {
        let bar = @kit.TabBar::new("cap-icon")
          .w(600.0)
          .track_scroll(scroll)
          .children([@kit.Tab::empty().icon(Eye)])
        if max_width is Some(max) {
          bar.max_width(max) |> ignore
        }
        tabs_root(bar, width=600.0)
      }
      t.mount_element(() => root().into_any())
      tabs_settle(t)
      scroll.item_bounds(0).unwrap().width
    }
    let natural = icon_width(None)
    assert_true(natural > 16.0)
    assert_eq(icon_width(Some(16.0)), natural)
  })
}

///|
test "标签的前缀、内容、后缀按顺序排；全局布局方向是右到左时前缀在右、后缀在左（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _) = tabs_env(t)
    let prefix : Ref[@scene.Bounds?] = Ref(None)
    let child : Ref[@scene.Bounds?] = Ref(None)
    let suffix : Ref[@scene.Bounds?] = Ref(None)
    let scroll = @kit.TabScroll::new()
    let root = () => {
      tabs_root(
        @kit.TabBar::new("order")
        .w(320.0)
        .track_scroll(scroll)
        .children([
          @kit.Tab::empty()
          .prefix(tabs_tracked(prefix))
          .child(tabs_tracked(child))
          .suffix(tabs_tracked(suffix)),
        ]),
        width=320.0,
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    assert_true(prefix.val.unwrap().x < child.val.unwrap().x)
    assert_true(child.val.unwrap().x < suffix.val.unwrap().x)
    @ui.LayoutDirection::set_global(Rtl, app)
    tabs_settle(t)
    assert_true(prefix.val.unwrap().x > child.val.unwrap().x)
    assert_true(child.val.unwrap().x > suffix.val.unwrap().x)
    // 改回从左往右
    @ui.LayoutDirection::set_global(Ltr, app)
    tabs_settle(t)
    assert_true(prefix.val.unwrap().x < child.val.unwrap().x)
  })
}

///|
test "右到左的标签栏：标签从右边排起，有后缀时后缀在最左（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _) = tabs_env(t)
    @ui.LayoutDirection::set_global(Rtl, app)
    let scroll = @kit.TabScroll::new()
    let suffix : Ref[@scene.Bounds?] = Ref(None)
    let with_suffix = Ref(false)
    let focused : Array[Int32] = []
    let root = () => {
      let bar = @kit.TabBar::new("rtl")
        .w(400.0)
        .track_scroll(scroll)
        .selected_index(0)
        .on_click((i, _, _) => focused.push(i))
        .children([@kit.Tab::new("A"), @kit.Tab::new("B"), @kit.Tab::new("C")])
      if with_suffix.val {
        bar.suffix(tabs_tracked(suffix)) |> ignore
      }
      tabs_root(bar, width=400.0)
    }
    for has_suffix in [false, true] {
      with_suffix.val = has_suffix
      t.mount_element(() => root().into_any())
      tabs_settle(t)
      let first = scroll.item_bounds(0).unwrap()
      let second = scroll.item_bounds(1).unwrap()
      assert_true(second.right() <= first.x)
      // 第一个标签靠着右边（起始侧）
      assert_true(first.right() > 360.0)
      if has_suffix {
        assert_true(
          suffix.val.unwrap().right() <= scroll.item_bounds(2).unwrap().x,
        )
      }
    }
  })
}

///|
test "全局布局方向是右到左时，标签栏里的左方向键是下一个、右方向键是上一个（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _) = tabs_env(t)
    @ui.LayoutDirection::set_global(Rtl, app)
    let log : Array[Int32] = []
    let root = () => {
      tabs_root(
        @kit.TabBar::new("rtl-keys")
        .w(400.0)
        .selected_index(0)
        .on_click((i, _, _) => log.push(i))
        .children([@kit.Tab::new("A"), @kit.Tab::new("B"), @kit.Tab::new("C")]),
      )
    }
    t.mount_element(() => root().into_any())
    t.press("tab")
    t.redraw()
    t.press("left")
    t.redraw()
    t.press("enter")
    t.press("right")
    t.redraw()
    t.press("enter")
    assert_eq(log, [1, 0])
    // 方向在按键时读：改回从左往右，左方向键又是上一个
    @ui.LayoutDirection::set_global(Ltr, app)
    t.redraw()
    t.press("left")
    t.redraw()
    t.press("enter")
    assert_eq(log, [1, 0, 2])
  })
}

///|
test "右到左的标签栏：前缀在最右，菜单按钮和后缀依次在标签条的左边；菜单往按钮的另一侧展开" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window) = tabs_env(t)
    @ui.LayoutDirection::set_global(Rtl, app)
    let scroll = @kit.TabScroll::new()
    let prefix : Ref[@scene.Bounds?] = Ref(None)
    let suffix : Ref[@scene.Bounds?] = Ref(None)
    let popover = @kit.Theme::global().colors.popover
    let root = () => {
      tabs_root(
        @kit.TabBar::new("rtl-parts")
        .w(300.0)
        .menu(true)
        .track_scroll(scroll)
        .prefix(tabs_tracked(prefix))
        .suffix(tabs_tracked(suffix))
        .children([@kit.Tab::new("A"), @kit.Tab::new("B")]),
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    let p = prefix.val.unwrap()
    let s = suffix.val.unwrap()
    let viewport = scroll.viewport()
    // 前缀贴着右边，标签条在它左边，后缀在最左边
    assert_true(p.right() > 290.0)
    assert_true(viewport.right() <= p.x + 0.5)
    assert_true(s.right() <= viewport.x)
    assert_true(s.x < 10.0)
    // 菜单按钮夹在标签条和后缀之间：点它就打开菜单，菜单在按钮下方，贴着按钮的左边
    let closed = tabs_quads_of(window, popover).length()
    let button_x = (s.right() + viewport.x) / 2.0
    t.tap_at({ x: button_x, y: 16.0, })
    tabs_settle(t)
    let menus = tabs_quads_of(window, popover).filter(b => b.y >= 20.0)
    assert_eq(tabs_quads_of(window, popover).length(), closed + 1)
    assert_eq(menus.length(), 1)
    // 从左往右时菜单右边和按钮右边对齐，往左伸；右到左时镜像：左边对齐，往右伸
    assert_true(menus[0].x >= s.right() - 1.0)
  })
}

///|
test "右到左的折叠夹：分隔线在标签的左边（结束侧）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window) = tabs_env(t)
    @ui.LayoutDirection::set_global(Rtl, app)
    let scroll = @kit.TabScroll::new()
    let theme = @kit.Theme::global()
    let root = () => {
      tabs_root(
        @kit.TabBar::new("rtl-folder")
        .folder()
        .w(300.0)
        .track_scroll(scroll)
        .children([tabs_block(), tabs_block(), tabs_block()])
        .selected_index(0),
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    // 选中的是第 0 个（最右），第 1、2 个之间有一条分隔线，在第 1 个的左边
    let t1 = scroll.item_bounds(1).unwrap()
    let separators = tabs_quads_of(window, theme.colors.border).filter(b => {
      b.width == 1.0 && b.height == 16.0
    })
    assert_eq(separators.length(), 1)
    assert_true(separators[0].x < t1.x)
    assert_true(separators[0].x > t1.x - 4.0)
  })
}

///|
test "悬停：描边、胶囊样式的未选中标签悬停时换底色，选中的、禁用的不变" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let theme = @kit.Theme::global()
    for
      case in [
        (@kit.TabVariant::Outline, theme.tokens.secondary_hover.color),
        (Pill, theme.tokens.secondary.color),
      ] {
      let (variant, color) = case
      let scroll = @kit.TabScroll::new()
      let root = () => {
        tabs_root(
          @kit.TabBar::new("hover")
          .with_variant(variant)
          .w(300.0)
          .track_scroll(scroll)
          .selected_index(0)
          .children([
            @kit.Tab::new("A"),
            @kit.Tab::new("B"),
            @kit.Tab::new("C").disabled(true),
          ]),
        )
      }
      t.mount_element(() => root().into_any())
      tabs_settle(t)
      assert_eq(tabs_quads_of(window, color).length(), 0)
      let b = scroll.item_bounds(1).unwrap()
      t.hover_at({ x: b.x + 5.0, y: b.y + 5.0, })
      t.redraw()
      let hovered = tabs_quads_of(window, color)
      assert_eq(hovered.length(), 1)
      assert_eq(hovered[0].x, b.x)
      // 悬停在选中的、禁用的标签上：没有这层底色
      let a = scroll.item_bounds(0).unwrap()
      t.hover_at({ x: a.x + 5.0, y: a.y + 5.0, })
      t.redraw()
      assert_eq(tabs_quads_of(window, color).length(), 0)
      let c = scroll.item_bounds(2).unwrap()
      t.hover_at({ x: c.x + 5.0, y: c.y + 5.0, })
      t.redraw()
      assert_eq(tabs_quads_of(window, color).length(), 0)
    }
  })
}

///|
test "没有选中项时，Tab 进入标签栏落在第一个没禁用的标签上" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let log : Array[Int32] = []
    let root = () => {
      @ui.div().child(
        @kit.TabBar::new("none")
        .w(300.0)
        .selected_index(-1)
        .on_click((i, _, _) => log.push(i))
        .children([
          @kit.Tab::new("A").disabled(true),
          @kit.Tab::new("B"),
          @kit.Tab::new("C"),
        ]),
      )
    }
    t.mount_element(() => root().into_any())
    t.press("tab")
    t.redraw()
    t.press("enter")
    assert_eq(log, [1])
  })
}

///|
test "样式：选中、禁用的标签按各自样式取主题令牌的颜色" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let theme = @kit.Theme::global()
    let c = theme.colors
    let bar = (variant : @kit.TabVariant, selected : Int32, disabled : Bool) => {
      tabs_root(
        @kit.TabBar::new(
          "style-\{variant is Tab}\{variant is Outline}\{variant is Pill}\{disabled}",
        )
        .with_variant(variant)
        .w(300.0)
        .selected_index(selected)
        .children([@kit.Tab::new("A").disabled(disabled), @kit.Tab::new("B")]),
      )
    }
    // 浏览器式：选中的标签用 `tab_active` 的底色，左右各一条 `border` 色的边
    t.mount_element(() => bar(Tab, 0, false).into_any())
    let selected = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.background == Solid(c.tab_active))
      .collect()
    assert_eq(selected.length(), 1)
    assert_eq(selected[0].border_widths.left, 1.0)
    assert_eq(selected[0].border_widths.right, 1.0)
    assert_eq(selected[0].border_widths.top, 0.0)
    assert_eq(selected[0].border_color, c.border)
    // 描边：选中的描边是主色，别的是 `border` 色，都是 1 像素的圆角矩形
    t.mount_element(() => bar(Outline, 1, false).into_any())
    let outlines = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.border_widths.top == 1.0)
      .map(q => q.border_color)
      .collect()
    assert_eq(outlines, [c.border, c.primary])
    // 胶囊：禁用的选中标签用半透明的主色，不画不透明的主色
    t.mount_element(() => bar(Pill, 0, true).into_any())
    tabs_settle(t)
    assert_eq(tabs_quads_of(window, c.primary).length(), 0)
    assert_eq(tabs_quads_of(window, c.primary.opacity(0.5)).length(), 1)
    t.pump_and_settle()
  })
}

///|
test "选中的标签禁用时，有滑动指示器的样式画完就停下，不再一直请求下一帧" {
  for variant in [@kit.TabVariant::Pill, Segmented, Underline] {
    kit_run(motion=true, fonts=Empty, t => {
      t.mount_element(() => {
        tabs_root(
          @kit.TabBar::new("idle")
          .with_variant(variant)
          .selected_index(0)
          .children([@kit.Tab::new("A").disabled(true), @kit.Tab::new("B")]),
        ).into_any()
      })
      t.pump_and_settle(timeout=1000.0)
      assert_true(t.window().next_frame_at() is None)
    })
  }
}

///|
test "标签数量变化：关掉选中的标签、关到没有标签，滚动位置收回范围内，不出错" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let count = Ref(5)
    let selected = Ref(4)
    let root = () => {
      tabs_root(
        @kit.TabBar::new("closing")
        .segmented()
        .w_full()
        .track_scroll(scroll)
        .selected_index(selected.val)
        .children(Array::makei(count.val, i => @kit.Tab::new("T\{i}").w(60.0))),
        width=100.0,
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    scroll.scroll_to(scroll.max_offset())
    let before = scroll.offset()
    assert_true(before > 0.0)
    count.val = 4
    selected.val = 3
    tabs_settle(t)
    assert_eq(scroll.item_count(), 4)
    assert_true(scroll.offset() <= scroll.max_offset())
    assert_true(scroll.offset() < before)
    // 缩到放得下：位置回到 0
    count.val = 1
    selected.val = 0
    tabs_settle(t)
    assert_eq(scroll.max_offset(), 0.0)
    assert_eq(scroll.offset(), 0.0)
    // 没有标签、选中项也越界
    count.val = 0
    selected.val = 3
    tabs_settle(t)
    assert_eq(scroll.item_count(), 0)
  })
}

///|
test "滚动：键盘把焦点移到被裁掉的标签上时，标签条跟着滚过去" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _) = tabs_env(t)
    app.set_reduce_motion(true)
    let scroll = @kit.TabScroll::new()
    let root = () => tabs_root(tabs_overflow_bar(scroll, 0), width=100.0)
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    t.press("tab")
    tabs_settle(t)
    assert_eq(scroll.offset(), 0.0)
    // End：焦点到最后一个标签，滚到末端
    t.press("end")
    tabs_settle(t)
    assert_eq(scroll.offset(), 200.0)
    // Home：回到第一个，滚回开头
    t.press("home")
    tabs_settle(t)
    assert_eq(scroll.offset(), 0.0)
    // 向右一格：标签 1 露出来，连同旁边 32 像素
    t.press("right")
    tabs_settle(t)
    assert_eq(scroll.offset(), 52.0)
  })
}

///|
test "折叠夹：选中标签的底按 `tab.active.background` 令牌画，渐变的令牌画成带渐变的路径精灵；浏览器式的底色也用同一个令牌" {
  let theme = @kit.Theme::global()
  let restore = () => {
    theme.apply_config(@kit.ThemeConfig::default_dark())
    theme.apply_config(@kit.ThemeConfig::default_light())
  }
  defer restore()
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let folder = () => {
      tabs_root(
        @kit.TabBar::new("folder-fill")
        .folder()
        .w(300.0)
        .children([tabs_block(), tabs_block()])
        .selected_index(0),
      )
    }
    let browser = () => {
      tabs_root(
        @kit.TabBar::new("tab-fill")
        .w(300.0)
        .children([tabs_block(), tabs_block()])
        .selected_index(0),
      )
    }
    // 纯色令牌：画成单色精灵，没有路径精灵
    t.mount_element(() => folder().into_any())
    tabs_settle(t)
    assert_eq(window.scene().path_sprites().length(), 0)
    let solid = window.scene().sprites()
    assert_eq(solid.length(), 1)
    assert_eq(solid[0].color, theme.colors.tab_active)
    // 渐变令牌
    let from = parsed("#4F46E5")
    let to = parsed("#06B6D4")
    let gradient = @scene.linear_gradient(
      135.0,
      @scene.linear_color_stop(from, 0.0),
      @scene.linear_color_stop(to, 1.0),
    )
    theme.apply_config(
      @kit.ThemeConfig::new("tab-gradient", Light, {
        "tab.active.background": "linear-gradient(135deg, #4F46E5, #06B6D4)",
      }),
    )
    assert_eq(theme.tokens.tab_active.background, gradient)
    tabs_settle(t)
    let sprites = window.scene().path_sprites()
    assert_eq(sprites.length(), 1)
    assert_eq(sprites[0].background, gradient)
    assert_eq(window.scene().sprites().length(), 0)
    // 浏览器式：选中标签的矩形底也是这个渐变
    t.mount_element(() => browser().into_any())
    tabs_settle(t)
    let filled = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.background == gradient)
      .count()
    assert_eq(filled, 1)
  })
}

///|
/// 带菜单按钮的标签栏：两个标签、240 像素宽，菜单按钮在最右端。标签的点击处理
/// 把 "tab 文字" 和收到的点击事件记下来；`group_handler` 时标签栏也有点击处理。
fn tabs_menu_root(
  group_handler : Bool,
  log : Array[String],
  events : Array[@ui.ClickEvent],
) -> @ui.Div {
  let tab = (label : String) => {
    @kit.Tab::new(label).on_click((event, _, _) => {
      log.push("tab \{label}")
      events.push(event)
    })
  }
  let bar = @kit.TabBar::new("menu-tabs")
    .w(240.0)
    .menu(true)
    .child(tab("First"))
    .child(tab("Second"))
  if group_handler {
    bar.on_click((ix, _, _) => log.push("bar \{ix}")) |> ignore
  }
  @ui.div().size_full().child(bar)
}

///|
/// 打开菜单（点最右端的按钮），选中第一项并停在它上面；再用 `activate` 激活。
fn tabs_open_menu(t : @testing.Tester, root : () -> @ui.Div) -> Unit {
  t.mount_element(() => root().into_any())
  // 菜单按钮是 240 像素宽的标签栏里最后的东西
  t.tap_at({ x: 232.0, y: 16.0, })
  tabs_settle(t)
  t.press("down")
  tabs_settle(t)
}

///|
test "标签菜单：没有标签栏的点击处理时，选菜单项调用标签自己的处理（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let log : Array[String] = []
    let events : Array[@ui.ClickEvent] = []
    let root = () => tabs_menu_root(false, log, events)
    tabs_open_menu(t, root)
    t.press("enter")
    tabs_settle(t)
    assert_eq(log, ["tab First"])
  })
}

///|
test "标签菜单：有标签栏的点击处理时优先调用它，不调用标签自己的（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let log : Array[String] = []
    let events : Array[@ui.ClickEvent] = []
    let root = () => tabs_menu_root(true, log, events)
    tabs_open_menu(t, root)
    t.press("enter")
    tabs_settle(t)
    assert_eq(log, ["bar 0"])
  })
}

///|
test "标签菜单：鼠标点菜单项时标签收到原来的鼠标位置和修饰键；键盘选中时收到一次键盘激活（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let log : Array[String] = []
    let events : Array[@ui.ClickEvent] = []
    let root = () => tabs_menu_root(false, log, events)
    tabs_open_menu(t, root)
    // 选中的第一项画着强调色的底：它的中心就是第一项的中心
    let accent = @kit.Theme::global().tokens.accent.background
    // 菜单按钮打开时也画成选中的样子（同一个强调色），菜单项在标签条下面
    let lit = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.background == accent && q.bounds.y >= 26.0)
      .collect()
    assert_eq(lit.length(), 1)
    let b = lit[0].bounds
    let center : @ui.Point = {
      x: b.x + b.width / 2.0,
      y: b.y + b.height / 2.0,
    }
    let shift : @ui.Modifiers = {
      control: false,
      alt: false,
      shift: true,
      platform: false,
    }
    t.tap_at(center, modifiers=shift)
    assert_eq(log, ["tab First"])
    assert_eq(events.length(), 1)
    assert_true(events[0].modifiers.shift)
    assert_eq(events[0].position, center)
    // 键盘：回车选中，同样调用一次，没有鼠标位置
    kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
      let log2 : Array[String] = []
      let events2 : Array[@ui.ClickEvent] = []
      let root2 = () => tabs_menu_root(false, log2, events2)
      tabs_open_menu(t, root2)
      t.press("enter")
      tabs_settle(t)
      assert_eq(log2, ["tab First"])
      assert_eq(events2.length(), 1)
      assert_false(events2[0].modifiers.shift)
    })
  })
}

///|
test "标签菜单：菜单没有打开时不画菜单；菜单按钮不开 menu 就没有，开了留在标签条后面" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let theme = @kit.Theme::global()
    let scroll = @kit.TabScroll::new()
    let popover = theme.colors.popover
    let root = (menu : Bool) => {
      @ui.div()
      .size_full()
      .child(
        @kit.TabBar::new("menu-button")
        .w(240.0)
        .menu(menu)
        .track_scroll(scroll)
        .children([@kit.Tab::new("First"), @kit.Tab::new("Second")]),
      )
    }
    t.mount_element(() => root(false).into_any())
    tabs_settle(t)
    let without = scroll.viewport().width
    assert_eq(without, 240.0)
    t.mount_element(() => root(true).into_any())
    tabs_settle(t)
    // 按钮占了位置，也在标签后面留了 12 像素的空白
    assert_true(scroll.viewport().width < without)
    // 浏览器式的选中标签也是 popover 同色（都是白底），所以数打开前后的差
    let closed = tabs_quads_of(window, popover).length()
    // 点按钮：菜单在按钮下面打开，画在标签条外面
    t.tap_at({ x: 232.0, y: 16.0, })
    tabs_settle(t)
    let opened = tabs_quads_of(window, popover)
    assert_eq(opened.length(), closed + 1)
    // 按钮（20 像素高）在 32 像素高的标签条里居中，菜单在它下面 4 像素：y = 30
    let menus = opened.filter(b => b.y >= 26.0)
    assert_eq(menus.length(), 1)
    // 菜单右边和按钮右边对齐（右对齐）
    assert_true(menus[0].right() <= 240.0 + 0.5)
  })
}

///|
test "标签菜单：选一个被裁掉的标签，标签条滚到它；菜单项多了在菜单里滚动" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _) = tabs_env(t)
    app.set_reduce_motion(true)
    let scroll = @kit.TabScroll::new()
    let log : Array[Int32] = []
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.TabBar::new("menu-scroll")
        .w(100.0)
        .menu(true)
        .track_scroll(scroll)
        .selected_index(0)
        .on_click((ix, _, _) => log.push(ix))
        .children([0, 1, 2, 3, 4].map(i => @kit.Tab::new("T\{i}").w(60.0))),
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    assert_eq(scroll.offset(), 0.0)
    // 最后一个标签在可视范围外
    let last = scroll.item_bounds(4).unwrap()
    assert_true(last.right() > scroll.viewport().right())
    t.tap_at({ x: 92.0, y: 16.0, })
    tabs_settle(t)
    // 往下走到第五项再回车
    for _ in 0..<5 {
      t.press("down")
    }
    t.press("enter")
    tabs_settle(t)
    assert_eq(log, [4])
    assert_true(scroll.offset() > 0.0)
    assert_true(
      last.right() - scroll.offset() <= scroll.viewport().right() + 0.5,
    )
  })
}

///|
test "标签菜单：禁用的标签对应的菜单项不能选，键盘跳过它" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let log : Array[Int32] = []
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.TabBar::new("menu-disabled")
        .w(240.0)
        .menu(true)
        .on_click((ix, _, _) => log.push(ix))
        .children([
          @kit.Tab::new("A"),
          @kit.Tab::new("B").disabled(true),
          @kit.Tab::new("C"),
        ]),
      )
    }
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 232.0, y: 16.0, })
    tabs_settle(t)
    t.press("down")
    t.press("down")
    t.press("enter")
    tabs_settle(t)
    assert_eq(log, [2])
  })
}

///|
/// 三个标签的标签栏，右键菜单里有一项“关闭”，选它记下被点的标签的下标。
fn tabs_context_root(
  scroll : @kit.TabScroll,
  closed : Array[Int32],
  clicks : Array[Int32],
) -> @ui.Div {
  @ui.div()
  .size_full()
  .child(
    @kit.TabBar::new("context-tabs")
    .w(300.0)
    .track_scroll(scroll)
    .on_click((ix, _, _) => clicks.push(ix))
    .context_menu((ix, menu, _, _) => {
      menu.item(
        @kit.PopupMenuItem::new("Close").on_click((_, _, _) => closed.push(ix)),
      )
    })
    .children([
      @kit.Tab::new("First"),
      @kit.Tab::new("Second"),
      @kit.Tab::new("Third").disabled(true),
    ]),
  )
}

///|
test "标签右键菜单：右键点哪个标签，就打开为它构造的菜单，选项只对这个标签起作用（移植自 gpui-kit）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let closed : Array[Int32] = []
    let clicks : Array[Int32] = []
    let root = () => tabs_context_root(scroll, closed, clicks)
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    let second = scroll.item_bounds(1).unwrap()
    let press = pt(
      second.x + second.width / 2.0,
      second.y + second.height / 2.0,
    )
    t.tap_at(press, button=Right)
    tabs_settle(t)
    // 菜单左上角贴着鼠标，第一项在它下面
    let item = pt(press.x + 30.0, press.y + 17.0)
    t.hover_at({ x: item.x, y: item.y, })
    t.tap_at({ x: item.x, y: item.y, })
    tabs_settle(t)
    assert_eq(closed, [1])
    // 右键没有当成点击标签
    assert_eq(clicks, [])
  })
}

///|
test "标签右键菜单：每个标签（包括禁用的）有各自的菜单；Shift+F10 在获得焦点的标签上打开它的菜单" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, _) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let closed : Array[Int32] = []
    let clicks : Array[Int32] = []
    let root = () => tabs_context_root(scroll, closed, clicks)
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    // 禁用的第三个标签：右键也有菜单
    let third = scroll.item_bounds(2).unwrap()
    let press = pt(third.x + 5.0, third.y + 5.0)
    t.tap_at(press, button=Right)
    tabs_settle(t)
    t.press("down")
    t.press("enter")
    tabs_settle(t)
    assert_eq(closed, [2])
    // 键盘：Tab 聚焦到选中的（第一个）标签，Shift+F10 打开它的菜单，选一项
    closed.clear()
    t.press("tab")
    tabs_settle(t)
    t.press("shift-f10")
    tabs_settle(t)
    t.press("down")
    t.press("enter")
    tabs_settle(t)
    assert_eq(closed, [0])
  })
}

///|
test "标签右键菜单：构造出来的菜单是空的就不打开" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window) = tabs_env(t)
    let scroll = @kit.TabScroll::new()
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.TabBar::new("empty-menu")
        .w(300.0)
        .track_scroll(scroll)
        .context_menu((_, menu, _, _) => menu)
        .children([@kit.Tab::new("First")]),
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    let popover = @kit.Theme::global().colors.popover
    let before = tabs_quads_of(window, popover).length()
    let b = scroll.item_bounds(0).unwrap()
    window.dispatch_mouse_event(
      Down({
        button: Right,
        position: pt(b.x + 5.0, b.y + 5.0),
        modifiers: @ui.Modifiers::none(),
      }),
    )
    tabs_settle(t)
    assert_eq(tabs_quads_of(window, popover).length(), before)
  })
}

///|
/// 每个矩形、每个单色精灵（文字）在绘制顺序里的位置：越大画得越晚，盖在前面的上面。
fn tabs_paint_order(window : @ui.Window) -> (Array[Int32], Array[Int32]) {
  let scene = window.scene()
  let quads = Array::make(scene.quads().length(), 0)
  let sprites = Array::make(scene.sprites().length(), 0)
  let mut order = 0
  for batch in scene.batches() {
    for i in batch.start..<(batch.start + batch.len) {
      match batch.kind {
        Quad => quads[i] = order
        MonochromeSprite(_) => sprites[i] = order
        _ => ()
      }
      order += 1
    }
  }
  (quads, sprites)
}

///|
test "指示器压在选中的标签后面：选中的不是第一个标签时，文字也画在指示器之后，左到右、右到左一样（分段、胶囊）" {
  // 方块测试字体：文字要出图
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let (app, window) = tabs_env(t)
    let theme = @kit.Theme::global()
    // 出问题的情形：`方向/样式/选中的下标`
    let broken : Array[String] = []
    for rtl in [false, true] {
      @ui.LayoutDirection::set_global(if rtl { Rtl } else { Ltr }, app)
      for
        case in [
          (@kit.TabVariant::Segmented, theme.tokens.background.color),
          (Pill, theme.tokens.primary.color),
        ] {
        let (variant, indicator_color) = case
        for selected in [0, 1, 2] {
          let scroll = @kit.TabScroll::new()
          let root = () => {
            tabs_root(
              @kit.TabBar::new("order-\{rtl}-\{indicator_color.r}")
              .with_variant(variant)
              .w(300.0)
              .track_scroll(scroll)
              .children([
                @kit.Tab::new("A"),
                @kit.Tab::new("B"),
                @kit.Tab::new("C"),
              ])
              .selected_index(selected),
            )
          }
          // 先在第 0 个上落定，再换到选中的，让弹簧走完
          t.mount_element(() => root().into_any())
          tabs_settle(t)
          t.pump(ms=3000.0)
          tabs_settle(t)
          let name = "\{if rtl { "rtl" } else { "ltr" }}/\{if variant == Segmented { "segmented" } else { "pill" }}/\{selected}"
          let tab = scroll.item_bounds(selected).unwrap()
          let (quad_order, sprite_order) = tabs_paint_order(window)
          // 指示器：底色是指示器的颜色、落在选中标签范围内的矩形，取画得最晚的
          let mut indicator_at = -1
          for i, q in window.scene().quads() {
            let b = tabs_screen(q)
            if q.background == Solid(indicator_color) &&
              b.x >= tab.x - 1.0 &&
              b.right() <= tab.right() + 1.0 &&
              b.height > 12.0 {
              indicator_at = indicator_at.max(quad_order[i])
            }
          }
          if indicator_at < 0 {
            broken.push("\{name}: 没有指示器")
          }
          // 选中标签里的文字：恰好一个，画在指示器之后
          let mut texts = 0
          for i, s in window.scene().sprites() {
            let b = s.transform.map_bounds(s.bounds)
            if b.x >= tab.x - 1.0 &&
              b.right() <= tab.right() + 1.0 &&
              b.y >= tab.y - 1.0 &&
              b.bottom() <= tab.bottom() + 1.0 {
              texts += 1
              if sprite_order[i] < indicator_at {
                broken.push("\{name}: 文字被指示器盖住")
              }
            }
          }
          if texts != 1 {
            broken.push("\{name}: 选中标签里有 \{texts} 个文字")
          }
        }
      }
    }
    assert_eq(broken, [])
  })
}

///|
test "右到左：在末尾加一个标签，指示器跟着选中的标签，不会因为挂载的标签换了而滑动一段" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window) = tabs_env(t)
    @ui.LayoutDirection::set_global(Rtl, app)
    let theme = @kit.Theme::global()
    let scroll = @kit.TabScroll::new()
    let count = Ref(3)
    let root = () => {
      let tabs = []
      for i in 0..<count.val {
        tabs.push(@kit.Tab::new("T\{i}"))
      }
      tabs_root(
        @kit.TabBar::new("grow")
        .segmented()
        .w(300.0)
        .track_scroll(scroll)
        .children(tabs)
        .selected_index(0),
      )
    }
    t.mount_element(() => root().into_any())
    tabs_settle(t)
    t.pump(ms=3000.0)
    tabs_settle(t)
    let indicator = () => {
      let found = tabs_quads_of(window, theme.tokens.background.color)
      found.filter(b => b.height > 12.0 && b.width < 120.0)
    }
    let before = indicator()
    assert_eq(before.length(), 1)
    // 加一个标签，每帧只走 16 毫秒：指示器每一帧都该在选中的标签上
    count.val = 4
    for _ in 0..<12 {
      t.pump(ms=16.0)
      t.redraw()
      let tab = scroll.item_bounds(0).unwrap()
      let found = indicator()
      assert_eq(found.length(), 1)
      assert_true((found[0].x - tab.x).abs() < 1.5)
      assert_true((found[0].width - tab.width).abs() < 1.5)
    }
  })
}
