// 列表行的侧滑操作，行为参照 iOS 的 `UISwipeActionsConfiguration` 和 Flutter 的
// `Dismissible`：把行往一侧拖，露出后面的按钮；拖过大半行松手直接执行最靠边的那个。
// 会让这一行消失的操作（删除、归档）先滑出去、再收起高度，然后才通知应用。
//
// 触屏手势走 `Div::on_touch(horizontal=true)`：宿主先判断系统返回手势，再问这里要不要
// 横滑，最后才是竖向滚动，所以 iOS 从左边缘返回、上下滚列表都不会误开。触控板用两指
// 横滑。从右往左布局时两侧对调。
//
// 每一行按应用给的编号记状态，和它在第几行无关：动画期间列表增删、重排，动画仍跟着
// 原来那一行。

///|
/// 一个按钮的宽度。
let swipe_action_width : Float = 76.0

///|
/// 滑出去和收起高度各用多久（毫秒）。
let swipe_leave_slide : Double = 180.0

///|
let swipe_leave_collapse : Double = 180.0

///|
/// 侧滑出来的一个操作。
pub struct SwipeAction {
  priv id : String
  priv label : String
  priv run : (String, @ui.Window, @ui.App) -> Unit
  priv mut icon : @icons.IconName?
  priv mut color : @scene.Rgba?
  priv mut dismisses : Bool
}

///|
/// `id` 在同一行里唯一，`label` 是按钮上的字、也是读屏里的动作名。`run` 的第一个参数是
/// 行的编号：执行时这一行可能已经不在原来的位置，要按编号找数据，不要用下标。
pub fn SwipeAction::new(
  id : String,
  label : String,
  run : (String, @ui.Window, @ui.App) -> Unit,
) -> SwipeAction {
  { id, label, run, icon: None, color: None, dismisses: false, }
}

///|
pub fn SwipeAction::icon(
  self : SwipeAction,
  icon : @icons.IconName,
) -> SwipeAction {
  self.icon = Some(icon)
  self
}

///|
/// 按钮的底色，默认是主题色，会让行消失的操作是危险色。图标和字按底色的深浅用白色或
/// 近黑色。
pub fn SwipeAction::color(
  self : SwipeAction,
  color : @scene.Rgba,
) -> SwipeAction {
  self.color = Some(color)
  self
}

///|
/// 执行后这一行会消失（删除、归档）：先播放滑出和收起，播完再调用 `run`，应用在里面
/// 去掉这一行的数据。没去掉的话这一行回到原来的样子。
pub fn SwipeAction::dismisses(self : SwipeAction) -> SwipeAction {
  self.dismisses = true
  self
}

///|
/// 正在消失的一行。
priv struct SwipeLeave {
  started_at : Double
  from : Float
  /// 往哪边滑出去：1 往右，-1 往左
  side : Float
  /// 开始时的行高
  height : Float
  /// 触发的操作；这一行还在画的时候每帧换成最新的
  mut action : SwipeAction
}

///|
/// 有位移或者正在消失的一行。
priv struct SwipeRow {
  glide : Glide
  mut leave : SwipeLeave?
  root : @ui.LayoutRoot
  /// 量按钮宽度用的布局树
  measure_root : @ui.LayoutRoot
}

///|
/// 正在拖的一行。
priv struct SwipeDrag {
  id : String
  /// 手指位置，触控板为 0
  mut x : Float
  /// 没有加阻力的位移
  mut raw : Float
  mut velocity : Float
  mut moved_at : Double
  /// 开始拖之前已经展开
  was_open : Bool
}

///|
/// 一个列表共用一份，由视图持有并跨帧保留，交给每一行的 `SwipeActions`。同一时刻只有
/// 一行展开。
pub struct SwipeActionsState {
  priv rows : Map[String, SwipeRow]
  /// 展开着的行
  priv mut open : String?
  priv mut drag : SwipeDrag?
  priv contact : ScrollContact
  priv ongoing : OngoingScroll
  /// 登记触控板滚动用
  priv key : @ui.ScrollHandle
}

///|
pub fn SwipeActionsState::new() -> SwipeActionsState {
  {
    rows: Map([]),
    open: None,
    drag: None,
    contact: ScrollContact::new(),
    ongoing: OngoingScroll::new(),
    key: @ui.ScrollHandle::new(),
  }
}

