///|
/// 滚动位置。由调用方持有并跨帧保留，交给 `Div::overflow_y_scroll`、
/// `Div::overflow_x_scroll` 或 `Div::overflow_scroll`。纵向的方法不带后缀
/// （`offset`、`scroll_to`），横向的带 `_x` 后缀（`offset_x`、`scroll_to_x`）。
struct ScrollHandle {
  /// 内容向上滚过的距离（逻辑像素），范围 [0, max_offset]。
  mut offset : Float
  /// 上一帧布局得到的最大滚动距离：内容高度减去可视高度。
  mut max_offset : Float
  /// 拖动滚动条时，按下点在滑块里的纵向位置；没在拖动时为 `None`。
  mut drag : Float?
  /// 内容向左滚过的距离（逻辑像素），范围 [0, max_offset_x]。
  mut offset_x : Float
  /// 上一帧布局得到的横向最大滚动距离：内容宽度减去可视宽度。
  mut max_offset_x : Float
  /// 拖动横向滚动条时，按下点在滑块里的横向位置；没在拖动时为 `None`。
  mut drag_x : Float?
  /// 虚拟列表（见 `uniform_list`）各行单独布局用的布局树，按行号；没用过时
  /// 为 `None`
  mut rows : LayoutRoots[Int32]?
  /// `uniform_list` 上一帧的行高（没用过时是 0）和画完后的滚动偏移：行高变了、偏移没人
  /// 动过时，按它们换算，让顶上的行留在原处
  mut row_height : Float
  mut row_offset : Float
  /// 滚动条的淡入淡出状态，见 `scrollbar_fade.mbt`
  fade : ScrollbarFade
  /// 等着恢复的位置，见 `restoration.mbt`
  mut restoring : PendingScroll?
}

///|
pub fn ScrollHandle::new() -> ScrollHandle {
  {
    offset: 0.0,
    max_offset: 0.0,
    drag: None,
    offset_x: 0.0,
    max_offset_x: 0.0,
    drag_x: None,
    rows: None,
    row_height: 0.0,
    row_offset: 0.0,
    fade: ScrollbarFade::new(),
    restoring: None,
  }
}

///|
/// 正在拖动滚动条。
pub fn ScrollHandle::is_dragging(self : ScrollHandle) -> Bool {
  self.drag is Some(_)
}

///|
pub fn ScrollHandle::offset(self : ScrollHandle) -> Float {
  self.offset
}

///|
pub fn ScrollHandle::max_offset(self : ScrollHandle) -> Float {
  self.max_offset
}

///|
/// 滚动到 `offset`；超出范围的部分在下一帧布局后收回到 [0, max_offset]。
pub fn ScrollHandle::scroll_to(self : ScrollHandle, offset : Float) -> Unit {
  self.offset = offset.max(0.0)
  self.restoring = None
}

///|
pub fn ScrollHandle::scroll_by(self : ScrollHandle, delta : Float) -> Unit {
  self.scroll_to(self.offset + delta)
}

///|
/// 正在拖动横向滚动条。
pub fn ScrollHandle::is_dragging_x(self : ScrollHandle) -> Bool {
  self.drag_x is Some(_)
}

///|
/// 内容向左滚过的距离。
pub fn ScrollHandle::offset_x(self : ScrollHandle) -> Float {
  self.offset_x
}

///|
/// 上一帧布局得到的横向最大滚动距离：内容宽度减去可视宽度；不能横向滚动时为 0。
pub fn ScrollHandle::max_offset_x(self : ScrollHandle) -> Float {
  self.max_offset_x
}

///|
/// 横向滚动到 `offset`；超出范围的部分在下一帧布局后收回到 [0, max_offset_x]。
pub fn ScrollHandle::scroll_to_x(self : ScrollHandle, offset : Float) -> Unit {
  self.offset_x = offset.max(0.0)
  self.restoring = None
}

///|
pub fn ScrollHandle::scroll_by_x(self : ScrollHandle, delta : Float) -> Unit {
  self.scroll_to_x(self.offset_x + delta)
}

///|
/// 悬停、按下或获得焦点时覆盖的外观。`text_color` 改的是本元素里继承下来的
/// 文字和图标颜色，里面自己设了颜色的元素不受影响。
#derive(Eq, Debug)
pub(all) struct StyleRefinement {
  mut background : @scene.Background?
  mut border_color : @scene.Rgba?
  mut text_color : @scene.Rgba?
}

///|
pub fn StyleRefinement::new() -> StyleRefinement {
  { background: None, border_color: None, text_color: None, }
}

///|
pub fn[B : @scene.IntoBackground] StyleRefinement::bg(
  self : StyleRefinement,
  color : B,
) -> StyleRefinement {
  self.background = Some(color.into_background())
  self
}

///|
pub fn StyleRefinement::border_color(
  self : StyleRefinement,
  color : @scene.Rgba,
) -> StyleRefinement {
  self.border_color = Some(color)
  self
}

///|
pub fn StyleRefinement::text_color(
  self : StyleRefinement,
  color : @scene.Rgba,
) -> StyleRefinement {
  self.text_color = Some(color)
  self
}

///|
/// 没有处理函数时，`Interactivity` 的各个数组共用下面这些空数组，省掉每个元素十一次
/// 分配（多数带 `id` 或只有一两种处理的元素用不到大部分数组）。共用的数组绝不能
/// 直接 `push`：追加一律走 `list_with`，它在数组为空时换成只有这一项的新数组。
let no_mouse_down : Array[(MouseButton, (MouseDownEvent, Window, App) -> Unit)] = []

///|
let no_mouse_up : Array[(MouseButton, (MouseUpEvent, Window, App) -> Unit)] = []

///|
let no_mouse_move : Array[(MouseMoveEvent, Window, App) -> Unit] = []

///|
let no_hover_listeners : Array[(Bool, Window, App) -> Unit] = []

///|
let no_scroll_wheel : Array[(ScrollWheelEvent, Window, App) -> Unit] = []

///|
let no_click : Array[(ClickEvent, Window, App) -> Unit] = []

///|
let no_mouse_down_out : Array[(MouseDownEvent, Window, App) -> Unit] = []

///|
let no_key_down : Array[(KeyDownEvent, Window, App) -> Unit] = []

///|
let no_actions : Array[(Action, (Window, App) -> Unit)] = []

