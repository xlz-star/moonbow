// 滚动回弹，移植自 gpui-kit 的 `scroll_bounce.rs`（Apache-2.0）：包住一个纵向的
// 滚动区域，触控板拖过上下边缘时把内容拉出来一点，松手以后沿弹簧回到原位；惯性
// 滚动撞到边缘时按速度抛出去再回来。表格、列表和下拉框的列表都用它。
//
// 只有绘制时的位移：滚动区域的逻辑偏移一直在范围内，拉出去的部分在预绘制时加上
// （`AnyElement::prepaint_offset`），不改布局样式，回弹的每一帧都不重新布局。回弹
// 由定时重绘推进，时间取应用时钟。手指的输入按手势阶段分出按下、移动、抬起，不带
// 阶段的数据包是惯性滚动或者鼠标。
//
// 嵌套的滚动区域里，鼠标下最里面的回弹元素拿下整个手势：滚到头也在那里回弹，
// 不把剩下的交给外面。
//
// 和 gpui-kit 的不同：
// - 时间都用应用时钟（毫秒），测试里可以换假时钟；gpui-kit 不接管滚轮的模式用
//   真实时间；
// - 关掉回弹的 `ScrollBounce` 照样滚里面的区域，只是不拉出边缘；滚到头不拦，
//   把滚轮交给外层。gpui-kit 里它到头也拦住滚轮，不给外面的区域；
// - 没有滚动键（`ScrollKey`）和虚拟列表的滚轮认领（`paint_scroll_claim`）：没包回弹
//   的虚拟列表滚到头时同样把滚轮交给外层，gpui-kit 里它自己拦住；

///|
/// 回弹的运动参数（gpui-kit 的 `ScrollBounceMotion`）：拖动时边缘跟着走出多少，
/// 松手以后多快回来。这里只负责拉出和回弹，手感由调用方定。默认调到触屏平台上像
/// `UIScrollView`，别处像 `NSScrollView`。
pub struct ScrollBounceMotion {
  priv mut tracking : Float
  /// 回弹的时间尺度（毫秒）
  priv mut response : Double
  priv mut max_stretch : Float?
}

///|
/// 这个平台的默认参数（gpui-kit 的 `ScrollBounceMotion::default`）。触屏平台上像
/// `UIScrollView`，那一套用 `ScrollBounceMotion::touch` 取。其余平台的输入是触控板，
/// 加速以后的位移远比手指走过的长，所以默认值是在 macOS 上照 `NSScrollView` 量的：
/// 边缘跟着走过的大约 0.075，回弹按每秒 12.5 衰减，最多出去 36 像素。AppKit 按没有
/// 加速的位移拉伸，GPUI 拿不到它。上限让一次重扫也只有 Finder 那么长。
pub fn ScrollBounceMotion::new() -> ScrollBounceMotion {
  { tracking: 0.075, response: 502.655, max_stretch: Some(36.0), }
}

///|
/// 触屏平台（iOS、Android）的默认参数：边缘一开始跟着手指走过的 0.55，回弹慢一些，
/// 位移只以视口高度为界（不是 UIKit 的常数）。
pub fn ScrollBounceMotion::touch() -> ScrollBounceMotion {
  { tracking: 0.55, response: 524.0, max_stretch: None, }
}

///|
/// 一开始边缘跟着手指走过的几分之几。边缘越靠近视口高度跟得越少，永远到不了它。
/// 跟踪和回弹互不影响：放慢回弹不改变手指的感觉。不是有限的正数就中止。
pub fn ScrollBounceMotion::with_tracking(
  self : ScrollBounceMotion,
  tracking : Float,
) -> ScrollBounceMotion {
  if !(tracking.is_finite() && tracking > 0.0) {
    abort("回弹的 tracking 必须是有限的正数")
  }
  self.tracking = tracking
  self
}

///|
/// 松手以后回弹的时间尺度（毫秒）。读法同弹簧的 `response`：没有阻尼时一次完整
/// 振荡的周期，是感受回弹快慢的尺度，不是停下来的时刻。回弹是临界阻尼的，不会
/// 越过边缘；0 时立刻弹回。
pub fn ScrollBounceMotion::with_response(
  self : ScrollBounceMotion,
  response : Double,
) -> ScrollBounceMotion {
  self.response = response
  self
}