///|
/// 展开着操作按钮的行的编号。
pub fn SwipeActionsState::open_row(self : SwipeActionsState) -> String? {
  self.open
}

///|
/// 收起展开的行。
pub fn SwipeActionsState::close(
  self : SwipeActionsState,
  app : @ui.App,
) -> Unit {
  if self.open is Some(_) {
    self.close_except("", app)
    app.refresh_windows()
  }
}

///|
/// 除了 `id`，别的行都收起来（正在消失的不管）。
fn SwipeActionsState::close_except(
  self : SwipeActionsState,
  id : String,
  app : @ui.App,
) -> Unit {
  let now = app.now()
  let gone = []
  for key, row in self.rows {
    if key == id || row.leave is Some(_) {
      continue
    }
    if row.glide.target != 0.0 {
      settle_row(row, 0.0, 0.0, app)
    } else if row.glide.sampled_at is Some(at) && now - at > 1000.0 {
      // 早该停下却没再画过：这一行已经不在视野里或者数据没了
      gone.push(key)
    }
  }
  for key in gone {
    self.rows.remove(key)
  }
  if self.open is Some(open) && open != id {
    self.open = None
  }
}

///|
/// 滑到 `target`；系统要求减少动态效果时直接到位。
fn settle_row(
  row : SwipeRow,
  target : Float,
  velocity : Float,
  app : @ui.App,
) -> Unit {
  if app.reduce_motion() {
    row.glide.hold(target)
  } else {
    row.glide.go(target, velocity, app.now())
  }
}

///|
fn SwipeActionsState::row(self : SwipeActionsState, id : String) -> SwipeRow {
  match self.rows.get(id) {
    Some(row) => row
    None => {
      let row = {
        glide: Glide::new(),
        leave: None,
        root: @ui.LayoutRoot::new(),
        measure_root: @ui.LayoutRoot::new(),
      }
      self.rows[id] = row
      row
    }
  }
}

///|
/// 消失的动画播完：先忘掉这一行的状态再通知应用，应用没去掉它就恢复原样。这一行滚到
/// 了视野外面也照样执行。
fn SwipeActionsState::finish_leave(
  self : SwipeActionsState,
  id : String,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  guard self.rows.get(id) is Some({ leave: Some(leave), .. }) else { return }
  self.rows.remove(id)
  (leave.action.run)(id, window, app)
  window.refresh()
}

///|
/// 可以左右滑出操作的一行，包住行的内容 `content`（要有不透明的底色，宽度占满）。
///
/// ```
/// @kit.SwipeActions::new(self.swipes, mail.id, row)
///   .trailing([
///     @kit.SwipeAction::new("delete", "删除", remove).icon(Trash).dismisses(),
///     @kit.SwipeAction::new("flag", "标记", flag).icon(Pin),
///   ])
/// ```
///
/// 行高不一的 `list` 里，消失的行收起高度，下面的行跟上来；`uniform_list` 的行高固定，
/// 只有滑出去的动画，数据去掉以后下面的行才跟上来。
pub struct SwipeActions {
  priv state : SwipeActionsState
  priv id : String
  priv content : @ui.AnyElement
  priv mut leading : Array[SwipeAction]
  priv mut trailing : Array[SwipeAction]
  priv mut full_swipe : Bool
  priv mut merge : Bool
}

///|
/// `id` 是这一行数据的编号，在列表里唯一、不随位置变化。
pub fn[E : @ui.IntoElement] SwipeActions::new(
  state : SwipeActionsState,
  id : String,
  content : E,
) -> SwipeActions {
  {
    state,
    id,
    content: content.into_any(),
    leading: [],
    trailing: [],
    full_swipe: true,
    merge: true,
  }
}

///|
/// 起点边（从左往右时是左边）的操作，第一个最靠边，拖过阈值时执行它。
pub fn SwipeActions::leading(
  self : SwipeActions,
  actions : Array[SwipeAction],
) -> SwipeActions {
  self.leading = actions
  self
}

///|
/// 终点边（从左往右时是右边）的操作，第一个最靠边，拖过阈值时执行它。
pub fn SwipeActions::trailing(
  self : SwipeActions,
  actions : Array[SwipeAction],
) -> SwipeActions {
  self.trailing = actions
  self
}

