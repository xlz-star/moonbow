// 动画只跟随视口附近的行。位移在内容坐标里计算，滚动照常直接改变整组行的位置。

///|
let list_item_transition : @ui.Transition = @ui.Transition::new(250.0)

///|
fn list_item_fade(item : @ui.Div, t : Float) -> @ui.Div {
  item.opacity(t)
}

///|
fn list_motion_enabled(policy : @ui.Transition, window : @ui.Window) -> Bool {
  policy.duration > 0 &&
  (!window.app().reduce_motion() || policy.reduced_motion is Continue)
}

///|
priv struct VirtualListMotion {
  mut rows : Map[String, VirtualRow]
  mut spare : Map[String, VirtualRow]
  mut start : Int32
  mut end : Int32
  mut count : Int32
  mut scroll : Float
  // 按内容定高时，最后几行淡出前不能把它们裁掉。
  mut exiting : Bool
}

///|
fn VirtualListMotion::new(count~ : Int32 = -1) -> VirtualListMotion {
  {
    rows: Map([]),
    spare: Map([]),
    start: 0,
    end: 0,
    count,
    scroll: 0,
    exiting: false,
  }
}

///|
priv struct VirtualRow {
  root : @ui.LayoutRoot
  mut index : Int32
  mut height : Float
  // 目标位置和最近一次实际画出的位置，都不含滚动偏移。
  mut origin : Float
  mut y : Float
  mut movement : @ui.TransitionState?
  mut distance : Float
  mut lift_from : Float
  mut lift : Float
  mut presence : @ui.TransitionState?
  mut leaving : Bool
  // 只留图元和录制时的坐标系。业务元素、事件和读屏节点不会随旧行留下。
  mut frame : (@ui.PaintRecording, @scene.Transform)?
}

///|
fn virtual_transition(
  from : Float,
  policy : @ui.Transition,
  window : @ui.Window,
) -> @ui.TransitionState {
  let state = @ui.TransitionState::new()
  state.sample(from, policy, window) |> ignore
  state
}

///|
fn VirtualRow::new(
  index : Int32,
  origin : Float,
  height : Float,
  enter : Bool,
  policy : @ui.Transition,
  window : @ui.Window,
) -> VirtualRow {
  {
    root: @ui.LayoutRoot::new(),
    index,
    height,
    origin,
    y: origin,
    movement: None,
    distance: 0,
    lift_from: 0,
    lift: 0,
    presence: if enter {
      Some(virtual_transition(0, policy, window))
    } else {
      None
    },
    leaving: false,
    frame: None,
  }
}

///|
// 行高、间距变化直接反映在目标上，不影响已有的偏移。
fn VirtualRow::place(
  self : VirtualRow,
  index : Int32,
  origin : Float,
  height : Float,
  clamped : Float,
  policy : @ui.Transition,
  window : @ui.Window,
) -> Unit {
  if window.app().reduce_motion() {
    self.movement = None
    self.distance = 0
    self.lift = 0
  } else if self.leaving ||
    clamped > 0 ||
    (self.index != index && self.origin != origin) {
    self.distance = self.y - clamped - origin
    self.lift_from = self.lift
    self.movement = Some(virtual_transition(self.distance, policy, window))
  }
  self.index = index
  self.height = height
  self.origin = origin
  self.leaving = false
  self.y = origin
  if self.movement is Some(state) {
    let sample = state.sample(0.0F, policy, window)
    if sample.status is (Running | Delayed) {
      let offset = sample.value
      self.y += offset
      // 与 animated_list 一样，在离开和靠近目标的四分之一行高内升降。
      let range = height.max(1.0) * 0.25
      let gone = ((self.distance - offset).abs() / range).min(1.0)
      self.lift = (self.lift_from + (1 - self.lift_from) * gone).min(
        offset.abs() / range,
      )
    } else {
      self.movement = None
      self.distance = 0
      self.lift = 0
    }
  }
}

///|
// 进退共用一个过渡。淡入中删除或淡出中重新出现时，从当前进度反向播放。
fn VirtualRow::progress(
  self : VirtualRow,
  policy : @ui.Transition,
  window : @ui.Window,
) -> Float {
  guard self.presence is Some(state) else { return 1 }
  let target : Float = if self.leaving { 0 } else { 1 }
  let sample = state.sample(target, policy, window)
  if sample.status is (Idle | Finished) {
    self.presence = None
    return target
  }
  sample.value
}

///|
// 活行画完立即录制；退场时只回放这段绘制，不按已经失效的下标重新取数据。
priv struct VirtualRowLayer {
  row : VirtualRow
  child : @ui.AnyElement?
  x : Float
  y : Float
}

///|
impl @ui.Element for VirtualRowLayer with fn request_layout(self, window) {
  match self.child {
    Some(child) => child.request_layout(window)
    None => window.request_layout(@ui.div().size_full().style(), [])
  }
}

///|
impl @ui.Element for VirtualRowLayer with fn prepaint(self, bounds, window) {
  if self.child is Some(child) {
    child.prepaint_offset(bounds, 0, 0, window)
  }
}