///|
let no_capture_actions : Array[(Action, (Window, App) -> Unit)] = []

///|
let no_focus_listeners : Array[FocusNodeListener] = []

///|
/// 往 `list` 末尾加 `item`，返回要存回去的数组。
fn[T] list_with(list : Array[T], item : T) -> Array[T] {
  if list.is_empty() {
    [item]
  } else {
    list.push(item)
    list
  }
}

///|
/// 元素的交互设置：事件处理、状态样式、焦点和按键上下文。
priv struct Interactivity {
  mut id : String?
  /// 本帧预绘制时算出的全局元素编号
  mut global_id : String
  mut hitbox : HitboxId?
  mut cursor : CursorStyle?
  mut occlude : Bool
  mut mouse_down : Array[(MouseButton, (MouseDownEvent, Window, App) -> Unit)]
  mut mouse_up : Array[(MouseButton, (MouseUpEvent, Window, App) -> Unit)]
  mut mouse_move : Array[(MouseMoveEvent, Window, App) -> Unit]
  mut touch : (Bool, (TouchEvent, Window, App) -> Unit)?
  /// 捏合、旋转、平移、双指轻点，见 `multitouch.mbt`
  mut multi : MultiHandlers?
  /// 鼠标进入、离开命中区域时调用，见 `Div::on_hover`
  mut hover_listeners : Array[(Bool, Window, App) -> Unit]
  mut scroll_wheel : Array[(ScrollWheelEvent, Window, App) -> Unit]
  mut click : Array[(ClickEvent, Window, App) -> Unit]
  mut mouse_down_out : Array[(MouseDownEvent, Window, App) -> Unit]
  /// 本帧里面登记的推迟元素在 `Window::deferred_draws` 里的范围，不含终点；只有监听
  /// `mouse_down_out` 时才记
  mut deferred : (Int32, Int32)
  /// 拖放的设置（`on_drag`、`on_drop` 等），见 `drag_drop.mbt`；没有拖放监听者的
  /// 元素是 `None`
  mut dnd : DragDrop?
  mut key_down : Array[(KeyDownEvent, Window, App) -> Unit]
  /// 捕获阶段的按下，和两个阶段的松开，见 `key_up.mbt`
  mut keys : KeyListeners?
  mut actions : Array[(Action, (Window, App) -> Unit)]
  mut capture_actions : Array[(Action, (Window, App) -> Unit)]
  mut key_context : KeyContext?
  mut focus : FocusHandle?
  mut hover : StyleRefinement?
  mut active : StyleRefinement?
  mut focus_style : StyleRefinement?
  /// 组名：组里的元素可以按这个元素的悬停、按下状态改外观，见 `Div::group`
  mut group : String?
  mut group_hover : (String, StyleRefinement)?
  mut group_active : (String, StyleRefinement)?
  /// 背景、边框和文字颜色变化时的过渡，见 `Div::transition`
  mut transition : StyleTransition?
  /// 焦点陷阱的设置，见 `Div::focus_trap`
  mut focus_trap : FocusTrap?
  /// 焦点变化的监听者，见 `Div::on_focus`
  mut focus_listeners : Array[FocusNodeListener]
  /// 元素要有自己的焦点句柄（没有 `track_focus` 时按元素编号自动建一个），见
  /// `Div::tab_index`
  mut focusable : Bool
  /// 自动建的焦点句柄在 Tab 顺序里的位置；`tab_group` 的元素也用它当组的位置
  mut tab_index : Int32?
  mut tab_stop : Bool
  /// 元素是一个 Tab 组，见 `Div::tab_group`
  mut tab_group : Bool
  /// 按住能拖动窗口，见 `Div::window_drag_area`
  mut window_drag : Bool
  /// 无障碍语义，见 `accessibility_semantics.mbt`
  mut semantics : Semantics?
}

///|
fn Interactivity::new() -> Interactivity {
  {
    id: None,
    global_id: "",
    hitbox: None,
    cursor: None,
    occlude: false,
    mouse_down: no_mouse_down,
    mouse_up: no_mouse_up,
    mouse_move: no_mouse_move,
    touch: None,
    multi: None,
    hover_listeners: no_hover_listeners,
    scroll_wheel: no_scroll_wheel,
    click: no_click,
    mouse_down_out: no_mouse_down_out,
    deferred: (0, 0),
    dnd: None,
    key_down: no_key_down,
    keys: None,
    actions: no_actions,
    capture_actions: no_capture_actions,
    key_context: None,
    focus: None,
    hover: None,
    active: None,
    focus_style: None,
    group: None,
    group_hover: None,
    group_active: None,
    transition: None,
    focus_trap: None,
    focus_listeners: no_focus_listeners,
    focusable: false,
    tab_index: None,
    tab_stop: false,
    tab_group: false,
    window_drag: false,
    semantics: None,
  }
}

///|
/// 不参加容器的布局、预绘制时才构建的子元素（`uniform_list` 的行）。
priv struct LazyChildren {
  /// 滚动内容的底边（相对容器左上角，不含底部的内边距和边框），定滚动范围
  bottom : Float
  /// 容器的滚动偏移为 (横向, 纵向) 时构建子元素，各自单独布局并预绘制，
  /// 返回它们供绘制
  prepaint : (@scene.Bounds, Float, Float, Window) -> Array[AnyElement]
}

///|
/// 通用容器：flex / 块级布局、背景、边框、圆角、阴影、裁剪、纵向和横向滚动，
/// 以及鼠标、键盘交互。样式用链式方法设置，每个方法都修改自身并返回自身。
struct Div {
  style : Style
  children : Array[AnyElement]
  mut scroll : ScrollHandle?
  /// 不画滚动条滑块（内容超出时也不画），见 `Div::hide_scrollbars`
  mut scrollbars_hidden : Bool
  /// 交互设置。没有任何交互、也不能滚动的元素（绝大多数）是 `None`，不分配；
  /// 第一次设置交互或需要登记命中区域时才由 `Div::ia` 创建
  mut interactivity : Interactivity?
  /// 本帧的布局节点
  mut layout_id : LayoutId
  /// 预绘制时才构建的子元素，见 `LazyChildren`；有它时 `children` 在布局阶段是空的
  mut lazy_children : LazyChildren?
  /// 子树的语言覆盖，见 `Div::locale`
  mut locale : @i18n.Locale?
}

