///|
/// 200 x 100 的窗口里画一个占满的列表，第 i 项高 `heights[i]`、底色 `color(i)`；
/// 记下本帧构建了哪些项。
fn draw_list(
  window : @ui.Window,
  state : @ui.ListState,
  heights : Array[Float],
) -> Array[Int32] {
  let built = []
  window.draw(
    @ui.div()
    .size_full()
    .flex_col()
    .child(
      @ui.list(state, @ui.div().flex_1().min_h(0.0).style(), i => {
        built.push(i)
        @ui.div().h(heights[i]).bg(color(i.reinterpret_as_uint()))
      }),
    )
    .into_any(),
    200.0,
    100.0,
    1.0,
  )
  built
}

///|
fn item_y(window : @ui.Window, i : Int32) -> Float {
  bounds_of(window, color(i.reinterpret_as_uint())).y
}

///|
test "list：只构建看得见的项，按量出的高度依次排；滚轮按锚点滚动，滚过头时贴着末尾" {
  let window = @ui.Window::new(@ui.App::new())
  let heights : Array[Float] = [30.0, 50.0, 40.0, 60.0, 20.0, 70.0]
  let state = @ui.ListState::new(heights.length())
  assert_eq(draw_list(window, state, heights), [0, 1, 2])
  assert_eq([0, 1, 2].map(i => item_y(window, i)), [0.0, 30.0, 80.0])
  // 往下滚 45：第 1 项露出下面 35，第 3 项开始出现
  wheel_at(window, 10.0, 10.0, -45.0)
  assert_eq(draw_list(window, state, heights), [1, 2, 3])
  assert_eq([1, 2, 3].map(i => item_y(window, i)), [-15.0, 35.0, 75.0])
  // 滚过头：最后一项的底边贴着可视区域底边
  wheel_at(window, 10.0, 10.0, -1000.0)
  draw_list(window, state, heights) |> ignore
  let last = bounds_of(window, color(5))
  assert_eq(last.y + last.height, 100.0)
  assert_eq(item_y(window, 4), 10.0)
  // 再往上滚回开头，开头之前不能再滚
  wheel_at(window, 10.0, 10.0, 1000.0)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 0), 0.0)
}

///|
test "list：可视区域上面的项变高时，看着的内容不动；可视区域里的项变高时下面的跟着挪" {
  let window = @ui.Window::new(@ui.App::new())
  let heights : Array[Float] = [30.0, 50.0, 40.0, 60.0, 20.0, 70.0]
  let state = @ui.ListState::new(heights.length())
  draw_list(window, state, heights) |> ignore
  wheel_at(window, 10.0, 10.0, -85.0)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 2), -5.0)
  // 第 0、1 项在上面，变高不影响
  heights[0] = 300.0
  heights[1] = 10.0
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 2), -5.0)
  assert_eq(item_y(window, 3), 35.0)
  // 第 2 项就是锚点项，变高时下面的项往下挪
  heights[2] = 80.0
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 2), -5.0)
  assert_eq(item_y(window, 3), 75.0)
}

///|
test "list：底部对齐时内容不满一屏贴着底边，变多后跟着末尾；往上滚就不再跟着，滚回最后又跟着" {
  let window = @ui.Window::new(@ui.App::new())
  let heights : Array[Float] = [30.0, 20.0]
  let state = @ui.ListState::new(heights.length(), alignment=Bottom)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 0), 50.0)
  assert_eq(item_y(window, 1), 80.0)
  // 末尾加了三项：最后一项贴着底边，只构建最后几项
  for h in ([40.0, 50.0, 25.0] : Array[Float]) {
    heights.push(h)
  }
  state.set_count(heights.length())
  assert_eq(draw_list(window, state, heights), [4, 3, 2])
  assert_eq(item_y(window, 4), 75.0)
  assert_true(state.is_following_tail())
  // 往上滚 30：不再跟着末尾，再加内容时看着的位置不变
  wheel_at(window, 10.0, 10.0, 30.0)
  draw_list(window, state, heights) |> ignore
  assert_true(!state.is_following_tail())
  let before = item_y(window, 3)
  heights.push(60.0)
  state.set_count(heights.length())
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 3), before)
  // 滚回最后：又跟着末尾
  wheel_at(window, 10.0, 10.0, -1000.0)
  draw_list(window, state, heights) |> ignore
  assert_true(state.is_following_tail())
  let last = bounds_of(window, color(5))
  assert_eq(last.y + last.height, 100.0)
}

