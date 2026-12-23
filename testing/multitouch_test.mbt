///|
test "pinch：张开两指，捏合回调收到累计缩放和质心；抬起后速度为正" {
  let tester = @testing.Tester::new(input=Touch)
  let events : Array[@ui.PinchEvent] = []
  tester.mount_element(() => {
    @ui.div()
    .id("photo")
    .size(300.0)
    .on_pinch((e, _, _) => events.push(e))
    .into_any()
  })
  tester.pinch(@testing.by_id("photo"), from=80.0, to=240.0)
  guard events[events.length() - 1] is End(scale~, velocity~) else {
    fail("最后应是 End")
  }
  assert_eq(scale, 3.0)
  assert_true(velocity > 0.0)
  guard events[1] is Update(scale~, focal~, ..) else { fail("应有 Update") }
  assert_true(scale > 1.0)
  assert_eq(focal, { x: 150.0, y: 150.0, })
}

///|
test "rotate_at：顺时针转 0.8 弧度，旋转回调的累计角度为正" {
  let tester = @testing.Tester::new(input=Touch)
  let angles : Array[Float] = []
  tester.mount_element(() => {
    @ui.div()
    .id("dial")
    .size(300.0)
    .on_rotate((e, _, _) => if e is Update(angle~, ..) { angles.push(angle) })
    .into_any()
  })
  tester.rotate_at({ x: 150.0, y: 150.0, }, angle=0.8, span=120.0)
  assert_true((angles[angles.length() - 1] - 0.8).abs() < 0.01)
}

///|
test "two_finger_pan_at：双指平移累计位移，单指平移的元素不响应双指" {
  let tester = @testing.Tester::new(input=Touch)
  let two : Array[@ui.PanEvent] = []
  let one : Array[@ui.PanEvent] = []
  tester.mount_element(() => {
    @ui.div()
    .id("canvas")
    .size(300.0)
    .flex_col()
    .child(
      @ui.div()
      .id("two")
      .w(300.0)
      .h(100.0)
      .on_pan((e, _, _) => two.push(e), min_pointers=2, max_pointers=2),
    )
    .child(
      @ui.div().id("one").w(300.0).h(100.0).on_pan((e, _, _) => one.push(e)),
    )
    .into_any()
  })
  tester.two_finger_pan_at({ x: 150.0, y: 50.0, }, 60.0, 20.0)
  guard two[two.length() - 2] is Update(total~, ..) else {
    fail("应有 Update")
  }
  assert_eq(total, { x: 60.0, y: 20.0, })
  assert_true(two[two.length() - 1] is End(pointers=1, ..))
  // 同样的双指平移落在只接受单指平移的元素上：触点数不符合，不识别
  tester.two_finger_pan_at({ x: 150.0, y: 150.0, }, 60.0, 20.0)
  assert_true(one.all(e => !(e is Update(..))))
}

///|
test "two_finger_tap：快速轻点触发，按太久不触发；claimed 在第二指落下后为真" {
  let tester = @testing.Tester::new(input=Touch)
  let taps : Array[@ui.Point] = []
  tester.mount_element(() => {
    @ui.div()
    .id("map")
    .size(300.0)
    .on_two_finger_tap((p, _, _) => taps.push(p))
    .into_any()
  })
  tester.two_finger_tap(@testing.by_id("map"))
  assert_eq(taps, [{ x: 150.0, y: 150.0, }])
  tester.two_finger_tap_at({ x: 150.0, y: 150.0, }, hold=900.0)
  assert_eq(taps.length(), 1)
  let touches = tester.start_touches([{ x: 100.0, y: 100.0, }])
  assert_false(touches.claimed())
  touches.add_finger({ x: 200.0, y: 100.0, }) |> ignore
  assert_true(touches.claimed())
  assert_eq(touches.count(), 2)
  touches.cancel()
  assert_eq(touches.count(), 0)
}
