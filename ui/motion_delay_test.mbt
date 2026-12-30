// 动画在延迟期间不再逐帧重画：只预约一次唤醒，到点再接着走。

///|
test "延迟期间只预约一次唤醒，不逐帧重画" {
  let f = status(linear(100.0).with_delay(50.0))
  assert_eq(f.render(1.0).status, Delayed)
  // 预约的是延迟结束那一刻，不是马上
  assert_eq(f.rig.window.next_frame_at(), Some(1050.0))
  // 延迟期间不会提前醒，预约的时刻也不变
  f.rig.advance(40.0)
  assert_eq(f.render(1.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1050.0))
  assert_false(f.rig.window.advance_time())
  // 到点自己醒过来，开始走
  f.rig.advance(10.0)
  assert_true(f.rig.window.advance_time())
  let started = f.render(1.0)
  assert_eq(started.status, Running)
  assert_eq(started.value, 0.0)
  // 之后照常逐帧走完，进度和改动前一样
  assert_eq(f.rig.window.next_frame_at(), Some(1050.0))
  f.rig.advance(50.0)
  assert_eq(f.render(1.0).value, 0.5)
  f.rig.advance(50.0)
  assert_eq(f.render(1.0).status, Finished)
  assert_eq(f.render(1.0).value, 1.0)
  assert_false(f.rig.pending())
}

///|
test "关键帧的延迟期间只预约一次唤醒" {
  let r = rig()
  let track = @ui.Keyframes::new([
    @ui.Keyframe::new(0.0, (0.0 : Float)),
    @ui.Keyframe::new(1.0, (10.0 : Float)),
  ])
  let timing = @ui.Timing::new(100.0).with_delay(50.0)
  let play = () => r.frame(w => w.animate_keyframes(track, timing, id="pulse"))
  assert_eq(play().status, Delayed)
  assert_eq(r.window.next_frame_at(), Some(1050.0))
  r.advance(50.0)
  assert_true(r.window.advance_time())
  let started = play()
  assert_eq(started.status, Running)
  assert_eq(started.value, 0.0)
  r.advance(50.0)
  assert_eq(play().value, 5.0)
  r.advance(50.0)
  assert_eq(play().status, Finished)
}

///|
test "序列里靠延迟停留的步骤，延迟期间只预约一次唤醒" {
  let r = rig()
  let steps = [
    @ui.SequenceStep::new((10.0 : Float), linear(100.0)),
    @ui.SequenceStep::new(20.0, linear(100.0).with_delay(50.0)),
  ]
  sequence(r, steps) |> ignore
  r.advance(100.0)
  // 交给第二步，它在延迟里
  assert_eq(sequence(r, steps).status, Delayed)
  // 预约的是延迟结束那一刻
  assert_eq(r.window.next_frame_at(), Some(1150.0))
  r.advance(50.0)
  assert_true(r.window.advance_time())
  let started = sequence(r, steps)
  assert_eq(started.status, Running)
  assert_eq(started.value, 10.0)
}

///|
test "负的延迟一开始就在中途，不会多睡" {
  let f = status(linear(100.0).with_delay(-25.0))
  let sample = f.render(1.0)
  assert_eq(sample.status, Running)
  assert_eq(sample.value, 0.25)
  // 立刻要下一帧，不预约到将来
  assert_eq(f.rig.window.next_frame_at(), Some(1000.0))
}

///|
test "延迟期间换了目标，按新策略重新预约唤醒" {
  let f = status(linear(100.0).with_delay(50.0))
  assert_eq(f.render(1.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1050.0))
  // 延迟期间换成新目标，策略也换了：新的延迟从换目标这一刻算
  f.policy = linear(100.0).with_delay(200.0)
  f.rig.advance(10.0)
  assert_eq(f.render(2.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1210.0))
  // 到点后开始走，不会睡过头
  f.rig.advance(200.0)
  let started = f.render(2.0)
  assert_eq(started.status, Running)
  assert_eq(started.value, 0.0)
  // 换成没有延迟的新目标：立刻开始，不再等
  f.policy = linear(100.0)
  f.rig.advance(10.0)
  assert_eq(f.render(3.0).status, Running)
  assert_eq(f.rig.window.next_frame_at(), Some(1220.0))
}

