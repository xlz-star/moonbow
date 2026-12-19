// 滑块的行为测试。值由指针在轨道上的位置决定，所以按下、拖动、点击都按坐标给出：
// 轨道占满根元素的宽度，横向滑块纵坐标 12 在轨道上。

///|
/// 在组件测试环境里跑 `body`：动态效果开着、不加载字体（文字不占地方）。
fn slider_run(body : (@testing.Tester) -> Unit raise) -> Unit raise {
  kit_run(motion=true, fonts=Empty, body)
}

///|
/// 在 (`x`, `y`) 按下，再小动到 (`x2`, `y`)：指针离开按下的点超过 2 像素才算开始
/// 拖动，开始的这一下不报告，接着的移动才按指针位置取值。
fn slider_press(
  t : @testing.Tester,
  x : Float,
  y : Float,
  start_x~ : Float = x,
  start_y~ : Float = y,
) -> @testing.TestGesture {
  let gesture = t.start_gesture({ x, y, })
  if start_x != x || start_y != y {
    gesture.move_to({ x: start_x, y: start_y, })
  }
  gesture
}

///|
/// 每个事件：`change 值` 或 `release 值`，范围的写成 `change 起..终`。
/// `value`、`range` 给出时像真正的调用方那样保存报告的值：界面每一帧都会重画，
/// 滑块的值从参数来，不保存的话重画后回到原来的值。
fn slider_events(
  slider : @kit.Slider,
  log : Array[String],
  value? : Ref[Double],
  range? : Ref[(Double, Double)],
) -> @kit.Slider {
  slider
  .on_change((v, _, _) => {
    log.push("change \{v}")
    if value is Some(value) {
      value.val = v
    }
  })
  .on_release((v, _, _) => log.push("release \{v}"))
  .on_range_change((a, b, _, _) => {
    log.push("change \{a}..\{b}")
    if range is Some(range) {
      range.val = (a, b)
    }
  })
  .on_range_release((a, b, _, _) => log.push("release \{a}..\{b}"))
}

///|
/// 100 像素宽的根元素里放一个滑块。
fn slider_root(slider : @kit.Slider, width~ : Float = 100.0) -> @ui.Div {
  @ui.div().w(width).child(slider)
}

///|
/// 挂上 `root` 画的界面：每次重画都重新调用它。
fn slider_show(t : @testing.Tester, root : () -> @ui.Div) -> Unit {
  t.mount_element(() => root().into_any())
}

///|
test "滑块：在轨道上按下就取那个位置的值，按住拖动持续更新，松开时提交一次；值夹在范围内" {
  slider_run(t => {
    let log : Array[String] = []
    let value = Ref(0.0)
    slider_show(t, () => {
      slider_root(
        slider_events(@kit.Slider::new("s").value(value.val), log, value~),
      )
    })
    let drag = slider_press(t, 30.0, 12.0, start_x=33.0)
    defer drag.cancel()
    drag.move_to({ x: 80.0, y: 12.0, })
    // 拖出轨道两端：夹在最小、最大值
    drag.move_to({ x: -50.0, y: 12.0, })
    drag.move_to({ x: 500.0, y: 12.0, })
    assert_eq(log, ["change 30", "change 80", "change 0", "change 100"])
    drag.up()
    assert_eq(log, [
      "change 30", "change 80", "change 0", "change 100", "release 100",
    ])
    // 点一下也是一次完整的调整
    log.clear()
    t.tap_at({ x: 50.0, y: 12.0, })
    assert_eq(log, ["change 50", "release 50"])
    t.pump_and_settle()
  })
}

