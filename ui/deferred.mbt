// 置顶绘制（与 GPUI 的 `deferred` 相同）：元素照常参与布局，但预绘制和绘制
// 推迟到整棵树之后，所以画在所有元素上面，命中区域也在最上层，并且不受祖先
// 的裁剪。下拉菜单、弹出框、提示都用它。
//
// 推迟的元素按优先级排序（`Deferred::with_priority`）：优先级小的先预绘制、先
// 绘制，所以在下面；同优先级按登记顺序。预绘制和绘制用同一个顺序，所以命中
// 区域的上下层、鼠标事件的冒泡顺序、Tab 顺序都和画出来的上下层一致。
//
// 推迟的元素继承原位置的文字样式（GPUI 的 `text_style_stack` 随推迟元素一起记下）：
// 预绘制时还原布局阶段继承到的样式栈顶，绘制时还原原位置已压进栈的文字颜色（祖先设的、
// 悬停等状态样式改的），所以文字颜色、字体、字号、字重、行高、对齐都和画在原位置时
// 一样，不用在推迟的内容上重设。

///|
/// 推迟预绘制和绘制的元素，`Deferred` 预绘制时登记。
priv struct DeferredDraw {
  child : AnyElement
  bounds : @scene.Bounds
  /// 所在的布局树：缓存视图里的元素属于缓存视图自己的布局树
  layout : LayoutState
  /// 原位置的元素编号路径
  element_ids : Array[String]
  /// 原位置所在的视图，见 `Window::current_view`
  view : Int32
  /// 原位置的变换：跟着祖先平移、缩放、旋转，但不受祖先的裁剪
  transform : @scene.Transform
  /// 原位置的父元素的边框盒：推迟预绘制时栈已经弹空，`Positioner` 的默认锚点
  /// 靠它
  parent : @scene.Bounds?
  /// 有效优先级：它自己的优先级，和外层推迟元素的优先级里较大的那个。里面的
  /// 推迟元素因此总是画在外层的上面
  priority : Int32
  /// 已经预绘制过
  mut processed : Bool
  /// 原位置继承到的文字样式（布局阶段的文字样式栈顶），推迟预绘制、绘制时压回
  /// 栈里，`Window::text_style` 和在原位置时一样（GPUI 的 `text_style_stack`）
  text : ResolvedText
  /// 原位置的语言覆盖（`Div::locale` 的栈顶，没有时为 `None`），推迟预绘制、绘制时
  /// 压回栈里，`Window::locale` 和在原位置时一样
  locale : @i18n.Locale?
  /// 原位置绘制时已压进栈的文字颜色（状态样式、祖先设的），见
  /// `Window::inherited_text_color`；`Deferred` 绘制时记下，推迟绘制时还原
  mut paint_colors : Array[@scene.Rgba]
  /// 原位置的键盘分发节点，推迟绘制的内容挂在它下面
  mut dispatch_parent : Int32
  /// 原位置的检查记录，推迟预绘制的内容挂在它下面，见 `inspect.mbt`
  inspect_parent : Int32
  /// 登记它时正在预绘制的推迟元素的下标，在主树里为 -1
  owner : Int32
  /// 登记它时正在预绘制的弹层窗口（`Window::popups` 里的下标），在窗口里为 -1。里面的内容
  /// 默认画在同一层
  popup : Int32
  /// 预绘制时登记的命中区域在 `Window::hitboxes` 里的范围，不含终点
  mut hitboxes : (Int32, Int32)
}

///|
/// 置顶绘制的元素，见 `deferred`。
struct Deferred {
  child : AnyElement
  /// 本帧登记在窗口里的下标
  mut index : Int32
  mut priority : Int32
}

