///|
fn mt_pt(x : Float, y : Float) -> @ui.Point {
  { x, y, }
}

///|
fn mt_draw(window : @ui.Window, root : @ui.Div) -> Unit {
  window.draw(root.into_any(), 400.0, 400.0, 1.0)
}

///|
/// 触点事件：编号 `id`，时间 `t` 毫秒。
fn mt_ptr(
  window : @ui.Window,
  phase : @ui.PointerPhase,
  id : Int32,
  x : Float,
  y : Float,
  t : Double,
) -> Bool {
  window.dispatch_pointer({
    id,
    phase,
    position: mt_pt(x, y),
    time: t,
    more: false,
  })
}

///|
/// 同一次系统回调里几根手指一起移动：最后一个事件到达时才识别。
fn mt_batch(
  window : @ui.Window,
  moves : Array[(Int32, Float, Float)],
  t : Double,
) -> Bool {
  let mut result = false
  for i, step_to in moves {
    result = window.dispatch_pointer({
      id: step_to.0,
      phase: Move,
      position: mt_pt(step_to.1, step_to.2),
      time: t,
      more: i < moves.length() - 1,
    })
  }
  result
}

///|
fn mt_near(a : Float, b : Float, eps : Float) -> Bool {
  (a - b).abs() <= eps
}

///|
test "捏合：越过阈值才开始，缩放比累计，质心跟随，抬起带缩放速度" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  mt_draw(
    window,
    @ui.div().id("map").size(300.0).on_pinch((e, _, _) => events.push(e)),
  )
  assert_false(mt_ptr(window, Down, 1, 100.0, 150.0, 0.0))
  // 第二根手指落下就接管序列，宿主要取消单指识别
  assert_true(mt_ptr(window, Down, 2, 200.0, 150.0, 0.0))
  // 间距只变了 4，没到阈值
  mt_batch(window, [(1, 98.0, 150.0), (2, 202.0, 150.0)], 16.0) |> ignore
  assert_eq(events, [])
  // 间距 120：开始，并立即给出累计缩放 1.2
  mt_batch(window, [(1, 90.0, 150.0), (2, 210.0, 150.0)], 32.0) |> ignore
  assert_eq(events, [
    Begin(focal={ x: 150.0, y: 150.0, }),
    Update(scale=1.2, step=1.2, focal={ x: 150.0, y: 150.0, }),
  ])
  events.clear()
  mt_batch(window, [(1, 50.0, 150.0), (2, 250.0, 150.0)], 48.0) |> ignore
  guard events is [Update(scale~, step~, focal~)] else {
    fail("事件序列不符合预期")
  }
  assert_eq(scale, 2.0)
  assert_true(mt_near(step, 2.0 / 1.2, 0.0001))
  assert_eq(focal, { x: 150.0, y: 150.0, })
  events.clear()
  mt_ptr(window, Up, 2, 250.0, 150.0, 64.0) |> ignore
  guard events is [End(scale~, velocity~)] else {
    fail("事件序列不符合预期")
  }
  assert_eq(scale, 2.0)
  assert_true(velocity > 0.0)
}

///|
test "捏合：触点数变化后缩放接着算，不跳变" {
  let window = @ui.Window::new(@ui.App::new())
  let scales : Array[Float] = []
  mt_draw(
    window,
    @ui.div()
    .id("map")
    .size(300.0)
    .on_pinch((e, _, _) => if e is Update(scale~, ..) { scales.push(scale) }),
  )
  mt_ptr(window, Down, 1, 100.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 200.0, 150.0, 0.0) |> ignore
  mt_batch(window, [(2, 300.0, 150.0)], 16.0) |> ignore
  assert_eq(scales, [2.0])
  // 第三根手指落下：基线重取，缩放比保持 2
  mt_ptr(window, Down, 3, 200.0, 250.0, 32.0) |> ignore
  mt_batch(window, [(3, 200.0, 250.0)], 48.0) |> ignore
  assert_eq(scales, [2.0])
  // 三根手指都向质心靠拢一半：间距减半，缩放比从 2 降到 1
  let fx = (100.0F + 300.0F + 200.0F) / 3.0F
  let fy = (150.0F + 150.0F + 250.0F) / 3.0F
  mt_batch(
    window,
    [
      (1, (100.0F + fx) / 2.0F, (150.0F + fy) / 2.0F),
      (2, (300.0F + fx) / 2.0F, (150.0F + fy) / 2.0F),
      (3, (200.0F + fx) / 2.0F, (250.0F + fy) / 2.0F),
    ],
    64.0,
  )
  |> ignore
  assert_true(mt_near(scales[scales.length() - 1], 1.0, 0.01))
}