///|
pub fn div() -> Div {
  {
    style: Style::new(),
    children: [],
    scroll: None,
    scrollbars_hidden: false,
    interactivity: None,
    layout_id: LayoutId(-1),
    lazy_children: None,
    locale: None,
  }
}

///|
/// 元素的交互设置，第一次用到时创建。
fn Div::ia(self : Div) -> Interactivity {
  match self.interactivity {
    Some(ia) => ia
    None => {
      let ia = Interactivity::new()
      self.interactivity = Some(ia)
      ia
    }
  }
}

///|
/// 让容器的子元素不参加布局、在预绘制时才构建（与 GPUI 的
/// `Interactivity::prepaint(content_size, f)` 相同，虚拟列表用）：容器只登记自己
/// 一个布局节点，滚动范围的底边是 `bottom`（相对容器左上角，不含底部的内边距和
/// 边框）。预绘制时，在容器的裁剪里、滚动偏移收回到范围以内之后调用
/// `prepaint(容器的位置, 横向偏移, 纵向偏移, window)`：它构建看得见的子元素，
/// 各自单独布局（`AnyElement::layout_as_root`）并预绘制，返回它们供绘制。容器
/// 不能再有普通的子元素。
pub fn Div::lazy_children(
  self : Div,
  bottom : Float,
  prepaint : (@scene.Bounds, Float, Float, Window) -> Array[AnyElement],
) -> Div {
  guard self.children.is_empty() else {
    abort("lazy_children 的容器里不能再有普通的子元素")
  }
  self.lazy_children = Some({ bottom, prepaint, })
  self
}

///|
pub fn Div::style(self : Div) -> Style {
  self.style
}

///|
pub impl IntoElement for Div with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend Div with IntoElement::{into_any}

///|
pub impl ParentElement for Div with fn add_children(self, children) {
  self.children.append(children)
}

///|
pub fn[E : IntoElement] Div::child(self : Div, child : E) -> Div {
  self.children.push(child.into_any())
  self
}

///|
pub fn[E : IntoElement] Div::children(self : Div, children : Array[E]) -> Div {
  for child in children {
    self.children.push(child.into_any())
  }
  self
}

///|
/// 需要登记命中区域：有鼠标处理、状态样式、光标、焦点或滚动。
fn Div::needs_hitbox(self : Div) -> Bool {
  let ia = self.ia()
  self.scroll is Some(_) ||
  ia.focus is Some(_) ||
  ia.cursor is Some(_) ||
  ia.occlude ||
  ia.hover is Some(_) ||
  ia.active is Some(_) ||
  ia.window_drag ||
  ia.touch is Some(_) ||
  ia.multi is Some(_) ||
  !ia.mouse_down.is_empty() ||
  !ia.mouse_up.is_empty() ||
  !ia.mouse_move.is_empty() ||
  !ia.hover_listeners.is_empty() ||
  !ia.scroll_wheel.is_empty() ||
  !ia.click.is_empty() ||
  !ia.mouse_down_out.is_empty() ||
  ia.dnd is Some(_) ||
  ia.group is Some(_)
}

///|
/// 需要键盘分发树节点：有焦点、按键上下文或键盘处理。
fn Div::needs_dispatch_node(self : Div) -> Bool {
  let ia = self.ia()
  ia.focus is Some(_) ||
  ia.key_context is Some(_) ||
  !ia.key_down.is_empty() ||
  ia.keys is Some(_) ||
  !ia.actions.is_empty() ||
  !ia.capture_actions.is_empty()
}

///|
/// 裁剪子元素的区域：边框以内，圆角按边框宽度收缩（与边框内沿一致）。
/// 不裁剪时为 `None`。
fn Div::clip_mask(self : Div, bounds : @scene.Bounds) -> @scene.ContentMask? {
  let style = self.style
  if style.overflow_x is Visible && style.overflow_y is Visible {
    return None
  }
  let b = style.border_widths
  let r = style.corner_radii
  Some(
    @scene.ContentMask::new(
      @scene.Bounds::new(
        bounds.x + b.left,
        bounds.y + b.top,
        bounds.width - b.left - b.right,
        bounds.height - b.top - b.bottom,
      ),
      corner_shape=style.corner_shape,
      corner_radii={
        top_left: (r.top_left - b.top.max(b.left)).max(0.0),
        top_right: (r.top_right - b.top.max(b.right)).max(0.0),
        bottom_right: (r.bottom_right - b.bottom.max(b.right)).max(0.0),
        bottom_left: (r.bottom_left - b.bottom.max(b.left)).max(0.0),
      },
    ),
  )
}

///|
/// 点击、拖动的按下和松开可能分属两帧，需要跨帧稳定的编号把它们对上。
fn Div::check_id(self : Div) -> Unit {
  guard self.interactivity is Some(ia) else { return }
  if (!ia.click.is_empty() || ia.dnd is Some({ source: Some(_), .. })) &&
    ia.id is None {
    abort("on_click、on_drag 需要先用 id() 给元素一个编号")
  }
}

///|
pub impl Element for Div with fn request_layout(self, window) {
  self.check_id()
  let id = match self.interactivity {
    Some(ia) => ia.id
    None => None
  }
  // 叶子元素共用一个空数组；窗口拿到后不再改它
  let ids : Array[LayoutId] = if self.children.is_empty() {
    no_layout_children
  } else {
    Array(capacity=self.children.length())
  }
  // 子元素在布局阶段也要拿到完整的编号路径（动画按它记住状态）
  if id is Some(path_id) {
    window.element_ids.push(path_id)
  }
  if self.locale is Some(locale) {
    window.locale_stack.push(locale)
  }
  if text_refinement_is_empty(self.style.text) {
    self.request_children(ids, window)
  } else {
    window.with_text_style(self.style.text, () => {
      self.request_children(ids, window)
    })
  }
  if self.locale is Some(_) {
    window.locale_stack.pop() |> ignore
  }
  if id is Some(_) {
    window.element_ids.pop() |> ignore
  }
  self.layout_id = window.request_keyed_layout(
    self.style,
    ids,
    window.layout_key(id),
  )
  self.layout_id
}

///|
fn Div::request_children(
  self : Div,
  ids : Array[LayoutId],
  window : Window,
) -> Unit {
  // 子元素在布局阶段看得到父元素的边框宽度，见 `Window::parent_borders`
  window.parent_borders.push(self.style.border_widths)
  let children = self.children
  for i = 0; i < children.length(); i = i + 1 {
    ids.push(children[i].request_layout(window))
  }
  window.parent_borders.pop() |> ignore
}