///|
/// 拖过大半行松手时直接执行最靠边的操作，默认开。关掉后只能点按钮。
pub fn SwipeActions::full_swipe(
  self : SwipeActions,
  enabled : Bool,
) -> SwipeActions {
  self.full_swipe = enabled
  self
}

///|
/// 读屏把整行读成一项（默认），侧滑的操作是它的自定义动作。行里有好几个各自能操作的
/// 控件时传 `false`，保留它们。
pub fn SwipeActions::a11y_merge(
  self : SwipeActions,
  merge : Bool,
) -> SwipeActions {
  self.merge = merge
  self
}

///|
pub impl @ui.IntoElement for SwipeActions with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend SwipeActions with @ui.IntoElement::{into_any}

///|
pub impl @ui.RenderOnce for SwipeActions with fn render(self, window, app) {
  let (left, right) = if @ui.LayoutDirection::global(app).is_rtl() {
    (self.trailing, self.leading)
  } else {
    (self.leading, self.trailing)
  }
  let body = SwipeBody::{
    state: self.state,
    id: self.id,
    content: self.content,
    left,
    right,
    full_swipe: self.full_swipe,
    left_width: Float::from_int(left.length()) * swipe_action_width,
    right_width: Float::from_int(right.length()) * swipe_action_width,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    view: -1,
    panel: None,
    panel_mask: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    hidden: false,
    hitbox: None,
    cover: None,
  }
  let host = @ui.div()
    .id(self.id)
    .w_full()
    .on_touch(
      (event, window, app) => body.touch(event, window, app),
      horizontal=true,
    )
  if window.accessibility_recording() {
    host.a11y_role(ListItem) |> ignore
    if self.merge {
      host.a11y_merge_descendants() |> ignore
    }
    let mut n = 0
    for side in [left, right] {
      for action in side {
        n += 1
        host.a11y_on_custom_action(n, action.label, (_, window, app) => {
          body.perform(action, window, app)
        })
        |> ignore
      }
    }
  }
  host.child(@ui.AnyElement::new(body)).into_any()
}

///|
/// 行的内容和它后面的按钮。按钮只在露出来时才建。
priv struct SwipeBody {
  state : SwipeActionsState
  id : String
  content : @ui.AnyElement
  /// 屏幕上左边、右边的操作，第一个最靠边
  left : Array[SwipeAction]
  right : Array[SwipeAction]
  full_swipe : Bool
  /// 两侧按钮的总宽度。没有动过的行不量，按最小宽度估计；开始拖以后每帧按文字量
  mut left_width : Float
  mut right_width : Float
  /// 本帧的位置和所在的视图
  mut bounds : @scene.Bounds
  mut view : Int32
  mut panel : @ui.AnyElement?
  mut panel_mask : @scene.Bounds
  /// 内容已经整个滑出去了，不建也不画
  mut hidden : Bool
  /// 有触控板时认出鼠标在不在这一行
  mut hitbox : @ui.HitboxId?
  /// 展开时内容露出的部分：点它是收起，不是点里面的东西
  mut cover : @ui.HitboxId?
}

///|
fn SwipeBody::side(self : SwipeBody, offset : Float) -> Array[SwipeAction] {
  if offset > 0.0 {
    self.left
  } else {
    self.right
  }
}

///|
/// 内容往 `offset` 那边移开时，露出来的那一侧按钮的总宽度。
fn SwipeBody::buttons_width(self : SwipeBody, offset : Float) -> Float {
  if offset > 0.0 {
    self.left_width
  } else {
    self.right_width
  }
}

///|
/// 拖过它松手就直接执行：大半行，并且明显超过按钮的宽度。
fn SwipeBody::full_at(self : SwipeBody, offset : Float) -> Float {
  let width = self.bounds.width
  (width * 0.55).max(self.buttons_width(offset) + 24.0).min(width * 0.95)
}

///|
/// 拖了 `raw` 时内容画在哪里：拖过按钮以后，能直接执行就继续跟手，否则越拖越沉。
fn SwipeBody::resist(self : SwipeBody, raw : Float) -> Float {
  let buttons = self.buttons_width(raw)
  if self.full_swipe || raw.abs() <= buttons {
    raw
  } else {
    raw.signum() * (buttons + (raw.abs() - buttons) * 0.2)
  }
}

