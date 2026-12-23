// 组合框的行为层，移植自 gpui-kit `base/src/combobox.rs` 里的 `Combobox`（Apache-2.0）：
// 没有样式、状态由调用方控制的根元素。就是按键上下文换成 `Combobox` 的 `SelectRoot`：
// 上下方向键、回车、次要确认、Esc 和下拉框一样，但没有空格——空格留给搜索框。
//
// 调用方自己画触发框和弹出内容，管理可搜索的数据、选中和外观；这里管键盘打开和
// 关闭，以及焦点在触发框和弹出内容之间的转移。

///|
/// 登记组合框根元素的按键（共用动作 `select_up`、`select_down`、`confirm`、
/// `confirm_secondary`、`cancel`）。
pub fn combobox_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("up", select_up, context="Combobox"),
    @ui.KeyBinding::new("down", select_down, context="Combobox"),
    @ui.KeyBinding::new("enter", confirm, context="Combobox"),
    @ui.KeyBinding::new(secondary_key(), confirm_secondary, context="Combobox"),
    @ui.KeyBinding::new("escape", cancel, context="Combobox"),
  ]
}

///|
/// 无样式的组合框根元素，由调用方控制：
///
/// - 上、下方向键、回车：没打开时打开，并把焦点交给弹出内容；已打开时回车调用
///   `on_confirm`；
/// - Esc：已打开时关闭——先调用 `on_dismiss`（这时调用方还能读到待定的值），再通知
///   `on_open_change(false)`，最后把焦点还给触发框。没打开时 Esc 不处理，留给外层；
/// - 禁用时键盘不起作用，也不参与 Tab 切换。
pub struct ComboboxRoot {
  priv root : SelectRoot
}

///|
/// 新建根元素。`id` 在同一个父元素下要唯一。
pub fn ComboboxRoot::new(id : String) -> ComboboxRoot {
  { root: SelectRoot::new(id).key_context("Combobox"), }
}

///|
pub fn ComboboxRoot::open(self : ComboboxRoot, open : Bool) -> ComboboxRoot {
  self.root.open(open) |> ignore
  self
}

///|
pub fn ComboboxRoot::disabled(
  self : ComboboxRoot,
  disabled : Bool,
) -> ComboboxRoot {
  self.root.disabled(disabled) |> ignore
  self
}

///|
/// 触发框的焦点句柄。
pub fn ComboboxRoot::focus_handle(
  self : ComboboxRoot,
  handle : @ui.FocusHandle,
) -> ComboboxRoot {
  self.root.focus_handle(handle) |> ignore
  self
}

///|
/// 打开后接收键盘导航的焦点句柄（列表或搜索框）。
pub fn ComboboxRoot::content_focus_handle(
  self : ComboboxRoot,
  handle : @ui.FocusHandle,
) -> ComboboxRoot {
  self.root.content_focus_handle(handle) |> ignore
  self
}

///|
/// 请求改变打开状态：真是请求打开，假是请求关闭。
pub fn ComboboxRoot::on_open_change(
  self : ComboboxRoot,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> ComboboxRoot {
  self.root.on_open_change(handler) |> ignore
  self
}

///|
/// 已打开时按确认键调用。
pub fn ComboboxRoot::on_confirm(
  self : ComboboxRoot,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> ComboboxRoot {
  self.root.on_confirm(handler) |> ignore
  self
}

///|
/// 按 Esc 关闭时调用，在请求关闭之前：在关闭时提交待定值的组合框，这里还能读到它。
pub fn ComboboxRoot::on_dismiss(
  self : ComboboxRoot,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> ComboboxRoot {
  self.root.on_dismiss(handler) |> ignore
  self
}

///|
pub fn[E : @ui.IntoElement] ComboboxRoot::child(
  self : ComboboxRoot,
  child : E,
) -> ComboboxRoot {
  self.root.child(child) |> ignore
  self
}

///|
/// 在根元素自己的样式之后再追加样式。
pub fn ComboboxRoot::refine(
  self : ComboboxRoot,
  f : (@ui.Div) -> @ui.Div,
) -> ComboboxRoot {
  self.root.refine(f) |> ignore
  self
}

///|
pub impl @ui.IntoElement for ComboboxRoot with fn into_any(self) {
  @ui.component(self.root)
}
