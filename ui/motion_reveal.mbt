// 量出内容高度、按进度展开，移植自 gpui-kit 的 `MotionReveal`（Apache-2.0）。

///|
priv struct RevealState {
  /// 上一帧量出的内容高度
  mut height : Float?
  /// 内容单独布局用的布局树，跨帧沿用
  layout : LayoutRoot
}

///|
priv struct MotionReveal {
  id : String
  progress : Float
  child : AnyElement
  mut state : RevealState?
}

///|
/// 竖直方向按进度展开的容器：把 `child` 按自身宽度量出完整高度，只显示
/// 其中 `progress`（钳到 0 到 1）比例的高度，超出部分裁掉。宽度撑满父元素。
///
/// 自己不做动画，进度由调用方给出，通常来自 `Window::transition` 或
/// `Presence`。第一次出现时还没量过高度，那一帧高度为 0，量出后请求下一帧。
/// 只想让高度跟着内容平滑变化时用 `animate_size`。
///
/// `id` 默认是调用处的源码位置，循环里要传不同的 `id`。
#callsite(autofill(loc))
pub fn[E : IntoElement] motion_reveal(
  progress : Float,
  child : E,
  id? : String,
  loc~ : SourceLoc,
) -> AnyElement {
  AnyElement::new(MotionReveal::{
    id: motion_id(id, loc),
    progress: clamp01(progress),
    child: child.into_any(),
    state: None,
  })
}

///|
impl Element for MotionReveal with fn request_layout(self, window) {
  let key = window.state_key(self.id, "reveal")
  let state = match window.element_state(key) {
    Some(RevealSlot(state)) => state
    _ => {
      let state = { height: None, layout: LayoutRoot::new(), }
      window.set_element_state(key, RevealSlot(state))
      state
    }
  }
  self.state = Some(state)
  let height : Length = match state.height {
    Some(h) => Px(h * self.progress)
    None => Px(0.0)
  }
  window.request_layout({ ..Style::new(), width: Fraction(1.0), height, }, [])
}

///|
impl Element for MotionReveal with fn prepaint(self, bounds, window) {
  guard self.state is Some(state) else { return }
  window.with_element_id(Some(self.id), () => {
    // 内容按本元素的宽度单独布局，高度不限
    let (_, measured) = self.child.layout_as_root(
      state.layout,
      Definite(bounds.width),
      MaxContent,
      window,
    )
    if state.height != Some(measured) {
      state.height = Some(measured)
      window.request_animation_frame()
    }
    window.with_content_mask(bounds, () => {
      self.child.prepaint_at(bounds.x, bounds.y, window)
    })
  })
}

///|
impl Element for MotionReveal with fn paint(self, bounds, window) {
  window.with_element_id(Some(self.id), () => {
    window.with_content_mask(bounds, () => self.child.paint(window))
  })
}
