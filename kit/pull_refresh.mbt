// 下拉刷新，行为参照 Flutter 的 `CupertinoSliverRefreshControl`：内容到顶以后继续下拉，
// 上面露出指示器，拉过阈值松手就开始刷新，刷新期间留着指示器的位置，应用通知完成后
// 收起。包住普通滚动容器、`uniform_list`、`list`、网格和 `NestedScroll` 都可以，里面或者
// 外面有没有 `ScrollBounce` 都行：顶边归下拉刷新，底边照旧回弹。
//
// 位移只在预绘制时加上，不改布局。只有手指（触屏，或者报手势阶段的触控板）拖得动它，
// 惯性滚到顶不会触发刷新。刷新期间露出的那一块算内容的一部分：往上滚先把它推走，
// 再滚内容。

///|
/// 刷新时指示器占的高度。
let pull_refresh_height : Float = 56.0

///|
/// 拉到露出这么高松手才刷新。
let pull_refresh_threshold : Float = 64.0

///|
let pull_refresh_action_id : Int32 = 1

///|
/// 指示器要画成什么样，见 `PullRefresh::indicator`。
#derive(Eq, Debug)
pub(all) enum PullRefreshStatus {
  /// 正在下拉，参数是到阈值的进度，0 到 1（不含 1）
  Pulling(Float)
  /// 过了阈值，松手就刷新
  Ready
  Refreshing
  /// 刷新完成或者没有触发，正在收起
  Closing
}

///|
/// 下拉刷新的状态，由视图持有并跨帧保留，交给 `PullRefresh`。
///
/// 刷新是应用自己异步做的：`on_refresh` 里开始加载，加载完（不论成败）调用
/// `PullRefreshState::finish`。
pub struct PullRefreshState {
  priv mut refreshing : Bool
  /// 刷新期间指示器的位置现在露出多少，0 到指示器高
  priv mut open : Float
  /// 在 `open` 之外拉出去的位移和它的回弹
  priv physics : BouncePhysics
  priv contact : ScrollContact
  priv ongoing : OngoingScroll
  /// 这次手势松手时可以触发刷新。手势期间碰上刷新（开始时正在刷新、按着的时候刷新
  /// 完成）就不行，免得一松手又刷一次
  priv mut armed : Bool
  priv mut sampled_at : Double?
  /// 指示器占的高度，按最近一次画它的 `PullRefresh`
  priv mut height : Float
  /// 刚刷新完，下一帧告诉读屏
  priv mut completed : Bool
  priv root : @ui.LayoutRoot
}

///|
pub fn PullRefreshState::new() -> PullRefreshState {
  let physics = BouncePhysics::new()
  // 触屏和触控板用同一条跟手曲线：触控板默认的回弹最多拉出 36 像素，够不着阈值
  physics.set_motion(ScrollBounceMotion::touch().with_response(420.0))
  {
    refreshing: false,
    open: 0.0,
    physics,
    contact: ScrollContact::new(),
    ongoing: OngoingScroll::new(),
    armed: false,
    sampled_at: None,
    height: pull_refresh_height,
    completed: false,
    root: @ui.LayoutRoot::new(),
  }
}

///|
/// 正在刷新（触发了，还没有调用 `finish`）。
pub fn PullRefreshState::is_refreshing(self : PullRefreshState) -> Bool {
  self.refreshing
}

///|
/// 内容现在被指示器推下来多远。
pub fn PullRefreshState::extent(self : PullRefreshState) -> Float {
  (self.open + self.physics.offset()).max(0.0)
}

///|
/// 刷新完成，收起指示器。没有在刷新时什么也不做。手指还按着拉的时候内容留在手指下，
/// 松手再收起，不会接着触发下一次。
pub fn PullRefreshState::finish(self : PullRefreshState, app : @ui.App) -> Unit {
  guard self.refreshing else { return }
  self.refreshing = false
  self.armed = false
  self.completed = true
  let shown = self.extent()
  let held = self.physics.is_dragging()
  self.open = 0.0
  self.physics.position = shown
  self.physics.velocity = 0.0
  self.physics.dragging = false
  if held {
    self.physics.begin(self.physics.extent)
  } else {
    self.physics.let_go(0.0)
    self.sampled_at = Some(app.now())
  }
  app.refresh_windows()
}

