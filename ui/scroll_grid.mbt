// 等大格子的虚拟网格：固定列数，或者按最小宽度自动算列数。
//
// 和 `uniform_list` 一样只有一个布局节点，格子在预绘制时才构建：按容器这一帧的宽度
// 算出列数和格子大小，再由滚动偏移得到看得见的那几行。列数变了（转屏、拖窗口）时，
// 原来的首个可见项仍在第一行。

///|
/// 网格的列数。
#derive(Eq, Debug)
pub(all) enum GridColumns {
  /// 固定列数
  Count(Int32)
  /// 每列至少这么宽（逻辑像素），放得下几列就几列，至少一列；余下的宽度平分
  MinWidth(Float)
}

///|
/// 格子的高度。
#derive(Eq, Debug)
pub(all) enum GridCellHeight {
  /// 固定高度（逻辑像素）
  Fixed(Float)
  /// 宽和高的比，例如 1 是正方形、1.5 是横向的 3:2
  Aspect(Float)
}

///|
/// 网格的状态：滚动位置、这一帧的列数，由视图持有并跨帧保留，交给 `uniform_grid`。
struct GridState {
  scroll : ScrollHandle
  /// 上一帧的列数和行距（格子高加行间距），没画过时是 0
  mut columns : Int32
  mut stride : Float
  /// 等下一帧知道列数以后再滚过去的格子，没有时是 -1
  mut pending : Int32
  /// 列数变化时要留在第一行的格子，和它那一行滚出顶边的比例
  mut anchor : Int32
  mut anchor_part : Float
  /// 按 `anchor` 排好以后的滚动偏移：偏移还是它说明用户没有滚过，连着改几次宽度时
  /// 一直用同一个格子，不会越走越偏
  mut anchor_offset : Float
  /// 等知道列数以后恢复的位置，见 `restoration.mbt`
  mut restoring : PendingItem?
}

///|
pub fn GridState::new() -> GridState {
  {
    scroll: ScrollHandle::new(),
    columns: 0,
    stride: 0.0,
    pending: -1,
    anchor: 0,
    anchor_part: 0.0,
    anchor_offset: 0.0,
    restoring: None,
  }
}

///|
/// 滚动句柄，读写按像素的位置用。
pub fn GridState::scroll(self : GridState) -> ScrollHandle {
  self.scroll
}

///|
/// 上一帧的列数，没画过时是 0。
pub fn GridState::columns(self : GridState) -> Int32 {
  self.columns
}

///|
/// 第 `index` 个格子所在的行对齐顶边（后面的行不够一屏时尽量靠后）。
pub fn GridState::scroll_to_item(self : GridState, index : Int32) -> Unit {
  self.pending = index.max(0)
  self.restoring = None
}

///|
/// 第一个看得见的格子（所在行的第一个），没画过时是 0。
pub fn GridState::first_visible(self : GridState) -> Int32 {
  if self.stride <= 0.0 {
    0
  } else {
    (self.scroll.offset / self.stride).to_int() * self.columns
  }
}

///|
/// 列数或行高变了、或者要滚到指定的格子：按 `anchor` 换算滚动偏移，返回有没有换算过。
fn GridState::relayout(
  self : GridState,
  columns : Int32,
  stride : Float,
) -> Bool {
  let scroll = self.scroll
  if self.restoring is Some(target) {
    self.restoring = None
    self.columns = columns
    self.stride = stride
    self.anchor = target.item
    self.anchor_part = target.offset
    scroll.hold(
      scroll.offset_x,
      (Float::from_int(target.item / columns) + target.offset) * stride,
    )
    return true
  }
  if self.pending >= 0 {
    self.anchor = self.pending
    self.anchor_part = 0.0
    self.pending = -1
  } else if self.columns == 0 ||
    (self.columns == columns && self.stride == stride) {
    self.columns = columns
    self.stride = stride
    return false
  } else if scroll.offset != self.anchor_offset {
    let rows = scroll.offset / self.stride
    let row = rows.floor()
    self.anchor = row.to_int() * self.columns
    self.anchor_part = rows - row
  }
  self.columns = columns
  self.stride = stride
  scroll.offset = (Float::from_int(self.anchor / columns) + self.anchor_part) *
    stride
  true
}

///|
/// 按 `width` 排出来的网格尺寸。
priv struct GridMetrics {
  columns : Int32
  rows : Int32
  cell_width : Float
  cell_height : Float
}

///|
/// 网格元素，见 `uniform_grid`。
priv struct UniformGrid {
  container : Div
  state : GridState
  item_count : Int32
  columns : GridColumns
  cell_height : GridCellHeight
  gap_x : Float
  gap_y : Float
  render : (Int32) -> AnyElement
}

///|
fn UniformGrid::metrics(self : UniformGrid, width : Float) -> GridMetrics {
  let columns = match self.columns {
    Count(n) => n.max(1)
    // 多给一点舍入的余量：宽度正好放得下 n 列时不能少一列
    MinWidth(min) =>
      ((width + self.gap_x + 0.01) / (min + self.gap_x)).to_int().max(1)
  }
  let cell_width = ((width - self.gap_x * Float::from_int(columns - 1)) /
  Float::from_int(columns)).max(0.0)
  let cell_height = match self.cell_height {
    Fixed(height) => height
    // 宽度为 0 的那一帧（还没有布局出宽度）也要有正的行高
    Aspect(ratio) => (cell_width / ratio).max(1.0)
  }
  let rows = (self.item_count + columns - 1) / columns
  { columns, rows, cell_width, cell_height, }
}

///|
/// 全部行加上行间距的高度。
fn UniformGrid::content_height(
  self : UniformGrid,
  metrics : GridMetrics,
) -> Float {
  if metrics.rows == 0 {
    0.0
  } else {
    Float::from_int(metrics.rows) * (metrics.cell_height + self.gap_y) -
    self.gap_y
  }
}

