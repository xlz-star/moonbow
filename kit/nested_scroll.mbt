// 可折叠标题栏和嵌套滚动，行为参照 Flutter 的 `SliverAppBar` 和 `NestedScrollView`：
// 头部的高度随滚动从展开变到收起，下面可以有一条固定的栏（标签条），再下面是滚动
// 内容。往末尾滚先收起头部再滚内容，往开头滚先把内容滚到顶再展开头部。
//
// 头部和内容由同一个监听一起拨动（`NestedScrollState` 实现 `@ui.ScrollTarget`），交接
// 发生在一次位移的中间，手指和惯性都不会断，也不丢零头。每个标签页各有自己的滚动
// 位置，切换时换一个 `target`，位置就留在各自的句柄里。
//
// 要回弹或下拉刷新时，把它们包在外面，目标给 `NestedScrollState`：
//
// ```
// let page = @kit.NestedScroll::new(self.nested, self.tabs[i].scroll, body)
//   .header(220.0, collapsed=56.0, progress => title_bar(progress))
//   .bar(tab_bar)
// @kit.PullRefresh::new(self.refresh, self.nested, page.into_any())
// ```

///|
/// 头部收起了多少，由视图持有并跨帧保留，交给 `NestedScroll`。
pub struct NestedScrollState {
  /// 头部已经收起的距离，0 到 `range`
  priv mut offset : Float
  /// 头部一共能收起多少，和其中高度变化的那一段（其余是整个滚出去）
  priv mut range : Float
  priv mut shrink : Float
  /// 当前的滚动内容
  priv mut body : &@ui.ScrollTarget?
  /// 登记滚动监听用
  priv key : @ui.ScrollHandle
  priv ongoing : OngoingScroll
  priv header_root : @ui.LayoutRoot
  priv bar_root : @ui.LayoutRoot
  priv body_root : @ui.LayoutRoot
}

///|
pub fn NestedScrollState::new() -> NestedScrollState {
  {
    offset: 0.0,
    range: 0.0,
    shrink: 0.0,
    body: None,
    key: @ui.ScrollHandle::new(),
    ongoing: OngoingScroll::new(),
    header_root: @ui.LayoutRoot::new(),
    bar_root: @ui.LayoutRoot::new(),
    body_root: @ui.LayoutRoot::new(),
  }
}

///|
/// 头部收起的进度：0 是完全展开，1 是收到最小高度（不固定的头部之后再整个滚出去，
/// 进度停在 1）。
pub fn NestedScrollState::progress(self : NestedScrollState) -> Float {
  if self.shrink > 0.0 {
    (self.offset / self.shrink).min(1.0)
  } else if self.offset > 0.0 {
    1.0
  } else {
    0.0
  }
}

///|
/// 展开头部。内容的滚动位置不变。
pub fn NestedScrollState::expand(self : NestedScrollState) -> Unit {
  self.offset = 0.0
}

///|
/// 收起头部。内容的滚动位置不变。
pub fn NestedScrollState::collapse(self : NestedScrollState) -> Unit {
  self.offset = self.range
}

///|
/// 往末尾先用头部再用内容，往开头先用内容再用头部。
pub impl @ui.ScrollTarget for NestedScrollState with fn scroll_room(self, delta) {
  let body = (d : Float) => {
    match self.body {
      Some(body) => body.scroll_room(d)
      None => 0.0
    }
  }
  if delta > 0.0 {
    let header = delta.min(self.range - self.offset).max(0.0)
    if header == delta {
      return delta
    }
    let used = body(delta - header)
    if used == delta - header {
      delta
    } else {
      header + used
    }
  } else {
    let used = body(delta)
    if used == delta {
      delta
    } else {
      used + (delta - used).max(-self.offset)
    }
  }
}

