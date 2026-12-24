// Div 的样式链式方法。命名沿用 GPUI / Tailwind，长度参数单位是逻辑像素。

///|
/// 改样式后返回自身，便于链式调用。样式方法自己直接改字段；这里留给
/// `logical_style.mbt` 里按布局方向挑选字段的方法用。
fn Div::update(self : Div, f : (Style) -> Unit) -> Div {
  f(self.style)
  self
}

// ---- 布局方式 ----

///|
pub fn Div::flex(self : Div) -> Div {
  let s = self.style
  s.display = Flex
  self
}

///|
/// 横向 flex（主轴为水平方向）。
pub fn Div::flex_row(self : Div) -> Div {
  let s = self.style
  s.display = Flex
  s.flex_direction = Row
  self
}

///|
/// 纵向 flex（主轴为垂直方向）。
pub fn Div::flex_col(self : Div) -> Div {
  let s = self.style
  s.display = Flex
  s.flex_direction = Column
  self
}

///|
pub fn Div::flex_wrap(self : Div) -> Div {
  let s = self.style
  s.flex_wrap = true
  self
}

///|
/// 占满剩余空间：可增长、可收缩、基准尺寸为 0。
pub fn Div::flex_1(self : Div) -> Div {
  let s = self.style
  s.flex_grow = 1.0
  s.flex_shrink = 1.0
  s.flex_basis = Fraction(0.0)
  self
}

///|
pub fn Div::flex_grow(self : Div) -> Div {
  let s = self.style
  s.flex_grow = 1.0
  self
}

///|
/// 不随容器收缩。
pub fn Div::flex_none(self : Div) -> Div {
  let s = self.style
  s.flex_grow = 0.0
  s.flex_shrink = 0.0
  self
}

///|
/// 不参与布局，也不绘制。
pub fn Div::hidden(self : Div) -> Div {
  let s = self.style
  s.display = None
  self
}

// ---- 对齐 ----

///|
pub fn Div::items_start(self : Div) -> Div {
  let s = self.style
  s.align_items = Some(Start)
  self
}

///|
pub fn Div::items_center(self : Div) -> Div {
  let s = self.style
  s.align_items = Some(Center)
  self
}

///|
pub fn Div::items_end(self : Div) -> Div {
  let s = self.style
  s.align_items = Some(End)
  self
}

///|
pub fn Div::items_stretch(self : Div) -> Div {
  let s = self.style
  s.align_items = Some(Stretch)
  self
}

///|
pub fn Div::self_center(self : Div) -> Div {
  let s = self.style
  s.align_self = Some(Center)
  self
}

///|
pub fn Div::self_start(self : Div) -> Div {
  let s = self.style
  s.align_self = Some(Start)
  self
}

///|
pub fn Div::self_end(self : Div) -> Div {
  let s = self.style
  s.align_self = Some(End)
  self
}

///|
pub fn Div::self_stretch(self : Div) -> Div {
  let s = self.style
  s.align_self = Some(Stretch)
  self
}

///|
pub fn Div::justify_start(self : Div) -> Div {
  let s = self.style
  s.justify_content = Some(Start)
  self
}

///|
pub fn Div::justify_center(self : Div) -> Div {
  let s = self.style
  s.justify_content = Some(Center)
  self
}

///|
pub fn Div::justify_end(self : Div) -> Div {
  let s = self.style
  s.justify_content = Some(End)
  self
}

///|
pub fn Div::justify_between(self : Div) -> Div {
  let s = self.style
  s.justify_content = Some(SpaceBetween)
  self
}

///|
pub fn Div::justify_around(self : Div) -> Div {
  let s = self.style
  s.justify_content = Some(SpaceAround)
  self
}

///|
/// 子元素之间和两头的空隙都相等。
pub fn Div::justify_evenly(self : Div) -> Div {
  let s = self.style
  s.justify_content = Some(SpaceEvenly)
  self
}