///|
test "list：没画过的项不留布局树；滚动条按估计的总高度画" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let heights : Array[Float] = Array::make(200, 25.0)
  let state = @ui.ListState::new(heights.length())
  assert_eq(draw_list(window, state, heights), [0, 1, 2, 3])
  let thumbs = () => {
    window
    .scene()
    .quads()
    .iter()
    .filter(q => q.background == Solid(@scene.rgba(0x00000047U)))
    .to_array()
  }
  // 滚动条平时不显示
  assert_eq(thumbs().length(), 0)
  // 滚到第 100 项
  state.scroll_to_item(100)
  assert_eq(draw_list(window, state, heights), [100, 101, 102, 103])
  assert_eq(item_y(window, 100), 0.0)
  // 滚动后滚动条淡入；淡入完成后长度约为可视高度 / 总高度（100 / 5000），至少 24
  now.val = 200.0
  draw_list(window, state, heights) |> ignore
  let thumb = thumbs()
  assert_eq(thumb.length(), 1)
  assert_eq(thumb[0].bounds.height, 24.0)
}

///|
test "list：文字倍数变了，看着的那一项不动，没露出来的项按新高度估计" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let heights : Array[Float] = Array::make(50, 40.0)
  let state = @ui.ListState::new(heights.length())
  // 从头滚到中间，前面的项都量过
  draw_list(window, state, heights) |> ignore
  for _ in 0..<27 {
    wheel_at(window, 10.0, 10.0, -30.0)
    draw_list(window, state, heights) |> ignore
  }
  assert_eq(item_y(window, 20), -10.0)
  assert_eq(@ui.ScrollTarget::scroll_range(state), 1900.0)
  app.set_text_scale(2.0)
  heights.fill(80.0)
  assert_eq(draw_list(window, state, heights), [20, 21])
  // 滚出顶边的比例不变：40 里的 10，80 里的 20
  assert_eq(item_y(window, 20), -20.0)
  assert_eq(@ui.ScrollTarget::scroll_range(state), 3900.0)
  // 高度不跟着倍数变的项（图片）：锚点和位置都不动
  app.set_text_scale(3.0)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 20), -20.0)
  // 往回滚时按新高度走，不会跳
  wheel_at(window, 10.0, 10.0, 30.0)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 19), -70.0)
}

///|
test "list：中间增删几项，看着的内容不动；停在开头时新加的直接看得见" {
  let window = @ui.Window::new(@ui.App::new())
  let heights : Array[Float] = Array::makei(20, i => 30.0 + Float::from_int(i))
  let state = @ui.ListState::new(heights.length())
  draw_list(window, state, heights) |> ignore
  state.scroll_to_item(10)
  state.scroll_by(5.0) |> ignore
  draw_list(window, state, heights) |> ignore
  // 前面去掉两项、换成三项：原来的第 10 项成了第 11 项
  heights.remove(2) |> ignore
  heights.remove(2) |> ignore
  for _ in 0..<3 {
    heights.insert(2, 25.0)
  }
  state.splice(2, 2, 3)
  draw_list(window, state, heights) |> ignore
  assert_eq((state.count(), item_y(window, 11)), (21, -5.0))
  assert_eq(bounds_of(window, color(11)).height, 40.0)
  // 去掉正停在顶边的那一项：下一项顶上来
  heights.remove(11) |> ignore
  state.splice(11, 1, 0)
  draw_list(window, state, heights) |> ignore
  assert_eq(
    (item_y(window, 11), bounds_of(window, color(11)).height),
    (0.0, 41.0),
  )
  // 停在开头
  state.scroll_to_item(0)
  draw_list(window, state, heights) |> ignore
  heights.insert(0, 77.0)
  state.splice(0, 0, 1)
  draw_list(window, state, heights) |> ignore
  assert_eq(
    (item_y(window, 0), bounds_of(window, color(0)).height),
    (0.0, 77.0),
  )
  // 超出范围的参数收回来，全部去掉
  state.splice(-3, 1000, 0)
  assert_eq(draw_list(window, state, []), [])
  assert_eq(state.count(), 0)
}

