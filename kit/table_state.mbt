// 数据表格的状态，移植自 gpui-kit 的 `table/state.rs`（Apache-2.0）：列、选择
// （行、列、单元格三种模式）、排序、调宽、移动列、横纵向滚动、冻结行、键盘
// 导航、加载更多。渲染见 `table_render.mbt`，用 `DataTable` 画出来。
//
// 状态是一个实体：`app.new_entity(cx => TableState::new(delegate, cx))`，
// 数据由委托（`TableDelegate`）提供，事件从 `TableState::events` 订阅。
// 与 gpui-kit 的不同：滚动偏移存在状态里（框架的 `ScrollHandle` 只有纵向），
// 都用正数表示已经滚过的距离。纵向的滚轮由表体的 `ScrollBounce` 接管，滚到头
// 回弹（`scroll_bounce.mbt`）；Shift + 竖向滚轮拨成横向，由表格自己处理。

///|
#derive(Eq)
priv enum SelectionMode {
  Column
  Row
  Cell
}

///|
/// 滚动到某一行时放在哪里：行不完全可见时，`Top` 把它的上边贴着可视区域
/// 上沿，`Bottom` 贴着下沿，`Center` 放中间；完全可见时不动。
priv enum ScrollStrategy {
  Top
  Bottom
  Center
}

///|
/// 一列的运行时信息：列定义，加上调宽后的实际宽度。
priv struct ColGroup {
  column : Column
  mut width : Float
}

///|
/// 表头里的一格：叶子列的表头或分组表头。
priv struct HeaderCell {
  label : String
  width : Float
  col_span : Int32
  is_leaf : Bool
  leaf_col_ix : Int32?
  start_leaf_col_ix : Int32
}

///|
/// 调宽手柄上按下时的位置和那时的列宽。
priv struct ResizeOrigin {
  x : Float
  width : Float
}

///|
/// 一帧里各数据行共用的横向滚动列（gpui-kit 的 `VisibleBodyCols`）：第一个预绘制
/// 的数据行算出来，其余的行沿用。
priv struct VisibleBodyCols {
  /// 全部横向滚动的列（绝对下标，左固定列之后、右固定列之前）
  scrollable : (Int32, Int32)
  /// 其中这一帧要画的列（绝对下标）
  visible : (Int32, Int32)
  /// 和表头共用的横向滚动偏移
  scroll_x : Float
}

///|
/// 调宽的拖动载荷：哪张表格（实体编号）的哪一列，与 gpui-kit 的 `ResizeColumn`
/// 相同。拖动期间值在 `col_resize` 里。
priv struct ResizeCol {
  table : Int32
  ix : Int32
}

///|
let col_resize : @ui.DragType[ResizeCol] = @ui.DragType::new()

///|
/// 换位的拖动载荷：哪张表格的哪一列，列名和列宽给预览卡片用，与 gpui-kit 的
/// `DragColumn` 相同。拖动期间值在 `col_reorder` 里。
priv struct DragColumn {
  table : Int32
  col_ix : Int32
  name : String
  width : Float
}

///|
let col_reorder : @ui.DragType[DragColumn] = @ui.DragType::new()

///|
/// `DataTable` 的选项，渲染时写进状态。
priv struct TableOptions {
  mut scroll_bounce : Bool?
  mut scrollbar_visible : (Bool, Bool)
  mut scrollbar_mode : ScrollbarMode?
  mut stripe : Bool
  mut bordered : Bool
  mut fixed_cols_border : Bool
  mut size : Size
  mut header_row_height : Float?
}

///|
fn TableOptions::new() -> TableOptions {
  {
    scroll_bounce: None,
    scrollbar_visible: (true, true),
    scrollbar_mode: None,
    stripe: false,
    bordered: true,
    fixed_cols_border: true,
    size: Medium,
    header_row_height: None,
  }
}

///|
/// 数据表格的状态。
pub struct TableState[D] {
  priv focus_handle : @ui.FocusHandle
  priv delegate : D
  priv events : @ui.EventEmitter[TableEvent]
  priv mut options : TableOptions
  /// 表格的位置和大小，上一帧绘制时量出（窗口坐标）
  priv mut bounds : @scene.Bounds
  /// 一行文字随文字倍数多占的高度，见 `TableState::update_text_growth`
  priv mut text_growth : Float
  priv mut col_groups : Array[ColGroup]
  /// 各列宽度的前缀和（长度是列数加一，从 0 开始）
  priv mut col_origins : Array[Float]
  priv mut header_layout : Array[Array[HeaderCell]]
  priv mut loop_selection : Bool
  priv mut col_selectable : Bool
  priv mut row_selectable : Bool
  priv mut select_on_modifier_click : Bool
  priv mut cell_selectable : Bool
  priv mut row_header : Bool
  priv mut sortable : Bool
  priv mut sort_columns : Array[(String, ColumnSort)]?
  priv mut col_resizable : Bool
  priv mut col_movable : Bool
  priv mut col_fixed : Bool
  priv mut frozen_rows : Int32
  priv mut pending_scroll_to_row : (Int32, ScrollStrategy)?
  priv mut pending_scroll_to_col : Int32?
  /// 可滚动列已经向左滚过的距离：和 gpui-kit 的 `horizontal_scroll_handle` 一样用
  /// 框架的滚动句柄，表头的滚动区域靠它滚，表体的单元格在预绘制时读它的偏移
  priv h_scroll : @ui.ScrollHandle
  /// 可滚动行已经向上滚过的距离：表体的虚拟列表（`uniform_list`）的滚动句柄，
  /// 和 gpui-kit 的 `vertical_scroll_handle` 一样；各行单独布局的布局树也存在它里面
  priv v_scroll : @ui.ScrollHandle
  /// 数据行里横向滚动的单元格各自单独布局的布局树，按 (行, 列)
  priv cell_roots : @ui.LayoutRoots[(Int32, Int32)]
  /// 表头里横向滚动的叶子列各自单独布局的布局树，按列
  priv head_roots : @ui.LayoutRoots[Int32]
  /// 这一帧要画的横向滚动列：第一个预绘制的数据行算出来，其余的行沿用；每帧
  /// 预绘制开始时清掉（gpui-kit 的 `visible_body_cols`）
  priv mut visible_body_cols : VisibleBodyCols?
  priv mut selected_row : Int32?
  priv mut selection_mode : SelectionMode
  priv mut right_clicked_row : Int32?
  priv mut right_clicked_cell : (Int32, Int32)?
  priv mut selected_col : Int32?
  priv mut selected_cell : (Int32, Int32)?
  priv mut resizing_col : Int32?
  priv mut resize_origin : ResizeOrigin?
  /// 刚被双击适配过的列：双击的第二次按下也会开始拖动，会把适配好的边缘拖回
  /// 鼠标下，所以在下一次单击之前忽略这一列上的调宽拖动
  priv mut fitted_col : Int32?
  /// 拖动表头时的插入位置（0 到列数）：松开时被拖的列插到第 `gap - 1` 和
  /// 第 `gap` 列之间
  priv mut col_drag_gap : Int32?
  priv visible_range : TableVisibleRange
  priv v_scrollbar : TableScrollbarState
  priv h_scrollbar : TableScrollbarState
  priv mut load_more_task : @ui.Timer?
}

///|
fn floor_int(x : Float) -> Int32 {
  x.to_double().floor().to_int()
}