///|
/// 折出来的各行（`flex_wrap`）或网格的各行靠上，不拉伸。
pub fn Div::content_start(self : Div) -> Div {
  let s = self.style
  s.align_content = Some(FlexStart)
  self
}

///|
/// 各行整体在纵向居中。
pub fn Div::content_center(self : Div) -> Div {
  let s = self.style
  s.align_content = Some(Center)
  self
}

///|
/// 各行整体靠下。
pub fn Div::content_end(self : Div) -> Div {
  let s = self.style
  s.align_content = Some(FlexEnd)
  self
}

///|
/// 首尾两行贴边，中间的空隙相等。
pub fn Div::content_between(self : Div) -> Div {
  let s = self.style
  s.align_content = Some(SpaceBetween)
  self
}

///|
/// 每一行上下的空隙相等。
pub fn Div::content_around(self : Div) -> Div {
  let s = self.style
  s.align_content = Some(SpaceAround)
  self
}

///|
/// 行之间和上下两头的空隙都相等。
pub fn Div::content_evenly(self : Div) -> Div {
  let s = self.style
  s.align_content = Some(SpaceEvenly)
  self
}

///|
/// 子元素之间的间距（两个方向）。
pub fn Div::gap(self : Div, gap : Float) -> Div {
  let s = self.style
  s.gap_x = gap
  s.gap_y = gap
  self
}

///|
pub fn Div::gap_x(self : Div, gap : Float) -> Div {
  let s = self.style
  s.gap_x = gap
  self
}

///|
pub fn Div::gap_y(self : Div, gap : Float) -> Div {
  let s = self.style
  s.gap_y = gap
  self
}

// ---- 尺寸 ----

///|
pub fn Div::w(self : Div, width : Float) -> Div {
  let s = self.style
  s.width = Px(width)
  self
}

///|
pub fn Div::h(self : Div, height : Float) -> Div {
  let s = self.style
  s.height = Px(height)
  self
}

///|
pub fn Div::size(self : Div, size : Float) -> Div {
  let s = self.style
  s.width = Px(size)
  s.height = Px(size)
  self
}

///|
pub fn Div::w_full(self : Div) -> Div {
  let s = self.style
  s.width = Fraction(1.0)
  self
}

///|
pub fn Div::h_full(self : Div) -> Div {
  let s = self.style
  s.height = Fraction(1.0)
  self
}

///|
/// 宽度取父元素宽度的 `fraction` 倍（与 GPUI 的 `w(relative(f))` 相同）。
pub fn Div::w_relative(self : Div, fraction : Float) -> Div {
  let s = self.style
  s.width = Fraction(fraction)
  self
}

///|
/// 高度取父元素高度的 `fraction` 倍。
pub fn Div::h_relative(self : Div, fraction : Float) -> Div {
  let s = self.style
  s.height = Fraction(fraction)
  self
}

///|
pub fn Div::size_full(self : Div) -> Div {
  let s = self.style
  s.width = Fraction(1.0)
  s.height = Fraction(1.0)
  self
}

///|
pub fn Div::min_w(self : Div, width : Float) -> Div {
  let s = self.style
  s.min_width = Px(width)
  self
}

///|
pub fn Div::min_h(self : Div, height : Float) -> Div {
  let s = self.style
  s.min_height = Px(height)
  self
}

///|
pub fn Div::max_w(self : Div, width : Float) -> Div {
  let s = self.style
  s.max_width = Px(width)
  self
}

///|
pub fn Div::max_h(self : Div, height : Float) -> Div {
  let s = self.style
  s.max_height = Px(height)
  self
}

///|
/// 宽除以高。只给了宽或高的一边时算出另一边：`w_full().aspect_ratio(16.0 / 9.0)`。两边
/// 都给了时不起作用；内容比算出来的高时不保证撑开，要裁剪时加 `overflow_hidden`。
pub fn Div::aspect_ratio(self : Div, ratio : Float) -> Div {
  self.style.aspect_ratio = Some(ratio)
  self
}