///|
test "滚动目标：list 和滚动句柄都说得准一段位移用掉多少" {
  let window = @ui.Window::new(@ui.App::new())
  let heights : Array[Float] = [30.0, 50.0, 40.0, 60.0, 20.0]
  let state = @ui.ListState::new(heights.length())
  // 滚到末尾再回来，每一项都量过；全长 200，可视 100
  state.scroll_to_end()
  draw_list(window, state, heights) |> ignore
  state.scroll_to_item(0)
  draw_list(window, state, heights) |> ignore
  assert_eq(@ui.ScrollTarget::scroll_content(state, -10.0), 0.0)
  assert_eq(@ui.ScrollTarget::scroll_content(state, 60.0), 60.0)
  draw_list(window, state, heights) |> ignore
  // 只算不滚
  assert_eq(@ui.ScrollTarget::scroll_room(state, 90.0), 40.0)
  assert_eq(@ui.ScrollTarget::scroll_room(state, -90.0), -60.0)
  assert_eq(@ui.ScrollTarget::scroll_content(state, 90.0), 40.0)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 4), 80.0)
  assert_eq(@ui.ScrollTarget::scroll_content(state, 5.0), 0.0)
  assert_eq(@ui.ScrollTarget::scroll_content(state, -130.0), -100.0)
  draw_list(window, state, heights) |> ignore
  assert_eq(item_y(window, 0), 0.0)
  let scroll = @ui.ScrollHandle::new()
  window.draw(
    @ui.div()
    .size(100.0)
    .overflow_y_scroll(scroll)
    .child(@ui.div().h(150.0).flex_none())
    .into_any(),
    100.0,
    100.0,
    1.0,
  )
  assert_eq(@ui.ScrollTarget::scroll_content(scroll, 30.0), 30.0)
  assert_eq(@ui.ScrollTarget::scroll_room(scroll, 30.0), 20.0)
  assert_eq(scroll.offset(), 30.0)
  assert_eq(@ui.ScrollTarget::scroll_content(scroll, -99.0), -30.0)
}

///|
test "list：横着滚留给行里的横条，竖着滚归列表" {
  let window = @ui.Window::new(@ui.App::new())
  let state = @ui.ListState::new(10)
  let strip = @ui.ScrollHandle::new()
  let draw = () => {
    window.draw(
      @ui.div()
      .size_full()
      .flex_col()
      .child(
        @ui.list(state, @ui.div().flex_1().min_h(0.0).style(), _ => {
          @ui.div()
          .w_full()
          .h(50.0)
          .flex_row()
          .overflow_x_scroll(strip)
          .child(@ui.div().w(900.0).h(50.0).flex_none())
        }),
      )
      .into_any(),
      200.0,
      100.0,
      1.0,
    )
  }
  let wheel = (dx : Float, dy : Float) => {
    window.dispatch_mouse_event(
      ScrollWheel({
        position: { x: 10.0, y: 10.0, },
        delta_x: dx,
        delta_y: dy,
        modifiers: @ui.Modifiers::none(),
        precise: true,
        touch_phase: Moved,
      }),
    )
    draw()
  }
  draw()
  wheel(-40.0, 0.0)
  wheel(-20.0, -5.0)
  assert_eq(strip.offset_x(), 60.0)
  assert_eq(@ui.ScrollTarget::scroll_room(state, -100.0), 0.0)
  wheel(-5.0, -20.0)
  assert_eq(strip.offset_x(), 60.0)
  assert_eq(@ui.ScrollTarget::scroll_room(state, -100.0), -20.0)
}