///|
pub impl @ui.ScrollTarget for NestedScrollState with fn scroll_content(
  self,
  delta,
) {
  let used = @ui.ScrollTarget::scroll_room(self, delta)
  let body = (d : Float) => {
    match self.body {
      Some(body) => body.scroll_content(d)
      None => 0.0
    }
  }
  if delta > 0.0 {
    let header = delta.min(self.range - self.offset).max(0.0)
    self.offset += header
    if header < delta {
      body(delta - header) |> ignore
    }
  } else if delta < 0.0 {
    let rest = delta - body(delta)
    self.offset = (self.offset + rest).max(0.0)
  }
  used
}

///|
pub impl @ui.ScrollTarget for NestedScrollState with fn scroll_range(self) {
  self.range +
  (match self.body {
    Some(body) => body.scroll_range()
    None => 0.0
  })
}

///|
pub impl @ui.ScrollTarget for NestedScrollState with fn scroll_key(self) {
  self.key
}

///|
/// 可折叠的头部、固定的栏和滚动内容，见文件开头。
pub struct NestedScroll {
  priv state : NestedScrollState
  priv target : &@ui.ScrollTarget
  priv body : @ui.AnyElement
  priv mut expanded : Float
  priv mut collapsed : Float
  priv mut pinned : Bool
  priv mut render_header : ((Float) -> @ui.AnyElement)?
  priv mut bar : @ui.AnyElement?
  priv root : @ui.Div
  /// 本帧的头部和命中区域
  priv mut header : @ui.AnyElement?
  priv mut hitbox : @ui.HitboxId?
}

///|
/// `body` 是滚动内容（占满头部和固定栏以下的区域），`target` 是它的滚动位置。默认占满
/// 父元素剩下的空间，用 `refine` 改。
pub fn[T : @ui.ScrollTarget] NestedScroll::new(
  state : NestedScrollState,
  target : T,
  body : @ui.AnyElement,
) -> NestedScroll {
  {
    state,
    target: target as &@ui.ScrollTarget,
    // 占满的写法（`flex_1`、`size_full`）在里面都成立
    body: @ui.div().size_full().flex_col().child(body).into_any(),
    expanded: 0.0,
    collapsed: 0.0,
    pinned: true,
    render_header: None,
    bar: None,
    root: @ui.div().flex_1().min_h(0.0).w_full().overflow_hidden(),
    header: None,
    hitbox: None,
  }
}

///|
/// 头部：展开时高 `expanded`，随滚动连续变到 `collapsed`（默认 0）。`render` 的参数是
/// 收起的进度，0 到 1，返回的元素占满当时的高度。`pinned`（默认）收起后停在顶部；为假时
/// 收到最小高度后跟着内容滚出去。
pub fn[E : @ui.IntoElement] NestedScroll::header(
  self : NestedScroll,
  expanded : Float,
  render : (Float) -> E,
  collapsed~ : Float = 0.0,
  pinned~ : Bool = true,
) -> NestedScroll {
  if !(collapsed >= 0.0 && expanded >= collapsed) {
    abort(
      "头部收起后的高度不能是负数，也不能超过展开的高度",
    )
  }
  self.expanded = expanded
  self.collapsed = collapsed
  self.pinned = pinned
  self.render_header = Some(progress => render(progress).into_any())
  self
}

///|
/// 头部下面一直看得见的一条（标签条、筛选条），高度按内容。
pub fn[E : @ui.IntoElement] NestedScroll::bar(
  self : NestedScroll,
  bar : E,
) -> NestedScroll {
  self.bar = Some(bar.into_any())
  self
}

///|
/// 调整外层容器的样式（尺寸、底色）。
pub fn NestedScroll::refine(
  self : NestedScroll,
  f : (@ui.Div) -> @ui.Div,
) -> NestedScroll {
  f(self.root) |> ignore
  self
}

///|
pub impl @ui.IntoElement for NestedScroll with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
pub extend NestedScroll with @ui.IntoElement::{into_any}

///|
pub impl @ui.Element for NestedScroll with fn request_layout(self, window) {
  self.root.lazy_children(0.0, (bounds, _, _, window) => {
    self.place(bounds, window)
  })
  |> ignore
  @ui.Element::request_layout(self.root, window)
}

///|
pub impl @ui.Element for NestedScroll with fn prepaint(self, bounds, window) {
  self.hitbox = Some(window.insert_hitbox(bounds))
  @ui.Element::prepaint(self.root, bounds, window)
}

