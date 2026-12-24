// 回弹、下拉刷新、嵌套滚动、侧滑操作共用的部分：手指是不是还按着、同一个滚动内容
// 由谁来拨动。

///|
/// 一次滚动手势里手指是不是还按着。
///
/// 触控板和 `Window::dispatch_touch_scroll` 在抬手时发 `Ended`，惯性在它之后。iOS、
/// 鸿蒙和 Android 默认的滚动物理不一样：抬手后惯性接着用同一种 `Moved`，到惯性停下才
/// 发 `Ended`。那几个平台都把原始触点交给窗口，所以触屏手势看触点数就知道已经抬手。
priv struct ScrollContact {
  mut down : Bool
  /// 这次手势是手指在屏幕上（不是触控板）
  mut touch : Bool
}

///|
fn ScrollContact::new() -> ScrollContact {
  { down: false, touch: false, }
}

///|
/// 触屏手势的后续事件不会再来：别的手势（内容里的 `on_pan`）半路接管了触点，宿主的
/// 滚动结束被挡下。普通的抬手不算，宿主接着会发惯性或者 `Ended`。预绘制时用它收尾。
fn ScrollContact::taken(self : ScrollContact, window : @ui.Window) -> Bool {
  self.down && self.touch && window.pointer_claimed()
}

///|
/// 跟上一个滚动事件，返回手指是不是正好在这个事件之前抬起。之后看 `down`：为真时
/// 这段位移是手指拖出来的，否则是惯性或者鼠标滚轮。
fn ScrollContact::follow(
  self : ScrollContact,
  event : @ui.ScrollWheelEvent,
  momentum : Bool,
  window : @ui.Window,
) -> Bool {
  if event.touch_phase == Started {
    self.down = true
    self.touch = window.pointer_count() > 0
    return false
  }
  if self.down &&
    (
      momentum ||
      event.touch_phase == Ended ||
      (self.touch && window.pointer_count() == 0)
    ) {
    self.down = false
    return true
  }
  false
}

///|
/// 滚动结束了但手指还在屏幕上：第二根手指落下，宿主取消了滚动，不是用户松手。
fn ScrollContact::cancelled(self : ScrollContact, window : @ui.Window) -> Bool {
  self.touch && window.pointer_count() > 0
}

///|
/// 正在画的元素外面，已经有人负责拨动的滚动内容。`ScrollBounce` 和 `NestedScroll` 画
/// 里面的元素时把目标记进来：里面再有元素要接管同一个内容（组件自带的回弹、嵌套滚动
/// 自己的监听）就让开，一次滚动不会处理两遍。
let driven_targets : Array[@ui.ScrollHandle] = []

///|
fn is_driven(key : @ui.ScrollHandle) -> Bool {
  driven_targets.iter().any(driven => physical_equal(driven, key))
}

///|
/// 画 `f` 期间由外面的元素负责拨动 `key`。
fn with_driver(key : @ui.ScrollHandle, f : () -> Unit) -> Unit {
  driven_targets.push(key)
  f()
  driven_targets.pop() |> ignore
}

///|
/// 临界阻尼地滑向目标的一个数（侧滑的位移）：能随时换目标、被手指接管，也接得住松手
/// 的速度。
priv struct Glide {
  mut value : Float
  /// 每秒的变化量
  mut velocity : Float
  mut target : Float
  mut sampled_at : Double?
}

///|
/// 滑向目标的快慢（弧度 / 秒），相当于 `response` 为 350 毫秒的弹簧。
let glide_omega : Float = 17.95

///|
fn Glide::new() -> Glide {
  { value: 0.0, velocity: 0.0, target: 0.0, sampled_at: None, }
}

///|
/// 停在 `value` 上（手指正拖着，或者不要动画）。
fn Glide::hold(self : Glide, value : Float) -> Unit {
  self.value = value
  self.target = value
  self.velocity = 0.0
  self.sampled_at = None
}

///|
/// 从现在的位置带着 `velocity` 滑向 `target`。
fn Glide::go(
  self : Glide,
  target : Float,
  velocity : Float,
  now : Double,
) -> Unit {
  self.target = target
  self.velocity = velocity
  self.sampled_at = Some(now)
}

///|
/// 推进到 `now`，返回还在不在动。
fn Glide::step(self : Glide, now : Double) -> Bool {
  guard self.sampled_at is Some(at) else { return false }
  let seconds = overscroll_seconds(now - at)
  self.sampled_at = Some(now)
  let position = self.value - self.target
  let decay = @math.expf(-glide_omega * seconds)
  let c = self.velocity + glide_omega * position
  self.value = self.target + (position + c * seconds) * decay
  self.velocity = (self.velocity - glide_omega * c * seconds) * decay
  if (self.value - self.target).abs() < 0.3 && self.velocity.abs() < 5.0 {
    self.hold(self.target)
    return false
  }
  true
}
