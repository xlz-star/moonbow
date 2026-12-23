// 多指手势：宿主把原始触点（按编号区分的按下、移动、抬起、取消）交给
// `Window::dispatch_pointer`，框架在这里识别捏合缩放、旋转、平移（带速度）和双指
// 轻点，再分发给元素上登记的 `Div::on_pinch`、`on_rotate`、`on_pan`、
// `on_two_finger_tap`。
//
// 竞争规则参照 Flutter 的 `GestureArena` 和 UIKit：
// - 第一根手指落下时，按命中测试收集最内层到最外层带多指处理器的元素（候选）。
//   之后落下的手指只加入包含它的候选，两根手指必须落在同一个候选里才能触发它。
// - 同一种手势只有一个胜出者：按从内到外的顺序，第一个越过阈值的候选接受，
//   外层的同类手势随之落败。不同种类的手势可以同时识别（捏合、旋转、双指平移
//   共用同一对触点，地图、图片查看器靠它）。
// - 第二根手指落下时取消单指的轻点、按压、`on_touch` 捕获和待开始的拖放，宿主
//   也要取消自己的单指识别；`dispatch_pointer` 的返回值就是这个信号。
// - 单指 `on_pan` 越过阈值后同样接管整个触摸序列。已经开始的返回手势、面板拖动
//   和宿主的单指滚动先到先得：它们开始后，新的手势不再启动；多指手势接管后，
//   `dispatch_back` 和 `dispatch_vertical_pan` 不再开始。
// - `on_pan` 限定了 `axis` 时，越过阈值的那一刻看位移以哪个方向为主：不符就放弃，把手势
//   留给外层或宿主的滚动，触点数变化之前不再识别。

///|
/// 触点阶段。
#derive(Eq, Debug)
pub(all) enum PointerPhase {
  Down
  Move
  Up
  /// 系统取消：来电、手势被系统抢走等。取消任何一个触点就取消整个触摸序列。
  Cancel
}

///|
/// 宿主传来的原始触点事件。
#derive(Eq, Debug)
pub(all) struct PointerEvent {
  /// 触点编号：同一时刻唯一，抬起后可以复用
  id : Int32
  phase : PointerPhase
  /// 窗口逻辑像素
  position : Point
  /// 事件时间（毫秒），只要求单调递增，用来估计速度
  time : Double
  /// 同一次系统回调里有几个触点同时移动时，除最后一个外都填 `true`：先只更新
  /// 位置，最后一个 `more` 为 `false` 的移动到达时统一识别，避免中间状态
  /// （一根手指动了、另一根还没动）触发误判。单个触点的事件填 `false`
  more : Bool
}

///|
/// 捏合缩放。`scale` 是从手势开始累计的缩放比（大于 1 为放大，手指张开）；
/// 触点数变化时从当前比例接着算，不会跳变。
#derive(Eq, Debug)
pub(all) enum PinchEvent {
  /// `focal` 是触点的质心
  Begin(focal~ : Point)
  /// `step` 是相对上一次回调的比例，连乘就是 `scale`
  Update(scale~ : Float, step~ : Float, focal~ : Point)
  /// `velocity` 是缩放比每秒的变化量
  End(scale~ : Float, velocity~ : Float)
  Cancel
}

///|
/// 旋转。角度是弧度，顺时针（屏幕坐标里 y 向下）为正。
#derive(Eq, Debug)
pub(all) enum RotateEvent {
  Begin(focal~ : Point)
  /// `angle` 是从手势开始累计的旋转角，`step` 是相对上一次回调的增量
  Update(angle~ : Float, step~ : Float, focal~ : Point)
  /// `velocity` 是每秒的弧度
  End(angle~ : Float, velocity~ : Float)
  Cancel
}

///|
/// 平移。位置是触点的质心，单位是逻辑像素。
#derive(Eq, Debug)
pub(all) enum PanEvent {
  /// `position` 是越过阈值时手指的起点（落下的位置），`pointers` 是触点数
  Begin(position~ : Point, pointers~ : Int32)
  /// `delta` 是相对上一次回调的位移，`total` 是从手势开始累计的位移（含越过
  /// 阈值之前走过的距离）
  Update(position~ : Point, delta~ : Point, total~ : Point, pointers~ : Int32)
  /// `velocity` 是松手时每秒的位移，用于接着做惯性滑动
  End(velocity~ : Point, pointers~ : Int32)
  Cancel
}

