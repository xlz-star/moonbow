// 进出场、依次播放和错开延迟，移植自 gpui-kit 的 `gpui_base::motion` 里的
// `Presence`、`Sequence` 和 `Stagger`（Apache-2.0）。

// ---- 进出场 ----

///|
/// 进出场所处的阶段。
#derive(Eq, Debug)
pub(all) enum PresencePhase {
  Entering
  Present
  Exiting
  /// 退场播完，可以不再画它
  Absent
}

///|
/// 进出场这一帧的采样。
#derive(Eq, Debug)
pub(all) struct PresenceSample {
  phase : PresencePhase
  /// 0（不在）到 1（完全在场），已经过缓动
  progress : Float
  status : MotionStatus
}

///|
/// 这一帧还要不要画：退场播完之前都要画。
pub fn PresenceSample::should_render(self : PresenceSample) -> Bool {
  self.phase != Absent
}

///|
/// 进出场：把逻辑上的"在不在"和实际挂不挂到元素树上分开，退场动画播完再
/// 卸载。退场途中又变回在场时，从当前进度反向。
///
/// ```
/// let sample = @ui.Presence::new(self.present)
///   .with_transition(@ui.Transition::new(360.0).with_easing(EaseInOut))
///   .sample(window)
/// if sample.should_render() { ... div().opacity(sample.progress) ... }
/// ```
///
/// 先采样再决定画不画；用 `if self.present` 决定的话，退场第一帧就卸载了。
pub struct Presence {
  id : String
  present : Bool
  transition : Transition
  priv finish : ((Bool, Window, App) -> Unit)?
  priv loc : SourceLoc
}

///|
/// 默认过渡时长为 0，即直接出现和消失。`id` 默认是调用处的源码位置，循环里要传
/// 不同的 `id`。
#callsite(autofill(loc))
pub fn Presence::new(
  present : Bool,
  id? : String,
  loc~ : SourceLoc,
) -> Presence {
  {
    id: motion_id(id, loc),
    present,
    transition: Transition::new(0.0),
    finish: None,
    loc,
  }
}

///|
/// 进场或退场播完后调用一次，参数是此时在不在场；中途反向的不算。视图里用
/// `cx.listener((this, present, window, cx) => ...)` 生成。
pub fn Presence::on_finish(
  self : Presence,
  callback : (Bool, Window, App) -> Unit,
) -> Presence {
  { ..self, finish: Some(callback), }
}

///|
pub fn Presence::with_transition(
  self : Presence,
  transition : Transition,
) -> Presence {
  { ..self, transition, }
}

///|
priv struct PresenceState {
  mut from : Float
  mut target : Float
  mut started_at : Double
  mut reversing_factor : Float
  mut duration : Double
  /// 进场或退场中，还没报告到达
  mut moving : Bool
  /// 同 `ValueTransition::frame`
  mut frame : Int32
}

///|
/// 到达在场或不在场的稳定状态。
fn Presence::settle(
  self : Presence,
  state : PresenceState,
  window : Window,
) -> PresenceSample {
  if state.moving {
    state.moving = false
    if self.finish is Some(f) {
      let present = self.present
      window.motion_finished(Some((window, app) => f(present, window, app)))
    }
  }
  stable_presence(self.present)
}

///|
/// 采样这一帧，进行中时请求下一帧。减少动态效果时直接到达。
pub fn Presence::sample(self : Presence, window : Window) -> PresenceSample {
  let key = window.state_key(self.id, "presence")
  let now = window.app.motion_time()
  let target : Float = if self.present { 1.0 } else { 0.0 }
  let state = match window.element_state(key) {
    Some(PresenceSlot(state)) => state
    _ => {
      let state = {
        from: 0.0,
        target,
        started_at: now,
        reversing_factor: 1.0,
        duration: self.transition.duration,
        moving: self.present,
        frame: -1,
      }
      window.set_element_state(key, PresenceSlot(state))
      state
    }
  }
  if state.target != target {
    if state.frame == window.frame_count {
      window.report_shared_motion(key, self.loc)
    }
    state.moving = true
  }
  state.frame = window.frame_count
  if window.app.reduce_motion() || self.transition.duration <= 0.0 {
    if state.from != target || state.target != target {
      state.from = target
      state.target = target
      state.started_at = now
      state.reversing_factor = 1.0
      state.duration = self.transition.duration
    }
    return self.settle(state, window)
  }
  let elapsed = (now - state.started_at).max(0.0)
  let (progress, status) = self.transition.progress(elapsed, state.duration)
  let eased = self.transition.easing.sample(progress)
  let sampled = state.from + (state.target - state.from) * eased
  let (progress, status) = if state.target != target {
    let reversing = target == state.from
    let reversing_factor : Float = if reversing {
      clamp01(eased * state.reversing_factor + (1.0 - state.reversing_factor))
    } else {
      1.0
    }
    let duration = self.transition.duration * reversing_factor.to_double()
    state.from = sampled
    state.target = target
    state.started_at = now
    state.reversing_factor = reversing_factor
    state.duration = duration
    let (initial, status) = self.transition.progress(0.0, duration)
    (
      sampled + (target - sampled) * self.transition.easing.sample(initial),
      status,
    )
  } else if state.from == state.target {
    return self.settle(state, window)
  } else {
    (sampled, status)
  }
  window.request_motion_frame(status, state.started_at + self.transition.delay)
  if status == Finished {
    self.settle(state, window)
  } else {
    { phase: if self.present { Entering } else { Exiting }, progress, status, }
  }
}

