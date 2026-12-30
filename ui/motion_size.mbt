// 尺寸跟着内容平滑变化（与 Compose 的 `animateContentSize`、Flutter 的
// `AnimatedSize` 相同）。
//
// 外层节点的高（宽）是正在过渡的值，内容照常布局在里面、不受它限制，所以内容的完整
// 尺寸在同一帧的布局结果里就有：预绘制时发现它和目标不同，就从现在的尺寸开始过渡。
// 内容变了的那一帧画的正好是过渡的起点，不会先跳到终点再缩回来。

///|
/// `animate_size` 跨帧的状态。
priv struct SizeMotion {
  width : ValueTransition
  height : ValueTransition
  /// 上一帧外层的宽度：只过渡高度时，宽度变了引起的折行直接跟上
  mut outer_width : Float
  mut frame : Int32
}

///|
priv struct AnimateSize {
  id : String
  loc : SourceLoc
  child : AnyElement
  policy : Transition
  animate_width : Bool
  animate_height : Bool
  /// 包着内容、不会被压缩的节点
  mut content : LayoutId
  mut state : SizeMotion?
}

///|
/// 内容的大小变了时，`child` 占的高度按 `policy` 平滑过渡，后面的元素跟着移动；
/// 过渡期间超出的部分裁掉。用于展开更多文字、表单出现错误提示、列表增删等。
///
/// `width=true` 时宽度也过渡（按内容的最大宽度，里面的文字不折行）；只要宽度时再传
/// `height=false`。第一次出现时直接取内容的尺寸；父元素变宽变窄引起的高度变化也直接
/// 跟上，不过渡。
///
/// 包在有背景的卡片里面，而不是外面，卡片的底边才会跟着动：
/// `card.child(content |> animate_size(Transition::new(200.0)))`。`flex_1`、`w_full`
/// 等决定占多大的样式写在外层元素上。
///
/// `id` 默认是调用处的源码位置，循环里要传不同的 `id`。
#callsite(autofill(loc))
pub fn[E : IntoElement] animate_size(
  child : E,
  policy : Transition,
  width~ : Bool = false,
  height~ : Bool = true,
  id? : String,
  loc~ : SourceLoc,
) -> AnyElement {
  AnyElement::new(AnimateSize::{
    id: motion_id(id, loc),
    loc,
    child: child.into_any(),
    policy,
    animate_width: width,
    animate_height: height,
    content: LayoutId(-1),
    state: None,
  })
}

///|
/// 此刻的尺寸，目标不变。
fn AnimateSize::current(
  self : AnimateSize,
  motion : ValueTransition,
  window : Window,
) -> Length {
  let (value, _) = motion.sample(
    motion.target,
    self.policy,
    window.app.motion_time(),
    window.app.reduce_motion(),
  )
  Px(Float::from_double(value[0]))
}

///|
impl Element for AnimateSize with fn request_layout(self, window) {
  let key = window.state_key(self.id, "size")
  self.state = match window.element_state(key) {
    Some(SizeSlot(state)) => Some(state)
    _ => None
  }
  window.with_element_id(Some(self.id), () => {
    let child = self.child.request_layout(window)
    self.content = window.request_layout(
      { ..Style::new(), flex_shrink: 0.0, },
      [child],
    )
  })
  let style = {
    ..Style::new(),
    display: Flex,
    flex_direction: if self.animate_width {
      Row
    } else {
      Column
    },
  }
  if self.animate_width {
    // 交叉轴不拉伸：内容的高度才是它自己的高度
    style.align_items = Some(Start)
  }
  if self.state is Some(state) {
    if self.animate_width {
      style.width = self.current(state.width, window)
    }
    if self.animate_height {
      style.height = self.current(state.height, window)
    }
  }
  window.request_layout(style, [self.content])
}

///|
/// 内容的尺寸是 `size`：和目标不同时开始过渡，按状态请求下一帧。差一个像素以内是
/// 布局取整的误差，直接换过去。
fn AnimateSize::follow(
  self : AnimateSize,
  motion : ValueTransition,
  size : Float,
  window : Window,
) -> Unit {
  let goal = [size.to_double()]
  let changed = motion.target != goal
  if changed &&
    motion.from == motion.target &&
    (goal[0] - motion.target[0]).abs() <= 1.0 {
    motion.jump_to(goal)
    window.request_animation_frame()
    return
  }
  let (_, status) = motion.sample(
    goal,
    self.policy,
    window.app.motion_time(),
    window.app.reduce_motion(),
  )
  if status is Finished {
    // 停在目标上，下一次变化从这里算
    motion.from = motion.target
  }
  if status is (Delayed | Running) {
    window.request_motion_frame(status, motion.delay_end())
  } else if changed {
    // 目标变了但这一帧就到了：布局用的是旧的尺寸，补画一帧
    window.request_animation_frame()
  }
}

///|
impl Element for AnimateSize with fn prepaint(self, bounds, window) {
  let content = window.layout(self.content)
  let now = window.app.motion_time()
  let state = match self.state {
    Some(state) => state
    None => {
      let at = (size : Float) => {
        ValueTransition::new([size.to_double()], self.policy, now)
      }
      let state = {
        width: at(content.width),
        height: at(content.height),
        outer_width: bounds.width,
        frame: -1,
      }
      window.set_element_state(
        window.state_key(self.id, "size"),
        SizeSlot(state),
      )
      self.state = Some(state)
      state
    }
  }
  if state.frame == window.frame_count &&
    (
      (
        self.animate_height &&
        state.height.target != [content.height.to_double()]
      ) ||
      (self.animate_width && state.width.target != [content.width.to_double()])
    ) {
    window.report_shared_motion(window.state_key(self.id, "size"), self.loc)
  }
  state.frame = window.frame_count
  if self.animate_width {
    self.follow(state.width, content.width, window)
  }
  if self.animate_height {
    if !self.animate_width && state.outer_width != bounds.width {
      // 容器变宽变窄：高度直接换成新的，这一帧的布局已经用了旧高度，补画一帧
      if state.height.target != [content.height.to_double()] {
        window.request_animation_frame()
      }
      state.height.jump_to([content.height.to_double()])
    } else {
      self.follow(state.height, content.height, window)
    }
  }
  state.outer_width = bounds.width
  window.with_element_id(Some(self.id), () => {
    self.clipped(bounds, window, () => {
      self.child.prepaint_at(bounds.x + content.x, bounds.y + content.y, window)
    })
  })
}

///|
impl Element for AnimateSize with fn paint(self, bounds, window) {
  self.clipped(bounds, window, () => self.child.paint(window))
}

///|
/// 内容比现在的范围大时，在过渡的方向上裁掉超出的部分；另一个方向不裁，阴影和焦点
/// 环照常露在外面。
fn AnimateSize::clipped(
  self : AnimateSize,
  bounds : @scene.Bounds,
  window : Window,
  f : () -> Unit,
) -> Unit {
  let content = window.layout(self.content)
  let clip_x = self.animate_width && content.width > bounds.width + 0.5
  let clip_y = self.animate_height && content.height > bounds.height + 0.5
  if !clip_x && !clip_y {
    return f()
  }
  let mask = window.content_mask().bounds
  let (x, width) = if clip_x {
    (bounds.x, bounds.width)
  } else {
    (mask.x, mask.width)
  }
  let (y, height) = if clip_y {
    (bounds.y, bounds.height)
  } else {
    (mask.y, mask.height)
  }
  window.with_content_mask(@scene.Bounds::new(x, y, width, height), f)
}
