// 让正在输入的地方看得见：软键盘弹出使视口变矮或盖住下半部分、转屏使内容重新折行、焦点移到看不见的
// 输入框、在看不见的输入框里打字时，滚动它外层的容器，把光标露出来。
//
// 用户自己把输入框滚走时不拉回来：视口变矮、变宽变窄时，只有光标原来看得见才滚。

///|
/// 光标离滚动容器边缘留的距离（逻辑像素），把输入框自己的边框也露出来。
let input_reveal_margin : Float = 20.0

///|
/// 绘制过程中外层的一个滚动容器。
priv struct ScrollFrame {
  handle : ScrollHandle
  /// 可视范围，窗口坐标
  view : @scene.Bounds
}

///|
/// 上一帧的输入框，和这一帧比较用。
priv struct InputReveal {
  /// 登记的输入框的焦点句柄编号
  mut focus : Int32?
  /// 光标看得见
  mut visible : Bool
  /// 视口没有被系统占住的大小，见 `Window::safe_bounds`
  mut width : Float
  mut height : Float
  /// 上一帧之后有文字输入
  mut typed : Bool
  /// 手指正按着滚动
  mut dragging : Bool
  /// 这次按住期间手指带动过内容
  mut taken : Bool
  /// 上一帧之后有滚动事件，包括抬手后的惯性
  mut scrolled : Bool
  /// 外层各滚动容器的偏移之和，和这一帧比较看内容有没有真的动
  mut offset : Float
}

///|
fn InputReveal::new() -> InputReveal {
  {
    focus: None,
    visible: false,
    width: 0.0,
    height: 0.0,
    typed: false,
    dragging: false,
    taken: false,
    scrolled: false,
    offset: 0.0,
  }
}

///|
/// 用户在滚动：键盘弹起的过程中手指也在拖时，两边各拉各的画面会来回跳，听手指的。
fn InputReveal::track_scroll(
  self : InputReveal,
  event : ScrollWheelEvent,
) -> Unit {
  match event.touch_phase {
    Started => {
      self.dragging = true
      self.taken = false
    }
    Ended => self.dragging = false
    Moved => self.scrolled = true
  }
}

///|
/// 每帧画完后调用。滚动了就请求再画一帧。
fn Window::reveal_input(self : Window) -> Unit {
  let state = self.input_reveal
  let viewport = self.safe_bounds()
  let { width, height, .. } = viewport
  // 宽度变了内容会重新折行，视口变高时输入框也可能被推到外面
  let squeezed = height < state.height || width != state.width
  let typed = state.typed
  let scrolled = state.scrolled
  state.width = width
  state.height = height
  state.typed = false
  state.scrolled = false
  guard self.input_handler is Some(input) &&
    self.focused == Some(input.focus) &&
    (input.handler.cursor_bounds)() is Some(caret) else {
    state.focus = None
    return
  }
  let entered = state.focus != Some(input.focus)
  let was_visible = state.visible
  state.focus = Some(input.focus)
  let offset = input.scroll_offset()
  // 只看有没有滚动事件不够：已经滚到头时手指拖不动内容，输入框会一直留在键盘后面
  let moved_by_user = scrolled && !entered && offset != state.offset
  if moved_by_user && state.dragging {
    state.taken = true
  }
  let scrolling = moved_by_user || (state.dragging && state.taken)
  state.visible = input.scrollers.all(frame => {
    let view = frame.view.intersect(viewport)
    caret.y >= view.y && caret.bottom() <= view.bottom()
  })
  // 键盘上沿刚好压住输入框的下边框时光标还看得见，所以视口变小时总是按留出边距来滚
  if (squeezed && was_visible && !scrolling) ||
    ((entered || typed) && !state.visible) {
    let mut target = @scene.Bounds::new(
      caret.x,
      caret.y - input_reveal_margin,
      caret.width,
      caret.height + 2.0 * input_reveal_margin,
    )
    let mut moved = false
    for i = input.scrollers.length() - 1; i >= 0; i = i - 1 {
      let frame = input.scrollers[i]
      let (dx, dy) = frame.handle.reveal(target, frame.view.intersect(viewport))
      if dx != 0.0 || dy != 0.0 {
        moved = true
        // 内层滚动后，光标相对外层的位置跟着变
        target = @scene.Bounds::new(
          target.x - dx,
          target.y - dy,
          target.width,
          target.height,
        )
      }
    }
    if moved {
      state.visible = true
      self.refresh()
    }
  }
  state.offset = input.scroll_offset()
}

///|
fn RegisteredInput::scroll_offset(self : RegisteredInput) -> Float {
  let mut sum : Float = 0.0
  for frame in self.scrollers {
    sum += frame.handle.offset + frame.handle.offset_x
  }
  sum
}

///|
/// 滚动能露出矩形的最小距离（都是窗口坐标），返回实际滚了多少。矩形比可视范围还大时
/// 露出它的起点。
fn ScrollHandle::reveal(
  self : ScrollHandle,
  rect : @scene.Bounds,
  view : @scene.Bounds,
) -> (Float, Float) {
  self.shift(
    reveal_distance(rect.x, rect.right(), view.x, view.right()),
    reveal_distance(rect.y, rect.bottom(), view.y, view.bottom()),
  )
}

///|
/// 在滚动范围里挪动 `(dx, dy)`，返回实际挪了多少。
fn ScrollHandle::shift(
  self : ScrollHandle,
  dx : Float,
  dy : Float,
) -> (Float, Float) {
  let (x, y) = (self.offset_x, self.offset)
  self.offset_x = (x + dx).max(0.0).min(self.max_offset_x)
  self.offset = (y + dy).max(0.0).min(self.max_offset)
  (self.offset_x - x, self.offset - y)
}

///|
fn reveal_distance(
  from : Float,
  to : Float,
  low : Float,
  high : Float,
) -> Float {
  if from < low {
    from - low
  } else if to > high {
    (to - high).min(from - low)
  } else {
    0.0
  }
}