///|
test "滑块：取整到从 min 数起的步长，不是正的有限步长时连续；对数映射按倍数走" {
  slider_run(t => {
    let got = Ref(0.0)
    let show = (build : (@kit.Slider) -> @kit.Slider) => {
      slider_show(t, () => {
        slider_root(
          build(@kit.Slider::new("s")).on_change((v, _, _) => got.val = v),
        )
      })
    }
    // 3 到 103，步长 5：12 像素处是 15，在 13 和 18 之间，取 13（不是靠近 15 的整十）。
    // 滑钮在两端时盖住 8 像素以内，在滑钮上按下不改值，所以点远一点
    show(s => s.min(3.0).max(103.0).step(5.0))
    t.tap_at({ x: 12.0, y: 12.0, })
    assert_eq(got.val, 13.0)
    t.tap_at({ x: 26.0, y: 12.0, })
    assert_eq(got.val, 28.0)
    // 在滑钮上按下、不动：值不变，也不报告
    got.val = -1.0
    show(s => s.min(3.0).max(103.0).step(5.0).value(53.0))
    t.tap_at({ x: 52.0, y: 12.0, })
    assert_eq(got.val, -1.0)
    // 连续
    for step in [0.0, -5.0, 1.0 / 0.0] {
      show(s => s.step(step))
      t.tap_at({ x: 30.5, y: 12.0, })
      assert_true((got.val - 30.5).abs() < 0.001)
    }
    // 对数：1 到 10000，一半的位置是 100
    show(s => s.min(1.0).max(10000.0).step(0.0).mapping(Logarithmic))
    t.tap_at({ x: 50.0, y: 12.0, })
    assert_true((got.val - 100.0).abs() < 0.01)
    // 自定义：位置的平方
    let squared = @kit.ValueMapping::custom(v => (v / 100.0).sqrt(), p => {
      p * p * 100.0
    })
    show(s => s.mapping(squared).step(0.0))
    t.tap_at({ x: 50.0, y: 12.0, })
    assert_true((got.val - 25.0).abs() < 0.01)
    t.pump_and_settle()
  })
}

///|
test "滑块：Tab 聚焦后，方向键走一步、翻页键走十步、Home End 到两头；每次都是先 change 再 release；到头、带修饰键、禁用都没有事件" {
  slider_run(t => {
    let log : Array[String] = []
    let disabled = Ref(false)
    let value = Ref(50.0)
    slider_show(t, () => {
      slider_root(
        slider_events(
          @kit.Slider::new("s")
          .value(value.val)
          .step(5.0)
          .disabled(disabled.val),
          log,
          value~,
        ),
      )
    })
    t.press("tab")
    let cases : Array[(String, Double)] = [
      ("right", 55.0),
      ("left", 50.0),
      ("up", 55.0),
      ("down", 50.0),
      ("pageup", 100.0),
      ("pagedown", 50.0),
      ("home", 0.0),
      ("end", 100.0),
    ]
    // 值由调用方保存：每次按键从上一次的结果出发
    for case in cases {
      let (name, expected) = case
      log.clear()
      t.press(name)
      assert_eq(log, ["change \{expected}", "release \{expected}"])
    }
    // 值已经在 100
    assert_eq(value.val, 100.0)
    log.clear()
    t.press("end right ctrl-left shift-home")
    assert_eq(log, [])
    // 禁用：不聚焦、没有事件
    value.val = 50.0
    disabled.val = true
    t.redraw()
    t.press("home")
    assert_eq(log, [])
  })
}

///|
test "滑块：用 Tab 进入后连按方向键，调用方每次更新值，按键累计" {
  slider_run(t => {
    let value = Ref(10.0)
    slider_show(t, () => {
      slider_root(
        @kit.Slider::new("s")
        .value(value.val)
        .step(1.0)
        .on_change((v, _, _) => value.val = v),
      )
    })
    t.press("tab")
    for _ in 0..<3 {
      t.redraw()
      t.press("right")
    }
    t.redraw()
    t.press("pagedown")
    assert_eq(value.val, 3.0)
    t.redraw()
    t.press("home")
    assert_eq(value.val, 0.0)
    t.pump_and_settle()
  })
}