///|
/// 应用自己发起了刷新（打开页面时加载、点了刷新按钮）：露出指示器，不调用
/// `on_refresh`。完成时同样调用 `finish`。
pub fn PullRefreshState::start(self : PullRefreshState, app : @ui.App) -> Unit {
  guard !self.refreshing else { return }
  self.enter(app.now())
  app.refresh_windows()
}

///|
/// 进入刷新：指示器从现在露出的高度滑到它的高度。
fn PullRefreshState::enter(self : PullRefreshState, now : Double) -> Unit {
  let height = self.height
  let shown = self.extent()
  self.refreshing = true
  self.armed = false
  self.open = height
  self.physics.position = shown - height
  self.physics.velocity = 0.0
  self.physics.dragging = false
  self.physics.let_go(0.0)
  self.sampled_at = Some(now)
}

///|
/// 手指拖了 `dy`（往下为正），内容已经在开头：先把指示器的位置补全或推走，再拉伸。
/// 返回没用完、该滚动内容的部分（只会是往上的）。
fn PullRefreshState::pull(
  self : PullRefreshState,
  dy : Float,
  extent : Float,
) -> Float {
  if !self.physics.is_dragging() {
    self.physics.begin(extent)
  }
  let rest = if self.physics.position != 0.0 {
    self.physics.pull(dy)
  } else {
    dy
  }
  let rest = self.shift(rest)
  if rest > 0.0 {
    self.physics.pull(rest) |> ignore
    return 0.0
  }
  rest
}

///|
/// 刷新期间，指示器的位置跟着内容一比一地滚：往下补全，往上推走。返回没用完的部分。
fn PullRefreshState::shift(self : PullRefreshState, dy : Float) -> Float {
  if !self.refreshing {
    return dy
  }
  let next = (self.open + dy).clamp(min=0.0, max=self.height)
  let used = next - self.open
  self.open = next
  dy - used
}

///|
/// 下拉刷新：包住滚动区域 `child`，`target` 是它的滚动位置（`ScrollHandle`、`list` 的
/// `ListState`、网格的 `GridState` 或 `NestedScrollState`）。不加颜色、内边距和尺寸，露出
/// 来的是后面的底色。
///
/// ```
/// @kit.PullRefresh::new(self.refresh, self.list, @ui.list(self.list, style, row))
/// .on_refresh((_, app) => entity.update(app, (this, cx) => this.reload(cx)))
/// ```
pub struct PullRefresh {
  priv state : PullRefreshState
  priv target : &@ui.ScrollTarget
  priv child : @ui.AnyElement
  priv mut on_refresh : ((@ui.Window, @ui.App) -> Unit)?
  priv mut indicator : ((PullRefreshStatus) -> @ui.AnyElement)?
  priv mut height : Float
  priv mut threshold : Float
  priv mut top_inset : Float
  priv mut label : String?
  /// 本帧的命中区域、画指示器的元素
  priv mut hitbox : @ui.HitboxId?
  priv mut shown : @ui.AnyElement?
  /// 有读屏时包在 `child` 外面、带“刷新”动作的节点
  priv mut group : @ui.AnyElement?
}

///|
pub fn[T : @ui.ScrollTarget] PullRefresh::new(
  state : PullRefreshState,
  target : T,
  child : @ui.AnyElement,
) -> PullRefresh {
  {
    state,
    target: target as &@ui.ScrollTarget,
    child,
    on_refresh: None,
    indicator: None,
    height: pull_refresh_height,
    threshold: pull_refresh_threshold,
    top_inset: 0.0,
    label: None,
    hitbox: None,
    shown: None,
    group: None,
  }
}

