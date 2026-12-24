///|
/// 同一窗口内跨帧保留一层绘制结果。只保存图元，不保留元素、业务闭包或输入监听。
pub struct PageSnapshot {
  priv mut frame : (@ui.PaintRecording, @scene.Bounds)?
}

///|
pub fn PageSnapshot::new() -> PageSnapshot {
  { frame: None, }
}

///|
/// 录制正常绘制的子树。窗口级的 deferred 弹层不属于该子树。
pub fn[E : @ui.IntoElement] PageSnapshot::capture(
  self : PageSnapshot,
  child : E,
) -> @ui.AnyElement {
  self.layer(Some(child.into_any()), 0, 0)
}

///|
/// 在父容器中按当前尺寸回放。x、y 分别是宽度、高度的倍数。
pub fn PageSnapshot::replay(
  self : PageSnapshot,
  x~ : Float = 0,
  y~ : Float = 0,
) -> @ui.AnyElement {
  self.layer(None, x, y)
}

///|
fn PageSnapshot::layer(
  self : PageSnapshot,
  child : @ui.AnyElement?,
  x : Float,
  y : Float,
) -> @ui.AnyElement {
  @ui.AnyElement::new(PageLayer::{ snapshot: self, child, x, y, })
}

///|
priv struct PageLayer {
  snapshot : PageSnapshot
  child : @ui.AnyElement?
  x : Float
  y : Float
}

///|
impl @ui.Element for PageLayer with fn request_layout(self, window) {
  match self.child {
    Some(child) => child.request_layout(window)
    None => window.request_layout(@ui.div().size_full().style(), [])
  }
}

///|
impl @ui.Element for PageLayer with fn prepaint(self, bounds, window) {
  if self.child is Some(child) {
    child.prepaint_offset(bounds, 0, 0, window)
  }
}

///|
impl @ui.Element for PageLayer with fn paint(self, bounds, window) {
  let scene = window.scene()
  let mark = scene.mark()
  let scale = window.scale()
  let viewport = window.transform().map_bounds(bounds)
  let device = @scene.Bounds::new(
    viewport.x * scale,
    viewport.y * scale,
    viewport.width * scale,
    viewport.height * scale,
  )
  let source = match self.child {
    Some(child) => {
      child.paint(window)
      self.snapshot.frame = Some((window.record_paint(mark), device))
      if self.x == 0 && self.y == 0 {
        return
      }
      device
    }
    None => {
      guard self.snapshot.frame is Some((recording, source)) else { return }
      window.replay_recording(recording)
      source
    }
  }
  if source.is_empty() {
    return
  }
  let placement = @scene.Transform::translate(-source.x, -source.y)
    .then(
      @scene.Transform::scale(
        device.width / source.width,
        device.height / source.height,
      ),
    )
    .then(
      @scene.Transform::translate(
        device.x + self.x * device.width,
        device.y + self.y * device.height,
      ),
    )
  let clip = window
    .transform()
    .map_mask(window.content_mask())
    .scale(scale)
    .intersect(scene.clip())
    .intersect(@scene.ContentMask::new(device))
  scene.transform_since(mark, placement, clip)
}