///|
/// 开始拖这一行：别的行收起来。正在消失的行拖不动。
fn SwipeBody::begin_drag(self : SwipeBody, x : Float, app : @ui.App) -> Unit {
  let state = self.state
  let row = state.row(self.id)
  if row.leave is Some(_) {
    return
  }
  state.close_except(self.id, app)
  let was_open = state.open == Some(self.id)
  row.glide.hold(row.glide.value)
  state.drag = Some({
    id: self.id,
    x,
    raw: row.glide.value,
    velocity: 0.0,
    moved_at: app.now(),
    was_open,
  })
}

///|
fn SwipeBody::current_drag(self : SwipeBody) -> SwipeDrag? {
  match self.state.drag {
    Some(drag) if drag.id == self.id => Some(drag)
    _ => None
  }
}

///|
fn SwipeBody::drag_by(
  self : SwipeBody,
  drag : SwipeDrag,
  dx : Float,
  app : @ui.App,
) -> Unit {
  let width = self.bounds.width
  drag.raw = (drag.raw + dx).clamp(
    min=if self.right.is_empty() { 0.0 } else { -width },
    max=if self.left.is_empty() { 0.0 } else { width },
  )
  let now = app.now()
  let dt = now - drag.moved_at
  if dt > 0.0 {
    let speed = dx * 1000.0 / Float::from_double(dt)
    // 停住一会儿再动，之前的速度不算
    drag.velocity = if dt > 80.0 {
      speed
    } else {
      drag.velocity * 0.3 + speed * 0.7
    }
    drag.moved_at = now
  }
  self.state.row(self.id).glide.hold(self.resist(drag.raw))
}

///|
/// 松手：拖得够远直接执行，否则按位置和速度决定展开还是收起。
fn SwipeBody::end_drag(
  self : SwipeBody,
  drag : SwipeDrag,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let state = self.state
  state.drag = None
  let row = state.row(self.id)
  let offset = row.glide.value
  let actions = self.side(offset)
  if offset == 0.0 || actions.is_empty() {
    self.close_row(row, app)
    return
  }
  if self.full_swipe && offset.abs() >= self.full_at(offset) {
    self.perform(actions[0], window, app)
    return
  }
  let velocity = if app.now() - drag.moved_at > 80.0 {
    0.0F
  } else {
    drag.velocity
  }
  let side = offset.signum()
  let buttons = self.buttons_width(offset)
  // 甩一下也算：按松手的速度再往前算一小段
  if side * (offset + velocity * 0.12) > buttons / 2.0 {
    state.open = Some(self.id)
    settle_row(row, side * buttons, velocity, app)
  } else {
    self.close_row(row, app)
  }
}

///|
fn SwipeBody::close_row(
  self : SwipeBody,
  row : SwipeRow,
  app : @ui.App,
) -> Unit {
  if self.state.open == Some(self.id) {
    self.state.open = None
  }
  settle_row(row, 0.0, 0.0, app)
}

///|
/// 手势被系统或别的手势拿走：回到拖之前的样子，不执行。
fn SwipeBody::cancel_drag(self : SwipeBody, app : @ui.App) -> Unit {
  guard self.current_drag() is Some(drag) else { return }
  self.state.drag = None
  let row = self.state.row(self.id)
  let offset = row.glide.value
  if drag.was_open && offset != 0.0 && !self.side(offset).is_empty() {
    settle_row(row, offset.signum() * self.buttons_width(offset), 0.0, app)
  } else {
    self.close_row(row, app)
  }
}

///|
/// 执行一个操作：点按钮、拖过阈值、读屏的动作都走这里。
fn SwipeBody::perform(
  self : SwipeBody,
  action : SwipeAction,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let state = self.state
  let row = state.row(self.id)
  if row.leave is Some(_) {
    return
  }
  state.drag = None
  if state.open == Some(self.id) {
    state.open = None
  }
  if !action.dismisses {
    settle_row(row, 0.0, 0.0, app)
    (action.run)(self.id, window, app)
    window.redraw_view(self.view)
    return
  }
  if app.reduce_motion() {
    state.rows.remove(self.id)
    (action.run)(self.id, window, app)
    window.refresh()
    return
  }
  let offset = row.glide.value
  let side = if offset != 0.0 {
    offset.signum()
  } else if self.left.iter().any(a => a.id == action.id) {
    1.0
  } else {
    -1.0
  }
  row.glide.hold(offset)
  row.leave = Some({
    started_at: app.now(),
    from: offset,
    side,
    height: self.bounds.height,
    action,
  })
  let id = self.id
  app.after(swipe_leave_slide + swipe_leave_collapse, app => {
    state.finish_leave(id, window, app)
  })
  |> ignore
  window.redraw_view(self.view)
}

