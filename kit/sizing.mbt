// 组件尺寸，移植自 gpui-kit 的 `sizing.rs`（Apache-2.0）。gpui-kit 里按
// Tailwind 写的尺寸（`h_8`、`px_2p5`、`text_sm`）以 rem 为单位，这里用
// `rem(n)` 按主题的基准字号换算；直接写像素的保持像素。

///|
/// 组件尺寸：四档，或者直接给像素（`Px`，含义由各组件决定，按钮是高度）。
#derive(Eq, Debug)
pub(all) enum Size {
  XSmall
  Small
  Medium
  Large
  Px(Float)
}

///|
/// `n` 个 rem 的逻辑像素数，rem 取主题的基准字号（默认 16）。
pub fn rem(n : Float) -> Float {
  n * Theme::global().font_size
}

///|
/// 尺寸的简写：`xs`、`sm`、`md`、`lg`，直接给像素时是 `custom`。
pub fn Size::as_str(self : Size) -> String {
  match self {
    XSmall => "xs"
    Small => "sm"
    Medium => "md"
    Large => "lg"
    Px(_) => "custom"
  }
}

///|
/// 由简写或全名得到尺寸，不区分大小写；不认识时为 `Medium`。
pub fn Size::from_str(name : String) -> Size {
  match name.to_lower() {
    "xs" | "xsmall" => XSmall
    "sm" | "small" => Small
    "md" | "medium" => Medium
    "lg" | "large" => Large
    _ => Medium
  }
}

///|
/// 小一档；直接给像素时取它的 0.2 倍（与 gpui-kit 相同）。
pub fn Size::smaller(self : Size) -> Size {
  match self {
    XSmall | Small => XSmall
    Medium => Small
    Large => Medium
    Px(v) => Px(v * 0.2)
  }
}

///|
/// 大一档；直接给像素时取它的 1.2 倍。
pub fn Size::larger(self : Size) -> Size {
  match self {
    XSmall => Small
    Small => Medium
    Medium | Large => Large
    Px(v) => Px(v * 1.2)
  }
}

///|
/// 输入框（以及下拉框等同高的控件）左右内边距。
pub fn Size::input_px(self : Size) -> Float {
  match self {
    Large => 12.0
    Medium => 10.0
    Small => 8.0
    XSmall => 4.0
    Px(_) => 8.0
  }
}

///|
/// 输入框上下内边距。
pub fn Size::input_py(self : Size) -> Float {
  match self {
    Large => 10.0
    Medium => 8.0
    Small => 2.0
    XSmall => 0.0
    Px(_) => 2.0
  }
}

///|
/// 输入框高度。
pub fn Size::input_height(self : Size) -> Float {
  match self {
    Large => rem(2.75)
    Medium => rem(2.0)
    Small => rem(1.5)
    XSmall => rem(1.25)
    Px(v) => v
  }
}

///|
/// 输入框的字号。
pub fn Size::input_text_size(self : Size) -> Float {
  match self {
    XSmall => rem(0.75)
    Small | Medium => rem(0.875)
    Large => rem(1.0)
    Px(v) => v * 0.875
  }
}

///|
/// 按钮的字号。
pub fn Size::button_text_size(self : Size) -> Float {
  match self {
    XSmall => rem(0.75)
    Small | Medium => rem(0.875)
    _ => rem(1.0)
  }
}

///|
/// 图标边长。
pub fn Size::icon_size(self : Size) -> Float {
  match self {
    XSmall => rem(0.75)
    Small => rem(0.875)
    Medium => rem(1.0)
    Large => rem(1.5)
    Px(v) => v
  }
}

///|
/// 列表、菜单里一行的上下内边距。
pub fn Size::list_py(self : Size) -> Float {
  match self {
    Large => rem(0.5)
    Small => rem(0.125)
    _ => rem(0.25)
  }
}

///|
/// 表格一行的高度。
pub fn Size::table_row_height(self : Size) -> Float {
  match self {
    Px(v) => v
    XSmall => 26.0
    Small => 30.0
    Large => 40.0
    Medium => 32.0
  }
}

///|
/// 行高 `line`（没放大的值）的一行文字在当前文字倍数下多占多高，取整到整像素；倍数不
/// 大于 1 时是 0。
fn text_growth(window : @ui.Window, line : Float) -> Float {
  (line * (window.text_scale() - 1.0).max(0.0)).ceil()
}

///|
/// 放一行文字、高 `height` 的控件在当前文字倍数（`Window::text_scale`）下该多高：文字多占
/// 多少就长多少，上下留白不变。`line` 是文字的行高，和 `height` 一样是没放大的值。倍数
/// 不大于 1 时就是 `height`，点按区域不缩小。
///
/// 自己固定高度的控件、虚拟列表的行高用它。要在 `render` 里调用。
pub fn fit_text_height(
  window : @ui.Window,
  height : Float,
  line : Float,
) -> Float {
  height + text_growth(window, line)
}

///|
/// 行高 `line` 的第一行文字的中线因文字缩放往下挪了多少（缩小时是负数）：和第一行对齐
/// 的图标、方框跟着挪这么多。
fn text_line_shift(window : @ui.Window, line : Float) -> Float {
  line * (window.text_scale() - 1.0) / 2.0
}

///|
/// 输入框、下拉框这类控件的高度，在当前文字倍数下放得下一行 `input_text_size` 的文字。
fn Size::fit_input_height(self : Size, window : @ui.Window) -> Float {
  fit_text_height(window, self.input_height(), self.input_text_size() * 1.4)
}
