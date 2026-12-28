///|
priv struct Page[T] {
  route : T
  snapshot : PageSnapshot
  sheet : Bool
  serial : Int32
}

///|
// 进度为顶页离开屏幕的比例。手指控制时没有时间轴；松开从最后位置续播。
priv struct PageMotion[T] {
  front : Page[T]
  below : Page[T]
  direction : Float
  mut state : @ui.SpringState
  mut tracking : Bool
  mut exiting : Bool
  mut updated : Double
}

///|
/// 应用持有路由栈，Navigation 只管理每个栈项的画面与转场。每个栈创建一次。
pub struct Navigation[T] {
  priv id : String
  priv pages : Array[Page[T]]
  priv mut serial : Int32
  priv mut motion : PageMotion[T]?
  priv mut pending : Bool
}

///|
pub fn[T] Navigation::new(id : String) -> Navigation[T] {
  { id, pages: [], serial: 0, motion: None, pending: false, }
}

///|
fn[T] PageMotion::new(
  front : Page[T],
  below : Page[T],
  progress : Float,
  right : Bool,
  now : Double,
) -> PageMotion[T] {
  {
    front,
    below,
    direction: if right {
      -1
    } else {
      1
    },
    state: { position: progress.to_double(), velocity: 0, },
    tracking: true,
    exiting: false,
    updated: now,
  }
}

///|
let default_page_spring : @ui.SpringConfig = @ui.Spring::new(480)
  .with_damping(0.9)
  .config()

///|
// response 是弹簧固有周期，和剩余距离无关。接近临界阻尼，首个过零点接近一个周期。
fn page_spring(
  duration : Double,
  config : @ui.SpringConfig?,
) -> @ui.SpringConfig {
  match config {
    Some(spring) => spring
    None if duration == 480 => default_page_spring
    None => @ui.Spring::new(duration).with_damping(0.9).config()
  }
}

///|
// 速度单位为每秒屏数。仅限制朝边界的甩动，防止短余程一帧跨过终点。
fn release_speed(position : Double, velocity : Double) -> Double {
  velocity.clamp(min=-5 * position, max=5 * (1 - position))
}

///|
// 解析积分，低阻尼自定义弹簧也只运行到第一次到达边界。
fn advance_page(
  state : @ui.SpringState,
  target : Double,
  seconds : Double,
  duration : Double,
  spring : @ui.SpringConfig?,
) -> @ui.SpringState {
  if seconds <= 0 {
    return state
  }
  let config = page_spring(duration, spring)
  let next = config.step(state, target, seconds)
  if (target - state.position) * (target - next.position) <= 0 ||
    config.is_settled(next, target, 0.002) {
    { position: target, velocity: 0, }
  } else if (next.position < 0 && state.position >= 0) || next.position > 1 {
    { position: next.position.clamp(min=0, max=1), velocity: 0, }
  } else {
    next
  }
}

///|
// Android 的进度事件不附带速度。保留最近一次有效采样，停住后松手不再沿用旧速度。
fn[T] PageMotion::track(
  self : PageMotion[T],
  value : Float,
  now : Double,
) -> Unit {
  let position = value.clamp(min=0, max=1).to_double()
  let elapsed = now - self.updated
  let velocity = if elapsed > 0 {
    (position - self.state.position) * 1000 / elapsed
  } else {
    self.state.velocity
  }
  self.state = { position, velocity, }
  self.updated = now
}

///|
fn[T] PageMotion::settle(
  self : PageMotion[T],
  exit : Bool,
  now : Double,
) -> Unit {
  if self.tracking {
    let velocity = if now - self.updated > 80 {
      0.0
    } else {
      self.state.velocity
    }
    self.state = {
      ..self.state,
      velocity: release_speed(self.state.position, velocity),
    }
  }
  self.tracking = false
  self.exiting = exit
  self.updated = now
}

///|
fn[T] PageMotion::finished(
  self : PageMotion[T],
  window : @ui.Window,
  duration : Double,
  spring : @ui.SpringConfig?,
) -> Bool {
  if self.tracking {
    return false
  }
  if duration <= 0 || window.app().reduce_motion() {
    return true
  }
  let now = window.app().motion_time()
  let target = if self.exiting { 1.0 } else { 0.0 }
  self.state = advance_page(
    self.state,
    target,
    (now - self.updated).max(0) / 1000,
    duration,
    spring,
  )
  self.updated = now
  if self.state.position == target {
    return true
  }
  window.request_animation_frame()
  false
}