///|
test "几个动画同时在延迟里，各自预约，最早的唤醒即可" {
  let r = rig()
  let target : Ref[Float] = Ref(0.0)
  let body = (w : @ui.Window) => {
    (
      w.transition_with_status(
        target.val,
        linear(100.0).with_delay(50.0),
        id="fast",
      ),
      w.transition_with_status(
        target.val,
        linear(100.0).with_delay(200.0),
        id="slow",
      ),
    )
  }
  r.frame(body) |> ignore
  target.val = 1.0
  r.frame(body) |> ignore
  // 两个都在延迟里：最早的唤醒即可
  assert_eq(r.window.next_frame_at(), Some(1050.0))
  // 快的到点开始走，慢的还在延迟里
  r.advance(50.0)
  assert_true(r.window.advance_time())
  let (fast, slow) = r.frame(body)
  assert_eq(fast.status, Running)
  assert_eq(slow.status, Delayed)
  // 快的走完之后，慢的预约的唤醒还在，没有被取消
  r.advance(100.0)
  let (fast, slow) = r.frame(body)
  assert_eq(fast.status, Finished)
  assert_eq(slow.status, Delayed)
  assert_eq(r.window.next_frame_at(), Some(1200.0))
  r.advance(50.0)
  assert_true(r.window.advance_time())
  let (_, slow) = r.frame(body)
  assert_eq(slow.status, Running)
}

///|
test "延迟期间别处请求了帧：照常重画，到点后从正确的进度开始" {
  let f = status(linear(100.0).with_delay(50.0))
  assert_eq(f.render(1.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1050.0))
  // 输入之类的别处要一帧：马上重画
  f.rig.advance(20.0)
  f.rig.window.request_animation_frame()
  assert_eq(f.rig.window.next_frame_at(), Some(1020.0))
  assert_true(f.rig.window.advance_time())
  // 延迟还没结束，预约的唤醒还是那一刻
  assert_eq(f.render(1.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1050.0))
  // 到点后从正确的进度开始
  f.rig.advance(30.0)
  assert_true(f.rig.window.advance_time())
  let started = f.render(1.0)
  assert_eq(started.status, Running)
  assert_eq(started.value, 0.0)
  f.rig.advance(50.0)
  assert_eq(f.render(1.0).value, 0.5)
}

///|
test "hold_motion 期间剩余延迟按动画时钟算，唤醒按 now 算" {
  let f = status(linear(100.0).with_delay(100.0))
  assert_eq(f.render(1.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1100.0))
  // 系统接口占住主线程：墙上的钟走了 50 毫秒，动画的钟没走
  f.rig.app.hold_motion(() => f.rig.advance(50.0))
  assert_eq(f.rig.app.now(), 1050.0)
  assert_eq(f.rig.app.motion_time(), 1000.0)
  // 延迟还剩 100 毫秒（动画时钟），唤醒按墙上的钟算
  assert_eq(f.render(1.0).status, Delayed)
  assert_eq(f.rig.window.next_frame_at(), Some(1150.0))
  // 不会提前开始
  f.rig.advance(50.0)
  assert_eq(f.render(1.0).status, Delayed)
  // 也不会无限推迟：到点自己醒过来，正好开始
  f.rig.advance(50.0)
  assert_true(f.rig.window.advance_time())
  let started = f.render(1.0)
  assert_eq(started.status, Running)
  assert_eq(started.value, 0.0)
}

///|
test "延迟期间这一帧不重画（缓存视图），到点自己醒过来" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let target : Ref[Float] = Ref(0.0)
  let (cached, renders) = panel(app, (_, window) => {
    let value = window.transition(
      target.val,
      linear(100.0).with_delay(50.0),
      id="cached",
    )
    @ui.div().size_full().child(@ui.div().w(value).h(10.0).bg(color(1)))
  })
  let (_, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  // 目标变了：缓存视图重画，动画进入延迟
  target.val = 10.0
  cached.notify(app)
  render(window)
  assert_eq(renders.val, 2)
  // 延迟期间没有别的事要重画，窗口不会自己醒；预约的唤醒在
  assert_eq(window.next_frame_at(), Some(50.0))
  now.val = 60.0
  assert_true(window.advance_time())
  render(window)
  // 到点了：缓存视图重画，动画从正确的进度开始
  assert_eq(renders.val, 3)
  assert_eq(bounds_of(window, color(1)).width, 1.0)
}