///|
/// 新建表格状态。选项用链式方法设置：`TableState::new(delegate, cx).cell_selectable(true)`。
pub fn[D : TableDelegate] TableState::new(
  delegate : D,
  cx : @ui.Context[TableState[D]],
) -> TableState[D] {
  let this : TableState[D] = {
    focus_handle: cx.focus_handle().tab_stop(true),
    delegate,
    events: @ui.EventEmitter::new(),
    options: TableOptions::new(),
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    text_growth: 0.0,
    col_groups: [],
    col_origins: [0.0],
    header_layout: [],
    loop_selection: true,
    col_selectable: true,
    row_selectable: true,
    select_on_modifier_click: true,
    cell_selectable: false,
    row_header: true,
    sortable: true,
    sort_columns: None,
    col_resizable: true,
    col_movable: true,
    col_fixed: true,
    frozen_rows: 0,
    pending_scroll_to_row: None,
    pending_scroll_to_col: None,
    h_scroll: @ui.ScrollHandle::new(),
    v_scroll: @ui.ScrollHandle::new(),
    cell_roots: @ui.LayoutRoots::new(),
    head_roots: @ui.LayoutRoots::new(),
    visible_body_cols: None,
    selected_row: None,
    selection_mode: Row,
    right_clicked_row: None,
    right_clicked_cell: None,
    selected_col: None,
    selected_cell: None,
    resizing_col: None,
    resize_origin: None,
    fitted_col: None,
    col_drag_gap: None,
    visible_range: { rows: (0, 0), cols: (0, 0), },
    v_scrollbar: TableScrollbarState::new(),
    h_scrollbar: TableScrollbarState::new(),
    load_more_task: None,
  }
  this.prepare_col_groups(cx.app())
  this
}

///|
/// 委托。
pub fn[D] TableState::delegate(self : TableState[D]) -> D {
  self.delegate
}

///|
/// 表格的事件，用 `events().subscribe(...)` 或 `cx.subscribe(...)` 订阅。
pub fn[D] TableState::events(
  self : TableState[D],
) -> @ui.EventEmitter[TableEvent] {
  self.events
}

///|
/// 表格的焦点句柄：聚焦后键盘才能操作表格。
pub fn[D] TableState::focus_handle(self : TableState[D]) -> @ui.FocusHandle {
  self.focus_handle
}

///|
/// 选择到头时是否绕到另一头，默认是。
pub fn[D] TableState::loop_selection(
  self : TableState[D],
  loop_selection : Bool,
) -> TableState[D] {
  self.loop_selection = loop_selection
  self
}

///|
/// 列能否移动，默认能（还要列自己的 `movable`）。
pub fn[D] TableState::col_movable(
  self : TableState[D],
  col_movable : Bool,
) -> TableState[D] {
  self.col_movable = col_movable
  self
}

///|
/// 列能否调宽，默认能（还要列自己的 `resizable`）。
pub fn[D] TableState::col_resizable(
  self : TableState[D],
  col_resizable : Bool,
) -> TableState[D] {
  self.col_resizable = col_resizable
  self
}

///|
/// 能否排序，默认能（列要有 `sort`）。
pub fn[D] TableState::sortable(
  self : TableState[D],
  sortable : Bool,
) -> TableState[D] {
  self.sortable = sortable
  self
}

///|
/// 是否启用固定列，默认启用。
pub fn[D] TableState::col_fixed(
  self : TableState[D],
  col_fixed : Bool,
) -> TableState[D] {
  self.col_fixed = col_fixed
  self
}

///|
/// 多列排序：按住 Shift 点排序图标可以加入、改变或取消次要排序而不清掉其他列；
/// 直接点击则替换整个排序。初始已排序的列按从左到右排优先级。排序结果通过
/// `TableDelegate::perform_multi_sort` 交给委托。默认是单列排序。
pub fn[D] TableState::multi_sort(
  self : TableState[D],
  enabled : Bool,
) -> TableState[D] {
  self.sort_columns = if enabled {
    let columns = []
    for group in self.col_groups {
      if group.column.sort is Some(sort) && sort != ColumnSort::Default {
        columns.push((group.column.key, sort))
      }
    }
    Some(columns)
  } else {
    None
  }
  self
}

///|
/// 能否选中行，默认能。
pub fn[D] TableState::row_selectable(
  self : TableState[D],
  row_selectable : Bool,
) -> TableState[D] {
  self.row_selectable = row_selectable
  self
}

///|
/// 按住辅助键（macOS 的 ⌘，其他系统的 Ctrl）或 Shift 点行时是否选中这一行，
/// 默认是。委托自己管多选、自己处理这些点击时设为 `false`：表格不会再把
/// 委托刚取消选中的行选上。
pub fn[D] TableState::select_on_modifier_click(
  self : TableState[D],
  select_on_modifier_click : Bool,
) -> TableState[D] {
  self.select_on_modifier_click = select_on_modifier_click
  self
}

///|
/// 能否选中列，默认能。
pub fn[D] TableState::col_selectable(
  self : TableState[D],
  col_selectable : Bool,
) -> TableState[D] {
  self.col_selectable = col_selectable
  self
}

///|
/// 是否启用单元格选择，默认否。启用后：点击选中单元格，左边多出一列行首用来
/// 选整行（`row_header` 可以隐藏它），方向键在单元格间移动，并且有单元格的
/// 右键和双击事件。
pub fn[D] TableState::cell_selectable(
  self : TableState[D],
  cell_selectable : Bool,
) -> TableState[D] {
  self.cell_selectable = cell_selectable
  self
}

///|
/// 单元格选择模式下是否显示行首列，默认显示；不开启单元格选择时没有行首列。
/// 隐藏后再点一下已选中的单元格会升级成选中整行（需要 `row_selectable`）。
pub fn[D] TableState::row_header(
  self : TableState[D],
  row_header : Bool,
) -> TableState[D] {
  self.row_header = row_header
  self
}

///|
/// 表头下面最多固定几行数据，滚动时不动。视口变矮时可滚动的行变多，保证所有行
/// 都能到达。默认 0。
pub fn[D] TableState::frozen_rows(
  self : TableState[D],
  count : Int32,
) -> TableState[D] {
  self.frozen_rows = count
  self
}

///|
/// 改变最多冻结的行数。
pub fn[D] TableState::set_frozen_rows(
  self : TableState[D],
  count : Int32,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if self.frozen_rows != count {
    self.frozen_rows = count
    cx.notify()
  }
}

///|
/// 当前在已布局的视口里实际冻结了几行。改了窗口大小、表头或行高之后要重新查。
pub fn[D : TableDelegate] TableState::frozen_row_count(
  self : TableState[D],
  app : @ui.App,
) -> Int32 {
  if self.frozen_rows == 0 {
    return 0
  }
  self.frozen_row_count_for(self.delegate.rows_count(app), self.bounds.height)
}

///|
fn[D] TableState::frozen_row_count_for(
  self : TableState[D],
  rows_count : Int32,
  height : Float,
) -> Int32 {
  if self.frozen_rows == 0 {
    return 0
  }
  let row_height = self.row_height()
  let body_height = (height - self.header_band_height()).max(0.0)
  let capacity = floor_int(body_height / row_height)
  let available = if rows_count > capacity {
    (capacity - 1).max(0)
  } else {
    capacity
  }
  self.frozen_rows.min(rows_count).min(available)
}

// ---- 尺寸 ----

///|
/// 数据行的高度，文字放大时跟着长。
fn[D] TableState::row_height(self : TableState[D]) -> Float {
  self.options.size.table_row_height() + self.text_growth
}

///|
/// 每次渲染时按文字倍数更新行高，之后的命中、滚动、键盘翻页都按它算。行高变了滚动
/// 位置按比例换算，看着的行不动。
fn[D] TableState::update_text_growth(
  self : TableState[D],
  window : @ui.Window,
) -> Unit {
  let growth = text_growth(window, self.options.size.table_line_height())
  if growth != self.text_growth {
    let before = self.row_height()
    self.text_growth = growth
    self.set_scroll_y(self.scroll_y() * self.row_height() / before)
  }
}

///|
/// 一行表头的高度：没单独设置时与数据行一样高；设置的是标准字号下的高度。
fn[D] TableState::header_row_height(self : TableState[D]) -> Float {
  match self.options.header_row_height {
    Some(height) => height + self.text_growth
    None => self.row_height()
  }
}

