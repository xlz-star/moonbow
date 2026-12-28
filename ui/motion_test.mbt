// 移植自 gpui-kit `crates/base/src/motion.rs` 的测试（Apache-2.0）。

///|
/// 每帧在 `render` 里执行 `body` 的视图。
struct MotionProbe {
  mut body : (@ui.Window) -> Unit
}

///|
impl @ui.Render for MotionProbe with fn render(self, window, _cx) {
  (self.body)(window)
  @ui.div().into_any()
}

///|
/// 时钟由测试控制的窗口，根视图是 `MotionProbe`。
struct Rig {
  now : Ref[Double]
  app : @ui.App
  window : @ui.Window
  probe : MotionProbe
}

///|
fn rig() -> Rig {
  let now = Ref(1000.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let probe = { body: _ => (), }
  window.set_root(app.new_entity(_ => probe))
  { now, app, window, probe, }
}

///|
/// 画一帧，返回 `f` 在 `render` 里的结果。
fn[T] Rig::frame(self : Rig, f : (@ui.Window) -> T) -> T {
  let out : Ref[T?] = Ref(None)
  self.probe.body = window => out.val = Some(f(window))
  self.window.refresh()
  self.window.render_root(100.0, 100.0, 1.0) |> ignore
  out.val.unwrap()
}

///|
fn Rig::advance(self : Rig, ms : Double) -> Unit {
  self.now.val += ms
}

///|
/// 上一帧是否请求了下一帧。
fn Rig::pending(self : Rig) -> Bool {
  self.window.next_frame_at() is Some(_)
}

///|
fn near(actual : Float, expected : Float) -> Bool {
  (actual - expected).abs() < 1.0e-5
}

///|
/// `f` 抛出的错误；没有出错时为 `None`。
fn[T, E : Error] raised(f : () -> T raise E) -> E? {
  try {
    f() |> ignore
    None
  } catch {
    e => Some(e)
  }
}

// ---- 缓动和时间轴 ----

///|
test "CSS 关键字缓动与公开的参考值一致" {
  let cases : Array[(@ui.Easing, Array[(Float, Float)])] = [
    (Ease, [(0.2, 0.295), (0.5, 0.802), (0.8, 0.976)]),
    (EaseIn, [(0.2, 0.062), (0.5, 0.315), (0.8, 0.692)]),
    (EaseOut, [(0.2, 0.308), (0.5, 0.685), (0.8, 0.938)]),
    (EaseInOut, [(0.2, 0.082), (0.5, 0.5), (0.8, 0.918)]),
  ]
  for case in cases {
    let (easing, samples) = case
    for sample in samples {
      let (progress, expected) = sample
      assert_true((easing.sample(progress) - expected).abs() < 0.002)
    }
  }
}

///|
test "cubic-bezier 保留回拉和过冲，输入钳到 0 到 1" {
  let anticipate = @ui.Easing::cubic_bezier(1.0, -0.4, 0.35, 0.95)
  let overshoot = @ui.Easing::cubic_bezier(0.175, 0.885, 0.32, 1.275)
  assert_true(anticipate.sample(0.2) < 0.0)
  assert_true(overshoot.sample(0.8) > 1.0)
  for easing in [anticipate, overshoot] {
    assert_eq(easing.sample(-1.0), 0.0)
    assert_eq(easing.sample(2.0), 1.0)
  }
  assert_true(
    raised(() => @ui.Easing::cubic_bezier(1.2, 0.0, 0.5, 1.0))
    is Some(InvalidBezierControlPoint),
  )
}

///|
test "steps 按 CSS 的跳变位置分段" {
  let start = @ui.Easing::steps(4, JumpStart)
  let end = @ui.Easing::steps(4, JumpEnd)
  assert_eq(start.sample(0.0), 0.25)
  assert_eq(start.sample(0.24), 0.25)
  assert_eq(start.sample(0.25), 0.5)
  assert_eq(end.sample(0.0), 0.0)
  assert_eq(end.sample(0.24), 0.0)
  assert_eq(end.sample(0.25), 0.25)
  assert_true(
    raised(() => @ui.Easing::steps(0, JumpEnd)) is Some(InvalidStepCount),
  )
  let none = @ui.Easing::steps(4, JumpNone)
  let both = @ui.Easing::steps(4, JumpBoth)
  assert_eq(none.sample(0.0), 0.0)
  assert_true(near(none.sample(0.5), 2.0 / 3.0))
  assert_eq(none.sample(1.0), 1.0)
  assert_eq(both.sample(0.0), 0.2)
  assert_eq(both.sample(1.0), 1.0)
  assert_true(
    raised(() => @ui.Easing::steps(1, JumpNone)) is Some(InvalidStepCount),
  )
}

///|
test "linear() 先补齐省略的位置再采样" {
  let easing = @ui.Easing::linear_stops([
    @ui.LinearStop::at(0.0, 0.0),
    @ui.LinearStop::new(0.2),
    @ui.LinearStop::new(0.8),
    @ui.LinearStop::at(1.0, 1.0),
  ])
  assert_true(near(easing.sample(1.0 / 3.0), 0.2))
  assert_true(near(easing.sample(0.5), 0.5))
  assert_true(
    raised(() => {
      @ui.Easing::linear_stops([
        @ui.LinearStop::at(0.0, 0.8),
        @ui.LinearStop::at(1.0, 0.2),
      ])
    })
    is Some(InvalidLinearStops),
  )
}

///|
test "没有点或不跳变的退化曲线按线性采样" {
  let no_stops : @ui.Easing = LinearStops([])
  let no_jumps : @ui.Easing = Steps(1, JumpNone)
  let cases : Array[(Float, Float)] = [(-1.0, 0.0), (0.25, 0.25), (2.0, 1.0)]
  for case in cases {
    let (progress, expected) = case
    assert_eq(no_stops.sample(progress), expected)
    assert_eq(no_jumps.sample(progress), expected)
  }
}

///|
test "负的延迟一开始就处在播放中途" {
  let sample = @ui.Timing::new(100.0).with_delay(-25.0).sample(0.0)
  assert_eq(sample.phase, Active)
  assert_true(near(sample.directed_progress, 0.25))
  assert_true(sample.active)
  assert_true(!sample.finished)
}

///|
test "Alternate 让奇数次反向播放" {
  let timing = @ui.Timing::new(100.0)
    .with_iterations(Finite(2))
    .with_direction(Alternate)
    .with_easing(Linear)
  let first = timing.sample(25.0)
  let second = timing.sample(125.0)
  let finished = timing.sample(200.0)
  assert_eq(first.iteration, 0)
  assert_eq(first.directed_progress, 0.25)
  assert_eq(second.iteration, 1)
  assert_eq(second.directed_progress, 0.75)
  assert_eq(finished.phase, After)
  assert_eq(finished.directed_progress, 0.0)
  assert_true(finished.finished)
}

// ---- 关键帧、离散值、错开延迟、插值 ----

///|
test "关键帧校验位置，并按每段自己的缓动采样" {
  assert_true(
    raised(() => {
      @ui.Keyframes::new([
        @ui.Keyframe::new(0.2, (0.0 : Float)),
        @ui.Keyframe::new(1.0, (1.0 : Float)),
      ])
    })
    is Some(MissingEndpoint),
  )
  assert_true(
    raised(() => {
      @ui.Keyframes::new([
        @ui.Keyframe::new(0.0, (0.0 : Float)),
        @ui.Keyframe::new(0.8, (1.0 : Float)),
        @ui.Keyframe::new(0.7, (2.0 : Float)),
        @ui.Keyframe::new(1.0, (3.0 : Float)),
      ])
    })
    is Some(OffsetsNotMonotonic),
  )
  let track = @ui.Keyframes::new([
    @ui.Keyframe::new(0.0, (0.0 : Float)).with_easing(
      @ui.Easing::steps(2, JumpEnd),
    ),
    @ui.Keyframe::new(0.5, (10.0 : Float)).with_easing(Linear),
    @ui.Keyframe::new(1.0, (20.0 : Float)),
  ])
  assert_eq(track.sample(0.2), 0.0)
  assert_eq(track.sample(0.3), 5.0)
  assert_eq(track.sample(0.75), 15.0)
  assert_eq(track.sample(1.0), 20.0)
}

///|
test "离散值只在指定进度切换" {
  let value = @ui.Discrete::new("old", "new").switch_at(0.75)
  assert_eq(value.sample(0.749), "old")
  assert_eq(value.sample(0.75), "new")
  let nan : Float = Float::from_double(0.0 / 0.0)
  assert_true(raised(() => @ui.Discrete::new(0, 1).switch_at(nan)) is Some(_))
}

///|
test "错开延迟按起点算出稳定的值" {
  let first = @ui.Stagger::new(20.0, First)
  let last = @ui.Stagger::new(20.0, Last)
  let center = @ui.Stagger::new(20.0, @ui.StaggerOrigin::Center)
  assert_eq(first.delay(3, 5), 60.0)
  assert_eq(last.delay(3, 5), 20.0)
  assert_eq(center.delay(2, 5), 0.0)
  assert_eq(center.delay(0, 5), 40.0)
  assert_eq(first.delay(7, 0), 0.0)
}

///|
test "几何值和变换逐分量插值" {
  let from = @scene.Bounds::new(0.0, 10.0, 10.0, 20.0)
  let to = @scene.Bounds::new(40.0, 50.0, 30.0, 60.0)
  assert_eq(
    @ui.interpolate(from, to, 0.5),
    @scene.Bounds::new(20.0, 30.0, 20.0, 40.0),
  )
  let transform = @ui.interpolate(
    @ui.MotionTransform::identity(),
    {
      translate_x: 20.0,
      translate_y: 40.0,
      scale_x: 2.0,
      scale_y: 0.5,
      rotation: 3.0,
      opacity: 0.0,
    },
    0.5,
  )
  assert_eq(transform.translate_x, 10.0)
  assert_eq(transform.translate_y, 20.0)
  assert_eq(transform.scale_x, 1.5)
  assert_eq(transform.scale_y, 0.75)
  assert_eq(transform.rotation, 1.5)
  assert_eq(transform.opacity, 0.5)
}

// ---- 数值过渡 ----

///|
fn linear(duration : Double) -> @ui.Transition {
  @ui.Transition::new(duration).with_easing(Linear)
}

///|
/// 先以目标 0 画一帧（与 gpui-kit 的测试夹具相同），之后每次 `render` 换目标
/// 画一帧。
struct Status {
  rig : Rig
  mut policy : @ui.Transition
}

///|
fn status(policy : @ui.Transition) -> Status {
  let fixture = { rig: rig(), policy, }
  fixture.render(0.0) |> ignore
  fixture
}

///|
fn Status::render(self : Status, target : Float) -> @ui.MotionValue[Float] {
  self.rig.frame(w => w.transition_with_status(target, self.policy, id="status"))
}

///|
test "过渡依次报告延迟、进行中和完成" {
  let f = status(@ui.Transition::new(100.0).with_delay(20.0))
  assert_eq(f.render(1.0).status, Delayed)
  f.rig.advance(20.0)
  assert_eq(f.render(1.0).status, Running)
  f.rig.advance(100.0)
  assert_eq(f.render(1.0).status, Finished)
}

///|
test "负的延迟让换目标的那一帧就处在中途" {
  let f = status(linear(100.0).with_delay(-25.0))
  let sample = f.render(1.0)
  assert_eq(sample.status, Running)
  assert_eq(sample.value, 0.25)
}

///|
test "直接反向时返程按已走的比例缩短" {
  let f = status(linear(100.0))
  assert_eq(f.render(1.0).value, 0.0)
  f.rig.advance(50.0)
  assert_eq(f.render(0.0).value, 0.5)
  f.rig.advance(25.0)
  assert_eq(f.render(0.0).value, 0.25)
}

///|
test "反复反向时保留逻辑上的起点" {
  let f = status(linear(1000.0))
  f.render(1.0) |> ignore
  f.rig.advance(400.0)
  assert_true(near(f.render(0.0).value, 0.4))
  f.rig.advance(100.0)
  assert_true(near(f.render(1.0).value, 0.3))
  f.rig.advance(100.0)
  assert_true(near(f.render(0.0).value, 0.4))
  f.rig.advance(401.0)
  assert_eq(f.render(0.0).status, Finished)
  assert_eq(f.render(0.0).value, 0.0)
  f.render(1.0) |> ignore
  f.rig.advance(500.0)
  assert_true(near(f.render(1.0).value, 0.5))
}

///|
test "反向时负的延迟按同样比例缩短" {
  let f = status(linear(1000.0).with_delay(-200.0))
  assert_eq(f.render(1.0).value, 0.2)
  f.rig.advance(200.0)
  // 在 0.4 处反向：时长 400 毫秒、延迟 -80 毫秒
  assert_true(near(f.render(0.0).value, 0.32))
  f.rig.advance(321.0)
  assert_eq(f.render(0.0).status, Finished)
}

///|
test "回拉曲线反向时按绝对值缩短" {
  let f = status(
    @ui.Transition::new(1000.0).with_easing(
      Custom(t => if t < 0.5 { -t } else { t }),
    ),
  )
  f.render(1.0) |> ignore
  f.rig.advance(250.0)
  assert_eq(f.render(0.0).status, Running)
  f.rig.advance(250.0)
  assert_eq(f.render(0.0).status, Finished)
}

///|
test "不是反向的换目标用完整时长" {
  let f = status(linear(1000.0))
  f.render(1.0) |> ignore
  f.rig.advance(400.0)
  f.render(0.0) |> ignore
  f.rig.advance(100.0)
  f.render(2.0) |> ignore
  f.rig.advance(500.0)
  assert_true(near(f.render(2.0).value, 1.15))
}

///|
test "进行中的过渡沿用开始时的策略，换目标才用新策略" {
  let f = status(linear(1000.0))
  f.render(1.0) |> ignore
  f.rig.advance(400.0)
  f.policy = @ui.Transition::new(1000.0)
    .with_easing(Custom(t => t * t))
    .with_delay(-200.0)
  assert_true(near(f.render(1.0).value, 0.4))
  // 旧的线性采样是 0.4；新的二次曲线从 0.2² 开始
  assert_true(near(f.render(2.0).value, 0.464))
}

///|
test "反向时保留正的延迟" {
  let f = status(linear(1000.0).with_delay(200.0))
  f.render(1.0) |> ignore
  f.rig.advance(600.0)
  assert_true(near(f.render(0.0).value, 0.4))
  f.rig.advance(100.0)
  assert_eq(f.render(0.0).status, Delayed)
  f.rig.advance(501.0)
  assert_eq(f.render(0.0).status, Finished)
}

///|
test "ReducedMotion::Continue 的过渡在减少动态效果时照常播放" {
  let f = status(linear(1000.0).with_reduced_motion(Continue))
  f.render(1.0) |> ignore
  f.rig.advance(200.0)
  f.rig.app.set_reduce_motion(true)
  assert_true(near(f.render(1.0).value, 0.2))
  assert_true(f.rig.app.reduce_motion())
  f.rig.advance(800.0)
  assert_eq(f.render(1.0).status, Finished)
  f.render(0.0) |> ignore
  f.rig.advance(500.0)
  assert_true(near(f.render(0.0).value, 0.5))
  f.rig.app.set_reduce_motion(false)
  assert_true(near(f.render(0.0).value, 0.5))
}

///|
test "每帧的减少动态效果策略和零时长立即生效" {
  let r = rig()
  r.app.set_reduce_motion(true)
  let f = { rig: r, policy: linear(1000.0).with_reduced_motion(Continue), }
  f.render(0.0) |> ignore
  f.render(1.0) |> ignore
  f.rig.advance(200.0)
  f.policy = f.policy.with_reduced_motion(Finish)
  assert_eq(f.render(1.0).value, 1.0)
  f.policy = f.policy.with_reduced_motion(Continue)
  assert_eq(f.render(0.0).value, 1.0)
  f.rig.advance(200.0)
  assert_true(near(f.render(0.0).value, 0.8))
  f.policy = @ui.Transition::new(0.0).with_reduced_motion(Continue)
  assert_eq(f.render(0.0).value, 0.0)
}

///|
test "零时长的换目标立即到达" {
  let f = status(linear(0.0))
  assert_eq(f.render(1.0).value, 1.0)
}

///|
test "过渡请求的帧到点后重新采样，播完不再请求" {
  let f = status(linear(100.0))
  assert_eq(f.render(10.0).value, 0.0)
  assert_true(f.rig.pending())
  f.rig.advance(50.0)
  // 平台层到点调用 `advance_time` 后重画，不需要手动刷新
  assert_true(f.rig.window.advance_time())
  f.rig.window.render_root(100.0, 100.0, 1.0) |> ignore
  f.rig.advance(50.0)
  assert_eq(f.render(10.0).value, 10.0)
  assert_true(!f.rig.pending())
}

///|
test "延迟期间保持旧值" {
  let f = status(linear(100.0).with_delay(50.0))
  assert_eq(f.render(10.0).value, 0.0)
  f.rig.advance(50.0)
  assert_eq(f.render(10.0).value, 0.0)
  f.rig.advance(50.0)
  assert_eq(f.render(10.0).value, 5.0)
}

///|
test "减少动态效果时直接取目标值、不请求重绘" {
  let r = rig()
  r.app.set_reduce_motion(true)
  let f = { rig: r, policy: linear(100.0), }
  f.render(0.0) |> ignore
  assert_eq(f.render(1.0).value, 1.0)
  assert_true(!f.rig.pending())
}

///|
test "TransitionState 与按 id 的过渡结果相同" {
  for
    policy in [
      linear(100.0),
      @ui.Transition::new(100.0).with_easing(Ease).with_delay(-10.0),
    ] {
    let r = rig()
    let state = @ui.TransitionState::new()
    let mut target : Float = 0.0
    let pair = () => {
      r.frame(w => {
        (
          w.transition_with_status(target, policy, id="keyed"),
          state.sample(target, policy, w),
        )
      })
    }
    pair() |> ignore
    let steps : Array[(Double, Float)] = [
      (0.0, 1.0),
      (40.0, 1.0),
      (0.0, 0.0),
      (20.0, 0.0),
      (0.0, 1.0),
      (100.0, 1.0),
    ]
    for step in steps {
      let (ms, next) = step
      r.advance(ms)
      target = next
      let (expected, actual) = pair()
      assert_eq(actual.status, expected.status)
      assert_true(near(actual.value, expected.value))
    }
  }
}

///|
test "TransitionState 卸载后保留，重新挂上时从当前值反向" {
  let r = rig()
  let state = @ui.TransitionState::new()
  let policy = linear(100.0)
  let sample = (target : Float) => r.frame(w => state.sample(target, policy, w))
  sample(0.0) |> ignore
  sample(1.0) |> ignore
  r.advance(40.0)
  assert_true(near(sample(1.0).value, 0.4))
  // 卸载：不采样，也不请求重绘
  r.frame(_ => ())
  assert_true(!r.pending())
  // 没画出来期间目标变了：时钟照走正向过渡，下次采样时开始反向
  r.advance(30.0)
  let back = sample(0.0)
  assert_eq(back.status, Running)
  assert_true(near(back.value, 0.7))
  assert_true(r.pending())
  r.advance(35.0)
  assert_true(near(sample(0.0).value, 0.35))
  r.advance(35.0)
  assert_eq(sample(0.0), { value: 0.0, status: Finished, })
  assert_true(!r.pending())
}

///|
test "按 id 的过渡某一帧没用到，状态就被丢弃" {
  let f = status(linear(100.0))
  f.render(1.0) |> ignore
  f.rig.advance(50.0)
  f.rig.frame(_ => ())
  // 重新出现时第一次直接取目标值，停在那里
  assert_eq(f.render(0.0), { value: 0.0, status: Idle, })
  assert_true(!f.rig.pending())
}

// ---- 关键帧播放 ----

///|
test "按 id 的关键帧随时间轴播放，播完不再请求重绘" {
  let r = rig()
  let track = @ui.Keyframes::new([
    @ui.Keyframe::new(0.0, (0.0 : Float)),
    @ui.Keyframe::new(1.0, (10.0 : Float)),
  ])
  let play = () => {
    r.frame(w => w.animate_keyframes(track, @ui.Timing::new(100.0), id="pulse"))
  }
  let first = play()
  assert_eq(first, { value: 0.0, status: Running, })
  assert_true(r.pending())
  r.advance(50.0)
  assert_eq(play().value, 5.0)
  r.advance(50.0)
  assert_eq(play().status, Finished)
  assert_true(!r.pending())
}

// ---- 进出场 ----

///|
fn presence(r : Rig, present : Bool) -> @ui.PresenceSample {
  r.frame(w => {
    @ui.Presence::new(present, id="presence")
    .with_transition(linear(100.0))
    .sample(w)
  })
}

///|
test "进场、退场，退场播完才卸载" {
  let r = rig()
  let entering = presence(r, true)
  assert_eq(entering.phase, Entering)
  assert_eq(entering.progress, 0.0)
  assert_true(entering.should_render())
  r.advance(100.0)
  let present = presence(r, true)
  assert_eq(present.phase, Present)
  assert_eq(present.progress, 1.0)
  let exiting = presence(r, false)
  assert_eq(exiting.phase, Exiting)
  assert_eq(exiting.progress, 1.0)
  assert_true(exiting.should_render())
  r.advance(100.0)
  let absent = presence(r, false)
  assert_eq(absent.phase, Absent)
  assert_eq(absent.progress, 0.0)
  assert_true(!absent.should_render())
}

///|
test "退场途中重新进场，从当前进度反向" {
  let r = rig()
  presence(r, true) |> ignore
  r.advance(100.0)
  presence(r, true) |> ignore
  presence(r, false) |> ignore
  r.advance(40.0)
  let reentering = presence(r, true)
  assert_eq(reentering.phase, Entering)
  assert_true(near(reentering.progress, 0.6))
}

///|
test "第一次采样就不在场时直接是 Absent、不请求重绘" {
  let r = rig()
  let absent = presence(r, false)
  assert_eq(absent.phase, Absent)
  assert_true(!absent.should_render())
  assert_true(!r.pending())
  let entering = presence(r, true)
  assert_eq(entering.phase, Entering)
  assert_eq(entering.progress, 0.0)
}

///|
test "减少动态效果时进出场直接到达、不请求重绘" {
  let r = rig()
  r.app.set_reduce_motion(true)
  assert_eq(presence(r, true).phase, Present)
  assert_true(!r.pending())
  assert_eq(presence(r, false).phase, Absent)
}

// ---- 依次播放 ----

///|
fn sequence(
  r : Rig,
  steps : Array[@ui.SequenceStep[Float]],
) -> @ui.SequenceSample[Float] {
  r.frame(w => {
    @ui.Sequence::new((0.0 : Float), id="sequence").with_steps(steps).sample(w)
  })
}

///|
fn two_steps() -> Array[@ui.SequenceStep[Float]] {
  [
    @ui.SequenceStep::new(10.0, linear(100.0)),
    @ui.SequenceStep::new(20.0, linear(100.0)),
  ]
}

///|
fn assert_step(
  sample : @ui.SequenceSample[Float],
  value : Float,
  step : Int32,
  status : @ui.MotionStatus,
) -> Unit raise {
  assert_true(near(sample.value, value))
  assert_eq(sample.step, step)
  assert_eq(sample.status, status)
}

///|
test "各步在边界处依次推进，交接时不报告完成" {
  let r = rig()
  let steps = [
    @ui.SequenceStep::new((10.0 : Float), linear(100.0)),
    @ui.SequenceStep::new(20.0, linear(100.0).with_delay(50.0)),
  ]
  assert_step(sequence(r, steps), 0.0, 0, Running)
  r.advance(50.0)
  assert_step(sequence(r, steps), 5.0, 0, Running)
  r.advance(50.0)
  assert_step(sequence(r, steps), 10.0, 1, Delayed)
  r.advance(50.0)
  assert_step(sequence(r, steps), 10.0, 1, Running)
  r.advance(50.0)
  assert_step(sequence(r, steps), 15.0, 1, Running)
  r.advance(50.0)
  assert_step(sequence(r, steps), 20.0, 1, Finished)
}

///|
test "下一步从上一步结束的时刻开始，而不是从这一帧" {
  let r = rig()
  sequence(r, two_steps()) |> ignore
  r.advance(50.0)
  sequence(r, two_steps()) |> ignore
  r.advance(125.0)
  assert_step(sequence(r, two_steps()), 17.5, 1, Running)
}

///|
test "零时长的步骤在到达它的那一帧内完成" {
  let r = rig()
  let steps = [
    @ui.SequenceStep::new((5.0 : Float), linear(0.0)),
    @ui.SequenceStep::new(6.0, linear(0.0)),
    @ui.SequenceStep::new(10.0, linear(100.0)),
  ]
  assert_step(sequence(r, steps), 6.0, 2, Running)
  r.advance(50.0)
  assert_step(sequence(r, steps), 8.0, 2, Running)
}

///|
test "序列只报告一次完成，之后不再请求重绘" {
  let r = rig()
  sequence(r, two_steps()) |> ignore
  assert_true(r.pending())
  r.advance(100.0)
  let handed = sequence(r, two_steps())
  assert_eq(handed.status, Running)
  assert_true(!handed.is_finished())
  r.advance(100.0)
  assert_step(sequence(r, two_steps()), 20.0, 1, Finished)
  assert_true(!r.pending())
  r.advance(1000.0)
  assert_step(sequence(r, two_steps()), 20.0, 1, Finished)
}

///|
test "减少动态效果时序列直接取最后一步的目标" {
  let r = rig()
  r.app.set_reduce_motion(true)
  assert_step(sequence(r, two_steps()), 20.0, 1, Finished)
  assert_true(!r.pending())
}

///|
test "正在播放的步骤换了目标，从此刻的值重新开始" {
  let r = rig()
  sequence(r, two_steps()) |> ignore
  r.advance(150.0)
  assert_step(sequence(r, two_steps()), 15.0, 1, Running)
  let changed = [
    @ui.SequenceStep::new((10.0 : Float), linear(100.0)),
    @ui.SequenceStep::new(35.0, linear(100.0)),
  ]
  assert_step(sequence(r, changed), 15.0, 0, Running)
  r.advance(50.0)
  assert_step(sequence(r, changed), 12.5, 0, Running)
  r.advance(100.0)
  assert_step(sequence(r, changed), 22.5, 1, Running)
  // 步骤比正在播放的下标少，也算换了序列
  let shorter = [@ui.SequenceStep::new((0.0 : Float), linear(100.0))]
  assert_step(sequence(r, shorter), 22.5, 0, Running)
  r.advance(100.0)
  assert_step(sequence(r, shorter), 0.0, 0, Finished)
}

///|
test "还没轮到的步骤改了不会重新开始" {
  let r = rig()
  sequence(r, two_steps()) |> ignore
  r.advance(50.0)
  let changed = [
    @ui.SequenceStep::new((10.0 : Float), linear(100.0)),
    @ui.SequenceStep::new(30.0, linear(100.0)),
  ]
  assert_step(sequence(r, changed), 5.0, 0, Running)
  r.advance(100.0)
  assert_step(sequence(r, changed), 20.0, 1, Running)
}

///|
test "只有一步的序列与普通过渡相同" {
  let r = rig()
  let policy = @ui.Transition::new(100.0)
    .with_delay(20.0)
    .with_easing(EaseInOut)
  r.frame(w => w.transition_with_status((0.0 : Float), policy, id="plain"))
  |> ignore
  for ms in [0.0, 10.0, 30.0, 70.0, 120.0] {
    r.advance(ms)
    let (seq, plain) = r.frame(w => {
      let seq = @ui.Sequence::new((0.0 : Float), id="single")
        .with_step(10.0, policy)
        .sample(w)
      (seq, w.transition_with_status((10.0 : Float), policy, id="plain"))
    })
    assert_true(near(seq.value, plain.value))
    assert_eq(seq.status, plain.status)
    assert_eq(seq.step, 0)
  }
}

///|
test "没有步骤的序列停在起点" {
  let r = rig()
  assert_step(sequence(r, []), 0.0, 0, Idle)
  assert_true(!r.pending())
}

// ---- 弹簧 ----

///|
struct SpringRig {
  rig : Rig
  mut policy : @ui.Spring
  samples : Array[Float]
}

///|
fn spring_rig(policy : @ui.Spring) -> SpringRig {
  let fixture = { rig: rig(), policy, samples: [], }
  fixture.render(0.0) |> ignore
  fixture
}

///|
fn SpringRig::render(self : SpringRig, target : Float) -> Float {
  let value = self.rig.frame(w => w.spring(target, self.policy, id="spring"))
  self.samples.push(value)
  value
}

///|
fn SpringRig::advance(self : SpringRig, ms : Double, target : Float) -> Float {
  self.rig.advance(ms)
  self.render(target)
}

///|
test "弹簧第一次直接取目标值" {
  let f = spring_rig(@ui.Spring::new(300.0))
  assert_eq(f.samples[0], 0.0)
}

///|
test "弹簧随时间单调靠近目标" {
  let f = spring_rig(@ui.Spring::new(300.0))
  assert_eq(f.render(1.0), 0.0)
  let early = f.advance(50.0, 1.0)
  let late = f.advance(50.0, 1.0)
  assert_true(early > 0.0 && early < late && late < 1.0)
}

///|
test "反向的弹簧先带着速度冲过去再掉头" {
  let f = spring_rig(@ui.Spring::new(300.0))
  f.render(1.0) |> ignore
  let reversed_at = f.advance(100.0, 1.0)
  // 换目标的这一帧不动；按时长的过渡在这里会重新开始缓动
  assert_eq(f.render(0.0), reversed_at)
  let next = f.advance(16.0, 0.0)
  assert_true(next > reversed_at)
  assert_eq(f.advance(1000.0, 0.0), 0.0)
}

///|
test "阻尼小于 1 的弹簧会过冲" {
  let f = spring_rig(@ui.Spring::new(350.0).with_damping(0.7))
  f.render(1.0) |> ignore
  for _ in 0..<30 {
    f.advance(16.0, 1.0) |> ignore
  }
  let mut peak : Float = -1.0
  for v in f.samples {
    peak = peak.max(v)
  }
  assert_true(peak > 1.0)
}

///|
test "停下的弹簧不再请求重绘" {
  let f = spring_rig(@ui.Spring::new(300.0))
  f.render(1.0) |> ignore
  assert_true(f.rig.pending())
  assert_eq(f.advance(2000.0, 1.0), 1.0)
  assert_true(!f.rig.pending())
}

///|
test "关掉 travel 时直接取目标值，打开后从那里接着走" {
  let travelling = @ui.Spring::new(300.0)
  let f = spring_rig(travelling.with_travel(false))
  assert_eq(f.render(1.0), 1.0)
  assert_true(!f.rig.pending())
  assert_eq(f.advance(100.0, 5.0), 5.0)
  f.policy = travelling
  assert_eq(f.render(6.0), 5.0)
  let next = f.advance(50.0, 6.0)
  assert_true(next > 5.0 && next < 6.0)
}

///|
test "response 为 0 的弹簧直接到达" {
  let f = spring_rig(@ui.Spring::new(0.0))
  assert_eq(f.render(1.0), 1.0)
  assert_true(!f.rig.pending())
}

///|
test "弹簧拒绝非有限或为负的参数" {
  let spring = @ui.Spring::new(300.0)
  assert_true(
    raised(() => spring.try_with_damping(0.0 / 0.0)) is Some(InvalidDamping),
  )
  assert_true(
    raised(() => spring.try_with_damping(-0.1)) is Some(InvalidDamping),
  )
  assert_true(
    raised(() => spring.try_with_epsilon(1.0 / 0.0)) is Some(InvalidEpsilon),
  )
  assert_true(
    raised(() => spring.try_with_epsilon(-0.1)) is Some(InvalidEpsilon),
  )
  assert_true(@ui.Spring::new(180.0).epsilon() < 0.01)
  assert_eq(@ui.Spring::new(180.0).with_epsilon(0.1).epsilon(), 0.1)
}

///|
test "减少动态效果时弹簧直接取目标值" {
  let r = rig()
  r.app.set_reduce_motion(true)
  let f = {
    rig: r,
    policy: @ui.Spring::new(350.0).with_damping(0.7),
    samples: [],
  }
  f.render(0.0) |> ignore
  assert_eq(f.render(1.0), 1.0)
  assert_true(!f.rig.pending())
}

///|
test "多分量的弹簧每个分量各自收敛" {
  let r = rig()
  let policy = @ui.Spring::new(300.0)
  let at = (p : @ui.Point) => r.frame(w => w.spring(p, policy, id="point"))
  at({ x: 0.0, y: 0.0, }) |> ignore
  at({ x: 100.0, y: -50.0, }) |> ignore
  r.advance(50.0)
  let mid = at({ x: 100.0, y: -50.0, })
  assert_true(mid.x > 0.0 && mid.x < 100.0)
  assert_true(mid.y < 0.0 && mid.y > -50.0)
  r.advance(3000.0)
  assert_eq(at({ x: 100.0, y: -50.0, }), { x: 100.0, y: -50.0, })
  assert_true(!r.pending())
}

///|
test "SpringConfig 的解析解满足半群性质" {
  for damping in [0.3, 1.0, 2.5] {
    let config = @ui.Spring::new(400.0).with_damping(damping).config()
    let start : @ui.SpringState = { position: 0.0, velocity: 3.0, }
    let whole = config.step(start, 1.0, 0.2)
    let halves = config.step(config.step(start, 1.0, 0.1), 1.0, 0.1)
    assert_true((whole.position - halves.position).abs() < 1.0e-9)
    assert_true((whole.velocity - halves.velocity).abs() < 1.0e-9)
  }
}

// ---- 与已有机制的配合 ----

///|
test "with_animation 在减少动态效果时停在终点或循环段的起点" {
  let r = rig()
  r.app.set_reduce_motion(true)
  let once = @ui.div()
    |> @ui.with_animation(
      @ui.Animation::new(200.0),
      (d, t) => d.w(t * 100.0),
      id="once",
    )
  let looped = @ui.div()
    |> @ui.with_animation(
      @ui.Animation::new(200.0).repeat(),
      (d, t) => d.w(t * 100.0 + 1.0),
      id="loop",
    )
  r.window.draw(
    @ui.div().child(once).child(looped).into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(once.bounds().width, 100.0)
  assert_eq(looped.bounds().width, 1.0)
  assert_true(!r.pending())
}

///|
test "motion_reveal 量出内容高度后按进度展开" {
  let r = rig()
  let content = () => @ui.div().h(80.0).w_full().into_any()
  let reveal = (progress : Float) => {
    let element = @ui.motion_reveal(progress, content(), id="reveal")
    r.window.draw(
      @ui.div().w(200.0).child(element).into_any(),
      400.0,
      300.0,
      1.0,
    )
    element.bounds().height
  }
  // 第一帧还没量过高度
  assert_eq(reveal(0.5), 0.0)
  assert_true(r.pending())
  assert_eq(reveal(0.5), 40.0)
  assert_true(!r.pending())
  assert_eq(reveal(1.0), 80.0)
  assert_eq(reveal(0.0), 0.0)
}

///|
/// 每帧朝 `target` 过渡、记下当前值的视图。
struct Slide {
  mut target : Float
  mut value : Float
}

///|
impl @ui.Render for Slide with fn render(self, window, _cx) {
  self.value = window.transition(self.target, linear(100.0), id="x")
  @ui.div().into_any()
}

///|
/// 同一种视图的两个实例用同一个 id，过渡状态各自独立：路径里带着视图的实体编号。
test "同一种视图的两个实例用同一个 id 互不干扰" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let a = app.new_entity(_ => { target: 0.0, value: 0.0, })
  let b = app.new_entity(_ => { target: 0.0, value: 0.0, })
  let draw = () => {
    window.draw(@ui.div().child(a).child(b).into_any(), 100.0, 100.0, 1.0)
  }
  draw()
  a.update(app, (s, _) => s.target = 10.0)
  draw()
  now.val = 50.0
  draw()
  assert_eq(a.read(app).value, 5.0)
  assert_eq(b.read(app).value, 0.0)
}
