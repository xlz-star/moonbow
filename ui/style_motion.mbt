// 背景、边框和文字颜色的自动过渡（类似 CSS 的 `transition: colors`）。
//
// 悬停、按下、焦点这些状态样式在绘制阶段才合成，视图的 `render` 看不到，所以过渡也
// 在绘制阶段做：把合成好的颜色当作目标，画此刻的值。

///|
/// `Div::transition` 的设置。
priv struct StyleTransition {
  policy : Transition
  loc : SourceLoc
  /// 本帧预绘制时算出的状态的键
  mut key : String
}

///|
/// 背景、边框和文字颜色变化时按 `policy` 平滑过渡：悬停、按下、焦点等状态样式切换
/// 时，以及 `render` 里换了颜色时。例如
/// `div().id("row").bg(a).hover(s => s.bg(b)).transition(Transition::new(150.0))`。
///
/// 只管纯色：渐变背景直接切换。位置、大小、不透明度用 `Window::transition`。
///
/// 元素没有 `id` 时按调用处的源码位置区分；循环里要给元素不同的 `id`。
#callsite(autofill(loc))
pub fn Div::transition(
  self : Div,
  policy : Transition,
  loc~ : SourceLoc,
) -> Div {
  self.ia().transition = Some({ policy, loc, key: "", })
  self
}

///|
/// 一个元素三种颜色的过渡状态。
priv struct StyleMotion {
  /// 背景是渐变时为 `None`
  mut background : ValueTransition?
  mut border : ValueTransition?
  /// 没有状态样式或元素自己设过文字颜色时为 `None`
  mut text : ValueTransition?
  mut frame : Int32
}

///|
/// 从看不见（alpha 为 0）的颜色出发、或者走向它时，用另一头的色相：否则淡入淡出
/// 中途会发黑。
fn ValueTransition::sample_color(
  self : ValueTransition,
  color : @scene.Rgba,
  policy : Transition,
  window : Window,
) -> @scene.Rgba {
  let mut goal = Animatable::to_components(color)
  if goal[3] == 0.0 {
    goal = [self.target[0], self.target[1], self.target[2], 0.0]
  } else if self.target[3] == 0.0 && self.from[3] == 0.0 {
    let hidden = [goal[0], goal[1], goal[2], 0.0]
    self.from = hidden
    self.target = hidden
    self.reversing_adjusted_start = hidden
  }
  let (value, status) = self.sample(
    goal,
    policy,
    window.app.motion_time(),
    window.app.reduce_motion(),
  )
  if status is (Delayed | Running) {
    window.request_motion_frame(status, self.delay_end())
  } else {
    // 到了就停在目标上，下一次变化从这里算
    self.from = self.target
  }
  Animatable::from_components(value)
}

///|
fn color_motion(color : @scene.Rgba, policy : Transition) -> ValueTransition {
  ValueTransition::new(Animatable::to_components(color), policy, 0.0)
}

///|
/// 把 `refined` 里合成好的颜色换成此刻该画的。`own_text` 是元素自己设的文字颜色。
fn StyleTransition::apply(
  self : StyleTransition,
  refined : Refined,
  own_text : @scene.Rgba?,
  window : Window,
) -> Unit {
  let policy = self.policy
  let state = match window.element_state(self.key) {
    Some(StyleSlot(state)) => state
    _ => {
      let state = { background: None, border: None, text: None, frame: -1, }
      window.set_element_state(self.key, StyleSlot(state))
      state
    }
  }
  if state.frame == window.frame_count {
    window.report_shared_motion(self.key, self.loc)
  }
  state.frame = window.frame_count
  let background = match refined.background {
    Some(Solid(color)) => Some(color)
    None => Some(@scene.transparent)
    // 渐变没有办法逐色插值
    Some(_) => None
  }
  match background {
    Some(color) => {
      let motion = match state.background {
        Some(motion) => motion
        None => color_motion(color, policy)
      }
      state.background = Some(motion)
      let shown = motion.sample_color(color, policy, window)
      refined.background = if shown.a == 0.0 {
        None
      } else {
        Some(Solid(shown))
      }
    }
    None => state.background = None
  }
  let border = match state.border {
    Some(motion) => motion
    None => color_motion(refined.border_color, policy)
  }
  state.border = Some(border)
  refined.border_color = border.sample_color(
    refined.border_color,
    policy,
    window,
  )
  // 文字颜色没人改时交给子元素自己继承；改过之后退回继承的颜色也要过渡
  let set = match refined.text_color {
    Some(color) => Some(color)
    None => own_text
  }
  if set is None && state.text is None {
    return
  }
  let inherited = window.inherited_text_color(window.text_style().color)
  let goal = set.unwrap_or(inherited)
  let motion = match state.text {
    Some(motion) => motion
    None => color_motion(own_text.unwrap_or(inherited), policy)
  }
  let shown = motion.sample_color(goal, policy, window)
  if set is None && motion.from == motion.target {
    // 已经回到继承的颜色，之后继承的颜色变了直接跟上
    state.text = None
  } else {
    state.text = Some(motion)
    refined.text_color = Some(shown)
  }
}
