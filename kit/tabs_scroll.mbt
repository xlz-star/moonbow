// 标签栏的横向滚动：标签多了放不下时，标签条可以用滚轮滚动，点到被裁掉的
// 标签会把它滚进可见区域。移植自 gpui-kit 的 `tab/tab_bar.rs` 里的
// `TabReveal`（Apache-2.0）。滚动本身由框架的横向滚动容器（`overflow_x_scroll`）
// 和 `ScrollHandle` 完成；这里另外记下标签条的可视区域和各标签的位置，点击
// 标签时按它们算要滚到哪里。

///|
/// 标签条的横向滚动：一个 `ScrollHandle`（位置、最大位置）加上上一帧量出的
/// 可视区域和各标签的位置。交给 `TabBar::track_scroll` 后，调用方可以读它、
/// 改它；不给的话标签栏自己按 id 保存一份。已经有 `ScrollHandle` 的话用
/// `TabScroll::from_handle` 套上。
///
/// 可视区域和各标签的位置是上一帧画出来的结果：标签栏第一次出现、或者布局变了
/// 之后的下一帧才是新的；滚动位置是当前的。
pub struct TabScroll {
  priv handle : @ui.ScrollHandle
  /// 可视区域，窗口坐标
  priv mut viewport : @scene.Bounds
  /// 各标签没有滚动时的位置，窗口坐标，下标就是标签序号
  priv items : Array[@scene.Bounds]
}

///|
pub fn TabScroll::new() -> TabScroll {
  TabScroll::from_handle(@ui.ScrollHandle::new())
}

///|
/// 套上一个已有的 `ScrollHandle`，标签条的滚动位置就是它的横向位置。
pub fn TabScroll::from_handle(handle : @ui.ScrollHandle) -> TabScroll {
  { handle, viewport: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0), items: [], }
}

///|
/// 标签条用的 `ScrollHandle`。
pub fn TabScroll::handle(self : TabScroll) -> @ui.ScrollHandle {
  self.handle
}

///|
/// 内容向左滚过的距离，0 是最左端。
pub fn TabScroll::offset(self : TabScroll) -> Float {
  self.handle.offset_x()
}

///|
/// 最大的滚动距离：内容宽度减去可视宽度。
pub fn TabScroll::max_offset(self : TabScroll) -> Float {
  self.handle.max_offset_x()
}

///|
/// 可视区域，窗口坐标；还没画过时宽度为 0。
pub fn TabScroll::viewport(self : TabScroll) -> @scene.Bounds {
  self.viewport
}

///|
/// 滚到 `offset`；超出范围的部分在下一帧布局后收回到 [0, max_offset]。
pub fn TabScroll::scroll_to(self : TabScroll, offset : Float) -> Unit {
  self.handle.scroll_to_x(offset.max(0.0))
}

///|
pub fn TabScroll::scroll_by(self : TabScroll, delta : Float) -> Unit {
  self.scroll_to(self.offset() + delta)
}

///|
/// 第 `index` 个标签没有滚动时的位置，窗口坐标。
pub fn TabScroll::item_bounds(
  self : TabScroll,
  index : Int32,
) -> @scene.Bounds? {
  if index >= 0 && index < self.items.length() {
    Some(self.items[index])
  } else {
    None
  }
}

///|
/// 标签的个数（上一帧画出来的）。
pub fn TabScroll::item_count(self : TabScroll) -> Int32 {
  self.items.length()
}

///|
/// 立刻滚到整个第 `index` 个标签都看得见，已经看得见就不动；可视区域放不下
/// 它时，让它的左边对齐可视区域的左边。
pub fn TabScroll::scroll_to_item(self : TabScroll, index : Int32) -> Unit {
  guard self.item_bounds(index) is Some(tab) else { return }
  let left = self.viewport.x
  let right = self.viewport.right()
  let mut offset = self.offset()
  if tab.right() > right + offset {
    offset = tab.right() - right
  }
  if tab.x < left + offset {
    offset = tab.x - left
  }
  self.scroll_to(offset.min(self.max_offset()))
}