///|
test "减少动态效果时延迟的行为不变：直接到目标，不请求重绘" {
  let r = rig()
  r.app.set_reduce_motion(true)
  let f = { rig: r, policy: linear(100.0).with_delay(50.0), }
  f.render(0.0) |> ignore
  f.render(1.0) |> ignore
  assert_eq(f.render(1.0).value, 1.0)
  assert_false(f.rig.pending())
}

///|
test "样式颜色过渡的延迟期间只预约一次唤醒" {
  let s = stage()
  let a = @scene.Rgba::{ r: 0.0, g: 0.0, b: 0.0, a: 1.0, }
  let b = @scene.Rgba::{ r: 1.0, g: 1.0, b: 1.0, a: 1.0, }
  let root = () => {
    @ui.div().child(
      @ui.div()
      .id("row")
      .size(50.0)
      .bg(a)
      .hover(h => h.bg(b))
      .transition(even(100.0).with_delay(50.0)),
    )
  }
  let background = () => {
    guard s.window.scene().quads()[0].background is Solid(c) else {
      abort("不是纯色")
    }
    c
  }
  s.draw(root())
  move_to(s.window, 10.0, 10.0)
  s.draw(root())
  // 悬停后的颜色过渡在延迟里：预约的是延迟结束那一刻
  assert_eq(s.window.next_frame_at(), Some(1050.0))
  s.draw(root(), ms=50.0)
  assert_eq(background(), a)
  s.draw(root(), ms=50.0)
  assert_eq(background(), { r: 0.5, g: 0.5, b: 0.5, a: 1.0, })
}

///|
test "限帧的循环动画和延迟的动画在同一帧里：延迟到点结束，限帧的照旧按上限请求" {
  let s = stage()
  let a = @scene.Rgba::{ r: 0.0, g: 0.0, b: 0.0, a: 1.0, }
  let b = @scene.Rgba::{ r: 1.0, g: 1.0, b: 1.0, a: 1.0, }
  let root = () => {
    @ui.div()
    .child(
      @ui.div()
      .id("row")
      .size(10.0)
      .bg(a)
      .hover(h => h.bg(b))
      .transition(even(100.0).with_delay(50.0)),
    )
    .child(
      @ui.div().size(10.0)
      |> @ui.with_animation(
        @ui.Animation::new(1000.0).repeat().with_max_fps(10.0),
        (d, t) => d.opacity(t),
        id="limited",
      ),
    )
  }
  s.draw(root())
  // 限帧的动画按上限（每秒 10 帧）请求下一帧
  assert_eq(s.window.next_frame_at(), Some(1100.0))
  move_to(s.window, 5.0, 5.0)
  s.draw(root())
  // 延迟的动画预约了延迟结束那一刻，比限帧的那一帧早
  assert_eq(s.window.next_frame_at(), Some(1050.0))
  s.draw(root(), ms=50.0)
  // 到点了，延迟结束
  s.draw(root(), ms=100.0)
  // 延迟的动画走完之后，只有限帧的动画在请求
  assert_eq(s.window.next_frame_at(), Some(1250.0))
}

///|
test "animate_size：延迟期间只预约一次唤醒" {
  let s = stage()
  let height : Ref[Float] = Ref(40.0)
  let root = () => {
    @ui.div()
    .flex_col()
    .child(
      @ui.div().h(height.val).bg(color(1))
      |> @ui.animate_size(even(100.0).with_delay(50.0)),
    )
  }
  s.draw(root())
  height.val = 140.0
  s.draw(root())
  // 内容变了，尺寸的过渡在延迟里
  assert_eq(s.window.next_frame_at(), Some(1050.0))
  s.draw(root(), ms=50.0)
  assert_eq(s.window.next_frame_at(), Some(1050.0))
}
