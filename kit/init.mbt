// 组件库的初始化：登记组件的按键绑定（对应 gpui-kit 的 `init`，应用启动
// 时调用一次）。绑定都带组件自己的 `key_context`，离焦点越近越优先，不会
// 截走应用在外层绑定的同名按键。

///|
/// 按钮被键盘按下：获得焦点时按回车或空格。
let press : @ui.Action = @ui.action("kit::Press")

///|
/// 复选框、单选框、开关被键盘切换：获得焦点时按回车或空格（GPUI 里带点击处理的元素
/// 获得焦点时，回车和空格都等同点击）。
let toggle : @ui.Action = @ui.action("kit::Toggle")

///|
/// 登记组件库的按键绑定。应用启动时、打开窗口前调用一次；不调用时组件照常
/// 显示、响应鼠标，但不能用键盘操作。
pub fn setup(app : @ui.App) -> Unit {
  app.bind_keys([
    @ui.KeyBinding::new("enter", press, context="KitButton"),
    @ui.KeyBinding::new("space", press, context="KitButton"),
    @ui.KeyBinding::new("space", toggle, context="KitToggle"),
    @ui.KeyBinding::new("enter", toggle, context="KitToggle"),
  ])
  app.bind_keys(overlay_bindings())
  app.bind_keys(dialog_bindings())
  app.bind_keys(menu_bindings())
  app.bind_keys(table_bindings())
  app.bind_keys(list_bindings() + select_bindings() + combobox_bindings())
  app.bind_keys(radio_group_bindings())
  app.bind_keys(
    tree_bindings() +
    sidebar_bindings() +
    toolbar_bindings() +
    form_bindings() +
    hover_card_bindings(),
  )
}
