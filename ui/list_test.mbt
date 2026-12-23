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