///|
/// 触屏手势。`Move` 只在横向接管以后才来，第一次以它的位置为起点，不把阈值里走过的
/// 距离一下补上。
fn SwipeBody::touch(
  self : SwipeBody,
  event : @ui.TouchEvent,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  match event {
    Down(_) => return
    Move(point) =>
      match self.current_drag() {
        Some(drag) => {
          self.drag_by(drag, point.x - drag.x, app)
          drag.x = point.x
        }
        None => self.begin_drag(point.x, app)
      }
    Up(_) => {
      guard self.current_drag() is Some(drag) else { return }
      self.end_drag(drag, window, app)
    }
    Cancel => {
      guard self.current_drag() is Some(_) else { return }
      self.cancel_drag(app)
    }
  }
  window.redraw_view(self.view)
}

///|
impl @ui.Element for SwipeBody with fn request_layout(self, window) {
  let now = window.app().now()
  if self.state.rows.get(self.id) is Some({ leave: Some(leave), .. }) &&
    now - leave.started_at >= swipe_leave_slide {
    // 内容已经滑出去了，只剩收起高度
    self.hidden = true
    let progress = Float::from_double(
      (now - leave.started_at - swipe_leave_slide) / swipe_leave_collapse,
    ).min(1.0)
    return window.request_layout(
      @ui.div()
      .w_full()
      .h(leave.height * (1.0 - @ui.ease_out_cubic(progress)))
      .style(),
      [],
    )
  }
  self.content.request_layout(window)
}

///|
impl @ui.Element for SwipeBody with fn prepaint(self, bounds, window) {
  self.bounds = bounds
  self.view = window.current_view()
  self.hitbox = Some(window.insert_hitbox(bounds))
  let state = self.state
  guard state.rows.get(self.id) is Some(row) else {
    self.content.prepaint_offset(bounds, 0.0, 0.0, window)
    return
  }
  self.left_width = self.measure(self.left, row, window)
  self.right_width = self.measure(self.right, row, window)
  self.follow_buttons(row)
  let now = window.app().now()
  let offset = match row.leave {
    Some(leave) => {
      window.request_animation_frame()
      // 重画后换成最新的回调：它可能捕获了这一帧的数据
      for action in self.side(leave.side) {
        if action.id == leave.action.id {
          leave.action = action
        }
      }
      let progress = Float::from_double(
        (now - leave.started_at) / swipe_leave_slide,
      ).min(1.0)
      leave.from +
      (leave.side * bounds.width - leave.from) * @ui.ease_out_cubic(progress)
    }
    None => {
      if row.glide.step(now) {
        window.request_animation_frame()
      }
      row.glide.value
    }
  }
  if offset == 0.0 && row.leave is None && self.current_drag() is None {
    if row.glide.sampled_at is None {
      state.rows.remove(self.id)
    }
    self.content.prepaint_offset(bounds, 0.0, 0.0, window)
    return
  }
  if offset != 0.0 {
    self.prepaint_buttons(row, offset, window)
  }
  if self.hidden {
    return
  }
  window.with_content_mask(bounds, () => {
    if state.open == Some(self.id) {
      self.cover = Some(
        window.insert_hitbox(
          @scene.Bounds::new(
            bounds.x + offset,
            bounds.y,
            bounds.width,
            bounds.height,
          ),
        ),
      )
    }
    self.content.prepaint_offset(bounds, offset, 0.0, window)
  })
}

///|
/// 一侧按钮按文字排开的总宽度。字号很大、按钮很多时最多占行宽的八成，留一截内容可以
/// 点回去，放不下的字省略。
fn SwipeBody::measure(
  self : SwipeBody,
  actions : Array[SwipeAction],
  row : SwipeRow,
  window : @ui.Window,
) -> Float {
  if actions.is_empty() {
    return 0.0
  }
  let panel = @ui.div().h_full().flex_row()
  for action in actions {
    panel.child(self.button(action, false, false, window)) |> ignore
  }
  let (width, _) = panel
    .into_any()
    .layout_as_root(
      row.measure_root,
      MaxContent,
      Definite(self.bounds.height),
      window,
    )
  width.min(self.bounds.width * 0.8)
}