///|
/// 整个表头（含分组行）的高度；没有布局时也留一行。
fn[D] TableState::header_band_height(self : TableState[D]) -> Float {
  self.header_row_height() * Float::from_int(self.header_layout.length().max(1))
}

///|
/// 单元格选择模式下的行首列宽度。
fn[D] TableState::row_header_width(self : TableState[D]) -> Float {
  if self.cell_selectable && self.row_header {
    rem(0.75)
  } else {
    0.0
  }
}

///|
fn[D] TableState::fixed_cols_count(
  self : TableState[D],
  side : ColumnFixed,
) -> Int32 {
  if !self.col_fixed {
    return 0
  }
  let mut count = 0
  for group in self.col_groups {
    if group.column.fixed == Some(side) {
      count += 1
    }
  }
  count
}

///|
/// 夹在左右固定列之间、横向滚动的列：左固定列是最前面的几列，右固定列是
/// 最后面的几列，中间就是它们。半开区间。
fn[D] TableState::scrollable_cols(self : TableState[D]) -> (Int32, Int32) {
  let total = self.col_groups.length()
  let left = self.fixed_cols_count(Left).min(total)
  let right = self.fixed_cols_count(Right).min(total - left)
  (left, total - right)
}

///|
/// 第 `col_ix` 列固定在哪一侧；滚动的列是 `None`。
fn[D] TableState::col_fixed_side(
  self : TableState[D],
  col_ix : Int32,
) -> ColumnFixed? {
  let (start, end) = self.scrollable_cols()
  if col_ix < start {
    Some(ColumnFixed::Left)
  } else if col_ix >= end {
    Some(ColumnFixed::Right)
  } else {
    None
  }
}

///|
fn[D] TableState::fixed_left_width(self : TableState[D]) -> Float {
  let (start, _) = self.scrollable_cols()
  self.col_origins[start]
}

///|
fn[D] TableState::fixed_right_width(self : TableState[D]) -> Float {
  let (_, end) = self.scrollable_cols()
  self.col_origins[self.col_groups.length()] - self.col_origins[end]
}

///|
/// 横向滚动区域的可视宽度：表格宽度减去行首列和左右固定列。表格还没量出大小
/// 时用窗口宽度估计。
fn[D] TableState::viewport_width(
  self : TableState[D],
  window : @ui.Window,
) -> Float {
  let width = if self.bounds.width > 0.0 {
    self.bounds.width
  } else {
    window.viewport_size().0
  }
  (width -
  self.row_header_width() -
  self.fixed_left_width() -
  self.fixed_right_width()).max(0.0)
}

///|
/// 横向滚动区域的内容宽度：滚动列的宽度之和加上最后的空白列。
fn[D : TableDelegate] TableState::scrollable_content_width(
  self : TableState[D],
) -> Float {
  let (start, end) = self.scrollable_cols()
  self.col_origins[end] -
  self.col_origins[start] +
  self.delegate.last_empty_col_width()
}

///|
/// 横向最多能滚多远。
fn[D : TableDelegate] TableState::max_scroll_x(
  self : TableState[D],
  window : @ui.Window,
) -> Float {
  (self.scrollable_content_width() - self.viewport_width(window)).max(0.0)
}

///|
/// 冻结行占的高度。
fn[D : TableDelegate] TableState::frozen_height(
  self : TableState[D],
  app : @ui.App,
) -> Float {
  self.row_height() * Float::from_int(self.frozen_row_count(app))
}

///|
/// 可滚动的数据行的可视高度：表格高度减去表头和冻结行；表格还没量出大小时
/// 用窗口高度估计。
fn[D : TableDelegate] TableState::body_height(
  self : TableState[D],
  window : @ui.Window,
  app : @ui.App,
) -> Float {
  let height = if self.bounds.height > 0.0 {
    self.bounds.height
  } else {
    window.viewport_size().1
  }
  (height - self.header_band_height() - self.frozen_height(app)).max(0.0)
}

///|
/// 纵向最多能滚多远。
fn[D : TableDelegate] TableState::max_scroll_y(
  self : TableState[D],
  window : @ui.Window,
  app : @ui.App,
) -> Float {
  let rows = self.delegate.rows_count(app) - self.frozen_row_count(app)
  (Float::from_int(rows.max(0)) * self.row_height() -
  self.body_height(window, app)).max(0.0)
}

///|
/// 把滚动偏移收回范围内（列变窄、行变少、视口变大之后）。
fn[D : TableDelegate] TableState::clamp_scroll(
  self : TableState[D],
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  self.set_scroll_x(
    self.scroll_x().clamp(min=0.0, max=self.max_scroll_x(window)),
  )
  self.set_scroll_y(
    self.scroll_y().clamp(min=0.0, max=self.max_scroll_y(window, app)),
  )
}

///|
/// 横向、纵向已经滚过的距离。
pub fn[D] TableState::scroll_offset(self : TableState[D]) -> (Float, Float) {
  (self.scroll_x(), self.scroll_y())
}

///|
/// 可滚动列向左滚过的距离（滚动句柄上的横向偏移）。
fn[D] TableState::scroll_x(self : TableState[D]) -> Float {
  self.h_scroll.offset_x()
}

///|
/// 横向滚到 `offset`；超出范围的部分框架在下一次布局时收回。
fn[D] TableState::set_scroll_x(self : TableState[D], offset : Float) -> Unit {
  self.h_scroll.scroll_to_x(offset)
}

///|
/// 可滚动行向上滚过的距离（表体虚拟列表的滚动句柄上的偏移）。
fn[D] TableState::scroll_y(self : TableState[D]) -> Float {
  self.v_scroll.offset()
}

///|
/// 纵向滚到 `offset`；超出范围的部分虚拟列表在下一次预绘制时收回。
fn[D] TableState::set_scroll_y(self : TableState[D], offset : Float) -> Unit {
  self.v_scroll.scroll_to(offset)
}

///|
/// 表格上次绘制时的位置和大小（窗口坐标）。
pub fn[D] TableState::bounds(self : TableState[D]) -> @scene.Bounds {
  self.bounds
}

// ---- 滚动 ----

///|
/// 把可滚动区域里第 `index` 行（从冻结行之后数起）滚进可视区域。
fn[D : TableDelegate] TableState::scroll_item_into_view(
  self : TableState[D],
  index : Int32,
  strategy : ScrollStrategy,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let row_height = self.row_height()
  let top = Float::from_int(index) * row_height
  let bottom = top + row_height
  let view = self.body_height(window, app)
  let current = self.scroll_y()
  let offset = if top < current || bottom > current + view {
    match strategy {
      Top => top
      Bottom => bottom - view
      Center => top + row_height / 2.0 - view / 2.0
    }
  } else {
    current
  }
  self.set_scroll_y(offset.clamp(min=0.0, max=self.max_scroll_y(window, app)))
}

///|
fn[D : TableDelegate] TableState::scroll_body_to_row(
  self : TableState[D],
  row_ix : Int32,
  strategy : ScrollStrategy,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  // 表格还没量出大小：等第一次绘制之后再滚
  if self.bounds.height == 0.0 {
    self.pending_scroll_to_row = Some((row_ix, strategy))
    return
  }
  let frozen = self.frozen_row_count(app)
  if row_ix >= frozen {
    self.scroll_item_into_view(row_ix - frozen, strategy, window, app)
  }
}

///|
/// 数据变了（列、行）之后刷新表格。
pub fn[D : TableDelegate] TableState::refresh(
  self : TableState[D],
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.prepare_col_groups(cx.app())
  cx.notify()
}

///|
/// 滚动到第 `row_ix` 行，放在可视区域的最上面（行本来就完全可见时不动）。
pub fn[D : TableDelegate] TableState::scroll_to_row(
  self : TableState[D],
  row_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.scroll_body_to_row(row_ix, Top, window, cx.app())
  cx.notify()
}