///|
fn[T] Navigation::finish(
  self : Navigation[T],
  app : @ui.App,
  release : ((T) -> Unit)?,
) -> Unit {
  if self.motion is Some(m) && m.exiting && release is Some(f) {
    let route = m.front.route
    app.after_update(() => f(route))
  }
  self.motion = None
}

///|
// 对比独立的栈项，允许业务原地 push/pop。多级跳转只动画最上面的一对，
// 中间页面已经不可见，不为它们逐个启动动画。
fn[T : Eq] Navigation::sync(
  self : Navigation[T],
  window : @ui.Window,
  stack : Array[T],
  sheet : (T) -> Bool,
  release : ((T) -> Unit)?,
) -> Unit {
  let app = window.app()
  let previous = self.pages.length()
  let depth = stack.length()
  let mut common = 0
  while common < previous &&
        common < depth &&
        self.pages[common].route == stack[common] {
    common += 1
  }
  let requested = self.pending
  self.pending = false
  if common == previous && previous == depth {
    // 守卫接受但没有同步改变栈（例如异步确认）也不能让预览停在半途。
    if requested && self.motion is Some(m) && m.tracking {
      m.settle(false, app.motion_time())
    }
    return
  }
  let old = self.pages.last()
  // 深链的中间页及尚未绘制就被替换的页面没有快照。绝不为了转场重建它们。
  let recorded = old is Some(page) && page.snapshot.frame is Some(_)
  let pop = recorded &&
    common == depth &&
    depth > 0 &&
    previous > depth &&
    self.pages[depth - 1].snapshot.frame is Some(_)
  let push = recorded && common == previous && previous < depth
  let reverse = pop &&
    self.motion is Some(m) &&
    !m.exiting &&
    m.below.serial == self.pages[depth - 1].serial
  if !reverse {
    self.finish(app, release)
  }
  while self.pages.length() > common {
    let removed = self.pages.pop().unwrap()
    if (!pop || self.pages.length() != previous - 1) && release is Some(f) {
      let route = removed.route
      app.after_update(() => f(route))
    }
  }
  for i in common..<depth {
    self.serial += 1
    let route = stack[i]
    self.pages.push({
      route,
      serial: self.serial,
      sheet: sheet(route),
      snapshot: PageSnapshot::new(),
    })
  }
  if previous > 0 {
    window.end_page_input()
  }
  if (push || pop) && old is Some(before) && self.pages.last() is Some(current) {
    let right = !@ui.LayoutDirection::global(app).start_is_left()
    let motion = match self.motion {
      Some(active) => active
      None =>
        if pop {
          PageMotion::new(before, current, 0, right, app.motion_time())
        } else {
          PageMotion::new(current, before, 1, right, app.motion_time())
        }
    }
    motion.settle(pop, app.motion_time())
    self.motion = Some(motion)
  }
}

///|
fn should_dismiss(progress : Float, velocity : Float) -> Bool {
  if velocity.abs() >= 1 {
    velocity > 0
  } else {
    progress >= 0.5
  }
}

///|
fn[T] Navigation::handle(
  self : Navigation[T],
  event : @ui.BackEvent,
  window : @ui.Window,
  interactive : Bool,
  on_back : (@ui.Window, @ui.App) -> Bool,
) -> Bool {
  let app = window.app()
  let n = self.pages.length()
  if event is Started(right~, progress~) {
    guard interactive &&
      n >= 2 &&
      !self.pending &&
      self.motion is None &&
      self.pages[n - 1].snapshot.frame is Some(_) &&
      self.pages[n - 2].snapshot.frame is Some(_) else {
      return false
    }
    self.motion = Some(
      PageMotion::new(
        self.pages[n - 1],
        self.pages[n - 2],
        progress.clamp(min=0, max=1),
        right,
        app.motion_time(),
      ),
    )
    window.refresh()
    return true
  }
  if self.pending {
    return true
  }
  if self.motion is Some(m) {
    if !m.tracking && (m.exiting || !(event is Invoked)) {
      return true
    }
    let commit = match event {
      Progress(value) => {
        m.track(value, app.motion_time())
        window.refresh()
        return true
      }
      Released(value, velocity) => {
        let progress = value.clamp(min=0, max=1)
        m.state = {
          position: progress.to_double(),
          velocity: velocity.to_double(),
        }
        m.updated = app.motion_time()
        should_dismiss(progress, velocity)
      }
      Invoked => true
      Cancelled | Started(..) => false
    }
    if !commit || (m.tracking && !interactive) {
      m.settle(false, app.motion_time())
      window.refresh()
      return true
    }
  } else if !(event is Invoked) {
    return false
  }
  // 一个事件只允许一次业务决策。拒绝关闭也要消费，不能继续交给系统退出。
  self.pending = true
  if !on_back(window, app) && self.motion is Some(m) {
    m.settle(false, app.motion_time())
  }
  window.refresh()
  true
}

