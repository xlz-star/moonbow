///|
fn touch_scroll(
  window : @ui.Window,
  phase : @ui.TouchPhase,
  dy : Float,
  dx~ : Float = 0.0,
  momentum~ : Bool = false,
) -> Bool {
  window.dispatch_touch_scroll(
    {
      position: pt(20.0, 20.0),
      delta_x: dx,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: phase,
    },
    momentum~,
  )
}

///|
test "手指离开后只推进原列表，跨帧到顶不下拉刷新、不滚动外层，也不产生悬停" {
  let window = @ui.Window::new(@ui.App::new())
  let inner = @ui.ScrollHandle::new()
  let outer = @ui.ScrollHandle::new()
  let events = []
  let tree = () => {
    @ui.div()
    .size(100.0)
    .flex_col()
    .overflow_y_scroll(outer)
    .child(
      @ui.div()
      .size(100.0)
      .flex_none()
      .overflow_y_scroll(inner)
      .on_scroll_wheel((e, _, _) => events.push(e.touch_phase))
      .child(@ui.div().h(300.0).flex_none()),
    )
    .child(@ui.div().h(200.0).flex_none())
  }
  inner.scroll_to(60.0)
  outer.scroll_to(10.0)
  frame(window, tree())
  touch_scroll(window, Started, 0.0) |> ignore
  assert_true(touch_scroll(window, Moved, 15.0))
  frame(window, tree())
  assert_true(touch_scroll(window, Ended, 0.0))
  assert_true(touch_scroll(window, Moved, 25.0, momentum=true))
  assert_eq(inner.offset(), 20.0)
  frame(window, tree())
  assert_true(touch_scroll(window, Moved, 60.0, momentum=true))
  assert_false(touch_scroll(window, Moved, 100.0, momentum=true))
  assert_eq((inner.offset(), outer.offset()), (0.0, 10.0))
  assert_eq(events, [Started, Ended])
  assert_eq(window.mouse_position(), None)
}

///|
test "横向拖动被侧滑手势接管时，不复用之前的滚动目标或重复触发侧滑" {
  let window = @ui.Window::new(@ui.App::new())
  let scroll = @ui.ScrollHandle::new()
  let moved : Ref[Float] = Ref(0.0)
  let ends = Ref(0)
  frame(
    window,
    x_strip(scroll, 10).child(
      @ui.div()
      .absolute()
      .size(40.0)
      .on_scroll_wheel((e, win, _) => {
        if e.delta_x > 0.0 {
          moved.val += e.delta_x
          win.stop_propagation()
        }
        if e.touch_phase == Ended {
          ends.val += 1
        }
      }),
    ),
  )
  touch_scroll(window, Started, 0.0) |> ignore
  assert_true(touch_scroll(window, Moved, 0.0, dx=-40.0))
  assert_false(touch_scroll(window, Moved, 0.0, dx=25.0))
  assert_false(touch_scroll(window, Ended, 0.0))
  assert_false(touch_scroll(window, Moved, 0.0, dx=100.0, momentum=true))
  assert_eq((moved.val, ends.val), (25.0, 1))
  assert_eq(scroll.offset_x(), 40.0)
}

///|
test "按停、页面替换或遮挡后，旧惯性不能滚动原页面或新页面" {
  let window = @ui.Window::new(@ui.App::new())
  let old = @ui.ScrollHandle::new()
  let next = @ui.ScrollHandle::new()
  for i in 0..<3 {
    frame(window, x_strip(old, 10))
    touch_scroll(window, Started, 0.0) |> ignore
    assert_true(touch_scroll(window, Moved, 0.0, dx=-10.0))
    assert_true(touch_scroll(window, Ended, 0.0))
    assert_true(touch_scroll(window, Moved, 0.0, dx=-10.0, momentum=true))
    match i {
      0 => touch_scroll(window, Ended, 0.0, momentum=true) |> ignore
      1 => frame(window, x_strip(next, 10))
      _ =>
        frame(
          window,
          @ui.div()
          .child(x_strip(old, 10))
          .child(@ui.div().absolute().top(0.0).left(0.0).size(100.0).occlude()),
        )
    }
    assert_false(touch_scroll(window, Moved, 0.0, dx=-15.0, momentum=true))
  }
  assert_eq((old.offset_x(), next.offset_x()), (60.0, 0.0))
}

///|
test "变高列表的惯性跨布局保留行锚点并在底部停止" {
  let window = @ui.Window::new(@ui.App::new())
  let heights : Array[Float] = [30.0, 50.0, 40.0, 60.0, 20.0]
  let state = @ui.ListState::new(heights.length())
  draw_list(window, state, heights) |> ignore
  touch_scroll(window, Started, 0.0) |> ignore
  assert_true(touch_scroll(window, Moved, -25.0))
  assert_true(touch_scroll(window, Ended, 0.0))
  draw_list(window, state, heights) |> ignore
  assert_true(touch_scroll(window, Moved, -20.0, momentum=true))
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 1), -15.0)
  assert_true(touch_scroll(window, Moved, -80.0, momentum=true))
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 4), 80.0)
  assert_false(touch_scroll(window, Moved, -25.0, momentum=true))
}

///|
test "多行编辑区抬手后继续滚动，光标位置随内容移动" {
  let (app, window, input, _) = area_window()
  input.update(app, (state, cx) => state.set_text("a\nb\nc\nd\ne\nf", cx))
  redraw_form(window)
  let y = window.ime_cursor_bounds().unwrap().y
  touch_scroll(window, Started, 0.0) |> ignore
  assert_true(touch_scroll(window, Moved, 5.0))
  assert_true(touch_scroll(window, Ended, 0.0))
  redraw_form(window)
  assert_true(touch_scroll(window, Moved, 10.0, momentum=true))
  redraw_form(window)
  assert_eq(window.ime_cursor_bounds().unwrap().y, y + 15.0)
}