///|
/// 让 `child` 画在其它元素上面：位置照常由布局决定（一般配合 `absolute()`
/// 相对父元素定位），但等整棵树画完后才预绘制和绘制，不受祖先的裁剪，命中
/// 区域也在最上层。推迟的元素里再有推迟的元素时，里面的画在更上面。
///
/// 弹出层要按锚点选边、翻侧、收进窗口时，把 `Positioner` 放进来：
/// `deferred(Positioner::side().child(content))`。
///
/// 默认优先级是 0，用 `Deferred::with_priority` 调整，见那里的说明。
///
/// 缓存视图里有推迟的元素时，这一帧的录制不沿用：弹出层打开期间，所在的缓存
/// 视图每帧重画。
pub fn[E : IntoElement] deferred(child : E) -> Deferred {
  { child: child.into_any(), index: -1, priority: 0, }
}

///|
/// 设置优先级（与 GPUI 的 `Deferred::with_priority` 相同）：数大的画在上面，
/// 默认是 0。同优先级按登记（树里的）顺序，后登记的在上面。例如对话框用较低
/// 的优先级，弹出框、菜单、提示用较高的，这样对话框外面的弹出层，和对话框里
/// 打开的弹出层，都画在对话框上面。
///
/// 优先级只排推迟的元素之间的上下层，且以整个子树为单位：推迟的元素里再有推迟
/// 的元素时，里面的优先级不会低于外层（取两者较大的），所以总在外层的上面；
/// 外层的优先级低时，整个子树仍在优先级更高的兄弟下面。
///
/// 预绘制和绘制用同一个顺序，所以命中区域、鼠标事件的冒泡、Tab 顺序都和画出
/// 来的上下层一致。
pub fn Deferred::with_priority(self : Deferred, priority : Int32) -> Deferred {
  self.priority = priority
  self
}

///|
pub impl IntoElement for Deferred with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub impl Element for Deferred with fn request_layout(self, window) {
  self.child.request_layout(window)
}

///|
pub impl Element for Deferred with fn prepaint(self, bounds, window) {
  if window.inert {
    self.index = -1
    return
  }
  self.index = window.deferred_draws.length()
  let priority = match window.deferred_floor {
    Some(floor) => self.priority.max(floor)
    None => self.priority
  }
  window.deferred_draws.push({
    child: self.child,
    bounds,
    layout: window.layout_state,
    element_ids: window.element_ids.copy(),
    view: window.painting_view,
    transform: window.transform,
    parent: window.parent_bounds.last(),
    text: window.text_style(),
    locale: window.locale_stack.last(),
    paint_colors: [],
    priority,
    processed: false,
    dispatch_parent: 0,
    inspect_parent: window.inspect_parent,
    owner: window.deferred_current,
    popup: window.popups.current,
    hitboxes: (0, 0),
  })
}

///|
pub impl Element for Deferred with fn paint(self, _bounds, window) {
  if self.index >= 0 {
    let draw = window.deferred_draws[self.index]
    draw.dispatch_parent = window.dispatch_current
    // 绘制阶段已经压进栈的文字颜色（状态样式、祖先自己设的）：推迟绘制时还原
    draw.paint_colors = window.paint_text_colors.copy()
  }
}

///|
fn Window::enter_element_path(self : Window, ids : Array[String]) -> Unit {
  self.element_ids.clear()
  for id in ids {
    self.element_ids.push(id)
  }
}

///|
/// 还没预绘制的推迟元素里，优先级最小、登记最早的那个；都处理完了返回 -1。
fn Window::next_deferred(self : Window) -> Int32 {
  let mut next = -1
  for i, draw in self.deferred_draws {
    if !draw.processed &&
      (next < 0 || draw.priority < self.deferred_draws[next].priority) {
      next = i
    }
  }
  next
}

