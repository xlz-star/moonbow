// 横向滚动的测试：内容范围和裁剪沿用纵向的规则；滚轮每个轴只响应自己的分量，
// 横向在纵向里面时各取各的；缓存视图里只重画所在的视图；滚动条滑块拖动。

///|
/// 带横向分量的滚轮事件。
fn wheel_xy(
  window : @ui.Window,
  x : Float,
  y : Float,
  delta_x : Float,
  delta_y : Float,
) -> Unit {
  window.dispatch_mouse_event(
    ScrollWheel({
      position: pt(x, y),
      delta_x,
      delta_y,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: Moved,
    }),
  )
}

///|
/// 一行 `count` 个宽 `width`、不随容器收缩的格子，放进宽 100、高 40 的横向滚动容器。
fn x_strip(
  scroll : @ui.ScrollHandle,
  count : Int32,
  width~ : Float = 30.0,
) -> @ui.Div {
  let strip = @ui.div()
    .w(100.0)
    .h(40.0)
    .flex_row()
    .overflow_x_scroll(scroll)
    .bg(color(20))
  for i in 0..<count {
    strip.child(
      @ui.div().w(width).h(40.0).flex_none().bg(color(i.reinterpret_as_uint())),
    )
    |> ignore
  }
  strip
}

///|
test "横向滚动：内容不撑大容器,偏移超出范围时收回到最大值,子元素左移并被容器裁剪" {
  let scroll = @ui.ScrollHandle::new()
  scroll.scroll_to_x(500.0)
  let window = draw(@ui.div().w(100.0).child(x_strip(scroll, 10)))
  assert_eq(bounds_of(window, color(20)).width, 100.0)
  assert_eq(scroll.max_offset_x(), 200.0)
  assert_eq(scroll.offset_x(), 200.0)
  // 横向滚动不碰纵向
  assert_eq(scroll.max_offset(), 0.0)
  assert_eq(scroll.offset(), 0.0)
  // 第 i 项在 30i - 200：第 6 项一半露在左边,裁剪区域是容器
  let partial = quad_of(window, color(6))
  assert_eq(partial.bounds.x, -20.0)
  assert_eq(partial.bounds.y, 0.0)
  assert_eq(partial.content_mask.bounds, {
    x: 0.0,
    y: 0.0,
    width: 100.0,
    height: 40.0,
  })
  assert_eq(bounds_of(window, color(8)).x, 40.0)
  // 完全滚出可视区域的第 0~5 项不进场景：容器 + 第 6~9 项；滚动条平时不显示，横向
  // 滑块的位置和显隐见 `scrollbar_fade_test.mbt`
  assert_eq(window.scene().quads().length(), 5)
}

///|
test "横向滚动：内容范围算上右侧的内边距和边框；内容放得下时不能滚" {
  let scroll = @ui.ScrollHandle::new()
  let strip = x_strip(scroll, 5, width=30.0).pr(10.0).border_r(2.0)
  draw(@ui.div().w(100.0).child(strip)) |> ignore
  // 5 * 30 + 右内边距 10 + 右边框 2 - 100
  assert_eq(scroll.max_offset_x(), 62.0)
  let fits = @ui.ScrollHandle::new()
  fits.scroll_to_x(30.0)
  let window = draw(@ui.div().w(100.0).child(x_strip(fits, 3)))
  assert_eq(fits.max_offset_x(), 0.0)
  assert_eq(fits.offset_x(), 0.0)
  // 没有超出：没有滑块,只有容器和三个格子
  assert_eq(window.scene().quads().length(), 4)
}

///|
test "横向滚动：scroll_by_x 累加,负数不会滚到起点以前" {
  let scroll = @ui.ScrollHandle::new()
  scroll.scroll_by_x(40.0)
  scroll.scroll_by_x(15.0)
  assert_eq(scroll.offset_x(), 55.0)
  scroll.scroll_by_x(-100.0)
  assert_eq(scroll.offset_x(), 0.0)
  // 横向的方法不动纵向
  assert_eq(scroll.offset(), 0.0)
}

