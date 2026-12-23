// 多指手势：把原始触点交给窗口的手势识别（和移动端宿主调用 `pointer` 一样），
// 用来测试 `Div::on_pinch`、`on_rotate`、`on_pan`、`on_two_finger_tap`。

///|
/// 一组按在屏幕上的手指。每根手指有编号（`start_touches` 按传入顺序从 0 起编，
/// `add_finger` 返回新编号）。测试中途失败时用 `defer touches.cancel()` 松开，
/// 按下状态不会留到后面。
struct TestTouches {
  tester : Tester
  ids : Array[Int32]
  positions : Array[@ui.Point]
  mut next_id : Int32
  /// 最近一次交给窗口的事件返回值：框架是否已接管触摸序列
  mut claimed : Bool
}

///|
/// 在每个 `points` 同时按下一根手指，按顺序落下，之间不推进时间。
pub fn Tester::start_touches(
  self : Tester,
  points : Array[@ui.Point],
) -> TestTouches {
  let touches : TestTouches = {
    tester: self,
    ids: [],
    positions: [],
    next_id: 0,
    claimed: false,
  }
  for point in points {
    touches.add_finger(point) |> ignore
  }
  touches
}

///|
fn TestTouches::send(
  self : TestTouches,
  phase : @ui.PointerPhase,
  id : Int32,
  position : @ui.Point,
  more~ : Bool = false,
) -> Unit {
  self.claimed = self.tester.window.dispatch_pointer({
    id,
    phase,
    position,
    time: self.tester.now(),
    more,
  })
}

///|
fn TestTouches::index(self : TestTouches, finger : Int32) -> Int32 {
  for i, id in self.ids {
    if id == finger {
      return i
    }
  }
  abort("没有编号为 \{finger} 的手指")
}

///|
/// 再按下一根手指，返回它的编号。
pub fn TestTouches::add_finger(
  self : TestTouches,
  position : @ui.Point,
) -> Int32 {
  let id = self.next_id
  self.next_id += 1
  self.ids.push(id)
  self.positions.push(position)
  self.send(Down, id, position)
  self.tester.pump()
  id
}

///|
/// 手指 `finger` 当前的位置。
pub fn TestTouches::position(self : TestTouches, finger : Int32) -> @ui.Point {
  self.positions[self.index(finger)]
}

///|
/// 现在按着的手指数。
pub fn TestTouches::count(self : TestTouches) -> Int32 {
  self.ids.length()
}

///|
/// 框架是否已接管触摸序列（最近一次事件的返回值）：第二根手指落下，或手势被
/// 接受。真机上宿主据此取消自己的单指识别。
pub fn TestTouches::claimed(self : TestTouches) -> Bool {
  self.claimed
}

///|
/// 手指 `finger` 移到 `position`。
pub fn TestTouches::move_to(
  self : TestTouches,
  finger : Int32,
  position : @ui.Point,
) -> Unit {
  self.positions[self.index(finger)] = position
  self.send(Move, finger, position)
  self.tester.pump()
}

///|
/// 所有手指同时移动：`positions` 按手指的编号顺序给出新位置，作为一批移动
/// 一起交给识别，没有“一根动了另一根还没动”的中间状态。
pub fn TestTouches::move_all(
  self : TestTouches,
  positions : Array[@ui.Point],
) -> Unit {
  guard positions.length() == self.ids.length() else {
    abort("move_all 需要给每根手指一个位置")
  }
  for i, position in positions {
    self.positions[i] = position
    self.send(Move, self.ids[i], position, more=i < positions.length() - 1)
  }
  self.tester.pump()
}

///|
/// 经过 `ms` 毫秒（速度按事件时间计算）。
pub fn TestTouches::advance(self : TestTouches, ms : Double) -> Unit {
  self.tester.pump(ms~)
}

///|
/// 抬起手指 `finger`。
pub fn TestTouches::up(self : TestTouches, finger : Int32) -> Unit {
  let i = self.index(finger)
  let position = self.positions[i]
  ignore(self.ids.remove(i))
  ignore(self.positions.remove(i))
  self.send(Up, finger, position)
  self.tester.pump()
}

///|
/// 抬起所有手指，按落下的顺序。
pub fn TestTouches::up_all(self : TestTouches) -> Unit {
  while !self.ids.is_empty() {
    self.up(self.ids[0])
  }
}

///|
/// 系统取消整个触摸序列；已经松开时什么都不做。
pub fn TestTouches::cancel(self : TestTouches) -> Unit {
  guard !self.ids.is_empty() else { return }
  let id = self.ids[0]
  let position = self.positions[0]
  self.ids.clear()
  self.positions.clear()
  self.send(Cancel, id, position)
  self.tester.pump()
}

///|
/// 两根手指水平放在 `center` 两侧，间距 `from`，分 `steps` 步在 `ms` 毫秒里
/// 拉开或合拢到间距 `to`，然后抬起。`to` 大于 `from` 是放大。
pub fn Tester::pinch_at(
  self : Tester,
  center : @ui.Point,
  from~ : Float,
  to~ : Float,
  steps~ : Int32 = 8,
  ms~ : Double = 160.0,
) -> Unit {
  let n = steps.max(1)
  let touches = self.start_touches([
    { x: center.x - from / 2.0, y: center.y, },
    { x: center.x + from / 2.0, y: center.y, },
  ])
  defer touches.cancel()
  for i in 1..<=n {
    let span = from + (to - from) * Float::from_int(i) / Float::from_int(n)
    touches.advance(ms / n.to_double())
    touches.move_all([
      { x: center.x - span / 2.0, y: center.y, },
      { x: center.x + span / 2.0, y: center.y, },
    ])
  }
  touches.up_all()
}

