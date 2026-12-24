// 读屏发来的动作：按节点编号找到元素，经 `Window` 调用元素登记的回调。
//
// 动作不另开一条路：点击调用 `on_click` 登记的同一批处理（事件的位置是元素
// 可见部分的中心），聚焦调用焦点句柄的 `focus`，滚动改元素的 `ScrollHandle`，
// 其余动作（增减、设值、展开、关闭）调用 `a11y_on_action` 登记的处理。一律包在
// `App::update` 里，处理里改状态、`cx.notify()` 之后窗口照常重绘，和鼠标、键盘
// 触发的回调没有区别。

///|
/// 滚一“项”的距离（逻辑像素）。
let a11y_scroll_item : Float = 40.0

///|
/// 执行读屏发来的动作，返回有没有元素处理。节点不存在、读屏够不着（隐藏、被
/// 模态层盖住）、已禁用（聚焦除外）、元素没有对应的处理，或者窗口被模态子窗口挡住时返回
/// `false`。
pub fn Window::perform_accessibility(
  self : Window,
  request : ActionRequest,
) -> Bool {
  guard self.a11y.requested && !self.is_blocked() else { return false }
  guard self.a11y.last is Some(tree) else { return false }
  guard tree.lookup(request.target_node()) is Some(i) else { return false }
  guard !tree.hidden[i] && !tree.absorbed[i] else { return false }
  self.app.update(() => self.a11y_dispatch(tree, i, request))
}

///|
/// 执行节点 `id` 上的动作 `action`（`data` 是动作的参数）。
pub fn Window::perform_accessibility_action(
  self : Window,
  id : NodeId,
  action : AccessAction,
  data? : ActionData,
) -> Bool {
  let request = ActionRequest(action, @accesskit.TreeId::root(), id)
  if data is Some(data) {
    request.set_data(data)
  }
  self.perform_accessibility(request)
}

///|
/// 执行“关闭”：找到读屏够得着的、声明了 `Div::a11y_on_dismiss` 的最上层元素
/// （弹出菜单、提示、对话框）并调用它的处理。iOS 的 `accessibilityPerformEscape`、
/// macOS 的 AXCancel、Android 的 `ACTION_DISMISS` 在窗口层面没有目标节点时用它。
/// 没有可关闭的返回 `false`。
pub fn Window::dismiss_accessibility(self : Window) -> Bool {
  guard self.a11y.requested && !self.is_blocked() else { return false }
  guard self.a11y.last is Some(tree) else { return false }
  for k = tree.order.length() - 1; k >= 0; k = k - 1 {
    let i = tree.order[k]
    if !tree.hidden[i] &&
      tree.entries[i].props is Some({ dismissable: true, .. }) {
      let request = ActionRequest(
        CustomAction,
        @accesskit.TreeId::root(),
        tree.entries[i].id,
      )
      request.set_data(CustomAction(access_dismiss_action_id))
      return self.app.update(() => self.a11y_dispatch(tree, i, request))
    }
  }
  false
}