///|
/// 展开着的时候按钮变宽了（文字倍数、按钮的字、行宽变了）：停住的立刻跟到新宽度，还在
/// 滑的改滑到那里。
fn SwipeBody::follow_buttons(self : SwipeBody, row : SwipeRow) -> Unit {
  guard self.state.open == Some(self.id) &&
    self.current_drag() is None &&
    row.leave is None else {
    return
  }
  let glide = row.glide
  let target = glide.target.signum() * self.buttons_width(glide.target)
  if target == glide.target {
    return
  }
  if glide.sampled_at is Some(_) {
    glide.target = target
  } else {
    glide.hold(target)
  }
}

///|
/// 内容让出来的那一条里的按钮。按钮贴着边，内容移开多少露出多少；拖过阈值或者正在
/// 消失时，最靠边的操作占满整条。
fn SwipeBody::prepaint_buttons(
  self : SwipeBody,
  row : SwipeRow,
  offset : Float,
  window : @ui.Window,
) -> Unit {
  let bounds = self.bounds
  let actions = self.side(offset)
  guard !actions.is_empty() else { return }
  let shown = offset.abs()
  let only : SwipeAction? = match row.leave {
    Some(leave) => Some(leave.action)
    None if self.full_swipe && shown >= self.full_at(offset) => Some(actions[0])
    None => None
  }
  let at_left = offset > 0.0
  let width = shown.max(self.buttons_width(offset))
  let panel = @ui.div().size_full().flex_row()
  match only {
    Some(action) =>
      panel.child(self.button(action, at_left, true, window)) |> ignore
    None =>
      if at_left {
        for action in actions {
          panel.child(self.button(action, at_left, false, window)) |> ignore
        }
      } else {
        for i = actions.length() - 1; i >= 0; i = i - 1 {
          panel.child(self.button(actions[i], at_left, false, window)) |> ignore
        }
      }
  }
  let panel = panel.into_any()
  panel.layout_as_root(
    row.root,
    Definite(width),
    Definite(bounds.height),
    window,
  )
  |> ignore
  self.panel_mask = @scene.Bounds::new(
    if at_left {
      bounds.x
    } else {
      bounds.right() - shown
    },
    bounds.y,
    shown,
    bounds.height,
  )
  window.with_content_mask(self.panel_mask, () => {
    panel.prepaint_at(
      if at_left {
        bounds.x
      } else {
        bounds.right() - width
      },
      bounds.y,
      window,
    )
  })
  self.panel = Some(panel)
}

///|
/// 实底 `color` 上读得清的文字颜色：白字的对比度够 3:1 就用白的，否则用近黑色。主题里
/// 和危险色配套的前景色是给浅色提示用的，深色主题下压在实底上看不清。
fn text_on(color : @scene.Rgba) -> @scene.Rgba {
  let linear = (v : Float) => {
    if v <= 0.04045 {
      v / 12.92
    } else {
      @math.powf((v + 0.055) / 1.055, 2.4)
    }
  }
  let luminance : Float = 0.2126 * linear(color.r) +
    0.7152 * linear(color.g) +
    0.0722 * linear(color.b)
  // (1 + 0.05) / (亮度 + 0.05) >= 3
  if luminance <= 0.3 {
    @scene.rgb(0xFFFFFFU)
  } else {
    @scene.rgb(0x0A0A0AU)
  }
}

///|
/// 按钮里图标的边长、图标和字的间距、字的行高（没放大的值）。
let swipe_icon_size : Float = 18.0

///|
let swipe_icon_gap : Float = 4.0

///|
let swipe_label_line : Float = 16.0