///|
/// 平移超过这个距离（逻辑像素）才算开始，和 UIKit 的平移阈值相近。
pub let pan_slop : Float = 10.0

///|
/// 两指间距变化超过这个距离才算开始捏合。
pub let pinch_slop : Float = 8.0

///|
/// 旋转的弧长（半个间距乘旋转角）超过这个距离才算开始旋转。
pub let rotate_slop : Float = 8.0

///|
/// 双指轻点：每根手指的位移不能超过这个距离。
pub let tap_slop : Float = 10.0

///|
/// 双指轻点：从第一根手指落下到最后一根抬起不能超过这个时间（毫秒）。
pub let two_finger_tap_timeout : Double = 500.0

///|
/// 计算速度只看最近这段时间（毫秒）的样本。手指停住超过这个时间再抬起，
/// 速度为零。
let velocity_window : Double = 100.0

///|
priv struct PanTarget {
  min : Int32
  max : Int32
  /// 只认以这个方向为主的位移
  axis : Axis?
  listener : (PanEvent, Window, App) -> Unit
}

///|
/// 从 `from` 到 `to` 的位移以另一个方向为主。
fn PanTarget::crosses(self : PanTarget, from : Point, to : Point) -> Bool {
  let dx = (to.x - from.x).abs()
  let dy = (to.y - from.y).abs()
  match self.axis {
    None => false
    Some(Horizontal) => dy > dx
    Some(Vertical) => dx > dy
  }
}

///|
/// 元素上登记的多指手势处理器。
priv struct MultiHandlers {
  mut pinch : ((PinchEvent, Window, App) -> Unit)?
  mut rotate : ((RotateEvent, Window, App) -> Unit)?
  mut pan : PanTarget?
  mut two_tap : ((Point, Window, App) -> Unit)?
}

///|
priv struct MultiTarget {
  /// 全局元素编号：重绘后按它找回同一个元素，换用最新的处理器
  id : String
  handlers : MultiHandlers
  /// 子命中区域的数量：子项可以挡住下面的兄弟，但不挡住自己的祖先
  children : Int32
}

///|
fn MultiHandlers::new() -> MultiHandlers {
  { pinch: None, rotate: None, pan: None, two_tap: None, }
}

///|
/// 捏合缩放：两根以上的手指落在元素上并拉开或合拢。
pub fn Div::on_pinch(
  self : Div,
  listener : (PinchEvent, Window, App) -> Unit,
) -> Div {
  self.multi_handlers().pinch = Some(listener)
  self
}

///|
/// 旋转：两根以上的手指落在元素上并绕质心转动。
pub fn Div::on_rotate(
  self : Div,
  listener : (RotateEvent, Window, App) -> Unit,
) -> Div {
  self.multi_handlers().rotate = Some(listener)
  self
}

///|
/// 平移。默认单指，和宿主的滚动竞争：越过 `pan_slop` 后元素接管，宿主不再滚动。
/// `min_pointers`、`max_pointers` 限定触点数，例如 `min_pointers=2, max_pointers=2`
/// 是双指平移；触点数超出范围时平移结束，回到范围内重新开始。
/// 给了 `axis` 时只接以这个方向为主的拖动，另一个方向留给页面滚动。可滚动页面里的
/// 横滑控件（轮播、图表）要写 `axis=Horizontal`，否则从它上面竖滑时页面不动。
pub fn Div::on_pan(
  self : Div,
  listener : (PanEvent, Window, App) -> Unit,
  min_pointers~ : Int32 = 1,
  max_pointers~ : Int32 = 1,
  axis? : Axis,
) -> Div {
  let min = min_pointers.max(1)
  self.multi_handlers().pan = Some({
    min,
    max: max_pointers.max(min),
    axis,
    listener,
  })
  self
}

///|
/// 双指轻点：两根手指几乎同时落下、基本不动、很快抬起。参数是两个落点的中点。
pub fn Div::on_two_finger_tap(
  self : Div,
  listener : (Point, Window, App) -> Unit,
) -> Div {
  self.multi_handlers().two_tap = Some(listener)
  self
}