///|
impl @ui.Element for VirtualRowLayer with fn paint(self, bounds, window) {
  let scene = window.scene()
  let opacity = scene.opacity()
  if opacity <= 0 {
    if self.child is Some(child) {
      child.paint(window)
      self.row.frame = None
    }
    return
  }
  let scale = window.scale()
  let transform = @scene.Transform::translate(self.x, self.y)
    .then(window.transform())
    .then(@scene.Transform::scale(scale, scale))
  // 回放不会再乘当前透明度。把外层透明度留在录制外，进场中途退场也只乘一次。
  if opacity < 1 {
    scene.set_opacity(1)
  }
  scene.with_group_opacity(opacity, () => {
    let mark = scene.mark()
    match self.child {
      Some(child) => {
        child.paint(window)
        self.row.frame = Some((window.record_paint(mark), transform))
      }
      None => {
        guard self.row.frame is Some((frame, source)) else { return }
        guard source.inverse() is Some(inverse) else { return }
        window.replay_recording(frame)
        scene.transform_since(
          mark,
          inverse.then(transform),
          device_clip(window, device_bounds(window, bounds)),
        )
      }
    }
  })
  if opacity < 1 {
    scene.set_opacity(opacity)
  }
}

///|
fn VirtualListAnimation::motion_row(
  self : VirtualListAnimation,
  row : VirtualRow,
  key : String,
  child : @ui.AnyElement?,
  progress : Float,
  left : Float,
  top : Float,
  width : Float,
  window : @ui.Window,
) -> @ui.AnyElement {
  let y = top + row.y
  let layer = @ui.AnyElement::new(VirtualRowLayer::{ row, child, x: left, y, })
  let build = () => {
    let item = @ui.div().id(key).size_full().child(layer)
    let item = if progress < 1 { (self.effect)(item, progress) } else { item }
    let item = if row.lift > 0 && self.moving is Some(moving) {
      moving(item, row.lift)
    } else {
      item
    }
    item.into_any()
  }
  let element = if row.leaving { window.inert_element(build) } else { build() }
  element.layout_as_root(
    row.root,
    Definite(width),
    Definite(row.height),
    window,
  )
  |> ignore
  element.prepaint_at(left, y, window)
  element
}

///|
fn VirtualListAnimation::motion_items(
  self : VirtualListAnimation,
  motion : VirtualListMotion,
  layout : ItemSizeLayout,
  start : Int32,
  elements : Array[@ui.AnyElement],
  left : Float,
  top : Float,
  width : Float,
  scroll : Float,
  viewport : Float,
  clamped : Float,
  held : Bool,
  window : @ui.Window,
) -> Array[@ui.AnyElement] {
  let count = layout.sizes.length()
  let end = start + elements.length()
  let policy = self.transition
  let previous = motion.rows
  let next = motion.spare
  let still = []
  let moving : Array[(Float, Int32, @ui.AnyElement)] = []
  for i, child in elements {
    let index = start + i
    let id = (self.key)(index)
    let origin = layout.origins[index]
    let height = layout.sizes[index]
    let row = match previous.get(id) {
      Some(row) => {
        row.place(index, origin, height, clamped, policy, window)
        row
      }
      None => {
        // 只有上次也能看见的位置，或在看得见的末尾追加的项才进场。
        let enter = motion.count >= 0 &&
          index >= motion.start &&
          (
            index < motion.end ||
            (motion.end == motion.count && count > motion.count)
          )
        VirtualRow::new(index, origin, height, enter, policy, window)
      }
    }
    next[id] = row
    let element = self.motion_row(
      row,
      id,
      Some(child),
      row.progress(policy, window),
      left,
      top,
      width,
      window,
    )
    if row.distance != 0 {
      moving.push((row.distance.abs(), index, element))
    } else {
      still.push(element)
    }
  }
  let exits = []
  for id, row in previous {
    if next.contains(id) || row.frame is None {
      continue
    }
    if !row.leaving {
      // 视口收窄、行高变化和滚动都可能让原来的行离开构建范围。
      if row.index < start || (row.index >= end && end < count) {
        continue
      }
      if row.presence is None {
        row.presence = Some(virtual_transition(1, policy, window))
      }
      row.leaving = true
      row.movement = None
    }
    row.y -= clamped
    if row.y + row.height <= scroll || row.y >= scroll + viewport {
      continue
    }
    let t = row.progress(policy, window)
    if row.presence is None {
      continue
    }
    next[id] = row
    exits.push(self.motion_row(row, id, None, t, left, top, width, window))
  }
  let cleared = count == 0 && !previous.is_empty()
  previous.clear()
  motion.rows = next
  motion.spare = previous
  motion.start = start
  motion.end = end
  motion.scroll = scroll
  motion.count = count
  motion.exiting = !exits.is_empty()
  // 布局和高层的空状态判断都早于本次预绘制，退完再画一帧收回占位。
  if !motion.exiting && (cleared || held) {
    window.request_animation_frame()
  }
  // 预绘制保留原顺序（包括读屏），只调整绘制顺序，按整段位移排序。
  if !moving.is_empty() {
    moving.sort_by((a, b) => {
      let distance = a.0.compare(b.0)
      if distance == 0 {
        a.1.compare(b.1)
      } else {
        distance
      }
    })
    for entry in moving {
      still.push(entry.2)
    }
  }
  if exits.is_empty() {
    return still
  }
  exits.append(still)
  exits
}