///|
/// 边缘最多出去多远（像素），拉出去和抛出去都算。越靠近它跟得越慢，不是到了它
/// 再停住。不是有限的正数就中止。
pub fn ScrollBounceMotion::with_max_stretch(
  self : ScrollBounceMotion,
  max_stretch : Float,
) -> ScrollBounceMotion {
  if !(max_stretch.is_finite() && max_stretch > 0.0) {
    abort("回弹的 max_stretch 必须是有限的正数")
  }
  self.max_stretch = Some(max_stretch)
  self
}

///|
/// 一开始边缘跟着手指走过的几分之几。
pub fn ScrollBounceMotion::tracking(self : ScrollBounceMotion) -> Float {
  self.tracking
}

///|
/// 松手以后回弹的时间尺度（毫秒）。
pub fn ScrollBounceMotion::response(self : ScrollBounceMotion) -> Double {
  self.response
}

///|
/// 边缘最多出去多远；只用视口高度作界时为 `None`。
pub fn ScrollBounceMotion::max_stretch(self : ScrollBounceMotion) -> Float? {
  self.max_stretch
}

///|
/// 回弹的无阻尼角频率（弧度 / 秒）；立刻弹回时为 `None`。
fn ScrollBounceMotion::omega(self : ScrollBounceMotion) -> Float? {
  let seconds = Float::from_double(self.response / 1000.0)
  if seconds > 0.0 {
    let tau : Float = 6.2831855
    Some(tau / seconds)
  } else {
    None
  }
}

///|
/// 边缘外拉出去的位移和它的回弹（gpui-kit 的 `Physics`），`Overscroll` 和不接管
/// 滚轮的 `ScrollBounce` 共用。位移以窗口的纵向计：正的把内容往下拉（顶上露出
/// 空白），负的往上拉。
priv struct BouncePhysics {
  /// 手指拖过边缘的距离，按曲线折成位移
  mut position : Float
  /// 回弹的速度（像素 / 秒）
  mut velocity : Float
  /// 手指正按在边缘上
  mut dragging : Bool
  /// 松开以后，这一次手势剩下的惯性不许再推动边缘
  mut suppress_momentum : Bool
  /// 拉出去时视口的高度：位移以它为饱和
  mut extent : Float
  mut motion : ScrollBounceMotion
}

///|
fn BouncePhysics::new() -> BouncePhysics {
  {
    position: 0.0,
    velocity: 0.0,
    dragging: false,
    suppress_momentum: false,
    extent: 0.0,
    motion: ScrollBounceMotion::new(),
  }
}

///|
fn BouncePhysics::set_motion(
  self : BouncePhysics,
  motion : ScrollBounceMotion,
) -> Unit {
  self.motion = motion
}

///|
fn BouncePhysics::reset(self : BouncePhysics) -> Unit {
  self.position = 0.0
  self.velocity = 0.0
  self.dragging = false
  self.suppress_momentum = false
  self.extent = 0.0
}

///|
fn BouncePhysics::is_dragging(self : BouncePhysics) -> Bool {
  self.dragging
}

///|
/// 松开的边缘还在回来的路上。
fn BouncePhysics::is_moving(self : BouncePhysics) -> Bool {
  !self.dragging && (self.position != 0.0 || self.velocity != 0.0)
}

///|
/// 内容离滚动到的位置多远。
fn BouncePhysics::offset(self : BouncePhysics) -> Float {
  if self.dragging {
    let d = self.extent.max(1.0)
    let tracking = self.motion.tracking
    let stretch = self.position *
      tracking /
      (1.0 + tracking * self.position.abs() / d)
    match self.motion.max_stretch {
      // 起初跟得很紧，再缓缓靠近上限
      Some(max) => max * @math.tanhf(stretch / max)
      None => stretch
    }
  } else {
    self.position
  }
}

