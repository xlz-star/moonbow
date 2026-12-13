///|
test "触屏长按在原位置开一次右键菜单，不点穿；后续轻点独立计数" {
  let app = @ui.App::new()
  app.set_clock(() => 0.0)
  let window = @ui.Window::new(app)
  let menu : Array[@ui.Point] = []
  let released : Array[@ui.Point] = []
  let clicks : Array[Int32] = []
  let target = @ui.div()
    .id("field")
    .size(80.0)
    .on_mouse_down(Right, (event, win, _) => {
      menu.push(event.position)
      win.stop_propagation()
    })
    .on_mouse_up(Right, (event, _, _) => released.push(event.position))
    .on_click((_, win, _) => clicks.push(win.click_count()))
  window.draw(target.into_any(), 300.0, 200.0, 2.0)
  let at : @ui.Point = { x: 65.5, y: 58.0, }
  dispatch_touch(window, 8, at, 0.0, 0.0)
  assert_eq(menu, [at])
  assert_eq(released, [at])
  assert_eq(clicks, [])
  assert_eq(window.mouse_position(), None)
  dispatch_touch(window, 3, at, 0.0, 0.0)
  dispatch_touch(window, 3, at, 0.0, 0.0)
  assert_eq(clicks, [1, 2])
  dispatch_touch(window, 8, at, 0.0, 0.0)
  dispatch_touch(window, 3, at, 0.0, 0.0)
  assert_eq(clicks, [1, 2, 1])
  dispatch_touch(window, 8, { x: 100.0, y: 58.0, }, 0.0, 0.0)
  assert_eq(menu, [at, at])
  assert_eq(released, [at, at])
}

///|
test "滚动只向触点下的元素交付开始、位移和结束，结束后清除悬停" {
  let window = @ui.Window::new(@ui.App::new())
  let scroll : Array[(@ui.TouchPhase, Float)] = []
  let buttons : Array[@ui.MouseButton] = []
  let target = @ui.div()
    .size(90.0)
    .on_mouse_down(Right, (e, _, _) => buttons.push(e.button))
    .on_mouse_down(Left, (e, _, _) => buttons.push(e.button))
    .on_scroll_wheel((e, _, _) => scroll.push((e.touch_phase, e.delta_y)))
  window.draw(target.into_any(), 300.0, 200.0, 1.0)
  let at : @ui.Point = { x: 30.0, y: 20.0, }
  dispatch_touch(window, 4, at, 0.0, 0.0)
  dispatch_touch(window, 5, at, 0.0, -26.0)
  assert_eq(window.mouse_position(), Some(at))
  dispatch_touch(window, 6, at, 0.0, 0.0)
  assert_eq(scroll, [(Started, 0.0), (Moved, -26.0), (Ended, 0.0)])
  assert_eq(window.mouse_position(), None)
  assert_eq(buttons, [])
}
