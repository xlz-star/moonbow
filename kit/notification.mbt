// 通知（toast）：信息、成功、警告、错误四种，带标题、正文、操作按钮和关闭按钮，在屏幕
// 一角堆叠；自动消失、鼠标停在上面时暂停计时、进场和离场动画，位置可配；每条通知写入读屏
// 公告（`Window::announce`）。参照 gpui-component 的 `notification` 模块（Apache-2.0）。
//
// 用法：状态放在 `NotificationCenter` 实体里，把它嵌在应用根视图的最后一个子元素里（它是一层
// 不拦截鼠标的覆盖层，只有通知卡片接收输入）；任何地方都能推送：
//
// ```mbt nocheck
// let center = cx.new_entity(NotificationCenter::new)
// // 根视图 render 的末尾：
// root.child(@ui.view(center))
// // 推送：
// center.update(app, (c, cx) => ignore(c.push(Notification::success("已保存").title("文档"), window, cx)))
// ```
//
// - 位置：`Notification::placement` 给锚点（默认 `TopRight`）。锚点按“起点、终点”理解，从右往左的
//   布局里左右对调（`TopRight` 在左上角）；同一个位置的通知叠成一列，新的在最靠近锚点的一端。
//   窗口窄到同一边的几列会互相盖住时（比如手机上的 `TopCenter` 和 `TopRight`）并成一列，放在
//   其中最早那条的位置；
// - 自动消失：默认 5 秒（`duration` 改），`autohide(false)` 或带操作按钮时不消失；鼠标停在同一个
//   位置的任何一张卡片上时，这个位置所有通知的计时都暂停，移开后按剩下的时间继续（至少 1 秒）；
//   鼠标直接离开窗口也算移开；
// - 同一个 `id` 再推送一次是更新：替换内容、重新计时，没有进场动画；
// - 动画：进场从边上滑入并淡入（上方的从上往下、中间的上下居中位置从边上滑入），离场淡出收起；
//   系统开了“减少动态效果”时直接出现、直接消失；
// - 键盘：Tab 到关闭按钮和操作按钮，回车、空格激活；焦点在卡片里按 Esc 关闭这条通知；
// - 触屏：卡片上单指横向拖动（`on_pan`）跟手，拖过 80 像素或甩得够快就关闭，否则弹回；
// - 无障碍：卡片是 `Status`（信息、成功）或 `Alert`（警告、错误）角色，名字来自标题和正文；
//   读屏的关闭手势（`a11y_on_dismiss`）关闭它。播报只走推送时的公告（警告和错误用
//   `Assertive`），卡片的实时区域显式设成 `Off`，同一条通知只读一遍。
//
// 与上游的不同：
//
// - 没有系统通知中心投递（`NotificationDelivery`）；
// - 内容是标题加正文加操作按钮，不支持任意自定义内容元素；
// - 没有“堆叠展开”（上游悬停时把叠起来的卡片展开），所有通知始终完整地排成一列。

// ---- 通知本身 ----

///|
/// 通知的种类，决定图标和颜色。
#derive(Eq, Debug)
pub(all) enum NotificationKind {
  Info
  Success
  Warning
  Error
}

///|
/// 一条通知。
pub struct Notification {
  priv mut id : String?
  priv kind : NotificationKind
  priv mut title : String?
  priv message : String
  priv mut placement : @ui.Anchor
  priv mut autohide : Bool
  priv mut duration : Double
  priv mut closable : Bool
  priv actions : Array[(String, (@ui.Window, @ui.App) -> Unit)]
  priv mut on_click : ((@ui.Window, @ui.App) -> Unit)?
  priv mut on_close : ((@ui.Window, @ui.App) -> Unit)?
}

///|
pub fn Notification::new(
  kind : NotificationKind,
  message : String,
) -> Notification {
  {
    id: None,
    kind,
    title: None,
    message,
    placement: TopRight,
    autohide: true,
    duration: 5000.0,
    closable: true,
    actions: [],
    on_click: None,
    on_close: None,
  }
}

///|
pub fn Notification::info(message : String) -> Notification {
  Notification::new(Info, message)
}

///|
pub fn Notification::success(message : String) -> Notification {
  Notification::new(Success, message)
}