///|
/// 滚动到第 `col_ix` 列，让它完全可见。右固定列一直可见，不用滚；左固定列和
/// gpui-kit 一样当成可滚动区域的第一列，所以选中左固定列会把滚动区域带回最左边。
pub fn[D] TableState::scroll_to_col(
  self : TableState[D],
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let (start, end) = self.scrollable_cols()
  if col_ix >= end {
    self.pending_scroll_to_col = None
    return
  }
  let col_ix = (col_ix - start).max(0)
  // 表格大小已知时马上算出偏移，下一帧表头和表体就都在新位置；否则等第一次
  // 绘制之后再算
  match self.horizontal_offset_for_col(col_ix, window) {
    Some(offset) => {
      self.pending_scroll_to_col = None
      self.set_scroll_x(offset)
    }
    None => self.pending_scroll_to_col = Some(col_ix)
  }
  cx.notify()
}

///|
/// 让可滚动列里第 `col_ix` 列完全可见需要的横向偏移：已经可见就保持当前偏移，
/// 否则对齐到它越出的那一侧。视口大小未知或 `col_ix` 越界时是 `None`。
fn[D] TableState::horizontal_offset_for_col(
  self : TableState[D],
  col_ix : Int32,
  window : @ui.Window,
) -> Float? {
  if self.bounds.width <= 0.0 {
    return None
  }
  let viewport = self.viewport_width(window)
  let (start, end) = self.scrollable_cols()
  if viewport <= 0.0 || col_ix >= end - start {
    return None
  }
  let base = self.col_origins[start]
  let abs = start + col_ix
  let left = self.col_origins[abs] - base
  let right = self.col_origins[abs + 1] - base
  let current = self.scroll_x()
  Some(
    if left < current {
      left
    } else if right > current + viewport {
      right - viewport
    } else {
      current
    },
  )
}

// ---- 选择 ----

///|
/// 当前的选择，一个值。选中的单元格只算 `Cell`。
pub fn[D] TableState::selection(self : TableState[D]) -> TableSelection {
  if self.selected_row() is Some(row_ix) {
    Row(row_ix)
  } else if self.selected_col() is Some(col_ix) {
    Column(col_ix)
  } else if self.selected_cell() is Some((row_ix, col_ix)) {
    Cell(row_ix, col_ix)
  } else {
    TableSelection::NoSelection
  }
}

///|
/// 选中的行；选中的是单元格或列时为 `None`。
pub fn[D] TableState::selected_row(self : TableState[D]) -> Int32? {
  if self.selection_mode == Row {
    self.selected_row
  } else {
    None
  }
}

///|
/// 选中第 `row_ix` 行。不滚动：要滚到那一行用 `scroll_to_row`；点击和键盘
/// 导航会把选中项滚进视野。
pub fn[D : TableDelegate] TableState::set_selected_row(
  self : TableState[D],
  row_ix : Int32,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.select_row(row_ix, None, cx)
}

///|
/// 选中一行；`window` 给了就把它滚进视野（向下移用 `Bottom`，向上用 `Top`）。
fn[D : TableDelegate] TableState::select_row(
  self : TableState[D],
  row_ix : Int32,
  window : @ui.Window?,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let is_down = match self.selected_row {
    Some(selected) => row_ix > selected
    None => true
  }
  self.selection_mode = Row
  self.right_clicked_row = None
  self.selected_row = Some(row_ix)
  if window is Some(window) {
    self.scroll_body_to_row(
      row_ix,
      if is_down {
        Bottom
      } else {
        Top
      },
      window,
      cx.app(),
    )
  }
  cx.emit(self.events, SelectRow(row_ix))
  cx.emit(self.events, RightClickedRow(None))
  cx.notify()
}

///|
/// 右键点过的行。
pub fn[D] TableState::right_clicked_row(self : TableState[D]) -> Int32? {
  self.right_clicked_row
}

///|
/// 右键点过的单元格：（行，列）。
pub fn[D] TableState::right_clicked_cell(
  self : TableState[D],
) -> (Int32, Int32)? {
  self.right_clicked_cell
}

///|
/// 设置或清除右键点过的行：打开表头的右键菜单时传 `None`，免得行菜单同时出现。
pub fn[D] TableState::set_right_clicked_row(
  self : TableState[D],
  row : Int32?,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.right_clicked_row = row
  cx.notify()
}

///|
/// 选中的列；选中的是单元格或行时为 `None`。
pub fn[D] TableState::selected_col(self : TableState[D]) -> Int32? {
  if self.selection_mode == Column {
    self.selected_col
  } else {
    None
  }
}

///|
/// 选中第 `col_ix` 列，不滚动。
pub fn[D] TableState::set_selected_col(
  self : TableState[D],
  col_ix : Int32,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.select_col(col_ix, None, cx)
}

///|
fn[D] TableState::select_col(
  self : TableState[D],
  col_ix : Int32,
  window : @ui.Window?,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.selection_mode = Column
  self.selected_col = Some(col_ix)
  if window is Some(window) {
    self.scroll_to_col(col_ix, window, cx)
  }
  cx.emit(self.events, SelectColumn(col_ix))
  cx.notify()
}

///|
/// 选中的单元格：（行，列）；没选单元格时为 `None`。
pub fn[D] TableState::selected_cell(self : TableState[D]) -> (Int32, Int32)? {
  if self.selection_mode == Cell {
    self.selected_cell
  } else {
    None
  }
}

///|
/// 选中单元格并切到单元格选择模式，发 `SelectCell`。不滚动：要滚到那里用
/// `scroll_to_row` 和 `scroll_to_col`。
pub fn[D : TableDelegate] TableState::set_selected_cell(
  self : TableState[D],
  row_ix : Int32,
  col_ix : Int32,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.select_cell(row_ix, col_ix, None, cx)
}

///|
fn[D : TableDelegate] TableState::select_cell(
  self : TableState[D],
  row_ix : Int32,
  col_ix : Int32,
  window : @ui.Window?,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.selection_mode = Cell
  self.selected_cell = Some((row_ix, col_ix))
  self.right_clicked_cell = None
  if window is Some(window) {
    self.scroll_body_to_row(row_ix, Center, window, cx.app())
    self.scroll_to_col(col_ix, window, cx)
  }
  cx.emit(self.events, SelectCell(row_ix, col_ix))
  cx.notify()
}

///|
/// 一次设置整个选择，`None` 就是清除。和对应的 `set_selected_*` 一样不滚动，
/// 发的事件也一样。
pub fn[D : TableDelegate] TableState::set_selection(
  self : TableState[D],
  selection : TableSelection,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  match selection {
    NoSelection => self.clear_selection(cx)
    Row(row_ix) => self.set_selected_row(row_ix, cx)
    Column(col_ix) => self.set_selected_col(col_ix, cx)
    Cell(row_ix, col_ix) => self.set_selected_cell(row_ix, col_ix, cx)
  }
}

///|
/// 清除选择。
pub fn[D] TableState::clear_selection(
  self : TableState[D],
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.selection_mode = Row
  self.selected_row = None
  self.selected_col = None
  self.selected_cell = None
  cx.emit(self.events, ClearSelection)
  cx.notify()
}

///|
fn[D] TableState::has_selection(self : TableState[D]) -> Bool {
  self.selection() != TableSelection::NoSelection
}

///|
/// 可见的行范围和列范围。
pub fn[D] TableState::visible_range(self : TableState[D]) -> TableVisibleRange {
  self.visible_range
}

// ---- 导出 ----

///|
/// 表头：各列的名字。
pub fn[D : TableDelegate] TableState::headers(
  self : TableState[D],
  app : @ui.App,
) -> Array[String] {
  let headers = []
  for col_ix in 0..<self.delegate.columns_count(app) {
    headers.push(self.delegate.column(col_ix, app).name)
  }
  headers
}