///|
test "竖向滑块：最小值在下面，按下、拖动按竖向位置取值，上方向键增大" {
  slider_run(t => {
    let log : Array[String] = []
    let value = Ref(50.0)
    slider_show(t, () => {
      @ui.div()
      .w(24.0)
      .child(
        slider_events(
          @kit.Slider::new("v").vertical().step(0.0).value(value.val),
          log,
          value~,
        ),
      )
    })
    // 默认 120 像素高：下边是 0，上边是 100
    let drag = slider_press(t, 12.0, 90.0, start_y=87.0)
    defer drag.cancel()
    drag.move_to({ x: 12.0, y: 30.0, })
    drag.move_to({ x: 12.0, y: 0.0, })
    drag.move_to({ x: 12.0, y: 120.0, })
    drag.up()
    assert_eq(log, [
      "change 25", "change 75", "change 100", "change 0", "release 0",
    ])
    // 调用方把值放回 50，再用键盘：每次按键从上一次的结果出发，51、50，再翻页 +10
    log.clear()
    value.val = 50.0
    t.press("tab")
    t.redraw()
    t.press("up down pageup")
    assert_eq(log.length(), 6)
    assert_eq(log[0], "change 51")
    assert_eq(log[2], "change 50")
    assert_eq(log[4], "change 60")
    t.pump_and_settle()
  })
}

///|
test "范围滑块：按下时最近的滑钮跳过去，拖动时继续移动它；两个滑钮不会交叉" {
  slider_run(t => {
    let log : Array[String] = []
    let range = Ref((25.0, 75.0))
    slider_show(t, () => {
      let (a, b) = range.val
      slider_root(slider_events(@kit.Slider::new("r").range(a, b), log, range~))
    })
    // 靠近起点（25）：移动起点
    let drag = slider_press(t, 10.0, 12.0)
    defer drag.cancel()
    assert_eq(log, ["change 10..75"])
    // 起点拖过终点：停在终点上，不交叉
    drag.move_to({ x: 13.0, y: 12.0, })
    drag.move_to({ x: 95.0, y: 12.0, })
    assert_eq(log, ["change 10..75", "change 75..75"])
    drag.up()
    assert_eq(log[log.length() - 1], "release 75..75")
    // 两个滑钮重合时，指针在它们左边移动起点，在右边移动终点
    log.clear()
    range.val = (50.0, 50.0)
    t.redraw()
    t.tap_at({ x: 20.0, y: 12.0, })
    assert_eq(log, ["change 20..50", "release 20..50"])
    log.clear()
    range.val = (50.0, 50.0)
    t.redraw()
    t.tap_at({ x: 90.0, y: 12.0, })
    assert_eq(log, ["change 50..90", "release 50..90"])
    // 终点不会拖到起点前面
    log.clear()
    range.val = (60.0, 80.0)
    t.redraw()
    let drag = slider_press(t, 95.0, 12.0, start_x=92.0)
    defer drag.cancel()
    drag.move_to({ x: 10.0, y: 12.0, })
    drag.up()
    assert_eq(log, ["change 60..95", "change 60..60", "release 60..60"])
    t.pump_and_settle()
  })
}

