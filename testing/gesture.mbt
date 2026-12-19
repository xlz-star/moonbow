///|
/// 分几步完成的手势：按下、移动、松开（相当于 Flutter 的 `TestGesture`）。
/// 测试中途失败时用 `defer gesture.cancel()` 松开，按下状态不会留到后面。
struct TestGesture {
  tester : Tester
  button : @ui.MouseButton
  modifiers : @ui.Modifiers
  mut position : @ui.Point
  mut down : Bool
}

///|
/// 在 `position` 按下 `button`，整个手势期间按住 `modifiers`。
pub fn Tester::start_gesture(
  self : Tester,
  position : @ui.Point,
  button~ : @ui.MouseButton = Left,
  modifiers~ : @ui.Modifiers = none(),
) -> TestGesture {
  let window = self.window
  if self.input is Mouse {
    window.dispatch_mouse_event(Move({ position, modifiers, }))
  }
  window.dispatch_mouse_event(Down({ button, position, modifiers, }))
  self.pump()
  { tester: self, button, modifiers, position, down: true, }
}

///|
/// 当前位置。
pub fn TestGesture::position(self : TestGesture) -> @ui.Point {
  self.position
}

///|
/// 移到 `position`。
pub fn TestGesture::move_to(self : TestGesture, position : @ui.Point) -> Unit {
  guard self.down else { abort("手势已经松开") }
  self.position = position
  self.tester.window.dispatch_mouse_event(
    Move({ position, modifiers: self.modifiers, }),
  )
  self.tester.pump()
}

///|
/// 移动 `(dx, dy)`。
pub fn TestGesture::move_by(self : TestGesture, dx : Float, dy : Float) -> Unit {
  self.move_to({ x: self.position.x + dx, y: self.position.y + dy, })
}

///|
/// 在当前位置松开。
pub fn TestGesture::up(self : TestGesture) -> Unit {
  guard self.down else { return }
  self.down = false
  let window = self.tester.window
  window.dispatch_mouse_event(
    Up({
      button: self.button,
      position: self.position,
      modifiers: self.modifiers,
    }),
  )
  if self.tester.input is Touch {
    window.mouse_exited()
  }
  self.tester.pump()
}

///|
/// 还按着时松开并移出窗口；已经松开时什么都不做。
pub fn TestGesture::cancel(self : TestGesture) -> Unit {
  guard self.down else { return }
  self.up()
  self.tester.window.mouse_exited()
  self.tester.pump()
}