///|
/// 手指按下来：抓住边缘，正在回来的也抓在它现在的位置上。
fn BouncePhysics::begin(self : BouncePhysics, extent : Float) -> Unit {
  let offset = self.offset()
  // 已经拉出去的边缘保留它被拉出时的视口高度。橡皮筋曲线在视口高度处饱和，
  // 回弹途中视口变矮了（转屏、弹出键盘）还按新高度读，手指就落不到边缘现在的
  // 位置上：会先弹回去一截，再要拉很长才能回来。
  if offset == 0.0 || self.extent <= 0.0 {
    self.extent = extent.max(1.0)
  }
  // 反过来算曲线，抓住正在回来的边缘时不会跳
  let stretch = match self.motion.max_stretch {
    Some(max) => max * @math.atanhf((offset / max).clamp(min=-0.999, max=0.999))
    None => offset
  }
  let tracking = self.motion.tracking
  let slack : Float = 1.0 - stretch.abs() / self.extent
  self.position = stretch / (tracking * slack.max(0.01))
  self.velocity = 0.0
  self.dragging = true
  self.suppress_momentum = false
}

///|
/// 加上手指的位移，返回越过边缘、回到内容里的那部分。
fn BouncePhysics::pull(self : BouncePhysics, delta : Float) -> Float {
  let previous = self.position
  let next = previous + delta
  if previous != 0.0 && previous.signum() != next.signum() {
    self.position = 0.0
    next
  } else {
    self.position = next
    0.0
  }
}

///|
/// 松开边缘：停在现在的位移上往回走。
fn BouncePhysics::release(self : BouncePhysics) -> Unit {
  self.position = self.offset()
  self.dragging = false
  if self.position != 0.0 {
    self.suppress_momentum = true
  }
}

///|
/// 让边缘按 AppKit 的方式松开：不管在哪里都以全速回来，并带着 `velocity` 往外走
/// 一段。路径是 `(x + velocity * t) * e^(-ωt)`：静止的边缘被抛出去再回来，还
/// 被推着的边缘晚一点才回来。它不会越过边缘：指向里面的速度丢掉。
fn BouncePhysics::let_go(self : BouncePhysics, velocity : Float) -> Unit {
  self.position = self.offset()
  self.dragging = false
  guard self.motion.omega() is Some(omega) else {
    self.position = 0.0
    self.velocity = 0.0
    return
  }
  let mut outward = if self.position * velocity >= 0.0 { velocity } else { 0.0 }
  if self.motion.max_stretch is Some(max) {
    outward = outward.signum() *
      limit_throw(self.position.abs(), outward.abs(), omega, max)
  }
  self.velocity = outward - omega * self.position
}

///|
/// 临界阻尼弹簧的精确积分，和刷新率无关。返回还在不在动。
fn BouncePhysics::step(self : BouncePhysics, seconds : Float) -> Bool {
  if self.dragging || (self.position == 0.0 && self.velocity == 0.0) {
    return false
  }
  guard self.motion.omega() is Some(omega) else {
    self.position = 0.0
    self.velocity = 0.0
    return false
  }
  let decay = @math.expf(-omega * seconds)
  let c = self.velocity + omega * self.position
  self.position = (self.position + c * seconds) * decay
  self.velocity = (self.velocity - omega * c * seconds) * decay
  if self.position.abs() < 0.1 && self.velocity.abs() < 1.0 {
    self.position = 0.0
    self.velocity = 0.0
    false
  } else {
    true
  }
}

///|
/// 最大的向外速度（不超过 `speed`），让在 `position` 的边缘出去得不超过 `max`。
///
/// 边缘此后的路径是 `(position + speed * t) * e^(-ωt)`，速度足以把它带出去时在
/// `speed / ω * e^(ω * position / speed - 1)` 处到最远。
fn limit_throw(
  position : Float,
  speed : Float,
  omega : Float,
  max : Float,
) -> Float {
  let peak = (speed : Float) => {
    if speed <= omega * position {
      position
    } else {
      speed / omega * @math.expf(omega * position / speed - 1.0)
    }
  }
  if peak(speed) <= max {
    return speed
  }
  let mut low : Float = 0.0
  let mut high : Float = speed
  for _ in 0..<24 {
    let mid = (low + high) / 2.0
    if peak(mid) <= max {
      low = mid
    } else {
      high = mid
    }
  }
  low
}