///|
/// 滚动内容范围：横向是最右的子元素右边加上右侧内边距和边框，纵向是最低的子元素
/// 底边加上底部内边距和边框（布局位置相对本元素左上角）。只更新能滚动的轴
/// （`overflow_x` / `overflow_y` 是 `Scroll`），另一个轴的范围和偏移保持为 0。
/// 顺带更新滚动范围，返回本帧的滚动偏移 `(横向, 纵向)`。
fn Div::update_scroll(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> (Float, Float) {
  guard self.scroll is Some(scroll) else { return (0.0, 0.0) }
  let style = self.style
  let mut content_right : Float = 0.0
  let mut content_bottom : Float = 0.0
  match self.lazy_children {
    Some(lazy_children) => content_bottom = lazy_children.bottom
    None =>
      for child in self.children {
        let layout = window.layout(child.layout_id)
        content_right = content_right.max(layout.x + layout.width)
        content_bottom = content_bottom.max(layout.y + layout.height)
      }
  }
  scroll.max_offset_x = if style.overflow_x is Scroll {
    let content_width = content_right +
      style.padding.right +
      style.border_widths.right
    (content_width - bounds.width).max(0.0)
  } else {
    0.0
  }
  scroll.max_offset = if style.overflow_y is Scroll {
    let content_height = content_bottom +
      style.padding.bottom +
      style.border_widths.bottom
    (content_height - bounds.height).max(0.0)
  } else {
    0.0
  }
  scroll.apply_restoring(window.app.now())
  scroll.offset_x = scroll.offset_x.min(scroll.max_offset_x)
  scroll.offset = scroll.offset.min(scroll.max_offset)
  (scroll.offset_x, scroll.offset)
}

///|
pub impl Element for Div with fn prepaint(self, bounds, window) {
  guard window.inspecting else { return self.prepaint_element(bounds, window) }
  let id = match self.interactivity {
    Some(ia) => ia.id
    None => None
  }
  let index = window.inspect_record(Div, bounds, id?, enter=true)
  self.prepaint_element(bounds, window)
  let record = window.inspect_records[index]
  record.background = match self.style.background {
    Some(Solid(color)) => Some(color)
    _ => None
  }
  record.scrollable = self.scroll is Some(_)
  if self.interactivity is Some(ia) {
    record.hitbox = match ia.hitbox {
      Some(HitboxId(id)) => Some(id)
      None => None
    }
    record.focus = match ia.focus {
      Some(handle) => Some(handle.id)
      None => None
    }
    record.clickable = !ia.click.is_empty() ||
      !ia.mouse_down.is_empty() ||
      !ia.mouse_up.is_empty() ||
      ia.dnd is Some({ source: Some(_), .. })
  }
  window.inspect_exit(index)
}

///|
fn Div::prepaint_element(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  guard self.interactivity is Some(ia) else {
    return self.prepaint_transformed(bounds, window)
  }
  if ia.id is Some(path_id) {
    window.element_ids.push(path_id)
  }
  // 要有焦点句柄又没有 `track_focus`：有编号的元素按编号跨帧保存一个（与 GPUI
  // 把句柄放在元素状态里相同），没有编号的没处存，不可获得焦点
  if ia.focus is None && ia.focusable && ia.id is Some(_) {
    let handle = window.use_focus_handle("focus")
    handle.tab_stop = ia.tab_stop
    handle.tab_index = ia.tab_index.unwrap_or(0)
    ia.focus = Some(handle)
  }
  // 绘制阶段没有编号路径，先把键算好
  if ia.transition is Some(transition) {
    transition.key = if ia.id is Some(_) {
      window.global_element_id() + "#style"
    } else {
      window.state_key(transition.loc.to_string(), "style")
    }
  }
  self.prepaint_transformed(bounds, window)
  if ia.id is Some(_) {
    window.element_ids.pop() |> ignore
  }
}

///|
/// 以下几层只在元素真的有变换、不透明度、裁剪、文字样式覆盖时才套上，普通元素
/// 一路直接调用，不为闭包分配。
fn Div::prepaint_transformed(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  let transform = self.style.transform
  if transform.is_identity() {
    self.prepaint_hitbox(bounds, window)
  } else {
    with_element_transform(window, transform, bounds, () => {
      self.prepaint_hitbox(bounds, window)
    })
  }
}

///|
/// 先于子元素登记命中区域：子元素的命中区域在上层。没有交互设置也不能滚动的元素
/// 不登记，滚动偏移为 0。全局元素编号只有登记命中区域的元素用得到（按下状态、
/// 组、点击、拖放）。
fn Div::prepaint_hitbox(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  if self.interactivity is None && self.scroll is None {
    return self.prepaint_opacity(bounds, 0.0, 0.0, false, window)
  }
  let ia = self.ia()
  if self.needs_hitbox() {
    ia.global_id = window.global_element_id()
    ia.hitbox = Some(
      window.insert_hitbox(bounds, occlude=ia.occlude, cursor?=ia.cursor),
    )
  } else {
    ia.hitbox = None
  }
  let start = window.hitboxes.length() - 1
  if !window.inert && ia.hitbox is Some(_) {
    let hitbox = window.hitboxes[start]
    if ia.focus is Some(focus) {
      hitbox.focus = focus.id
    }
    hitbox.window_drag = ia.window_drag
    // 只有按下处理的可能是拦截事件的容器（对话框的卡片、遮罩），指定了指针形状的才算能点
    hitbox.clickable = !ia.click.is_empty() ||
      ia.touch is Some(_) ||
      (
        !ia.mouse_down.is_empty() &&
        ia.cursor is Some(cursor) &&
        !(cursor is (Arrow | Text))
      )
  }
  let (offset_x, offset_y) = if self.scroll is None {
    (0.0F, 0.0F)
  } else {
    self.update_scroll(bounds, window)
  }
  let a11y = if window.a11y_on {
    self.a11y_enter(ia, bounds, window)
  } else {
    0
  }
  let first_deferred = window.deferred_draws.length()
  self.prepaint_opacity(bounds, offset_x, offset_y, a11y == 1, window)
  if !ia.mouse_down_out.is_empty() {
    ia.deferred = (first_deferred, window.deferred_draws.length())
  }
  if a11y != 0 {
    window.a11y_leave(a11y)
  }
  if !window.inert && ia.touch is Some((horizontal, listener)) {
    window.hitboxes[start].touch = Some({
      id: ia.global_id,
      horizontal,
      listener,
      children: window.hitboxes.length() - start - 1,
    })
  }
  if !window.inert && ia.multi is Some(handlers) {
    window.hitboxes[start].multi = Some({
      id: ia.global_id,
      handlers,
      children: window.hitboxes.length() - start - 1,
    })
  }
}

///|
/// 预绘制阶段也乘上不透明度：缓存视图在这时就要知道绘制时的不透明度。`listed` 是
/// 本元素登记了语义条目。
fn Div::prepaint_opacity(
  self : Div,
  bounds : @scene.Bounds,
  offset_x : Float,
  offset_y : Float,
  listed : Bool,
  window : Window,
) -> Unit {
  // 组内图元保持原色，只有透明度为零时会整组剔除，缓存要与绘制阶段一致。
  let opacity = if self.style.group_opacity <= 0.0 {
    0.0F
  } else {
    self.style.opacity
  }
  if opacity < 1.0 {
    window.with_opacity(opacity, () => {
      self.prepaint_clipped(bounds, offset_x, offset_y, listed, window)
    })
  } else {
    self.prepaint_clipped(bounds, offset_x, offset_y, listed, window)
  }
}

///|
fn Div::prepaint_clipped(
  self : Div,
  bounds : @scene.Bounds,
  offset_x : Float,
  offset_y : Float,
  listed : Bool,
  window : Window,
) -> Unit {
  match self.clip_mask(bounds) {
    None => self.prepaint_content(bounds, offset_x, offset_y, window)
    Some(mask) => {
      let outer = if window.a11y_on {
        window.a11y_clip(mask.bounds, listed)
      } else {
        None
      }
      window.with_mask(mask, () => {
        self.prepaint_content(bounds, offset_x, offset_y, window)
      })
      if window.a11y_on {
        window.a11y.clip = outer
      }
    }
  }
}

///|
fn Div::prepaint_content(
  self : Div,
  bounds : @scene.Bounds,
  offset_x : Float,
  offset_y : Float,
  window : Window,
) -> Unit {
  // 子元素预绘制时看得到本元素的边框盒，见 `Window::parent_bounds`
  window.parent_bounds.push(bounds)
  if self.locale is Some(locale) {
    window.locale_stack.push(locale)
  }
  if text_refinement_is_empty(self.style.text) {
    self.prepaint_children(bounds, offset_x, offset_y, window)
  } else {
    window.with_text_style(self.style.text, () => {
      self.prepaint_children(bounds, offset_x, offset_y, window)
    })
  }
  if self.locale is Some(_) {
    window.locale_stack.pop() |> ignore
  }
  window.parent_bounds.pop() |> ignore
}

///|
fn Div::prepaint_children(
  self : Div,
  bounds : @scene.Bounds,
  offset_x : Float,
  offset_y : Float,
  window : Window,
) -> Unit {
  match self.lazy_children {
    Some(lazy_children) =>
      self.children.append(
        (lazy_children.prepaint)(bounds, offset_x, offset_y, window),
      )
    None => {
      let children = self.children
      let x = bounds.x - offset_x
      let y = bounds.y - offset_y
      for i = 0; i < children.length(); i = i + 1 {
        children[i].prepaint_at(x, y, window)
      }
    }
  }
}

///|
/// 元素没有文字样式覆盖。带覆盖的元素在它的子元素预绘制、绘制期间把覆盖后的样式
/// 压进栈，和布局阶段一样，所以 `Window::text_style` 在每个阶段都是继承到的样式
/// （GPUI 的文字样式栈）；推迟绘制的元素把它记下来，推迟预绘制、绘制时还原。没有
/// 覆盖的元素不动栈。
fn text_refinement_is_empty(refinement : TextRefinement) -> Bool {
  refinement.color is None &&
  refinement.font_size is None &&
  refinement.line_height is None &&
  refinement.letter_spacing is None &&
  refinement.weight is None &&
  refinement.family is None &&
  refinement.italic is None &&
  refinement.underline is None &&
  refinement.strikethrough is None &&
  refinement.nowrap is None &&
  refinement.ellipsis is None &&
  refinement.ellipsis_at is None &&
  refinement.max_lines is None &&
  refinement.fill is None &&
  refinement.align is None &&
  refinement.max_scale is None
}

///|
/// 以 `bounds` 的中心为原点套上元素的变换。
fn with_element_transform(
  window : Window,
  transform : @scene.Transform,
  bounds : @scene.Bounds,
  f : () -> Unit,
) -> Unit {
  if transform.is_identity() {
    return f()
  }
  let cx = bounds.x + bounds.width / 2.0
  let cy = bounds.y + bounds.height / 2.0
  window.with_transform(
    @scene.Transform::translate(-cx, -cy)
    .then(transform)
    .then(@scene.Transform::translate(cx, cy)),
    f,
  )
}

///|
/// 这一帧外观的覆盖值：背景、边框色、继承的文字颜色。
priv struct Refined {
  mut background : @scene.Background?
  mut border_color : @scene.Rgba
  mut text_color : @scene.Rgba?
}

///|
fn Refined::apply(
  self : Refined,
  refinement : StyleRefinement?,
  apply : Bool,
) -> Unit {
  if refinement is Some(r) && apply {
    if r.background is Some(bg) {
      self.background = Some(bg)
    }
    if r.border_color is Some(color) {
      self.border_color = color
    }
    if r.text_color is Some(color) {
      self.text_color = Some(color)
    }
  }
}

///|
pub impl Element for Div with fn paint(self, bounds, window) {
  let style = self.style
  if style.display is None {
    return
  }
  let transform = style.transform
  if transform.is_identity() {
    self.paint_opacity(bounds, window)
  } else {
    with_element_transform(window, transform, bounds, () => {
      self.paint_opacity(bounds, window)
    })
  }
}

///|
fn Div::paint_opacity(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  let group = self.style.group_opacity
  if group < 1.0 {
    window.with_group_opacity(group, () => self.paint_primitives(bounds, window))
  } else {
    self.paint_primitives(bounds, window)
  }
}

///|
fn Div::paint_primitives(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  let opacity = self.style.opacity
  if opacity < 1.0 {
    window.with_opacity(opacity, () => self.paint_body(bounds, window))
  } else {
    self.paint_body(bounds, window)
  }
}

///|
fn Div::paint_body(self : Div, bounds : @scene.Bounds, window : Window) -> Unit {
  if self.interactivity is None && self.scroll is None {
    self.paint_plain(bounds, window)
  } else {
    self.paint_contents(bounds, window)
  }
}

///|
/// 没有交互设置、不能滚动的元素的 `paint_contents`：没有状态样式、命中区域、
/// 键盘分发节点、焦点和滚动条，只剩阴影、背景、边框和子元素。
fn Div::paint_plain(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  let style = self.style
  style.paint_surface(window, bounds, style.background, style.border_color)
  // 本元素自己设了颜色时，压进绘制阶段的颜色栈：里面继承颜色的文字和图标按栈顶画
  let text_color = style.text.color
  if text_color is Some(color) {
    window.paint_text_colors.push(color)
  }
  self.paint_children(self.clip_mask(bounds), window)
  if text_color is Some(_) {
    window.paint_text_colors.pop() |> ignore
  }
}

///|
/// 交互样式和普通样式采用同一绘制顺序。背景取样先于本层的填充、边框和子元素。
fn Style::paint_surface(
  self : Style,
  window : Window,
  bounds : @scene.Bounds,
  background : @scene.Background?,
  border_color : @scene.Rgba,
) -> Unit {
  for shadow in self.box_shadows {
    window.paint_shadow(
      bounds,
      self.corner_radii,
      shadow,
      corner_shape=self.corner_shape,
    )
  }
  if self.backdrop_blur > 0.0 ||
    self.backdrop_color_matrix is Some(_) ||
    self.liquid_glass is Some(_) {
    window.paint_backdrop_blur(
      bounds,
      self.backdrop_blur,
      corner_radii=self.corner_radii,
      corner_shape=self.corner_shape,
      color_matrix?=self.backdrop_color_matrix,
      glass?=self.liquid_glass,
    )
  }
  let widths = self.border_widths
  if background is Some(_) ||
    widths.top > 0.0 ||
    widths.right > 0.0 ||
    widths.bottom > 0.0 ||
    widths.left > 0.0 {
    window.paint_quad(
      bounds,
      background=background.unwrap_or(Solid(@scene.transparent)),
      border_color~,
      border_widths=widths,
      corner_radii=self.corner_radii,
      corner_shape=self.corner_shape,
    )
  }
}

///|
/// 在裁剪（没有时为 `None`）和文字样式覆盖里画子元素。
fn Div::paint_children(
  self : Div,
  clip : @scene.ContentMask?,
  window : Window,
) -> Unit {
  match clip {
    None => self.paint_children_styled(window)
    Some(mask) =>
      window.with_mask(mask, () => self.paint_children_styled(window))
  }
}

///|
fn Div::paint_children_styled(self : Div, window : Window) -> Unit {
  if self.locale is Some(locale) {
    window.locale_stack.push(locale)
  }
  if text_refinement_is_empty(self.style.text) {
    self.paint_child_loop(window)
  } else {
    window.with_text_style(self.style.text, () => self.paint_child_loop(window))
  }
  if self.locale is Some(_) {
    window.locale_stack.pop() |> ignore
  }
}

///|
fn Div::paint_child_loop(self : Div, window : Window) -> Unit {
  let children = self.children
  for i = 0; i < children.length(); i = i + 1 {
    children[i].paint(window)
  }
}

///|
/// `paint` 的主体：阴影、背景、边框、子元素和滚动条。
fn Div::paint_contents(
  self : Div,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  let style = self.style
  let ia = self.ia()
  // 拖动期间悬停样式和 `on_hover` 都不生效（与 GPUI 相同）
  let dragging = window.app.has_active_drag()
  let hovered = match ia.hitbox {
    Some(hitbox) => window.is_hovered(hitbox)
    None => false
  }
  let focused = match ia.focus {
    Some(handle) => handle.is_focused(window)
    None => false
  }
  let pressed = hovered && window.is_activated(ia.global_id)
  // 状态样式按 焦点 < 组悬停 < 悬停 < 组拖过 < 拖过 < 组按下 < 按下 的顺序叠加；
  // 拖动期间鼠标不算在悬停，悬停样式让给 `drag_over`
  let refined : Refined = {
    background: style.background,
    border_color: style.border_color,
    text_color: None,
  }
  refined.apply(ia.focus_style, focused)
  if ia.group_hover is Some((group, refinement)) {
    refined.apply(Some(refinement), window.is_group_hovered(group) && !dragging)
  }
  refined.apply(ia.hover, hovered && !dragging)
  if dragging && ia.dnd is Some(dnd) {
    dnd.apply_drag_over(refined, hovered, window)
  }
  if ia.group_active is Some((group, refinement)) {
    refined.apply(Some(refinement), window.is_group_active(group))
  }
  refined.apply(ia.active, pressed)
  if ia.transition is Some(transition) {
    transition.apply(refined, style.text.color, window)
  }
  style.paint_surface(window, bounds, refined.background, refined.border_color)
  if !window.inert && ia.hitbox is Some(hitbox) {
    self.register_mouse_listeners(hitbox, bounds, window)
  }
  let has_node = !window.inert && self.needs_dispatch_node()
  if has_node {
    window.push_dispatch_node(
      ia.focus,
      ia.key_context,
      ia.key_down,
      ia.actions,
      ia.capture_actions,
      ia.focus_listeners,
      keys?=ia.keys,
      trap?=ia.focus_trap,
    )
  }
  // Tab 顺序：Tab 组把里面的元素收成一组，组按自己的 `tab_index` 排进外层。容器
  // 自己的句柄登记在组里面：聚焦容器再按 Tab 才会进到这个组的第一站，而不是跳到
  // 整个窗口的第一站。不是停靠点的句柄也登记，Tab 从它所在的位置往后找
  let tab_group = if !window.inert && ia.tab_group {
    ia.tab_index
  } else {
    None
  }
  if tab_group is Some(index) {
    window.tab_stops.begin_group(index)
  }
  if !window.inert && ia.focus is Some(handle) {
    window.tab_stops.insert(handle.id, handle.tab_index, handle.tab_stop)
  }
  let clip = self.clip_mask(bounds)
  // 状态样式改了文字颜色时，或者本元素自己设了颜色时，压进绘制阶段的颜色栈：
  // 里面继承颜色的文字和图标按栈顶画
  let text_color = match refined.text_color {
    Some(color) => Some(color)
    None => style.text.color
  }
  if text_color is Some(color) {
    window.paint_text_colors.push(color)
  }
  if ia.group is Some(name) && ia.hitbox is Some(hitbox) {
    window.push_group(name, hitbox, ia.global_id)
  }
  if self.scroll is Some(handle) {
    window.scroll_frames.push({
      handle,
      view: window.transform.map_bounds(bounds),
    })
  }
  self.paint_children(clip, window)
  if self.scroll is Some(_) {
    window.scroll_frames.pop() |> ignore
  }
  if tab_group is Some(_) {
    window.tab_stops.end_group()
  }
  if ia.group is Some(name) && ia.hitbox is Some(_) {
    window.pop_group(name)
  }
  if self.scroll is Some(scroll) &&
    !self.scrollbars_hidden &&
    clip is Some(clip) &&
    ia.hitbox is Some(hitbox) {
    paint_scrollbars(scroll, clip.bounds, bounds, hitbox, window)
  }
  if text_color is Some(_) {
    window.paint_text_colors.pop() |> ignore
  }
  if has_node {
    window.pop_dispatch_node()
  }
}

///|
/// 鼠标处理都在冒泡阶段、鼠标位于本元素命中区域时触发。
fn Div::register_mouse_listeners(
  self : Div,
  hitbox : HitboxId,
  bounds : @scene.Bounds,
  window : Window,
) -> Unit {
  let ia = self.ia()
  // 按下和滚动的状态变了时，只让本元素所在的视图重画
  let view = window.painting_view
  // 可获得焦点的元素在按下时获得焦点，除非有人阻止了默认动作（`Window::
  // prevent_default`）。它最先登记，冒泡时（后登记的先收到）排在本元素自己的
  // `on_mouse_down` 之后，所以元素可以在自己的按下回调里阻止自己获得焦点；获得焦点后
  // 阻止默认动作，外层也可获得焦点的元素就不再抢
  if ia.focus is Some(handle) {
    window.on_mouse_event((event, phase, window, _) => {
      if phase is Bubble &&
        event is Down(_) &&
        !window.default_prevented() &&
        window.is_hovered(hitbox) {
        handle.focus(window)
        window.prevent_default()
      }
    })
  }
  for entry in ia.mouse_down {
    let (button, handler) = entry
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Bubble &&
        event is Down(e) &&
        e.button == button &&
        window.is_hovered(hitbox) {
        handler(e, window, app)
      }
    })
  }
  for entry in ia.mouse_up {
    let (button, handler) = entry
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Bubble &&
        event is Up(e) &&
        e.button == button &&
        window.is_hovered(hitbox) {
        handler(e, window, app)
      }
    })
  }
  for handler in ia.mouse_move {
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Bubble && event is Move(e) && window.is_hovered(hitbox) {
        handler(e, window, app)
      }
    })
  }
  for handler in ia.hover_listeners {
    // 以本帧绘制时的悬停状态为起点，之后每次移动比较一次，变了才调用。鼠标直接离开窗口
    // 时没有最后一次移动，`mouse_exited` 同步调用同一个检查（见 `Window::on_hover_check`）
    let was_hovered = Ref(
      !window.app.has_active_drag() && window.is_hovered(hitbox),
    )
    let check = (window : Window, app : App) => {
      let hovered = !app.has_active_drag() && window.is_hovered(hitbox)
      if hovered != was_hovered.val {
        was_hovered.val = hovered
        handler(hovered, window, app)
      }
    }
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Bubble && event is Move(_) {
        check(window, app)
      }
    })
    window.on_hover_check(check)
  }
  for handler in ia.scroll_wheel {
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Bubble && event is ScrollWheel(e) && window.is_hovered(hitbox) {
        handler(e, window, app)
      }
    })
  }
  // 点到外面：捕获阶段，鼠标不在本元素上，也不在里面打开的弹层上
  let (first_deferred, end_deferred) = ia.deferred
  for handler in ia.mouse_down_out {
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Capture &&
        event is Down(e) &&
        !window.is_hovered(hitbox) &&
        !window.hovers_opened_layer(first_deferred, end_deferred) {
        handler(e, window, app)
      }
    })
  }
  if ia.dnd is Some(dnd) {
    dnd.register(hitbox, bounds, ia.cursor, ia.global_id, window)
  }
  // 点击：按下时记住本元素，松开时还在本元素上才算一次点击
  if !ia.click.is_empty() {
    let global_id = ia.global_id
    let handlers = ia.click
    window.on_mouse_event((event, phase, window, app) => {
      guard phase is Bubble && window.is_hovered(hitbox) else { return }
      match event {
        Down(e) if e.button is Left => {
          // 点击按本元素按下算；按下样式在默认动作被阻止时不生效
          window.press(global_id, view)
          if !window.default_prevented() {
            window.show_active(global_id, view)
          }
        }
        Up(e) if e.button is Left && window.is_pressed(global_id) =>
          for handler in handlers {
            handler(
              { position: e.position, modifiers: e.modifiers, },
              window,
              app,
            )
          }
        _ => ()
      }
    })
  } else if ia.active is Some(_) || ia.group is Some(_) {
    let global_id = ia.global_id
    window.on_mouse_event((event, phase, window, _) => {
      if phase is Bubble &&
        event is Down(e) &&
        e.button is Left &&
        !window.default_prevented() &&
        window.is_hovered(hitbox) {
        window.show_active(global_id, view)
      }
    })
  }
  // 滚轮：最内层还能滚动的容器消费事件。每个轴只响应滚轮自己的分量：横向滚动
  // 的容器看 `delta_x`，纵向滚动的看 `delta_y`；竖着的滚轮不会拨动只能横向
  // 滚动的容器，事件继续传给外层。只朝一个方向滚的容器还要这个方向占优才响应
  // （GPUI 的 `lock_scroll_axis`）：斜着的事件竖向分量大时，横向容器让开，
  // 外层的纵向容器照样滚，不会被横向的零头拦下
  if self.scroll is Some(scroll) {
    let scroll_x = self.style.overflow_x is Scroll
    let scroll_y = self.style.overflow_y is Scroll
    window.on_content_scroll(scroll, hitbox, Bubble, (e, _, window, _) => {
      let before_x = scroll.offset_x
      let before_y = scroll.offset
      let dx = e.delta_x.abs()
      let dy = e.delta_y.abs()
      if scroll_x && (scroll_y || dx >= dy) {
        scroll.offset_x = (before_x - e.delta_x)
          .max(0.0)
          .min(scroll.max_offset_x)
      }
      if scroll_y && (scroll_x || dy >= dx) {
        scroll.offset = (before_y - e.delta_y).max(0.0).min(scroll.max_offset)
      }
      if scroll.offset_x != before_x || scroll.offset != before_y {
        window.redraw_view(view)
        window.stop_propagation()
      }
    })
  }
}