///|
fn Div::multi_handlers(self : Div) -> MultiHandlers {
  let ia = self.ia()
  match ia.multi {
    Some(handlers) => handlers
    None => {
      let handlers = MultiHandlers::new()
      ia.multi = Some(handlers)
      handlers
    }
  }
}

// ---- 速度估计 ----

///|
/// 最近一小段时间内的样本，按最小二乘法拟合直线求斜率。
priv struct Track {
  times : Array[Double]
  values : Array[Float]
}

///|
fn Track::new() -> Track {
  { times: [], values: [], }
}

///|
fn Track::clear(self : Track) -> Unit {
  self.times.clear()
  self.values.clear()
}

///|
fn Track::add(self : Track, time : Double, value : Float) -> Unit {
  if !self.times.is_empty() && time < self.times[self.times.length() - 1] {
    return
  }
  self.times.push(time)
  self.values.push(value)
  let mut stale = 0
  while stale < self.times.length() - 1 &&
        time - self.times[stale] > velocity_window {
    stale += 1
  }
  if stale > 0 {
    ignore(self.times.drain(0, stale))
    ignore(self.values.drain(0, stale))
  }
}

///|
/// 每秒的变化量。样本不足或时间没有推进时为 0。
fn Track::velocity(self : Track) -> Float {
  let n = self.times.length()
  if n < 2 {
    return 0.0
  }
  let t0 = self.times[0]
  let mut sum_t = 0.0
  let mut sum_v = 0.0
  for i in 0..<n {
    sum_t += self.times[i] - t0
    sum_v += self.values[i].to_double()
  }
  let mean_t = sum_t / n.to_double()
  let mean_v = sum_v / n.to_double()
  let mut covariance = 0.0
  let mut variance = 0.0
  for i in 0..<n {
    let dt = self.times[i] - t0 - mean_t
    covariance += dt * (self.values[i].to_double() - mean_v)
    variance += dt * dt
  }
  if variance <= 0.0 {
    return 0.0
  }
  Float::from_double(covariance / variance * 1000.0)
}

// ---- 触点和候选 ----

///|
priv struct Pointer {
  id : Int32
  origin : Point
  mut position : Point
  down_time : Double
  /// 离开落点超过 `tap_slop`：不再是轻点
  mut wandered : Bool
}

///|
priv struct Metrics {
  focal : Point
  /// 触点到质心的平均距离的两倍：两根手指时就是间距
  span : Float
  /// 前两个触点连线的方向（弧度）；只有一个触点时为 0
  angle : Float
}

///|
/// 带多指处理器的元素和落在它里面的触点。
priv struct Candidate {
  id : String
  mut hit : Hitbox
  mut handlers : MultiHandlers
  /// 重绘后元素不在了：手势已经取消，不再处理
  mut gone : Bool
  members : Array[Pointer]
  /// 触点数最近一次变化时的度量，所有变化量都从它起算
  mut base : Metrics
  /// 之前各段累计的缩放、旋转和平移
  mut scale_acc : Float
  mut angle_acc : Float
  mut pan_acc : Point
  /// 解缠旋转角用：上一次的原始角度，和本段累计的旋转
  mut prev_angle : Float
  mut angle_seg : Float
  /// 上一次回调时的累计值
  mut last_scale : Float
  mut last_angle : Float
  mut last_focal : Point
  mut pinching : Bool
  mut rotating : Bool
  mut panning : Bool
  /// 越过阈值时方向不符 `axis`，触点数变化之前不再识别平移
  mut pan_refused : Bool
  scale_track : Track
  angle_track : Track
  focal_x : Track
  focal_y : Track
}