///|
/// 正方形：只给宽或高的一边。
pub fn Div::aspect_square(self : Div) -> Div {
  self.aspect_ratio(1.0)
}

// ---- 内边距 ----

///|
pub fn Div::p(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = @scene.Edges::all(padding)
  self
}

///|
pub fn Div::px(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = { ..s.padding, left: padding, right: padding, }
  self
}

///|
pub fn Div::py(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = { ..s.padding, top: padding, bottom: padding, }
  self
}

///|
pub fn Div::pt(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = { ..s.padding, top: padding, }
  self
}

///|
pub fn Div::pb(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = { ..s.padding, bottom: padding, }
  self
}

///|
pub fn Div::pl(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = { ..s.padding, left: padding, }
  self
}

///|
pub fn Div::pr(self : Div, padding : Float) -> Div {
  let s = self.style
  s.padding = { ..s.padding, right: padding, }
  self
}

// ---- 外边距 ----

///|
pub fn Div::m(self : Div, margin : Float) -> Div {
  let s = self.style
  s.margin = Sides::all(Px(margin))
  self
}

///|
pub fn Div::mx(self : Div, margin : Float) -> Div {
  let s = self.style
  s.margin = { ..s.margin, left: Px(margin), right: Px(margin), }
  self
}

///|
pub fn Div::my(self : Div, margin : Float) -> Div {
  let s = self.style
  s.margin = { ..s.margin, top: Px(margin), bottom: Px(margin), }
  self
}

///|
pub fn Div::mt(self : Div, margin : Float) -> Div {
  let s = self.style
  s.margin = { ..s.margin, top: Px(margin), }
  self
}

///|
pub fn Div::mb(self : Div, margin : Float) -> Div {
  let s = self.style
  s.margin = { ..s.margin, bottom: Px(margin), }
  self
}

///|
/// 左外边距自动：在 flex 行里把元素推到最右侧。
pub fn Div::ml_auto(self : Div) -> Div {
  let s = self.style
  s.margin = { ..s.margin, left: Auto, }
  self
}

///|
/// 左右外边距自动：平分剩下的宽度。块级容器里的子元素靠它居中，`self_center` 只
/// 对 flex 项起作用。
pub fn Div::mx_auto(self : Div) -> Div {
  let s = self.style
  s.margin = { ..s.margin, left: Auto, right: Auto, }
  self
}

// ---- 定位 ----

///|
/// 绝对定位：相对最近的父元素，用 `top` / `left` 等设置偏移。
pub fn Div::absolute(self : Div) -> Div {
  let s = self.style
  s.position = Absolute
  self
}

///|
pub fn Div::top(self : Div, offset : Float) -> Div {
  let s = self.style
  s.inset = { ..s.inset, top: Px(offset), }
  self
}

///|
pub fn Div::left(self : Div, offset : Float) -> Div {
  let s = self.style
  s.inset = { ..s.inset, left: Px(offset), }
  self
}

///|
pub fn Div::right(self : Div, offset : Float) -> Div {
  let s = self.style
  s.inset = { ..s.inset, right: Px(offset), }
  self
}

///|
/// 左边离父元素左边父元素宽度的 `fraction` 倍。
pub fn Div::left_relative(self : Div, fraction : Float) -> Div {
  let s = self.style
  s.inset = { ..s.inset, left: Fraction(fraction), }
  self
}

///|
/// 右边离父元素右边父元素宽度的 `fraction` 倍。
pub fn Div::right_relative(self : Div, fraction : Float) -> Div {
  let s = self.style
  s.inset = { ..s.inset, right: Fraction(fraction), }
  self
}

///|
pub fn Div::bottom(self : Div, offset : Float) -> Div {
  let s = self.style
  s.inset = { ..s.inset, bottom: Px(offset), }
  self
}

///|
/// 底边贴着父元素的顶边（`bottom: 100%`），配合 `absolute()` 把弹出层放在父
/// 元素上方。
pub fn Div::bottom_full(self : Div) -> Div {
  let s = self.style
  s.inset = { ..s.inset, bottom: Fraction(1.0), }
  self
}

