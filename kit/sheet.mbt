///|
/// 可逆的底部面板动画。收起时保留遮罩，直到动画完成再移除整个面板。
pub struct Sheet {
  priv id : String
  priv window : @ui.Window
  priv open : Bool
  priv drag : SheetDrag
  progress : Float
  visible : Bool
}

///|
pub fn Sheet::new(
  window : @ui.Window,
  id : String,
  open : Bool,
  duration~ : Double = 480,
  spring? : @ui.SpringConfig,
) -> Sheet {
  let drag = window.use_keyed_state(sheet_drags, id, SheetDrag::new)
  drag.advance(window, open, duration, spring)
  let progress = Float::from_double(1 - drag.spring.position).clamp(
    min=0,
    max=1,
  )
  { id, window, open, drag, progress, visible: open || progress > 0, }
}

///|
/// `inset` 是卡片离窗口底边的距离，默认避开手势条和软键盘（`Window::insets`）；遮罩总是铺满窗口。
/// 要让卡片的底色一直铺到屏幕底边，传 0，并在卡片里自己留出底部的内边距。
pub fn Sheet::render(
  self : Sheet,
  card : @ui.Div,
  dismiss : (@ui.Window, @ui.App) -> Unit,
  backdrop~ : @ui.Div = @ui.div().bg(@scene.rgba(0x00000066U)),
  inset? : Float,
  distance~ : Float = 26,
  draggable~ : Bool = false,
  handle_height~ : Float = 48,
) -> @ui.Div {
  let inset = inset.unwrap_or(self.window.insets().effective().bottom)
  let t = self.progress
  let drag = self.drag
  let open = self.open
  let travel = (drag.bounds.height + inset).max(1)
  let translation = if self.window.app().reduce_motion() {
    0.0F
  } else {
    Float::from_double(drag.spring.position) *
    (if drag.full { travel } else { distance })
  }
  let request = (w : @ui.Window, app : @ui.App) => {
    if open && !drag.requested {
      drag.requested = true
      dismiss(w, app)
      w.refresh()
    }
  }
  let back = (event : @ui.BackEvent, w : @ui.Window, app : @ui.App) => {
    guard event is Invoked else { return false }
    request(w, app)
    true
  }
  if draggable && open {
    self.window.on_back(self.id, back, pan=(event, w, app) => {
      drag.handle(event, w, app, handle_height, inset, translation, request)
    })
  } else {
    self.window.on_back(self.id, back)
  }
  let scrim = backdrop
    .id("\{self.id}.scrim")
    .absolute()
    .top(0)
    .left(0)
    .size_full()
    .occlude()
    .opacity(t)
    .on_click((_, w, app) => request(w, app))
  // 拖拽的卡片随手指移出屏幕，避免短距离淡出在弹簧收尾前隐藏卡片。
  let body = card
    .occlude()
    .translate(0, translation)
    .opacity(if drag.full { 1 } else { t })
  if self.window.accessibility_recording() {
    // 点遮罩关闭，读屏用卡片上的关闭手势代替，遮罩本身不进语义树；卡片是模态对话框
    scrim.a11y_exclude() |> ignore
    if open {
      body.a11y_role(Dialog).a11y_modal().a11y_on_dismiss(request) |> ignore
    } else {
      // 正在收起：不接受输入
      body.a11y_role(Dialog).a11y_hidden() |> ignore
    }
  }
  @ui.div()
  .absolute()
  .top(0)
  .left(0)
  .size_full()
  .flex_col()
  .items_center()
  .justify_end()
  .pb(inset)
  .child(scrim)
  .child(@ui.AnyElement::new(SheetCard::{ child: body.into_any(), drag, }))
  .children(
    if open && !drag.tracking {
      []
    } else {
      [@ui.div().absolute().top(0).left(0).size_full().occlude()]
    },
  )
}

///|
priv struct SheetCard {
  child : @ui.AnyElement
  drag : SheetDrag
}

///|
impl @ui.Element for SheetCard with fn request_layout(self, window) {
  self.child.request_layout(window)
}

///|
impl @ui.Element for SheetCard with fn prepaint(self, bounds, window) {
  self.drag.bounds = window.transform().map_bounds(bounds)
  self.child.prepaint_offset(bounds, 0, 0, window)
}

///|
impl @ui.Element for SheetCard with fn paint(self, _bounds, window) {
  self.child.paint(window)
}

///|
priv struct SheetDrag {
  mut bounds : @scene.Bounds
  mut tracking : Bool
  mut requested : Bool
  mut origin : Float
  mut spring : @ui.SpringState
  mut updated : Double
  mut full : Bool
  mut open : Bool
}

///|
let sheet_drags : @ui.KeyedState[SheetDrag] = @ui.KeyedState::new()

///|
fn SheetDrag::new() -> SheetDrag {
  {
    bounds: @scene.Bounds::new(0, 0, 0, 0),
    tracking: false,
    requested: false,
    origin: 0,
    spring: { position: 1, velocity: 0, },
    updated: 0,
    full: false,
    open: false,
  }
}

///|
fn SheetDrag::advance(
  self : SheetDrag,
  window : @ui.Window,
  open : Bool,
  duration : Double,
  spring : @ui.SpringConfig?,
) -> Unit {
  self.requested = false
  let now = window.app().motion_time()
  if self.open != open {
    self.open = open
    self.tracking = false
    self.updated = now
  }
  let target = if open { 0.0 } else { 1.0 }
  if window.app().reduce_motion() || duration <= 0 {
    self.spring = { position: target, velocity: 0, }
    self.full = false
    return
  }
  if self.tracking {
    return
  }
  if self.spring.position == target && self.spring.velocity == 0 {
    self.full = false
    return
  }
  let seconds = (now - self.updated).max(0) / 1000
  self.updated = now
  self.spring = advance_page(self.spring, target, seconds, duration, spring)
  if self.spring.position == target {
    self.full = false
  } else {
    window.request_animation_frame()
  }
}

///|
fn SheetDrag::handle(
  self : SheetDrag,
  event : @ui.VerticalPan,
  window : @ui.Window,
  app : @ui.App,
  handle_height : Float,
  inset : Float,
  translation : Float,
  dismiss : (@ui.Window, @ui.App) -> Unit,
) -> Bool {
  let height = (self.bounds.height + inset).max(1)
  if event is Begin(at, _) {
    let y = at.y - translation
    guard !self.requested &&
      self.bounds.contains(at.x, y) &&
      y < self.bounds.y + handle_height else {
      return false
    }
    self.tracking = true
    self.full = true
    self.origin = translation
  }
  guard self.tracking else { return false }
  self.updated = app.motion_time()
  match event {
    Cancel => self.tracking = false
    Begin(_, dy) | Move(dy) | End(dy, _) => {
      let raw = self.origin + dy
      let offset = if raw < 0 {
        raw / (3 - raw / height)
      } else {
        raw.min(height)
      }
      let position = (offset / height).to_double()
      self.spring = { position, velocity: 0, }
      if event is End(_, velocity) {
        self.tracking = false
        let speed = if position < 0 {
          0.0
        } else {
          release_speed(position, (velocity / height).to_double())
        }
        self.spring = { position, velocity: speed, }
        if should_dismiss(offset / height, velocity / height.max(400)) {
          dismiss(window, app)
        }
      }
    }
  }
  window.refresh()
  true
}
