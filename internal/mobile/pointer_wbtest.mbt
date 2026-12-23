///|
fn pointer_window(
  clicks : Ref[Int32],
  pinches : Array[@ui.PinchEvent],
) -> @ui.Window {
  let window = @ui.Window::new(@ui.App::new())
  window.draw(
    @ui.div()
    .id("map")
    .size(300.0)
    .on_click((_, _, _) => clicks.val += 1)
    .on_pinch((e, _, _) => pinches.push(e))
    .into_any(),
    400.0,
    400.0,
    1.0,
  )
  window
}

///|
test "触点入口：两指捏合接管序列，返回 true；之后宿主迟到的轻点、长按和滚动被丢弃" {
  let clicks = Ref(0)
  let pinches = []
  let window = pointer_window(clicks, pinches)
  assert_false(dispatch_pointer(window, 0, 1, 100.0, 150.0, 0.0, false))
  assert_true(dispatch_pointer(window, 0, 2, 200.0, 150.0, 0.0, false))
  assert_true(dispatch_pointer(window, 1, 2, 260.0, 150.0, 16.0, false))
  assert_true(pinches.length() >= 2)
  // 宿主已经识别出的单指手势：全部丢弃
  dispatch_touch(window, 3, { x: 100.0, y: 150.0, })
  dispatch_touch(window, 8, { x: 100.0, y: 150.0, })
  assert_eq(clicks.val, 0)
  assert_false(dispatch_gesture(window, 24, 100.0, 150.0, 0.0, 0.0))
  assert_true(single_finger_suppressed(window, 4))
  assert_true(single_finger_suppressed(window, 9))
  // 两指抬起后仍保持，吞掉抬手时才到的轻点
  assert_true(dispatch_pointer(window, 2, 2, 260.0, 150.0, 32.0, false))
  assert_true(dispatch_pointer(window, 2, 1, 100.0, 150.0, 32.0, false))
  dispatch_touch(window, 3, { x: 100.0, y: 150.0, })
  assert_eq(clicks.val, 0)
  // 下一次落下才解除，新序列里的轻点照常
  assert_false(dispatch_pointer(window, 0, 1, 100.0, 150.0, 1000.0, false))
  dispatch_touch(window, 3, { x: 100.0, y: 150.0, })
  assert_eq(clicks.val, 1)
  assert_false(single_finger_suppressed(window, 3))
  // 返回手势、系统手势等其它编号不受影响
  assert_false(single_finger_suppressed(window, 14))
}

///|
test "触点入口：单指没越过阈值时不接管，宿主的轻点照常" {
  let clicks = Ref(0)
  let window = pointer_window(clicks, [])
  assert_false(dispatch_pointer(window, 0, 1, 100.0, 150.0, 0.0, false))
  assert_false(dispatch_pointer(window, 2, 1, 100.0, 150.0, 40.0, false))
  dispatch_touch(window, 3, { x: 100.0, y: 150.0, })
  assert_eq(clicks.val, 1)
}

///|
test "触点入口：同一批移动用 more 标记，最后一个到达时才识别" {
  let clicks = Ref(0)
  let pinches : Array[@ui.PinchEvent] = []
  let window = pointer_window(clicks, pinches)
  dispatch_pointer(window, 0, 1, 100.0, 150.0, 0.0, false) |> ignore
  dispatch_pointer(window, 0, 2, 200.0, 150.0, 0.0, false) |> ignore
  // 一根手指单独动了 12 像素：若立刻识别会误判为捏合，批量到齐后间距不变
  dispatch_pointer(window, 1, 1, 112.0, 150.0, 16.0, true) |> ignore
  assert_eq(pinches, [])
  dispatch_pointer(window, 1, 2, 212.0, 150.0, 16.0, false) |> ignore
  assert_eq(pinches, [])
}

///|
test "触点阶段编码：0 按下、1 移动、2 抬起、3 取消" {
  let clicks = Ref(0)
  let pinches = []
  let window = pointer_window(clicks, pinches)
  dispatch_pointer(window, 0, 7, 10.0, 10.0, 0.0, false) |> ignore
  assert_eq(window.pointer_count(), 1)
  dispatch_pointer(window, 3, 7, 10.0, 10.0, 5.0, false) |> ignore
  assert_eq(window.pointer_count(), 0)
}
