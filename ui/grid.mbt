// 网格布局（CSS Grid）。算法在 `vendor/chicle`，这里是样式、`Div` 的链式方法，以及从右
// 往左布局时的左右镜像。方法名沿用 GPUI / Tailwind，用法见 `docs/grid.md`。

///|
/// 一列的宽度或一行的高度。
#derive(Eq, Debug)
pub(all) enum GridTrack {
  /// 固定的逻辑像素数
  Fixed(Float)
  /// 容器内容宽度（高度）的多少倍
  Ratio(Float)
  /// 按份数分剩下的空间。和 CSS 的 `1fr` 一样不会窄于内容，文字不折行的完整宽度也算
  /// 内容；要能一直缩窄用 `MinMax(Fixed(0.0), Fr(1.0))`，`Div::grid_cols` 就是这样
  Fr(Float)
  /// 按内容定，有多余的空间时平分（CSS 的 `auto`）
  Content
  MinContent
  MaxContent
  /// 按内容定，但不超过这么多逻辑像素
  FitContent(Float)
  /// 最小值和最大值；最小值不能是 `Fr`（按 `Content` 算）
  MinMax(GridTrack, GridTrack)
  /// 把一组列（行）重复这么多次
  Repeat(Int32, Array[GridTrack])
  /// 按容器的尺寸能放下几组就重复几次，空着的列照样占位置。每个模板里只能有一个
  /// `AutoFill` 或 `AutoFit`，而且别的列至少要有一个定值（`Fixed`、`Ratio` 或含它们的
  /// `MinMax`），否则整个模板不起作用（与 CSS 相同）
  AutoFill(Array[GridTrack])
  /// 同 `AutoFill`，但空着的列收成 0，已有的列分走它们的空间
  AutoFit(Array[GridTrack])
}

///|
/// 没有指定位置的子元素按什么顺序填进格子：逐行还是逐列。`Dense` 会回头填前面留下的
/// 空格子，显示的顺序可能和子元素的顺序不同。
#derive(Eq, Debug)
pub(all) enum GridFlow {
  Rows
  Columns
  RowsDense
  ColumnsDense
}

///|
/// 子元素在一个方向上占哪几格。线号从 1 开始，n 列有 n + 1 条线；负数从末尾数，-1 是
/// 最后一条线。三个都不给时自动放置，占一格。
#derive(Eq, Debug)
pub(all) struct GridRange {
  start : Int32?
  end : Int32?
  span : Int32?
}

///|
/// 网格的样式：前一半是容器的，后一半是网格里的子元素的。
#derive(Eq, Debug)
pub(all) struct GridStyle {
  columns : Array[GridTrack]
  rows : Array[GridTrack]
  /// 放到模板以外的子元素带出来的列、行的尺寸，轮着用；空的按 `Content`
  auto_columns : Array[GridTrack]
  auto_rows : Array[GridTrack]
  flow : GridFlow
  justify_items : Align?
  /// 列从哪边排起；`None` 跟随应用的布局方向
  direction : LayoutDirection?
  column : GridRange
  row : GridRange
  justify_self : Align?
}

///|
let auto_range : GridRange = { start: None, end: None, span: None, }

///|
let default_grid : GridStyle = {
  columns: [],
  rows: [],
  auto_columns: [],
  auto_rows: [],
  flow: Rows,
  justify_items: None,
  direction: None,
  column: auto_range,
  row: auto_range,
  justify_self: None,
}

///|
pub fn GridStyle::new() -> GridStyle {
  default_grid
}

// ---- 换成 chicle 的样式 ----

///|
fn track_dimension(track : GridTrack) -> @layout_style.Dimension {
  match track {
    Fixed(v) => DimLength(v.to_double())
    Ratio(v) => DimPercent(v.to_double())
    Fr(v) => DimFr(v.to_double())
    Content => DimAuto
    MinContent => DimMinContent
    MaxContent => DimMaxContent
    FitContent(v) => DimFitContent(DimLength(v.to_double()))
    MinMax(min, max) => DimMinMax(track_dimension(min), track_dimension(max))
    Repeat(_) | AutoFill(_) | AutoFit(_) =>
      abort("网格的 Repeat、AutoFill、AutoFit 不能放在别的列里面")
  }
}

///|
fn track_dimensions(
  tracks : Array[GridTrack],
) -> Array[@layout_style.Dimension] {
  tracks.map(track => {
    match track {
      Repeat(n, inner) => DimRepeat(RepeatCount(n), inner.map(track_dimension))
      AutoFill(inner) => DimRepeat(RepeatAutoFill, inner.map(track_dimension))
      AutoFit(inner) => DimRepeat(RepeatAutoFit, inner.map(track_dimension))
      _ => track_dimension(track)
    }
  })
}