///|
/// 滚动条滑块的宽度和到容器边缘的距离（逻辑像素）。滚动条叠在内容上方，
/// 不占布局空间（与 macOS 的覆盖式滚动条一致）。
let scrollbar_width : Float = 6.0

///|
let scrollbar_inset : Float = 3.0

///|
let scrollbar_min_thumb : Float = 24.0

///|
/// 滑块可以移动的竖条：裁剪区域右侧，上下各留出 `scrollbar_inset`。
fn scrollbar_track(clip : @scene.Bounds) -> @scene.Bounds? {
  let track = @scene.Bounds::new(
    clip.right() - scrollbar_inset - scrollbar_width,
    clip.y + scrollbar_inset,
    scrollbar_width,
    clip.height - scrollbar_inset * 2.0,
  )
  if track.height < scrollbar_min_thumb {
    None
  } else {
    Some(track)
  }
}

///|
/// 滑块位置：长度按可视高度占内容高度的比例，位置按滚动偏移；内容没有超出
/// 可视区域时为 `None`。
fn scrollbar_thumb(
  track : @scene.Bounds,
  visible_height : Float,
  scroll : ScrollHandle,
) -> @scene.Bounds? {
  guard scroll.max_offset > 0.0 else { return None }
  let ratio = visible_height / (visible_height + scroll.max_offset)
  let height = (track.height * ratio).max(scrollbar_min_thumb).min(track.height)
  let travel = track.height - height
  let y = track.y + travel * scroll.offset / scroll.max_offset
  Some(@scene.Bounds::new(track.x, y, track.width, height))
}