///|
priv struct MultiTouchState {
  pointers : Array[Pointer]
  mut candidates : Array[Candidate]
  /// 本序列里已经开始了返回手势、面板拖动或宿主滚动：不再启动新的手势
  mut blocked : Bool
  /// 框架已接管本触摸序列（第二根手指落下或手势被接受），宿主必须取消单指识别。
  /// 序列结束后仍保持，直到下一次落下，用来吞掉宿主迟到的轻点和长按
  mut muted : Bool
  /// 本序列里单指滚动已经带动内容：之后落下的手指不再启动手势
  mut scrolled : Bool
  /// 各种手势的胜出者（候选下标），-1 表示还没有
  mut pinch_owner : Int32
  mut rotate_owner : Int32
  mut pan_owner : Int32
  /// 双指轻点：序列里最多两根手指，都没走远，也没有别的手势被接受
  mut tap_valid : Bool
  /// 序列里已经有手势被接受：之后落下的手指不再算双指轻点
  mut accepted : Bool
  /// 有触点移动了还没识别（同一批里 `more` 为 `true` 的移动）
  mut pending_moves : Bool
  mut tap_peak : Int32
  mut tap_first_down : Double
  /// 序列里落下过的触点的落点，最近的在后
  tap_origins : Array[Point]
}

///|
fn MultiTouchState::new() -> MultiTouchState {
  {
    pointers: [],
    candidates: [],
    blocked: false,
    muted: false,
    scrolled: false,
    pinch_owner: -1,
    rotate_owner: -1,
    pan_owner: -1,
    tap_valid: false,
    accepted: false,
    pending_moves: false,
    tap_peak: 0,
    tap_first_down: 0.0,
    tap_origins: [],
  }
}

///|
fn MultiTouchState::pointer(self : MultiTouchState, id : Int32) -> Pointer? {
  for p in self.pointers {
    if p.id == id {
      return Some(p)
    }
  }
  None
}

///|
fn MultiTouchState::reset_sequence(self : MultiTouchState) -> Unit {
  self.pointers.clear()
  self.candidates = []
  self.blocked = false
  self.scrolled = false
  self.pinch_owner = -1
  self.rotate_owner = -1
  self.pan_owner = -1
  self.tap_valid = false
  self.accepted = false
  self.pending_moves = false
  self.tap_peak = 0
  self.tap_origins.clear()
}

///|
fn distance(a : Point, b : Point) -> Float {
  let dx = a.x - b.x
  let dy = a.y - b.y
  (dx * dx + dy * dy).sqrt()
}

///|
fn Candidate::metrics(self : Candidate) -> Metrics {
  let n = self.members.length()
  let mut sx = 0.0F
  let mut sy = 0.0F
  for p in self.members {
    sx += p.position.x
    sy += p.position.y
  }
  let count = Float::from_int(n.max(1))
  let focal : Point = { x: sx / count, y: sy / count, }
  let mut total = 0.0F
  for p in self.members {
    total += distance(p.position, focal)
  }
  let angle = if n >= 2 {
    let a = self.members[0].position
    let b = self.members[1].position
    Float::from_double(
      @math.atan2((b.y - a.y).to_double(), (b.x - a.x).to_double()),
    )
  } else {
    0.0
  }
  { focal, span: total / count * 2.0, angle, }
}

///|
/// 把角度差折回 (-π, π]。
fn wrap_angle(delta : Float) -> Float {
  let pi = Float::from_double(@math.PI)
  let mut d = delta
  while d > pi {
    d = d - 2.0 * pi
  }
  while d <= -pi {
    d = d + 2.0 * pi
  }
  d
}

///|
fn Candidate::new(
  id : String,
  hit : Hitbox,
  handlers : MultiHandlers,
) -> Candidate {
  {
    id,
    hit,
    handlers,
    gone: false,
    members: [],
    base: { focal: { x: 0.0, y: 0.0, }, span: 0.0, angle: 0.0, },
    scale_acc: 1.0,
    angle_acc: 0.0,
    pan_acc: { x: 0.0, y: 0.0, },
    prev_angle: 0.0,
    angle_seg: 0.0,
    last_scale: 1.0,
    last_angle: 0.0,
    last_focal: { x: 0.0, y: 0.0, },
    pinching: false,
    rotating: false,
    panning: false,
    pan_refused: false,
    scale_track: Track::new(),
    angle_track: Track::new(),
    focal_x: Track::new(),
    focal_y: Track::new(),
  }
}