///|
/// 整棵树预绘制完后，按优先级预绘制推迟的元素，同优先级按登记顺序，处理的
/// 顺序记在 `deferred_order` 里，绘制照着它来。它们里面再推迟的元素在预绘制
/// 时才登记，有效优先级不低于外层，所以总排在外层后面，处理的顺序恒按
/// （优先级，登记顺序）递增。
fn Window::prepaint_deferred(self : Window) -> Unit {
  let layout = self.layout_state
  self.deferred_order.clear()
  while true {
    let i = self.next_deferred()
    if i < 0 {
      break
    }
    let draw = self.deferred_draws[i]
    draw.processed = true
    self.deferred_order.push(i)
    self.layout_state = draw.layout
    self.enter_element_path(draw.element_ids)
    self.painting_view = draw.view
    self.deferred_floor = Some(draw.priority)
    self.deferred_current = i
    let first_hitbox = self.hitboxes.length()
    self.inspect_parent = draw.inspect_parent
    // 原位置的父元素：树已经预绘制完，栈是空的，换成登记时记下的
    self.parent_bounds.clear()
    if draw.parent is Some(parent) {
      self.parent_bounds.push(parent)
    }
    draw.child.bounds = draw.bounds
    // 原位置继承到的文字样式：预绘制时 `Window::text_style` 和在原位置时一样
    self.text_styles.push(draw.text)
    if draw.locale is Some(locale) {
      self.locale_stack.push(locale)
    }
    self.in_popup(draw.popup, () => {
      self.with_absolute_transform(draw.transform, () => {
        draw.child.element.prepaint(draw.bounds, self)
      })
    })
    draw.hitboxes = (first_hitbox, self.hitboxes.length())
    self.text_styles.pop() |> ignore
    if draw.locale is Some(_) {
      self.locale_stack.pop() |> ignore
    }
  }
  self.parent_bounds.clear()
  self.inspect_parent = -1
  self.deferred_floor = None
  self.deferred_current = -1
  self.element_ids.clear()
  self.painting_view = -1
  self.layout_state = layout
}

///|
/// 鼠标停在从某个元素里打开的弹层上：最上层的命中区域在下标从 `first` 到 `end`（不含）的
/// 推迟元素里，包括它们里面再推迟的元素。框架画的选择手柄和编辑菜单属于正在编辑的文字，
/// 对哪个元素都不算外面。
fn Window::hovers_opened_layer(
  self : Window,
  first : Int32,
  end : Int32,
) -> Bool {
  let (first_selection, end_selection) = self.touch_sel.hitboxes
  guard (first < end || first_selection < end_selection) &&
    self.hovered.get(0) is Some(top) else {
    return false
  }
  guard self.hitboxes.search_by(hitbox => hitbox.id == top) is Some(index) else {
    return false
  }
  if index >= first_selection && index < end_selection {
    return true
  }
  let mut layer = self.deferred_draws
    .search_by(draw => index >= draw.hitboxes.0 && index < draw.hitboxes.1)
    .unwrap_or(-1)
  while layer >= 0 {
    if layer >= first && layer < end {
      return true
    }
    layer = self.deferred_draws[layer].owner
  }
  false
}

///|
/// 整棵树绘制完后，按预绘制的顺序绘制推迟的元素。
fn Window::paint_deferred(self : Window) -> Unit {
  for i in self.deferred_order {
    let draw = self.deferred_draws[i]
    self.enter_element_path(draw.element_ids)
    self.painting_view = draw.view
    self.dispatch_current = draw.dispatch_parent
    // 还原原位置的文字样式和绘制阶段的文字颜色栈：推迟绘制的内容继承祖先的
    // 文字颜色（包括悬停等状态样式改的），和画在原位置时一样
    self.text_styles.push(draw.text)
    if draw.locale is Some(locale) {
      self.locale_stack.push(locale)
    }
    self.paint_text_colors.clear()
    for color in draw.paint_colors {
      self.paint_text_colors.push(color)
    }
    self.paint_in_popup(draw.popup, () => {
      self.with_absolute_transform(draw.transform, () => draw.child.paint(self))
    })
    self.paint_text_colors.clear()
    self.text_styles.pop() |> ignore
    if draw.locale is Some(_) {
      self.locale_stack.pop() |> ignore
    }
  }
  self.element_ids.clear()
  self.painting_view = -1
  self.dispatch_current = 0
}