///|
test "旋转：弧长越过阈值后开始，角度顺时针为正并解缠，抬起带角速度" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.RotateEvent] = []
  mt_draw(
    window,
    @ui.div().id("dial").size(300.0).on_rotate((e, _, _) => events.push(e)),
  )
  // 两指水平，间距 100，绕 (150, 150)
  mt_ptr(window, Down, 1, 100.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 200.0, 150.0, 0.0) |> ignore
  let turn = (angle : Float, t : Double) => {
    let dx = 50.0F * Float::from_double(@math.cos(angle.to_double()))
    let dy = 50.0F * Float::from_double(@math.sin(angle.to_double()))
    mt_batch(
      window,
      [(1, 150.0 - dx, 150.0 - dy), (2, 150.0 + dx, 150.0 + dy)],
      t,
    )
    |> ignore
  }
  // 转 0.05 弧度：弧长 2.5，不到阈值
  turn(0.05, 8.0)
  assert_eq(events, [])
  // 转 0.5 弧度（弧长 25）：开始
  turn(0.5, 16.0)
  guard events is [Begin(..), Update(angle~, step~, ..)] else {
    fail("事件序列不符合预期")
  }
  assert_true(mt_near(angle, 0.5, 0.001))
  assert_true(mt_near(step, 0.5, 0.001))
  // 继续转过 π：角度跨过 atan2 的折返点，累计值仍连续
  events.clear()
  for i in 2..<8 {
    turn(0.5F * Float::from_int(i), 16.0 * i.to_double())
  }
  guard events[events.length() - 1] is Update(angle~, ..) else {
    fail("事件序列不符合预期")
  }
  assert_true(mt_near(angle, 3.5, 0.001))
  events.clear()
  let lx = 150.0F - 50.0F * Float::from_double(@math.cos(3.5))
  let ly = 150.0F - 50.0F * Float::from_double(@math.sin(3.5))
  mt_ptr(window, Up, 1, lx, ly, 112.0) |> ignore
  guard events is [End(angle~, velocity~)] else {
    fail("事件序列不符合预期")
  }
  assert_true(mt_near(angle, 3.5, 0.001))
  // 每 16ms 转 0.5 弧度
  assert_true(mt_near(velocity, 31.25, 1.0))
}

///|
test "双指平移：质心位移累计，抬起速度按每秒计；触点数超出范围时结束" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PanEvent] = []
  mt_draw(
    window,
    @ui.div()
    .id("canvas")
    .size(300.0)
    .on_pan((e, _, _) => events.push(e), min_pointers=2, max_pointers=2),
  )
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 140.0, 100.0, 0.0) |> ignore
  // 质心移动 5：不到阈值
  mt_batch(window, [(1, 105.0, 100.0), (2, 145.0, 100.0)], 16.0) |> ignore
  assert_eq(events, [])
  // 质心每 16ms 右移 20：开始，起点是质心的落点
  for i in 2..<6 {
    let x = 100.0F + 20.0F * Float::from_int(i)
    mt_batch(
      window,
      [(1, x, 100.0), (2, x + 40.0, 100.0)],
      16.0 * i.to_double(),
    )
    |> ignore
  }
  guard events[0] is Begin(position~, pointers~) else {
    fail("事件序列不符合预期")
  }
  assert_eq(position, { x: 120.0, y: 100.0, })
  assert_eq(pointers, 2)
  guard events[events.length() - 1] is Update(position~, total~, ..) else {
    fail("事件序列不符合预期")
  }
  assert_eq(position, { x: 220.0, y: 100.0, })
  assert_eq(total, { x: 100.0, y: 0.0, })
  events.clear()
  // 第二根手指先抬起：触点数降到 1，平移结束，速度约为 20 / 16ms
  mt_ptr(window, Up, 2, 240.0, 100.0, 96.0) |> ignore
  guard events is [End(velocity~, pointers~)] else {
    fail("事件序列不符合预期")
  }
  assert_eq(pointers, 1)
  assert_true(mt_near(velocity.x, 1250.0, 100.0))
  assert_true(mt_near(velocity.y, 0.0, 1.0))
}