///|
/// 触点数变化后重新取基线：已经开始的手势接着当前的累计值走，没开始的重新计阈值。
fn Candidate::rebase(self : Candidate, time : Double) -> Unit {
  let m = self.metrics()
  self.scale_acc = if self.pinching { self.last_scale } else { 1.0 }
  self.angle_acc = if self.rotating { self.last_angle } else { 0.0 }
  self.pan_acc = if self.panning {
    {
      x: self.pan_acc.x + self.last_focal.x - self.base.focal.x,
      y: self.pan_acc.y + self.last_focal.y - self.base.focal.y,
    }
  } else {
    { x: 0.0, y: 0.0, }
  }
  self.base = m
  self.prev_angle = m.angle
  self.angle_seg = 0.0
  self.last_focal = m.focal
  self.pan_refused = false
  if !self.pinching {
    self.last_scale = 1.0
    self.scale_track.clear()
  }
  if !self.rotating {
    self.last_angle = 0.0
    self.angle_track.clear()
  }
  self.focal_x.clear()
  self.focal_y.clear()
  self.focal_x.add(time, m.focal.x)
  self.focal_y.add(time, m.focal.y)
  self.scale_track.add(time, self.scale_acc)
  self.angle_track.add(time, self.angle_acc)
}

///|
/// 候选当前累计的缩放比和旋转角。
fn Candidate::scale_now(self : Candidate, m : Metrics) -> Float {
  if self.base.span <= 0.0 {
    self.scale_acc
  } else {
    self.scale_acc * m.span / self.base.span
  }
}

// ---- 窗口接口 ----

///|
/// 框架是否已接管当前触摸序列（第二根手指落下，或多指、单指平移手势被接受）。
/// 序列结束后保持到下一次落下，宿主据此丢弃自己识别的轻点、长按和滚动。
pub fn Window::pointer_claimed(self : Window) -> Bool {
  self.multi.muted
}

///|
/// 当前按着的触点数。
pub fn Window::pointer_count(self : Window) -> Int32 {
  self.multi.pointers.length()
}

///|
/// 取消全部触点：窗口失去前台、页面切换或返回手势接管时调用。已经开始的手势
/// 收到 `Cancel`。
pub fn Window::cancel_pointers(self : Window) -> Unit {
  let m = self.multi
  if m.pointers.is_empty() {
    return
  }
  self.cancel_multi()
  m.reset_sequence()
}

///|
/// 分发原始触点。返回框架是否已接管这个触摸序列：返回 `true` 时宿主必须取消自己
/// 的单指识别（轻点、长按、滚动、边缘返回），并丢弃这个序列里它已经识别出的
/// 单指手势。宿主应当先调用本方法，再决定要不要发出自己识别的手势事件。
pub fn Window::dispatch_pointer(self : Window, event : PointerEvent) -> Bool {
  self.app.update(() => {
    match event.phase {
      Down => self.pointer_down(event)
      Move => self.pointer_move(event)
      Up | Cancel => self.pointer_up(event)
    }
    self.multi.muted
  })
}

///|
/// 按命中测试收集带多指处理器的元素，从内到外。
fn Window::multi_candidates(self : Window, point : Point) -> Array[Candidate] {
  let result = []
  let mut blocked = -1
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let box = self.hitboxes[i]
    if !box.contains(point) {
      continue
    }
    if box.multi is Some(target) && i + target.children >= blocked {
      result.push(Candidate::new(target.id, box, target.handlers))
    }
    if box.occlude && blocked < 0 {
      blocked = i
    }
  }
  result
}

///|
/// 接管触摸序列：取消单指的按压和捕获。
fn Window::claim_pointers(self : Window) -> Unit {
  let m = self.multi
  if m.muted {
    return
  }
  m.muted = true
  self.cancel_touch()
  self.scroll_motion = None
  // 宿主随后发来的滚动结束会被挡下，这里替它收尾
  m.scrolled = false
  self.input_reveal.dragging = false
  self.pending_drag.clear()
  self.release_presses()
}

