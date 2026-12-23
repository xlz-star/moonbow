// 导航类组件共用的小工具：让一个元素像按钮一样获得焦点、被回车或空格激活。

///|
/// 把 `element` 变成可激活的元素：有焦点句柄（Tab 能到）、用键盘切到时画焦点环、
/// 点击或获得焦点时按回车、空格都调用 `on_activate`（回车、空格走组件库登记的
/// `KitButton` 按键上下文，需要先 `setup`）。键盘激活时事件的位置是原点、没有修饰键。
fn nav_activatable(
  element : @ui.Div,
  id : String,
  window : @ui.Window,
  radius~ : Float,
  on_activate : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
  tab_stop~ : Bool = true,
  line~ : FocusLine = Outside,
) -> @ui.Div {
  let focus = window.use_focus_handle(id).tab_stop(tab_stop)
  element
  .id(id)
  .track_focus(focus)
  .key_context("KitButton")
  .cursor_pointer()
  .on_click(on_activate)
  .on_action(press, (window, app) => {
    on_activate(
      { position: { x: 0.0, y: 0.0, }, modifiers: @ui.Modifiers::none(), },
      window,
      app,
    )
  })
  |> ignore
  if focus.is_focus_visible(window) {
    focus_ring(element, radius~, line~) |> ignore
  }
  element
}
