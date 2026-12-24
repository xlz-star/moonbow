// 行高不一的虚拟列表（与 GPUI 的 `list` 相同）：每帧只构建、布局看得见的几项。
//
// 每项按列表的宽度单独布局（`layout_as_root`，各用一棵布局树，画过的项保留到
// 下一帧，排版缓存照常命中），先量出高度再定位置，所以同一帧里就能排对，不用
// 等下一帧补画。
// 滚动位置记成“可视区域顶边落在第几项、离它顶边多远”，上面的项高度变了
// （折叠展开、宽度变了、内容变长）也不会把看着的内容挤走。没画过的项按测过的
// 平均高度估计，只用来定滚动条。

///|
/// 列表内容不满一屏时贴在哪边。
pub(all) enum ListAlignment {
  /// 从顶边往下排
  Top
  /// 贴着底边；滚到最后一项时跟着新内容走（聊天记录）
  Bottom
}

///|
/// 列表的状态（与 GPUI 的 `ListState` 相同）：项数、各项测得的高度和滚动位置，
/// 由视图持有并跨帧保留，交给 `list`。
struct ListState {
  alignment : ListAlignment
  mut count : Int32
  /// 各项最近一次测得的高度（逻辑像素），没测过的是负数
  heights : Array[Float]
  /// 可视区域顶边落在第 `top` 项里，离它的顶边 `offset`
  mut top : Int32
  mut offset : Float
  /// 跟着末尾（只在 `Bottom` 对齐时有）：内容变长时继续显示最后面
  mut follow_tail : Bool
  /// 各项单独布局用的布局树，按项的下标
  roots : LayoutRoots[Int32]
  /// 滚动条：长度和位置按估计的内容总高度
  scroll : ScrollHandle
  /// 上一帧画出的滚动条偏移；拖动滚动条改了偏移时，按估计的高度跳过去
  mut shown_offset : Float
  /// 上一帧排到了末尾，之后没有往回滚过
  mut at_end : Bool
  /// `heights` 是在哪个文字倍数下测的，见 `ListState::sync_text_scale`
  mut text_scale : Float
  /// 上一帧可视区域的高度，算还能往末尾滚多远用
  mut viewport : Float
  /// 等着恢复的位置，见 `restoration.mbt`
  mut restoring : PendingItem?
}

///|
/// `count` 项的列表，滚动到开头（`Bottom` 对齐时跟着末尾）。
pub fn ListState::new(
  count : Int32,
  alignment~ : ListAlignment = Top,
) -> ListState {
  {
    alignment,
    count,
    heights: Array::make(count, -1.0),
    top: 0,
    offset: 0.0,
    follow_tail: alignment is Bottom,
    roots: LayoutRoots::new(),
    scroll: ScrollHandle::new(),
    shown_offset: 0.0,
    at_end: false,
    text_scale: 1.0,
    viewport: 0.0,
    restoring: None,
  }
}

///|
pub fn ListState::count(self : ListState) -> Int32 {
  self.count
}

///|
/// 改项数：在末尾增删，已有的项沿用测得的高度。
pub fn ListState::set_count(self : ListState, count : Int32) -> Unit {
  while self.heights.length() < count {
    self.heights.push(-1.0)
  }
  while self.heights.length() > count {
    self.heights.pop() |> ignore
    self.roots.remove(self.heights.length())
  }
  self.count = count
}

///|
/// 从第 `start` 项起去掉 `removed` 项、换成 `inserted` 项（与 GPUI 的
/// `ListState::splice` 相同）：别的项沿用测得的高度，改动在可视区域上面时看着的内容
/// 不动。正停在开头时留在开头，新加在最前面的项直接看得见。
pub fn ListState::splice(
  self : ListState,
  start : Int32,
  removed : Int32,
  inserted : Int32,
) -> Unit {
  let start = start.clamp(min=0, max=self.count)
  let end = (start + removed.max(0)).min(self.count)
  let inserted = inserted.max(0)
  let tail = self.heights.drain(end, self.count)
  self.heights.truncate(start)
  for _ in 0..<inserted {
    self.heights.push(-1.0)
  }
  self.heights.append(tail)
  self.count = self.heights.length()
  self.roots.clear()
  if self.alignment is Top && self.top <= 0 && self.offset <= 0.0 {
    return
  }
  if self.top >= end {
    self.top += inserted - (end - start)
  } else if self.top >= start {
    self.top = start
    self.offset = 0.0
  }
}

