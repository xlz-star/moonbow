// 组件共用的动作，对应 gpui-kit 的 `actions.rs`（Apache-2.0）。按键绑定由各组件
// 按自己的 `key_context` 登记（见 `setup`），应用也可以用
// `Window::dispatch_action` 直接触发。

///|
/// 确认：选中当前项、按下默认按钮（gpui-kit 的 `Confirm { secondary: false }`）。
pub let confirm : @ui.Action = @ui.action("ui::Confirm")

///|
/// 次要的确认（gpui-kit 的 `Confirm { secondary: true }`）。
pub let confirm_secondary : @ui.Action = @ui.action("ui::ConfirmSecondary")

///|
fn secondary_key() -> String {
  if @host.command_is_platform() {
    "cmd-enter"
  } else {
    "ctrl-enter"
  }
}

///|
fn command_pressed(modifiers : @ui.Modifiers) -> Bool {
  if @host.command_is_platform() {
    modifiers.platform
  } else {
    modifiers.control
  }
}

///|
/// 取消：关闭弹层、对话框、菜单，放弃编辑。
pub let cancel : @ui.Action = @ui.action("ui::Cancel")

///|
pub let select_up : @ui.Action = @ui.action("ui::SelectUp")

///|
pub let select_down : @ui.Action = @ui.action("ui::SelectDown")

///|
pub let select_left : @ui.Action = @ui.action("ui::SelectLeft")

///|
pub let select_right : @ui.Action = @ui.action("ui::SelectRight")

///|
pub let select_first : @ui.Action = @ui.action("ui::SelectFirst")

///|
pub let select_last : @ui.Action = @ui.action("ui::SelectLast")

///|
pub let select_prev_column : @ui.Action = @ui.action("ui::SelectPrevColumn")

///|
pub let select_next_column : @ui.Action = @ui.action("ui::SelectNextColumn")

///|
pub let select_page_up : @ui.Action = @ui.action("ui::SelectPageUp")

///|
pub let select_page_down : @ui.Action = @ui.action("ui::SelectPageDown")