///|
test "停住再抬起速度为零" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PanEvent] = []
  mt_draw(
    window,
    @ui.div().id("canvas").size(300.0).on_pan((e, _, _) => events.push(e)),
  )
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  mt_ptr(window, Move, 1, 130.0, 100.0, 16.0) |> ignore
  mt_ptr(window, Move, 1, 160.0, 100.0, 32.0) |> ignore
  // 手指停了 300ms 才抬起
  mt_ptr(window, Up, 1, 160.0, 100.0, 332.0) |> ignore
  guard events[events.length() - 1] is End(velocity~, ..) else {
    fail("事件序列不符合预期")
  }
  assert_eq(velocity, { x: 0.0, y: 0.0, })
}

///|
test "单指平移越过阈值接管序列；开始前抬起不识别" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PanEvent] = []
  mt_draw(
    window,
    @ui.div().id("canvas").size(300.0).on_pan((e, _, _) => events.push(e)),
  )
  // 轻点式抬起：序列没被接管，宿主可以接着识别轻点
  assert_false(mt_ptr(window, Down, 1, 50.0, 50.0, 0.0))
  assert_false(mt_ptr(window, Move, 1, 54.0, 50.0, 16.0))
  assert_false(mt_ptr(window, Up, 1, 54.0, 50.0, 32.0))
  assert_eq(events, [])
  assert_false(window.pointer_claimed())
  // 拖动：越过阈值的那一次移动返回 true，宿主取消自己的滚动
  assert_false(mt_ptr(window, Down, 1, 50.0, 50.0, 100.0))
  assert_false(mt_ptr(window, Move, 1, 56.0, 50.0, 116.0))
  assert_true(mt_ptr(window, Move, 1, 70.0, 50.0, 132.0))
  assert_eq(events[0], Begin(position={ x: 50.0, y: 50.0, }, pointers=1))
  assert_eq(
    events[1],
    Update(
      position={ x: 70.0, y: 50.0, },
      delta={ x: 20.0, y: 0.0, },
      total={ x: 20.0, y: 0.0, },
      pointers=1,
    ),
  )
  // 抬起仍返回 true，序列结束后继续保持，吞掉宿主迟到的轻点
  assert_true(mt_ptr(window, Up, 1, 70.0, 50.0, 148.0))
  assert_true(window.pointer_claimed())
  // 下一次落下才解除
  assert_false(mt_ptr(window, Down, 1, 50.0, 50.0, 400.0))
  assert_false(window.pointer_claimed())
}

///|
test "第二根手指落下取消单指按压和横向拖动捕获，并让返回手势不再开始" {
  let window = @ui.Window::new(@ui.App::new())
  let touch : Array[@ui.TouchEvent] = []
  let back : Array[@ui.BackEvent] = []
  mt_draw(
    window,
    @ui.div()
    .id("bar")
    .size(300.0)
    .on_touch((e, _, _) => touch.push(e))
    .on_two_finger_tap((_, _, _) => ()),
  )
  window.on_back("route", (e, _, _) => {
    back.push(e)
    true
  })
  // 宿主先把单指按下交给 on_touch，再把原始触点交给框架
  assert_true(window.dispatch_touch(Down(mt_pt(50.0, 50.0))))
  assert_false(mt_ptr(window, Down, 1, 50.0, 50.0, 0.0))
  assert_eq(touch, [Down(mt_pt(50.0, 50.0))])
  assert_true(mt_ptr(window, Down, 2, 150.0, 50.0, 10.0))
  assert_eq(touch, [Down(mt_pt(50.0, 50.0)), Cancel])
  // 多指手势接管后，边缘返回不能再开始，序列结束后仍保持到下一次落下
  assert_false(window.dispatch_back(Started(right=false, progress=0.1)))
  mt_ptr(window, Up, 2, 150.0, 50.0, 40.0) |> ignore
  mt_ptr(window, Up, 1, 50.0, 50.0, 40.0) |> ignore
  assert_false(window.dispatch_back(Started(right=false, progress=0.1)))
  // 新的序列：返回手势可以开始，并取消仍按着的触点
  mt_ptr(window, Down, 1, 5.0, 50.0, 500.0) |> ignore
  assert_true(window.dispatch_back(Started(right=false, progress=0.1)))
  assert_eq(back, [Started(right=false, progress=0.1)])
  assert_eq(window.pointer_count(), 0)
}

