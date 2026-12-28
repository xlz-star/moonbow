// 数据表格的绘制，移植自 gpui-kit 的 `table/state.rs` 里的 `render_*`（Apache-2.0）。
// 区域从左到右是：行首列、左固定列、横向滚动区域（裁剪）、右固定列；表头在上，
// 冻结行在表头下面，表体在最下面。
//
// 滚动只改预绘制时的位置，不改任何布局样式（与 gpui-kit 相同）：表体是虚拟列表
// （`uniform_list`），每行单独布局，纵向偏移在预绘制时加上；每行横向滚动的单元格
// 在外层布局里只是一个节点（`TableRowCells`），预绘制时才构建看得见的列，每格
// 单独布局，放到列的位置减去横向偏移处。表头的横向滚动区域是真的滚动容器，叶子
// 列同样单独布局。滚动时外层的布局树不变，还看得见的行和格子沿用自己的布局，
// 只有新露出来的要布局。滚到头的回弹（`scroll_bounce.mbt` 的 `ScrollBounce`）包在
// 表体的虚拟列表外面，位移同样只在预绘制时加上。

///|
/// 调宽手柄在列边界两侧各伸出的抓取范围：两侧一样宽，边界在正中。
let table_handle_padding : Float = 4.0

///|
/// 量表格大小的元素：不画东西，只在预绘制时把位置和大小交给 `on_bounds`。
priv struct TableProbe {
  on_bounds : (@scene.Bounds, @ui.Window) -> Unit
  /// 左键在窗口里任何地方松开：结束调宽
  on_mouse_up : (@ui.Window, @ui.App) -> Unit
}

///|
impl @ui.Element for TableProbe with fn request_layout(_self, window) {
  let style = @ui.Style::new()
  style.position = Absolute
  style.inset = {
    top: @ui.Length::Px(0.0),
    right: @ui.Length::Auto,
    bottom: @ui.Length::Auto,
    left: @ui.Length::Px(0.0),
  }
  style.width = @ui.Length::Fraction(1.0)
  style.height = @ui.Length::Fraction(1.0)
  window.request_layout(style, [])
}

///|
impl @ui.Element for TableProbe with fn prepaint(self, bounds, window) {
  (self.on_bounds)(bounds, window)
}

///|
impl @ui.Element for TableProbe with fn paint(self, _bounds, window) {
  // 松开左键在哪里都要结束调宽：捕获阶段，不管鼠标在不在手柄上、事件有没有被拦
  let finish = self.on_mouse_up
  window.on_mouse_event((event, phase, window, app) => {
    if phase is Capture && event is Up(e) && e.button is Left {
      finish(window, app)
    }
  })
}

///|
impl @ui.IntoElement for TableProbe with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
/// 一行里横向滚动的单元格（gpui-kit 的 `TableRowCells`）。在外层布局里只是一个
/// 撑满所在区域、没有子节点的节点，行的布局树因此不随横向滚动变化。预绘制时才
/// 构建看得见的列，每格单独布局在列宽 x 行高里（布局树按 (行, 列) 存在表格状态
/// 里，跨帧沿用），放到列的位置减去横向偏移处；预绘制时裁到自己的范围，绘制时
/// 由外面的滚动区域裁剪。
///
/// 表头的叶子列也用它（`row` 为 `None`）：表头的横向滚动区域是真的滚动容器，
/// 偏移已经由容器加上，这里按表头的范围（右边多画 200 像素）取列，不裁剪。
priv struct TableRowCells[D] {
  table : @ui.Entity[TableState[D]]
  /// 数据行的行号；表头的叶子列为 `None`
  row : Int32?
  /// 横向滚动的列（绝对下标，半开区间）
  scrollable : (Int32, Int32)
  /// 本帧构建并预绘制过的格子
  items : Array[@ui.AnyElement]
}

///|
fn[D] TableRowCells::new(
  table : @ui.Entity[TableState[D]],
  row : Int32?,
  scrollable : (Int32, Int32),
) -> TableRowCells[D] {
  { table, row, scrollable, items: [], }
}

///|
impl[D : TableDelegate] @ui.Element for TableRowCells[D] with fn request_layout(
  _self,
  window,
) {
  let style = @ui.Style::new()
  style.width = @ui.Length::Fraction(1.0)
  style.height = @ui.Length::Fraction(1.0)
  window.request_layout(style, [])
}

///|
impl[D : TableDelegate] @ui.Element for TableRowCells[D] with fn prepaint(
  self,
  bounds,
  window,
) {
  let pending : Array[(@ui.AnyElement, @ui.LayoutRoot, Float, Float)] = []
  let mut scroll_x : Float = 0.0
  // 在表格的更新里构建格子；布局和预绘制放在更新之外，里面的元素可以读表格状态
  self.table.update(window.app(), (table, cx) => {
    let (scrollable, (start, end)) = match self.row {
      Some(_) => {
        let cols = table.visible_body_cols(self.scrollable, window, cx)
        scroll_x = cols.scroll_x
        (cols.scrollable, cols.visible)
      }
      None =>
        (
          self.scrollable,
          table_header_col_range(
            table.col_origins,
            self.scrollable,
            table.scroll_x(),
            table.viewport_width(window),
          ),
        )
    }
    let base = table.col_origins[scrollable.0]
    for col_ix in start..<end {
      let width = table.col_groups[col_ix].width
      let x = table.col_origins[col_ix] - base
      match self.row {
        Some(row_ix) =>
          pending.push(
            (
              table.render_scrollable_cell(row_ix, col_ix, window, cx),
              table.cell_roots.root((row_ix, col_ix), window),
              x,
              width,
            ),
          )
        None =>
          pending.push(
            (
              table.render_th(col_ix, @ui.div().w(width).h_full(), window, cx),
              table.head_roots.root(col_ix, window),
              x,
              width,
            ),
          )
      }
    }
  })
  let place = () => {
    for item in pending {
      let (cell, root, x, width) = item
      cell.layout_as_root(
        root,
        Definite(width),
        Definite(bounds.height),
        window,
      )
      |> ignore
      cell.prepaint_at(bounds.x + x - scroll_x, bounds.y, window)
      self.items.push(cell)
    }
  }
  if self.row is Some(_) {
    window.with_content_mask(bounds, place)
  } else {
    place()
  }
}

///|
impl[D : TableDelegate] @ui.Element for TableRowCells[D] with fn paint(
  self,
  _bounds,
  window,
) {
  for item in self.items {
    item.paint(window)
  }
}

///|
impl[D : TableDelegate] @ui.IntoElement for TableRowCells[D] with fn into_any(
  self,
) {
  @ui.AnyElement::new(self)
}