///|
/// 顶边贴着父元素的底边（`top: 100%`），配合 `absolute()` 把弹出层放在父元素
/// 下方。
pub fn Div::top_full(self : Div) -> Div {
  let s = self.style
  s.inset = { ..s.inset, top: Fraction(1.0), }
  self
}

// ---- 外观 ----

///|
pub fn[B : @scene.IntoBackground] Div::bg(self : Div, color : B) -> Div {
  let s = self.style
  s.background = Some(color.into_background())
  self
}

///|
/// 每个图元（含阴影和子元素）分别乘上不透明度，0 到 1。重叠处会透出底层。
/// 只影响绘制，布局和鼠标命中不变。
pub fn Div::opacity(self : Div, opacity : Float) -> Div {
  let s = self.style
  s.opacity = opacity
  self
}

///|
/// 先绘制整个元素（含阴影和子元素），再整体应用一次不透明度，0 到 1。
/// 中间值使用可复用的离屏图层。组内背景滤镜只读取当前层内已绘制的内容。
pub fn Div::group_opacity(self : Div, opacity : Float) -> Div {
  self.style.group_opacity = opacity
  self
}

///|
/// 平移（逻辑像素）。变换只影响绘制和鼠标命中，不影响布局；以元素中心为
/// 原点，几次调用按调用顺序组合，与 CSS 的 `transform` 相同。
pub fn Div::translate(self : Div, x : Float, y : Float) -> Div {
  self.transform(@scene.Transform::translate(x, y))
}

///|
/// 以元素中心为原点等比缩放，见 `Div::translate`。
pub fn Div::scale(self : Div, factor : Float) -> Div {
  self.transform(@scene.Transform::scale(factor, factor))
}

///|
/// 以元素中心为原点分别缩放宽和高，见 `Div::translate`。
pub fn Div::scale_xy(self : Div, x : Float, y : Float) -> Div {
  self.transform(@scene.Transform::scale(x, y))
}

///|
/// 以元素中心为原点顺时针旋转 `radians` 弧度，见 `Div::translate`。
pub fn Div::rotate(self : Div, radians : Float) -> Div {
  self.transform(@scene.Transform::rotate(radians))
}

///|
/// 追加任意仿射变换（以元素中心为原点），见 `Div::translate`。
pub fn Div::transform(self : Div, transform : @scene.Transform) -> Div {
  let s = self.style
  s.transform = transform.then(s.transform)
  self
}

///|
/// 按 `MotionTransform` 平移、旋转、缩放（以元素中心为原点），不透明度乘上
/// 它的 `opacity`。配合 `Window::transition` 或 `Window::spring` 做组合动画。
pub fn Div::motion_transform(self : Div, motion : MotionTransform) -> Div {
  let moved = self.transform(motion.to_transform())
  let s = moved.style
  s.opacity = s.opacity * motion.opacity
  moved
}

///|
/// 四边边框宽度；颜色用 `border_color` 设置。
pub fn Div::border(self : Div, width : Float) -> Div {
  let s = self.style
  s.border_widths = @scene.Edges::all(width)
  self
}

///|
pub fn Div::border_t(self : Div, width : Float) -> Div {
  let s = self.style
  s.border_widths = { ..s.border_widths, top: width, }
  self
}

///|
pub fn Div::border_b(self : Div, width : Float) -> Div {
  let s = self.style
  s.border_widths = { ..s.border_widths, bottom: width, }
  self
}

///|
pub fn Div::border_r(self : Div, width : Float) -> Div {
  let s = self.style
  s.border_widths = { ..s.border_widths, right: width, }
  self
}

///|
pub fn Div::border_l(self : Div, width : Float) -> Div {
  let s = self.style
  s.border_widths = { ..s.border_widths, left: width, }
  self
}

///|
pub fn Div::border_color(self : Div, color : @scene.Rgba) -> Div {
  let s = self.style
  s.border_color = color
  self
}

