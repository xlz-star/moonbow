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
  dispatch_touch(window, 8, at)
  assert_eq(menu, [at])
  assert_eq(released, [at])
  assert_eq(clicks, [])
  assert_eq(window.mouse_position(), None)
  dispatch_touch(window, 3, at)
  dispatch_touch(window, 3, at)
  assert_eq(clicks, [1, 2])
  dispatch_touch(window, 8, at)
  dispatch_touch(window, 3, at)
  assert_eq(clicks, [1, 2, 1])
  dispatch_touch(window, 8, { x: 100.0, y: 58.0, })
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
  dispatch_scroll(window, 4, at, 0.0, 0.0) |> ignore
  dispatch_scroll(window, 5, at, 0.0, -26.0) |> ignore
  assert_eq(window.mouse_position(), Some(at))
  dispatch_scroll(window, 6, at, 0.0, 0.0) |> ignore
  assert_eq(scroll, [(Started, 0.0), (Moved, -26.0), (Ended, 0.0)])
  assert_eq(window.mouse_position(), None)
  assert_eq(buttons, [])
}

///|
test "滚动位移告诉宿主画面有没有动：快速滑到底以后惯性停得下来，紧接着的轻点有效" {
  let window = @ui.Window::new(@ui.App::new())
  let scroll = @ui.ScrollHandle::new()
  let clicks : Ref[Int32] = Ref(0)
  let draw = () => {
    window.draw(
      @ui.div()
      .id("page")
      .size(90.0)
      .overflow_y_scroll(scroll)
      .on_click((_, _, _) => clicks.val += 1)
      .child(@ui.div().h(150.0).flex_none())
      .into_any(),
      300.0,
      200.0,
      1.0,
    )
  }
  draw()
  let at : @ui.Point = { x: 30.0, y: 20.0, }
  dispatch_scroll(window, 4, at, 0.0, 0.0) |> ignore
  let mut frames = 0
  while dispatch_scroll(window, 5, at, 0.0, -26.0) && frames < 10 {
    frames += 1
    draw()
  }
  assert_eq((frames, scroll.offset()), (3, 60.0))
  dispatch_scroll(window, 6, at, 0.0, 0.0) |> ignore
  dispatch_touch(window, 3, at)
  assert_eq(clicks.val, 1)
}

///|
test "预测返回、侧滑和面板相互排斥，取消后的旧事件不能再次提交" {
  let w = @ui.Window::new(@ui.App::new())
  let back = []
  let pan = []
  w.on_back(
    "route",
    (e, _, _) => {
      back.push(e)
      true
    },
    pan=(e, _, _) => {
      pan.push(e)
      true
    },
  )
  assert_true(dispatch_gesture(w, 22, 0, 0, 0, 0))
  assert_true(dispatch_gesture(w, 14, 0, 0, 0.1, 0))
  assert_false(dispatch_gesture(w, 18, 24, 30, 0, 20))
  assert_true(dispatch_gesture(w, 15, 0, 0, 0.6, 0))
  assert_true(dispatch_gesture(w, 16, 0, 0, 0, 0))
  assert_false(dispatch_gesture(w, 23, 0, 0, 0.8, 2))
  assert_true(dispatch_gesture(w, 14, 1, 0, 0.2, 0))
  assert_true(dispatch_gesture(w, 17, 0, 0, 0, 0))
  assert_true(dispatch_gesture(w, 14, 0, 0, 0.1, 0))
  assert_true(dispatch_gesture(w, 23, 0, 0, 0.3, -1.5))
  assert_eq(back, [
    Started(right=false, progress=0.1),
    Progress(0.6),
    Cancelled,
    Started(right=true, progress=0.2),
    Invoked,
    Started(right=false, progress=0.1),
    Released(0.3, -1.5),
  ])
  assert_false(dispatch_gesture(w, 18, 24, 30, 21, 20))
  assert_true(dispatch_gesture(w, 18, 24, 30, 4, 20))
  assert_false(dispatch_gesture(w, 14, 0, 0, 0, 0))
  assert_true(dispatch_gesture(w, 19, 5, 60, 70, 200))
  assert_true(dispatch_gesture(w, 20, 5, 64, 70, 250))
  assert_eq(pan, [Begin({ x: 24, y: 30, }, 20), Move(60), End(64, 250)])
}

///|
test "底栏跨帧接管子项横拖，越界松手，轻点只点击一次，竖滑和返回取消按压" {
  let w = @ui.Window::new(@ui.App::new())
  let bar : Array[@ui.TouchEvent] = []
  let item : Array[@ui.TouchEvent] = []
  let clicks = Ref(0)
  fn draw() {
    let div = @ui.div()
      .id("bar")
      .translate(20, 0)
      .w(100)
      .h(60)
      .on_touch((e, _, _) => bar.push(e), horizontal=true)
      .child(
        @ui.div()
        .id("item")
        .occlude()
        .size(48)
        .on_touch((e, _, _) => item.push(e))
        .on_click((_, _, _) => clicks.val += 1),
      )
    w.draw(div.into_any(), 300, 200, 2)
  }
  draw()
  let p : @ui.Point = { x: 30, y: 20, }
  let send = (kind, x, y) => dispatch_gesture(w, kind, x, y, 0, 0)
  assert_false(send(24, 5, 20))
  assert_true(send(24, 30, 20))
  assert_eq(item, [Down(p)])
  assert_eq(clicks.val, 0)
  draw()
  assert_true(send(25, 80, 23))
  draw()
  assert_true(send(26, 180, 90))
  assert_eq(bar, [Down(p), Move({ x: 80, y: 23, }), Up({ x: 180, y: 90, })])
  assert_eq(item, [Down(p), Cancel])
  assert_eq(clicks.val, 0)
  bar.clear()
  assert_true(send(24, 30, 20))
  assert_true(send(26, 30, 20))
  dispatch_touch(w, 3, p)
  assert_eq(bar, [Down(p), Up(p)])
  assert_eq(clicks.val, 1)
  bar.clear()
  assert_true(send(24, 30, 20))
  assert_false(send(25, 31, 60))
  assert_false(send(26, 31, 60))
  w.on_back("route", (_, _, _) => true)
  assert_true(send(24, 30, 20))
  assert_true(send(14, 0, 0))
  assert_false(send(26, 30, 20))
  assert_true(send(16, 0, 0))
  assert_true(send(24, 30, 20))
  assert_true(send(27, 0, 0))
  assert_false(send(26, 30, 20))
  assert_eq(bar, [Down(p), Cancel, Down(p), Cancel, Down(p), Cancel])
  assert_eq(clicks.val, 1)
}

///|
test "收到内存警告：前台只清掉没在显示的图片" {
  let window = @ui.Window::new(@ui.App::new())
  running.val = Some(
    Host::new(window, (_, _) => (), @scene.rgb(0xFFFFFFU), _ => (), (_, _, _) => {
      fail("这个测试不绘制")
    }),
  )
  let picture = (key : String) => {
    let source : @ui.ImageSource = Rgba(
      key~,
      width=2,
      height=2,
      pixels=Bytes::make(16, b'\xFF'),
    )
    @ui.img(source).size(20.0)
  }
  window.draw(
    @ui.div().child(picture("a")).child(picture("b")).into_any(),
    100.0,
    100.0,
    1.0,
  )
  window.draw(@ui.div().child(picture("a")).into_any(), 100.0, 100.0, 1.0)
  assert_eq(window.atlas().image_ids().length(), 2)
  event(7, 1.0, 0.0, 0.0, 0.0) |> ignore
  assert_eq(window.atlas().image_ids(), [window.scene().images()[0].image])
  stop()
}