///|
/// 表格自己的滚轮：盖在表格上，最先登记（根元素的第一个子元素），捕获阶段处理
/// 按着 Shift 的竖向滚轮，抢在表体的回弹元素和两个 `ScrollableMask` 之前：它们
/// 只看纵向分量。`on_wheel` 返回要不要拦住事件。
priv struct TableWheel {
  on_wheel : (@ui.ScrollWheelEvent, @ui.Window, @ui.App) -> Bool
  mut hitbox : @ui.HitboxId?
}

///|
impl @ui.Element for TableWheel with fn request_layout(_self, window) {
  let style = @ui.Style::new()
  style.position = Absolute
  style.inset = @ui.Sides::all(Px(0.0))
  window.request_layout(style, [])
}

///|
/// 不挡住下面元素的命中区域：只用来判断鼠标在不在表格上、有没有被别的元素盖住。
impl @ui.Element for TableWheel with fn prepaint(self, bounds, window) {
  self.hitbox = Some(window.insert_hitbox(bounds))
}

///|
impl @ui.Element for TableWheel with fn paint(self, _bounds, window) {
  guard self.hitbox is Some(hitbox) else { return }
  let on_wheel = self.on_wheel
  window.on_mouse_event((event, phase, window, app) => {
    if phase is Capture &&
      event is ScrollWheel(e) &&
      window.is_hovered(hitbox) &&
      on_wheel(e, window, app) {
      window.stop_propagation()
    }
  })
}

///|
impl @ui.IntoElement for TableWheel with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
fn zero_edges() -> @scene.Edges {
  @scene.Edges::all(0.0)
}

///|
/// 把 `f` 的结果画在 (`x`, 0)、宽 `width`、和所在行一样高的绝对定位格子里。
fn table_slot(x : Float, width : Float) -> @ui.Div {
  @ui.div().absolute().left(x).top(0.0).w(width).h_full()
}

///|
/// 一个单元格的底：表头和数据单元格共用的尺寸、内边距、对齐和裁剪。单元格是
/// 块级的，内容占满它的宽度；文字不换行，超出的部分裁剪（不加省略号）。
fn[D] TableState::render_cell(
  self : TableState[D],
  col_ix : Int32,
  app : @ui.App,
) -> @ui.Div {
  let group = self.col_groups[col_ix]
  let cell = table_cell_size(
    @ui.div().w_full().h_full().overflow_hidden().whitespace_nowrap(),
    self.options.size,
  )
  // 文字对齐是继承的，所以这里同时对齐表头的列名和委托画的单元格文字，不改
  // 单元格的布局。左、右读作起点、终点，从右往左的界面里要互换
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  match (group.column.align, rtl) {
    (Center, _) => cell.text_center() |> ignore
    (Right, false) | (Left, true) => cell.text_right() |> ignore
    (Right, true) => cell.text_left() |> ignore
    _ => ()
  }
  if group.column.paddings is Some(padding) {
    cell.pl(padding.left).pr(padding.right).pt(padding.top).pb(padding.bottom)
    |> ignore
  }
  cell
}

///|
/// 单元格选择模式下的行首列：窄窄的一格，点击选中整行。
fn[D : TableDelegate] TableState::render_row_header_cell(
  self : TableState[D],
  row_ix : Int32,
  is_head : Bool,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let theme = Theme::global()
  let cell = table_cell_size(
    @ui.div()
    .id("row-header-\{row_ix}")
    .w(self.row_header_width())
    .h_full()
    .border_r(1.0)
    .border_color(theme.colors.table_row_border)
    .bg(theme.tokens.table_head)
    .flex_none(),
    self.options.size,
  )
  if !is_head && self.row_selectable {
    cell.on_click(
      cx.listener((this, e : @ui.ClickEvent, window, cx) => {
        window.stop_propagation()
        if this.selects_row_on_click(e.modifiers) {
          this.select_row(row_ix, Some(window), cx)
        }
      }),
    )
    |> ignore
  }
  if window.accessibility_recording() {
    // 行首列只是点一下选中整行的窄条：读屏用数据行本身的点击，不单独出现
    cell.a11y_exclude() |> ignore
  }
  cell.into_any()
}

///|
/// 固定列区域内边缘的一条细线（左固定列的右边缘、右固定列的左边缘）。
fn[D] TableState::render_fixed_cols_border(
  self : TableState[D],
  side : ColumnFixed,
) -> @ui.AnyElement? {
  if !self.options.fixed_cols_border {
    return None
  }
  let line = @ui.div()
    .absolute()
    .top(0.0)
    .bottom(0.0)
    .w(1.0)
    .bg(Theme::global().colors.border)
  match side {
    ColumnFixed::Left => line.right(0.0) |> ignore
    ColumnFixed::Right => line.left(0.0) |> ignore
  }
  Some(line.into_any())
}

///|
/// 调宽手柄：带抓取范围的一条，拖动改 `target` 列的宽度，双击把它调到刚好放下
/// 内容。不画样式，只处理事件；挡住下面的表头单元格，所以手柄上的拖动不会变成
/// 移动列。和 gpui-kit 一样：按下时记下起点，`on_drag` 开始拖动（不要预览），
/// `on_drag_move` 跟着鼠标改列宽。
fn[D : TableDelegate] table_resize_handle_band(
  target : Int32,
  id : String,
  cx : @ui.Context[TableState[D]],
) -> @ui.Div {
  h_flex()
  .id(id)
  .occlude()
  .cursor(ResizeColumn)
  .on_drag_move(
    col_resize,
    cx.listener((this, e : @ui.DragMoveEvent[ResizeCol], window, cx) => {
      this.on_resize_drag_move(e, window, cx)
    }),
  )
  .on_drag(col_resize, { table: cx.entity().id(), ix: target, }, (_, _, _, app) => {
    @ui.Empty::view(app)
  })
  .on_mouse_down(
    Left,
    cx.listener((this, e : @ui.MouseDownEvent, window, cx) => {
      this.on_resize_press(target, e.position, window, cx)
    }),
  )
}

///|
/// 在第 `ix` 列的调宽手柄上按下：记下按下的位置和列宽；双击把它调到刚好放下内容。
fn[D : TableDelegate] TableState::on_resize_press(
  self : TableState[D],
  ix : Int32,
  position : @ui.Point,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.focus_handle.focus(window)
  self.resize_origin = match self.col_width(ix) {
    Some(width) => Some({ x: position.x, width, })
    None => None
  }
  let clicks = window.click_count()
  if clicks == 1 {
    self.fitted_col = None
  } else if clicks == 2 && self.fit_col(ix, window, cx) {
    self.fitted_col = Some(ix)
  }
}

