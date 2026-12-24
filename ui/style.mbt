///|
/// 长度。单位是逻辑像素；`Fraction` 是相对父元素的比例（0~1）。
#derive(Eq, Debug)
pub(all) enum Length {
  Auto
  Px(Float)
  Fraction(Float)
}

///|
/// 四边长度（外边距、定位偏移），可以是 `Auto`。
#derive(Eq, Debug)
pub(all) struct Sides {
  top : Length
  right : Length
  bottom : Length
  left : Length
}

///|
pub fn Sides::all(length : Length) -> Sides {
  { top: length, right: length, bottom: length, left: length, }
}

///|
#derive(Eq, Debug)
pub(all) enum Display {
  Block
  Flex
  /// 网格，见 `Style::grid` 和 `Div::grid`
  Grid
  None
}

///|
#derive(Eq, Debug)
pub(all) enum Position {
  Relative
  Absolute
}

///|
/// 主轴方向。`RowReverse`、`ColumnReverse` 把子元素从主轴的另一端往回排
/// （CSS 的 `row-reverse`、`column-reverse`）。
#derive(Eq, Debug)
pub(all) enum FlexDirection {
  Row
  RowReverse
  Column
  ColumnReverse
}

///|
/// 交叉轴对齐（`align-items` / `align-self`）。
#derive(Eq, Debug)
pub(all) enum Align {
  Start
  End
  Center
  Stretch
}

///|
/// 主轴分布（`justify-content`）。`Start`、`End` 是物理的起点、终点（横排的
/// 左边、右边，反向排列时也不变）；`FlexStart`、`FlexEnd` 是主轴的起点、终点
/// （CSS 的 `flex-start`、`flex-end`，反向排列时跟着反）。
#derive(Eq, Debug)
pub(all) enum Justify {
  Start
  End
  FlexStart
  FlexEnd
  Center
  SpaceBetween
  SpaceAround
  SpaceEvenly
}

///|
/// 溢出处理：`Hidden` 裁剪；`Scroll` 裁剪并允许内容滚动，且不让内容撑大元素。
#derive(Eq, Debug)
pub(all) enum Overflow {
  Visible
  Hidden
  Scroll
}

///|
/// 盒阴影。`blur` 是高斯模糊的 sigma；`spread` 先把阴影矩形向外扩（负值内缩）。
#derive(Eq, Debug)
pub(all) struct BoxShadow {
  color : @scene.Rgba
  offset_x : Float
  offset_y : Float
  blur : Float
  spread : Float
}

///|
/// 对继承来的文字样式的覆盖；`None` 表示沿用父元素的值。
#derive(Eq, Debug)
pub(all) struct TextRefinement {
  mut color : @scene.Rgba?
  /// 字号和行高是没乘文字缩放倍数的值，见 `Window::text_scale`
  mut font_size : Float?
  mut line_height : Float?
  mut letter_spacing : Float?
  mut weight : Int32?
  mut family : String?
  mut italic : Bool?
  mut underline : Bool?
  mut strikethrough : Bool?
  /// 不换行：文字排成一行，宽度是内容的宽度（`Div::whitespace_nowrap`）
  mut nowrap : Bool?
  /// 超出宽度时截短并加省略号；`false` 表示只裁剪（`Div::text_ellipsis`）
  mut ellipsis : Bool?
  /// 截短时省略号放在哪里（`Div::text_ellipsis_middle` 等）
  mut ellipsis_at : @text.EllipsisAt?
  /// 最多几行，超出的截短并加省略号；0 表示不限（`Div::line_clamp`）
  mut max_lines : Int32?
  /// 用渐变给文字着色，代替 `color`（`Div::text_gradient`）
  mut fill : @scene.Background?
  /// 每一行在文字元素宽度里的水平对齐（`Div::text_center` 等）
  mut align : @text.TextAlign?
  /// 文字缩放倍数的上限（`Div::max_text_scale`）
  mut max_scale : Float?
}

///|
pub fn TextRefinement::new() -> TextRefinement {
  {
    color: None,
    font_size: None,
    line_height: None,
    letter_spacing: None,
    weight: None,
    family: None,
    italic: None,
    underline: None,
    strikethrough: None,
    nowrap: None,
    ellipsis: None,
    ellipsis_at: None,
    max_lines: None,
    fill: None,
    align: None,
    max_scale: None,
  }
}