///|
pub fn Div::rounded(
  self : Div,
  radius : Float,
  shape~ : @scene.CornerShape = Circular,
) -> Div {
  self.corner_radii(@scene.Corners::all(radius), shape~)
}

///|
pub fn Div::corner_radii(
  self : Div,
  radii : @scene.Corners,
  shape~ : @scene.CornerShape = Circular,
) -> Div {
  let s = self.style
  s.corner_radii = radii
  s.corner_shape = shape
  self
}

///|
/// 背景先做颜色变换，再按逻辑像素表示的 sigma 模糊。非正 sigma 仅关闭模糊。
pub fn Div::backdrop_blur(
  self : Div,
  sigma : Float,
  color_matrix? : @scene.ColorMatrix,
) -> Div {
  self.style.backdrop_blur = sigma
  self.style.backdrop_color_matrix = color_matrix
  self
}

///|
/// 对当前层已绘制的背景做局部折射。模糊半径、偏移和边缘宽度使用逻辑像素，
/// 光源在自身边框盒内从左上 (0, 0) 到右下 (1, 1)，可逐帧跟随触点。
/// `blur=0` 保留清晰的折射，之后的填充和子元素不参与采样。
pub fn Div::liquid_glass(
  self : Div,
  blur~ : Float = 4.0,
  refraction~ : Float = 10.0,
  depth~ : Float = 16.0,
  highlight~ : Float = 0.65,
  light_x~ : Float = 0.32,
  light_y~ : Float = 0.10,
  tint~ : @scene.Rgba = @scene.rgba(0xffffff26U),
) -> Div {
  self.style.backdrop_blur = blur
  self.style.liquid_glass = Some({
    refraction: refraction.max(0),
    depth: depth.max(0),
    highlight: highlight.clamp(min=0, max=1),
    light_x,
    light_y,
    tint,
  })
  self
}

///|
/// 追加一层盒阴影，可多次调用叠加。blur 是逻辑像素表示的高斯标准差。
pub fn Div::shadow(
  self : Div,
  color : @scene.Rgba,
  offset_x~ : Float = 0.0,
  offset_y~ : Float = 0.0,
  blur~ : Float = 0.0,
  spread~ : Float = 0.0,
) -> Div {
  let s = self.style
  s.box_shadows.push({ color, offset_x, offset_y, blur, spread, })
  self
}

///|
pub fn Div::shadow_sm(self : Div) -> Div {
  self.shadow(@scene.rgba(0x0000001AU), offset_y=1.0, blur=1.5)
}

///|
pub fn Div::shadow_md(self : Div) -> Div {
  self.shadow(@scene.rgba(0x0000001AU), offset_y=4.0, blur=4.0, spread=-1.0)
}

///|
pub fn Div::shadow_lg(self : Div) -> Div {
  self.shadow(@scene.rgba(0x0000001FU), offset_y=10.0, blur=10.0, spread=-3.0)
}

// ---- 溢出 ----

///|
/// 按边框内缘裁剪子元素，沿用元素的圆角形状。
pub fn Div::overflow_hidden(self : Div) -> Div {
  let s = self.style
  s.overflow_x = Hidden
  s.overflow_y = Hidden
  self
}

///|
/// 文字只排一行，超出宽度时截短并在末尾加省略号（由子孙的文字元素和富文本
/// 继承，与 GPUI 的 `truncate` 相同：不换行加省略号），同时裁剪超出边框的
/// 内容。在横排的 flex 容器里要能缩窄时配合 `min_w(0.0)`。省略号要放在开头或中间时
/// 后面接 `text_ellipsis_start`、`text_ellipsis_middle`。
pub fn Div::truncate(self : Div) -> Div {
  let s = self.style
  s.text.nowrap = Some(true)
  s.text.ellipsis = Some(true)
  s.text.ellipsis_at = Some(End)
  s.overflow_x = Hidden
  s.overflow_y = Hidden
  self
}

