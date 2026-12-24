// 表格的列定义，移植自 gpui-kit 的 `table/column.rs`（Apache-2.0）：
// 列的宽度、对齐、排序、固定、是否可调宽、可移动、可选中。

///|
/// 固定列贴在表格哪一侧：横向滚动时固定列不动。
#derive(Eq, Debug)
pub(all) enum ColumnFixed {
  /// 贴左侧，必须是最前面的几列
  Left
  /// 贴右侧，必须是最后面的几列
  Right
}

///|
/// 列的排序状态。
#derive(Eq, Debug)
pub(all) enum ColumnSort {
  /// 可以排序，但当前没按它排
  Default
  /// 升序
  Ascending
  /// 降序
  Descending
}

///|
/// 表格的一列，用来初始化表格的列。
pub(all) struct Column {
  /// 列的唯一标识，一般与数据源里的字段名一致
  key : String
  /// 表头显示的名字
  name : String
  /// 文字对齐
  mut align : @ui.TextAlign
  /// 排序状态；`None` 表示这一列不能排序
  mut sort : ColumnSort?
  /// 单元格的内边距；`None` 用表格尺寸对应的默认值
  mut paddings : @scene.Edges?
  /// 列宽（逻辑像素）
  mut width : Float
  /// 固定在哪一侧。左固定列必须排在最前，右固定列必须排在最后
  mut fixed : ColumnFixed?
  /// 能否拖动表头右缘调整列宽
  mut resizable : Bool
  /// 能否拖动表头调整列的位置
  mut movable : Bool
  /// 能否选中：列选择模式下整列能被选中，单元格选择模式下这一列的单元格能被选中。
  /// 操作列（按钮、复选框）适合设为 `false`
  mut selectable : Bool
  /// 调整列宽时的最小宽度
  mut min_width : Float
  /// 调整列宽时的最大宽度
  mut max_width : Float
}

///|
/// 新建一列：宽 100，左对齐，不能排序，可调宽、可移动、可选中，调宽范围 20 到 1200。
pub fn Column::new(key : String, name : String) -> Column {
  {
    key,
    name,
    align: Left,
    sort: None,
    paddings: None,
    width: 100.0,
    fixed: None,
    resizable: true,
    movable: true,
    selectable: true,
    min_width: 20.0,
    max_width: 1200.0,
  }
}

///|
/// 指定排序状态。
pub fn Column::sort(self : Column, sort : ColumnSort) -> Column {
  self.sort = Some(sort)
  self
}

///|
/// 能排序，当前没按它排。
pub fn Column::sortable(self : Column) -> Column {
  self.sort = Some(Default)
  self
}

///|
/// 能排序，当前是升序。
pub fn Column::ascending(self : Column) -> Column {
  self.sort = Some(Ascending)
  self
}

///|
/// 能排序，当前是降序。
pub fn Column::descending(self : Column) -> Column {
  self.sort = Some(Descending)
  self
}

///|
/// 表头和单元格里的文字居中。表格只对齐文字：自己排版的单元格（比如一个
/// flex 行）要自己对齐。
pub fn Column::text_center(self : Column) -> Column {
  self.align = Center
  self
}

///|
/// 表头和单元格里的文字靠右，默认靠左。
pub fn Column::text_right(self : Column) -> Column {
  self.align = Right
  self
}

///|
/// 单元格的内边距。
pub fn Column::paddings(self : Column, paddings : @scene.Edges) -> Column {
  self.paddings = Some(paddings)
  self
}

///|
/// 单元格不留内边距。
pub fn Column::p_0(self : Column) -> Column {
  self.paddings = Some(@scene.Edges::all(0.0))
  self
}

///|
/// 列宽，默认 100。
pub fn Column::width(self : Column, width : Float) -> Column {
  self.width = width
  self
}

///|
pub fn Column::fixed(self : Column, fixed : ColumnFixed) -> Column {
  self.fixed = Some(fixed)
  self
}

///|
pub fn Column::fixed_left(self : Column) -> Column {
  self.fixed = Some(Left)
  self
}

///|
/// 固定在右侧；右固定列必须是表格的最后几列。
pub fn Column::fixed_right(self : Column) -> Column {
  self.fixed = Some(Right)
  self
}

///|
pub fn Column::resizable(self : Column, resizable : Bool) -> Column {
  self.resizable = resizable
  self
}

///|
pub fn Column::movable(self : Column, movable : Bool) -> Column {
  self.movable = movable
  self
}

///|
pub fn Column::selectable(self : Column, selectable : Bool) -> Column {
  self.selectable = selectable
  self
}

///|
/// 最小宽度，默认 20；当前宽度比它小时把宽度抬到它。
pub fn Column::min_width(self : Column, min_width : Float) -> Column {
  self.min_width = min_width
  if self.width < min_width {
    self.width = min_width
  }
  self
}

///|
/// 调整列宽时的最大宽度，默认 1200：保护拖动时不会把列拖得过宽，要更宽的
/// 列自己设更大的值。它不限制之后用 `width` 给的初始宽度；当前宽度比它大时
/// 把宽度压到它。
pub fn Column::max_width(self : Column, max_width : Float) -> Column {
  self.max_width = max_width
  if self.width > max_width {
    self.width = max_width
  }
  self
}

///|
/// 列分组：在一组列的上方用一个表头跨几列显示。
pub(all) struct ColumnGroup {
  label : String
  span : Int32
}

///|
pub fn ColumnGroup::new(label : String, span : Int32) -> ColumnGroup {
  { label, span, }
}

///|
/// 表格单元格的内边距，按表格尺寸取（上下，左右）。
pub fn Size::table_cell_padding(self : Size) -> @scene.Edges {
  match self {
    XSmall => { top: 2.0, right: 4.0, bottom: 2.0, left: 4.0, }
    Small => { top: 3.0, right: 6.0, bottom: 3.0, left: 6.0, }
    Large => { top: 8.0, right: 12.0, bottom: 8.0, left: 12.0, }
    _ => { top: 4.0, right: 8.0, bottom: 4.0, left: 8.0, }
  }
}

///|
/// 表格单元格文字的行高。
fn Size::table_line_height(self : Size) -> Float {
  match self {
    XSmall => rem(1.0)
    Large => rem(1.5)
    _ => rem(1.25)
  }
}

///|
/// 给元素套上表格单元格的字号和内边距。
fn table_cell_size(element : @ui.Div, size : Size) -> @ui.Div {
  let padding = size.table_cell_padding()
  let line = size.table_line_height()
  let element = match size {
    XSmall => element.text_size(rem(0.75)).line_height(line)
    Small | Medium => element.text_size(rem(0.875)).line_height(line)
    Large => element.text_size(rem(1.0)).line_height(line)
    Px(_) => element
  }
  element.pl(padding.left).pr(padding.right).pt(padding.top).pb(padding.bottom)
}