///|
test "返回手势先开始：之后单指平移不能抢" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PanEvent] = []
  mt_draw(
    window,
    @ui.div().id("canvas").size(300.0).on_pan((e, _, _) => events.push(e)),
  )
  window.on_back("route", (_, _, _) => true)
  mt_ptr(window, Down, 1, 5.0, 50.0, 0.0) |> ignore
  assert_true(window.dispatch_back(Started(right=false, progress=0.0)))
  assert_false(mt_ptr(window, Move, 1, 80.0, 50.0, 16.0))
  assert_eq(events, [])
}

///|
test "宿主滚动先开始：单指平移和新落下的手指都不抢" {
  let window = @ui.Window::new(@ui.App::new())
  let pan : Array[@ui.PanEvent] = []
  let pinch : Array[@ui.PinchEvent] = []
  mt_draw(
    window,
    @ui.div()
    .id("list")
    .size(300.0)
    .overflow_y_scroll(@ui.ScrollHandle::new())
    .on_pan((e, _, _) => pan.push(e))
    .on_pinch((e, _, _) => pinch.push(e))
    .child(@ui.div().h(900.0).flex_none()),
  )
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  // 宿主已把单指拖动识别成滚动并发来滚动事件
  let scroll = (phase : @ui.TouchPhase, dy : Float) => {
    window.dispatch_touch_scroll({
      position: mt_pt(100.0, 100.0),
      delta_x: 0.0,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: phase,
    })
  }
  scroll(Started, 0.0) |> ignore
  scroll(Moved, -30.0) |> ignore
  assert_false(mt_ptr(window, Move, 1, 100.0, 140.0, 16.0))
  assert_eq(pan, [])
  // 滚动期间落下的第二根手指不启动捏合，也不接管
  assert_false(mt_ptr(window, Down, 2, 200.0, 100.0, 20.0))
  mt_ptr(window, Move, 2, 260.0, 100.0, 36.0) |> ignore
  assert_eq(pinch, [])
}

///|
test "滚动已经带动内容：之后落下的手指不启动捏合；抬手后的惯性不影响下一次触摸" {
  let window = @ui.Window::new(@ui.App::new())
  let pinch : Array[@ui.PinchEvent] = []
  mt_draw(
    window,
    @ui.div()
    .id("list")
    .size(300.0)
    .overflow_y_scroll(@ui.ScrollHandle::new())
    .on_pinch((e, _, _) => pinch.push(e))
    .child(@ui.div().h(900.0).flex_none()),
  )
  // 自己推算惯性的宿主（iOS、鸿蒙、网页）走这个入口
  let scroll = (phase : @ui.TouchPhase, dy : Float) => {
    window.dispatch_scroll({
      position: mt_pt(100.0, 100.0),
      delta_x: 0.0,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: phase,
    })
  }
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  scroll(Started, 0.0) |> ignore
  assert_true(scroll(Moved, -30.0))
  assert_false(mt_ptr(window, Down, 2, 200.0, 100.0, 20.0))
  assert_false(mt_ptr(window, Move, 2, 260.0, 100.0, 36.0))
  mt_ptr(window, Up, 2, 260.0, 100.0, 50.0) |> ignore
  mt_ptr(window, Up, 1, 100.0, 100.0, 50.0) |> ignore
  assert_eq(pinch, [])
  // 惯性
  assert_true(scroll(Moved, -10.0))
  mt_ptr(window, Down, 1, 100.0, 100.0, 500.0) |> ignore
  assert_true(mt_ptr(window, Down, 2, 200.0, 100.0, 510.0))
  mt_ptr(window, Move, 2, 260.0, 100.0, 526.0) |> ignore
  assert_true(pinch is [Begin(..), ..])
}