///|
/// 文字不换行（由子孙的文字元素和富文本继承）：排成一行，宽度是内容的
/// 宽度，超出元素的部分要靠 `overflow_hidden` 裁剪，或配合 `text_ellipsis`
/// 截短。与 GPUI 的 `whitespace_nowrap` 相同。
pub fn Div::whitespace_nowrap(self : Div) -> Div {
  let s = self.style
  s.text.nowrap = Some(true)
  self
}

///|
/// 文字按元素宽度自动换行（默认）；用来取消祖先的 `whitespace_nowrap`。
pub fn Div::whitespace_normal(self : Div) -> Div {
  let s = self.style
  s.text.nowrap = Some(false)
  self
}

///|
/// 文字超出宽度时截短并在末尾加省略号（由子孙继承，与 GPUI 的
/// `text_ellipsis` 相同）；不加这一项时，不换行的文字超出部分只被裁剪。
pub fn Div::text_ellipsis(self : Div) -> Div {
  let s = self.style
  s.text.ellipsis = Some(true)
  s.text.ellipsis_at = Some(End)
  self
}

///|
/// 文字超出宽度时只裁剪、不加省略号（默认）；用来取消祖先的 `text_ellipsis`。
pub fn Div::text_clip(self : Div) -> Div {
  let s = self.style
  s.text.ellipsis = Some(false)
  self
}

///|
/// 同 `text_ellipsis`，但藏起开头，露出末尾。只用于单行的文字。
pub fn Div::text_ellipsis_start(self : Div) -> Div {
  let s = self.style
  s.text.ellipsis = Some(true)
  s.text.ellipsis_at = Some(Start)
  self
}

///|
/// 同 `text_ellipsis`，但藏起中间，两头都看得到：长路径、哈希值。只用于单行的文字。
pub fn Div::text_ellipsis_middle(self : Div) -> Div {
  let s = self.style
  s.text.ellipsis = Some(true)
  s.text.ellipsis_at = Some(Middle)
  self
}

///|
/// 文字折行，最多 `lines` 行，超出时最后一行末尾加省略号（由子孙的文字元素和富文本
/// 继承），同时裁剪超出边框的内容。`lines` 不大于 0 时取消祖先的限制。每个文字元素
/// 各自数行；读屏仍然读完整的文字。
pub fn Div::line_clamp(self : Div, lines : Int32) -> Div {
  let s = self.style
  s.text.max_lines = Some(lines.max(0))
  s.text.nowrap = Some(false)
  // 不沿用祖先的 `truncate`
  if s.text.ellipsis is None {
    s.text.ellipsis = Some(false)
  }
  if lines > 0 {
    s.overflow_x = Hidden
    s.overflow_y = Hidden
  }
  self
}

///|
/// 文字每一行靠左（默认，由子孙继承）。
pub fn Div::text_left(self : Div) -> Div {
  let s = self.style
  s.text.align = Some(Left)
  self
}

///|
/// 文字每一行在文字元素的宽度里居中（由子孙继承）。
pub fn Div::text_center(self : Div) -> Div {
  let s = self.style
  s.text.align = Some(Center)
  self
}

///|
/// 文字每一行靠右（由子孙继承）。
pub fn Div::text_right(self : Div) -> Div {
  let s = self.style
  s.text.align = Some(Right)
  self
}

///|
/// 纵向可滚动：内容不撑大元素，超出部分裁剪，滚动位置由 `handle` 控制。
pub fn Div::overflow_y_scroll(self : Div, handle : ScrollHandle) -> Div {
  self.scroll = Some(handle)
  let s = self.style
  s.overflow_x = Hidden
  s.overflow_y = Scroll
  self
}

///|
/// 横向可滚动：内容不撑大元素，超出部分裁剪，横向滚动位置由 `handle` 控制。
/// 竖着的滚轮不拨动它（交给外层），只有横向的滚轮分量（`delta_x`）才滚。
pub fn Div::overflow_x_scroll(self : Div, handle : ScrollHandle) -> Div {
  self.scroll = Some(handle)
  let s = self.style
  s.overflow_x = Scroll
  s.overflow_y = Hidden
  self
}