///|
test "滚轮：横向容器只看横向分量,竖着的滚轮不拨动它也不消费;滚到头后交给外层" {
  let window = @ui.Window::new(@ui.App::new())
  let outer = @ui.ScrollHandle::new()
  let inner = @ui.ScrollHandle::new()
  let tree = () => {
    // 外层横向 100 宽,内容 250;里面的横向条内容 200
    let strip = x_strip(inner, 4, width=50.0).flex_none()
    let wide = @ui.div().w(250.0).h(40.0).flex_none()
    @ui.div()
    .w(100.0)
    .h(40.0)
    .flex_row()
    .overflow_x_scroll(outer)
    .child(@ui.div().w(100.0).flex_none().child(strip))
    .child(wide)
  }
  frame(window, tree())
  assert_eq(inner.max_offset_x(), 100.0)
  assert_eq(outer.max_offset_x(), 250.0)
  // 先把鼠标移进来、画一帧：悬停变化本身会让窗口脏，和滚轮无关
  move_to(window, 10.0, 10.0)
  frame(window, tree())
  assert_false(window.is_dirty())
  // 竖着的滚轮:两层都不是纵向容器,谁也不动,也不重画
  wheel_xy(window, 10.0, 10.0, 0.0, -30.0)
  assert_eq((inner.offset_x(), outer.offset_x()), (0.0, 0.0))
  assert_false(window.is_dirty())
  // 横向分量:内层先滚；内容向左移 = delta_x 为负
  wheel_xy(window, 10.0, 10.0, -60.0, 0.0)
  assert_eq((inner.offset_x(), outer.offset_x()), (60.0, 0.0))
  assert_true(window.is_dirty())
  // 内层只剩 40,滚到头;再滚就交给外层
  wheel_xy(window, 10.0, 10.0, -60.0, 0.0)
  assert_eq(inner.offset_x(), 100.0)
  assert_eq(outer.offset_x(), 0.0)
  wheel_xy(window, 10.0, 10.0, -60.0, 0.0)
  assert_eq(outer.offset_x(), 60.0)
  // 朝反方向滚回去:内层先回(它不在起点),外层不动
  wheel_xy(window, 10.0, 10.0, 70.0, 0.0)
  assert_eq((inner.offset_x(), outer.offset_x()), (30.0, 60.0))
}

///|
test "滚轮：横向容器在纵向容器里各取各的轴;纵向容器不拨动横向,横向到头不拦竖着的滚轮" {
  let window = @ui.Window::new(@ui.App::new())
  let outer = @ui.ScrollHandle::new()
  let inner = @ui.ScrollHandle::new()
  let tree = () => {
    @ui.div()
    .w(100.0)
    .h(100.0)
    .flex_col()
    .overflow_y_scroll(outer)
    .child(x_strip(inner, 5, width=50.0).flex_none())
    .child(@ui.div().w(100.0).h(200.0).flex_none())
  }
  frame(window, tree())
  assert_eq(outer.max_offset(), 140.0)
  assert_eq(inner.max_offset_x(), 150.0)
  // 竖着的滚轮落在横向条上:横向条不管,外层纵向滚动接手
  wheel_xy(window, 10.0, 10.0, 0.0, -30.0)
  assert_eq((inner.offset_x(), outer.offset()), (0.0, 30.0))
  // 横向分量:横向条滚,外层纵向容器不管横向
  wheel_xy(window, 10.0, 10.0, -20.0, 0.0)
  assert_eq((inner.offset_x(), outer.offset()), (20.0, 30.0))
  // 横向条滚到头,横向的滚轮落到外层纵向容器上也没有反应
  inner.scroll_to_x(150.0)
  frame(window, tree())
  wheel_xy(window, 10.0, 10.0, -20.0, 0.0)
  assert_eq((inner.offset_x(), outer.offset()), (150.0, 30.0))
  // 再画一帧:偏移保持
  frame(window, tree())
  assert_eq(inner.offset_x(), 150.0)
  // 外层纵向滚走 30 不影响横向条里格子的 x,只上移
  inner.scroll_to_x(0.0)
  let w = draw(tree())
  assert_eq(bounds_of(w, color(0)).x, 0.0)
  assert_eq(bounds_of(w, color(0)).y, -30.0)
}