///|
test "平移限定方向：主方向不符时让给外层，本次触摸里再转向也不抢" {
  let window = @ui.Window::new(@ui.App::new())
  let log : Array[String] = []
  let record = (name : String) => {
    (e : @ui.PanEvent, _ : @ui.Window, _ : @ui.App) => {
      if e is Begin(..) {
        log.push(name)
      }
    }
  }
  let strip = @ui.div()
    .id("strip")
    .size(300.0)
    .on_pan(record("横"), axis=Horizontal)
  mt_draw(window, strip)
  // 竖滑带一点横向漂移，之后再横着走很远
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  assert_false(mt_ptr(window, Move, 1, 104.0, 130.0, 16.0))
  assert_false(mt_ptr(window, Move, 1, 200.0, 135.0, 32.0))
  assert_false(mt_ptr(window, Up, 1, 200.0, 135.0, 48.0))
  assert_eq(log, [])
  // 下一次触摸重新判断：横滑带一点竖向漂移
  mt_ptr(window, Down, 1, 100.0, 100.0, 500.0) |> ignore
  assert_true(mt_ptr(window, Move, 1, 130.0, 104.0, 516.0))
  mt_ptr(window, Up, 1, 130.0, 104.0, 532.0) |> ignore
  assert_eq(log, ["横"])
  // 外层接竖滑
  log.clear()
  mt_draw(
    window,
    @ui.div()
    .id("page")
    .size(300.0)
    .on_pan(record("竖"), axis=Vertical)
    .child(
      @ui.div().id("strip").size(300.0).on_pan(record("横"), axis=Horizontal),
    ),
  )
  for to in ([(104.0, 130.0), (130.0, 104.0)] : Array[(Float, Float)]) {
    mt_ptr(window, Down, 1, 100.0, 100.0, 1000.0) |> ignore
    assert_true(mt_ptr(window, Move, 1, to.0, to.1, 1016.0))
    mt_ptr(window, Up, 1, to.0, to.1, 1032.0) |> ignore
  }
  assert_eq(log, ["竖", "横"])
}

///|
test "同类手势只有最内层的胜出；不同类手势可以同时识别" {
  let window = @ui.Window::new(@ui.App::new())
  let inner : Array[String] = []
  let outer : Array[String] = []
  mt_draw(
    window,
    @ui.div()
    .id("outer")
    .size(300.0)
    .on_pinch((e, _, _) => if e is Begin(..) { outer.push("pinch") })
    .on_rotate((e, _, _) => if e is Begin(..) { outer.push("rotate") })
    .child(
      @ui.div()
      .id("inner")
      .size(300.0)
      .on_pinch((e, _, _) => if e is Begin(..) { inner.push("pinch") }),
    ),
  )
  mt_ptr(window, Down, 1, 100.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 200.0, 150.0, 0.0) |> ignore
  // 既拉开又旋转：内层拿到捏合，外层没有捏合，但拿到旋转
  mt_batch(window, [(1, 75.0, 130.0), (2, 225.0, 170.0)], 16.0) |> ignore
  assert_eq(inner, ["pinch"])
  assert_eq(outer, ["rotate"])
}

///|
test "第二根手指落在元素外：不加入，该元素的捏合不开始" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  mt_draw(
    window,
    @ui.div().id("map").size(150.0).on_pinch((e, _, _) => events.push(e)),
  )
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  // 第二根手指落在元素之外，只有一根手指在元素里，不满足捏合的两个触点
  assert_true(mt_ptr(window, Down, 2, 300.0, 100.0, 0.0))
  mt_ptr(window, Move, 2, 380.0, 100.0, 16.0) |> ignore
  assert_eq(events, [])
}

///|
test "上层元素挡住下面的元素时，下面元素的多指手势不识别" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  mt_draw(
    window,
    @ui.div()
    .id("root")
    .size(300.0)
    .child(
      @ui.div()
      .id("map")
      .absolute()
      .size(300.0)
      .on_pinch((e, _, _) => events.push(e)),
    )
    .child(@ui.div().id("sheet").absolute().size(300.0).occlude()),
  )
  mt_ptr(window, Down, 1, 100.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 200.0, 150.0, 0.0) |> ignore
  mt_batch(window, [(2, 280.0, 150.0)], 16.0) |> ignore
  assert_eq(events, [])
}

