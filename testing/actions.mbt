// 找元素和对元素做操作。操作都走真实的输入路径（`@ui.Window` 的
// `dispatch_*`），做完画一帧；动画和定时器要用 `pump` / `pump_and_settle` 推进。

///|
fn Tester::elements(self : Tester) -> Array[Element] {
  flatten(self.window.inspect())
}

///|
/// 在最新一帧里查找。
pub fn Tester::find(self : Tester, finder : Finder) -> Found {
  match (finder.select)(self.elements()) {
    [] => Nothing
    [one] => One(one)
    many => Many(many)
  }
}

///|
/// 找到的元素个数。
pub fn Tester::count(self : Tester, finder : Finder) -> Int32 {
  (finder.select)(self.elements()).length()
}

///|
/// 至少找到一个。
pub fn Tester::exists(self : Tester, finder : Finder) -> Bool {
  self.count(finder) > 0
}

///|
/// 找到的全部元素。
pub fn Tester::all(self : Tester, finder : Finder) -> Array[Element] {
  (finder.select)(self.elements())
}

///|
/// 正好一个，没有或者有多个时报错（列出界面上的元素或找到的元素）。
pub fn Tester::one(self : Tester, finder : Finder) -> Element raise TesterError {
  let all = self.elements()
  match (finder.select)(all) {
    [one] => one
    [] => {
      let near = all
        .filter(e => e.node.id is Some(_) || e.node.text is Some(_))
        .map(e => describe_node(e.node))
      let near = if near.length() > 12 { near[:12].to_owned() } else { near }
      raise NotFound(finder=finder.describe, near~)
    }
    many =>
      raise Ambiguous(
        finder=finder.describe,
        found=many.map(e => describe_node(e.node)),
      )
  }
}

///|
/// 正好找到一个，否则报错。
pub fn Tester::expect_one(
  self : Tester,
  finder : Finder,
) -> Unit raise TesterError {
  self.one(finder) |> ignore
}

///|
/// 一个都找不到，否则报错。
pub fn Tester::expect_none(
  self : Tester,
  finder : Finder,
) -> Unit raise TesterError {
  let found = self.all(finder)
  if !found.is_empty() {
    raise Ambiguous(
      finder="不应存在的 \{finder.describe}",
      found=found.map(e => describe_node(e.node)),
    )
  }
}

///|
/// 元素可见部分的中心（窗口坐标）。
pub fn Tester::center(
  self : Tester,
  finder : Finder,
) -> @ui.Point raise TesterError {
  let element = self.one(finder)
  guard element.node.visible is Some(b) else {
    raise NotVisible(finder=finder.describe)
  }
  { x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, }
}

///|
fn collect_hitboxes(node : @ui.InspectNode, out : Array[@ui.HitboxId]) -> Unit {
  if node.hitbox is Some(id) {
    out.push(id)
  }
  for child in node.children {
    collect_hitboxes(child, out)
  }
}

///|
/// 在 `point` 点下去能不能落到 `element` 上：该处的命中区域里要有它自己、它
/// 里面或者它外面（祖先）的元素的命中区域。该处没有任何命中区域时不算挡住。
fn Tester::check_hit(
  self : Tester,
  finder : Finder,
  element : Element,
  point : @ui.Point,
) -> Unit raise TesterError {
  let hits = self.window.hitboxes_at(point)
  guard !hits.is_empty() else { return }
  let related = []
  collect_hitboxes(element.node, related)
  for a in element.ancestors {
    if a.hitbox is Some(id) {
      related.push(id)
    }
  }
  if hits.iter().any(h => related.contains(h)) {
    return
  }
  let top = hits[0]
  let owner = self
    .elements()
    .search_by(e => e.node.hitbox == Some(top))
    .map(i => describe_node(self.elements()[i].node))
    .unwrap_or("命中区域 \{top.0}")
  raise WouldNotHit(finder=finder.describe, blocked_by=owner)
}

///|
/// 找到元素，确认点得到，返回要点的位置。
fn Tester::target(
  self : Tester,
  finder : Finder,
) -> @ui.Point raise TesterError {
  let element = self.one(finder)
  guard element.node.visible is Some(b) else {
    raise NotVisible(finder=finder.describe)
  }
  let point : @ui.Point = { x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, }
  self.check_hit(finder, element, point)
  point
}

///|
fn none() -> @ui.Modifiers {
  @ui.Modifiers::none()
}