///|
fn[T] Page::layer(
  self : Page[T],
  child : @ui.AnyElement?,
  x : Float,
  y : Float,
  flying : Array[String],
) -> @ui.Div {
  @ui.div()
  .id("page-\{self.serial}")
  .absolute()
  .top(0)
  .left(0)
  .size_full()
  .child(self.snapshot.layer(child, x, y, flying))
}

///|
/// 只构建业务栈顶。被覆盖的页面和离场页使用上次的绘制结果。
/// `on_back` 同步执行应用的返回守卫及出栈，返回是否接受。取消不触发它。
/// `on_released` 在移除页面的最后一次转场结束后调用一次。
/// 两页里标签相同的 `@ui.shared_element` 在转场和侧滑返回时从一页的位置飞到另一页的。
pub fn[T : Eq] Navigation::render(
  self : Navigation[T],
  window : @ui.Window,
  stack : Array[T],
  build_page : (T) -> @ui.AnyElement,
  on_back : (@ui.Window, @ui.App) -> Bool,
  interactive~ : Bool = true,
  handle_back? : Bool,
  sheet~ : (T) -> Bool = _ => false,
  sheet_handle_height~ : Float = 56,
  on_released? : (T) -> Unit,
  duration~ : Double = 480,
  spring? : @ui.SpringConfig,
) -> @ui.Div {
  let root = @ui.div().id(self.id).size_full().overflow_hidden().occlude()
  self.sync(window, stack, sheet, on_released)
  guard self.pages.last() is Some(top) else { return root }
  let enabled = handle_back.unwrap_or(stack.length() > 1)
  let preview = enabled && interactive
  if self.motion is Some(m) {
    if m.tracking && !preview {
      m.settle(false, window.app().motion_time())
    }
    if m.finished(window, duration, spring) {
      self.finish(window.app(), on_released)
    }
  }
  if enabled || self.motion is Some(_) {
    let handler = (event : @ui.BackEvent, w : @ui.Window, _ : @ui.App) => {
      self.handle(event, w, preview, on_back)
    }
    if top.sheet && preview {
      window.on_back(self.id, handler, pan=(pan, w, _) => {
        let (_, height) = w.viewport_size()
        guard height > 0 else { return false }
        let event : @ui.BackEvent = match pan {
          Begin(origin, dy) => {
            guard origin.y <= sheet_handle_height && dy > 0 else {
              return false
            }
            Started(right=false, progress=dy / height)
          }
          Move(dy) => Progress(dy / height)
          End(dy, velocity) => Released(dy / height, velocity / height)
          Cancel => Cancelled
        }
        self.handle(event, w, preview, on_back)
      })
    } else {
      window.on_back(self.id, handler)
    }
  }
  if self.motion is Some(m) && !window.app().reduce_motion() {
    let t = Float::from_double(m.state.position)
    let x : Float = if m.front.sheet { 0 } else { m.direction }
    let y : Float = if m.front.sheet { t } else { 0 }
    let entering = if m.front.snapshot.frame is None {
      Some(
        window.inert_element(() => {
          @ui.div().size_full().child(build_page(top.route)).into_any()
        }),
      )
    } else {
      None
    }
    // 进场的页面第一帧才录下来，那时它还在屏幕外，共享元素从第二帧开始飞
    let flying = shared_tags(m.front.snapshot, m.below.snapshot)
    root.child(m.below.layer(None, -x * (1 - t) / 3, 0, flying)) |> ignore
    root
    .child(
      @ui.div()
      .absolute()
      .top(0)
      .left(0)
      .size_full()
      .bg(@scene.rgba(0x00000033U))
      .opacity(1 - t),
    )
    .child(m.front.layer(entering, x * t, y, flying))
    |> ignore
    if !flying.is_empty() {
      root.child(
        @ui.div()
        .absolute()
        .top(0)
        .left(0)
        .size_full()
        .child(
          @ui.AnyElement::new(FlightLayer::{
            front: m.front.snapshot,
            below: m.below.snapshot,
            flying,
            progress: 1 - t,
          }),
        ),
      )
      |> ignore
    }
    return root.child(@ui.div().absolute().top(0).left(0).size_full().occlude())
  }
  root.child(
    @ui.div()
    .id("page-\{top.serial}")
    .size_full()
    .child(
      top.snapshot.capture(@ui.div().size_full().child(build_page(top.route))),
    ),
  )
}