///|
test "滚轮：overflow_scroll 两个轴各自按自己的分量滚,各自收回到范围内" {
  let scroll = @ui.ScrollHandle::new()
  let tree = () => {
    @ui.div()
    .w(100.0)
    .h(100.0)
    .overflow_scroll(scroll)
    .child(@ui.div().w(300.0).h(250.0).flex_none().bg(color(7)))
  }
  let window = @ui.Window::new(@ui.App::new())
  frame(window, tree())
  assert_eq((scroll.max_offset_x(), scroll.max_offset()), (200.0, 150.0))
  // 一个对角的滚轮事件两个轴一起滚
  wheel_xy(window, 10.0, 10.0, -50.0, -30.0)
  assert_eq((scroll.offset_x(), scroll.offset()), (50.0, 30.0))
  frame(window, tree())
  let content = bounds_of(window, color(7))
  assert_eq((content.x, content.y), (-50.0, -30.0))
  // 一个轴已经到头,另一个轴照常滚
  scroll.scroll_to_x(200.0)
  frame(window, tree())
  wheel_xy(window, 10.0, 10.0, -50.0, -30.0)
  assert_eq((scroll.offset_x(), scroll.offset()), (200.0, 60.0))
  // 超出范围的偏移在下一帧收回
  scroll.scroll_to(900.0)
  scroll.scroll_to_x(900.0)
  frame(window, tree())
  assert_eq((scroll.offset_x(), scroll.offset()), (200.0, 150.0))
}

///|
test "纵向滚动容器不响应横向分量,横向分量留给外层的横向容器" {
  let window = @ui.Window::new(@ui.App::new())
  let outer = @ui.ScrollHandle::new()
  let inner = @ui.ScrollHandle::new()
  let tree = () => {
    let list = @ui.div()
      .w(100.0)
      .h(100.0)
      .flex_col()
      .flex_none()
      .overflow_y_scroll(inner)
      .child(@ui.div().w(100.0).h(300.0).flex_none())
    @ui.div()
    .w(100.0)
    .h(100.0)
    .flex_row()
    .overflow_x_scroll(outer)
    .child(list)
    .child(@ui.div().w(200.0).h(100.0).flex_none())
  }
  frame(window, tree())
  wheel_xy(window, 10.0, 10.0, -40.0, 0.0)
  assert_eq((inner.offset(), outer.offset_x()), (0.0, 40.0))
  assert_eq(inner.max_offset_x(), 0.0)
  wheel_xy(window, 10.0, 10.0, 0.0, -40.0)
  assert_eq((inner.offset(), outer.offset_x()), (40.0, 40.0))
}

///|
test "缓存视图：横向滚动只让所在的视图重画,旁边的缓存视图沿用" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let scroll = @ui.ScrollHandle::new()
  let (a, a_renders) = panel(app, (shade, _) => {
    @ui.div().size_full().bg(color(shade))
  })
  let (b, b_renders) = panel(app, (_, _) => {
    @ui.div()
    .size_full()
    .flex_row()
    .overflow_x_scroll(scroll)
    .child(@ui.div().w(300.0).h(100.0).flex_none().bg(color(5)))
  })
  host(app, window, () => {
    @ui.div()
    .flex_row()
    .child(@ui.cached_view(a, box100()))
    .child(@ui.cached_view(b, box100()))
  })
  |> ignore
  render(window)
  move_to(window, 150.0, 50.0)
  render(window)
  let (a_before, b_before) = (a_renders.val, b_renders.val)
  assert_eq(bounds_of(window, color(5)).x, 100.0)
  wheel_xy(window, 150.0, 50.0, -40.0, 0.0)
  render(window)
  assert_eq((a_renders.val, b_renders.val), (a_before, b_before + 1))
  assert_eq(bounds_of(window, color(5)).x, 60.0)
  // 竖着的滚轮落在它上面:不消费,没有视图需要重画
  wheel_xy(window, 150.0, 50.0, 0.0, -40.0)
  assert_false(window.is_dirty())
  assert_eq(scroll.offset_x(), 40.0)
}

///|
test "滚动条：横向滑块拖动按比例滚动,拖出容器也跟随,不触发下面内容的点击" {
  let scroll = @ui.ScrollHandle::new()
  let clicks = Ref(0)
  let root = () => {
    let strip = @ui.div().w(100.0).h(40.0).flex_row().overflow_x_scroll(scroll)
    for i in 0..<10 {
      strip.child(
        @ui.div()
        .id("cell-\{i}")
        .w(30.0)
        .h(40.0)
        .flex_none()
        .on_click((_, _, _) => clicks.val += 1),
      )
      |> ignore
    }
    @ui.div().w(100.0).child(strip).into_any()
  }
  let window = @ui.Window::new(@ui.App::new())
  window.draw(root(), 400.0, 300.0, 1.0)
  // 滑块在 y = 31..37,x = 3 起,长 94 / 3;可移动距离 94 - 94 / 3
  press_at(window, 10.0, 34.0)
  assert_true(scroll.is_dragging_x())
  assert_false(scroll.is_dragging())
  let travel : Float = 94.0 - 94.0 / 3.0
  move_to(window, 10.0 + travel / 2.0, 34.0)
  assert_true((scroll.offset_x() - 100.0).abs() < 0.01)
  // 拖出容器右侧:停在最右
  move_to(window, 390.0, 200.0)
  assert_eq(scroll.offset_x(), 200.0)
  release_at(window, 390.0, 200.0)
  assert_false(scroll.is_dragging_x())
  assert_eq(clicks.val, 0)
  // 不在滑块上按下照常点到格子:滚到最右后第 9 格在 x = 70..100
  window.draw(root(), 400.0, 300.0, 1.0)
  press_at(window, 80.0, 10.0)
  release_at(window, 80.0, 10.0)
  assert_eq(clicks.val, 1)
}