///|
/// 标签的个数变了：让标签位置的数组跟着变。
fn TabScroll::resize(self : TabScroll, count : Int32) -> Unit {
  while self.items.length() < count {
    self.items.push(@scene.Bounds::new(0.0, 0.0, 0.0, 0.0))
  }
  while self.items.length() > count {
    self.items.pop() |> ignore
  }
}

///|
/// 标签条的可视区域发生了变化：记下新位置，改了就返回真。`bounds` 是这一帧
/// 画出来的位置（已经套上了滚动），换回没滚动时的位置再记。
fn TabScroll::measure_viewport(
  self : TabScroll,
  bounds : @scene.Bounds,
) -> Bool {
  let bounds = { ..bounds, x: bounds.x + self.offset(), }
  let changed = self.viewport != bounds
  self.viewport = bounds
  changed
}

///|
/// 同 `measure_viewport`，记第 `index` 个标签的位置。
fn TabScroll::measure_item(
  self : TabScroll,
  index : Int32,
  bounds : @scene.Bounds,
) -> Bool {
  guard index >= 0 && index < self.items.length() else { return false }
  let bounds = { ..bounds, x: bounds.x + self.offset(), }
  let changed = self.items[index] != bounds
  self.items[index] = bounds
  changed
}

///|
/// 正在滚向的位置。
priv struct RevealTarget {
  mut to : Float
  /// 上一帧设下的位置，第一帧是 `None`
  last : Float?
}

///|
/// 一个标签栏跨帧保存的状态。
priv struct TabBarState {
  /// 滑动指示器：上一次渲染时选中的标签
  mut prev_selected : Int32
  /// 指示器要去的位置：左边缘（相对第一个标签）和宽度
  mut to_left : Float
  mut to_width : Float
  /// 每切换一次标签加一，标签自己的过渡动画按它重新开始
  mut epoch : Int32
  /// 上一次渲染把指示器放在哪儿
  mut placed_left : Float
  mut placed_width : Float
  /// 折叠夹样式：鼠标在哪个标签上，没有为 -1
  mut hovered : Int32
  /// 点击后正在滚向的位置
  mut reveal : RevealTarget?
}

///|
fn TabBarState::new(selected : Int32) -> TabBarState {
  {
    prev_selected: selected,
    to_left: 0.0,
    to_width: 0.0,
    epoch: 0,
    placed_left: 0.0,
    placed_width: 0.0,
    hovered: -1,
    reveal: None,
  }
}

///|
let tab_bar_states : @ui.KeyedState[TabBarState] = @ui.KeyedState::new()

///|
let tab_scrolls : @ui.KeyedState[TabScroll] = @ui.KeyedState::new()

///|
/// 点击标签后露出它时，旁边的标签留出多少。
fn peek_for(size : Size) -> Float {
  match size {
    XSmall | Small => 24.0
    Large => 40.0
    _ => 32.0
  }
}