///|
/// 一次滚轮手势锁在哪个轴上（GPUI 的 `OngoingScroll`）：斜着扫的时候不会从这个
/// 数据包到下一个来回换轴。手势开始或者两次数据包隔久了就解锁，然后第一个分量
/// 超过另一个两倍的方向定下这次手势的轴。
priv struct OngoingScroll {
  mut last_time : Double?
  mut axis : @ui.Axis?
}

///|
/// 两次数据包隔开这么久算另一次手势（毫秒）。取自 gpui-kit
/// `component/src/carousel/state.rs` 的 `SCROLL_EVENT_SEPARATION`，那里的注释说它
/// 对齐 GPUI 的 `OngoingScroll` 超时（GPUI 的这部分源码不在参考目录里）。
let scroll_separation : Double = 28.0

///|
fn OngoingScroll::new() -> OngoingScroll {
  { last_time: None, axis: None, }
}

///|
/// 把滚轮的两个分量按这次手势锁定的轴过滤，返回留下来的 (`dx`, `dy`)。
fn OngoingScroll::lock(
  self : OngoingScroll,
  dx : Float,
  dy : Float,
  phase : @ui.TouchPhase,
  now : Double,
) -> (Float, Float) {
  if phase == Started {
    self.axis = None
    self.last_time = Some(now)
  } else if self.last_time is None ||
    now - self.last_time.unwrap() > scroll_separation {
    self.axis = None
    self.last_time = Some(now)
  }
  if self.axis is None {
    if dx.abs() > dy.abs() * 2.0 {
      self.axis = Some(Horizontal)
    } else if dy.abs() > dx.abs() * 2.0 {
      self.axis = Some(Vertical)
    }
  }
  match self.axis {
    Some(Horizontal) => (dx, 0.0)
    Some(Vertical) => (0.0, dy)
    None => (dx, dy)
  }
}

///|
/// 回弹元素跨帧保存的状态，按它的编号存（gpui-kit 的 `State`）。
priv struct BounceState {
  /// 不接管滚轮的模式用的弹簧
  physics : BouncePhysics
  /// 接管滚轮的模式用的引擎
  overscroll : Overscroll
  /// 不接管滚轮的模式里上一次推进弹簧的时间
  mut sampled_at : Double?
  mut ongoing_scroll : OngoingScroll
  /// 手指按下以后走过的距离，还没超过 `catch_drag_slop` 时有值
  mut short_drag_distance : Float?
  mut last_wheel_at : Double?
  /// 被压住的这一流惯性往哪边推，知道的话记下符号；`None` 是两个方向都压
  mut suppressed_direction : Float?
  /// 手指还按没按着，见 `ScrollContact`
  contact : ScrollContact
}

///|
fn BounceState::new() -> BounceState {
  {
    physics: BouncePhysics::new(),
    overscroll: Overscroll::new(),
    sampled_at: None,
    ongoing_scroll: OngoingScroll::new(),
    short_drag_distance: None,
    last_wheel_at: None,
    suppressed_direction: None,
    contact: ScrollContact::new(),
  }
}

///|
/// 整个回到初始状态（回弹关掉或者减少动态效果的时候）。
fn BounceState::reset(self : BounceState) -> Unit {
  self.physics.reset()
  self.overscroll.reset()
  self.sampled_at = None
  self.ongoing_scroll = OngoingScroll::new()
  self.short_drag_distance = None
  self.last_wheel_at = None
  self.suppressed_direction = None
}

///|
/// 触点半路被别的手势接管，滚动结束的事件不会来：松开拉出去的边缘。
fn BounceState::release_taken_contact(
  self : BounceState,
  extent : Float,
  window : @ui.Window,
) -> Unit {
  guard self.contact.taken(window) else { return }
  self.contact.down = false
  if self.overscroll.physics.is_dragging() {
    self.overscroll.packet(0.0, Ended, extent, window.app().now(), _ => 0.0)
    |> ignore
  }
  if self.physics.is_dragging() {
    self.release(false)
  }
}