///|
test "范围滑块：整个滑块只有一个焦点，Tab 一次进来、再一次离开；按键总是移动终点滑钮，不越过起点（移植自 gpui-kit）" {
  slider_run(t => {
    let window = t.window()
    let app = t.app()
    let before = app.focus_handle().tab_stop(true)
    let after = app.focus_handle().tab_stop(true)
    let log : Array[String] = []
    let range = Ref((30.0, 32.0))
    slider_show(t, () => {
      let (a, b) = range.val
      @ui.div()
      .w(100.0)
      .child(@ui.div().id("before").size(10.0).track_focus(before))
      .child(slider_events(@kit.Slider::new("r").range(a, b), log))
      .child(@ui.div().id("after").size(10.0).track_focus(after))
    })
    before.focus(window)
    t.redraw()
    t.press("tab")
    let on_slider = window.focused_id()
    assert_false(on_slider == Some(before.id()))
    assert_false(on_slider == Some(after.id()))
    // 按键移动的是终点滑钮
    t.press("right")
    assert_eq(log, ["change 30..33", "release 30..33"])
    // 终点最多退到起点
    log.clear()
    range.val = (32.0, 32.0)
    t.redraw()
    t.press("left")
    assert_eq(log, [])
    t.press("right")
    assert_eq(log, ["change 32..33", "release 32..33"])
    // 整个范围滑块只有一个停靠点：再按 Tab 就离开，往回按又落在同一个焦点上
    t.press("tab")
    assert_eq(window.focused_id(), Some(after.id()))
    t.press("shift-tab")
    assert_eq(window.focused_id(), on_slider)
    t.press("shift-tab")
    assert_eq(window.focused_id(), Some(before.id()))
  })
}

///|
test "范围滑块：点中起点滑钮时焦点在整个滑块上，按键仍然移动终点滑钮；光环只画在终点滑钮上" {
  slider_run(t => {
    let log : Array[String] = []
    slider_show(t, () => {
      slider_root(slider_events(@kit.Slider::new("r").range(20.0, 80.0), log))
    })
    // 点中起点滑钮（x = 20）：按下不改值，按键走的是终点
    t.tap_at({ x: 20.0, y: 12.0, })
    log.clear()
    t.press("end")
    assert_eq(log, ["change 20..100", "release 20..100"])
    // 移开鼠标、让弹簧停下：获得焦点的滑块只有终点滑钮有光环
    t.hover_at({ x: 50.0, y: 60.0, })
    t.pump(ms=3000.0)
    t.redraw()
    let rings = t
      .window()
      .scene()
      .quads()
      .iter()
      .filter(q => q.border_widths.top > 2.9)
      .collect()
    assert_eq(rings.length(), 1)
    // 终点滑钮在 80 附近
    assert_true(rings[0].bounds.x > 60.0)
  })
}

///|
test "滑块：反向填充时已选部分从滑钮到最大端；范围滑块忽略反向" {
  slider_run(t => {
    let window = t.window()
    let theme = @kit.Theme::global()
    let fill = (build : (@kit.Slider) -> @kit.Slider) => {
      slider_show(t, () => slider_root(build(@kit.Slider::new("s").value(25.0))))
      // 已选部分是 6 像素高、用 `slider_bar` 色的条
      let bars = tabs_quads_of(window, theme.colors.slider_bar).filter(b => {
        b.height == 6.0
      })
      assert_eq(bars.length(), 1)
      bars[0]
    }
    let normal = fill(s => s)
    assert_eq(normal.x, 0.0)
    assert_eq(normal.width, 25.0)
    let reversed = fill(s => s.reverse())
    assert_eq(reversed.x, 25.0)
    assert_eq(reversed.width, 75.0)
    slider_show(t, () => {
      slider_root(@kit.Slider::new("r").range(20.0, 60.0).reverse())
    })
    let bars = tabs_quads_of(window, theme.colors.slider_bar).filter(b => {
      b.height == 6.0
    })
    assert_eq(bars.length(), 1)
    assert_eq(bars[0].x, 20.0)
    assert_eq(bars[0].width, 40.0)
  })
}

///|
test "右到左的滑块：从右边起算，往左增大；左方向键增大（移植自 gpui-kit）" {
  kit_run(motion=true, fonts=Empty, direction=Rtl, t => {
    let log : Array[String] = []
    let value = Ref(50.0)
    slider_show(t, () => {
      slider_root(
        slider_events(@kit.Slider::new("s").value(value.val), log, value~),
      )
    })
    // 离左边 30 像素，离起始边（右边）70 像素
    t.tap_at({ x: 30.0, y: 12.0, })
    assert_eq(log, ["change 70", "release 70"])
    // 调用方把值放回 50，再用键盘
    log.clear()
    value.val = 50.0
    t.press("tab")
    t.redraw()
    t.press("left right")
    assert_eq(log, ["change 51", "release 51", "change 50", "release 50"])
    t.pump_and_settle()
  })
}