///|
fn Window::a11y_dispatch(
  self : Window,
  tree : A11yTree,
  i : Int32,
  request : ActionRequest,
) -> Bool {
  let e = tree.entries[i]
  let action = request.action()
  let disabled = e.props is Some({ disabled: true, .. })
  let mut handled = false
  // 框架自己接得住的动作
  match action {
    Focus =>
      if tree.focus_handle(i) is Some(handle) {
        handle.focus(self)
        handled = true
      }
    Blur =>
      if tree.focus_handle(i) is Some(handle) && self.focused == Some(handle.id) {
        self.blur()
        handled = true
      }
    Click =>
      if !disabled {
        let handlers = if e.has_click() {
          e.ia.map(ia => ia.click).unwrap_or(no_click)
        } else {
          match tree.adopted[i] {
            Some(ia) => ia.click
            None => no_click
          }
        }
        if !handlers.is_empty() {
          let event : ClickEvent = {
            position: {
              x: Float::from_double(e.click_x),
              y: Float::from_double(e.click_y),
            },
            modifiers: Modifiers::none(),
          }
          for handler in handlers.copy() {
            handler(event, self, self.app)
          }
          handled = true
        }
      }
    ScrollIntoView => handled = self.a11y_scroll_into_view(tree, i, 0.0, 0.0)
    ScrollToPoint =>
      if request.data() is Some(ScrollToPoint(point)) {
        handled = self.a11y_scroll_into_view(
          tree,
          i,
          e.rect.x0 - point.x,
          e.rect.y0 - point.y,
          to_point=true,
        )
      }
    ScrollUp | ScrollDown | ScrollLeft | ScrollRight =>
      handled = self.a11y_scroll_step(e, action, request.data())
    SetScrollOffset =>
      if request.data() is Some(SetScrollOffset(point)) && e.scroll is Some(h) {
        h.offset_x = Float::from_double(point.x).max(0.0).min(h.max_offset_x)
        h.offset = Float::from_double(point.y).max(0.0).min(h.max_offset)
        self.redraw_view(e.view)
        handled = true
      }
    _ => ()
  }
  // 元素用 `a11y_on_action` 登记的处理
  if !disabled && e.sem is Some(sem) {
    if action is CustomAction {
      if request.data() is Some(CustomAction(id)) {
        for entry in sem.custom.copy() {
          if entry.0 == id {
            (entry.1)(request, self, self.app)
            handled = true
          }
        }
      }
    } else {
      for entry in sem.actions.copy() {
        if entry.0 == action {
          (entry.1)(request, self, self.app)
          handled = true
        }
      }
    }
  }
  handled
}

///|
/// 按“项”或“页”滚动一步。
fn Window::a11y_scroll_step(
  self : Window,
  e : A11yEntry,
  action : AccessAction,
  data : ActionData?,
) -> Bool {
  guard e.scroll is Some(h) else { return false }
  let page = match data {
    Some(ScrollUnit(Page)) => true
    _ => false
  }
  let height = Float::from_double(e.rect.y1 - e.rect.y0)
  let width = Float::from_double(e.rect.x1 - e.rect.x0)
  let step_y = if page { height * 0.9 } else { a11y_scroll_item }
  let step_x = if page { width * 0.9 } else { a11y_scroll_item }
  let before_x = h.offset_x
  let before_y = h.offset
  match action {
    ScrollUp => h.offset = (h.offset - step_y).max(0.0).min(h.max_offset)
    ScrollDown => h.offset = (h.offset + step_y).max(0.0).min(h.max_offset)
    ScrollLeft =>
      h.offset_x = (h.offset_x - step_x).max(0.0).min(h.max_offset_x)
    _ => h.offset_x = (h.offset_x + step_x).max(0.0).min(h.max_offset_x)
  }
  if h.offset != before_y || h.offset_x != before_x {
    self.redraw_view(e.view)
    true
  } else {
    false
  }
}

///|
/// 把节点滚到可见：从内到外，让每个可滚动的祖先滚动到刚好露出它。`to_point` 时
/// `(dx, dy)` 是要挪动的距离（`ScrollToPoint`），否则按能露出的最小距离算。
/// 没有可滚动的祖先时没什么可做，视为已经可见。
fn Window::a11y_scroll_into_view(
  self : Window,
  tree : A11yTree,
  i : Int32,
  dx : Double,
  dy : Double,
  to_point~ : Bool = false,
) -> Bool {
  let mut bounds = a11y_bounds(tree.entries[i].rect)
  let mut p = tree.entries[i].parent
  while p >= 0 {
    let a = tree.entries[p]
    if a.scroll is Some(h) {
      let (x, y) = if to_point {
        h.shift(Float::from_double(dx), Float::from_double(dy))
      } else {
        h.reveal(bounds, a11y_bounds(a.rect))
      }
      if x != 0.0 || y != 0.0 {
        self.redraw_view(a.view)
        // 内层挪动后，节点相对外层的位置跟着变
        bounds = @scene.Bounds::new(
          bounds.x - x,
          bounds.y - y,
          bounds.width,
          bounds.height,
        )
      }
    }
    p = a.parent
  }
  true
}

///|
fn a11y_bounds(rect : Rect) -> @scene.Bounds {
  @scene.Bounds::new(
    Float::from_double(rect.x0),
    Float::from_double(rect.y0),
    Float::from_double(rect.x1 - rect.x0),
    Float::from_double(rect.y1 - rect.y0),
  )
}
