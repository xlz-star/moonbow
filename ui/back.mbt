///|
/// `Started`、`Progress` 的进度为 0（当前页面）到 1（返回完成）。
/// 系统决定结果时发 `Cancelled` 或 `Invoked`。自行判定甩动时发 `Released`，
/// 速度按每秒屏宽计，向屏内为正。普通返回键只发 `Invoked`。
#derive(Eq, Debug)
pub(all) enum BackEvent {
  Started(right~ : Bool, progress~ : Float)
  Progress(Float)
  Cancelled
  Released(Float, Float)
  Invoked
}

///|
/// 起点用窗口坐标，位移从按下位置累计，向下为正。松手速度单位是逻辑像素/秒。
#derive(Eq, Debug)
pub(all) enum VerticalPan {
  Begin(Point, Float)
  Move(Float)
  End(Float, Float)
  Cancel
}

///|
priv struct BackTarget {
  id : String
  back : (BackEvent, Window, App) -> Bool
  pan : ((VerticalPan, Window, App) -> Bool)?
}

///|
priv struct PointerPan {
  origin : Point
  mut previous : Float
  mut time : Double
  mut velocity : Float
}

///|
priv struct Gestures {
  mut target : BackTarget?
  mut tracking_back : Bool
  mut tracking_pan : Bool
  mut pointer : PointerPan?
  mut touch : TouchCapture?
}

///|
fn Gestures::new() -> Gestures {
  {
    target: None,
    tracking_back: false,
    tracking_pan: false,
    pointer: None,
    touch: None,
  }
}

///|
/// 在渲染过程中按层登记，最上层（最后登记）独占。业务拒绝返回也应消费
/// `Invoked`，以免系统退出应用。没有处理需求的根页无需登记。
pub fn Window::on_back(
  self : Window,
  id : String,
  back : (BackEvent, Window, App) -> Bool,
  pan? : (VerticalPan, Window, App) -> Bool,
) -> Unit {
  if self.inert {
    return
  }
  self.gestures.target = Some({ id: self.state_key(id, "back"), back, pan, })
}

///|
pub fn Window::handles_back(self : Window) -> Bool {
  self.gestures.target is Some(_)
}

///|
fn Window::cancel_gestures(self : Window, previous : BackTarget?) -> Unit {
  let g = self.gestures
  g.pointer = None
  if previous is Some(target) {
    if g.tracking_back {
      g.tracking_back = false
      (target.back)(Cancelled, self, self.app) |> ignore
    }
    if g.tracking_pan && target.pan is Some(pan) {
      g.tracking_pan = false
      pan(Cancel, self, self.app) |> ignore
    }
  }
}

///|
/// 主动切换页面时，停止前一页面的惯性、按下状态和输入法。
pub fn Window::end_page_input(self : Window) -> Unit {
  self.cancel_touch()
  self.cancel_pointers()
  self.end_touch_selection()
  self.scroll_motion = None
  self.pending_drag.clear()
  self.release_presses()
  // 业务可能已经为新页面指定了焦点，保留尚未登记的新句柄。
  if self.focused is Some(id) && self.is_focus_rendered(id) {
    self.blur()
  }
}

///|
pub fn Window::dispatch_back(self : Window, event : BackEvent) -> Bool {
  let g = self.gestures
  guard self.active && g.target is Some(target) else { return false }
  if g.tracking_pan {
    return event is Invoked
  }
  self.app.update(() => {
    match event {
      Started(..) => {
        guard !g.tracking_back &&
          !self.multi.muted &&
          !self.accepts_text_input() &&
          !self.app.has_active_drag() else {
          return false
        }
        g.tracking_back = (target.back)(event, self, self.app)
        if g.tracking_back {
          self.cancel_touch()
          self.cancel_pointers()
          self.scroll_motion = None
          self.pending_drag.clear()
          self.release_presses()
          g.pointer = None
        }
        g.tracking_back
      }
      Progress(_) => g.tracking_back && (target.back)(event, self, self.app)
      Cancelled | Released(_, _) | Invoked => {
        guard g.tracking_back || event is Invoked else { return false }
        g.tracking_back = false
        if event is Invoked {
          self.cancel_touch()
        }
        (target.back)(event, self, self.app)
      }
    }
  })
}

///|
/// 原生识别器在发出第一个滚动事件前仲裁。只有 `Begin` 返回 true 时，
/// 后续移动、松手或取消才属于面板，列表不再收到该手势的滚动或惯性。
pub fn Window::dispatch_vertical_pan(
  self : Window,
  event : VerticalPan,
) -> Bool {
  let g = self.gestures
  guard self.active &&
    !g.tracking_back &&
    g.target is Some(target) &&
    target.pan is Some(pan) else {
    return false
  }
  self.app.update(() => {
    if event is Begin(_, _) {
      guard !g.tracking_pan &&
        !self.multi.muted &&
        !self.accepts_text_input() &&
        !self.app.has_active_drag() else {
        return false
      }
      g.tracking_pan = pan(event, self, self.app)
      if g.tracking_pan {
        self.cancel_pointers()
        self.cancel_touch()
        self.scroll_motion = None
        self.pending_drag.clear()
        self.release_presses()
      }
      return g.tracking_pan
    }
    guard g.tracking_pan else { return false }
    if event is (End(_, _) | Cancel) {
      g.tracking_pan = false
    }
    pan(event, self, self.app)
  })
}

///|
// 桌面按下仍可点击。超过阈值且面板接管后才截住移动和抬起。
fn Window::pointer_pan(self : Window, event : MouseEvent) -> Bool {
  let g = self.gestures
  guard g.target is Some({ pan: Some(_), .. }) else { return false }
  if event is Down({ button: Left, position, .. }) {
    g.pointer = Some({
      origin: position,
      previous: position.y,
      time: self.app.now(),
      velocity: 0,
    })
    return false
  }
  guard g.pointer is Some(p) && event is (Move(_) | Up({ button: Left, .. })) else {
    return false
  }
  let end = event is Up(_)
  if end {
    g.pointer = None
  }
  let at = event.position()
  let dy = at.y - p.origin.y
  let dx = (at.x - p.origin.x).abs()
  let now = self.app.now()
  let dt = now - p.time
  if dt > 0 && (at.y != p.previous || dt > 80) {
    p.velocity = (at.y - p.previous) * 1000 / Float::from_double(dt)
    p.previous = at.y
    p.time = now
  }
  if !g.tracking_pan {
    guard !end && dy.abs().max(dx) >= 6 else { return false }
    if dy.abs() <= dx || !self.dispatch_vertical_pan(Begin(p.origin, dy)) {
      g.pointer = None
      return false
    }
    return true
  }
  self.dispatch_vertical_pan(if end { End(dy, p.velocity) } else { Move(dy) })
}
