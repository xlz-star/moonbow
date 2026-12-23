// 输入框的主题外观，对应 gpui-kit 的 `input` 样式（Apache-2.0）。输入框
// 本身用 `@ui.TextInput`（输入法、撤销、选词都在那里），这里只给出配色
// 和尺寸。

///|
/// 按当前主题生成 `TextInput` 的外观：输入框底色、`input` 色边框，获得焦点时
/// 边框换成 `ring` 色。`size` 决定内边距。返回的是这一刻的颜色；要跟着主题变，把它放进
/// 函数里传：`TextInput::new(cx, style_fn=() => @kit.input_style())`。
pub fn input_style(size~ : Size = Medium) -> @ui.TextInputStyle {
  let theme = Theme::global()
  let c = theme.colors
  {
    padding_x: size.input_px(),
    padding_y: size.input_py(),
    corner_radius: theme.radius,
    border_width: 1.0,
    border_color: c.input,
    focus_border_color: c.ring,
    background: theme.input_background(),
    text_color: Some(c.foreground),
    placeholder_color: c.muted_foreground,
    selection_color: c.selection,
    caret_color: c.caret,
  }
}