///|
/// 元素样式：布局属性交给布局引擎 chicle，视觉属性在绘制阶段使用。尺寸单位是逻辑像素。
#derive(Eq, Debug)
pub(all) struct Style {
  mut display : Display
  mut position : Position
  mut inset : Sides
  mut flex_direction : FlexDirection
  mut flex_wrap : Bool
  mut flex_grow : Float
  mut flex_shrink : Float
  mut flex_basis : Length
  mut align_items : Align?
  mut align_self : Align?
  mut justify_content : Justify?
  /// 折行的 flex 容器里各行、网格里各行在纵向的分布（`align-content`）；`None` 是拉伸
  mut align_content : Justify?
  /// 网格容器和网格里的子元素的样式，见 `grid.mbt`
  mut grid : GridStyle?
  mut gap_x : Float
  mut gap_y : Float
  mut width : Length
  mut height : Length
  mut min_width : Length
  mut min_height : Length
  mut max_width : Length
  mut max_height : Length
  /// 宽除以高。只给了一边的尺寸时算出另一边
  mut aspect_ratio : Float?
  mut padding : @scene.Edges
  mut margin : Sides
  mut border_widths : @scene.Edges
  mut border_color : @scene.Rgba
  mut background : @scene.Background?
  mut corner_radii : @scene.Corners
  mut corner_shape : @scene.CornerShape
  mut box_shadows : Array[BoxShadow]
  mut backdrop_blur : Float
  mut backdrop_color_matrix : @scene.ColorMatrix?
  mut liquid_glass : @scene.LiquidGlass?
  /// 单独乘到每个图元的不透明度，0 到 1
  mut opacity : Float
  /// 合成整棵子树后应用的不透明度，0 到 1
  mut group_opacity : Float
  /// 绘制时的变换，以元素中心为原点，见 `Div::translate`
  mut transform : @scene.Transform
  mut overflow_x : Overflow
  mut overflow_y : Overflow
  mut text : TextRefinement
}

///|
/// `Style::new` 共用的不可变默认值：字段都不是 `mut`，只能整体替换，共用同一份
/// 不会互相影响，省掉每个元素五次分配。
let default_inset : Sides = Sides::all(Auto)

///|
let default_margin : Sides = Sides::all(Px(0.0))

///|
let zero_edges : @scene.Edges = @scene.Edges::all(0.0)

///|
let zero_corners : @scene.Corners = @scene.Corners::all(0.0)

///|
let identity_transform : @scene.Transform = @scene.Transform::identity()

///|
/// 默认样式与 GPUI 一致：块级布局，尺寸自适应，可收缩。
pub fn Style::new() -> Style {
  {
    display: Block,
    position: Relative,
    inset: default_inset,
    flex_direction: Row,
    flex_wrap: false,
    flex_grow: 0.0,
    flex_shrink: 1.0,
    flex_basis: Auto,
    align_items: None,
    align_self: None,
    justify_content: None,
    align_content: None,
    grid: None,
    gap_x: 0.0,
    gap_y: 0.0,
    width: Auto,
    height: Auto,
    min_width: Auto,
    min_height: Auto,
    max_width: Auto,
    max_height: Auto,
    aspect_ratio: None,
    padding: zero_edges,
    margin: default_margin,
    border_widths: zero_edges,
    border_color: @scene.transparent,
    background: None,
    corner_radii: zero_corners,
    corner_shape: Circular,
    box_shadows: [],
    backdrop_blur: 0.0,
    backdrop_color_matrix: None,
    liquid_glass: None,
    opacity: 1.0,
    group_opacity: 1.0,
    transform: identity_transform,
    overflow_x: Visible,
    overflow_y: Visible,
    text: TextRefinement::new(),
  }
}

///|
fn dimension(length : Length) -> @layout_style.Dimension {
  match length {
    Auto => DimAuto
    Px(v) => DimLength(v.to_double())
    Fraction(v) => DimPercent(v.to_double())
  }
}

///|
/// `mirrored` 时左右对调，见 `Window::mirror_grid`。
fn px_rect(
  edges : @scene.Edges,
  mirrored~ : Bool,
) -> @layout_geometry.Rect[@layout_style.Dimension] {
  let (left, right) = if mirrored {
    (edges.right, edges.left)
  } else {
    (edges.left, edges.right)
  }
  {
    top: DimLength(edges.top.to_double()),
    right: DimLength(right.to_double()),
    bottom: DimLength(edges.bottom.to_double()),
    left: DimLength(left.to_double()),
  }
}

///|
fn sides_rect(sides : Sides) -> @layout_geometry.Rect[@layout_style.Dimension] {
  {
    top: dimension(sides.top),
    right: dimension(sides.right),
    bottom: dimension(sides.bottom),
    left: dimension(sides.left),
  }
}

///|
fn align_items(align : Align) -> @layout_style.AlignItems {
  match align {
    Start => ItemsFlexStart
    End => ItemsFlexEnd
    Center => ItemsCenter
    Stretch => ItemsStretch
  }
}

///|
fn align_content(justify : Justify) -> @layout_style.AlignContent {
  match justify {
    Start => AlignStart
    End => AlignEnd
    FlexStart => AlignFlexStart
    FlexEnd => AlignFlexEnd
    Center => AlignCenter
    SpaceBetween => AlignSpaceBetween
    SpaceAround => AlignSpaceAround
    SpaceEvenly => AlignSpaceEvenly
  }
}