///|
/// 在滑块上按下开始拖动，移动时按滑块位移换算滚动偏移（鼠标移出容器也跟随），
/// 松开结束。按下滑块的事件在捕获阶段被消费，不会传给下面的内容。
fn register_scrollbar_drag(
  scroll : ScrollHandle,
  track : @scene.Bounds,
  thumb : @scene.Bounds,
  hitbox : HitboxId,
  window : Window,
) -> Unit {
  let view = window.painting_view
  window.on_mouse_event((event, phase, window, _) => {
    guard phase is Capture else { return }
    match event {
      Down(e) if e.button is Left &&
        window.is_hovered(hitbox) &&
        thumb.contains(e.position.x, e.position.y) => {
        scroll.drag = Some(e.position.y - thumb.y)
        window.redraw_view(view)
        window.stop_propagation()
      }
      Move(e) =>
        if scroll.drag is Some(grab) {
          let travel = track.height - thumb.height
          if travel > 0.0 {
            let top = (e.position.y - grab - track.y).max(0.0).min(travel)
            let offset = top / travel * scroll.max_offset
            if offset != scroll.offset {
              scroll.offset = offset
              window.redraw_view(view)
            }
          }
          window.stop_propagation()
        }
      Up(e) if e.button is Left && scroll.drag is Some(_) => {
        scroll.drag = None
        window.redraw_view(view)
        window.stop_propagation()
      }
      _ => ()
    }
  })
}