///|
/// 换成这一帧的头部高度。高度变了（文字倍数变化、换了标题栏）时收起的进度不变；已经
/// 整个滚出去的那一段也按比例换算。
fn NestedScrollState::resize(
  self : NestedScrollState,
  expanded : Float,
  collapsed : Float,
  pinned : Bool,
) -> Unit {
  let shrink = expanded - collapsed
  let range = if pinned { shrink } else { expanded }
  if shrink != self.shrink || range != self.range {
    self.offset = if self.offset <= 0.0 {
      0.0
    } else if self.offset < self.shrink {
      self.offset / self.shrink * shrink
    } else if self.offset > self.shrink {
      shrink +
      (self.offset - self.shrink) /
      (self.range - self.shrink) *
      (range - shrink)
    } else {
      shrink
    }
    self.shrink = shrink
    self.range = range
  }
  self.offset = self.offset.clamp(min=0.0, max=range)
}

///|
/// 依次放好头部、固定栏和内容。内容每帧都正好占满剩下的高度，头部展开时最后一项也
/// 滚得到。
fn NestedScroll::place(
  self : NestedScroll,
  bounds : @scene.Bounds,
  window : @ui.Window,
) -> Array[@ui.AnyElement] {
  let state = self.state
  state.body = Some(self.target)
  if self.render_header is None {
    self.expanded = 0.0
    self.collapsed = 0.0
  }
  state.resize(self.expanded, self.collapsed, self.pinned)
  let children = []
  let mut y = bounds.y
  let height = (self.expanded - state.offset).max(self.collapsed)
  // 不固定的头部收到最小高度后往上滚出去
  let gone = (state.offset - state.shrink).max(0.0)
  if self.render_header is Some(render) && height - gone > 0.0 {
    let header = render(state.progress())
    header.layout_as_root(
      state.header_root,
      Definite(bounds.width),
      Definite(height),
      window,
    )
    |> ignore
    window.with_content_mask(
      @scene.Bounds::new(bounds.x, bounds.y, bounds.width, height - gone),
      () => header.prepaint_at(bounds.x, bounds.y - gone, window),
    )
    self.header = Some(header)
    y += height - gone
  }
  if self.bar is Some(bar) {
    let (_, bar_height) = bar.layout_as_root(
      state.bar_root,
      Definite(bounds.width),
      MaxContent,
      window,
    )
    bar.prepaint_at(bounds.x, y, window)
    children.push(bar)
    y += bar_height
  }
  self.body.layout_as_root(
    state.body_root,
    Definite(bounds.width),
    Definite((bounds.bottom() - y).max(0.0)),
    window,
  )
  |> ignore
  self.body.prepaint_at(bounds.x, y, window)
  children
}

///|
pub impl @ui.Element for NestedScroll with fn paint(self, bounds, window) {
  guard self.hitbox is Some(hitbox) else { return }
  let state = self.state
  if !is_driven(state.key) {
    let view = window.current_view()
    // 在内容之前登记，捕获阶段先收到；外面有 `ScrollBounce` 拨动时不登记
    window.on_content_scroll(state.key, hitbox, Capture, (e, _, window, app) => {
      let (dx, dy) = state.ongoing.lock(
        e.delta_x,
        e.delta_y,
        e.touch_phase,
        app.now(),
      )
      if dx.abs() > dy.abs() || dy == 0.0 {
        return
      }
      if @ui.ScrollTarget::scroll_content(state, -dy) != 0.0 {
        window.redraw_view(view)
        window.stop_propagation()
      }
    })
  }
  @ui.Element::paint(self.root, bounds, window)
  // 内容自带的回弹（列表、表格）不再单独拨动它
  with_driver(self.target.scroll_key(), () => {
    window.with_content_mask(bounds, () => self.body.paint(window))
  })
  // 头部最后画，内容拉伸、阴影都在它下面
  if self.header is Some(header) {
    window.with_content_mask(bounds, () => header.paint(window))
  }
}