///|
fn GridRange::to_chicle(
  self : GridRange,
) -> @layout_geometry.Line[@layout_style.GridPlacement] {
  let (start, end) : (@layout_style.GridPlacement, @layout_style.GridPlacement) = match
    (self.start, self.end, self.span) {
    (Some(start), Some(end), _) => (PlaceLine(start), PlaceLine(end))
    (Some(start), None, Some(n)) => (PlaceLine(start), PlaceSpan(n.max(1)))
    (Some(start), None, None) => (PlaceLine(start), PlaceAuto)
    (None, Some(end), Some(n)) => (PlaceSpan(n.max(1)), PlaceLine(end))
    (None, Some(end), None) => (PlaceAuto, PlaceLine(end))
    (None, None, Some(n)) => (PlaceSpan(n.max(1)), PlaceAuto)
    (None, None, None) => (PlaceAuto, PlaceAuto)
  }
  { start, end, }
}

///|
fn GridStyle::apply(
  self : GridStyle,
  style : @layout_style.Style,
) -> @layout_style.Style {
  {
    ..style,
    grid_template_columns: track_dimensions(self.columns),
    grid_template_rows: track_dimensions(self.rows),
    grid_auto_columns: self.auto_columns.map(track_dimension),
    grid_auto_rows: self.auto_rows.map(track_dimension),
    grid_auto_flow: match self.flow {
      Rows => Row
      Columns => Column
      RowsDense => RowDense
      ColumnsDense => ColumnDense
    },
    justify_items: self.justify_items.map(align_items),
    justify_self: self.justify_self.map(align_items),
    grid_column: self.column.to_chicle(),
    grid_row: self.row.to_chicle(),
  }
}

// ---- 从右往左 ----
//
// chicle 只会从左往右排。从右往左的网格先把容器的左右内边距、边框和子元素的左右外边距、
// 偏移对调，照常排好，读位置时再在容器里左右翻转：列、自动放置和靠起点的对齐都从右边
// 开始，物理方向的左右（`pl`、`ml`、`left`）含义不变。

///|
/// 登记网格容器时算出要不要镜像，并对调子元素的左右。
fn Window::mirror_grid(
  self : Window,
  style : Style,
  children : Array[LayoutId],
) -> Bool {
  guard style.display is Grid else { return false }
  let direction = match style.grid {
    Some({ direction: Some(direction), .. }) => direction
    _ => LayoutDirection::global(self.app)
  }
  guard direction.is_rtl() else { return false }
  for child in children {
    let node = self.layout_state.next_nodes[child.0]
    let { margin, inset, .. } = node.style
    if margin.left != margin.right || inset.left != inset.right {
      node.style = {
        ..node.style,
        margin: { ..margin, left: margin.right, right: margin.left, },
        inset: { ..inset, left: inset.right, right: inset.left, },
      }
    }
  }
  true
}

// ---- 容器 ----

///|
/// 改网格样式，第一次改时创建。
fn Div::update_grid(self : Div, f : (GridStyle) -> GridStyle) -> Div {
  self.style.grid = Some(f(self.style.grid.unwrap_or(default_grid)))
  self
}

///|
/// 网格布局。子元素按顺序填进格子，默认只有一列；用 `grid_cols` 等定列数。
pub fn Div::grid(self : Div) -> Div {
  self.style.display = Grid
  self
}

///|
/// 等宽的 `count` 列，可以一直缩窄，不被内容撑开（`repeat(count, minmax(0, 1fr))`）。
pub fn Div::grid_cols(self : Div, count : Int32) -> Div {
  self.grid_template_cols([Repeat(count, [MinMax(Fixed(0.0), Fr(1.0))])])
}

///|
/// `count` 列，每列的宽度是内容的最小宽度。文字的最小宽度就是不折行的完整宽度。
pub fn Div::grid_cols_min_content(self : Div, count : Int32) -> Div {
  self.grid_template_cols([Repeat(count, [MinContent])])
}

///|
/// `count` 列，每列的宽度是内容的完整宽度。
pub fn Div::grid_cols_max_content(self : Div, count : Int32) -> Div {
  self.grid_template_cols([Repeat(count, [MaxContent])])
}

///|
/// 每列至少 `min_width` 宽，一行能放几列就放几列，剩下的宽度平分；子元素不够一行时
/// 空着的列照样占位置。容器比 `min_width` 还窄时放一列，会溢出。
pub fn Div::grid_cols_auto_fill(self : Div, min_width : Float) -> Div {
  self.grid_template_cols([AutoFill([MinMax(Fixed(min_width), Fr(1.0))])])
}

///|
/// 同 `grid_cols_auto_fill`，但子元素不够一行时撑满整行。
pub fn Div::grid_cols_auto_fit(self : Div, min_width : Float) -> Div {
  self.grid_template_cols([AutoFit([MinMax(Fixed(min_width), Fr(1.0))])])
}

///|
/// 等高的 `count` 行。
pub fn Div::grid_rows(self : Div, count : Int32) -> Div {
  self.grid_template_rows([Repeat(count, [MinMax(Fixed(0.0), Fr(1.0))])])
}

///|
/// 逐列给出宽度（CSS 的 `grid-template-columns`）。
pub fn Div::grid_template_cols(
  self : Div,
  tracks : ArrayView[GridTrack],
) -> Div {
  self.style.display = Grid
  self.update_grid(g => { ..g, columns: tracks.to_owned(), })
}