///|
fn Window::pointer_down(self : Window, event : PointerEvent) -> Unit {
  let m = self.multi
  guard self.active else { return }
  self.flush_moves(event.time)
  // 同一个编号重复落下：宿主丢了抬起事件，按取消旧触点处理
  if m.pointers.any(p => p.id == event.id) {
    self.cancel_multi()
    m.reset_sequence()
  }
  let pointer : Pointer = {
    id: event.id,
    origin: event.position,
    position: event.position,
    down_time: event.time,
    wandered: false,
  }
  if m.pointers.is_empty() {
    m.muted = false
    m.reset_sequence()
    // 惯性滚动可能还没停：手指落下时只看返回手势和面板拖动，
    // 宿主滚动等第二根手指落下或手势越过阈值时再看
    m.blocked = self.gestures.tracking_back || self.gestures.tracking_pan
    m.tap_first_down = event.time
    m.pointers.push(pointer)
    m.tap_origins.push(event.position)
    m.tap_peak = 1
    if !m.blocked {
      m.candidates = self.multi_candidates(event.position)
      for c in m.candidates {
        c.members.push(pointer)
        c.rebase(event.time)
      }
    }
    return
  }
  m.pointers.push(pointer)
  m.tap_origins.push(event.position)
  m.tap_peak = m.tap_peak.max(m.pointers.length())
  // 返回手势、面板拖动或宿主滚动已经先开始：新落下的手指不抢
  if m.scrolled || self.pointer_gesture_blocked() {
    m.blocked = true
  }
  // 两根及以上的手指：不论有没有处理器，都取消单指手势
  if !m.blocked {
    self.claim_pointers()
  }
  m.tap_valid = m.pointers.length() == 2 &&
    !m.blocked &&
    !m.accepted &&
    event.time - m.tap_first_down <= two_finger_tap_timeout &&
    m.tap_peak == 2 &&
    m.pointers.all(p => !p.wandered)
  if m.pointers.length() > 2 {
    m.tap_valid = false
  }
  if m.blocked {
    return
  }
  // 加入包含这根手指的候选，其余候选的触点数不变
  for i, c in m.candidates {
    if c.hit.contains(event.position) {
      self.before_count_change(c, i, c.members.length() + 1)
      c.members.push(pointer)
      c.rebase(event.time)
    }
  }
}

///|
/// 触点数将变成 `next`：已经开始但不再满足触点数的手势在这里结束。
fn Window::before_count_change(
  self : Window,
  c : Candidate,
  index : Int32,
  next : Int32,
) -> Unit {
  if c.pinching && next < 2 {
    self.end_pinch(c, index)
  }
  if c.rotating && next < 2 {
    self.end_rotate(c, index)
  }
  if c.panning &&
    c.handlers.pan is Some(cfg) &&
    (next < cfg.min || next > cfg.max) {
    self.end_pan(c, index, next_count=next)
  }
}

///|
fn Window::end_pinch(self : Window, c : Candidate, index : Int32) -> Unit {
  c.pinching = false
  if self.multi.pinch_owner == index {
    self.multi.pinch_owner = -1
  }
  if c.handlers.pinch is Some(listener) {
    listener(
      End(scale=c.last_scale, velocity=c.scale_track.velocity()),
      self,
      self.app,
    )
  }
  c.scale_acc = 1.0
}

///|
fn Window::end_rotate(self : Window, c : Candidate, index : Int32) -> Unit {
  c.rotating = false
  if self.multi.rotate_owner == index {
    self.multi.rotate_owner = -1
  }
  if c.handlers.rotate is Some(listener) {
    listener(
      End(angle=c.last_angle, velocity=c.angle_track.velocity()),
      self,
      self.app,
    )
  }
  c.angle_acc = 0.0
}

///|
fn Window::end_pan(
  self : Window,
  c : Candidate,
  index : Int32,
  next_count~ : Int32,
) -> Unit {
  c.panning = false
  if self.multi.pan_owner == index {
    self.multi.pan_owner = -1
  }
  if c.handlers.pan is Some(cfg) {
    (cfg.listener)(
      End(
        velocity={ x: c.focal_x.velocity(), y: c.focal_y.velocity(), },
        pointers=next_count,
      ),
      self,
      self.app,
    )
  }
  c.pan_acc = { x: 0.0, y: 0.0, }
}

///|
fn Window::pointer_move(self : Window, event : PointerEvent) -> Unit {
  let m = self.multi
  guard m.pointer(event.id) is Some(pointer) else { return }
  pointer.position = event.position
  if distance(pointer.position, pointer.origin) > tap_slop {
    pointer.wandered = true
    m.tap_valid = false
  }
  m.pending_moves = true
  if event.more {
    return
  }
  self.flush_moves(event.time)
}

