// Div 的交互链式方法：事件处理、状态样式、焦点和按键。
// 事件处理函数的类型是 `(事件, Window, App) -> Unit`；在视图里通常用
// `cx.listener(...)` 生成，事件到来时在视图实体的更新中执行。

///|
/// 元素编号：同一父元素下应唯一，用于跨帧识别元素（点击需要）。
pub fn Div::id(self : Div, id : String) -> Div {
  self.ia().id = Some(id)
  self
}

///|
pub fn Div::on_mouse_down(
  self : Div,
  button : MouseButton,
  handler : (MouseDownEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.mouse_down = list_with(ia.mouse_down, (button, handler))
  self
}

///|
pub fn Div::on_mouse_up(
  self : Div,
  button : MouseButton,
  handler : (MouseUpEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.mouse_up = list_with(ia.mouse_up, (button, handler))
  self
}

///|
pub fn Div::on_mouse_move(
  self : Div,
  handler : (MouseMoveEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.mouse_move = list_with(ia.mouse_move, handler)
  self
}

///|
/// 鼠标进入（参数为真）、离开（为假）元素时调用，与 GPUI 的 `on_hover` 相同。
/// 只在鼠标移动时判断：元素自己挪到鼠标下面或挪走时，要等下一次移动才调用。
pub fn Div::on_hover(self : Div, handler : (Bool, Window, App) -> Unit) -> Div {
  let ia = self.ia()
  ia.hover_listeners = list_with(ia.hover_listeners, handler)
  self
}

///|
pub fn Div::on_scroll_wheel(
  self : Div,
  handler : (ScrollWheelEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.scroll_wheel = list_with(ia.scroll_wheel, handler)
  self
}

///|
/// 左键点击。元素必须先用 `id` 命名。
pub fn Div::on_click(
  self : Div,
  handler : (ClickEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.click = list_with(ia.click, handler)
  self
}

///|
/// 鼠标在本元素外按下时调用（捕获阶段，任意按键），用来在点外面时关闭弹出
/// 层。从本元素里打开的弹层（`deferred`）画在它的范围之外，按在那上面不算点外面。
/// 处理里调用 `window.stop_propagation()` 的话，这次按下只用来关闭，不
/// 再传给下面的元素（点打开它的按钮时不会关了又打开）；弹层可能嵌套时改用
/// `window.consume_press()`，其他弹层也能收到。
pub fn Div::on_mouse_down_out(
  self : Div,
  handler : (MouseDownEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.mouse_down_out = list_with(ia.mouse_down_out, handler)
  self
}

///|
/// 鼠标悬停时的外观。拖动期间（`App::has_active_drag`）不生效，改用 `Div::drag_over`。
/// 默认立刻切换，加上 `Div::transition` 就平滑变化。
pub fn Div::hover(self : Div, f : (StyleRefinement) -> StyleRefinement) -> Div {
  self.ia().hover = Some(f(StyleRefinement::new()))
  self
}

///|
/// 左键按住且鼠标仍在元素上时的外观。
pub fn Div::active(self : Div, f : (StyleRefinement) -> StyleRefinement) -> Div {
  self.ia().active = Some(f(StyleRefinement::new()))
  self
}

///|
/// 元素获得焦点时的外观（需要 `track_focus`）。
pub fn Div::focus(self : Div, f : (StyleRefinement) -> StyleRefinement) -> Div {
  self.ia().focus_style = Some(f(StyleRefinement::new()))
  self
}

///|
/// 把元素设为名为 `name` 的组：里面的元素可以用 `group_hover`、`group_active`
/// 按它的悬停、按下状态改外观（与 GPUI 的 `group` 相同）。同名的组嵌套时，
/// 里面的元素看最近的那个。
pub fn Div::group(self : Div, name : String) -> Div {
  self.ia().group = Some(name)
  self
}

///|
/// 外层名为 `group` 的组被鼠标悬停时的外观。
pub fn Div::group_hover(
  self : Div,
  group : String,
  f : (StyleRefinement) -> StyleRefinement,
) -> Div {
  self.ia().group_hover = Some((group, f(StyleRefinement::new())))
  self
}

///|
/// 外层名为 `group` 的组被左键按住、鼠标仍在组上时的外观。
pub fn Div::group_active(
  self : Div,
  group : String,
  f : (StyleRefinement) -> StyleRefinement,
) -> Div {
  self.ia().group_active = Some((group, f(StyleRefinement::new())))
  self
}

///|
pub fn Div::cursor(self : Div, cursor : CursorStyle) -> Div {
  self.ia().cursor = Some(cursor)
  self
}

///|
pub fn Div::cursor_pointer(self : Div) -> Div {
  self.cursor(Pointer)
}

///|
/// 挡住下层元素：鼠标在本元素上时，下层元素不算悬停，也收不到冒泡的鼠标事件。
pub fn Div::occlude(self : Div) -> Div {
  self.ia().occlude = true
  self
}

///|
/// 让元素可以获得焦点：鼠标按下时获得焦点，获得焦点后按键从这里开始分发。鼠标
/// 按下时是否取得焦点可以用 `Window::prevent_default` 阻止。
///
/// 元素在 Tab 顺序里的位置、是不是停靠点由句柄自己带（`FocusHandle::tab_index`、
/// `FocusHandle::tab_stop`）；`Div::tab_index` 和 `Div::tab_stop` 只管没有给句柄、
/// 由元素自己建句柄的情况。
pub fn Div::track_focus(self : Div, handle : FocusHandle) -> Div {
  self.ia().focus = Some(handle)
  self.ia().focusable = true
  self
}

///|
/// 元素在 Tab 顺序里的位置，并让它成为 Tab 停靠点（与 GPUI 的 `tab_index` 相同）：
/// 小的靠前，负数在 0 之前，相同的按绘制顺序，不设就是 0。元素要先用 `id` 命名，
/// 没有 `track_focus` 时它会按编号自建一个焦点句柄，鼠标按下和 `Window::focus_next`
/// 都能让它获得焦点；已经 `track_focus` 的元素，位置看句柄上的 `tab_index`。
///
/// 一般和 `Div::tab_group` 配合：组里的 `tab_index` 从 0 数起，不用给整个窗口的
/// 元素重新编号。对 `tab_group` 的元素，它同时是这个组在外层顺序里的位置。
pub fn Div::tab_index(self : Div, index : Int32) -> Div {
  self.ia().focusable = true
  self.ia().tab_index = Some(index)
  self.ia().tab_stop = true
  self
}

///|
/// 自绘标题栏的空白处：按住能拖动窗口。Wayland 只在按下的那一刻允许应用发起拖动，宿主要提前
/// 知道哪里能拖（`Window::is_drag_area`）；其余平台由 `WindowChrome::start_move` 发起，不看它。
/// `kit` 的 `TitleBar` 已经加上。
pub fn Div::window_drag_area(self : Div) -> Div {
  self.ia().window_drag = true
  self
}

///|
/// 窗口坐标 `position` 处最上层的元素是不是 `Div::window_drag_area`，按最近一帧算。
pub fn Window::is_drag_area(self : Window, position : Point) -> Bool {
  if self.is_blocked() {
    return false
  }
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    if self.hitboxes[i].contains(position) {
      return self.hitboxes[i].window_drag
    }
  }
  false
}

///|
/// 元素是不是 Tab 停靠点（与 GPUI 的 `tab_stop` 相同）。设为假时元素仍留在 Tab
/// 顺序里，只是 Tab 不会停在它上面：可以聚焦这个容器再 `Window::focus_next`，
/// 焦点进到它里面的第一个停靠点。只对自建焦点句柄的元素有效，要和 `Div::tab_index`
/// 一起用。
pub fn Div::tab_stop(self : Div, tab_stop : Bool) -> Div {
  self.ia().tab_stop = tab_stop
  self
}

///|
/// 把元素设为 Tab 组（与 GPUI 的 `tab_group` 相同）：组在外层顺序里有自己的位置
/// （`Div::tab_index`，没设是 0），组里元素的 `tab_index` 从 0 重新数，组里的
/// 元素排在一起，不会和外层的元素交错。
pub fn Div::tab_group(self : Div) -> Div {
  self.ia().tab_group = true
  if self.ia().tab_index is None {
    self.ia().tab_index = Some(0)
  }
  self
}

///|
/// 按键上下文：带 `context` 谓词的按键绑定只在焦点位于本元素内（元素树里的上下文
/// 满足谓词）时生效。`context` 是 `KeyContext::parse` 的写法：标识符和 `key=value`
/// 用空白隔开（`"TextInput ChatMenu"`、`"Editor mode=full"`）；同一个元素上的几个
/// 标识符优先级相同，按键冲突时后登记的绑定优先。写法不合法时中止。
pub fn Div::key_context(self : Div, context : String) -> Div {
  let parsed = KeyContext::parse(context) catch {
    InvalidSyntax(message) =>
      abort("invalid key context \"\{context}\": \{message}")
  }
  self.key_context_of(parsed)
}

///|
/// 同 `Div::key_context`，用现成的 `KeyContext`（程序里一项项 `add`、`set` 出来的）。
pub fn Div::key_context_of(self : Div, context : KeyContext) -> Div {
  self.ia().key_context = Some(context)
  self
}

///|
/// 焦点位于本元素内时的按键处理，从内向外冒泡，`window.stop_propagation()` 停止。
pub fn Div::on_key_down(
  self : Div,
  handler : (KeyDownEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.key_down = list_with(ia.key_down, handler)
  self
}

///|
/// 焦点位于本元素内时处理动作 `action`。
pub fn Div::on_action(
  self : Div,
  action : Action,
  handler : (Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.actions = list_with(ia.actions, (action, handler))
  self
}

///|
/// 焦点位于本元素内时，在 `on_action` 之前拦截动作 `action`：从外向内调用，
/// 处理里调用 `window.stop_propagation()` 才算处理掉，内层和 `on_action` 都
/// 收不到；不停止时照常交给焦点元素。例如输入框外层在粘贴时先看剪贴板里有没有
/// 图片。
pub fn Div::capture_action(
  self : Div,
  action : Action,
  handler : (Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.capture_actions = list_with(ia.capture_actions, (action, handler))
  self
}