///|
/// 内容整个换了：忘掉测得的高度，回到开头（`Bottom` 对齐时回到末尾）。
pub fn ListState::reset(self : ListState, count : Int32) -> Unit {
  self.heights.clear()
  self.roots.clear()
  self.count = 0
  self.set_count(count)
  self.top = 0
  self.offset = 0.0
  self.follow_tail = self.alignment is Bottom
}

///|
/// 滚到末尾；`Bottom` 对齐时之后跟着新内容走。
pub fn ListState::scroll_to_end(self : ListState) -> Unit {
  self.restoring = None
  self.top = self.count
  self.offset = 0.0
  self.follow_tail = self.alignment is Bottom
}

///|
/// 第 `index` 项的顶边对齐可视区域顶边（项不够填满一屏时尽量靠后）。
pub fn ListState::scroll_to_item(self : ListState, index : Int32) -> Unit {
  self.restoring = None
  self.top = index
  self.offset = 0.0
  self.follow_tail = false
}

///|
/// 正跟着末尾（`Bottom` 对齐、滚到了最后）。
pub fn ListState::is_following_tail(self : ListState) -> Bool {
  self.follow_tail
}

///|
/// 内容往上滚 `delta`（负数往下）。已经在开头或跟着末尾、没法再滚时返回 `false`。
pub fn ListState::scroll_by(self : ListState, delta : Float) -> Bool {
  if delta < 0.0 {
    if self.top <= 0 && self.offset <= 0.0 {
      return false
    }
    self.at_end = false
    self.follow_tail = false
  } else if self.follow_tail || self.count == 0 {
    return false
  }
  self.offset += delta
  self.restoring = None
  true
}

///|
/// 第 `i` 项的高度：测过的用测得的，没测过的按 `estimate` 估计。
fn ListState::height_or(self : ListState, i : Int32, estimate : Float) -> Float {
  let h = self.heights[i]
  if h >= 0.0 {
    h
  } else {
    estimate
  }
}

///|
/// 没测过的项按测过的项的平均高度估计，一项都没测过时按 `fallback`。
fn ListState::estimate(self : ListState, fallback : Float) -> Float {
  let mut total : Float = 0.0
  let mut measured = 0
  for h in self.heights {
    if h >= 0.0 {
      total += h
      measured += 1
    }
  }
  if measured == 0 {
    fallback
  } else {
    total / Float::from_int(measured)
  }
}

///|
/// 按估计的高度跳到内容里 `offset` 处（拖动滚动条用）。
fn ListState::jump_to(
  self : ListState,
  offset : Float,
  estimate : Float,
) -> Unit {
  let mut rest = offset.max(0.0)
  let mut i = 0
  while i < self.count - 1 && rest >= self.height_or(i, estimate) {
    rest -= self.height_or(i, estimate)
    i += 1
  }
  self.top = i
  self.offset = rest
  self.follow_tail = false
}

///|
/// 文字倍数变了：测过的高度全部作废（没露出来的项否则一直按旧高度算），锚点仍是
/// 原来那一项，离它顶边的距离按这一项新旧高度的比例换算。
fn ListState::sync_text_scale(
  self : ListState,
  scale : Float,
  measure : (Int32) -> ListItem,
) -> Unit {
  if self.text_scale == scale {
    return
  }
  self.text_scale = scale
  let old : Float = if self.top >= 0 && self.top < self.count {
    self.heights[self.top]
  } else {
    -1.0
  }
  self.heights.fill(-1.0)
  if !self.follow_tail && self.offset != 0.0 && old > 0.0 {
    self.offset = self.offset / old * measure(self.top).height
  }
}

///|
/// 本帧画出的一项。
priv struct ListItem {
  index : Int32
  element : AnyElement
  height : Float
  mut y : Float
}

///|
/// 列表元素，见 `list`。
priv struct List {
  state : ListState
  style : Style
  render : (Int32) -> AnyElement
  /// 吸顶的分组标题的下标，升序，见 `list`
  sticky : Array[Int32]
  mut items : Array[ListItem]
  /// 本帧停在顶边的标题，画在别的项上面
  mut pinned : ListItem?
  mut hitbox : HitboxId?
}

///|
impl Element for List with fn request_layout(self, window) {
  window.request_layout(self.style, [])
}