///|
/// 把已经更新的触点位置交给各候选识别。
fn Window::flush_moves(self : Window, time : Double) -> Unit {
  let m = self.multi
  if !m.pending_moves {
    return
  }
  m.pending_moves = false
  if m.blocked {
    return
  }
  for i, c in m.candidates {
    if !c.gone && !c.members.is_empty() {
      self.update_candidate(c, i, time)
    }
  }
}

///|
fn Window::update_candidate(
  self : Window,
  c : Candidate,
  index : Int32,
  time : Double,
) -> Unit {
  let m = self.multi
  let count = c.members.length()
  let now = c.metrics()
  c.focal_x.add(time, now.focal.x)
  c.focal_y.add(time, now.focal.y)
  let scale = c.scale_now(now)
  c.scale_track.add(time, scale)
  let step = wrap_angle(now.angle - c.prev_angle)
  c.angle_seg += step
  c.prev_angle = now.angle
  let angle = c.angle_acc + c.angle_seg
  c.angle_track.add(time, angle)
  // 平移
  if c.handlers.pan is Some(cfg) &&
    count >= cfg.min &&
    count <= cfg.max &&
    (m.pan_owner < 0 || m.pan_owner == index) {
    let moved = distance(now.focal, c.base.focal)
    if !c.panning {
      if moved > pan_slop && !c.pan_refused && !self.pointer_gesture_blocked() {
        if cfg.crosses(c.base.focal, now.focal) {
          c.pan_refused = true
        } else {
          c.panning = true
          m.pan_owner = index
          self.accept_gesture()
          let origin = c.base.focal
          (cfg.listener)(Begin(position=origin, pointers=count), self, self.app)
          c.last_focal = origin
          self.emit_pan(c, cfg, now, count)
        }
      }
    } else {
      self.emit_pan(c, cfg, now, count)
    }
  }
  // 捏合
  if c.handlers.pinch is Some(listener) &&
    count >= 2 &&
    (m.pinch_owner < 0 || m.pinch_owner == index) {
    if !c.pinching {
      if (now.span - c.base.span).abs() > pinch_slop {
        c.pinching = true
        m.pinch_owner = index
        self.accept_gesture()
        listener(Begin(focal=now.focal), self, self.app)
        c.last_scale = c.scale_acc
        self.emit_pinch(c, listener, now, scale)
      }
    } else {
      self.emit_pinch(c, listener, now, scale)
    }
  }
  // 旋转
  if c.handlers.rotate is Some(listener) &&
    count >= 2 &&
    (m.rotate_owner < 0 || m.rotate_owner == index) {
    if !c.rotating {
      if (angle - c.angle_acc).abs() * c.base.span / 2.0 > rotate_slop {
        c.rotating = true
        m.rotate_owner = index
        self.accept_gesture()
        listener(Begin(focal=now.focal), self, self.app)
        c.last_angle = c.angle_acc
        self.emit_rotate(c, listener, now, angle)
      }
    } else {
      self.emit_rotate(c, listener, now, angle)
    }
  }
}

///|
fn Window::emit_pan(
  self : Window,
  c : Candidate,
  cfg : PanTarget,
  now : Metrics,
  count : Int32,
) -> Unit {
  let delta : Point = {
    x: now.focal.x - c.last_focal.x,
    y: now.focal.y - c.last_focal.y,
  }
  if delta.x == 0.0 && delta.y == 0.0 && c.last_focal != c.base.focal {
    return
  }
  c.last_focal = now.focal
  (cfg.listener)(
    Update(
      position=now.focal,
      delta~,
      total={
        x: c.pan_acc.x + now.focal.x - c.base.focal.x,
        y: c.pan_acc.y + now.focal.y - c.base.focal.y,
      },
      pointers=count,
    ),
    self,
    self.app,
  )
}

///|
fn Window::emit_pinch(
  self : Window,
  c : Candidate,
  listener : (PinchEvent, Window, App) -> Unit,
  now : Metrics,
  scale : Float,
) -> Unit {
  if scale == c.last_scale {
    return
  }
  let step = if c.last_scale == 0.0F { 1.0F } else { scale / c.last_scale }
  c.last_scale = scale
  listener(Update(scale~, step~, focal=now.focal), self, self.app)
}