///|
fn stable_presence(present : Bool) -> PresenceSample {
  {
    phase: if present {
      Present
    } else {
      Absent
    },
    progress: if present {
      1.0
    } else {
      0.0
    },
    status: Finished,
  }
}

// ---- 依次播放 ----

///|
/// `Sequence` 的一步：走到 `target` 用的过渡。
pub struct SequenceStep[T] {
  target : T
  transition : Transition
}

///|
pub fn[T] SequenceStep::new(
  target : T,
  transition : Transition,
) -> SequenceStep[T] {
  { target, transition, }
}

///|
/// `Sequence` 这一帧的采样。
#derive(Eq, Debug)
pub(all) struct SequenceSample[T] {
  value : T
  /// 正在播放的步骤下标；播完时是最后一步，没有步骤时是 0
  step : Int32
  /// 正在播放的这一步的状态。只有最后一步播完才报告 `Finished`
  status : MotionStatus
}

///|
pub fn[T] SequenceSample::is_finished(self : SequenceSample[T]) -> Bool {
  self.status == Finished
}

///|
/// 依次播放的一串过渡，每一步在上一步结束时开始。
///
/// 第一次采样时从 `from` 开始。每一步结束在一个绝对时刻（开始时间加延迟和
/// 时长），下一步就从这个时刻开始，所以跨过边界的一帧采到的是下一步应有的
/// 位置，不会晚开始。时长为 0 的步骤在到达它的那一帧内完成。
///
/// 状态按 `id` 记住（默认是调用处的源码位置），每个 id 只播一次；要重播就在 id 里
/// 带上代数。正在播放的这一步换了目标时从第一步重新开始，起点是此刻采到的值；
/// 还没轮到的步骤到时才读取。不会自动反向。减少动态效果时直接取最后一步的目标。
pub struct Sequence[T] {
  id : String
  from : T
  steps : Array[SequenceStep[T]]
  priv finish : ((Window, App) -> Unit)?
}

///|
/// 从 `from` 开始、还没有步骤的序列。
#callsite(autofill(loc))
pub fn[T] Sequence::new(
  from : T,
  id? : String,
  loc~ : SourceLoc,
) -> Sequence[T] {
  { id: motion_id(id, loc), from, steps: [], finish: None, }
}

///|
/// 最后一步播完后调用一次。视图里用 `cx.handler(...)` 生成。
pub fn[T] Sequence::on_finish(
  self : Sequence[T],
  callback : (Window, App) -> Unit,
) -> Sequence[T] {
  { ..self, finish: Some(callback), }
}

///|
/// 追加一步：上一步结束后走到 `target`。
pub fn[T] Sequence::with_step(
  self : Sequence[T],
  target : T,
  transition : Transition,
) -> Sequence[T] {
  { ..self, steps: [..self.steps, SequenceStep::new(target, transition)], }
}

///|
/// 按顺序追加几步。
pub fn[T] Sequence::with_steps(
  self : Sequence[T],
  steps : Array[SequenceStep[T]],
) -> Sequence[T] {
  { ..self, steps: [..self.steps, ..steps], }
}

///|
/// 正在播放的一步，值按分量存。
priv struct SequenceState {
  mut step : Int32
  mut from : Array[Double]
  mut target : Array[Double]
  mut transition : Transition
  mut started_at : Double
  /// 最后一步播完，已经调用过 `Sequence::on_finish`
  mut done : Bool
}

///|
/// 这一帧的状态是 `status`：最后一步刚播完时调用播完回调。
fn SequenceState::report(
  self : SequenceState,
  status : MotionStatus,
  finish : ((Window, App) -> Unit)?,
  window : Window,
) -> Unit {
  if status is (Delayed | Running) {
    self.done = false
    window.request_motion_frame(status, self.started_at + self.transition.delay)
  } else if !self.done {
    self.done = true
    window.motion_finished(finish)
  }
}