///|
/// 一个按钮，宽度按文字、不小于 `swipe_action_width`；`alone` 是占满整条的那个，图标和
/// 字靠着内容那一边。按钮和行一样高：行矮得放不下两层时只留字，一行字也放不下时字不再
/// 放大。
fn SwipeBody::button(
  self : SwipeBody,
  action : SwipeAction,
  at_left : Bool,
  alone : Bool,
  window : @ui.Window,
) -> @ui.Div {
  let c = Theme::global().colors
  let color = match action.color {
    Some(color) => color
    None => if action.dismisses { c.danger } else { c.primary }
  }
  let text = text_on(color)
  // 收起高度的动画期间按原来的行高排，图标和字不跳
  let height = match self.state.rows.get(self.id) {
    Some({ leave: Some(leave), .. }) => leave.height
    _ => self.bounds.height
  }
  let face = @ui.div()
    .min_w(if alone { swipe_action_width } else { 0.0 })
    .h_full()
    .flex_col()
    .items_center()
    .justify_center()
    .gap(swipe_icon_gap)
    .px(8.0)
    .text_size(rem(0.75))
    .line_height(swipe_label_line)
    .max_text_scale((height / swipe_label_line).max(1.0))
    .text_color(text)
  let stacked = swipe_icon_size +
    swipe_icon_gap +
    swipe_label_line * window.text_scale().max(1.0)
  if action.icon is Some(icon) && stacked <= height {
    face.child(@icons.icon(icon).size(swipe_icon_size).decorative()) |> ignore
  }
  face.child(@ui.div().w_full().truncate().text_center().child(action.label))
  |> ignore
  let button = @ui.div()
    .id("\{self.id}-\{action.id}")
    .h_full()
    .flex_grow()
    .min_w(if alone { 0.0 } else { swipe_action_width })
    .overflow_hidden()
    .flex_row()
    .bg(color)
    .cursor_pointer()
    .on_click((_, window, app) => self.perform(action, window, app))
  let button = if !alone {
    button.justify_center()
  } else if at_left {
    button.justify_end()
  } else {
    button.justify_start()
  }
  button.child(face)
}

///|
impl @ui.Element for SwipeBody with fn paint(self, bounds, window) {
  if self.panel is Some(panel) {
    window.with_content_mask(self.panel_mask, () => panel.paint(window))
  }
  if !self.hidden {
    if self.panel is None {
      self.content.paint(window)
    } else {
      window.with_content_mask(bounds, () => self.content.paint(window))
    }
  }
  guard self.hitbox is Some(hitbox) else { return }
  self.register_trackpad(hitbox, window)
  if self.cover is Some(cover) {
    self.register_close(hitbox, cover, window)
  }
}

///|
/// 触控板的两指横滑。捕获阶段处理：外层的列表在子元素之后登记，冒泡阶段它先收到。
fn SwipeBody::register_trackpad(
  self : SwipeBody,
  hitbox : @ui.HitboxId,
  window : @ui.Window,
) -> Unit {
  let state = self.state
  window.on_content_scroll(state.key, hitbox, Capture, id=self.id, (
    e,
    momentum,
    window,
    app,
  ) => {
    if state.contact.follow(e, momentum, window) &&
      self.current_drag() is Some(drag) &&
      !state.contact.touch {
      self.end_drag(drag, window, app)
      window.redraw_view(self.view)
    }
    // 触屏的横滑由 `on_touch` 处理；鼠标滚轮拨不动
    if !e.precise || momentum || state.contact.touch {
      return
    }
    let (dx, dy) = state.ongoing.lock(
      e.delta_x,
      e.delta_y,
      e.touch_phase,
      app.now(),
    )
    if dx.abs() <= dy.abs() || (self.left.is_empty() && self.right.is_empty()) {
      return
    }
    if state.contact.down {
      if self.current_drag() is None {
        self.begin_drag(0.0, app)
      }
      if self.current_drag() is Some(drag) {
        self.drag_by(drag, dx, app)
        window.redraw_view(self.view)
        window.stop_propagation()
      }
    } else if state.rows.contains(self.id) {
      // 松手后的横向惯性不交给外层
      window.stop_propagation()
    }
  })
}

///|
/// 展开时：点内容、点别处、竖着滚动都收起。点内容不会触发里面的点击。
fn SwipeBody::register_close(
  self : SwipeBody,
  hitbox : @ui.HitboxId,
  cover : @ui.HitboxId,
  window : @ui.Window,
) -> Unit {
  let state = self.state
  window.on_mouse_event((event, phase, window, app) => {
    guard phase is Capture && state.open == Some(self.id) else { return }
    let close = match event {
      Down(_) =>
        if window.is_hovered(cover) {
          window.stop_propagation()
          true
        } else {
          !window.is_hovered(hitbox)
        }
      ScrollWheel(e) => e.delta_y.abs() > e.delta_x.abs()
      _ => false
    }
    if close {
      self.close_row(state.row(self.id), app)
      window.redraw_view(self.view)
    }
  })
}