///|
test "右到左的范围滑块：起点滑钮在右边，指针靠近它就移动它；已选部分从右边量起" {
  kit_run(motion=true, fonts=Empty, direction=Rtl, t => {
    let theme = @kit.Theme::global()
    let log : Array[String] = []
    slider_show(t, () => {
      slider_root(
        slider_events(@kit.Slider::new("r").range(25.0, 75.0).step(25.0), log),
      )
    })
    // 起点 25 离右边 25 像素（x = 75），终点 75 在 x = 25；已选部分在 25 到 75 之间
    let bars = tabs_quads_of(t.window(), theme.colors.slider_bar).filter(b => {
      b.height == 6.0
    })
    assert_eq(bars.length(), 1)
    assert_eq(bars[0].x, 25.0)
    assert_eq(bars[0].width, 50.0)
    // 在 x = 86 按下（在起点滑钮 x = 75 的 8 像素半径外）：离起点滑钮近，起点移到
    // 离右边 14 像素，取整成 25
    t.tap_at({ x: 86.0, y: 12.0, })
    assert_eq(log, ["change 25..75", "release 25..75"])
    // 在 x = 10 按下：离终点滑钮（x = 25）近，终点移到离右边 90 像素，取整成 100
    log.clear()
    t.tap_at({ x: 10.0, y: 12.0, })
    assert_eq(log, ["change 25..100", "release 25..100"])
    t.pump_and_settle()
  })
}

///|
test "滑块：禁用时不画滑钮，不响应鼠标，Tab 跳过它" {
  slider_run(t => {
    let window = t.window()
    let log : Array[String] = []
    let theme = @kit.Theme::global()
    let disabled = Ref(false)
    slider_show(t, () => {
      slider_root(
        slider_events(
          @kit.Slider::new("s").value(40.0).disabled(disabled.val),
          log,
        ),
      )
    })
    let thumbs = () => {
      // 滑钮是 16 像素的圆，描边是 `slider_bar` 的半透明色
      window
      .scene()
      .quads()
      .iter()
      .filter(q => q.bounds.width == 16.0 && q.bounds.height == 16.0)
      .count()
    }
    assert_eq(thumbs(), 1)
    disabled.val = true
    t.redraw()
    assert_eq(thumbs(), 0)
    t.tap_at({ x: 70.0, y: 12.0, })
    t.press("tab end")
    assert_eq(log, [])
    // 已选部分、未选的底仍然画出来
    assert_eq(tabs_quads_of(window, theme.colors.slider_bar).length(), 1)
  })
}

///|
test "滑块：自定义条的颜色、滑钮颜色和轨道圆角" {
  slider_run(t => {
    let window = t.window()
    let red = @scene.rgb(0xFF0000U)
    let blue = @scene.rgb(0x0000FFU)
    slider_show(t, () => {
      slider_root(
        @kit.Slider::new("s")
        .value(50.0)
        .bar_color(red)
        .thumb_color(blue)
        .radius(2.0),
      )
    })
    // 已选部分是纯红，滑钮中间是蓝
    assert_eq(
      tabs_quads_of(window, red).filter(b => b.height == 6.0).length(),
      1,
    )
    assert_eq(tabs_quads_of(window, blue).length(), 1)
    // 底条按 20% 不透明度、2 像素圆角
    let track = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.background == Solid(red.opacity(0.2)))
      .collect()
    assert_eq(track.length(), 1)
    assert_eq(track[0].corner_radii, @scene.Corners::all(2.0))
  })
}