///|
/// 捏合元素：从元素中心开始，其余同 `pinch_at`。
pub fn Tester::pinch(
  self : Tester,
  finder : Finder,
  from~ : Float,
  to~ : Float,
  steps~ : Int32 = 8,
  ms~ : Double = 160.0,
) -> Unit raise TesterError {
  let center = self.center(finder)
  self.pinch_at(center, from~, to~, steps~, ms~)
}

///|
/// 两根手指在 `center` 两侧、间距 `span`，绕 `center` 顺时针转 `angle` 弧度
/// （屏幕上 y 向下，顺时针为正），分 `steps` 步在 `ms` 毫秒里完成，然后抬起。
pub fn Tester::rotate_at(
  self : Tester,
  center : @ui.Point,
  angle~ : Float,
  span~ : Float = 100.0,
  steps~ : Int32 = 8,
  ms~ : Double = 160.0,
) -> Unit {
  let n = steps.max(1)
  fn fingers(turn : Float) -> Array[@ui.Point] {
    let dx = span / 2.0 * Float::from_double(@math.cos(turn.to_double()))
    let dy = span / 2.0 * Float::from_double(@math.sin(turn.to_double()))
    [
      { x: center.x - dx, y: center.y - dy, },
      { x: center.x + dx, y: center.y + dy, },
    ]
  }
  let touches = self.start_touches(fingers(0.0))
  defer touches.cancel()
  for i in 1..<=n {
    touches.advance(ms / n.to_double())
    touches.move_all(fingers(angle * Float::from_int(i) / Float::from_int(n)))
  }
  touches.up_all()
}

///|
/// 旋转元素：从元素中心开始，其余同 `rotate_at`。
pub fn Tester::rotate(
  self : Tester,
  finder : Finder,
  angle~ : Float,
  span~ : Float = 100.0,
  steps~ : Int32 = 8,
  ms~ : Double = 160.0,
) -> Unit raise TesterError {
  let center = self.center(finder)
  self.rotate_at(center, angle~, span~, steps~, ms~)
}

///|
/// 两根手指并排（间距 `spacing`）按在 `from`，一起平移 `(dx, dy)`，分 `steps` 步
/// 在 `ms` 毫秒里完成，然后抬起。
pub fn Tester::two_finger_pan_at(
  self : Tester,
  from : @ui.Point,
  dx : Float,
  dy : Float,
  spacing~ : Float = 60.0,
  steps~ : Int32 = 8,
  ms~ : Double = 160.0,
) -> Unit {
  let n = steps.max(1)
  fn fingers(x : Float, y : Float) -> Array[@ui.Point] {
    [{ x: x - spacing / 2.0, y, }, { x: x + spacing / 2.0, y, }]
  }
  let touches = self.start_touches(fingers(from.x, from.y))
  defer touches.cancel()
  for i in 1..<=n {
    let f = Float::from_int(i) / Float::from_int(n)
    touches.advance(ms / n.to_double())
    touches.move_all(fingers(from.x + dx * f, from.y + dy * f))
  }
  touches.up_all()
}

///|
/// 双指平移元素：从元素中心开始，其余同 `two_finger_pan_at`。
pub fn Tester::two_finger_pan(
  self : Tester,
  finder : Finder,
  dx : Float,
  dy : Float,
  spacing~ : Float = 60.0,
  steps~ : Int32 = 8,
  ms~ : Double = 160.0,
) -> Unit raise TesterError {
  let center = self.center(finder)
  self.two_finger_pan_at(center, dx, dy, spacing~, steps~, ms~)
}

///|
/// 双指轻点：两根手指并排（间距 `spacing`）落在 `point` 两侧，几乎同时落下，
/// 不动，`hold` 毫秒后抬起。
pub fn Tester::two_finger_tap_at(
  self : Tester,
  point : @ui.Point,
  spacing~ : Float = 60.0,
  hold~ : Double = 80.0,
) -> Unit {
  let touches = self.start_touches([
    { x: point.x - spacing / 2.0, y: point.y, },
    { x: point.x + spacing / 2.0, y: point.y, },
  ])
  defer touches.cancel()
  touches.advance(hold)
  touches.up_all()
}

///|
/// 双指轻点元素中心。
pub fn Tester::two_finger_tap(
  self : Tester,
  finder : Finder,
  spacing~ : Float = 60.0,
  hold~ : Double = 80.0,
) -> Unit raise TesterError {
  let center = self.center(finder)
  self.two_finger_tap_at(center, spacing~, hold~)
}

///|
/// 触屏轻点：和移动端宿主一样一次交付按下和松开，期间 `Window::touch_input` 为真
/// （输入框据此区分手指轻点和鼠标点击，双击选词时显示手柄）。
pub fn Tester::touch_tap_at(self : Tester, point : @ui.Point) -> Unit {
  self.window.dispatch_tap(point)
  self.pump()
}

///|
/// 触屏长按：和移动端宿主一样交付长按手势，输入框和可选文本选词并显示手柄和
/// 编辑菜单。
pub fn Tester::touch_long_press_at(self : Tester, point : @ui.Point) -> Unit {
  self.window.dispatch_long_press(point)
  self.pump()
}

///|
/// 长按元素中心。
pub fn Tester::touch_long_press(
  self : Tester,
  finder : Finder,
) -> Unit raise TesterError {
  let point = self.center(finder)
  self.touch_long_press_at(point)
}