///|
test "hide_scrollbars：内容超出也不画滑块,滚动本身照常" {
  let scroll = @ui.ScrollHandle::new()
  let window = draw(
    @ui.div().w(100.0).child(x_strip(scroll, 10).hide_scrollbars()),
  )
  // 容器 + 第 0~3 项(0..120 里露出的)+ 第 3 项的一部分;不多出滑块
  for quad in window.scene().quads() {
    assert_true(quad.bounds.height != 6.0)
  }
  press_at(window, 10.0, 34.0)
  assert_false(scroll.is_dragging_x())
  wheel_xy(window, 10.0, 10.0, -30.0, 0.0)
  assert_eq(scroll.offset_x(), 30.0)
}

///|
test "滚轮：只朝一个方向滚的容器要这个方向占优才响应，斜着的事件让外层接手；两个轴都能滚的不受限" {
  let window = @ui.Window::new(@ui.App::new())
  let outer = @ui.ScrollHandle::new()
  let inner = @ui.ScrollHandle::new()
  let tree = () => {
    @ui.div()
    .w(100.0)
    .h(100.0)
    .flex_col()
    .overflow_y_scroll(outer)
    .child(x_strip(inner, 5, width=50.0).flex_none())
    .child(@ui.div().w(100.0).h(200.0).flex_none())
  }
  frame(window, tree())
  // 竖向占优:横向条不拦，外层按竖向滚；横向的零头不会让横向条动。外层只滚 30,
  // 横向条（40 高）上移后鼠标（y = 5）仍在它上面
  wheel_xy(window, 10.0, 5.0, -5.0, -30.0)
  assert_eq((inner.offset_x(), outer.offset()), (0.0, 30.0))
  // 横向占优:横向条滚,整个事件被它吃掉,外层的纵向零头不算
  wheel_xy(window, 10.0, 5.0, -40.0, -10.0)
  assert_eq((inner.offset_x(), outer.offset()), (40.0, 30.0))
  // 两个分量一样大:各自的轴都算占优
  wheel_xy(window, 10.0, 5.0, -10.0, -10.0)
  assert_eq((inner.offset_x(), outer.offset()), (50.0, 30.0))
  // 纵向容器也一样:横向占优的事件让给外层的横向容器
  let list = @ui.ScrollHandle::new()
  let wide = @ui.ScrollHandle::new()
  let tree2 = () => {
    @ui.div()
    .w(100.0)
    .h(100.0)
    .flex_row()
    .overflow_x_scroll(wide)
    .child(
      @ui.div()
      .w(100.0)
      .h(100.0)
      .flex_none()
      .flex_col()
      .overflow_y_scroll(list)
      .child(@ui.div().w(100.0).h(300.0).flex_none()),
    )
    .child(@ui.div().w(200.0).h(100.0).flex_none())
  }
  frame(window, tree2())
  wheel_xy(window, 10.0, 10.0, -40.0, -10.0)
  assert_eq((list.offset(), wide.offset_x()), (0.0, 40.0))
  wheel_xy(window, 10.0, 10.0, -10.0, -40.0)
  assert_eq((list.offset(), wide.offset_x()), (40.0, 40.0))
  // 两个轴都能滚的容器:两个分量各取各的，不看谁占优
  let both = @ui.ScrollHandle::new()
  let tree3 = () => {
    @ui.div()
    .w(100.0)
    .h(100.0)
    .overflow_scroll(both)
    .child(@ui.div().w(300.0).h(300.0).flex_none())
  }
  frame(window, tree3())
  wheel_xy(window, 10.0, 10.0, -10.0, -40.0)
  assert_eq((both.offset_x(), both.offset()), (10.0, 40.0))
}
