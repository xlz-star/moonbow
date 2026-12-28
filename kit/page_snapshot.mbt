///|
/// 同一窗口内跨帧保留一层绘制结果。只保存图元，不保留元素、业务闭包或输入监听。
pub struct PageSnapshot {
  /// 里面的共享元素只在同一页里配对，见 `@ui.Window::with_shared_scope`
  priv scope : String
  priv mut frame : (@ui.PaintRecording, @scene.Bounds)?
}

///|
let page_snapshots : Ref[Int32] = Ref(0)

///|
pub fn PageSnapshot::new() -> PageSnapshot {
  page_snapshots.val += 1
  { scope: "page-\{page_snapshots.val}", frame: None, }
}

///|
/// 录制正常绘制的子树。窗口级的 deferred 弹层不属于该子树。
pub fn[E : @ui.IntoElement] PageSnapshot::capture(
  self : PageSnapshot,
  child : E,
) -> @ui.AnyElement {
  self.layer(Some(child.into_any()), 0, 0, [])
}

///|
/// 在父容器中按当前尺寸回放。x、y 分别是宽度、高度的倍数。
pub fn PageSnapshot::replay(
  self : PageSnapshot,
  x~ : Float = 0,
  y~ : Float = 0,
) -> @ui.AnyElement {
  self.layer(None, x, y, [])
}

///|
/// `flying` 是正在两页之间飞的共享元素，回放时不画，由 `FlightLayer` 画。
fn PageSnapshot::layer(
  self : PageSnapshot,
  child : @ui.AnyElement?,
  x : Float,
  y : Float,
  flying : Array[String],
) -> @ui.AnyElement {
  @ui.AnyElement::new(PageLayer::{ snapshot: self, child, x, y, flying, })
}

///|
priv struct PageLayer {
  snapshot : PageSnapshot
  child : @ui.AnyElement?
  x : Float
  y : Float
  flying : Array[String]
}

///|
/// 当前元素的范围换成设备像素（窗口坐标）。
fn device_bounds(window : @ui.Window, bounds : @scene.Bounds) -> @scene.Bounds {
  let scale = window.scale()
  let viewport = window.transform().map_bounds(bounds)
  @scene.Bounds::new(
    viewport.x * scale,
    viewport.y * scale,
    viewport.width * scale,
    viewport.height * scale,
  )
}

///|
/// 把画在 `source` 的录制放到 `target`。
fn placement(
  source : @scene.Bounds,
  target : @scene.Bounds,
) -> @scene.Transform {
  @scene.Transform::translate(-source.x, -source.y)
  .then(
    @scene.Transform::scale(
      target.width / source.width,
      target.height / source.height,
    ),
  )
  .then(@scene.Transform::translate(target.x, target.y))
}

///|
/// 窗口当前的裁剪和 `device` 的交集（设备像素）。
fn device_clip(
  window : @ui.Window,
  device : @scene.Bounds,
) -> @scene.ContentMask {
  window
  .transform()
  .map_mask(window.content_mask())
  .scale(window.scale())
  .intersect(window.scene().clip())
  .intersect(@scene.ContentMask::new(device))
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
    window.with_shared_scope(self.snapshot.scope, () => {
      child.prepaint_offset(bounds, 0, 0, window)
    })
  }
}

///|
impl @ui.Element for PageLayer with fn paint(self, bounds, window) {
  let scene = window.scene()
  let mark = scene.mark()
  let device = device_bounds(window, bounds)
  let source = match self.child {
    Some(child) => {
      let recording = window.capture_paint(() => child.paint(window))
      self.snapshot.frame = Some((recording, device))
      if self.x == 0 && self.y == 0 {
        return
      }
      device
    }
    None => {
      guard self.snapshot.frame is Some((recording, source)) else { return }
      window.replay_recording(recording, without=self.flying)
      source
    }
  }
  if source.is_empty() {
    return
  }
  let target = @scene.Bounds::new(
    device.x + self.x * device.width,
    device.y + self.y * device.height,
    device.width,
    device.height,
  )
  scene.transform_since(
    mark,
    placement(source, target),
    device_clip(window, device),
  )
}

///|
/// 两页里都有的共享元素。
fn shared_tags(front : PageSnapshot, below : PageSnapshot) -> Array[String] {
  guard front.frame is Some((front, _)) && below.frame is Some((below, _)) else {
    return []
  }
  let tags = []
  for mark in front.shared_elements() {
    if !tags.contains(mark.tag) &&
      below.shared_elements().iter().any(other => other.tag == mark.tag) {
      tags.push(mark.tag)
    }
  }
  tags
}

///|
/// 转场时画在两页上面的共享元素：`progress` 是 0 时在下面那页的位置，1 时在上面那页
/// 的位置。两页的内容叠化：下面那页的打底，上面那页的按进度盖上来，所以两头都和停下时
/// 的样子一致。各自等比缩放到盖满此刻的范围，多出的裁掉。
priv struct FlightLayer {
  front : PageSnapshot
  below : PageSnapshot
  flying : Array[String]
  progress : Float
}

///|
impl @ui.Element for FlightLayer with fn request_layout(_self, window) {
  window.request_layout(@ui.div().size_full().style(), [])
}

///|
impl @ui.Element for FlightLayer with fn prepaint(_self, _bounds, _window) {

}

///|
impl @ui.Element for FlightLayer with fn paint(self, bounds, window) {
  guard self.front.frame is Some((front, front_source)) &&
    self.below.frame is Some((below, below_source)) &&
    !front_source.is_empty() &&
    !below_source.is_empty() else {
    return
  }
  let device = device_bounds(window, bounds)
  let clip = device_clip(window, device)
  let front_placement = placement(front_source, device)
  let below_placement = placement(below_source, device)
  let scene = window.scene()
  let find = (recording : @ui.PaintRecording, tag : String) => {
    recording.shared_elements().iter().find_first(mark => mark.tag == tag)
  }
  for tag in self.flying {
    guard find(front, tag) is Some(to) && find(below, tag) is Some(from) else {
      continue
    }
    let front_home = front_placement.map_bounds(to.bounds)
    let below_home = below_placement.map_bounds(from.bounds)
    let visible = @ui.interpolate(below_home, front_home, self.progress)
    let mask = @scene.ContentMask::new(
      visible,
      corner_radii=@scene.Corners::all(
        from.radius + (to.radius - from.radius) * self.progress,
      ),
    )
    let draw = (
      recording : @ui.PaintRecording,
      placement : @scene.Transform,
      home : @scene.Bounds,
    ) => {
      let mark = scene.mark()
      window.replay_shared(recording, tag, self.flying)
      scene.transform_since(
        mark,
        placement.then(@ui.cover_transform(home, visible)),
        clip.intersect(mask),
      )
    }
    draw(below, below_placement, below_home)
    window.with_group_opacity(self.progress, () => {
      draw(front, front_placement, front_home)
    })
  }
}
