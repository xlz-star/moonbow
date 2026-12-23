///|
fn tp_draw(window : @ui.Window, root : @ui.Div) -> Unit {
  window.draw(root.into_any(), 400.0, 400.0, 1.0)
}

///|
test "触控板捏合：缩放比累计，步长是相对上一次的比例，结束带速度" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  tp_draw(
    window,
    @ui.div().id("photo").size(300.0).on_pinch((e, _, _) => events.push(e)),
  )
  let gestures = @ui.TrackpadGestures::new()
  let focal : @ui.Point = { x: 100.0, y: 120.0, }
  gestures.pinch(window, Begin, 0.0, focal, 0.0)
  assert_eq(events, [Begin(focal~), Update(scale=1.0, step=1.0, focal~)])
  events.clear()
  gestures.pinch(window, Update, 0.5, focal, 16.0)
  gestures.pinch(window, Update, 0.0, focal, 32.0)
  guard events is [Update(scale~, step~, focal=_)] else {
    fail("没有变化的增量不该产生更新")
  }
  assert_eq(scale, 1.5)
  assert_eq(step, 1.5)
  events.clear()
  gestures.pinch(window, Update, -0.2, focal, 48.0)
  guard events is [Update(scale~, step~, focal=_)] else { fail("缺少更新") }
  assert_true((scale - 1.2).abs() < 0.0001)
  assert_true((step - 0.8).abs() < 0.0001)
  events.clear()
  gestures.pinch(window, End, 0.0, focal, 64.0)
  guard events is [End(scale~, velocity~)] else { fail("缺少结束") }
  assert_true((scale - 1.2).abs() < 0.0001)
  // 窗口里的样本是 1.0、1.5、1.5、1.2、1.2，方向见下一个测试
  assert_true(!velocity.is_nan())
}

///|
test "触控板捏合：结束时的速度是缩放比每秒的变化量" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  tp_draw(
    window,
    @ui.div().id("photo").size(300.0).on_pinch((e, _, _) => events.push(e)),
  )
  let gestures = @ui.TrackpadGestures::new()
  let focal : @ui.Point = { x: 100.0, y: 100.0, }
  gestures.pinch(window, Begin, 0.0, focal, 0.0)
  for i in 1..<=4 {
    gestures.pinch(window, Update, 0.1, focal, 10.0 * i.to_double())
  }
  events.clear()
  gestures.pinch(window, End, 0.0, focal, 50.0)
  guard events is [End(scale~, velocity~)] else { fail("缺少结束") }
  assert_true((scale - 1.4641).abs() < 0.001)
  // 40 毫秒里涨了约 0.46，每秒十几倍
  assert_true(velocity > 5.0)
}

///|
test "触控板旋转：弧度累计，顺时针为正；捏合和旋转同时进行互不影响" {
  let window = @ui.Window::new(@ui.App::new())
  let pinches : Array[@ui.PinchEvent] = []
  let rotations : Array[@ui.RotateEvent] = []
  tp_draw(
    window,
    @ui.div()
    .id("map")
    .size(300.0)
    .on_pinch((e, _, _) => pinches.push(e))
    .on_rotate((e, _, _) => rotations.push(e)),
  )
  let gestures = @ui.TrackpadGestures::new()
  let focal : @ui.Point = { x: 50.0, y: 50.0, }
  gestures.rotate(window, Begin, 0.0, focal, 0.0)
  gestures.pinch(window, Begin, 0.0, focal, 0.0)
  gestures.rotate(window, Update, 0.25, focal, 10.0)
  gestures.pinch(window, Update, 1.0, focal, 10.0)
  gestures.rotate(window, Update, 0.25, focal, 20.0)
  guard rotations
    is [
      Begin(..),
      Update(angle=a0, ..),
      Update(angle=a1, ..),
      Update(angle=a2, step~, ..),
    ] else {
    fail("旋转事件不符合预期")
  }
  assert_eq(a0, 0.0)
  assert_eq(a1, 0.25)
  assert_eq(a2, 0.5)
  assert_eq(step, 0.25)
  guard pinches is [Begin(..), Update(scale=s0, ..), Update(scale=s1, ..)] else {
    fail("捏合事件不符合预期")
  }
  assert_eq(s0, 1.0)
  assert_eq(s1, 2.0)
}

///|
test "触控板手势交给焦点处最内层登记了同类处理器的元素；没有处理器时什么也不做" {
  let window = @ui.Window::new(@ui.App::new())
  let log : Array[String] = []
  tp_draw(
    window,
    @ui.div()
    .id("outer")
    .size(300.0)
    .on_pinch((e, _, _) => if e is Begin(..) { log.push("outer") })
    .child(
      @ui.div()
      .id("inner")
      .size(100.0)
      .on_pinch((e, _, _) => if e is Begin(..) { log.push("inner") }),
    ),
  )
  let gestures = @ui.TrackpadGestures::new()
  gestures.pinch(window, Begin, 0.0, { x: 50.0, y: 50.0, }, 0.0)
  gestures.pinch(window, End, 0.0, { x: 50.0, y: 50.0, }, 1.0)
  gestures.pinch(window, Begin, 0.0, { x: 200.0, y: 200.0, }, 2.0)
  gestures.pinch(window, End, 0.0, { x: 200.0, y: 200.0, }, 3.0)
  // 内层先接受；外层只在落点不在内层时接受
  assert_eq(log, ["inner", "outer"])
  // 落点上没有元素：旋转没人接受，后面的更新被丢掉
  gestures.rotate(window, Begin, 0.0, { x: 50.0, y: 50.0, }, 4.0)
  gestures.rotate(window, Update, 0.3, { x: 50.0, y: 50.0, }, 5.0)
  assert_eq(log, ["inner", "outer"])
}

///|
test "触控板手势取消；元素重绘后消失时不再交付" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  let root = () => {
    @ui.div().id("photo").size(300.0).on_pinch((e, _, _) => events.push(e))
  }
  tp_draw(window, root())
  let gestures = @ui.TrackpadGestures::new()
  let focal : @ui.Point = { x: 10.0, y: 10.0, }
  gestures.pinch(window, Begin, 0.1, focal, 0.0)
  events.clear()
  gestures.pinch(window, Cancel, 0.0, focal, 1.0)
  assert_eq(events, [Cancel])
  events.clear()
  // 取消后再来的更新没有目标
  gestures.pinch(window, Update, 0.1, focal, 2.0)
  assert_eq(events, [])
  // 手势中重绘，元素没有了
  gestures.pinch(window, Begin, 0.0, focal, 3.0)
  events.clear()
  tp_draw(window, @ui.div().size(300.0))
  gestures.pinch(window, Update, 0.1, focal, 4.0)
  assert_eq(events, [])
}