///|
/// 调宽拖动中的一次移动：每个手柄都收到，按载荷里的列号改宽度。
fn[D : TableDelegate] TableState::on_resize_drag_move(
  self : TableState[D],
  e : @ui.DragMoveEvent[ResizeCol],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  // 别的表格的调宽
  if e.drag.table != cx.entity().id() {
    return
  }
  let ix = e.drag.ix
  // 双击适配之后的第二次按下也会开始拖动，会把适配好的边缘拖回鼠标下
  if self.fitted_col == Some(ix) {
    return
  }
  self.resizing_col = Some(ix)
  // 按下时的宽度加上鼠标之后移动的距离：列的左边缘不是定点，表格滚动、
  // 列变窄后滚动偏移被收回时都会动
  guard self.resize_origin is Some(origin) else { return }
  let position = e.event.position
  self.resize_cols(ix, origin.width + (position.x - origin.x), cx) |> ignore
  // 拖到表格边缘时顺带滚动
  self.scroll_table_by_col_resizing(position, ix, window)
}

///|
/// 左键松开：结束调宽，调过宽度就发 `ColumnWidthsChanged`。
fn[D] TableState::on_resize_end(
  self : TableState[D],
  cx : @ui.Context[TableState[D]],
) -> Unit {
  self.resize_origin = None
  if self.resizing_col is None {
    return
  }
  self.resizing_col = None
  cx.emit(self.events, ColumnWidthsChanged(self.col_widths()))
  cx.notify()
}