///|
pub fn Notification::warning(message : String) -> Notification {
  Notification::new(Warning, message)
}

///|
pub fn Notification::error(message : String) -> Notification {
  Notification::new(Error, message)
}

///|
/// 编号：同一个编号再推送一次是更新而不是新增；不设时每次推送都是新的一条。
pub fn Notification::id(self : Notification, id : String) -> Notification {
  self.id = Some(id)
  self
}

///|
pub fn Notification::title(self : Notification, title : String) -> Notification {
  self.title = Some(title)
  self
}

///|
/// 出现在屏幕的哪个位置，默认 `TopRight`（终点边的上方，见文件头）。
pub fn Notification::placement(
  self : Notification,
  placement : @ui.Anchor,
) -> Notification {
  self.placement = placement
  self
}

///|
/// 是否自动消失，默认是。
pub fn Notification::autohide(
  self : Notification,
  autohide : Bool,
) -> Notification {
  self.autohide = autohide
  self
}

///|
/// 自动消失的时间（毫秒），默认 5000。
pub fn Notification::duration(
  self : Notification,
  duration : Double,
) -> Notification {
  self.duration = duration
  self
}

///|
/// 是否显示关闭按钮，默认显示。
pub fn Notification::closable(
  self : Notification,
  closable : Bool,
) -> Notification {
  self.closable = closable
  self
}