///|
/// 开始刷新时调用一次，完成后要调用 `PullRefreshState::finish`。没有设置时拉不动。
pub fn PullRefresh::on_refresh(
  self : PullRefresh,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> PullRefresh {
  self.on_refresh = Some(handler)
  self
}

///|
/// 换掉默认的指示器（转圈）。元素占满指示器那一条，高度见 `PullRefresh::extents`；放了
/// 文字、那个高度放不下（字号放大）时按内容长高，阈值跟着远同样的距离。
pub fn PullRefresh::indicator(
  self : PullRefresh,
  render : (PullRefreshStatus) -> @ui.AnyElement,
) -> PullRefresh {
  self.indicator = Some(render)
  self
}

///|
/// 刷新时指示器占的高度 `height`（默认 56），和拉到多高松手才刷新 `threshold`
/// （默认 64）。
pub fn PullRefresh::extents(
  self : PullRefresh,
  height : Float,
  threshold : Float,
) -> PullRefresh {
  if !(height > 0.0 && threshold > 0.0) {
    abort("下拉刷新的高度和阈值必须大于 0")
  }
  self.height = height
  self.threshold = threshold
  self
}

///|
/// 指示器从区域顶边往下多远开始露出（默认 0）。内容从浮动的标题栏下面滚过、自己在最上面
/// 留了空时，传标题栏的高度，指示器就不会和标题栏叠在一起。只挪指示器：内容推下去的
/// 距离和阈值不变。
pub fn PullRefresh::top_inset(self : PullRefresh, inset : Float) -> PullRefresh {
  if !(inset >= 0.0) {
    abort("下拉刷新指示器的顶部留空不能小于 0")
  }
  self.top_inset = inset
  self
}

///|
/// 读屏里触发刷新的动作的名字，默认是“刷新”。
pub fn PullRefresh::a11y_label(
  self : PullRefresh,
  label : String,
) -> PullRefresh {
  self.label = Some(label)
  self
}

///|
/// 指示器按内容长高了多少，阈值就远多少，过阈值时指示器总是完整露出。阈值不能超过区域
/// 的一半多一点：很矮的列表也拉得到。
fn PullRefresh::reach(self : PullRefresh, extent : Float) -> Float {
  (self.threshold + self.state.height - self.height).min(extent * 0.6)
}

///|
/// 触发刷新：先进入刷新状态再通知应用，应用可以当场就 `finish`。
fn PullRefresh::trigger(
  self : PullRefresh,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  guard self.on_refresh is Some(handler) && !self.state.refreshing else {
    return
  }
  self.state.enter(app.now())
  if window.accessibility_active() {
    window.announce(KitStrings::of(window).pull_refreshing)
  }
  handler(window, app)
}

///|
/// 手指离开：过了阈值就刷新，否则弹回去。
fn PullRefresh::release(
  self : PullRefresh,
  extent : Float,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let state = self.state
  guard state.physics.is_dragging() else { return }
  if state.armed && !state.refreshing && state.extent() >= self.reach(extent) {
    self.trigger(window, app)
  } else {
    state.physics.let_go(0.0)
    state.sampled_at = Some(app.now())
  }
}

///|
pub impl @ui.IntoElement for PullRefresh with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
pub extend PullRefresh with @ui.IntoElement::{into_any}

///|
pub impl @ui.Element for PullRefresh with fn request_layout(self, window) {
  // 不另占布局节点：位置就是 `child` 的位置
  self.child.request_layout(window)
}

///|
/// 指示器这一帧的高度。刷新中位置已经全露出来的，跟着一起变高变矮。
fn PullRefreshState::resize(self : PullRefreshState, height : Float) -> Unit {
  if height == self.height {
    return
  }
  self.open = if self.open == self.height {
    height
  } else {
    self.open.min(height)
  }
  self.height = height
}

///|
pub impl @ui.Element for PullRefresh with fn prepaint(self, bounds, window) {
  let app = window.app()
  let state = self.state
  if !state.refreshing && state.extent() <= 0.0 {
    state.height = self.height
  }
  if state.completed {
    state.completed = false
    if window.accessibility_active() {
      window.announce(KitStrings::of(window).pull_refreshed)
    }
  }
  if state.contact.taken(window) {
    state.contact.down = false
    // 手势被别的元素拿走，不算松手
    state.armed = false
    self.release(bounds.height, window, app)
  }
  if state.contact.down && state.contact.touch && state.physics.is_dragging() {
    // 按着的时候一直画，手势被接管而没有事件也能及时弹回
    window.request_animation_frame()
  }
  if app.reduce_motion() && !state.physics.is_dragging() {
    state.physics.reset()
  }
  if state.sampled_at is Some(at) {
    let now = app.now()
    state.sampled_at = Some(now)
    if state.physics.step(overscroll_seconds(now - at)) {
      window.request_animation_frame()
    } else {
      state.sampled_at = None
    }
  }
  // 刷新期间内容被代码滚到了别处：顶边不在视野里，不留指示器的位置
  if state.open > 0.0 &&
    !state.physics.is_dragging() &&
    self.target.scroll_room(-1.0) != 0.0 {
    state.open = 0.0
    state.physics.reset()
  }
  self.hitbox = Some(window.insert_hitbox(bounds))
  if state.extent() > 0.0 {
    let status = self.status(bounds.height)
    let content = match self.indicator {
      Some(render) => render(status)
      None => default_indicator(status)
    }
    let element = @ui.div()
      .w_full()
      .min_h(self.height)
      .flex_row()
      .child(@ui.div().flex_1().min_w(0.0).child(content))
      .into_any()
    let (_, height) = element.layout_as_root(
      state.root,
      Definite(bounds.width),
      MaxContent,
      window,
    )
    state.resize(height)
    // 没全露出来时贴着内容，拉过头时停在空白中间
    let gap = state.extent() - height
    let y = if gap < 0.0 { gap } else { gap / 2.0 }
    let area = self.indicator_area(bounds)
    window.with_content_mask(area, () => {
      element.prepaint_at(bounds.x, area.y + y, window)
    })
    self.shown = Some(element)
  }
  let shown = state.extent()
  window.with_content_mask(bounds, () => {
    if self.on_refresh is Some(_) && window.accessibility_recording() {
      let group = self.accessible_group(shown, window)
      group.prepaint_offset(bounds, 0.0, 0.0, window)
      self.group = Some(group)
    } else {
      self.child.prepaint_offset(bounds, 0.0, shown, window)
    }
  })
}

///|
/// 指示器露出的那一条。
fn PullRefresh::indicator_area(
  self : PullRefresh,
  bounds : @scene.Bounds,
) -> @scene.Bounds {
  let height = self.state.extent().min(bounds.height - self.top_inset).max(0.0)
  @scene.Bounds::new(bounds.x, bounds.y + self.top_inset, bounds.width, height)
}

///|
/// 带“刷新”动作的读屏节点，把 `child` 放在里面。它不参加布局，也不加编号：里面的元素
/// 按编号路径保存的状态和没有读屏时是同一份。
///
/// 分组本身不一定停得住读屏的焦点（iOS 的容器、Android 没有名字的分组），所以最前面
/// 再放一个只有语义的“刷新”按钮：顶边 1 像素高，不画、不接鼠标，也不挡住第一行。
fn PullRefresh::accessible_group(
  self : PullRefresh,
  shown : Float,
  window : @ui.Window,
) -> @ui.AnyElement {
  let label = self.label.unwrap_or(KitStrings::of(window).pull_refresh)
  let run = (_ : @ui.ActionRequest, window : @ui.Window, app : @ui.App) => {
    self.trigger(window, app)
    window.refresh()
  }
  let button = @ui.div()
    .a11y_role(Button)
    .a11y_label(label)
    .a11y_on_action(Click, run)
  let group = @ui.div()
    .a11y_role(Group)
    .a11y_on_custom_action(pull_refresh_action_id, label, run)
    .lazy_children(0.0, (bounds, _, _, window) => {
      let button = button.into_any()
      button.prepaint_offset(
        @scene.Bounds::new(bounds.x, bounds.y, bounds.width, 1.0),
        0.0,
        0.0,
        window,
      )
      self.child.prepaint_offset(bounds, 0.0, shown, window)
      [button, self.child]
    })
  if self.state.refreshing {
    button.a11y_busy() |> ignore
    group.a11y_busy() |> ignore
  }
  group.into_any()
}

///|
fn PullRefresh::status(self : PullRefresh, extent : Float) -> PullRefreshStatus {
  let state = self.state
  if state.refreshing {
    return Refreshing
  }
  if !state.physics.is_dragging() || !state.armed {
    return Closing
  }
  let progress = state.extent() / self.reach(extent)
  if progress >= 1.0 {
    Ready
  } else {
    Pulling(progress)
  }
}

///|
/// 默认的指示器：下拉时箭头圈跟着转，过了阈值变成主题色，刷新时换成转圈。
fn default_indicator(status : PullRefreshStatus) -> @ui.AnyElement {
  let c = Theme::global().colors
  let turn = Float::from_double(@math.PI * 2.0)
  let arrow = (progress : Float, color : @scene.Rgba) => {
    @ui.div()
    .size(20.0)
    .flex_none()
    .opacity(progress.clamp(min=0.15, max=1.0))
    .rotate(progress * turn * 0.75)
    .child(@icons.icon(RefreshCw).size(20.0).text_color(color).decorative())
  }
  let icon = match status {
    Pulling(progress) => arrow(progress, c.muted_foreground)
    Ready => arrow(1.0, c.primary)
    Closing => arrow(0.4, c.muted_foreground)
    Refreshing =>
      @ui.div().flex_none().child(Spinner::new().color(c.muted_foreground))
  }
  @ui.div()
  .size_full()
  .flex_row()
  .items_center()
  .justify_center()
  .child(icon)
  .into_any()
}

///|
pub impl @ui.Element for PullRefresh with fn paint(self, bounds, window) {
  guard self.hitbox is Some(hitbox) else { return }
  if self.on_refresh is Some(_) || self.state.extent() > 0.0 {
    self.register(hitbox, bounds.height, window)
  }
  window.with_content_mask(bounds, () => {
    match self.group {
      Some(group) => group.paint(window)
      None => self.child.paint(window)
    }
  })
  // 画在内容上面：有 `top_inset` 时，内容自己的底色会铺到指示器那一条
  if self.shown is Some(indicator) {
    window.with_content_mask(self.indicator_area(bounds), () => {
      indicator.paint(window)
    })
  }
}

///|
/// 在子元素之前登记，捕获阶段先收到：顶边的位移归自己，别的照常交给 `child`。按下和
/// 抬起一律放行，里面的回弹要靠它们认出手势。
fn PullRefresh::register(
  self : PullRefresh,
  hitbox : @ui.HitboxId,
  extent : Float,
  window : @ui.Window,
) -> Unit {
  let state = self.state
  let target = self.target
  let view = window.current_view()
  window.on_content_scroll(
    target.scroll_key(),
    hitbox,
    Capture,
    id="pull-refresh",
    (e, momentum, window, app) => {
      if state.contact.follow(e, momentum, window) {
        if state.contact.cancelled(window) {
          state.armed = false
        }
        self.release(extent, window, app)
        window.redraw_view(view)
      }
      if e.touch_phase == Started {
        state.armed = !state.refreshing
        if state.physics.is_moving() {
          // 接住正在收起的指示器
          state.physics.begin(extent)
          state.sampled_at = None
        }
        state.ongoing.lock(0.0, 0.0, Started, app.now()) |> ignore
        return
      }
      if e.touch_phase == Ended {
        return
      }
      let (dx, dy) = state.ongoing.lock(
        e.delta_x,
        e.delta_y,
        e.touch_phase,
        app.now(),
      )
      if dy == 0.0 || dx.abs() > dy.abs() {
        return
      }
      let shown = state.extent() > 0.0
      if state.contact.down && e.precise {
        // 内容自己用得完就不插手；正好越过顶边的那一下由这里分成两段
        if dy > 0.0 {
          let room = -target.scroll_room(-dy)
          if room >= dy || self.on_refresh is None {
            return
          }
          target.scroll_content(-dy) |> ignore
          state.pull(dy - room, extent) |> ignore
        } else if shown {
          let rest = state.pull(dy, extent)
          if rest < 0.0 {
            target.scroll_content(-rest) |> ignore
          }
        } else {
          return
        }
        window.redraw_view(view)
        window.stop_propagation()
        return
      }
      // 惯性和鼠标滚轮拉不动指示器，只在刷新期间像滚内容一样推走、滚回它的位置
      if state.refreshing {
        let before = state.open
        if dy < 0.0 && shown {
          let rest = state.shift(dy)
          if rest < 0.0 {
            target.scroll_content(-rest) |> ignore
          }
        } else if dy > 0.0 && before < state.height {
          let room = -target.scroll_room(-dy)
          if room >= dy {
            return
          }
          target.scroll_content(-dy) |> ignore
          state.shift(dy - room) |> ignore
        } else if !shown {
          return
        }
        if state.open != before {
          window.redraw_view(view)
          window.stop_propagation()
          return
        }
      }
      if shown && dy > 0.0 {
        // 松手后剩下的惯性不再推顶边。画面没有动，自己推算惯性的宿主据此停下；单独交来
        // 的惯性不算用掉，同样会停
        if !momentum {
          window.stop_propagation()
        }
      }
    },
  )
}