///|
/// 横纵两个方向都可滚动，滚动位置由 `handle` 控制。
pub fn Div::overflow_scroll(self : Div, handle : ScrollHandle) -> Div {
  self.scroll = Some(handle)
  let s = self.style
  s.overflow_x = Scroll
  s.overflow_y = Scroll
  self
}

///|
/// 可滚动的元素不画滚动条滑块（内容超出时也不画）：菜单栏、标签条这类自己
/// 处理滚动提示的容器用。滚动本身不受影响。
pub fn Div::hide_scrollbars(self : Div) -> Div {
  self.scrollbars_hidden = true
  self
}

// ---- 文字（由子孙元素继承） ----

///|
pub fn Div::text_color(self : Div, color : @scene.Rgba) -> Div {
  let s = self.style
  s.text.color = Some(color)
  s.text.fill = None
  self
}

///|
/// 用渐变给文字和它的下划线、删除线着色（由子孙元素继承，里面再设 `text_color` 的部分
/// 除外）。渐变相对每个文字元素里整段文字的外框计算。富文本里另设了颜色的区间和 emoji
/// 不变；图标用第一个色标的颜色。
pub fn[B : @scene.IntoBackground] Div::text_gradient(
  self : Div,
  background : B,
) -> Div {
  let s = self.style
  let background = background.into_background()
  let (color, fill) : (@scene.Rgba, @scene.Background?) = match background {
    Solid(color) => (color, None)
    LinearGradient(from~, ..) => (from.color, Some(background))
    Gradient(gradient) =>
      (gradient.stops[0].color.opacity(gradient.opacity), Some(background))
  }
  s.text.color = Some(color)
  s.text.fill = fill
  self
}

///|
/// 字号（逻辑像素），由子孙元素继承；没有单独设行高时行高是字号的 1.4 倍。实际画出来
/// 的大小再乘上文字缩放倍数，见 `Window::text_scale`。
pub fn Div::text_size(self : Div, size : Float) -> Div {
  let s = self.style
  s.text.font_size = Some(size)
  self
}

///|
/// 行高（逻辑像素），由子孙元素继承，和字号一样再乘上文字缩放倍数。
pub fn Div::line_height(self : Div, height : Float) -> Div {
  let s = self.style
  s.text.line_height = Some(height)
  self
}

///|
/// 限制子树的文字缩放倍数：系统字号再大，里面的文字也不超过 `max` 倍，传 1 表示这块
/// 不放大。嵌套时取更小的上限；不大于 0 的值忽略。
pub fn Div::max_text_scale(self : Div, max : Float) -> Div {
  if max > 0.0 {
    self.style.text.max_scale = Some(max)
  }
  self
}

///|
/// 指定字距（逻辑像素），由子孙元素继承，覆盖系统自动字距。
pub fn Div::letter_spacing(self : Div, spacing : Float) -> Div {
  self.style.text.letter_spacing = Some(spacing)
  self
}

///|
/// 字重：400 常规，600 半粗，700 粗体。
pub fn Div::font_weight(self : Div, weight : Int32) -> Div {
  let s = self.style
  s.text.weight = Some(weight)
  self
}

///|
pub fn Div::font_family(self : Div, family : String) -> Div {
  let s = self.style
  s.text.family = Some(family)
  self
}

///|
/// 斜体（由子孙元素继承）。
pub fn Div::italic(self : Div) -> Div {
  let s = self.style
  s.text.italic = Some(true)
  self
}

///|
/// 下划线（由子孙元素继承）。
pub fn Div::underline(self : Div) -> Div {
  let s = self.style
  s.text.underline = Some(true)
  self
}

///|
/// 删除线（由子孙元素继承）。
pub fn Div::line_through(self : Div) -> Div {
  let s = self.style
  s.text.strikethrough = Some(true)
  self
}