///|
/// 第 `ix` 列右边界上的手柄（在第 `ix` 列的表头里，伸出右边缘左侧的一半）。
fn[D : TableDelegate] TableState::render_resize_handle(
  self : TableState[D],
  ix : Int32,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement? {
  if !self.is_col_resizable(ix) {
    return None
  }
  let theme = Theme::global()
  let group = "table-\{cx.entity().id()}-resize-\{ix}"
  let hairline = @ui.div()
    .h_full()
    .w(1.0)
    .bg(theme.colors.table_row_border)
    .group_hover(group, r => r.bg(theme.colors.border))
  Some(
    table_resize_handle_band(ix, "resizable-handle-\{ix}", cx)
    .group(group)
    .absolute()
    .top(0.0)
    .right(0.0)
    .h_full()
    .w(table_handle_padding)
    .justify_end()
    .items_center()
    .child(hairline)
    .into_any(),
  )
}

///|
/// 第 `ix - 1` 列右边界上的手柄在第 `ix` 列里的另一半：画在本列自己的单元格
/// 之后，所以抓取范围伸进本列的那一半也归它，不会被本列的表头抢走拖动。
/// 第一个右固定列不跟着它前一列的宽度变化而动，所以那条边由它自己的手柄管。
fn[D : TableDelegate] TableState::render_leading_resize_handle(
  self : TableState[D],
  ix : Int32,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement? {
  let is_fixed_right = (ix : Int32) => {
    self.col_fixed &&
    ix >= 0 &&
    ix < self.col_groups.length() &&
    self.col_groups[ix].column.fixed == Some(Right)
  }
  let prev = ix - 1
  if prev < 0 ||
    !self.is_col_resizable(prev) ||
    (is_fixed_right(ix) && !is_fixed_right(prev)) {
    return None
  }
  Some(
    table_resize_handle_band(prev, "resizable-handle-leading-\{ix}", cx)
    .absolute()
    .top(0.0)
    .left(0.0)
    .h_full()
    .w(table_handle_padding)
    .into_any(),
  )
}

///|
/// 第 `col_ix` 列现在的排序状态，和多列排序里的优先级（从 1 数起）；这一列不能
/// 排序时为 `None`。
fn[D] TableState::sort_state(
  self : TableState[D],
  col_ix : Int32,
) -> (ColumnSort, Int32?)? {
  if !self.sortable {
    return None
  }
  let group = self.col_groups[col_ix]
  guard group.column.sort is Some(sort) else { return None }
  match self.sort_columns {
    Some(columns) => {
      let mut found : (ColumnSort, Int32?) = (Default, None)
      for i, entry in columns {
        if entry.0 == group.column.key {
          found = (entry.1, Some(i + 1))
          break
        }
      }
      Some(found)
    }
    None => Some((sort, None))
  }
}

///|
/// 表头里的排序图标：未排序时是淡淡的上下箭头，升序、降序时是对应图标；
/// 多列排序时带优先级数字，可以用键盘 Shift+回车加入排序。
fn[D : TableDelegate] TableState::render_sort_icon(
  self : TableState[D],
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement? {
  guard self.sort_state(col_ix) is Some((sort, priority)) else { return None }
  let theme = Theme::global()
  let (icon, is_on) = match sort {
    Ascending => (@icons.IconName::ArrowUpNarrowWide, true)
    Descending => (@icons.IconName::ArrowDownWideNarrow, true)
    Default => (@icons.IconName::ChevronsUpDown, false)
  }
  let color = theme.colors.secondary_foreground
  let secondary = theme.tokens.secondary
  let secondary_active = theme.tokens.secondary_active
  let button = @ui.div()
    .id("icon-sort-\{col_ix}")
    .flex()
    .flex_row()
    .items_center()
    .flex_none()
    .p(2.0)
    .rounded(theme.radius / 2.0)
    .text_color(if is_on { color } else { color.opacity(0.5) })
    .hover(r => r.bg(secondary).text_color(color))
    .active(r => r.bg(secondary_active).text_color(color))
    // 图标在可拖动的表头里：按下时不让表头开始拖动，点击才能到图标上
    .on_mouse_down(Left, (_, window, _) => window.stop_propagation())
    .on_click(
      cx.listener((this, e : @ui.ClickEvent, window, cx) => {
        this.perform_sort(col_ix, e.modifiers.shift, window, cx)
      }),
    )
    .child(@icons.icon(icon).size(rem(0.75)).decorative())
  if window.accessibility_recording() {
    let text = KitStrings::of(window)
    button
    .a11y_role(Button)
    .a11y_label(kit_format(text.sort, [self.col_groups[col_ix].column.name]))
    |> ignore
    match sort {
      Ascending => button.a11y_description(text.sorted_ascending) |> ignore
      Descending => button.a11y_description(text.sorted_descending) |> ignore
      Default => ()
    }
  }
  if priority is Some(priority) {
    button.child(@ui.div().text_size(rem(0.75)).child("\{priority}")) |> ignore
  }
  if self.sort_columns is Some(_) {
    // 多列排序：图标可以用 Tab 聚焦，Shift+回车加入排序
    let focus = window.use_focus_handle("sort-\{col_ix}").tab_stop(true)
    button
    .track_focus(focus)
    .focus(r => r.bg(secondary_active))
    .on_key_down(
      cx.listener((this, e : @ui.KeyDownEvent, window, cx) => {
        if e.keystroke.key == "enter" &&
          e.keystroke.modifiers.shift &&
          !e.is_held {
          this.perform_sort(col_ix, true, window, cx)
          window.stop_propagation()
        }
      }),
    )
    |> ignore
  }
  Some(button.into_any())
}

///|
/// 拖动列时在表头里的一次移动：鼠标在表头里就算出插入位置，不在就没有。
fn[D] TableState::on_col_drag_move(
  self : TableState[D],
  e : @ui.DragMoveEvent[DragColumn],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  let position = e.event.position
  let gap = if e.drag.table == cx.entity().id() &&
    e.bounds.contains(position.x, position.y) {
    self.drag_gap_at(position.x, e.drag.col_ix, window)
  } else {
    None
  }
  if self.col_drag_gap != gap {
    self.col_drag_gap = gap
    cx.notify()
  }
}

///|
/// 列放在表头上：把被拖的列插到指示的位置。
fn[D : TableDelegate] TableState::on_col_drop(
  self : TableState[D],
  drag : DragColumn,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Unit {
  if drag.table != cx.entity().id() {
    return
  }
  guard self.col_drag_gap is Some(gap) else { return }
  self.col_drag_gap = None
  let to_ix = if drag.col_ix < gap { gap - 1 } else { gap }
  self.move_column(drag.col_ix, to_ix, window, cx)
}

///|
/// 一列的表头：单元格（列名和排序图标）、两侧的调宽手柄、拖动列时的插入指示，
/// 放在列宽的 `wrapper` 里（固定列是绝对定位的格子，滚动列是单独布局的根）。
fn[D : TableDelegate] TableState::render_th(
  self : TableState[D],
  col_ix : Int32,
  wrapper : @ui.Div,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let theme = Theme::global()
  let group = self.col_groups[col_ix]
  let movable = self.col_movable && group.column.movable
  if self.delegate.th_bg(col_ix, cx.app()) is Some(background) {
    wrapper.bg(background) |> ignore
  }
  let cell = self.render_cell(col_ix, cx.app()).id("col-header-\{col_ix}")
  // 表头比一行矮时没有给内边距留的地方，列名在里面居中；列自己的内边距照旧
  if self.options.header_row_height is Some(_) && group.column.paddings is None {
    cell.pt(0.0).pb(0.0) |> ignore
  }
  let content = h_flex()
    .size_full()
    .justify_between()
    .items_center()
    .child(self.delegate.render_th(col_ix, window, cx))
  // 列自己改了内边距时，给排序图标留出默认的右边距
  if group.column.paddings is Some(padding) {
    let offset = self.options.size.table_cell_padding().right - padding.right
    content.pr(offset.max(0.0)) |> ignore
  }
  if self.render_sort_icon(col_ix, window, cx) is Some(icon) {
    content.child(icon) |> ignore
  }
  cell.child(content) |> ignore
  if window.accessibility_recording() {
    // 名字取列定义里的名字，委托自己画的表头内容（图标）也有名字
    cell
    .a11y_role(ColumnHeader)
    .a11y_label(group.column.name)
    .a11y_cell(self.header_layout.length() - 1, col_ix)
    |> ignore
    if self.sort_state(col_ix) is Some((sort, _)) {
      match sort {
        Ascending =>
          cell
          .a11y_sort(Ascending)
          .a11y_description(KitStrings::of(window).sorted_ascending)
          |> ignore
        Descending =>
          cell
          .a11y_sort(Descending)
          .a11y_description(KitStrings::of(window).sorted_descending)
          |> ignore
        Default => ()
      }
    }
    if self.col_selectable && group.column.selectable {
      cell.a11y_selected(self.selected_col() == Some(col_ix)) |> ignore
    } else {
      // 点了也不选中这一列：读屏里不报可点
      cell.a11y_ignore_click() |> ignore
    }
  }
  cell.on_click(
    cx.listener((this, _ : @ui.ClickEvent, window, cx) => {
      this.on_col_head_click(col_ix, window, cx)
    }),
  )
  |> ignore
  if movable {
    let drag : DragColumn = {
      table: cx.entity().id(),
      col_ix,
      name: group.column.name,
      width: group.width,
    }
    cell
    .on_mouse_down(
      Left,
      cx.listener((this, _ : @ui.MouseDownEvent, window, _) => {
        this.focus_handle.focus(window)
      }),
    )
    .on_drag(col_reorder, drag, (drag, _, _, app) => {
      app.new_entity(_ => DragColumnPreview::{
        name: drag.name,
        width: drag.width,
      })
    })
    |> ignore
  }
  wrapper.child(cell) |> ignore
  // 调宽手柄：右边界上的一半和左边界上的另一半
  if self.render_resize_handle(col_ix, cx) is Some(handle) {
    wrapper.child(handle) |> ignore
  }
  if self.render_leading_resize_handle(col_ix, cx) is Some(handle) {
    wrapper.child(handle) |> ignore
  }
  // 拖动列时的插入指示：画在间隙所在列的左边缘，最后的间隙画在最后一列的右边缘
  // 用绝对定位的竖条，不用边框，免得挤动单元格内容
  if self.col_drag_gap is Some(gap) && cx.app().has_active_drag() {
    let last_gap = col_ix + 1 == self.col_groups.length()
    if gap == col_ix || (last_gap && gap == col_ix + 1) {
      let bar = @ui.div()
        .absolute()
        .top(0.0)
        .bottom(0.0)
        .w(2.0)
        .bg(theme.colors.drag_border)
      if gap == col_ix + 1 {
        bar.right(0.0) |> ignore
      } else {
        bar.left(0.0) |> ignore
      }
      wrapper.child(bar) |> ignore
    }
  }
  wrapper.into_any()
}

///|
/// 表头的一个区域（左固定、横向滚动、右固定）里的各行：分组表头行在上，叶子
/// 表头行在最下。`cols` 是这个区域管的列，格子按区域里的内容坐标摆。横向滚动
/// 区域的叶子行是一个 `TableRowCells`：只在预绘制时构建看得见的列，各自单独
/// 布局，滚动经过列边界时外层的布局树不变（gpui-kit 在这里用左右两个占位元素
/// 只画看得见的列）。
fn[D : TableDelegate] TableState::render_header_rows(
  self : TableState[D],
  cols : (Int32, Int32),
  scrolls : Bool,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> Array[@ui.AnyElement] {
  let theme = Theme::global()
  let (from, to) = cols
  let base = self.col_origins[from]
  let rows = []
  let layout = self.header_layout
  for row_ix, cells in layout {
    let row = @ui.div()
      .w_full()
      .h(self.header_row_height())
      .flex_none()
      .border_b(1.0)
      .border_color(theme.colors.border)
    if window.accessibility_recording() {
      row.a11y_role(Row).a11y_row_index(row_ix) |> ignore
    }
    if scrolls && row_ix + 1 == layout.length() {
      row.child(TableRowCells::new(cx.entity(), None, cols)) |> ignore
    } else {
      for cell in cells {
        if cell.start_leaf_col_ix < from || cell.start_leaf_col_ix >= to {
          continue
        }
        let x = self.col_origins[cell.start_leaf_col_ix] - base
        if cell.is_leaf {
          guard cell.leaf_col_ix is Some(ix) else { continue }
          let slot = table_slot(x, self.col_groups[ix].width)
          row.child(self.render_th(ix, slot, window, cx)) |> ignore
        } else {
          let slot = table_slot(x, cell.width).child(
            self.delegate.render_group_th(
              cell.label,
              cell.col_span,
              cell.width,
              window,
              cx,
            ),
          )
          if window.accessibility_recording() {
            slot
            .a11y_role(ColumnHeader)
            .a11y_label(cell.label)
            .a11y_cell(row_ix, cell.start_leaf_col_ix)
            .a11y_span(1, cell.col_span)
            |> ignore
          }
          row.child(slot) |> ignore
        }
      }
    }
    if scrolls {
      let end = self.col_origins[to] - base
      row.child(
        table_slot(end, self.delegate.last_empty_col_width()).child(
          self.delegate.render_last_empty_col(window, cx),
        ),
      )
      |> ignore
    }
    rows.push(row.into_any())
  }
  rows
}

///|
/// 表头：行首列、左固定列、横向滚动区域、右固定列，从左到右。
fn[D : TableDelegate] TableState::render_table_header(
  self : TableState[D],
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let theme = Theme::global()
  let (left_end, right_start) = self.scrollable_cols()
  let total = self.col_groups.length()
  let header = self.delegate.render_header(window, cx).id("header")
  let style = header.style()
  header.flex().flex_row().items_stretch().flex_none() |> ignore
  if style.width == @ui.Length::Auto {
    header.w_full() |> ignore
  }
  header.h(self.header_band_height()) |> ignore
  if window.accessibility_recording() {
    header.a11y_role(RowGroup) |> ignore
  }
  // 拖动列时：算插入位置，放在表头上就把列插过去
  header
  .on_drag_move(
    col_reorder,
    cx.listener((this, e : @ui.DragMoveEvent[DragColumn], window, cx) => {
      this.on_col_drag_move(e, window, cx)
    }),
  )
  .on_drop(
    col_reorder,
    cx.listener((this, drag : DragColumn, window, cx) => {
      this.on_col_drop(drag, window, cx)
    }),
  )
  |> ignore
  if style.background is None {
    header.bg(theme.tokens.table_head) |> ignore
  }
  if style.text.color is None {
    header.text_color(theme.colors.table_head_foreground) |> ignore
  }
  if self.cell_selectable && self.row_header {
    header.child(self.render_row_header_cell(0, true, window, cx)) |> ignore
  }
  if left_end > 0 {
    let region = @ui.div()
      .flex_none()
      .w(self.fixed_left_width())
      .h_full()
      .flex()
      .flex_col()
      .children(self.render_header_rows((0, left_end), false, window, cx))
    if self.render_fixed_cols_border(Left) is Some(line) {
      region.child(line) |> ignore
    }
    header.child(region) |> ignore
  }
  // 横向滚动区域是真的滚动容器，用滚动句柄（和 gpui-kit 的表头一样），格子
  // 按内容坐标摆，框架负责平移、裁剪和收回超出范围的偏移；滚动条自己画，所以
  // 不要框架的
  let scroller = @ui.div()
    .flex_1()
    .h_full()
    .overflow_x_scroll(self.h_scroll)
    .hide_scrollbars()
    .flex()
    .flex_col()
    .children(
      self.render_header_rows((left_end, right_start), true, window, cx),
    )
  // 只画看得见的列，内容的总宽度由一个不占位置的元素撑出来
  scroller.child(
    @ui.div()
    .absolute()
    .left(0.0)
    .top(0.0)
    .w(self.scrollable_content_width())
    .h(0.0),
  )
  |> ignore
  header.child(scroller) |> ignore
  if right_start < total {
    let region = @ui.div()
      .flex_none()
      .w(self.fixed_right_width())
      .h_full()
      .flex()
      .flex_col()
      .children(
        self.render_header_rows((right_start, total), false, window, cx),
      )
    if self.render_fixed_cols_border(Right) is Some(line) {
      region.child(line) |> ignore
    }
    header.child(region) |> ignore
  }
  header.into_any()
}

///|
/// 数据单元格，放在列宽的 `wrap` 里（固定列是绝对定位的格子，滚动列是单独布局
/// 的根）：选中、右键标记，单元格选择模式下的点击、右键。
fn[D : TableDelegate] TableState::render_body_cell(
  self : TableState[D],
  row_ix : Int32,
  col_ix : Int32,
  wrap : @ui.Div,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let theme = Theme::global()
  let group = self.col_groups[col_ix]
  let is_cell_selected = self.selected_cell() == Some((row_ix, col_ix))
  let is_cell_right_clicked = self.right_clicked_cell == Some((row_ix, col_ix))
  // 列选择模式下被选中的列整列着色；`selected_col` 在别的模式下是 `None`，
  // 选中单元格时不会把它所在的列也染上
  if self.col_selectable &&
    group.column.selectable &&
    self.selected_col() == Some(col_ix) {
    wrap.bg(theme.tokens.table_active) |> ignore
  }
  let cell = self
    .render_cell(col_ix, cx.app())
    .id("table-cell-\{row_ix}:\{col_ix}")
  cell.child(self.delegate.render_td(row_ix, col_ix, window, cx)) |> ignore
  if window.accessibility_recording() {
    // 位置按整张表数：表头行在前，虚拟化时没画出来的行也算在内；冻结列、横向滚出
    // 去的列的格子照样报真实的行列号
    cell
    .a11y_role(if self.cell_selectable { GridCell } else { Cell })
    .a11y_cell(self.header_layout.length() + row_ix, col_ix)
    |> ignore
    if self.delegate.cell_label(row_ix, col_ix, cx.app()) is Some(label) {
      cell.a11y_label(label) |> ignore
    }
    if self.cell_selectable {
      cell.a11y_selected(is_cell_selected) |> ignore
    }
  }
  if is_cell_selected {
    cell.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(0.0)
      .bg(theme.tokens.table_active)
      .border(1.0)
      .border_color(theme.colors.table_active_border),
    )
    |> ignore
  } else if is_cell_right_clicked {
    cell.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(0.0)
      .border(1.0)
      .border_color(theme.colors.table_active_border.opacity(0.5)),
    )
    |> ignore
  }
  if self.cell_selectable {
    cell
    .on_click(
      cx.listener((this, e : @ui.ClickEvent, window, cx) => {
        this.on_cell_click(e, row_ix, col_ix, window, cx)
      }),
    )
    .on_mouse_down(
      Right,
      cx.listener((this, _ : @ui.MouseDownEvent, window, cx) => {
        this.on_cell_right_click(row_ix, col_ix, window, cx)
      }),
    )
    |> ignore
  }
  wrap.child(cell).into_any()
}

///|
/// 横向滚动区域里的一个数据单元格（gpui-kit 的 `render_scrollable_cell`）：由
/// `TableRowCells` 在预绘制时构建，单独布局在列宽 x 行高里。
fn[D : TableDelegate] TableState::render_scrollable_cell(
  self : TableState[D],
  row_ix : Int32,
  col_ix : Int32,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let wrap = @ui.div().w(self.col_groups[col_ix].width).h_full()
  self.render_body_cell(row_ix, col_ix, wrap, window, cx)
}

///|
/// 固定列区域里一行的单元格。
fn[D : TableDelegate] TableState::render_fixed_cells(
  self : TableState[D],
  row_ix : Int32,
  cols : (Int32, Int32),
  side : ColumnFixed,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let (from, to) = cols
  let base = self.col_origins[from]
  let region = @ui.div().flex_none().w(self.col_origins[to] - base).h_full()
  for col_ix in from..<to {
    let slot = table_slot(
      self.col_origins[col_ix] - base,
      self.col_groups[col_ix].width,
    )
    region.child(self.render_body_cell(row_ix, col_ix, slot, window, cx))
    |> ignore
  }
  if self.render_fixed_cols_border(side) is Some(line) {
    region.child(line) |> ignore
  }
  region.into_any()
}

///|
/// 读屏里数据行的名字：委托的 `row_label`，没有就连起各列的 `cell_text`，再没有就是
/// “第 N 行”。行是可点的，一定要有名字。
fn[D : TableDelegate] TableState::a11y_row_name(
  self : TableState[D],
  row_ix : Int32,
  window : @ui.Window,
  app : @ui.App,
) -> String {
  if self.delegate.row_label(row_ix, app) is Some(label) {
    return label
  }
  let parts = []
  for col_ix in 0..<self.col_groups.length() {
    let text = self.delegate.cell_text(row_ix, col_ix, app)
    if text != "" {
      parts.push(text)
    }
  }
  if parts.is_empty() {
    kit_format(KitStrings::of(window).row, ["\{row_ix + 1}"])
  } else {
    parts.join(", ")
  }
}

///|
/// 一行：数据行，或者条纹表格补在最后一行之后的空行。
fn[D : TableDelegate] TableState::render_table_row(
  self : TableState[D],
  row_ix : Int32,
  rows_count : Int32,
  is_filled : Bool,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let theme = Theme::global()
  let row_height = self.row_height()
  let is_stripe_row = self.options.stripe && row_ix % 2 != 0
  let tr = self.delegate.render_tr(row_ix, window, cx).id("row-\{row_ix}")
  let style = tr.style()
  tr.flex().flex_row() |> ignore
  if style.align_items is None {
    tr.items_center() |> ignore
  }
  if style.width == @ui.Length::Auto {
    tr.w_full() |> ignore
  }
  if style.height == @ui.Length::Auto {
    tr.h(row_height) |> ignore
  }
  let (left_end, right_start) = self.scrollable_cols()
  let total = self.col_groups.length()
  if row_ix >= rows_count {
    // 补在最后一行之后的空行：只有底线和条纹底色，一个撑开所有列宽度的空格
    // 让最后的空白列保持在原位
    if style.border_widths == zero_edges() {
      tr.border_b(1.0).border_color(theme.colors.table_row_border) |> ignore
    }
    if is_stripe_row && style.background is None {
      tr.bg(theme.tokens.table_even) |> ignore
    }
    if self.cell_selectable && self.row_header {
      tr.child(@ui.div().w(self.row_header_width()).h_full().flex_none())
      |> ignore
    }
    tr
    .child(@ui.div().flex_none().h_full().w(self.col_origins[total]))
    .child(
      @ui.div()
      .flex_none()
      .h_full()
      .w(self.delegate.last_empty_col_width())
      .child(self.delegate.render_last_empty_col(window, cx)),
    )
    |> ignore
    if window.accessibility_recording() {
      // 补满可视高度的空行不是数据
      tr.a11y_exclude() |> ignore
    }
    return tr.into_any()
  }
  let is_last_row = row_ix + 1 == rows_count
  // `selected_row()` 在选中单元格、列时是 `None`，它们不会让所在的行高亮
  let is_selected = self.selected_row() == Some(row_ix)
  let is_right_clicked = self.right_clicked_row == Some(row_ix)
  if window.accessibility_recording() {
    tr.a11y_role(Row).a11y_row_index(self.header_layout.length() + row_ix)
    |> ignore
    tr.a11y_label(self.a11y_row_name(row_ix, window, cx.app())) |> ignore
    if self.row_selectable {
      tr.a11y_selected(is_selected) |> ignore
    } else {
      tr.a11y_ignore_click() |> ignore
    }
  }
  let need_border = is_selected || !is_last_row || !is_filled
  if need_border && style.border_widths == zero_edges() {
    tr.border_b(1.0).border_color(theme.colors.table_row_border) |> ignore
  }
  if is_stripe_row && style.background is None {
    tr.bg(theme.tokens.table_even) |> ignore
  }
  tr.hover(r => {
    if is_selected || is_right_clicked {
      r
    } else {
      r.bg(theme.tokens.table_hover)
    }
  })
  |> ignore
  if self.cell_selectable && self.row_header {
    tr.child(self.render_row_header_cell(row_ix, false, window, cx)) |> ignore
  }
  if left_end > 0 {
    tr.child(self.render_fixed_cells(row_ix, (0, left_end), Left, window, cx))
    |> ignore
  }
  // 横向滚动的区域：看得见的列由 `TableRowCells` 在预绘制时构建、减去滚动偏移，
  // 最后的空白列贴在区域的右边
  tr.child(
    h_flex()
    .flex_1()
    .h_full()
    .overflow_hidden()
    .child(
      TableRowCells::new(cx.entity(), Some(row_ix), (left_end, right_start)),
    )
    .child(self.delegate.render_last_empty_col(window, cx)),
  )
  |> ignore
  if right_start < total {
    tr.child(
      self.render_fixed_cells(row_ix, (right_start, total), Right, window, cx),
    )
    |> ignore
  }
  // 选中行的底色：列表设置里开了 `active_highlight` 用表格的选中底色，否则用
  // 强调色
  if is_selected {
    let background = if ListSettings::global().active_highlight {
      theme.tokens.table_active
    } else {
      theme.tokens.accent
    }
    tr.bg(background) |> ignore
  }
  // 右键点中的行：边框描一圈选区颜色
  if is_right_clicked {
    tr
    .border_color(@scene.transparent)
    .child(
      @ui.div()
      .absolute()
      .top(if row_ix == 0 { 0.0 } else { -1.0 })
      .left(0.0)
      .right(0.0)
      .bottom(-1.0)
      .border(1.0)
      .border_color(theme.colors.selection),
    )
    |> ignore
  }
  tr.on_click(
    cx.listener((this, e : @ui.ClickEvent, window, cx) => {
      this.on_row_left_click(e, row_ix, window, cx)
    }),
  )
  |> ignore
  tr.into_any()
}

///|
/// 条纹表格在最后一行之后补多少行才能铺满可视高度。
fn calculate_extra_rows_needed(
  total_height : Float,
  actual_height : Float,
  row_height : Float,
) -> Int32 {
  let remaining = total_height - actual_height
  if remaining > 0.0 {
    floor_int(remaining / row_height)
  } else {
    0
  }
}

///|
/// 拖动列时跟着鼠标的列名卡片（`DragColumn` 的预览，与 gpui-kit 的相同）。
priv struct DragColumnPreview {
  name : String
  width : Float
}

///|
impl @ui.Render for DragColumnPreview with fn render(self, _window, _cx) {
  let theme = Theme::global()
  @ui.div()
  .px(rem(1.0))
  .py(rem(0.25))
  .bg(theme.tokens.table_head)
  .text_color(theme.colors.muted_foreground)
  .opacity(0.9)
  .border(1.0)
  .border_color(theme.colors.border)
  .shadow_md()
  .w(self.width)
  .min_w(100.0)
  .max_w(450.0)
  .child(self.name)
  .into_any()
}

///|
/// 表格的滚动条：纵向的在表头和冻结行下面、靠右；横向的在固定列之间、靠下。
/// 显示方式、淡入淡出和滑块变宽的动画都在这里按状态算好，元素只管画。
fn[D : TableDelegate] TableState::render_scrollbar(
  self : TableState[D],
  vertical : Bool,
  viewport : Float,
  content : Float,
  window : @ui.Window,
  cx : @ui.Context[TableState[D]],
) -> @ui.AnyElement {
  let app = cx.app()
  let now = app.now()
  let mode = match self.options.scrollbar_mode {
    Some(mode) => mode
    None => ScrollbarMode::Scrolling
  }
  let state = if vertical { self.v_scrollbar } else { self.h_scrollbar }
  let offset = if vertical { self.scroll_y() } else { self.scroll_x() }
  let name = if vertical { "table-vscroll" } else { "table-hscroll" }
  if offset != state.last_offset {
    state.last_offset = offset
    state.last_scroll_time = Some(now)
  }
  let visible = table_scrollbar_hover_keeps_visible(
      mode,
      state.hovered,
      state.opacity > 0.0,
    ) ||
    table_scrollbar_wants_visible(
      mode,
      state.hovered,
      state.dragging,
      state.last_scroll_time,
      now,
    )
  // 最后一次滚动之后保持显示一段时间，到点重画一次让它开始淡出
  if state.last_scroll_time is Some(t) && now - t < table_scrollbar_idle {
    window.request_frame_at(t + table_scrollbar_idle)
  }
  let target : Float = if visible { 1.0 } else { 0.0 }
  let opacity : Float = if mode == ScrollbarMode::Always {
    1.0
  } else {
    window.transition(
      target,
      @ui.Transition::new(
        if visible {
          table_scrollbar_enter
        } else {
          table_scrollbar_exit
        },
      ),
      id=name + "-opacity",
    )
  }
  state.opacity = opacity
  let hot = state.dragging || state.thumb_hovered
  let width_target : Float = if hot {
    table_scrollbar_thumb_active
  } else {
    table_scrollbar_thumb
  }
  let thumb_width : Float = window.transition(
    width_target,
    @ui.Transition::new(table_scrollbar_expand),
    id=name + "-width",
  )
  let entity = cx.entity()
  let auto = @ui.Length::Auto
  let px = (v : Float) => @ui.Length::Px(v)
  let (inset, width, height) = if vertical {
    (
      @ui.Sides::{
        top: px(self.header_band_height() + self.frozen_height(app)),
        right: px(0.0),
        bottom: px(0.0),
        left: auto,
      },
      px(table_scrollbar_track),
      auto,
    )
  } else {
    (
      @ui.Sides::{
        top: auto,
        right: px(self.fixed_right_width()),
        bottom: px(0.0),
        left: px(self.row_header_width() + self.fixed_left_width()),
      },
      auto,
      px(table_scrollbar_track),
    )
  }
  let max_offset = (content - viewport).max(0.0)
  @ui.AnyElement::new(TableScrollbar::{
    vertical,
    inset,
    width,
    height,
    mode,
    state,
    viewport,
    content,
    offset,
    opacity,
    thumb_width,
    visible: visible || opacity > 0.0,
    set_offset: (value, _, app) => {
      state.last_scroll_time = Some(app.now())
      if vertical {
        self.set_scroll_y(value.clamp(min=0.0, max=max_offset))
      } else {
        self.set_scroll_x(value.clamp(min=0.0, max=max_offset))
      }
    },
    notify: app => entity.notify(app),
    hitbox: None,
  })
}

///|
impl[D : TableDelegate] @ui.Render for TableState[D] with fn render(
  self,
  window,
  cx,
) {
  let app = cx.app()
  let theme = Theme::global()
  let entity = cx.entity()
  let rows_count = self.delegate.rows_count(app)
  let loading = self.delegate.loading(app)
  self.update_text_growth(window)
  // 表格量出大小之后才能执行的滚动
  if self.bounds.height > 0.0 &&
    self.pending_scroll_to_row is Some((row, strategy)) {
    self.pending_scroll_to_row = None
    self.scroll_body_to_row(row, strategy, window, app)
  }
  if self.bounds.width > 0.0 && self.pending_scroll_to_col is Some(col) {
    self.pending_scroll_to_col = None
    if self.horizontal_offset_for_col(col, window) is Some(offset) {
      self.set_scroll_x(offset)
    }
  }
  self.clamp_scroll(window, app)
  let row_height = self.row_height()
  let frozen_rows = self.frozen_row_count_for(rows_count, self.bounds.height)
  let frozen_height = row_height * Float::from_int(frozen_rows)
  let scrollable_rows = rows_count - frozen_rows
  let body_height = self.body_height(window, app)
  let actual_height = row_height * Float::from_int(scrollable_rows)
  let extra_rows = calculate_extra_rows_needed(
    body_height, actual_height, row_height,
  )
  let render_rows_count = if self.options.stripe {
    scrollable_rows + extra_rows
  } else {
    scrollable_rows
  }
  let is_filled = body_height > 0.0 && body_height <= actual_height
  // 没有可滚动的行：可见范围是空的。有的话，虚拟列表在预绘制时构建看得见的行，
  // 那时再更新可见范围、加载更多（见下面的 `uniform_list`）
  if !loading && scrollable_rows == 0 {
    self.update_visible_range_if_need(
      (frozen_rows, frozen_rows),
      (frozen_rows, frozen_rows),
      true,
      window,
      cx,
    )
    if frozen_rows > 0 {
      self.load_more_if_need(rows_count, frozen_rows, window, cx)
    }
  }
  let root = @ui.div().id("table-state").size_full()
  root.child(TableProbe::{
    on_bounds: (bounds, window) => {
      let resized = bounds.width != self.bounds.width ||
        bounds.height != self.bounds.height
      self.bounds = bounds
      // 新的一帧：数据行要画的横向滚动列由第一个预绘制的数据行重新算
      self.visible_body_cols = None
      // 大小变了：虚拟滚动要按新大小重算要画的行和列
      if resized {
        entity.notify(window.app())
      }
    },
    on_mouse_up: (_, app) => {
      entity.update(app, (table, cx) => table.on_resize_end(cx))
    },
  })
  |> ignore
  // 按着 Shift 的竖向滚轮拨成横向，见 `TableState::on_shift_wheel`
  root.child(TableWheel::{
    on_wheel: (e, window, app) => {
      entity.update(app, (this, cx) => this.on_shift_wheel(e, window, cx))
    },
    hitbox: None,
  })
  |> ignore
  if loading {
    root.child(self.delegate.render_loading(self.options.size, window, cx))
    |> ignore
  } else {
    let inner = v_flex()
      .id("table-inner")
      .size_full()
      .overflow_hidden()
      .text_color(theme.colors.foreground)
      .child(self.render_table_header(window, cx))
    if frozen_rows > 0 {
      let frozen = v_flex()
        .id("table-frozen-rows")
        .w_full()
        .h(frozen_height)
        .flex_none()
      if window.accessibility_recording() {
        frozen.a11y_role(RowGroup) |> ignore
      }
      for row_ix in 0..<frozen_rows {
        frozen.child(
          self.render_table_row(row_ix, rows_count, is_filled, window, cx),
        )
        |> ignore
      }
      inner.child(frozen) |> ignore
    }
    if rows_count == 0 {
      inner.child(
        // 和 gpui-kit 相同：块级的 `div().size_full()`。块级布局里 `flex_1` 不起作用，
        // 高度靠百分比撑满表体
        @ui.div().size_full().child(self.delegate.render_empty(window, cx)),
      )
      |> ignore
    } else if render_rows_count > 0 {
      // 表体是虚拟列表（gpui-kit 的 `uniform_list`）：在预绘制时、按滚动偏移只
      // 构建看得见的行，各自单独布局；滚动不改布局样式
      let body_rows = @ui.div()
        .id("table-uniform-list")
        .size_full()
        .hide_scrollbars()
      if window.accessibility_recording() {
        // 表体的行组：保留滚动容器的滚动状态和动作
        body_rows.a11y_role(RowGroup) |> ignore
      }
      let list = body_rows
        |> @ui.uniform_list(self.v_scroll, render_rows_count, row_height, (
          start,
          end,
        ) => {
          let rows = []
          entity.update(window.app(), (table, cx) => {
            // 列表里的行号从冻结行之后数起
            let start = start + frozen_rows
            let end = end + frozen_rows
            table.load_more_if_need(rows_count, end, window, cx)
            table.update_visible_range_if_need(
              (start, end),
              (frozen_rows, rows_count),
              true,
              window,
              cx,
            )
            for row_ix in start..<end {
              rows.push(
                table.render_table_row(
                  row_ix, rows_count, is_filled, window, cx,
                ),
              )
            }
          })
          rows
        })
      // 滚到头再拖过去的回弹（gpui-kit 的 `ScrollBounce`）：纵向滚轮由它接管，
      // 位移在预绘制时加上，不改布局样式
      let bounce = ScrollBounce::new("table-scroll-bounce", self.v_scroll, list)
      if self.options.scroll_bounce is Some(enabled) {
        bounce.enabled(enabled) |> ignore
      }
      inner.child(
        @ui.div()
        .id("table-body")
        .w_full()
        .flex_1()
        .min_h(0.0)
        .overflow_hidden()
        .child(bounce),
      )
      |> ignore
    }
    root.child(inner) |> ignore
    // 滚动条
    let (show_vertical, show_horizontal) = self.options.scrollbar_visible
    if show_horizontal {
      root.child(
        self.render_scrollbar(
          false,
          self.viewport_width(window),
          self.scrollable_content_width(),
          window,
          cx,
        ),
      )
      |> ignore
    }
    if show_vertical && scrollable_rows > 0 {
      root.child(
        self.render_scrollbar(true, body_height, actual_height, window, cx),
      )
      |> ignore
    }
  }
  // 横向的滚轮：盖在表格上的遮罩拨同一个滚动句柄（gpui-kit 里是 `ScrollableMask`），
  // 表头的滚动区域和表体的单元格都读它的偏移
  root.child(ScrollableMask::new(Horizontal, self.h_scroll)) |> ignore
  // 纵向的滚轮：表头、冻结行和空白处也在表格上，滚轮照样滚表体（gpui-kit 里同样
  // 盖一层纵向的 `ScrollableMask`）；到头了让外层接着滚。鼠标在表体上时它自己包着
  // 的回弹元素先处理
  if !loading && scrollable_rows > 0 {
    root.child(ScrollableMask::new(Vertical, self.v_scroll)) |> ignore
  }
  // 右键：点到哪一行就记下哪一行，空白处和表头是 `None`；单元格自己会拦住事件
  root.on_mouse_down(
    Right,
    cx.listener((this, e : @ui.MouseDownEvent, _, cx) => {
      this.on_row_right_click(this.row_at(e.position.y, cx.app()), cx)
    }),
  )
  |> ignore
  // 点到表格外面：撤掉右键点过的行、单元格的标记
  if self.right_clicked_row is Some(_) || self.right_clicked_cell is Some(_) {
    root.on_mouse_down_out(
      cx.listener((this, _ : @ui.MouseDownEvent, _, cx) => {
        this.right_clicked_cell = None
        this.on_row_right_click(None, cx)
      }),
    )
    |> ignore
  }
  // 右键菜单放在外面一层：同一个元素上后登记的处理先收到，所以表格自己（里面
  // 一层）的右键处理要先把点中的行记下来，菜单的构造函数才读得到
  @ui.IntoElement::into_any(
    context_menu(
      @ui.div().size_full().child(root),
      "table-context-menu-\{cx.entity().id()}",
      table_menu_builder(cx.entity()),
    ),
  )
}

///|
/// 右键菜单的构造函数：右键点中了行就让委托往菜单里加项，其余情况原样交回
/// 空菜单（不显示）。右键点中的行由表格自己的右键处理先记下，它在菜单所在
/// 元素的里面一层，冒泡时先收到。
fn[D : TableDelegate] table_menu_builder(
  table : @ui.Entity[TableState[D]],
) -> MenuBuilder {
  (menu, window, cx) => {
    let app = cx.app()
    guard table.read(app).right_clicked_row is Some(row_ix) else { return menu }
    let mut result = menu
    table.update(app, (state, table_cx) => {
      result = state.delegate.context_menu(row_ix, menu, window, table_cx)
    })
    result
  }
}