///|
/// 导出整个表格：（表头，各行的单元格文字）。会把整张表放进内存，大表用
/// `dump_range` 分批处理。
pub fn[D : TableDelegate] TableState::dump(
  self : TableState[D],
  app : @ui.App,
) -> (Array[String], Array[Array[String]]) {
  self.dump_range(0, self.delegate.rows_count(app), app)
}

///|
/// 导出 [`start`, `end`) 行，范围会夹在当前行数内；返回的形状和 `dump` 相同。
pub fn[D : TableDelegate] TableState::dump_range(
  self : TableState[D],
  start : Int32,
  end : Int32,
  app : @ui.App,
) -> (Array[String], Array[Array[String]]) {
  let columns_count = self.delegate.columns_count(app)
  let rows_count = self.delegate.rows_count(app)
  let start = start.min(rows_count)
  let end = end.min(rows_count).max(start)
  let rows = []
  for row_ix in start..<end {
    let row = []
    for col_ix in 0..<columns_count {
      row.push(self.delegate.cell_text(row_ix, col_ix, app))
    }
    rows.push(row)
  }
  (self.headers(app), rows)
}

///|
/// 读屏用：第 `row_ix` 行的名字。
pub fn[D : TableDelegate] TableState::row_label(
  self : TableState[D],
  row_ix : Int32,
  app : @ui.App,
) -> String? {
  self.delegate.row_label(row_ix, app)
}

// ---- 列 ----

///|
fn[D] TableState::rebuild_col_origins(self : TableState[D]) -> Unit {
  let origins : Array[Float] = [0.0]
  let mut cumulative : Float = 0.0
  for group in self.col_groups {
    cumulative += group.width
    origins.push(cumulative)
  }
  self.col_origins = origins
}

///|
fn[D : TableDelegate] TableState::prepare_col_groups(
  self : TableState[D],
  app : @ui.App,
) -> Unit {
  let count = self.delegate.columns_count(app)
  self.col_groups = Array::makei(count, col_ix => {
    let column = self.delegate.column(col_ix, app)
    { width: column.width, column, }
  })
  if self.sort_columns is Some(columns) {
    self.sort_columns = Some(
      columns.filter(entry => {
        self.col_groups.any(group => {
          group.column.key == entry.0 && group.column.sort is Some(_)
        })
      }),
    )
  }
  self.rebuild_col_origins()
  self.update_header_layout(app)
}

///|
fn[D : TableDelegate] TableState::update_header_layout(
  self : TableState[D],
  app : @ui.App,
) -> Unit {
  let layout = []
  if self.delegate.group_headers(app) is Some(group_rows) {
    for row in group_rows {
      let cells = []
      let mut current_leaf_ix = 0
      for group in row {
        let mut width : Float = 0.0
        let start_leaf_col_ix = current_leaf_ix
        for i in 0..<group.span {
          if current_leaf_ix + i < self.col_groups.length() {
            width += self.col_groups[current_leaf_ix + i].width
          }
        }
        current_leaf_ix += group.span
        cells.push({
          label: group.label,
          width,
          col_span: group.span,
          is_leaf: false,
          leaf_col_ix: None,
          start_leaf_col_ix,
        })
      }
      layout.push(cells)
    }
  }
  let leaf = []
  for ix, group in self.col_groups {
    leaf.push({
      label: group.column.name,
      width: group.width,
      col_span: 1,
      is_leaf: true,
      leaf_col_ix: Some(ix),
      start_leaf_col_ix: ix,
    })
  }
  layout.push(leaf)
  self.header_layout = layout
}

///|
/// 重新计算表头布局；委托里影响 `group_headers` 的状态变了之后调用。
pub fn[D : TableDelegate] TableState::refresh_header_layout(
  self : TableState[D],
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.update_header_layout(cx.app())
  cx.notify()
}

///|
/// 第 `col_ix` 列现在画出来的宽度，越界为 `None`。这是表格自己的宽度，拖动
/// 和适配时随之变化；委托的 `Column::width` 只在 `refresh` 时重新读取。
pub fn[D] TableState::col_width(self : TableState[D], col_ix : Int32) -> Float? {
  if col_ix >= 0 && col_ix < self.col_groups.length() {
    Some(self.col_groups[col_ix].width)
  } else {
    None
  }
}

///|
fn[D] TableState::is_col_resizable(self : TableState[D], ix : Int32) -> Bool {
  self.col_resizable &&
  ix >= 0 &&
  ix < self.col_groups.length() &&
  self.col_groups[ix].column.resizable
}

///|
/// 把第 `ix` 列调到 `size`（夹在最小、最大宽度之间），返回宽度有没有变。
fn[D : TableDelegate] TableState::resize_cols(
  self : TableState[D],
  ix : Int32,
  size : Float,
  cx : @ui.Context[TableState[D]],
) -> Bool {
  if !self.col_resizable {
    return false
  }
  let mut changed = false
  if ix >= 0 && ix < self.col_groups.length() {
    let group = self.col_groups[ix]
    if group.column.resizable {
      // 最小宽度大于最大宽度时（设置有误）以最大宽度为准，不崩
      let new_width = size
        .max(group.column.min_width)
        .min(group.column.max_width)
      if group.width != new_width {
        group.width = new_width
        changed = true
      }
    }
  }
  if changed {
    self.rebuild_col_origins()
    self.update_header_layout(cx.app())
    cx.notify()
  }
  changed
}

