///|
/// 单指事件的坐标是窗口逻辑像素。原生宿主越过拖动阈值后才发送 Move。
#derive(Eq, Debug)
pub(all) enum TouchEvent {
  Down(Point)
  Move(Point)
  Up(Point)
  Cancel
}

///|
priv struct TouchTarget {
  id : String
  horizontal : Bool
  listener : (TouchEvent, Window, App) -> Unit
  // 子命中区域的数量。子项可挡住下面的兄弟，但仍归当前容器拖选。
  children : Int32
}

///|
priv struct TouchCapture {
  origin : Point
  mut press : TouchTarget?
  mut drag : TouchTarget?
  mut moving : Bool
}

///|
/// 给带稳定 id 的元素注册按压反馈。轻点抬手后仍由 on_click 执行业务动作。
/// 开启 horizontal 时可跨子元素横向拖动，捕获后继续接收越界移动和松手。
pub fn Div::on_touch(
  self : Div,
  listener : (TouchEvent, Window, App) -> Unit,
  horizontal~ : Bool = false,
) -> Div {
  self.ia().touch = Some((horizontal, listener))
  self
}

///|
fn Window::begin_touch(self : Window, point : Point) -> Bool {
  self.cancel_touch()
  guard self.active &&
    !self.gestures.tracking_back &&
    !self.gestures.tracking_pan else {
    return false
  }
  let mut press : TouchTarget? = None
  let mut drag : TouchTarget? = None
  let mut blocked = -1
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let box = self.hitboxes[i]
    if !box.contains(point) {
      continue
    }
    if box.touch is Some(target) && i + target.children >= blocked {
      if target.horizontal {
        drag = Some(target)
        break
      }
      if press is None {
        press = Some(target)
        blocked = i
      }
    }
    if box.occlude && blocked < 0 {
      blocked = i
    }
  }
  guard press is Some(_) || drag is Some(_) else { return false }
  self.gestures.touch = Some({ origin: point, press, drag, moving: false, })
  if press is Some(t) {
    (t.listener)(Down(point), self, self.app)
  }
  if drag is Some(t) && self.gestures.touch is Some(_) {
    (t.listener)(Down(point), self, self.app)
  }
  true
}

///|
fn Window::finish_touch(self : Window, event : TouchEvent) -> Bool {
  guard self.gestures.touch is Some(capture) else { return false }
  self.gestures.touch = None
  if capture.press is Some(t) {
    (t.listener)(event, self, self.app)
  }
  if capture.drag is Some(t) {
    (t.listener)(event, self, self.app)
  }
  true
}

///|
fn Window::cancel_touch(self : Window) -> Unit {
  self.finish_touch(Cancel) |> ignore
}

///|
// 重绘后只续接同一元素。命中区域被移除时通知原监听者，不能在新页面补发 Up。
fn Window::refresh_touch(self : Window) -> Unit {
  guard self.gestures.touch is Some(capture) else { return }
  fn current(previous : TouchTarget?) -> TouchTarget? {
    guard previous is Some(old) else { return None }
    for box in self.hitboxes {
      if box.touch is Some(t) &&
        t.id == old.id &&
        t.horizontal == old.horizontal {
        return Some(t)
      }
    }
    None
  }
  let press = current(capture.press)
  let drag = current(capture.drag)
  if (capture.press is Some(_) && press is None) ||
    (capture.drag is Some(_) && drag is None) {
    self.cancel_touch()
  } else {
    capture.press = press
    capture.drag = drag
  }
}

///|
/// 投递触摸，返回是否已交给监听者。首次 Move 返回 true 表示横向接管，
/// 否则已取消按压，宿主继续正常滚动。此方法自身不合成点击。
pub fn Window::dispatch_touch(self : Window, event : TouchEvent) -> Bool {
  self.app.update(() => {
    match event {
      Down(point) => self.begin_touch(point)
      Move(point) => {
        guard self.gestures.touch is Some(capture) else { return false }
        guard capture.drag is Some(target) &&
          (
            capture.moving ||
            (point.x - capture.origin.x).abs() >
            (point.y - capture.origin.y).abs()
          ) else {
          self.cancel_touch()
          return false
        }
        capture.moving = true
        if capture.press is Some(press) {
          capture.press = None
          (press.listener)(Cancel, self, self.app)
        }
        if self.gestures.touch is Some(_) {
          (target.listener)(event, self, self.app)
        }
        true
      }
      Up(_) | Cancel => self.finish_touch(event)
    }
  })
}

///|
/// 移动端宿主识别出的轻点：一次交付左键的按下和松开，手指抬起后没有悬停。
/// 期间 `Window::touch_input` 为真，输入框据此区分手指轻点和鼠标点击。
pub fn Window::dispatch_tap(self : Window, position : Point) -> Unit {
  self.dispatch_touch_click(position, Left)
}

///|
/// 移动端宿主识别出的长按：和桌面的右键一样交付按下和松开（上下文菜单），
/// 期间 `Window::touch_input` 为真：输入框和可选文本在这时选词并显示选择手柄，
/// 而不是弹出上下文菜单。
pub fn Window::dispatch_long_press(self : Window, position : Point) -> Unit {
  self.dispatch_touch_click(position, Right)
}

///|
fn Window::dispatch_touch_click(
  self : Window,
  position : Point,
  button : MouseButton,
) -> Unit {
  let modifiers = Modifiers::none()
  self.touch_sel.touch_origin = true
  self.dispatch_mouse_event(Down({ position, button, modifiers, }))
  self.dispatch_mouse_event(Up({ position, button, modifiers, }))
  self.touch_sel.touch_origin = false
  self.mouse_exited()
}