///|
/// 逐行给出高度（CSS 的 `grid-template-rows`）。
pub fn Div::grid_template_rows(
  self : Div,
  tracks : ArrayView[GridTrack],
) -> Div {
  self.style.display = Grid
  self.update_grid(g => { ..g, rows: tracks.to_owned(), })
}

///|
/// 模板以外的列的宽度，轮着用（CSS 的 `grid-auto-columns`）。
pub fn Div::grid_auto_cols(self : Div, tracks : ArrayView[GridTrack]) -> Div {
  self.update_grid(g => { ..g, auto_columns: tracks.to_owned(), })
}

///|
/// 模板以外的行的高度，轮着用（CSS 的 `grid-auto-rows`）。没给行模板时每一行都用它。
pub fn Div::grid_auto_rows(self : Div, tracks : ArrayView[GridTrack]) -> Div {
  self.update_grid(g => { ..g, auto_rows: tracks.to_owned(), })
}

///|
/// 逐行填格子（默认）。
pub fn Div::grid_flow_row(self : Div) -> Div {
  self.update_grid(g => { ..g, flow: Rows, })
}

///|
/// 逐列填格子：填满一列再到下一列，列数随子元素增加。
pub fn Div::grid_flow_col(self : Div) -> Div {
  self.update_grid(g => { ..g, flow: Columns, })
}

///|
/// 逐行填，并回头填前面留下的空格子。
pub fn Div::grid_flow_row_dense(self : Div) -> Div {
  self.update_grid(g => { ..g, flow: RowsDense, })
}

///|
/// 逐列填，并回头填前面留下的空格子。
pub fn Div::grid_flow_col_dense(self : Div) -> Div {
  self.update_grid(g => { ..g, flow: ColumnsDense, })
}

///|
/// 列从哪边排起，不跟随应用的布局方向：棋盘、数字键盘、代码表格这类左右不能反的网格
/// 用 `Ltr`。
pub fn Div::grid_direction(self : Div, direction : LayoutDirection) -> Div {
  self.update_grid(g => { ..g, direction: Some(direction), })
}

///|
/// 子元素在自己的格子里靠起点边（从左往右时是左边），宽度按内容。
pub fn Div::justify_items_start(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_items: Some(Start), })
}

///|
/// 子元素在自己的格子里水平居中，宽度按内容。
pub fn Div::justify_items_center(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_items: Some(Center), })
}

///|
/// 子元素在自己的格子里靠终点边，宽度按内容。
pub fn Div::justify_items_end(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_items: Some(End), })
}

///|
/// 子元素撑满格子的宽度（默认）。
pub fn Div::justify_items_stretch(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_items: Some(Stretch), })
}

// ---- 网格里的子元素 ----

///|
fn Div::update_column(self : Div, f : (GridRange) -> GridRange) -> Div {
  self.update_grid(g => { ..g, column: f(g.column), })
}

///|
fn Div::update_row(self : Div, f : (GridRange) -> GridRange) -> Div {
  self.update_grid(g => { ..g, row: f(g.row), })
}

///|
/// 从第几条竖线开始，见 `GridRange`。
pub fn Div::col_start(self : Div, line : Int32) -> Div {
  self.update_column(r => { ..r, start: Some(line), })
}

///|
/// 到第几条竖线为止。
pub fn Div::col_end(self : Div, line : Int32) -> Div {
  self.update_column(r => { ..r, end: Some(line), })
}

///|
/// 横跨 `count` 列；可以和 `col_start` 或 `col_end` 合用。
pub fn Div::col_span(self : Div, count : Int32) -> Div {
  self.update_column(r => { ..r, span: Some(count), })
}

///|
/// 横跨模板里的所有列。
pub fn Div::col_span_full(self : Div) -> Div {
  self.update_column(_ => { start: Some(1), end: Some(-1), span: None, })
}

///|
/// 从第几条横线开始，见 `GridRange`。
pub fn Div::row_start(self : Div, line : Int32) -> Div {
  self.update_row(r => { ..r, start: Some(line), })
}

///|
/// 到第几条横线为止。
pub fn Div::row_end(self : Div, line : Int32) -> Div {
  self.update_row(r => { ..r, end: Some(line), })
}

///|
/// 纵跨 `count` 行；可以和 `row_start` 或 `row_end` 合用。
pub fn Div::row_span(self : Div, count : Int32) -> Div {
  self.update_row(r => { ..r, span: Some(count), })
}

///|
/// 纵跨模板里的所有行。
pub fn Div::row_span_full(self : Div) -> Div {
  self.update_row(_ => { start: Some(1), end: Some(-1), span: None, })
}

///|
/// 在自己的格子里靠起点边，不管容器的 `justify_items`。
pub fn Div::justify_self_start(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_self: Some(Start), })
}

///|
pub fn Div::justify_self_center(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_self: Some(Center), })
}

///|
pub fn Div::justify_self_end(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_self: Some(End), })
}

///|
pub fn Div::justify_self_stretch(self : Div) -> Div {
  self.update_grid(g => { ..g, justify_self: Some(Stretch), })
}