///|
/// 把第 `col_ix` 列调到刚好放下内容，双击调宽手柄就是这样。宽度是委托的
/// `fit_column` 加上单元格内边距，夹在列的最小、最大宽度之间；宽度变了就发
/// `ColumnWidthsChanged`。委托给出了宽度时返回 `true`；列不能调宽或委托回答
/// `None` 时返回 `false`。
pub fn[D : TableDelegate] TableState::fit_col(
  self : TableState[D],
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Bool {
  if !self.is_col_resizable(col_ix) {
    return false
  }
  guard self.delegate.fit_column(col_ix, window, cx) is Some(content) else {
    return false
  }
  let padding = match self.col_groups[col_ix].column.paddings {
    Some(padding) => padding
    None => self.options.size.table_cell_padding()
  }
  // 布局把宽度取整到最近的设备像素，文字哪怕只宽出一点点也会被截断，所以
  // 每一部分都向上取整到整个设备像素
  let scale = window.scale().to_double()
  let device_pixels = (length : Float) => (length.to_double() * scale).ceil()
  let mut content_pixels = device_pixels(content)
  // 除回去时可能比内容小一个浮点误差，文字同样会被截断
  if content_pixels / scale < content.to_double() {
    content_pixels += 1.0
  }
  let width = content_pixels +
    device_pixels(padding.left) +
    device_pixels(padding.right)
  if self.resize_cols(col_ix, Float::from_double(width / scale), cx) {
    cx.emit(self.events, ColumnWidthsChanged(self.col_widths()))
  }
  true
}

///|
fn[D] TableState::col_widths(self : TableState[D]) -> Array[Float] {
  self.col_groups.map(group => group.width)
}

///|
/// 横向滚动的区域里，调宽拖动时鼠标跑到表格左边之外就往回滚一点。
fn[D : TableDelegate] TableState::scroll_table_by_col_resizing(
  self : TableState[D],
  position : @ui.Point,
  col_ix : Int32,
  window : @ui.Window,
) -> Unit {
  // 鼠标跑到表格右边之外时不往右滚
  if position.x > self.bounds.right() {
    return
  }
  let col_right = self.col_screen_left(col_ix) + self.col_groups[col_ix].width
  if position.x < self.bounds.x && col_right < self.bounds.x + 20.0 {
    self.set_scroll_x(
      (self.scroll_x() - 1.0).clamp(min=0.0, max=self.max_scroll_x(window)),
    )
  }
}

// ---- 排序和移动列 ----

///|
/// 点击第 `col_ix` 列的排序图标；`add`（按着 Shift）时在多列排序里加入或
/// 改变这一列而不清掉其他列。排序的顺序是 默认 → 降序 → 升序 → 默认。
fn[D : TableDelegate] TableState::perform_sort(
  self : TableState[D],
  col_ix : Int32,
  add : Bool,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if !self.sortable {
    return
  }
  guard col_ix >= 0 && col_ix < self.col_groups.length() else { return }
  let column = self.col_groups[col_ix].column
  guard column.sort is Some(sort) else { return }
  let next = (sort : ColumnSort) => {
    match sort {
      Ascending => ColumnSort::Default
      Descending => Ascending
      Default => Descending
    }
  }
  if self.sort_columns is Some(columns) {
    let mut index : Int32? = None
    for i, entry in columns {
      if entry.0 == column.key {
        index = Some(i)
        break
      }
    }
    let current = match index {
      Some(i) => columns[i].1
      None => ColumnSort::Default
    }
    let sort = next(current)
    if !add {
      columns.clear()
    }
    match (if add { index } else { None }, sort) {
      (Some(i), ColumnSort::Default) => columns.remove(i) |> ignore
      (Some(i), sort) => columns[i] = (columns[i].0, sort)
      (None, ColumnSort::Default) => ()
      (None, sort) => columns.push((column.key, sort))
    }
    self.delegate.perform_multi_sort(columns.copy(), window, cx)
    cx.notify()
    return
  }
  let sort = next(sort)
  for ix, group in self.col_groups {
    if ix == col_ix {
      group.column.sort = Some(sort)
    } else if group.column.sort is Some(_) {
      group.column.sort = Some(ColumnSort::Default)
    }
  }
  self.delegate.perform_sort(col_ix, sort, window, cx)
  cx.notify()
}

///|
/// 把第 `col_ix` 列移到 `to_ix`：委托先改自己的列，再改表格的，发 `MoveColumn`。
pub fn[D : TableDelegate] TableState::move_column(
  self : TableState[D],
  col_ix : Int32,
  to_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if col_ix == to_ix {
    return
  }
  self.delegate.move_column(col_ix, to_ix, window, cx)
  let group = self.col_groups.remove(col_ix)
  self.col_groups.insert(to_ix, group)
  self.rebuild_col_origins()
  self.update_header_layout(cx.app())
  cx.emit(self.events, MoveColumn(col_ix, to_ix))
  cx.notify()
}

///|
/// 第 `ix` 列左边缘在窗口里的横坐标（固定列在两侧，滚动列要减去滚动偏移）。
fn[D] TableState::col_screen_left(self : TableState[D], ix : Int32) -> Float {
  let (start, end) = self.scrollable_cols()
  if ix < start {
    self.bounds.x + self.row_header_width() + self.col_origins[ix]
  } else if ix >= end {
    self.bounds.right() -
    self.fixed_right_width() +
    self.col_origins[ix] -
    self.col_origins[end]
  } else {
    self.bounds.x +
    self.row_header_width() +
    self.fixed_left_width() +
    self.col_origins[ix] -
    self.col_origins[start] -
    self.scroll_x()
  }
}

///|
/// 单元格在窗口中的完整矩形，包含被滚动区域裁剪的部分。适用于定位编辑器。
pub fn[D : TableDelegate] TableState::cell_bounds(
  self : TableState[D],
  row : Int32,
  col : Int32,
  app : @ui.App,
) -> @scene.Bounds? {
  guard row >= 0 &&
    row < self.delegate.rows_count(app) &&
    col >= 0 &&
    col < self.col_groups.length() &&
    self.bounds.width > 0.0 else {
    return None
  }
  let dy = if row < self.frozen_row_count(app) { 0.0F } else { self.scroll_y() }
  Some(
    @scene.Bounds::new(
      self.col_screen_left(col),
      self.bounds.y +
      self.header_band_height() +
      Float::from_int(row) * self.row_height() -
      dy,
      self.col_groups[col].width,
      self.row_height(),
    ),
  )
}

///|
/// 由窗口坐标定位数据单元格。固定列优先于滚动列，表头、行首选择区和空白处返回 None。
pub fn[D : TableDelegate] TableState::cell_at(
  self : TableState[D],
  point : @ui.Point,
  app : @ui.App,
) -> (Int32, Int32)? {
  guard self.bounds.contains(point.x, point.y) &&
    self.row_at(point.y, app) is Some(row) else {
    return None
  }
  let x = point.x - self.bounds.x - self.row_header_width()
  guard x >= 0.0 else { return None }
  let (start, end) = self.scrollable_cols()
  let origins = self.col_origins
  let n = self.col_groups.length()
  let right = self.bounds.right() - (origins[n] - origins[end])
  let (first, last, offset) = if x < origins[start] {
    (0, start, x)
  } else if point.x >= right {
    (end, n, origins[end] + (point.x - right))
  } else {
    (start, end, x + self.scroll_x())
  }
  let mut lo = first
  let mut hi = last
  while lo < hi {
    let mid = (lo + hi) / 2
    if origins[mid + 1] <= offset {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo < last {
    Some((row, lo))
  } else {
    None
  }
}

///|
/// 拖动表头时，鼠标横坐标 `x` 对应的插入位置；放在那里不会改变被拖的列
/// （`drag_col_ix`）的位置时为 `None`。
fn[D] TableState::drag_gap_at(
  self : TableState[D],
  x : Float,
  drag_col_ix : Int32,
  window : @ui.Window,
) -> Int32? {
  let (start, end) = self.scrollable_cols()
  let total = self.col_groups.length()
  // 列只能在自己所在的区域里调换：渲染按数量固定前后几列，跨区域移动会
  // 改变哪些列被固定，却不会更新它们的 `fixed`
  let left_edge = self.bounds.x +
    self.row_header_width() +
    self.fixed_left_width()
  let right_edge = self.bounds.right() - self.fixed_right_width()
  let pointer_side = if start > 0 && x < left_edge {
    Some(ColumnFixed::Left)
  } else if end < total && x >= right_edge {
    Some(ColumnFixed::Right)
  } else {
    None
  }
  if self.col_fixed_side(drag_col_ix) != pointer_side {
    return None
  }
  // 滚到固定列下面的列位置是过时的：鼠标在固定区域时只在固定列里找，
  // 否则只在可见的滚动列里找
  let (from, to) = match pointer_side {
    Some(ColumnFixed::Left) => (0, start)
    Some(ColumnFixed::Right) => (end, total)
    None => self.visible_scrollable_cols(window)
  }
  // 插入位置在最后一个中心位于鼠标左边的列之后
  let mut gap = from
  for ix in from..<to {
    let center = self.col_screen_left(ix) + self.col_groups[ix].width / 2.0
    if x < center {
      break
    }
    gap = ix + 1
  }
  // 放回原位等于没动
  if gap == drag_col_ix || gap == drag_col_ix + 1 {
    None
  } else {
    Some(gap)
  }
}

///|
/// 表头要画的滚动列范围（绝对下标）：比可视区域多画 200 像素，快速滚动时不会
/// 闪白。
fn[D] TableState::visible_scrollable_cols(
  self : TableState[D],
  window : @ui.Window,
) -> (Int32, Int32) {
  table_header_col_range(
    self.col_origins,
    self.scrollable_cols(),
    self.scroll_x(),
    self.viewport_width(window),
  )
}

///|
/// 表头要画的滚动列：`scroll_x` 起、宽 `available` 的可视区域，右边再多 200 像素。
/// 返回绝对列下标的半开区间。
fn table_header_col_range(
  col_origins : Array[Float],
  scrollable : (Int32, Int32),
  scroll_x : Float,
  available : Float,
) -> (Int32, Int32) {
  let (start, end) = scrollable
  if available <= 0.0 {
    return scrollable
  }
  // 第一个右边缘进入可视区域的列
  let base = col_origins[start]
  let mut range_start = start
  for i in start..<end {
    let right_edge = col_origins[i + 1] - base
    if right_edge > scroll_x {
      range_start = i
      break
    }
  }
  // 最后一个还在可视区域（加上缓冲）里的列
  let right_bound = scroll_x + available + 200.0
  let mut range_end = end
  for i in range_start..<end {
    if col_origins[i + 1] - base > right_bound {
      range_end = (i + 1).min(end)
      break
    }
  }
  (range_start, range_end)
}

///|
/// 可见的滚动列（相对滚动列起点的下标，半开区间）：`scroll_x` 起、宽
/// `viewport_width` 的区域碰到的列，到不了末尾时再多画一列。
/// `col_origins` 是所有列宽度的前缀和。
fn visible_scrollable_col_range(
  col_origins : Array[Float],
  scrollable : (Int32, Int32),
  scroll_x : Float,
  viewport_width : Float,
) -> (Int32, Int32) {
  let (start, end) = scrollable
  let count = end - start
  if count <= 0 || viewport_width <= 0.0 || end >= col_origins.length() {
    return (0, 0)
  }
  let base = col_origins[start]
  // 列的右边缘随下标递增，第一个右边缘超过 `edge` 的列用二分查找
  let ends_before = (edge : Float) => {
    let mut lo = 0
    let mut hi = count
    while lo < hi {
      let mid = (lo + hi) / 2
      if col_origins[start + 1 + mid] <= base + edge {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    lo
  }
  let first = ends_before(scroll_x)
  let past_end = ends_before(scroll_x + viewport_width)
  let last = if past_end == count { count } else { (past_end + 2).min(count) }
  (first, last.max(first))
}

///|
/// 这一帧各数据行要画的横向滚动列：第一个问的数据行算出来，其余的行沿用
/// （gpui-kit 的 `visible_body_cols`）。数据行在自己的预绘制里问，不在虚拟列表
/// 构建行的回调里问：这时表头已经预绘制过，横向偏移已经收回到范围以内，每帧
/// 只算一次。
fn[D : TableDelegate] TableState::visible_body_cols(
  self : TableState[D],
  scrollable : (Int32, Int32),
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> VisibleBodyCols {
  match self.visible_body_cols {
    Some(cols) => cols
    None => {
      let cols = self.prepare_visible_body_cols(scrollable, window, cx)
      self.visible_body_cols = Some(cols)
      cols
    }
  }
}

///|
/// 算出数据行要画的横向滚动列和横向偏移，可见列变了通知委托（gpui-kit 的
/// `prepare_visible_body_cols`）。可视宽度是横向滚动区域的宽度，比行里放单元格
/// 的区域多出最后的空白列，只是多画一点。
fn[D : TableDelegate] TableState::prepare_visible_body_cols(
  self : TableState[D],
  scrollable : (Int32, Int32),
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> VisibleBodyCols {
  let (start, end) = scrollable
  let viewport = self.viewport_width(window)
  if viewport <= 0.0 {
    if start == end {
      self.update_visible_range_if_need((0, 0), (0, 0), false, window, cx)
    }
    return { scrollable, visible: (start, start), scroll_x: 0.0, }
  }
  let scroll_x = self.scroll_x()
  let (rel_start, rel_end) = visible_scrollable_col_range(
    self.col_origins,
    scrollable,
    scroll_x,
    viewport,
  )
  self.update_visible_range_if_need(
    (rel_start, rel_end),
    (0, end - start),
    false,
    window,
    cx,
  )
  { scrollable, visible: (start + rel_start, start + rel_end), scroll_x, }
}

// ---- 点击和键盘 ----

///|
/// 点击是否应该选中行：按着辅助键或 Shift 时看 `select_on_modifier_click`。
fn[D] TableState::selects_row_on_click(
  self : TableState[D],
  modifiers : @ui.Modifiers,
) -> Bool {
  self.select_on_modifier_click ||
  !(command_pressed(modifiers) || modifiers.shift)
}

///|
fn[D : TableDelegate] TableState::on_row_left_click(
  self : TableState[D],
  e : @ui.ClickEvent,
  row_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if !self.row_selectable {
    return
  }
  window.stop_propagation()
  if self.selects_row_on_click(e.modifiers) {
    self.select_row(row_ix, Some(window), cx)
  }
  if window.click_count() == 2 {
    cx.emit(self.events, DoubleClickedRow(row_ix))
  }
}

///|
fn[D] TableState::on_col_head_click(
  self : TableState[D],
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if !self.col_selectable {
    return
  }
  if col_ix < 0 ||
    col_ix >= self.col_groups.length() ||
    !self.col_groups[col_ix].column.selectable {
    return
  }
  self.select_col(col_ix, Some(window), cx)
}

///|
fn[D : TableDelegate] TableState::on_cell_click(
  self : TableState[D],
  e : @ui.ClickEvent,
  row_ix : Int32,
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if !self.cell_selectable {
    return
  }
  window.stop_propagation()
  let is_double_click = window.click_count() == 2
  // 没有行首列时，单击已选中的单元格升级成选中整行，用户才有办法选行；
  // 双击留给 `DoubleClickedCell`，不升级
  let is_reselect = self.selected_cell() == Some((row_ix, col_ix))
  let should_escalate_to_row = !self.row_header &&
    self.row_selectable &&
    is_reselect &&
    !is_double_click &&
    self.selects_row_on_click(e.modifiers)
  if should_escalate_to_row {
    self.select_row(row_ix, Some(window), cx)
    return
  }
  self.select_cell(row_ix, col_ix, Some(window), cx)
  if is_double_click {
    cx.emit(self.events, DoubleClickedCell(row_ix, col_ix))
  }
}

///|
fn[D] TableState::on_cell_right_click(
  self : TableState[D],
  row_ix : Int32,
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if !self.cell_selectable {
    return
  }
  window.stop_propagation()
  self.right_clicked_cell = Some((row_ix, col_ix))
  self.right_clicked_row = None
  cx.emit(self.events, RightClickedCell(row_ix, col_ix))
  cx.notify()
}

///|
/// 右键：`row_ix` 是点到的行，表头和表体下面的空白处为 `None`。右键菜单由
/// `ContextMenu` 在这之后打开，菜单的构造函数按 `right_clicked_row` 找行。
fn[D] TableState::on_row_right_click(
  self : TableState[D],
  row_ix : Int32?,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.right_clicked_row = row_ix
  self.right_clicked_cell = None
  cx.emit(self.events, RightClickedRow(row_ix))
  cx.notify()
}

///|
/// 窗口坐标 `y` 处是第几行，不在数据行上（表头、空白处）为 `None`。
fn[D : TableDelegate] TableState::row_at(
  self : TableState[D],
  y : Float,
  app : @ui.App,
) -> Int32? {
  let rows_count = self.delegate.rows_count(app)
  let relative = y - self.bounds.y - self.header_band_height()
  if relative < 0.0 {
    return None
  }
  let row_height = self.row_height()
  let frozen = self.frozen_row_count(app)
  let frozen_height = row_height * Float::from_int(frozen)
  let row = if relative < frozen_height {
    floor_int(relative / row_height)
  } else {
    frozen +
    floor_int((relative - frozen_height + self.scroll_y()) / row_height)
  }
  if row >= 0 && row < rows_count {
    Some(row)
  } else {
    None
  }
}

///|
/// 取消：有选择时清除，没有时不处理（让外层的取消生效）。
fn[D] TableState::action_cancel(
  self : TableState[D],
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if self.has_selection() {
    self.clear_selection(cx)
  }
}

///|
fn[D : TableDelegate] TableState::action_select_prev(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let rows_count = self.delegate.rows_count(cx.app())
  if rows_count < 1 {
    return
  }
  // 单元格模式：在同一列里往上移
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, col_ix)) {
      let new_row = if row_ix > 0 {
        row_ix - 1
      } else if self.loop_selection {
        rows_count - 1
      } else {
        row_ix
      }
      self.select_cell(new_row, col_ix, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  if !self.row_selectable {
    return
  }
  let mut selected = self.selected_row.unwrap_or(0)
  if selected > 0 {
    selected -= 1
  } else if self.loop_selection {
    selected = rows_count - 1
  }
  self.select_row(selected, Some(window), cx)
}

///|
fn[D : TableDelegate] TableState::action_select_next(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let rows_count = self.delegate.rows_count(cx.app())
  if rows_count < 1 {
    return
  }
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, col_ix)) {
      let new_row = if row_ix < rows_count - 1 {
        row_ix + 1
      } else if self.loop_selection {
        0
      } else {
        row_ix
      }
      self.select_cell(new_row, col_ix, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  if !self.row_selectable {
    return
  }
  let selected = match self.selected_row {
    Some(selected) if selected < rows_count - 1 => selected + 1
    Some(selected) => if self.loop_selection { 0 } else { selected }
    None => 0
  }
  self.select_row(selected, Some(window), cx)
}

///|
/// Home：单元格模式移到这一行的第一个单元格，行模式移到第一行，列模式移到第一列。
fn[D : TableDelegate] TableState::action_select_first_column(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, _)) {
      self.select_cell(row_ix, 0, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  // 行模式：和列表一样，Home 到第一行
  if self.selection_mode == Row && self.row_selectable {
    if self.delegate.rows_count(cx.app()) > 0 {
      self.select_row(0, Some(window), cx)
    }
    return
  }
  self.select_col(0, Some(window), cx)
}

///|
/// End：单元格模式移到这一行的最后一个单元格，行模式移到最后一行，列模式移到最后一列。
fn[D : TableDelegate] TableState::action_select_last_column(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let columns_count = self.delegate.columns_count(cx.app())
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, _)) {
      self.select_cell(row_ix, (columns_count - 1).max(0), Some(window), cx)
    } else {
      self.select_cell(0, (columns_count - 1).max(0), Some(window), cx)
    }
    return
  }
  if self.selection_mode == Row && self.row_selectable {
    let rows_count = self.delegate.rows_count(cx.app())
    if rows_count > 0 {
      self.select_row(rows_count - 1, Some(window), cx)
    }
    return
  }
  self.select_col((columns_count - 1).max(0), Some(window), cx)
}

///|
/// 一页的行数：可滚动区域能放下几行，至少一行。
fn[D : TableDelegate] TableState::page_item_count(
  self : TableState[D],
  app : @ui.App,
) -> Int32 {
  let row_height = self.row_height()
  let body_height = self.bounds.height - self.header_band_height()
  let scrollable = (body_height - self.frozen_height(app)).max(0.0)
  floor_int(scrollable / row_height).max(1)
}

///|
fn[D : TableDelegate] TableState::action_select_page_up(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let step = self.page_item_count(cx.app())
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, col_ix)) {
      self.select_cell((row_ix - step).max(0), col_ix, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  if !self.row_selectable {
    return
  }
  let current = self.selected_row.unwrap_or(0)
  self.select_row((current - step).max(0), Some(window), cx)
}

///|
fn[D : TableDelegate] TableState::action_select_page_down(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let rows_count = self.delegate.rows_count(cx.app())
  if rows_count == 0 {
    return
  }
  let step = self.page_item_count(cx.app())
  let max_row = rows_count - 1
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, col_ix)) {
      self.select_cell((row_ix + step).min(max_row), col_ix, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  if !self.row_selectable {
    return
  }
  let current = self.selected_row.unwrap_or(0)
  self.select_row((current + step).min(max_row), Some(window), cx)
}

///|
/// 左方向键：单元格模式往左移一格，列模式选上一列。
fn[D : TableDelegate] TableState::action_select_prev_col(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let columns_count = self.delegate.columns_count(cx.app())
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, col_ix)) {
      let new_col = if col_ix > 0 {
        col_ix - 1
      } else if self.loop_selection {
        (columns_count - 1).max(0)
      } else {
        col_ix
      }
      self.select_cell(row_ix, new_col, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  let mut selected = self.selected_col.unwrap_or(0)
  if selected > 0 {
    selected -= 1
  } else if self.loop_selection {
    selected = (columns_count - 1).max(0)
  }
  self.select_col(selected, Some(window), cx)
}

///|
/// 右方向键：单元格模式往右移一格，列模式选下一列。
fn[D : TableDelegate] TableState::action_select_next_col(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let columns_count = self.delegate.columns_count(cx.app())
  if self.selection_mode == Cell {
    if self.selected_cell is Some((row_ix, col_ix)) {
      let new_col = if col_ix < columns_count - 1 {
        col_ix + 1
      } else if self.loop_selection {
        0
      } else {
        col_ix
      }
      self.select_cell(row_ix, new_col, Some(window), cx)
    } else {
      self.select_cell(0, 0, Some(window), cx)
    }
    return
  }
  let mut selected = self.selected_col.unwrap_or(0)
  if selected < columns_count - 1 {
    selected += 1
  } else if self.loop_selection {
    selected = 0
  }
  self.select_col(selected, Some(window), cx)
}

///|
/// 距离底部不到阈值时让委托加载更多：下一个时钟周期再调用，同一时间只留一个。
fn[D : TableDelegate] TableState::load_more_if_need(
  self : TableState[D],
  rows_count : Int32,
  visible_end : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let threshold = self.delegate.load_more_threshold()
  if visible_end >= (rows_count - threshold).max(0) {
    if !self.delegate.has_more(cx.app()) {
      return
    }
    if self.load_more_task is Some(task) {
      task.cancel()
    }
    self.load_more_task = Some(
      cx.after(0.0, (this, cx) => this.delegate.load_more(window, cx)),
    )
  }
}

///|
/// 可见范围变了就通知委托。`items` 是这个方向上的全部范围，用来夹住：条纹
/// 填充行画在最后一行之后，不能报出去。
fn[D : TableDelegate] TableState::update_visible_range_if_need(
  self : TableState[D],
  visible : (Int32, Int32),
  items : (Int32, Int32),
  vertical : Bool,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let (items_start, items_end) = items
  let end = visible.1.clamp(min=items_start, max=items_end)
  let start = visible.0.clamp(min=items_start, max=end)
  // 范围整个落在最后一项之后是过时的，下一帧列表会滚回来
  if start == end && items_end > items_start {
    return
  }
  if vertical {
    if self.visible_range.rows == (start, end) {
      return
    }
    self.delegate.visible_rows_changed((start, end), window, cx)
    self.visible_range.rows = (start, end)
  } else {
    if self.visible_range.cols == (start, end) {
      return
    }
    self.delegate.visible_columns_changed((start, end), window, cx)
    self.visible_range.cols = (start, end)
  }
}

///|
/// 按着 Shift 的竖向滚轮拨成横向（普通的横向滚轮由 `ScrollableMask` 拨句柄）。
/// 返回要不要拦住事件：能横向滚的表格到头了也拦住，表体的回弹元素和两个遮罩只看
/// 纵向分量，会把剩下的滚动当成纵向的；不能横向滚的表格交给它们纵向滚。不带
/// Shift 的滚轮不经过这里：纵向的归表体的 `ScrollBounce`，横向的归遮罩。
fn[D : TableDelegate] TableState::on_shift_wheel(
  self : TableState[D],
  e : @ui.ScrollWheelEvent,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Bool {
  if !(e.modifiers.shift && e.delta_x == 0.0) {
    return false
  }
  let max_x = self.max_scroll_x(window)
  let before = self.scroll_x()
  self.set_scroll_x((before - e.delta_y).clamp(min=0.0, max=max_x))
  if self.scroll_x() != before {
    let now = cx.app().now()
    self.v_scrollbar.last_scroll_time = Some(now)
    self.h_scrollbar.last_scroll_time = Some(now)
    cx.notify()
  }
  max_x > 0.0
}
