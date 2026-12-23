// 表格的数据委托和事件，移植自 gpui-kit 的 `table/delegate.rs`（Apache-2.0）：
// 委托提供行列数、列定义和每个单元格的内容，表格负责布局、选择、排序、
// 调宽、虚拟滚动。委托的方法都带 `Context[TableState[Self]]`，可以在里面
// `notify`、发事件。除了行列数、列定义和 `render_td` 之外都有默认实现。

///|
/// 表格的数据委托。
pub(open) trait TableDelegate {
  /// 列数。
  fn columns_count(Self, @ui.App) -> Int32
  /// 行数。
  fn rows_count(Self, @ui.App) -> Int32
  /// 第 `col_ix` 列的定义，只在表格准备或 `refresh` 时调用。
  fn column(Self, Int32, @ui.App) -> Column
  /// 第 `row_ix` 行第 `col_ix` 列的单元格内容，不含表头。
  fn render_td(Self, Int32, Int32, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.AnyElement
  /// 按第 `col_ix` 列排序，`sort` 是点击后的新状态。
  fn perform_sort(
    Self,
    Int32,
    ColumnSort,
    @ui.Window,
    @ui.Context[TableState[Self]],
  ) -> Unit = _
  /// 多列排序（`TableState::multi_sort`）：按这些列的键排序，优先级从高到低；
  /// 空数组表示恢复委托的默认顺序。怎么比较、要不要向远端请求排好的数据由委托决定。
  fn perform_multi_sort(
    Self,
    Array[(String, ColumnSort)],
    @ui.Window,
    @ui.Context[TableState[Self]],
  ) -> Unit = _
  /// 双击第 `col_ix` 列的调宽手柄时调用：返回这一列的内容完整显示需要的宽度，
  /// `None` 表示不动。要量最宽的单元格和表头；表格会加上内边距并夹在 `min_width`、
  /// `max_width` 之间，然后发 `ColumnWidthsChanged`。可排序列的表头里还有排序图标
  /// （0.75 rem 的图标，两侧各 2 像素内边距），量表头时要算上。
  ///
  /// 这是在表格自己的更新里调用的，实现里不要再更新表格实体。默认 `None`。
  fn fit_column(Self, Int32, @ui.Window, @ui.Context[TableState[Self]]) -> Float? = _
  /// 表头行，默认是一个空的 `div`；返回的样式（底色、文字颜色等）会应用到表头行上。
  fn render_header(Self, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.Div = _
  /// 分组表头（可以多层）。默认没有。
  fn group_headers(Self, @ui.App) -> Array[Array[ColumnGroup]]? = _
  /// 分组表头的单元格：参数是标签、跨的列数和像素宽度。
  fn render_group_th(
    Self,
    String,
    Int32,
    Float,
    @ui.Window,
    @ui.Context[TableState[Self]],
  ) -> @ui.AnyElement = _
  /// 覆盖某一列整个表头单元格（含内边距、排序控件和调宽区域）的底色；
  /// `None` 沿用表头行的底色。
  fn th_bg(Self, Int32, @ui.App) -> @scene.Background? = _
  /// 表头单元格的内容，默认是列名。要填满整个单元格用 `th_bg`。
  fn render_th(Self, Int32, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.AnyElement = _
  /// 数据行本身，默认是一个有编号的空 `div`；返回的样式会应用到这一行上，
  /// 也可以在上面加自己的事件。
  fn render_tr(Self, Int32, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.Div = _
  /// 在第 `row_ix` 行上右键时弹出的菜单：拿到一个空菜单，加上菜单项再交回来
  /// （和 gpui-kit 一样）。默认原样交回，空菜单不显示。点在表头、表体下面的
  /// 空白处时不会调用；单元格选择模式下右键点单元格由 `RightClickedCell` 事件
  /// 处理，也不会调用。菜单由 `ContextMenu` 开在鼠标位置，点外面或按 Esc 关闭。
  fn context_menu(
    Self,
    Int32,
    PopupMenu,
    @ui.Window,
    @ui.Context[TableState[Self]],
  ) -> PopupMenu = _
  /// 读屏用：第 `row_ix` 行第 `col_ix` 列的文字，一般是 `render_td` 画的文字。
  /// 默认 `None`。
  fn cell_label(Self, Int32, Int32, @ui.App) -> String? = _
  /// 读屏用：第 `row_ix` 行的名字，默认是各单元格 `cell_label` 用逗号连起来，
  /// 都没有时为 `None`。
  fn row_label(Self, Int32, @ui.App) -> String? = _
  /// 把第 `col_ix` 列移到 `to_ix`，委托自己的列表也要跟着移：
  /// `let col = columns.remove(col_ix); columns.insert(to_ix, col)`。
  fn move_column(Self, Int32, Int32, @ui.Window, @ui.Context[TableState[Self]]) -> Unit = _
  /// 没有数据时显示的内容，默认是一个收件箱图标。
  fn render_empty(Self, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.AnyElement = _
  /// 为真时显示加载中的样子。
  fn loading(Self, @ui.App) -> Bool = _
  /// 加载中显示的内容，默认是骨架屏；`Size` 是表格的尺寸。
  fn render_loading(Self, Size, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.AnyElement = _
  /// 为真时，滚到底部附近会调用 `load_more`。
  fn has_more(Self, @ui.App) -> Bool = _
  /// 离底部还剩几行时触发 `load_more`，要比第一次加载的行数小。默认 20。
  fn load_more_threshold(Self) -> Int32 = _
  /// 加载更多。表格接近底部时一直会调用，委托要自己判断还有没有数据、有没有
  /// 正在加载。
  fn load_more(Self, @ui.Window, @ui.Context[TableState[Self]]) -> Unit = _
  /// 最后一个空列的宽度，滚到最右时右边留出的空白。默认 0.75 rem。
  /// 改了 `render_last_empty_col` 的宽度时这里也要跟着改。
  fn last_empty_col_width(Self) -> Float = _
  /// 最后一个空列的内容，默认是空白。
  fn render_last_empty_col(Self, @ui.Window, @ui.Context[TableState[Self]]) -> @ui.AnyElement = _
  /// 可见行范围变了时调用，范围是表格的行下标（半开区间），不含冻结的行，
  /// 不会超过行数；没有行时是 `(0, 0)`。调用很频繁，实现要快；可以用来只更新
  /// 看得见的行（在后台任务里）。
  fn visible_rows_changed(
    Self,
    (Int32, Int32),
    @ui.Window,
    @ui.Context[TableState[Self]],
  ) -> Unit = _
  /// 可见列范围变了时调用（半开区间，只含横向滚动的列）。
  fn visible_columns_changed(
    Self,
    (Int32, Int32),
    @ui.Window,
    @ui.Context[TableState[Self]],
  ) -> Unit = _
  /// 导出用：单元格的文字（比如导出 CSV）。默认空串。
  fn cell_text(Self, Int32, Int32, @ui.App) -> String = _
}

///|
impl TableDelegate with fn perform_sort(_self, _col_ix, _sort, _window, _cx) {
  ()
}

///|
impl TableDelegate with fn perform_multi_sort(_self, _columns, _window, _cx) {
  ()
}

///|
impl TableDelegate with fn fit_column(_self, _col_ix, _window, _cx) {
  None
}

///|
impl TableDelegate with fn render_header(_self, _window, _cx) {
  @ui.div().id("header")
}

///|
impl TableDelegate with fn group_headers(_self, _app) {
  None
}

///|
impl TableDelegate with fn render_group_th(
  _self,
  label,
  _col_span,
  width,
  _window,
  _cx,
) {
  @ui.div()
  .w(width)
  .h_full()
  .flex_none()
  .flex()
  .items_center()
  .justify_center()
  .border_r(1.0)
  .border_color(Theme::global().colors.border)
  .child(label)
  .into_any()
}

///|
impl TableDelegate with fn th_bg(_self, _col_ix, _app) {
  None
}

///|
impl TableDelegate with fn render_th(self, col_ix, _window, cx) {
  let column = TableDelegate::column(self, col_ix, cx.app())
  @ui.div().w_full().child(column.name).into_any()
}

///|
impl TableDelegate with fn render_tr(_self, row_ix, _window, _cx) {
  @ui.div().id("row-\{row_ix}")
}

///|
impl TableDelegate with fn context_menu(_self, _row_ix, menu, _window, _cx) {
  menu
}

///|
impl TableDelegate with fn cell_label(_self, _row_ix, _col_ix, _app) {
  None
}

///|
impl TableDelegate with fn row_label(self, row_ix, app) {
  let mut label = ""
  for col_ix in 0..<TableDelegate::columns_count(self, app) {
    if TableDelegate::cell_label(self, row_ix, col_ix, app) is Some(text) &&
      text != "" {
      label = if label == "" { text } else { label + ", " + text }
    }
  }
  if label == "" {
    None
  } else {
    Some(label)
  }
}

///|
impl TableDelegate with fn move_column(_self, _col_ix, _to_ix, _window, _cx) {
  ()
}

///|
impl TableDelegate with fn render_empty(_self, _window, _cx) {
  h_flex()
  .size_full()
  .justify_center()
  .text_color(Theme::global().colors.muted_foreground.opacity(0.6))
  .child(@icons.icon(Inbox).size(rem(3.0)).decorative())
  .into_any()
}

///|
impl TableDelegate with fn loading(_self, _app) {
  false
}

///|
impl TableDelegate with fn render_loading(_self, size, _window, _cx) {
  @ui.component(TableLoading::new().size(size))
}

///|
impl TableDelegate with fn has_more(_self, _app) {
  false
}

///|
impl TableDelegate with fn load_more_threshold(_self) {
  20
}

///|
impl TableDelegate with fn load_more(_self, _window, _cx) {
  ()
}

///|
impl TableDelegate with fn last_empty_col_width(_self) {
  rem(0.75)
}

///|
impl TableDelegate with fn render_last_empty_col(self, _window, _cx) {
  h_flex()
  .w(TableDelegate::last_empty_col_width(self))
  .h_full()
  .flex_none()
  .into_any()
}

///|
impl TableDelegate with fn visible_rows_changed(_self, _range, _window, _cx) {
  ()
}

///|
impl TableDelegate with fn visible_columns_changed(_self, _range, _window, _cx) {
  ()
}

///|
impl TableDelegate with fn cell_text(_self, _row_ix, _col_ix, _app) {
  ""
}

///|
/// 表格的事件，通过 `TableState::events` 订阅。
#derive(Eq, Debug)
pub(all) enum TableEvent {
  /// 单击或用键盘移到某一行
  SelectRow(Int32)
  /// 双击某一行
  DoubleClickedRow(Int32)
  /// 选中某一列
  SelectColumn(Int32)
  /// 选中某个单元格（点击或键盘移到），参数是行、列
  SelectCell(Int32, Int32)
  /// 双击某个单元格，参数是行、列
  DoubleClickedCell(Int32, Int32)
  /// 列宽变了（拖动结束或双击适配），参数是全部列的新宽度
  ColumnWidthsChanged(Array[Float])
  /// 一列被移动：原来的下标、新的下标
  MoveColumn(Int32, Int32)
  /// 右键点了某一行；点在空白处是 `None`
  RightClickedRow(Int32?)
  /// 右键点了某个单元格（单元格选择模式），参数是行、列
  RightClickedCell(Int32, Int32)
  /// 选择被清除
  ClearSelection
}

///|
/// 表格当前的选择。
#derive(Eq, Debug)
pub(all) enum TableSelection {
  /// 什么也没选
  NoSelection
  /// 选中一行
  Row(Int32)
  /// 选中一列
  Column(Int32)
  /// 选中一个单元格：行、列
  Cell(Int32, Int32)
}

///|
/// 可见的行范围和列范围（半开区间）。
pub struct TableVisibleRange {
  priv mut rows : (Int32, Int32)
  priv mut cols : (Int32, Int32)
}

///|
/// 可见的可滚动行（表格的行下标），冻结的行另算。
pub fn TableVisibleRange::rows(self : TableVisibleRange) -> (Int32, Int32) {
  self.rows
}

///|
/// 可见的横向滚动列。
pub fn TableVisibleRange::cols(self : TableVisibleRange) -> (Int32, Int32) {
  self.cols
}
