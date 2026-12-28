///|
/// 时钟由测试控制的窗口。
fn clocked_window(now : Ref[Double]) -> @ui.Window {
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  @ui.Window::new(app)
}

///|
/// 宽度随进度从 10 变到 110 的色块。
fn growing(c : @scene.Rgba, animation : @ui.Animation) -> @ui.AnyElement {
  @ui.div().h(10.0).bg(c)
  |> @ui.with_animation(animation, (d, t) => d.w(t * 100.0 + 10.0), id="grow")
}

///|
fn width_after_draw(
  window : @ui.Window,
  root : @ui.Div,
  c : @scene.Rgba,
) -> Float {
  window.draw(root.into_any(), 400.0, 300.0, 1.0)
  bounds_of(window, c).width
}

///|
test "with_animation：只播一次，播完停在终点、不再请求重绘" {
  let now = Ref(1000.0)
  let window = clocked_window(now)
  let root = () => @ui.div().child(growing(color(1), @ui.Animation::new(200.0)))
  assert_eq(width_after_draw(window, root(), color(1)), 10.0)
  assert_eq(window.next_frame_at(), Some(1000.0))
  now.val = 1050.0
  assert_eq(width_after_draw(window, root(), color(1)), 35.0)
  now.val = 1200.0
  assert_eq(width_after_draw(window, root(), color(1)), 110.0)
  assert_eq(window.next_frame_at(), None)
  now.val = 5000.0
  assert_eq(width_after_draw(window, root(), color(1)), 110.0)
  assert_eq(window.next_frame_at(), None)
}

///|
test "repeat：循环播放，进度按周期取余，一直请求重绘" {
  let now = Ref(0.0)
  let window = clocked_window(now)
  let root = () => {
    @ui.div().child(growing(color(1), @ui.Animation::new(200.0).repeat()))
  }
  assert_eq(width_after_draw(window, root(), color(1)), 10.0)
  now.val = 450.0
  assert_eq(width_after_draw(window, root(), color(1)), 35.0)
  assert_eq(window.next_frame_at(), Some(450.0))
}

///|
test "with_animations：前一段播完，多出的时间算进下一段" {
  let now = Ref(0.0)
  let window = clocked_window(now)
  let root = () => {
    @ui.div().child(
      @ui.div().h(10.0).bg(color(1))
      |> @ui.with_animations(
        [@ui.Animation::new(100.0), @ui.Animation::new(200.0)],
        (d, index, t) => d.w(Float::from_int(index) * 100.0 + t * 100.0 + 10.0),
        id="steps",
      ),
    )
  }
  assert_eq(width_after_draw(window, root(), color(1)), 10.0)
  now.val = 150.0
  assert_eq(width_after_draw(window, root(), color(1)), 135.0)
  now.val = 300.0
  assert_eq(width_after_draw(window, root(), color(1)), 210.0)
  assert_eq(window.next_frame_at(), None)
}

///|
test "动画某一帧没有画到，下次出现时从头播放" {
  let now = Ref(0.0)
  let window = clocked_window(now)
  let shown = Ref(true)
  let root = () => {
    let root = @ui.div().child(@ui.div().h(10.0).bg(color(2)))
    if shown.val {
      root.child(growing(color(1), @ui.Animation::new(200.0)))
    } else {
      root
    }
  }
  assert_eq(width_after_draw(window, root(), color(1)), 10.0)
  now.val = 100.0
  shown.val = false
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  now.val = 150.0
  shown.val = true
  assert_eq(width_after_draw(window, root(), color(1)), 10.0)
}

///|
test "同一个动画编号放在不同编号的父元素下，各自计时" {
  let now = Ref(0.0)
  let window = clocked_window(now)
  let both = Ref(false)
  let root = () => {
    let root = @ui.div().child(
      @ui.div().id("a").child(growing(color(1), @ui.Animation::new(200.0))),
    )
    if both.val {
      root.child(
        @ui.div().id("b").child(growing(color(2), @ui.Animation::new(200.0))),
      )
    } else {
      root
    }
  }
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  now.val = 100.0
  both.val = true
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(bounds_of(window, color(1)).width, 60.0)
  assert_eq(bounds_of(window, color(2)).width, 10.0)
}

///|
test "缓动函数" {
  assert_eq(@ui.linear(0.3), 0.3)
  assert_eq(@ui.quadratic(0.5), 0.25)
  assert_eq(@ui.ease_in_out(0.25), 0.125)
  assert_eq(@ui.ease_in_out(0.75), 0.875)
  assert_eq(@ui.ease_out_quint(0.5), 0.96875)
  let there_and_back = @ui.bounce(@ui.linear)
  assert_eq(there_and_back(0.25), 0.5)
  assert_eq(there_and_back(0.5), 1.0)
  assert_eq(there_and_back(0.75), 0.5)
  let pulse = @ui.pulsating_between(0.4, 0.8)
  assert_eq(pulse(0.0), 0.4)
  assert_eq(pulse(0.5), 0.8)
  assert_eq(pulse(1.0), 0.4)
}

///|
test "opacity：嵌套时相乘，只作用于本元素和子元素；为 0 时不画" {
  let window = draw(
    @ui.div()
    .child(
      @ui.div()
      .opacity(0.5)
      .child(@ui.div().opacity(0.5).size(10.0).bg(color(1)))
      .child(@ui.div().opacity(0.0).size(10.0).bg(color(3))),
    )
    .child(@ui.div().size(10.0).bg(color(2))),
  )
  assert_eq(quad_of(window, color(1).opacity(0.25)).bounds.width, 10.0)
  assert_eq(quad_of(window, color(2)).bounds.width, 10.0)
  assert_eq(window.scene().quads().length(), 2)
}