///|
fn overflow(value : Overflow) -> @layout_style.Overflow {
  match value {
    Visible => OverflowVisible
    Hidden => OverflowHidden
    Scroll => OverflowScroll
  }
}

///|
/// 参与布局的样式属性。跨帧按它判断布局节点要不要重新计算：只改颜色、
/// 阴影这类视觉属性时，布局缓存保持有效。
#derive(Eq)
priv struct LayoutStyle {
  display : Display
  position : Position
  inset : Sides
  flex_direction : FlexDirection
  flex_wrap : Bool
  flex_grow : Float
  flex_shrink : Float
  flex_basis : Length
  align_items : Align?
  align_self : Align?
  justify_content : Justify?
  align_content : Justify?
  grid : GridStyle?
  /// 网格从右往左排，见 `Window::mirror_grid`
  mirrored : Bool
  gap_x : Float
  gap_y : Float
  width : Length
  height : Length
  min_width : Length
  min_height : Length
  max_width : Length
  max_height : Length
  aspect_ratio : Float?
  padding : @scene.Edges
  margin : Sides
  border_widths : @scene.Edges
  overflow_x : Overflow
  overflow_y : Overflow
}

///|
fn Style::layout_style(self : Style, mirrored~ : Bool = false) -> LayoutStyle {
  {
    display: self.display,
    position: self.position,
    inset: self.inset,
    flex_direction: self.flex_direction,
    flex_wrap: self.flex_wrap,
    flex_grow: self.flex_grow,
    flex_shrink: self.flex_shrink,
    flex_basis: self.flex_basis,
    align_items: self.align_items,
    align_self: self.align_self,
    justify_content: self.justify_content,
    align_content: self.align_content,
    grid: self.grid,
    mirrored,
    gap_x: self.gap_x,
    gap_y: self.gap_y,
    width: self.width,
    height: self.height,
    min_width: self.min_width,
    min_height: self.min_height,
    max_width: self.max_width,
    max_height: self.max_height,
    aspect_ratio: self.aspect_ratio,
    padding: self.padding,
    margin: self.margin,
    border_widths: self.border_widths,
    overflow_x: self.overflow_x,
    overflow_y: self.overflow_y,
  }
}

///|
/// 转成 chicle 的布局样式，和 GPUI 的 `LayoutStyle::to_taffy` 一一对应。
///
/// 块级布局直接交给 chicle 的块级算法：子元素从上往下排、占满一行，外边距折叠，
/// `gap`、`align_items`、`justify_content` 不起作用（见 `LayoutStyle::cross_gap_ignored`
/// 以外没有别的特殊处理）。
fn LayoutStyle::to_chicle(self : LayoutStyle) -> @layout_style.Style {
  let style : @layout_style.Style = {
    ..@layout_style.Style::default(),
    display: match self.display {
      Block => DisplayBlock
      Flex => DisplayFlex
      Grid => DisplayGrid
      None => DisplayNone
    },
    position: match self.position {
      Relative => PosRelative
      Absolute => PosAbsolute
    },
    inset: sides_rect(self.inset),
    overflow: { x: overflow(self.overflow_x), y: overflow(self.overflow_y), },
    // 滚动条由框架自己画，布局里不预留宽度
    scrollbar_width: 0.0,
    size: { width: dimension(self.width), height: dimension(self.height), },
    min_size: {
      width: dimension(self.min_width),
      height: dimension(self.min_height),
    },
    max_size: {
      width: dimension(self.max_width),
      height: dimension(self.max_height),
    },
    aspect_ratio: self.aspect_ratio.map(Float::to_double),
    margin: sides_rect(self.margin),
    padding: px_rect(self.padding, mirrored=self.mirrored),
    border: px_rect(self.border_widths, mirrored=self.mirrored),
    align_items: self.align_items.map(align_items),
    align_self: self.align_self.map(align_items),
    justify_content: self.justify_content.map(align_content),
    align_content: self.align_content.map(align_content),
    gap: Size(
      width=DimLength(self.gap_x.to_double()),
      height=DimLength(self.gap_y.to_double()),
    ),
    flex_direction: match self.flex_direction {
      Row => FlexRow
      RowReverse => FlexRowReverse
      Column => FlexColumn
      ColumnReverse => FlexColumnReverse
    },
    flex_wrap: if self.flex_wrap {
      FlexWrap
    } else {
      FlexNoWrap
    },
    flex_basis: dimension(self.flex_basis),
    flex_grow: self.flex_grow.to_double(),
    flex_shrink: self.flex_shrink.to_double(),
  }
  match self.grid {
    Some(grid) => grid.apply(style)
    None => style
  }
}
