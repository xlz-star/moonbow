// 展示页共用的排版：并排的几块放不下就折行，手机竖屏上自然变成上下排，不用按窗口
// 宽度写两套布局。折行解决不了的（表单分栏、停靠面板、通知）才看 `is_narrow`。

///|
/// 窗口窄到要按手机竖屏排。
fn is_narrow(window : @ui.Window) -> Bool {
  window.viewport_size().0 < 600.0
}

///|
/// 并排的几块，放不下的折到下一行。
fn flow() -> @ui.Div {
  @kit.h_flex().flex_wrap().items_start().gap(16.0)
}

///|
/// `flow` 里会变宽的一块：想要 `width` 宽，同一行的几块平分剩下的宽度；窗口比
/// `width` 还窄时跟着变窄。
fn flow_block(block : @ui.Div, width : Float) -> @ui.Div {
  block.w(width).flex_grow().min_w(0.0)
}