///|
/// 松开边缘（不接管滚轮的模式）。手势之外拉出来的位移是惯性（或者不带阶段的滚轮）
/// 撞上了边缘，那一流只会往外推：往里的数据包是新的滚动，结束压制。手势自己松开
/// 以后被压住的惯性两个方向都可能有。
fn BounceState::release(self : BounceState, from_rest : Bool) -> Unit {
  self.physics.release()
  self.suppressed_direction = if from_rest && self.physics.suppress_momentum {
    Some(self.physics.offset().signum())
  } else {
    None
  }
}

///|
let bounce_states : @ui.KeyedState[BounceState] = @ui.KeyedState::new()

///|
/// GPUI 在手指移动 8 像素以后才开始普通的触摸拖动，接住一次惯性时位移从 0 开始。
/// 很短的一下接住应该让旧的惯性停下，而不是把飞快的几个像素变成新的一次惯性。
let catch_drag_slop : Float = 8.0

///|
/// 惯性每帧来一个数据包直到停下，所以隔得更久就是被压住的那一流结束了（毫秒）。
/// macOS 上平滑滚动的鼠标驱动发的是不带阶段的精确位移：它们从不发 `Started`，
/// 不然一回弹之后就一直被压住。
let momentum_gap : Double = 250.0

///|
/// 这一次滚轮事件归鼠标下哪一个回弹元素。捕获阶段从外到内，每个在鼠标下、又还能
/// 滚动的回弹元素都把自己写进来，最里面的最后写；然后每个元素（从里到外）只有
/// 还是写入的那个才处理。记着窗口：别的窗口里上一次的归属不算数。
let scroll_owner : Ref[(@ui.Window, @ui.HitboxId)?] = Ref(None)

///|
fn claim_scroll(window : @ui.Window, hitbox : @ui.HitboxId) -> Unit {
  scroll_owner.val = Some((window, hitbox))
}

///|
fn owns_scroll(window : @ui.Window, hitbox : @ui.HitboxId) -> Bool {
  match scroll_owner.val {
    Some((owner, id)) => physical_equal(owner, window) && id == hitbox
    None => false
  }
}

///|
/// 给已有的滚动区域加上纵向的过度滚动回弹。
///
/// 里面的 `child` 管布局、内容和普通的滚动，`target` 必须是它的滚动句柄（或者 `list`
/// 的 `ListState`、网格的 `GridState`、`NestedScroll` 的状态）：只有用不完的纵向位移才把
/// 内容拉出边缘。`id` 跨帧保存手势和弹簧的状态，换一份文档时换一个。固定的装饰
/// （滚动条、工具栏）放在外面。
///
/// 平台自己的滚动区域回弹的地方默认开（`ScrollBounce::enabled_by_default`），系统
/// 的“减少动态效果”关掉位移。键盘和焦点仍归 `child`。不加颜色、内边距和尺寸。
///
/// 嵌套的滚动区域里，鼠标下最里面的回弹元素拿下整个手势：滚到头也在那里回弹，
/// 不把剩下的交给外面。关掉回弹的元素照样滚里面的区域，只是不拉出边缘，滚到头
/// 把滚轮交给外层（和 gpui-kit 不同，见文件开头）。
pub struct ScrollBounce {
  priv id : String
  priv target : &@ui.ScrollTarget
  priv child : @ui.AnyElement
  priv mut enabled : Bool
  priv mut scroll_wheel : Bool
  priv mut motion : ScrollBounceMotion
  priv mut on_scroll : ((@ui.Window, @ui.App) -> Unit)?
  /// 本帧预绘制时登记的命中区域和回弹状态
  priv mut hitbox : @ui.HitboxId?
  priv mut state : BounceState?
}

///|
/// 包住滚动区域 `child`，`target` 是它的滚动位置。
pub fn[T : @ui.ScrollTarget] ScrollBounce::new(
  id : String,
  target : T,
  child : @ui.AnyElement,
) -> ScrollBounce {
  {
    id,
    target: target as &@ui.ScrollTarget,
    child,
    enabled: ScrollBounce::enabled_by_default(),
    scroll_wheel: true,
    motion: ScrollBounceMotion::new(),
    on_scroll: None,
    hitbox: None,
    state: None,
  }
}