///|
fn Window::emit_rotate(
  self : Window,
  c : Candidate,
  listener : (RotateEvent, Window, App) -> Unit,
  now : Metrics,
  angle : Float,
) -> Unit {
  if angle == c.last_angle {
    return
  }
  let step = angle - c.last_angle
  c.last_angle = angle
  listener(Update(angle~, step~, focal=now.focal), self, self.app)
}

///|
fn Window::pointer_up(self : Window, event : PointerEvent) -> Unit {
  let m = self.multi
  self.flush_moves(event.time)
  guard m.pointer(event.id) is Some(pointer) else { return }
  if event.phase is Cancel {
    self.cancel_multi()
    m.reset_sequence()
    return
  }
  pointer.position = event.position
  if !m.blocked {
    for i, c in m.candidates {
      if c.members.any(p => p.id == event.id) {
        self.update_candidate(c, i, event.time)
      }
    }
    for i, c in m.candidates {
      if c.members.any(p => p.id == event.id) {
        self.before_count_change(c, i, c.members.length() - 1)
        c.members.retain(p => p.id != event.id)
        // 手势已经开始且还满足触点数的，接着算；其余重新取基线
        c.rebase(event.time)
      }
    }
  }
  m.pointers.retain(p => p.id != event.id)
  if m.pointers.is_empty() {
    let tap = m.tap_valid &&
      m.tap_peak == 2 &&
      event.time - m.tap_first_down <= two_finger_tap_timeout
    let origins = m.tap_origins.copy()
    let candidates = m.candidates
    m.reset_sequence()
    if tap && origins.length() == 2 {
      let center : Point = {
        x: (origins[0].x + origins[1].x) / 2.0,
        y: (origins[0].y + origins[1].y) / 2.0,
      }
      // 两个落点都在其中的、最内层的元素
      for c in candidates {
        if c.handlers.two_tap is Some(listener) &&
          c.hit.contains(origins[0]) &&
          c.hit.contains(origins[1]) {
          listener(center, self, self.app)
          break
        }
      }
    }
  }
}

///|
/// 取消已经开始的手势。
fn Window::cancel_multi(self : Window) -> Unit {
  for c in self.multi.candidates {
    self.cancel_candidate(c)
  }
}

///|
/// 返回手势、面板拖动或宿主的单指滚动已经开始：新的单指手势不能再抢。
fn Window::pointer_gesture_blocked(self : Window) -> Bool {
  self.gestures.tracking_back ||
  self.gestures.tracking_pan ||
  self.scroll_motion is Some(_)
}

///|
/// 一个手势被接受：别的手势和轻点落败，框架接管整个触摸序列。
fn Window::accept_gesture(self : Window) -> Unit {
  self.multi.accepted = true
  self.multi.tap_valid = false
  self.claim_pointers()
}

///|
/// 重绘后元素树可能变了：候选元素这一帧还在就保留，没有了就取消它的手势。
/// 候选按全局元素编号配对，和 `refresh_touch` 一致。
fn Window::refresh_multi(self : Window) -> Unit {
  let m = self.multi
  for c in m.candidates {
    if c.gone {
      continue
    }
    let mut found = false
    for box in self.hitboxes {
      if box.multi is Some(target) && target.id == c.id {
        c.hit = box
        c.handlers = target.handlers
        found = true
        break
      }
    }
    if !found {
      // 元素不在了：已经开始的手势取消，后面的触点事件不再交给它
      c.gone = true
      self.cancel_candidate(c)
      c.members.clear()
    }
  }
}

///|
fn Window::cancel_candidate(self : Window, c : Candidate) -> Unit {
  if c.pinching {
    c.pinching = false
    if c.handlers.pinch is Some(listener) {
      listener(Cancel, self, self.app)
    }
  }
  if c.rotating {
    c.rotating = false
    if c.handlers.rotate is Some(listener) {
      listener(Cancel, self, self.app)
    }
  }
  if c.panning {
    c.panning = false
    if c.handlers.pan is Some(cfg) {
      (cfg.listener)(Cancel, self, self.app)
    }
  }
}