///|
/// 加一个操作按钮。有操作按钮的通知不自动消失（之后仍可 `autohide(true)` 改回来），点了按钮
/// 先调用 `handler` 再关闭通知。
pub fn Notification::action(
  self : Notification,
  label : String,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> Notification {
  self.actions.push((label, handler))
  self.autohide = false
  self
}

///|
/// 点卡片本身（不是按钮）时调用，之后关闭通知。
pub fn Notification::on_click(
  self : Notification,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> Notification {
  self.on_click = Some(handler)
  self
}

///|
/// 通知关闭时调用一次（自动消失、关闭按钮、操作按钮、读屏的关闭、调用方 `dismiss` 都算）。
pub fn Notification::on_close(
  self : Notification,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> Notification {
  self.on_close = Some(handler)
  self
}

// ---- 中心 ----

///|
/// 进场动画时长（毫秒）。
let notification_enter_ms : Double = 400.0

///|
/// 离场动画时长（毫秒）。
let notification_exit_ms : Double = 200.0

///|
/// 暂停后恢复计时时至少还剩多久（毫秒）。
let notification_min_resume_ms : Double = 1000.0

///|
/// 卡片的宽度。
let notification_width : Float = 380.0

///|
/// 卡片离窗口边的距离。
let notification_margin : Float = 16.0

///|
/// 进场时滑入的距离。
let notification_slide : Float = 96.0

///|
/// 触屏上横向拖过这个距离就关闭。
let notification_swipe_distance : Float = 80.0

///|
/// 触屏上松手时横向速度（像素每秒）超过这个值就关闭。
let notification_swipe_velocity : Float = 600.0

///|
priv struct NotificationEntry {
  id : String
  mut notification : Notification
  mut exiting : Bool
  mut timer : @ui.Timer?
  /// 还要多久消失（毫秒），暂停时不再减少
  mut remaining : Double
  /// 计时器正在跑时的到期时刻
  mut deadline : Double
  mut paused : Bool
  /// 触屏拖动的横向位移
  mut drag : Float
  mut closed : Bool
}

///|
/// 通知中心：持有所有通知的实体，同时是画它们的视图（见文件头）。
pub struct NotificationCenter {
  priv entries : Array[NotificationEntry]
  priv mut counter : Int32
  /// 鼠标正停在上面的位置（逻辑锚点）
  priv hovering : Array[@ui.Anchor]
}

///|
pub fn NotificationCenter::new(
  _cx : @ui.Context[NotificationCenter],
) -> NotificationCenter {
  { entries: [], counter: 0, hovering: [], }
}

///|
/// 现在还在的通知条数（离场动画中的不算）。
pub fn NotificationCenter::count(self : NotificationCenter) -> Int32 {
  let mut n = 0
  for e in self.entries {
    if !e.exiting {
      n += 1
    }
  }
  n
}

///|
/// 现在还在的通知编号，先推送的在前。
pub fn NotificationCenter::ids(self : NotificationCenter) -> Array[String] {
  let out = []
  for e in self.entries {
    if !e.exiting {
      out.push(e.id)
    }
  }
  out
}

///|
fn NotificationCenter::find(
  self : NotificationCenter,
  id : String,
) -> NotificationEntry? {
  for e in self.entries {
    if e.id == id {
      return Some(e)
    }
  }
  None
}

///|
fn NotificationEntry::cancel_timer(self : NotificationEntry) -> Unit {
  if self.timer is Some(timer) {
    timer.cancel()
  }
  self.timer = None
}

///|
/// 按剩余时间起计时器；到点就关闭。
fn NotificationCenter::start_timer(
  _self : NotificationCenter,
  entry : NotificationEntry,
  window : @ui.Window,
  cx : @ui.Context[NotificationCenter],
) -> Unit {
  entry.cancel_timer()
  if !entry.notification.autohide || entry.exiting {
    return
  }
  let app = window.app()
  entry.deadline = app.now() + entry.remaining
  let center = cx.entity()
  let id = entry.id
  entry.timer = Some(
    app.after(entry.remaining, app => {
      center.update(app, (this, cx) => {
        if this.find(id) is Some(e) {
          e.timer = None
        }
        this.dismiss(id, window, cx)
      })
    }),
  )
}

///|
/// 推送一条通知，返回它的编号。同一个编号已经在的，替换内容、重新计时。
pub fn NotificationCenter::push(
  self : NotificationCenter,
  notification : Notification,
  window : @ui.Window,
  cx : @ui.Context[NotificationCenter],
) -> String {
  let id = match notification.id {
    Some(id) => id
    None => {
      self.counter += 1
      "notification-\{self.counter}"
    }
  }
  notification.id = Some(id)
  match self.find(id) {
    Some(entry) if !entry.exiting => {
      entry.notification = notification
      entry.remaining = notification.duration
      entry.paused = self.hovering.contains(notification.placement)
      entry.closed = false
      if !entry.paused {
        self.start_timer(entry, window, cx)
      }
    }
    _ => {
      // 同编号还在离场：先摘掉，当作新的
      self.entries.retain(e => e.id != id)
      let entry : NotificationEntry = {
        id,
        notification,
        exiting: false,
        timer: None,
        remaining: notification.duration,
        deadline: 0.0,
        paused: self.hovering.contains(notification.placement),
        drag: 0.0,
        closed: false,
      }
      self.entries.push(entry)
      if !entry.paused {
        self.start_timer(entry, window, cx)
      }
    }
  }
  // 读屏公告：警告、错误立即播报
  let text = KitStrings::of(window)
  let kind = match notification.kind {
    Info => text.notification_info
    Success => text.notification_success
    Warning => text.notification_warning
    Error => text.notification_error
  }
  let body = match notification.title {
    Some(title) =>
      kit_format(text.notification_titled, [title, notification.message])
    None => notification.message
  }
  window.announce(
    kit_format(text.notification_announce, [kind, body]),
    politeness=match notification.kind {
      Warning | Error => Assertive
      _ => Polite
    },
  )
  cx.notify()
  id
}

///|
/// 关闭一条通知（播离场动画）；编号不存在或已经在关闭时什么也不做。
pub fn NotificationCenter::dismiss(
  self : NotificationCenter,
  id : String,
  window : @ui.Window,
  cx : @ui.Context[NotificationCenter],
) -> Unit {
  guard self.find(id) is Some(entry) && !entry.exiting else { return }
  entry.cancel_timer()
  entry.exiting = true
  if !entry.closed {
    entry.closed = true
    if entry.notification.on_close is Some(handler) {
      handler(window, window.app())
    }
  }
  cx.notify()
}

///|
/// 关闭所有通知。
pub fn NotificationCenter::clear(
  self : NotificationCenter,
  window : @ui.Window,
  cx : @ui.Context[NotificationCenter],
) -> Unit {
  for id in self.ids() {
    self.dismiss(id, window, cx)
  }
}

///|
/// 鼠标进出某个位置的通知栈：停在上面时暂停那个位置所有通知的计时，移开后继续。
fn NotificationCenter::set_hover(
  self : NotificationCenter,
  anchor : @ui.Anchor,
  hovering : Bool,
  window : @ui.Window,
  cx : @ui.Context[NotificationCenter],
) -> Unit {
  if hovering == self.hovering.contains(anchor) {
    return
  }
  if hovering {
    self.hovering.push(anchor)
  } else {
    self.hovering.retain(a => a != anchor)
  }
  let now = window.app().now()
  for entry in self.entries {
    if entry.notification.placement != anchor || entry.exiting {
      continue
    }
    if hovering {
      if !entry.paused {
        entry.paused = true
        if entry.timer is Some(_) {
          entry.remaining = (entry.deadline - now).max(0.0)
        }
        entry.cancel_timer()
      }
    } else if entry.paused {
      entry.paused = false
      entry.remaining = entry.remaining.max(
        notification_min_resume_ms.min(entry.notification.duration),
      )
      self.start_timer(entry, window, cx)
    }
  }
}

// ---- 画 ----

///|
fn NotificationKind::color(self : NotificationKind) -> @scene.Rgba {
  let c = Theme::global().colors
  match self {
    Info => c.info
    Success => c.success
    Warning => c.warning
    Error => c.danger
  }
}

///|
fn NotificationKind::icon(self : NotificationKind) -> @ui.Svg {
  let svg = match self {
    Info => @icons.icon(Info).size(16.0).decorative().flex_none()
    Success => @icons.icon(CircleCheck).size(16.0).decorative().flex_none()
    Warning => cc_icon(TriangleAlert)
    Error => @icons.icon(CircleX).size(16.0).decorative().flex_none()
  }
  svg.text_color(self.color())
}

///|
/// 一张卡片。`progress` 是进出场进度（0 到 1），`anchor` 是它所在位置（物理锚点）。
fn NotificationCenter::build_card(
  _self : NotificationCenter,
  entry : NotificationEntry,
  anchor : @ui.Anchor,
  progress : Float,
  window : @ui.Window,
  text : KitStrings,
  cx : @ui.Context[NotificationCenter],
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let n = entry.notification
  let id = entry.id
  let center = cx.entity()
  let dismiss = (window : @ui.Window, app : @ui.App) => {
    center.update(app, (this, cx) => this.dismiss(id, window, cx))
  }
  let body = v_flex().flex_1().min_w(0.0).gap(4.0)
  if n.title is Some(title) {
    body.child(
      @ui.div().text_size(14.0).line_height(20.0).font_weight(600).child(title),
    )
    |> ignore
  }
  body.child(
    @ui.div()
    .text_size(14.0)
    .line_height(20.0)
    .text_color(
      if n.title is Some(_) {
        c.muted_foreground
      } else {
        c.popover_foreground
      },
    )
    .child(n.message),
  )
  |> ignore
  if !n.actions.is_empty() {
    let row = dir_row(window.app()).gap(8.0).pt(8.0)
    for k in 0..<n.actions.length() {
      let (label, handler) = n.actions[k]
      row.child(
        Button::new("notification-\{id}-action-\{k}")
        .label(label)
        .small()
        .outline()
        .on_click((window, app) => {
          handler(window, app)
          dismiss(window, app)
        }),
      )
      |> ignore
    }
    body.child(row) |> ignore
  }
  // 图标和关闭按钮对齐第一行文字
  let shift = text_line_shift(window, 20.0)
  let card = dir_row(window.app())
    .id("notification-\{id}")
    .w(notification_width)
    .max_w(window.safe_bounds().width - notification_margin * 2.0)
    .items_start()
    .gap(12.0)
    .p(16.0)
    .rounded(theme.radius_lg)
    .border(1.0)
    .border_color(c.border)
    .bg(c.popover)
    .text_color(c.popover_foreground)
    .child(@ui.div().pt((shift + 2.0).max(0.0)).child(n.kind.icon()))
    .child(body)
  toast_shadow(card, strength=progress) |> ignore
  if n.closable {
    let close = @ui.div()
      .flex_none()
      .w(20.0)
      .h(20.0)
      .mt(shift.max(0.0))
      .flex()
      .items_center()
      .justify_center()
      .text_color(c.muted_foreground)
      .child(@icons.icon(X).size(14.0).decorative())
    cb_activatable(
      close,
      "notification-\{id}-close",
      window,
      radius=theme.radius,
      (_, window, app) => dismiss(window, app),
    )
    |> ignore
    close.hover(s => s.bg(c.accent)) |> ignore
    if window.accessibility_recording() {
      close.a11y_role(Button).a11y_label(text.close) |> ignore
    }
    card.child(close) |> ignore
  }
  if n.on_click is Some(handler) {
    card
    .cursor_pointer()
    .on_click((_, window, app) => {
      handler(window, app)
      dismiss(window, app)
    })
    |> ignore
  }
  card
  .on_key_down((event, window, app) => {
    if event.keystroke.key == "escape" {
      window.stop_propagation()
      dismiss(window, app)
    }
  })
  .on_pan(
    (event, window, app) => {
      // 触屏：横向拖动跟手，拖远或甩快就关闭
      match event {
        Update(total~, ..) => {
          entry.drag = total.x
          window.refresh()
        }
        End(velocity~, ..) => {
          let far = entry.drag.abs() > notification_swipe_distance
          let fast = velocity.x.abs() > notification_swipe_velocity
          if far || fast {
            dismiss(window, app)
          } else {
            entry.drag = 0.0
            window.refresh()
          }
        }
        Cancel => {
          entry.drag = 0.0
          window.refresh()
        }
        _ => ()
      }
    },
    axis=Horizontal,
  )
  |> ignore
  // 进场从边上滑入：左边的位置从左，右边的从右，中间的从上、下
  let sign : Float = match anchor {
    TopLeft | BottomLeft | LeftCenter => -1.0
    TopRight | BottomRight | RightCenter => 1.0
    _ => 0.0
  }
  let vertical : Float = match anchor {
    TopCenter => -1.0
    BottomCenter => 1.0
    _ => 0.0
  }
  if progress < 1.0 || entry.drag != 0.0 {
    let away : Float = (1.0 - progress) * notification_slide
    let dx : Float = sign * away + entry.drag
    let dy : Float = vertical * away
    card.motion_transform({
      translate_x: dx,
      translate_y: dy,
      scale_x: 1.0,
      scale_y: 1.0,
      rotation: 0.0,
      opacity: progress,
    })
    |> ignore
  }
  if window.accessibility_recording() {
    let urgent = n.kind is (Warning | Error)
    // 推送时已经用 `announce` 读过（见 `push`），卡片的实时区域显式关掉，免得读两遍；
    // 角色保留（`Alert`、`Status`），Web 上 `role=alert` 自带的播报也靠这个 `Off` 关掉
    card
    .a11y_role(if urgent { Alert } else { Status })
    .a11y_live(Off)
    .a11y_on_dismiss(dismiss)
    |> ignore
  }
  card
}

///|
/// 所有位置，按这个顺序画。
let notification_anchors : Array[@ui.Anchor] = [
  TopLeft,
  TopCenter,
  TopRight,
  LeftCenter,
  RightCenter,
  BottomLeft,
  BottomCenter,
  BottomRight,
]

///|
/// 上、中、下三边：0、1、2。
fn notification_row(anchor : @ui.Anchor) -> Int32 {
  match anchor {
    TopLeft | TopCenter | TopRight => 0
    LeftCenter | RightCenter => 1
    BottomLeft | BottomCenter | BottomRight => 2
  }
}

///|
/// `anchor` 的通知实际画在哪个位置。`used` 是所有通知的位置，先推送的在前；窗口宽 `width`
/// 时同一边的几列会互相盖住的话，都画在最早那条的位置。
fn notification_column(
  anchor : @ui.Anchor,
  used : Array[@ui.Anchor],
  width : Float,
) -> @ui.Anchor {
  let row = used.filter(a => notification_row(a) == notification_row(anchor))
  let center = row.iter().any(a => a is (TopCenter | BottomCenter))
  let left = row.iter().any(a => a is (TopLeft | LeftCenter | BottomLeft))
  let right = row.iter().any(a => a is (TopRight | RightCenter | BottomRight))
  let columns : Float = if center && (left || right) {
    // 居中的一列两侧要各留出一列
    3.0
  } else if left && right {
    2.0
  } else {
    return anchor
  }
  if width < columns * notification_width + notification_margin * 2.0 {
    row[0]
  } else {
    anchor
  }
}

///|
pub impl @ui.Render for NotificationCenter with fn render(self, window, cx) {
  let text = KitStrings::of(window)
  let rtl = @ui.LayoutDirection::global(window.app()).is_rtl()
  // 先采样每条的进出场，离场播完的摘掉
  let samples : Array[(NotificationEntry, @ui.PresenceSample)] = []
  let keep = []
  for entry in self.entries {
    let duration = if entry.exiting {
      notification_exit_ms
    } else {
      notification_enter_ms
    }
    let sample = @ui.Presence::new(
        !entry.exiting,
        id="notification#\{entry.id}",
      )
      .with_transition(@ui.Transition::new(duration))
      .sample(window)
    if sample.should_render() {
      keep.push(entry)
      samples.push((entry, sample))
    } else {
      entry.cancel_timer()
    }
  }
  if keep.length() != self.entries.length() {
    self.entries.clear()
    for entry in keep {
      self.entries.push(entry)
    }
  }
  // 鼠标停着时关掉了那个位置的最后一条：那一列没了，收不到“移开”，别让后来的通知一直暂停
  self.hovering.retain(anchor => {
    self.entries.iter().any(e => e.notification.placement == anchor)
  })
  let direction : @ui.LayoutDirection = if rtl { Rtl } else { Ltr }
  let placed = samples.map(pair => {
    @ui.logical_anchor(pair.0.notification.placement, direction)
  })
  let width = window.safe_bounds().width
  // 避开状态栏、手势条和软键盘
  let covered = window.insets().effective()
  let root = @ui.div()
    .id("notifications")
    .absolute()
    .top(covered.top)
    .left(covered.left)
    .right(covered.right)
    .bottom(covered.bottom)
  for ai in 0..<notification_anchors.length() {
    let anchor = notification_anchors[ai]
    // 新的在最靠近锚点的一端：顶部的新通知在上，底部的新通知在下
    let mine = []
    for k = samples.length() - 1; k >= 0; k = k - 1 {
      if notification_column(placed[k], placed, width) == anchor {
        mine.push(samples[k])
      }
    }
    if mine.is_empty() {
      continue
    }
    let is_bottom = anchor is (BottomLeft | BottomCenter | BottomRight)
    // 整列挡住下面的元素。挡在卡片上的话，这一列自己就收不到悬停了
    let stack = v_flex()
      .id("notifications-\{ai}")
      .flex_none()
      .occlude()
      .gap(8.0)
      .on_hover((hovering, window, _) => {
        // 位置按用户设的逻辑锚点记，和 `push` 里的比较一致
        for pair in mine {
          self.set_hover(pair.0.notification.placement, hovering, window, cx)
        }
      })
    // 只管摆位置，自己不挡
    let holder = @ui.div().absolute().flex()
    ignore(
      match anchor {
        TopLeft => holder.top(notification_margin).left(notification_margin)
        TopCenter =>
          holder.top(notification_margin).left(0.0).right(0.0).justify_center()
        TopRight => holder.top(notification_margin).right(notification_margin)
        BottomLeft =>
          holder.bottom(notification_margin).left(notification_margin)
        BottomCenter =>
          holder
          .bottom(notification_margin)
          .left(0.0)
          .right(0.0)
          .justify_center()
        BottomRight =>
          holder.bottom(notification_margin).right(notification_margin)
        LeftCenter =>
          holder.top(0.0).bottom(0.0).left(notification_margin).items_center()
        RightCenter =>
          holder.top(0.0).bottom(0.0).right(notification_margin).items_center()
      },
    )
    // 底部的位置：最新的放在最下面，所以反过来排
    let ordered = if is_bottom { mine.rev() } else { mine }
    for pair in ordered {
      let (entry, sample) = pair
      let physical = anchor
      stack.child(
        self.build_card(entry, physical, sample.progress, window, text, cx),
      )
      |> ignore
    }
    if window.accessibility_recording() {
      stack.a11y_role(Group).a11y_label(text.notification_region) |> ignore
    }
    root.child(holder.child(stack)) |> ignore
  }
  root.into_any()
}