///|
/// 横向滑块可以移动的横条：裁剪区域底部，左右各留出 `scrollbar_inset`。
fn scrollbar_track_x(clip : @scene.Bounds) -> @scene.Bounds? {
  let track = @scene.Bounds::new(
    clip.x + scrollbar_inset,
    clip.y + clip.height - scrollbar_inset - scrollbar_width,
    clip.width - scrollbar_inset * 2.0,
    scrollbar_width,
  )
  if track.width < scrollbar_min_thumb {
    None
  } else {
    Some(track)
  }
}

///|
/// 横向滑块位置：长度按可视宽度占内容宽度的比例，位置按横向滚动偏移；内容没有
/// 超出可视区域时为 `None`。
fn scrollbar_thumb_x(
  track : @scene.Bounds,
  visible_width : Float,
  scroll : ScrollHandle,
) -> @scene.Bounds? {
  guard scroll.max_offset_x > 0.0 else { return None }
  let ratio = visible_width / (visible_width + scroll.max_offset_x)
  let width = (track.width * ratio).max(scrollbar_min_thumb).min(track.width)
  let travel = track.width - width
  let x = track.x + travel * scroll.offset_x / scroll.max_offset_x
  Some(@scene.Bounds::new(x, track.y, width, track.height))
}

///|
/// 横向滚动条的拖动，同 `register_scrollbar_drag`。
fn register_scrollbar_drag_x(
  scroll : ScrollHandle,
  track : @scene.Bounds,
  thumb : @scene.Bounds,
  hitbox : HitboxId,
  window : Window,
) -> Unit {
  let view = window.painting_view
  window.on_mouse_event((event, phase, window, _) => {
    guard phase is Capture else { return }
    match event {
      Down(e) if e.button is Left &&
        window.is_hovered(hitbox) &&
        thumb.contains(e.position.x, e.position.y) => {
        scroll.drag_x = Some(e.position.x - thumb.x)
        window.redraw_view(view)
        window.stop_propagation()
      }
      Move(e) =>
        if scroll.drag_x is Some(grab) {
          let travel = track.width - thumb.width
          if travel > 0.0 {
            let left = (e.position.x - grab - track.x).max(0.0).min(travel)
            let offset = left / travel * scroll.max_offset_x
            if offset != scroll.offset_x {
              scroll.offset_x = offset
              window.redraw_view(view)
            }
          }
          window.stop_propagation()
        }
      Up(e) if e.button is Left && scroll.drag_x is Some(_) => {
        scroll.drag_x = None
        window.redraw_view(view)
        window.stop_propagation()
      }
      _ => ()
    }
  })
}