///|
/// macOS 默认开启回弹，Windows 和 Linux 默认关闭。
pub fn ScrollBounce::enabled_by_default() -> Bool {
  @host.MACOS
}

///|
/// 打开或者关掉回弹，默认见 `ScrollBounce::enabled_by_default`。
pub fn ScrollBounce::enabled(
  self : ScrollBounce,
  enabled : Bool,
) -> ScrollBounce {
  self.enabled = enabled
  self
}

///|
/// 用边界位移引擎接管纵向的滚轮（gpui-kit 的 `scroll_wheel`）。精确的位移可以
/// 回弹；普通滚轮按行的输入只滚动，并收回已经拉出去的位移。固定的装饰放在外面。
///
/// 默认开。关掉以后 `child` 自己滚动，只有它用不完的位移才拉出边缘；那需要认得出手指
/// 什么时候抬起，触摸屏和报手势阶段的触控板可以。
pub fn ScrollBounce::scroll_wheel(
  self : ScrollBounce,
  enabled : Bool,
) -> ScrollBounce {
  self.scroll_wheel = enabled
  self
}

///|
/// 拖动时拉出多远、边缘怎么回来。
pub fn ScrollBounce::motion(
  self : ScrollBounce,
  motion : ScrollBounceMotion,
) -> ScrollBounce {
  self.motion = motion
  self
}