///|
/// 第 `index` 项按 `width` 单独布局（同一帧里只布局一次），返回量出的高度。
fn List::measure(
  self : List,
  index : Int32,
  width : Float,
  built : @hashmap.HashMap[Int32, ListItem],
  window : Window,
) -> ListItem {
  if built.get(index) is Some(item) {
    return item
  }
  let state = self.state
  let element = sticky_heading((self.render)(index), index, self.sticky, window)
  let (_, height) = element.layout_as_root(
    state.roots.root(index, window),
    Definite(width),
    MaxContent,
    window,
  )
  state.heights[index] = height
  let item = { index, element, height, y: 0.0, }
  built.set(index, item)
  item
}

///|
impl Element for List with fn prepaint(self, bounds, window) {
  let state = self.state
  state.viewport = bounds.height
  state.apply_restoring(window.app.now())
  self.hitbox = Some(window.insert_hitbox(bounds))
  let built : @hashmap.HashMap[Int32, ListItem] = @hashmap.HashMap([])
  let measure = (i : Int32) => self.measure(i, bounds.width, built, window)
  state.sync_text_scale(window.text_scale(), measure)
  let estimate = state.estimate(bounds.height / 4.0)
  // 拖了滚动条：按估计的高度跳到对应位置
  if state.scroll.offset != state.shown_offset {
    state.restoring = None
    state.jump_to(state.scroll.offset, estimate)
  }
  state.at_end = false
  let items : Array[ListItem] = []
  // 从最后一项往上排满一屏；内容不满一屏时按对齐方式贴在顶边或底边
  let fill_from_end = () => {
    state.at_end = true
    items.clear()
    let mut used : Float = 0.0
    let mut i = state.count - 1
    while i >= 0 && used < bounds.height {
      let item = measure(i)
      items.push(item)
      used += item.height
      i -= 1
    }
    items.rev_in_place()
    let mut y = if used <= bounds.height {
      state.top = 0
      state.offset = 0.0
      match state.alignment {
        Top => bounds.y
        Bottom => bounds.bottom() - used
      }
    } else {
      state.top = items[0].index
      state.offset = used - bounds.height
      bounds.y - state.offset
    }
    for item in items {
      item.y = y
      y += item.height
    }
  }
  if state.count > 0 {
    if state.follow_tail || state.top >= state.count {
      fill_from_end()
      if state.alignment is Bottom {
        state.follow_tail = true
      }
    } else {
      // 规整锚点：偏移为负时往前走（新露出来的项要量），超出所在项时往后走
      // （跳过的项在可视区域上面，测过的就用测得的高度，不再构建）
      state.top = state.top.max(0)
      while state.offset < 0.0 && state.top > 0 {
        state.top -= 1
        state.offset += measure(state.top).height
      }
      state.offset = state.offset.max(0.0)
      let known = (i : Int32) => {
        if state.heights[i] >= 0.0 {
          state.heights[i]
        } else {
          measure(i).height
        }
      }
      while state.top < state.count - 1 && state.offset >= known(state.top) {
        state.offset -= known(state.top)
        state.top += 1
      }
      let mut y = bounds.y - state.offset
      let mut i = state.top
      while i < state.count && y < bounds.bottom() {
        let item = measure(i)
        item.y = y
        items.push(item)
        y += item.height
        i += 1
      }
      // 排到最后一项下面还有空（或正好排满）：滚到头了，改为贴着末尾
      if i == state.count && y <= bounds.bottom() {
        fill_from_end()
        if state.alignment is Bottom {
          state.follow_tail = true
        }
      }
    }
  }
  // 滚动条按估计的总高度
  let estimate = state.estimate(estimate)
  let mut total : Float = 0.0
  let mut before : Float = 0.0
  for i in 0..<state.count {
    if i == state.top {
      before = total
    }
    total += state.height_or(i, estimate)
  }
  state.scroll.max_offset = (total - bounds.height).max(0.0)
  state.scroll.offset = (before + state.offset).min(state.scroll.max_offset)
  state.shown_offset = state.scroll.offset
  let pinned = self.pin_header(items, bounds, measure)
  self.items = items
  self.pinned = pinned
  guard pinned is Some(header) else {
    window.with_content_mask(bounds, () => {
      for item in items {
        item.element.prepaint_at(bounds.x, item.y, window)
      }
    })
    return
  }
  // 标题盖住的那一条不能点到下面的项：命中区域按标题以下的部分裁剪，画的时候不裁
  // （标题可以是半透明的）
  let covered = (header.y + header.height - bounds.y).clamp(
    min=0.0,
    max=bounds.height,
  )
  window.with_content_mask(
    @scene.Bounds::new(
      bounds.x,
      bounds.y + covered,
      bounds.width,
      bounds.height - covered,
    ),
    () => {
      for item in items {
        item.element.prepaint_at(bounds.x, item.y, window)
      }
    },
  )
  window.with_content_mask(bounds, () => {
    if window.a11y_on {
      window.a11y_occluder(
        @scene.Bounds::new(bounds.x, bounds.y, bounds.width, covered),
      )
    }
    header.element.prepaint_at(bounds.x, header.y, window)
  })
}