///|
/// 在 `point` 处按一下 `button`，不检查目标。`modifiers` 是按下时按住的修饰键
/// （例如 shift 点选一段）；触屏没有修饰键，忽略。
pub fn Tester::tap_at(
  self : Tester,
  point : @ui.Point,
  button~ : @ui.MouseButton = Left,
  modifiers~ : @ui.Modifiers = none(),
) -> Unit {
  let window = self.window
  match self.input {
    Mouse => {
      window.dispatch_mouse_event(Move({ position: point, modifiers, }))
      window.dispatch_mouse_event(Down({ button, position: point, modifiers, }))
      window.dispatch_mouse_event(Up({ button, position: point, modifiers, }))
    }
    Touch =>
      // 和移动端宿主一样：手势识别后一次交付轻点（左键）或长按（右键），之后
      // 没有悬停；轻点和长按期间 `Window::touch_input` 为真
      match button {
        Left => window.dispatch_tap(point)
        Right => window.dispatch_long_press(point)
        _ => {
          window.dispatch_mouse_event(
            Down({ button, position: point, modifiers, }),
          )
          window.dispatch_mouse_event(
            Up({ button, position: point, modifiers, }),
          )
          window.mouse_exited()
        }
      }
  }
  self.pump()
}

///|
/// 点一下元素（可见部分的中心）。会落在别的元素上时报错。
pub fn Tester::tap(
  self : Tester,
  finder : Finder,
  button~ : @ui.MouseButton = Left,
  modifiers~ : @ui.Modifiers = none(),
) -> Unit raise TesterError {
  let point = self.target(finder)
  self.tap_at(point, button~, modifiers~)
}

///|
/// 连点两下（双击）。
pub fn Tester::double_tap(
  self : Tester,
  finder : Finder,
) -> Unit raise TesterError {
  let point = self.target(finder)
  self.tap_at(point)
  self.tap_at(point)
}

///|
/// 呼出上下文菜单：桌面是右键，触屏和移动端宿主一样是长按（交付成右键的按下
/// 和松开）。
pub fn Tester::long_press(
  self : Tester,
  finder : Finder,
) -> Unit raise TesterError {
  let point = self.target(finder)
  self.tap_at(point, button=Right)
}

///|
/// 把鼠标移到元素上（悬停）。触屏没有悬停，什么都不做。
pub fn Tester::hover(self : Tester, finder : Finder) -> Unit raise TesterError {
  let point = self.target(finder)
  self.hover_at(point)
}

///|
/// 把鼠标移到 `point`，不检查目标。触屏没有悬停，什么都不做。
pub fn Tester::hover_at(
  self : Tester,
  point : @ui.Point,
  modifiers~ : @ui.Modifiers = none(),
) -> Unit {
  if self.input is Mouse {
    self.window.dispatch_mouse_event(Move({ position: point, modifiers, }))
    self.pump()
  }
}

///|
/// 鼠标移出窗口。
pub fn Tester::mouse_exit(self : Tester) -> Unit {
  self.window.mouse_exited()
  self.pump()
}

///|
/// 从元素中心按住拖动 `(dx, dy)`，分 `steps` 步移动后松开。
pub fn Tester::drag(
  self : Tester,
  finder : Finder,
  dx : Float,
  dy : Float,
  steps~ : Int32 = 5,
) -> Unit raise TesterError {
  let start = self.target(finder)
  let gesture = self.start_gesture(start)
  defer gesture.cancel()
  let n = steps.max(1)
  for i in 1..<=n {
    let f = Float::from_int(i) / Float::from_int(n)
    gesture.move_to({ x: start.x + dx * f, y: start.y + dy * f, })
  }
  gesture.up()
}

///|
/// 在元素上滚动：`dy` 为正时内容向上移动（看到下面的内容），`dx` 同理。鼠标
/// 是一次滚轮；触屏和移动端宿主一样是一次手指拖动（开始、移动、结束）。
pub fn Tester::scroll(
  self : Tester,
  finder : Finder,
  dx~ : Float = 0.0,
  dy~ : Float = 0.0,
) -> Unit raise TesterError {
  let position = self.target(finder)
  self.scroll_at(position, dx~, dy~)
}