///|
test "双指轻点：两指几乎同时落下、不动、快速抬起；走远、超时或有第三指都不算" {
  let window = @ui.Window::new(@ui.App::new())
  let taps : Array[@ui.Point] = []
  mt_draw(
    window,
    @ui.div().id("map").size(300.0).on_two_finger_tap((p, _, _) => taps.push(p)),
  )
  mt_ptr(window, Down, 1, 100.0, 100.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 140.0, 120.0, 5.0) |> ignore
  mt_ptr(window, Up, 1, 100.0, 100.0, 80.0) |> ignore
  assert_eq(taps, [])
  mt_ptr(window, Up, 2, 140.0, 120.0, 90.0) |> ignore
  assert_eq(taps, [{ x: 120.0, y: 110.0, }])
  taps.clear()
  // 一根手指走远
  mt_ptr(window, Down, 1, 100.0, 100.0, 1000.0) |> ignore
  mt_ptr(window, Down, 2, 140.0, 120.0, 1000.0) |> ignore
  mt_ptr(window, Move, 1, 130.0, 100.0, 1016.0) |> ignore
  mt_ptr(window, Up, 1, 130.0, 100.0, 1032.0) |> ignore
  mt_ptr(window, Up, 2, 140.0, 120.0, 1032.0) |> ignore
  // 按得太久
  mt_ptr(window, Down, 1, 100.0, 100.0, 2000.0) |> ignore
  mt_ptr(window, Down, 2, 140.0, 120.0, 2000.0) |> ignore
  mt_ptr(window, Up, 1, 100.0, 100.0, 2700.0) |> ignore
  mt_ptr(window, Up, 2, 140.0, 120.0, 2700.0) |> ignore
  // 第三根手指
  mt_ptr(window, Down, 1, 100.0, 100.0, 3000.0) |> ignore
  mt_ptr(window, Down, 2, 140.0, 120.0, 3000.0) |> ignore
  mt_ptr(window, Down, 3, 180.0, 120.0, 3010.0) |> ignore
  mt_ptr(window, Up, 3, 180.0, 120.0, 3050.0) |> ignore
  mt_ptr(window, Up, 2, 140.0, 120.0, 3060.0) |> ignore
  mt_ptr(window, Up, 1, 100.0, 100.0, 3070.0) |> ignore
  assert_eq(taps, [])
}

///|
test "系统取消：已开始的手势收到 Cancel，之后的触点事件忽略" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PinchEvent] = []
  mt_draw(
    window,
    @ui.div().id("map").size(300.0).on_pinch((e, _, _) => events.push(e)),
  )
  mt_ptr(window, Down, 1, 100.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 200.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Move, 2, 260.0, 150.0, 16.0) |> ignore
  events.clear()
  mt_ptr(window, Cancel, 1, 100.0, 150.0, 32.0) |> ignore
  assert_eq(events, [Cancel])
  assert_eq(window.pointer_count(), 0)
  mt_ptr(window, Move, 2, 300.0, 150.0, 48.0) |> ignore
  assert_eq(events, [Cancel])
}

///|
test "重绘后换用最新的处理器；元素消失时手势取消" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[String] = []
  fn build(tag : String, present : Bool) -> @ui.Div {
    let root = @ui.div().id("root").size(300.0)
    if present {
      root.child(
        @ui.div()
        .id("map")
        .size(300.0)
        .on_pinch((e, _, _) => {
          match e {
            Update(scale~, ..) => events.push("\{tag}:\{scale.to_int()}")
            Cancel => events.push("\{tag}:cancel")
            _ => ()
          }
        }),
      )
    } else {
      root
    }
  }

  mt_draw(window, build("a", true))
  mt_ptr(window, Down, 1, 100.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Down, 2, 200.0, 150.0, 0.0) |> ignore
  mt_ptr(window, Move, 2, 300.0, 150.0, 16.0) |> ignore
  mt_draw(window, build("b", true))
  mt_ptr(window, Move, 2, 400.0, 150.0, 32.0) |> ignore
  assert_eq(events, ["a:2", "b:3"])
  mt_draw(window, build("c", false))
  assert_eq(events, ["a:2", "b:3", "b:cancel"])
  mt_ptr(window, Move, 2, 350.0, 150.0, 48.0) |> ignore
  assert_eq(events.length(), 3)
}