///|
/// 本帧该停在顶边的分组标题：第一个看得见的项所在分组的标题，已经（部分）滚出顶边时
/// 停在顶边，被下一组的标题推走。标题本身还看得见时从 `items` 里取出来，不建两份。
fn List::pin_header(
  self : List,
  items : Array[ListItem],
  bounds : @scene.Bounds,
  measure : (Int32) -> ListItem,
) -> ListItem? {
  let sticky = self.sticky
  guard !sticky.is_empty() && !items.is_empty() else { return None }
  let first = items[0].index
  let k = last_at_most(sticky, first)
  guard k >= 0 else { return None }
  let index = sticky[k]
  if items[0].y > bounds.y || (index == first && items[0].y >= bounds.y) {
    return None
  }
  let header = if index == first { items.remove(0) } else { measure(index) }
  header.y = bounds.y
  if k + 1 < sticky.length() && !items.is_empty() {
    // `items` 是连续的几项，下一组的标题在里面时才推得到当前的标题
    let i = sticky[k + 1] - items[0].index
    if i >= 0 && i < items.length() {
      header.y = header.y.min(items[i].y - header.height)
    }
  }
  Some(header)
}

///|
impl Element for List with fn paint(self, bounds, window) {
  window.with_content_mask(bounds, () => {
    for item in self.items {
      item.element.paint(window)
    }
    if self.pinned is Some(header) {
      header.element.paint(window)
    }
  })
  guard self.hitbox is Some(hitbox) else { return }
  let state = self.state
  let scroll = state.scroll
  paint_scrollbars(scroll, bounds, bounds, hitbox, window, horizontal=false)
  // 滚轮：里面还能滚动的元素先处理；滚动只让列表所在的视图重画
  let view = window.painting_view
  window.on_content_scroll(scroll, hitbox, Bubble, (e, _, window, _) => {
    // 横向占优的留给里面的横条和外层；到底了也不拦，和滚动容器一样交给外层
    if e.delta_y == 0.0 ||
      e.delta_x.abs() > e.delta_y.abs() ||
      (e.delta_y < 0.0 && state.at_end) {
      return
    }
    if state.scroll_by(-e.delta_y) {
      window.redraw_view(view)
      window.stop_propagation()
    }
  })
}

///|
/// 行高不一的虚拟列表（与 GPUI 的 `list` 相同）：一共 `state.count()` 项，每帧
/// 只对看得见的项调用 `render(i)`。每项按列表的宽度单独布局、量出高度，高度
/// 不用事先知道，也可以随时变化。
///
/// `style` 决定列表本身占多大，必须不靠内容就能定出尺寸，例如
/// `div().flex_1().min_h(0.0).style()`。项之间没有间距，需要的话写在项里。
///
/// 项数变了要调用 `ListState::set_count`（在中间增删用 `ListState::splice`）；看不见的
/// 项内容变了不用通知，滚到它时重新测量。
///
/// `sticky_headers` 是分组标题的下标，升序：滚动时当前分组的标题停在顶边，被下一组的
/// 标题推走。标题画在别的项上面，要有不透明的底色；读屏把它们读成标题。分组再多也
/// 只多建一项。
pub fn[E : IntoElement] list(
  state : ListState,
  style : Style,
  render : (Int32) -> E,
  sticky_headers~ : Array[Int32] = no_sticky_headers,
) -> AnyElement {
  AnyElement::new(List::{
    state,
    style,
    render: i => render(i).into_any(),
    sticky: sticky_headers,
    items: [],
    pinned: None,
    hitbox: None,
  })
}