///|
fn[T : Animatable] SequenceState::start(
  step : Int32,
  from : Array[Double],
  steps : Array[SequenceStep[T]],
  started_at : Double,
) -> SequenceState {
  {
    step,
    from,
    target: steps[step].target.to_components(),
    transition: steps[step].transition,
    started_at,
    done: false,
  }
}

///|
fn SequenceState::progress(
  self : SequenceState,
  now : Double,
) -> (Float, MotionStatus) {
  self.transition.progress(
    (now - self.started_at).max(0.0),
    self.transition.duration,
  )
}

///|
fn SequenceState::value(
  self : SequenceState,
  progress : Float,
) -> Array[Double] {
  lerp_components(
    self.from,
    self.target,
    self.transition.easing.sample(progress),
  )
}

///|
/// 在这一步结束的时刻开始下一步。调用方已确认这一步播完、且不是最后一步。
fn[T : Animatable] SequenceState::hand_over(
  self : SequenceState,
  steps : Array[SequenceStep[T]],
) -> SequenceState {
  SequenceState::start(
    self.step + 1,
    self.target,
    steps,
    self.started_at + self.transition.finishes_after(),
  )
}

///|
/// 采样这一帧，某一步在延迟或播放中时请求下一帧。
pub fn[T : Animatable] Sequence::sample(
  self : Sequence[T],
  window : Window,
) -> SequenceSample[T] {
  guard self.steps.last() is Some(last) else {
    return { value: self.from, step: 0, status: Idle, }
  }
  let last_step = self.steps.length() - 1
  let key = window.state_key(self.id, "sequence")
  let now = window.app.motion_time()
  let state = match window.element_state(key) {
    Some(SequenceSlot(state)) => state
    _ => {
      let state = SequenceState::start(
        0,
        self.from.to_components(),
        self.steps,
        now,
      )
      window.set_element_state(key, SequenceSlot(state))
      state
    }
  }
  if window.app.reduce_motion() {
    let goal = last.target.to_components()
    if state.step != last_step || state.from != goal {
      let settled = SequenceState::start(last_step, goal, self.steps, now)
      // 已经播完、只是设置变了的，不再报告一次
      settled.done = state.done &&
        state.step == last_step &&
        state.target == goal
      state.replace(settled)
    }
    state.report(Finished, self.finish, window)
    return { value: last.target, step: last_step, status: Finished, }
  }
  let (progress, status) = state.progress(now)
  let retargeted = state.step > last_step ||
    self.steps[state.step].target.to_components() != state.target
  let handing_over = status == Finished && state.step < last_step
  if !retargeted && !handing_over {
    state.report(status, self.finish, window)
    return {
      value: T::from_components(state.value(progress)),
      step: state.step,
      status,
    }
  }
  // 只有跨过边界或重新开始时才改写状态。重新开始时第一步从旧序列此刻的值
  // 出发；交接时下一步从上一步结束的时刻开始，而不是从 `now`
  let mut next = if retargeted {
    SequenceState::start(0, state.value(progress), self.steps, now)
  } else {
    state.hand_over(self.steps)
  }
  let mut value = []
  let mut current = Idle
  while true {
    let (progress, status) = next.progress(now)
    if status == Finished && next.step < last_step {
      next = next.hand_over(self.steps)
      continue
    }
    value = next.value(progress)
    current = status
    break
  }
  state.replace(next)
  state.report(current, self.finish, window)
  { value: T::from_components(value), step: next.step, status: current, }
}

///|
fn SequenceState::replace(self : SequenceState, other : SequenceState) -> Unit {
  self.step = other.step
  self.from = other.from
  self.target = other.target
  self.transition = other.transition
  self.started_at = other.started_at
  self.done = other.done
}

// ---- 错开延迟 ----

///|
/// 错开延迟从哪一项算起。
#derive(Eq, Debug)
pub(all) enum StaggerOrigin {
  First
  Last
  /// 正中间的一项（偶数项时偏前）
  Center
  Index(Int32)
}

///|
/// 列表项的错开延迟：离起点每远一项多延迟 `interval` 毫秒。只算延迟，不持有
/// 列表和项的 id。
#derive(Eq, Debug)
pub struct Stagger {
  interval : Double
  origin : StaggerOrigin
}

///|
pub fn Stagger::new(interval : Double, origin : StaggerOrigin) -> Stagger {
  { interval, origin, }
}

///|
/// 共 `count` 项时第 `index` 项的延迟（毫秒）。超出范围的下标按最后一项算。
pub fn Stagger::delay(self : Stagger, index : Int32, count : Int32) -> Double {
  if count <= 0 {
    return 0.0
  }
  let index = index.max(0).min(count - 1)
  let origin = match self.origin {
    First => 0
    Last => count - 1
    Center => (count - 1) / 2
    Index(origin) => origin.max(0).min(count - 1)
  }
  self.interval * (index - origin).abs().to_double()
}