///|
impl Element for UniformGrid with fn request_layout(self, window) {
  let container = self.container
  container.check_id()
  let style = container.style
  let inset_x = style.padding.left +
    style.padding.right +
    style.border_widths.left +
    style.border_widths.right
  container.layout_id = window.request_measured_layout(
    style,
    (known_width, _, available_width, _) => {
      let width = match (known_width, available_width) {
        (Some(w), _) => w
        (None, Definite(w)) => (w - inset_x).max(0.0)
        _ => 0.0
      }
      (width, self.content_height(self.metrics(width)))
    },
    key="uniform_grid \{self.item_count} \{Repr(self.columns)} \{Repr(self.cell_height)} \{self.gap_x} \{self.gap_y}",
  )
  container.layout_id
}

///|
impl Element for UniformGrid with fn prepaint(self, bounds, window) {
  let container = self.container
  let border = container.style.border_widths
  let padding = container.style.padding
  let width = (bounds.width -
  border.left -
  border.right -
  padding.left -
  padding.right).max(0.0)
  let metrics = self.metrics(width)
  let state = self.state
  let moved = state.relayout(metrics.columns, metrics.cell_height + self.gap_y)
  if window.a11y_on {
    container.a11y_role(Grid).a11y_table_size(metrics.rows, metrics.columns)
    |> ignore
  }
  container.lazy_children(
    border.top + padding.top + self.content_height(metrics),
    (bounds, _, offset_y, window) => {
      self.prepaint_cells(
        metrics,
        bounds.x + border.left + padding.left,
        bounds.y + border.top + padding.top - offset_y,
        window,
      )
    },
  )
  |> ignore
  Element::prepaint(container, bounds, window)
  // 容器把偏移收回到范围以内了
  if moved {
    state.anchor_offset = state.scroll.offset
  }
}

///|
/// 构建并放好看得见的格子；第一行第一列的左上角在 (`left`, `top`)。
fn UniformGrid::prepaint_cells(
  self : UniformGrid,
  metrics : GridMetrics,
  left : Float,
  top : Float,
  window : Window,
) -> Array[AnyElement] {
  let visible = window.content_mask().bounds
  if visible.is_empty() {
    return []
  }
  let stride = metrics.cell_height + self.gap_y
  let (start, end) = rows_in(
    visible.y - top,
    visible.bottom() - top,
    metrics.rows,
    stride,
  )
  let scroll = self.state.scroll
  let roots = match scroll.rows {
    Some(roots) => roots
    None => {
      let roots = LayoutRoots::new()
      scroll.rows = Some(roots)
      roots
    }
  }
  let rtl = window.app.layout_direction.is_rtl()
  let cells = []
  for row in start..<end {
    let y = top + Float::from_int(row) * stride
    // 只有行间距露在外面
    if y + metrics.cell_height <= visible.y {
      continue
    }
    for column in 0..<metrics.columns {
      let index = row * metrics.columns + column
      if index >= self.item_count {
        break
      }
      let cell = (self.render)(index)
      let cell = if window.a11y_on {
        div()
        .size_full()
        .a11y_role(GridCell)
        .a11y_cell(row, column)
        .child(cell)
        .into_any()
      } else {
        cell
      }
      let place = if rtl { metrics.columns - 1 - column } else { column }
      prepaint_row(
        cell,
        roots.root(index, window),
        left + Float::from_int(place) * (metrics.cell_width + self.gap_x),
        y,
        metrics.cell_width,
        metrics.cell_height,
        window,
      )
      cells.push(cell)
    }
  }
  cells
}

///|
impl Element for UniformGrid with fn paint(self, bounds, window) {
  Element::paint(self.container, bounds, window)
}

///|
/// 把 `container` 变成纵向滚动的虚拟网格：一共 `item_count` 个一样大的格子，每帧只对
/// 看得见的格子调用 `render(i)`。`columns` 定列数，`cell_height` 定格子的高度，`gap_x`、
/// `gap_y` 是列间距和行间距。从右往左布局时第一列在右边。
///
/// `container` 里只放格子，内边距在格子外面、跟着滚动。网格的高度按全部行算（可以用
/// `h`、`max_h`、`flex_1` 等限制），宽度不看格子的内容。每个格子单独布局在一样大的块里。
///
/// 容器变宽变窄、列数变了时，原来的首个可见项仍在第一行；`GridState::scroll_to_item`
/// 滚到指定的格子。
///
/// 例：`uniform_grid(div().flex_1().min_h(0.0).p(12.0), state, photos.length(), MinWidth(96.0), Aspect(1.0), i => photo(i), gap_x=8.0, gap_y=8.0)`
pub fn[E : IntoElement] uniform_grid(
  container : Div,
  state : GridState,
  item_count : Int32,
  columns : GridColumns,
  cell_height : GridCellHeight,
  render : (Int32) -> E,
  gap_x~ : Float = 0.0,
  gap_y~ : Float = 0.0,
) -> AnyElement {
  if (match columns {
      Count(n) => n < 1
      MinWidth(width) => !(width > 0.0)
    }) {
    abort(
      "uniform_grid 的列数至少是 1，列的最小宽度必须大于 0",
    )
  }
  if (match cell_height {
      Fixed(value) | Aspect(value) => !(value > 0.0)
    }) {
    abort("uniform_grid 的格子高度和宽高比必须大于 0")
  }
  AnyElement::new(UniformGrid::{
    container: container.overflow_y_scroll(state.scroll),
    state,
    item_count,
    columns,
    cell_height,
    gap_x,
    gap_y,
    render: i => render(i).into_any(),
  })
}