///|
test "滑块：滑钮悬停、获得焦点时外面长出光环，离开后收回" {
  slider_run(t => {
    let window = t.window()
    let theme = @kit.Theme::global()
    slider_show(t, () => slider_root(@kit.Slider::new("s").value(50.0)))
    // 光环是滑钮外面的透明圆，描边宽度随弹簧长到 3，颜色是 ring 的一半不透明
    let ring_width = () => {
      let widths = window
        .scene()
        .quads()
        .iter()
        .map(q => q.border_widths.top)
        .filter(w => w > 0.0 && w <= 3.0)
        .collect()
      let zero : Float = 0.0
      if widths.is_empty() {
        zero
      } else {
        widths[0]
      }
    }
    assert_eq(ring_width(), 0.0)
    // 悬停：滑钮在 42 到 58，中心 50
    t.hover_at({ x: 50.0, y: 12.0, })
    t.pump(ms=1500.0)
    t.redraw()
    assert_true((ring_width() - 3.0).abs() < 0.05)
    let ring = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.border_widths.top > 2.9)
      .collect()
    assert_eq(ring.length(), 1)
    assert_true((ring[0].border_color.a - 0.5).abs() < 0.02)
    assert_eq(ring[0].border_color.r, theme.colors.ring.r)
    // 移开：收回
    t.hover_at({ x: 90.0, y: 12.0, })
    t.pump(ms=3000.0)
    t.redraw()
    assert_true(ring_width() < 0.05)
    // 获得焦点：键盘 Tab 进来也长出光环
    t.press("tab")
    t.pump(ms=1500.0)
    t.redraw()
    assert_true((ring_width() - 3.0).abs() < 0.05)
  })
}

///|
test "滑块：有滑钮正在被按住时，按下的那个滑钮保持有光环，哪怕拖动让指针离开了它" {
  slider_run(t => {
    slider_show(t, () => slider_root(@kit.Slider::new("s").value(50.0)))
    let drag = slider_press(t, 50.0, 12.0, start_x=53.0)
    defer drag.cancel()
    drag.move_to({ x: 80.0, y: 12.0, })
    t.pump(ms=1500.0)
    t.redraw()
    let rings = t
      .window()
      .scene()
      .quads()
      .iter()
      .filter(q => q.border_widths.top > 2.9)
      .count()
    assert_eq(rings, 1)
  })
}

///|
test "滑块的 tab_index：Tab 顺序按它排，相同的按绘制顺序；范围滑块只占一个位置，不设 tab_stop 的不停" {
  slider_run(t => {
    let log : Array[String] = []
    let named = (name : String, slider : @kit.Slider) => {
      slider
      .on_change((v, _, _) => log.push("\{name} \{v}"))
      .on_range_change((a, b, _, _) => log.push("\{name} \{a}..\{b}"))
    }
    slider_show(t, () => {
      @ui.div()
      .w(200.0)
      .child(named("a", @kit.Slider::new("a").value(10.0).tab_index(2)))
      .child(named("r", @kit.Slider::new("r").range(10.0, 50.0).tab_index(1)))
      .child(named("b", @kit.Slider::new("b").value(10.0)))
      .child(named("c", @kit.Slider::new("c").value(10.0).tab_index(-1)))
      .child(named("d", @kit.Slider::new("d").value(10.0).tab_stop(false)))
    })
    // 顺序：c(-1)、b(0)、r(1)、a(2)；d 不是停靠点
    for _ in 0..<4 {
      t.press("tab")
      t.redraw()
      t.press("right")
      t.redraw()
    }
    // 值由调用方保存，这里没有回填，每一步都是从 10 起走一步；范围滑块走的是终点
    assert_eq(log, ["c 11", "b 11", "r 10..51", "a 11"])
    // 再按一次 Tab 回到第一个
    log.clear()
    t.press("tab")
    t.redraw()
    t.press("right")
    assert_eq(log, ["c 11"])
    // Shift-Tab 往回走
    log.clear()
    t.press("shift-tab")
    t.redraw()
    t.press("right")
    assert_eq(log, ["a 11"])
    t.pump_and_settle()
  })
}