///|
/// 让第 `index` 个标签和它两侧各 `peek` 像素的邻居都看得见所需要的滚动位置，
/// 尽量少动；放不下时保证标签本身。`rtl` 时标签条从右往左排，前后邻居在物理
/// 位置上左右互换。
fn TabScroll::offset_revealing(
  self : TabScroll,
  index : Int32,
  peek : Float,
  rtl : Bool,
  offset~ : Float,
  max~ : Float,
) -> Float? {
  let at = (i : Int32) => self.item_bounds(i)
  guard at(index) is Some(tab) else { return None }
  let viewport = self.viewport
  // 物理上在 `index` 左右的标签：右到左时前后调换
  let (left_ix, right_ix) = if rtl {
    (index + 1, index - 1)
  } else {
    (index - 1, index + 1)
  }
  // 内容坐标里可见的范围是 [viewport.left + offset, viewport.right + offset]
  let want_left = match at(left_ix) {
    Some(prev) => (prev.right() - peek).max(prev.x)
    None => viewport.x
  }
  let want_right = match at(right_ix) {
    Some(next) => (next.x + peek).min(next.right())
    None => viewport.right() + max
  }
  let mut offset = offset
  let show_left = (left : Float) => {
    if left < viewport.x + offset {
      offset = left - viewport.x
    }
  }
  let show_right = (right : Float) => {
    if right > viewport.right() + offset {
      offset = right - viewport.right()
    }
  }
  // 后做的算数：先朝点击的方向的邻居，再背后的邻居，最后是标签自己
  let tab_center = tab.x + tab.width / 2.0
  let view_center = viewport.x + viewport.width / 2.0
  if tab_center - offset > view_center {
    show_left(want_left)
    show_right(want_right)
  } else {
    show_right(want_right)
    show_left(want_left)
  }
  show_right(tab.right())
  show_left(tab.x)
  Some(offset.max(0.0).min(max))
}

///|
/// 开始滚向第 `index` 个标签。
fn TabBarState::reveal_tab(
  self : TabBarState,
  scroll : TabScroll,
  index : Int32,
  peek : Float,
  rtl : Bool,
  window : @ui.Window,
) -> Unit {
  guard scroll.offset_revealing(
      index,
      peek,
      rtl,
      offset=scroll.offset(),
      max=scroll.max_offset(),
    )
    is Some(to) else {
    return
  }
  let running = self.reveal is Some(_)
  if !running && to == scroll.offset() {
    return
  }
  match self.reveal {
    // 改目标时保留弹簧的速度
    Some(target) => target.to = to
    None => self.reveal = Some({ to, last: None, })
  }
  window.refresh()
}

///|
/// 把进行中的滚动推进一帧。
fn TabBarState::advance_reveal(
  self : TabBarState,
  scroll : TabScroll,
  spring_id : String,
  window : @ui.Window,
) -> Unit {
  guard self.reveal is Some(target) else { return }
  let offset = scroll.offset()
  // 自上一帧起用户又滚了滚轮，滚动交还给用户
  if target.last is Some(last) && last != offset {
    self.reveal = None
    return
  }
  let policy = Theme::global().motion.spring_move
  if target.last is None {
    // 从标签条现在的位置出发，而不是上一次滚动停下的地方
    window.spring(offset, policy.with_travel(false), id=spring_id) |> ignore
  }
  let x = window.spring(target.to, policy, id=spring_id)
  scroll.handle.scroll_to_x(x)
  self.reveal = if x != target.to {
    Some({ to: target.to, last: Some(x), })
  } else {
    None
  }
}

///|
/// 滑动指示器：把选中的标签换了之后，按新位置更新指示器要去的位置。指示器是
/// 标签条内容的第一个子元素，位置从可视区域的左边（没滚动时）量起。
fn TabBarState::update_indicator_target(
  self : TabBarState,
  selected : Int32,
  scroll : TabScroll,
) -> Unit {
  let prev = self.prev_selected
  if scroll.viewport.width == 0.0 {
    // 标签栏还没有宽度：还量不出位置
    if prev != selected {
      self.prev_selected = selected
    }
    return
  }
  let first_x = scroll.viewport.x
  if prev != selected {
    if scroll.item_bounds(selected) is Some(to) {
      // 只有从一个还在的标签切走，才让标签自己的过渡重新开始
      let epoch = if scroll.item_bounds(prev) is Some(_) {
        self.epoch + 1
      } else {
        self.epoch
      }
      self.to_left = to.x - first_x
      self.to_width = to.width
      self.epoch = epoch
    }
    self.prev_selected = selected
    return
  }
  if scroll.item_bounds(selected) is Some(to) {
    let left = to.x - first_x
    if left != self.to_left || to.width != self.to_width {
      self.to_left = left
      self.to_width = to.width
    }
  }
}
