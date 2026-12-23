// 下拉框的行为层，移植自 gpui-kit `base/src/select.rs` 里的 `Select`（Apache-2.0）：
// 没有样式、状态由调用方控制的根元素。调用方自己画触发框和弹出内容、管理选项
// 和选中的值；这里管键盘打开和关闭，以及焦点在触发框和弹出内容之间的转移。
//
// 没有移植读屏相关的部分（`role`、`aria_*`、`on_a11y_action`）：框架还没有
// 无障碍树。

///|
/// 登记下拉框根元素的按键：上下方向键打开、回车确认、Esc 取消；空格也确认，
/// 但焦点在文本输入框里（搜索框）时空格是要输入的文字，不确认
/// （上下文谓词 `Select && !TextInput`，对应 gpui-kit 的 `Select && !Input`）。
pub fn select_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("space", confirm, context="Select && !TextInput"),
    @ui.KeyBinding::new("up", select_up, context="Select"),
    @ui.KeyBinding::new("down", select_down, context="Select"),
    @ui.KeyBinding::new("enter", confirm, context="Select"),
    @ui.KeyBinding::new(secondary_key(), confirm_secondary, context="Select"),
    @ui.KeyBinding::new("escape", cancel, context="Select"),
  ]
}

///|
/// 无样式的下拉框根元素，由调用方控制：
///
/// - 上、下方向键、回车：没打开时打开，并把焦点交给弹出内容（`content_focus_handle`）；
///   已打开时回车调用 `on_confirm`；
/// - Esc：已打开时关闭——先调用 `on_dismiss`，再通知 `on_open_change(false)`，最后
///   把焦点还给触发框（`focus_handle`）。没打开时 Esc 不处理，留给外层；
/// - 禁用时键盘不起作用，也不参与 Tab 切换。
pub struct SelectRoot {
  priv id : String
  priv mut open : Bool
  priv mut disabled : Bool
  priv mut focus_handle : @ui.FocusHandle?
  priv mut content_focus_handle : @ui.FocusHandle?
  /// 自定义按键上下文（组合框用），没有就是 `Select`
  priv mut key_context : String?
  priv children : Array[@ui.AnyElement]
  priv mut on_open_change : ((Bool, @ui.Window, @ui.App) -> Unit)?
  priv mut on_dismiss : ((@ui.Window, @ui.App) -> Unit)?
  priv mut on_confirm : ((@ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建根元素。`id` 在同一个父元素下要唯一。
pub fn SelectRoot::new(id : String) -> SelectRoot {
  {
    id,
    open: false,
    disabled: false,
    focus_handle: None,
    content_focus_handle: None,
    key_context: None,
    children: [],
    on_open_change: None,
    on_dismiss: None,
    on_confirm: None,
    refine: None,
  }
}

///|
/// 是否打开，由调用方控制。
pub fn SelectRoot::open(self : SelectRoot, open : Bool) -> SelectRoot {
  self.open = open
  self
}

///|
/// 禁用：键盘不起作用，也不参与 Tab 切换。
pub fn SelectRoot::disabled(self : SelectRoot, disabled : Bool) -> SelectRoot {
  self.disabled = disabled
  self
}

///|
/// 触发框的焦点句柄。
pub fn SelectRoot::focus_handle(
  self : SelectRoot,
  handle : @ui.FocusHandle,
) -> SelectRoot {
  self.focus_handle = Some(handle)
  self
}

///|
/// 打开后接收键盘导航的焦点句柄（列表或搜索框）。
pub fn SelectRoot::content_focus_handle(
  self : SelectRoot,
  handle : @ui.FocusHandle,
) -> SelectRoot {
  self.content_focus_handle = Some(handle)
  self
}

///|
/// 换掉按键上下文（默认 `Select`）。组合框用 `Combobox`：
/// 它的按键绑定不含空格，空格留给搜索框。
pub fn SelectRoot::key_context(
  self : SelectRoot,
  context : String,
) -> SelectRoot {
  self.key_context = Some(context)
  self
}

///|
/// 请求改变打开状态：真是请求打开，假是请求关闭。
pub fn SelectRoot::on_open_change(
  self : SelectRoot,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> SelectRoot {
  self.on_open_change = Some(handler)
  self
}

///|
/// 关闭时调用，不论是怎么关的。它在 `on_open_change(false)` 之前运行，所以在
/// 关闭时提交待定值的调用方这里还能读到它。
pub fn SelectRoot::on_dismiss(
  self : SelectRoot,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> SelectRoot {
  self.on_dismiss = Some(handler)
  self
}

///|
/// 已打开时按确认键调用。没打开时确认键是打开它，不会调用。
pub fn SelectRoot::on_confirm(
  self : SelectRoot,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> SelectRoot {
  self.on_confirm = Some(handler)
  self
}

///|
pub fn[E : @ui.IntoElement] SelectRoot::child(
  self : SelectRoot,
  child : E,
) -> SelectRoot {
  self.children.push(child.into_any())
  self
}

///|
/// 在根元素自己的样式之后再追加样式。
pub fn SelectRoot::refine(
  self : SelectRoot,
  f : (@ui.Div) -> @ui.Div,
) -> SelectRoot {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for SelectRoot with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for SelectRoot with fn render(self, _window, _app) {
  let open = self.open
  let disabled = self.disabled
  let focus_handle = self.focus_handle
  let content_focus_handle = self.content_focus_handle
  let on_open_change = self.on_open_change
  let on_dismiss = self.on_dismiss
  let on_confirm = self.on_confirm
  // 不论怎么关，都走同样的步骤：追踪关闭的调用方要在每种情况下看到同一串通知
  let close = (window : @ui.Window, app : @ui.App) => {
    if on_dismiss is Some(handler) {
      handler(window, app)
    }
    if on_open_change is Some(handler) {
      handler(false, window, app)
    }
    if focus_handle is Some(handle) {
      handle.focus(window)
    }
  }
  let root = @ui.div()
    .id(self.id)
    .key_context(self.key_context.unwrap_or("Select"))
  if !disabled && focus_handle is Some(handle) {
    root.track_focus(handle.tab_stop(true)) |> ignore
  }
  // 方向键：没打开就请求打开，再把焦点交给弹出内容；然后继续交给外层
  let navigate = (window : @ui.Window, app : @ui.App) => {
    if !disabled {
      if !open && on_open_change is Some(handler) {
        handler(true, window, app)
      }
      if content_focus_handle is Some(handle) {
        handle.focus(window)
      }
    }
    window.propagate()
  }
  // 确认键：禁用时交给外层，否则就是它处理
  let accept = (window : @ui.Window, app : @ui.App) => {
    if disabled {
      window.propagate()
      return
    }
    if open {
      if on_confirm is Some(handler) {
        handler(window, app)
      }
    } else if on_open_change is Some(handler) {
      handler(true, window, app)
    }
    if content_focus_handle is Some(handle) {
      handle.focus(window)
    }
  }
  // Esc：没打开时不归它管，交给外层；打开着就关闭，不再往外传
  let dismiss = (window : @ui.Window, app : @ui.App) => {
    if !open {
      window.propagate()
      return
    }
    close(window, app)
  }
  root
  .on_action(select_up, navigate)
  .on_action(select_down, navigate)
  .on_action(confirm, accept)
  .on_action(confirm_secondary, accept)
  .on_action(cancel, dismiss)
  |> ignore
  root.children(self.children) |> ignore
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root.into_any()
}