///|
/// 在 `position` 处滚动，不检查目标，方向同 `scroll`。
pub fn Tester::scroll_at(
  self : Tester,
  position : @ui.Point,
  dx~ : Float = 0.0,
  dy~ : Float = 0.0,
  modifiers~ : @ui.Modifiers = none(),
) -> Unit {
  let event = (phase : @ui.TouchPhase, x : Float, y : Float) => @ui.ScrollWheelEvent::{
    position,
    delta_x: x,
    delta_y: y,
    modifiers,
    precise: true,
    touch_phase: phase,
  }
  match self.input {
    Mouse =>
      self.window.dispatch_mouse_event(ScrollWheel(event(Moved, -dx, -dy)))
    Touch => {
      self.window.dispatch_touch_scroll(event(Started, 0.0, 0.0)) |> ignore
      self.window.dispatch_touch_scroll(event(Moved, -dx, -dy)) |> ignore
      self.window.dispatch_touch_scroll(event(Ended, 0.0, 0.0)) |> ignore
      self.window.dispatch_touch_scroll(event(Ended, 0.0, 0.0), momentum=true)
      |> ignore
    }
  }
  self.pump()
}

///|
/// 在 `scrollable` 上反复滚动 `step`，直到 `finder` 找到的元素出现在它的可见
/// 区域里（虚拟列表里还没构建的行也行）。滚了 `max_scrolls` 次还没出现时报错。
pub fn Tester::scroll_until_visible(
  self : Tester,
  finder : Finder,
  scrollable : Finder,
  step~ : Float = 50.0,
  max_scrolls~ : Int32 = 100,
) -> Unit raise TesterError {
  for _ in 0..<max_scrolls {
    let container = self.one(scrollable)
    if (finder.select)(self.elements()) is [e, ..] &&
      e.node.visible is Some(v) &&
      container.node.visible is Some(c) &&
      v.x >= c.x &&
      v.y >= c.y &&
      v.x + v.width <= c.x + c.width + 0.5 &&
      v.y + v.height <= c.y + c.height + 0.5 {
      return
    }
    self.scroll(scrollable, dy=step)
  }
  self.one(finder) |> ignore
  raise NotVisible(finder="滚动 \{max_scrolls} 次后的 \{finder.describe}")
}

///|
/// 点中输入框，把它的内容整个换成 `text`（经由输入处理器，和平台输入法的
/// 路径相同）。
pub fn Tester::enter_text(
  self : Tester,
  finder : Finder,
  text : String,
) -> Unit raise TesterError {
  self.tap(finder)
  guard self.window.active_input_handler() is Some(handler) else {
    raise NotFound(
      finder="点了 \{finder.describe} 之后拥有焦点的输入框",
      near=[],
    )
  }
  self.app.update(() => {
    (handler.replace_text)(Some((0, (handler.text)().length())), text)
  })
  self.pump()
}

///|
/// 在拥有焦点的输入框里输入文字（输入法提交）。
pub fn Tester::type_text(self : Tester, text : String) -> Unit {
  self.window.dispatch_ime_commit(text)
  self.pump()
}

///|
/// 依次按键，空格分隔，例如 `"cmd-a backspace"`、`"shift-tab"`。每个键按下后马上松开；
/// 要按住时用 `Tester::key_down`、`Tester::key_up`。
pub fn Tester::press(self : Tester, keys : String) -> Unit {
  for key in keys.split(" ") {
    guard !key.is_empty() else { continue }
    let keystroke = @ui.Keystroke::parse(key.to_owned())
    self.window.dispatch_key_down({ keystroke, is_held: false, }) |> ignore
    self.window.dispatch_key_up({ keystroke, }) |> ignore
    self.pump()
  }
}

///|
/// 按下一个键（写法同 `Tester::press`）不松开，再按住产生 `repeats` 次重复按下。返回第一次
/// 按下有没有被处理。窗口失去焦点（`Tester::activate` 另一个窗口）时框架会补发松开。
pub fn Tester::key_down(
  self : Tester,
  key : String,
  repeats~ : Int32 = 0,
) -> Bool {
  let keystroke = @ui.Keystroke::parse(key)
  let handled = self.window.dispatch_key_down({ keystroke, is_held: false, })
  self.pump()
  for _ in 0..<repeats {
    self.window.dispatch_key_down({ keystroke, is_held: true, }) |> ignore
    self.pump()
  }
  handled
}

///|
/// 松开 `Tester::key_down` 按下的键，返回有没有监听者停止传递。没按着这个键时什么也不做。
pub fn Tester::key_up(self : Tester, key : String) -> Bool {
  let handled = self.window.dispatch_key_up({
    keystroke: @ui.Keystroke::parse(key),
  })
  self.pump()
  handled
}

///|
/// 从焦点开始分发动作，返回是否有人处理。
pub fn Tester::dispatch_action(self : Tester, action : @ui.Action) -> Bool {
  let handled = self.window.dispatch_action(action)
  self.pump()
  handled
}