///|
/// 反向拖动离开拉出去的区域、带动了一次逻辑上的滚动时调用，在滚动句柄更新之后、
/// 没有内部状态被借走的时候。`child` 平时的滚动照旧走它自己的通知。
pub fn ScrollBounce::on_scroll(
  self : ScrollBounce,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> ScrollBounce {
  self.on_scroll = Some(handler)
  self
}

///|
pub impl @ui.IntoElement for ScrollBounce with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
pub extend ScrollBounce with @ui.IntoElement::{into_any}

///|
pub impl @ui.Element for ScrollBounce with fn request_layout(self, window) {
  // 不另占布局节点：回弹元素的位置就是 `child` 的位置
  self.child.request_layout(window)
}

///|
pub impl @ui.Element for ScrollBounce with fn prepaint(self, bounds, window) {
  let app = window.app()
  let state = window.use_keyed_state(bounce_states, self.id, () => {
    BounceState::new()
  })
  let motion = self.motion
  let offset = if self.scroll_wheel {
    if !self.enabled || app.reduce_motion() {
      state.reset()
    }
    state.overscroll.set_motion(motion)
    state.release_taken_contact(bounds.height, window)
    if self.target.scroll_range() <= 0.0 {
      state.overscroll.reset()
    }
    // 手指按着拉出去的边缘时一直画，手势被接管而没有事件也能及时松开
    if state.contact.down &&
      state.contact.touch &&
      state.overscroll.offset() != 0.0 {
      window.request_animation_frame()
    }
    if state.overscroll.step(app.now()) {
      window.request_animation_frame()
    }
    state.overscroll.offset()
  } else {
    state.physics.set_motion(motion)
    state.release_taken_contact(bounds.height, window)
    if state.contact.down &&
      state.contact.touch &&
      state.physics.offset() != 0.0 {
      window.request_animation_frame()
    }
    let now = app.now()
    let elapsed = match state.sampled_at {
      Some(at) => overscroll_seconds(now - at)
      None => 0.0
    }
    state.sampled_at = Some(now)
    if state.physics.step(elapsed) {
      window.request_animation_frame()
    }
    state.physics.offset()
  }
  self.hitbox = Some(window.insert_hitbox(bounds))
  self.state = Some(state)
  window.with_content_mask(bounds, () => {
    self.child.prepaint_offset(bounds, 0.0, offset, window)
  })
  // 子元素这一帧量出来的尺寸可能在拖动途中让溢出消失：按新尺寸也收回去，拉出去
  // 过的那一帧要重画
  if self.scroll_wheel && self.target.scroll_range() <= 0.0 {
    let displaced = state.overscroll.offset() != 0.0
    state.overscroll.reset()
    if displaced {
      window.request_animation_frame()
    }
  }
}

///|
pub impl @ui.Element for ScrollBounce with fn paint(self, bounds, window) {
  let app = window.app()
  guard self.hitbox is Some(hitbox) && self.state is Some(state) else { return }
  let target = self.target
  let key = target.scroll_key()
  if is_driven(key) {
    // 外面的元素在拨动这个内容（比如 `NestedScroll` 里组件自带的回弹）
    window.with_content_mask(bounds, () => self.child.paint(window))
    return
  }
  let view = window.current_view()
  let bounces = self.enabled && !app.reduce_motion()
  if self.scroll_wheel {
    // 先于子元素登记：捕获阶段从外到内，每个在鼠标下、又还能滚动的回弹元素都把
    // 自己认作这次滚轮的归属，最里面的最后写。回弹关着时也认领：里面的区域还能
    // 滚的时候，不能让外面的回弹元素先把它滚走
    window.on_mouse_event((event, phase, window, _app) => {
      if phase is Capture &&
        event is ScrollWheel(_) &&
        window.is_hovered(hitbox) &&
        target.scroll_range() > 0.0 {
        claim_scroll(window, hitbox)
      }
    })
  } else if bounces {
    paint_stretch_only(
      state,
      hitbox,
      target,
      bounds.height,
      view,
      self.on_scroll,
      window,
    )
  }
  window.with_content_mask(bounds, () => {
    if self.scroll_wheel {
      with_driver(key, () => self.child.paint(window))
    } else {
      self.child.paint(window)
    }
  })
  // 在子元素之后登记：里面的回弹元素先处理
  if self.scroll_wheel {
    let on_scroll = self.on_scroll
    let extent = bounds.height
    window.on_content_scroll(key, hitbox, Capture, (e, momentum, window, app) => {
      if momentum || owns_scroll(window, hitbox) {
        let now = app.now()
        let (dx, dy) = state.ongoing_scroll.lock(
          e.delta_x,
          e.delta_y,
          e.touch_phase,
          now,
        )
        let lifted = state.contact.follow(e, momentum, window)
        if target.scroll_range() <= 0.0 {
          state.overscroll.reset()
          return
        }
        if dx.abs() > dy.abs() {
          state.overscroll.touch_phase(e.touch_phase, now)
          return
        }
        let mut scrolled = false
        let scroll = (d : Float) => {
          let used = -target.scroll_content(-d)
          if used != 0.0 {
            scrolled = true
          }
          used
        }
        let changed = if !bounces || !e.precise {
          // 普通鼠标滚轮只滚动，收回已经拉出去的位移
          let displaced = state.overscroll.offset() != 0.0
          state.overscroll.reset()
          scroll(dy) |> ignore
          displaced
        } else {
          // 抬手后惯性还是 `Moved` 的平台：先松开边缘，再处理这段惯性
          let released = lifted &&
            e.touch_phase == Moved &&
            state.overscroll.packet(0.0, Ended, extent, now, scroll)
          state.overscroll.packet(dy, e.touch_phase, extent, now, scroll) ||
          released
        }
        if changed || scrolled {
          window.redraw_view(view)
        }
        if scrolled && on_scroll is Some(handler) {
          handler(window, app)
        }
        // 拉不出边缘的时候（回弹关着，或者系统要求减少动态效果）滚不动就不拦，
        // 滚轮交给外层；回弹开着时到头也拿下整个手势
        if (bounces && !momentum) || scrolled {
          window.stop_propagation()
        }
      }
    })
  }
}

///|
/// 不接管滚轮的回弹（`scroll_wheel(false)`）：`child` 自己滚动。捕获阶段（在 `child`
/// 的处理之前）把拉出去的边缘先交给这一下位移、松手时放开；冒泡阶段（`child` 滚过
/// 之后）把它在边缘上用不完的位移拉出去。`extent` 是视口的高度。
fn paint_stretch_only(
  state : BounceState,
  hitbox : @ui.HitboxId,
  target : &@ui.ScrollTarget,
  extent : Float,
  view : Int32,
  on_scroll : ((@ui.Window, @ui.App) -> Unit)?,
  window : @ui.Window,
) -> Unit {
  // 这一下位移里内容自己用得掉的部分，捕获阶段（内容滚动之前）算出，冒泡阶段用
  let usable : Ref[Float] = Ref(0.0)
  let allow_end_bounce = Ref(false)
  window.on_mouse_event((event, phase, window, app) => {
    guard event is ScrollWheel(e) else { return }
    if !e.precise {
      if phase is Capture && window.is_hovered(hitbox) {
        let displaced = state.physics.offset() != 0.0
        state.reset()
        if displaced {
          window.redraw_view(view)
        }
      }
      return
    }
    if !window.is_hovered(hitbox) {
      return
    }
    let now = app.now()
    // 手势锁定在它开始的轴上，斜着扫不会把拉出去的位移从这个数据包到下一个带着晃出来
    let (dx, dy) = state.ongoing_scroll.lock(
      e.delta_x,
      e.delta_y,
      e.touch_phase,
      now,
    )
    if dx.abs() > dy.abs() {
      return
    }
    let ended = e.touch_phase == Ended
    let mut scrolled = false
    let mut changed = false
    if phase is Capture {
      usable.val = -target.scroll_room(-dy)
      if state.contact.follow(e, false, window) && !ended {
        // 抬手后惯性还是 `Moved` 的平台：这个数据包已经是惯性了
        let short = state.short_drag_distance is Some(_)
        state.short_drag_distance = None
        if state.physics.is_dragging() {
          state.release(false)
          changed = true
        }
        if short {
          state.physics.suppress_momentum = true
          state.suppressed_direction = None
        }
      }
      if e.touch_phase == Started {
        state.short_drag_distance = if dy == 0.0 { Some(0.0) } else { None }
        state.physics.begin(extent)
      } else if state.short_drag_distance is Some(distance) {
        let travelled = distance + dy.abs()
        state.short_drag_distance = if travelled > catch_drag_slop {
          None
        } else {
          Some(travelled)
        }
      }
      let suppress_short_drag_momentum = if ended {
        let short = state.short_drag_distance is Some(_)
        state.short_drag_distance = None
        short && e.touch_phase == Ended
      } else {
        false
      }
      // 现在这个 `Ended` 数据包自己还可能越过边缘；只有它之后的惯性该被压住
      allow_end_bounce.val = suppress_short_drag_momentum
      let paused = match state.last_wheel_at {
        Some(at) => (now - at).max(0.0) >= momentum_gap
        None => false
      }
      state.last_wheel_at = Some(now)
      let reversed = match state.suppressed_direction {
        Some(direction) => dy != 0.0 && dy.signum() != direction
        None => false
      }
      if paused || reversed {
        state.physics.suppress_momentum = false
      }
      if state.physics.suppress_momentum {
        window.stop_propagation()
        return
      }
      if state.physics.offset() != 0.0 {
        // 手势之外（压制解除以后不带阶段的滚轮）来的数据包抓住正在回来的边缘，
        // 再像静止时那样放开
        let from_rest = !state.physics.is_dragging()
        if from_rest {
          state.physics.begin(extent)
        }
        let remainder = state.physics.pull(dy)
        if remainder != 0.0 {
          scrolled = target.scroll_content(-remainder) != 0.0
        }
        if ended || from_rest {
          state.release(from_rest)
        }
        changed = true
        window.stop_propagation()
      } else if ended {
        state.physics.release()
      }
      if suppress_short_drag_momentum {
        state.physics.suppress_momentum = true
        state.suppressed_direction = None
      }
    } else {
      // 内容用不完的才拉出边缘
      let residual = dy - usable.val
      if residual.abs() > 0.01 &&
        (!state.physics.suppress_momentum || allow_end_bounce.val) {
        let dragging = state.physics.is_dragging()
        if !dragging {
          state.physics.begin(extent)
        }
        state.physics.pull(residual) |> ignore
        if !dragging || ended {
          state.release(!dragging)
        }
        changed = true
      }
    }
    if changed {
      state.sampled_at = Some(now)
      window.redraw_view(view)
    }
    if scrolled && on_scroll is Some(handler) {
      handler(window, app)
    }
  })
}
