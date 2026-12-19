// 数据表格的行为测试：用真实的鼠标、键盘事件驱动，断言委托收到的回调、状态和
// 画出来的图元。

///|
/// 测试用的委托：`cols` 列、`rows` 行，列宽 100；记录建过哪些单元格。
priv struct TableTestDelegate {
  rows : Int32
  columns : Array[@kit.Column]
  built : Array[(Int32, Int32)]
  visible_rows : Array[(Int32, Int32)]
  visible_cols : Array[(Int32, Int32)]
  order : Array[(String, @kit.ColumnSort)]
  sorts : Array[(Int32, @kit.ColumnSort)]
  fits : Array[Int32]
  loading : Ref[Bool]
  fit_width : Ref[Float?]
  has_more : Ref[Bool]
  load_mores : Ref[Int32]
  th_colors : Array[@scene.Rgba?]
  /// 委托要不要往右键菜单里加项
  menu_enabled : Ref[Bool]
  /// 委托被要求构造右键菜单的行
  menu_rows : Array[Int32]
  /// 点过的右键菜单项：(标签, 行)
  menu_clicks : Array[(String, Int32)]
}

///|
fn table_columns(count : Int32) -> Array[@kit.Column] {
  Array::makei(count, i => @kit.Column::new("col-\{i}", "Col \{i}").width(100.0))
}

///|
fn TableTestDelegate::new(
  rows : Int32,
  columns : Array[@kit.Column],
) -> TableTestDelegate {
  {
    rows,
    columns,
    built: [],
    visible_rows: [],
    visible_cols: [],
    order: [],
    sorts: [],
    fits: [],
    loading: Ref(false),
    fit_width: Ref(None),
    has_more: Ref(false),
    load_mores: Ref(0),
    th_colors: [],
    menu_enabled: Ref(false),
    menu_rows: [],
    menu_clicks: [],
  }
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn columns_count(self, _) {
  self.columns.length()
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn rows_count(self, _) {
  self.rows
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn column(self, ix, _) {
  self.columns[ix]
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn render_td(
  self,
  row_ix,
  col_ix,
  _window,
  _cx,
) {
  self.built.push((row_ix, col_ix))
  @ui.div().child("\{row_ix}:\{col_ix}").into_any()
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn perform_sort(
  self,
  col_ix,
  sort,
  _window,
  _cx,
) {
  self.sorts.push((col_ix, sort))
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn perform_multi_sort(
  self,
  columns,
  _window,
  _cx,
) {
  self.order.clear()
  for entry in columns {
    self.order.push(entry)
  }
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn move_column(
  self,
  col_ix,
  to_ix,
  _window,
  _cx,
) {
  let column = self.columns.remove(col_ix)
  self.columns.insert(to_ix, column)
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn fit_column(
  self,
  col_ix,
  _window,
  _cx,
) {
  self.fits.push(col_ix)
  self.fit_width.val
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn loading(self, _) {
  self.loading.val
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn has_more(self, _) {
  self.has_more.val
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn load_more_threshold(_) {
  2
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn load_more(
  self,
  _window,
  _cx,
) {
  self.load_mores.val += 1
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn visible_rows_changed(
  self,
  range,
  _window,
  _cx,
) {
  self.visible_rows.push(range)
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn visible_columns_changed(
  self,
  range,
  _window,
  _cx,
) {
  self.visible_cols.push(range)
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn th_bg(self, ix, _) {
  if ix < self.th_colors.length() {
    match self.th_colors[ix] {
      Some(color) => Some(Solid(color))
      None => None
    }
  } else {
    None
  }
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn cell_label(
  _self,
  row_ix,
  col_ix,
  _,
) {
  Some("\{row_ix}:\{col_ix}")
}

///|
/// 画一个固定大小的表格的视图。
priv struct TableHarness {
  state : @ui.Entity[@kit.TableState[TableTestDelegate]]
  width : Float
  height : Float
  configure : (@kit.DataTable[TableTestDelegate]) -> @kit.DataTable[
    TableTestDelegate,
  ]
}

///|
impl @ui.Render for TableHarness with fn render(self, _window, _cx) {
  @ui.div()
  .w(self.width)
  .h(self.height)
  .child((self.configure)(@kit.DataTable::new(self.state)))
  .into_any()
}

///|
priv struct TableRig {
  t : @testing.Tester
  app : @ui.App
  window : @ui.Window
  state : @ui.Entity[@kit.TableState[TableTestDelegate]]
}

///|
/// 画到稳定为止：第一帧量出表格的大小，之后按它虚拟滚动。
fn TableRig::draw(self : TableRig) -> Unit {
  self.t.pump()
}

///|
/// 在 400x400 的测试窗口里画一个 `width`x`height` 的表格，跑 `body`。
fn table_run(
  delegate : TableTestDelegate,
  body : (TableRig) -> Unit raise,
  width~ : Float = 400.0,
  height~ : Float = 200.0,
  setup~ : (@kit.TableState[TableTestDelegate]) -> @kit.TableState[
    TableTestDelegate,
  ] = s => s,
  configure~ : (@kit.DataTable[TableTestDelegate]) -> @kit.DataTable[
    TableTestDelegate,
  ] = t => t,
  // 要看字形（对齐）的测试才用方块测试字体：没有字体时文字不出图元
  fonts~ : @testing.Fonts = Empty,
) -> Unit raise {
  kit_run(width=400.0, height=400.0, motion=true, fonts~, t => {
    let app = t.app()
    let state = app.new_entity(cx => setup(@kit.TableState::new(delegate, cx)))
    t.mount(_ => TableHarness::{ state, width, height, configure, }) |> ignore
    body({ t, app, window: t.window(), state, })
    // 滚过以后滚动条停留一会儿再淡出、滚过头的回弹：结束前播完
    t.pump_and_settle()
  })
}

///|
fn TableRig::table(self : TableRig) -> @kit.TableState[TableTestDelegate] {
  self.state.read(self.app)
}

///|
fn TableRig::update(
  self : TableRig,
  f : (
    @kit.TableState[TableTestDelegate],
    @ui.Context[@kit.TableState[TableTestDelegate]],
  ) -> Unit,
) -> Unit {
  self.state.update(self.app, f)
}

///|
fn TableRig::mouse_down(
  self : TableRig,
  x : Float,
  y : Float,
  shift~ : Bool = false,
) -> Unit {
  self.window.dispatch_mouse_event(
    Down({
      button: Left,
      position: { x, y, },
      modifiers: { ..@ui.Modifiers::none(), shift, },
    }),
  )
}

///|
fn TableRig::mouse_up(
  self : TableRig,
  x : Float,
  y : Float,
  shift~ : Bool = false,
) -> Unit {
  self.window.dispatch_mouse_event(
    Up({
      button: Left,
      position: { x, y, },
      modifiers: { ..@ui.Modifiers::none(), shift, },
    }),
  )
}

///|
fn TableRig::mouse_move(self : TableRig, x : Float, y : Float) -> Unit {
  self.window.dispatch_mouse_event(
    Move({ position: { x, y, }, modifiers: @ui.Modifiers::none(), }),
  )
}

///|
/// 点一下：先让时间过去 `gap` 毫秒（默认 1 秒，免得和上一次点击连成双击），
/// 移过去、按下、画一帧、松开、再画一帧。
fn TableRig::click(
  self : TableRig,
  x : Float,
  y : Float,
  shift~ : Bool = false,
  gap~ : Double = 1000.0,
) -> Unit {
  self.t.pump(ms=gap)
  self.mouse_move(x, y)
  self.mouse_down(x, y, shift~)
  self.draw()
  self.mouse_up(x, y, shift~)
  self.draw()
}

///|
/// 双击：两次点击间隔 80 毫秒。
fn TableRig::double_click(self : TableRig, x : Float, y : Float) -> Unit {
  self.click(x, y)
  self.click(x, y, gap=80.0)
}

///|
/// 按住 (`x0`, `y0`) 拖到 (`x1`, `y1`)，中间分几步移动，每步画一帧。
fn TableRig::drag(
  self : TableRig,
  x0 : Float,
  y0 : Float,
  x1 : Float,
  y1 : Float,
) -> Unit {
  self.t.pump(ms=1000.0)
  self.mouse_move(x0, y0)
  self.mouse_down(x0, y0)
  self.draw()
  for step in 1..<=6 {
    let t = Float::from_int(step) / 6.0
    self.mouse_move(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    self.draw()
  }
  self.mouse_up(x1, y1)
  self.draw()
}

///|
fn TableRig::wheel(
  self : TableRig,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Unit {
  self.t.scroll_at({ x, y, }, dx=-dx, dy=-dy)
}

///|
fn TableRig::key(self : TableRig, keys : String) -> Unit {
  self.t.press(keys)
}

///|
/// 第 `row_ix` 行（从 0 数起，数据行 32 高）中心的纵坐标：1 像素边框加 32 的表头。
fn table_row_y(row_ix : Int32) -> Float {
  1.0 + 32.0 + 32.0 * Float::from_int(row_ix) + 16.0
}

///|
/// 把焦点交给表格（点一下表头以外的位置会选中行，这里直接聚焦）。
fn TableRig::focus(self : TableRig) -> Unit {
  let handle = self.table().focus_handle()
  handle.focus(self.window)
  self.draw()
}

///|
impl @kit.TableDelegate for TableTestDelegate with fn context_menu(
  self,
  row_ix,
  menu,
  _window,
  _cx,
) {
  self.menu_rows.push(row_ix)
  if !self.menu_enabled.val {
    return menu
  }
  menu
  .item(
    @kit.PopupMenuItem::new("复制").on_click((_, _, _) => {
      self.menu_clicks.push(("复制", row_ix))
    }),
  )
  .item(
    @kit.PopupMenuItem::new("删除")
    .danger()
    .on_click((_, _, _) => self.menu_clicks.push(("删除", row_ix))),
  )
}

///|
/// 右键点 (`x`, `y`)：按下、松开，再画一帧。
fn TableRig::right_click(self : TableRig, x : Float, y : Float) -> Unit {
  self.t.tap_at({ x, y, }, button=Right)
}

///|
/// 弹出菜单的范围，没有打开的菜单时为空。菜单带三层投影（表格里没有别的投影），
/// 最外面是模糊为 0、外扩 1 像素的描边那一层，往里缩 1 像素就是菜单自己。
fn table_menu_bounds(window : @ui.Window) -> Array[@scene.Bounds] {
  let found = []
  for shadow in window.scene().shadows() {
    if shadow.blur_radius == 0.0 {
      let b = shadow.bounds
      found.push(
        @scene.Bounds::new(b.x + 1.0, b.y + 1.0, b.width - 2.0, b.height - 2.0),
      )
    }
  }
  found
}

///|
/// 订阅表格的事件，记在返回的数组里。
fn table_events(rig : TableRig) -> Array[@kit.TableEvent] {
  let events = []
  rig.table().events().subscribe((event, _) => events.push(event)) |> ignore
  events
}

///|
/// 场景里指定底色的矩形。
fn table_quads(
  window : @ui.Window,
  color : @scene.Rgba,
) -> Array[@scene.Bounds] {
  let found = []
  for quad in window.scene().quads().iter() {
    if quad.background == Solid(color) {
      found.push(quad.bounds)
    }
  }
  found
}

///|
test "虚拟滚动：只建看得见的行，滚动之后换成新的行，并通知委托可见范围" {
  let delegate = TableTestDelegate::new(1000, table_columns(3))
  table_run(delegate, height=200.0, rig => {
    // 表体 166 高，行高 32：看得见前 6 行（最后一行只露一半）
    delegate.built.clear()
    rig.update((_, cx) => cx.notify())
    rig.draw()
    let rows = delegate.built.map(cell => cell.0)
    assert_eq(rows.fold(init=0, (a, b) => a.max(b)), 5)
    assert_eq(delegate.built.length(), 6 * 3)
    assert_eq(rig.table().visible_range().rows(), (0, 6))
    // 滚轮向下 320 像素：第 10 行到第 15 行
    delegate.built.clear()
    rig.wheel(100.0, 100.0, 0.0, -320.0)
    assert_eq(rig.table().scroll_offset(), (0.0, 320.0))
    let rows = delegate.built.map(cell => cell.0)
    assert_eq(rows.fold(init=1000, (a, b) => a.min(b)), 10)
    assert_eq(rows.fold(init=0, (a, b) => a.max(b)), 15)
    assert_eq(rig.table().visible_range().rows(), (10, 16))
    assert_true(delegate.visible_rows.contains((10, 16)))
    // 滚过头：夹在最后一行
    rig.wheel(100.0, 100.0, 0.0, -1000000.0)
    let (_, y) = rig.table().scroll_offset()
    assert_eq(y, 32000.0 - 166.0)
  })
}

///|
test "虚拟滚动：横向只建看得见的列，滚动之后换列" {
  let delegate = TableTestDelegate::new(3, table_columns(40))
  table_run(delegate, width=400.0, rig => {
    // 可视宽度 398：前 3 列加一列溢出，再多画一列
    delegate.built.clear()
    rig.update((_, cx) => cx.notify())
    rig.draw()
    let cols = delegate.built.map(cell => cell.1)
    assert_eq(cols.fold(init=0, (a, b) => a.max(b)), 4)
    assert_eq(rig.table().visible_range().cols(), (0, 5))
    delegate.built.clear()
    rig.wheel(100.0, 100.0, -1000.0, 0.0)
    assert_eq(rig.table().scroll_offset().0, 1000.0)
    let cols = delegate.built.map(cell => cell.1)
    assert_eq(cols.fold(init=100, (a, b) => a.min(b)), 10)
    assert_eq(cols.fold(init=0, (a, b) => a.max(b)), 14)
    assert_eq(rig.table().visible_range().cols(), (10, 15))
    assert_true(cols.length() > 0)
  })
}

///|
test "固定列：横向滚动时左右两侧的固定列不动，中间的列滚走" {
  // 列 0 固定在左，列 9 固定在右，其余 100 宽
  let columns = table_columns(10)
  columns[0].fixed_left() |> ignore
  columns[9].fixed_right() |> ignore
  let delegate = TableTestDelegate::new(5, columns)
  table_run(delegate, setup=s => s.cell_selectable(true), rig => {
    let events = table_events(rig)
    let y = table_row_y(0)
    // 单元格选择模式左边多一格窄的行首列（12 像素）：左固定列在 13..113，
    // 可滚动区域在 113..（398 - 12 - 100 - 100 = 186 宽），右固定列在最右 100
    rig.click(60.0, y)
    rig.click(150.0, y)
    rig.click(350.0, y)
    assert_eq(events.filter(e => e is SelectCell(_, _)), [
      SelectCell(0, 0),
      SelectCell(0, 1),
      SelectCell(0, 9),
    ])
    // 滚动 300：可滚动区域里原来的第 4 列 (300..400) 从 113 开始
    rig.wheel(150.0, y, -300.0, 0.0)
    events.clear()
    rig.click(350.0, y)
    rig.click(150.0, y)
    assert_eq(events.filter(e => e is SelectCell(_, _)), [
      SelectCell(0, 9),
      SelectCell(0, 4),
    ])
    // 右固定列一直可见、第 4 列已经完全可见：滚动位置不动
    assert_eq(rig.table().scroll_offset().0, 300.0)
    // 左固定列和 gpui-kit 一样算可滚动区域的第一列：选中它会把滚动区域带回最左边
    events.clear()
    rig.click(60.0, y)
    assert_eq(events.filter(e => e is SelectCell(_, _)), [SelectCell(0, 0)])
    assert_eq(rig.table().scroll_offset().0, 0.0)
  })
}

///|
test "排序：点排序图标按 默认 → 降序 → 升序 → 默认 循环，换一列排序时别的列回到默认" {
  let columns = table_columns(3)
  columns[0].sortable() |> ignore
  columns[1].sortable() |> ignore
  let delegate = TableTestDelegate::new(5, columns)
  table_run(delegate, rig => {
    // 排序图标在表头右端：列右边缘往左 8 像素的内边距，再往左半个图标（8 像素）
    let icon : (Int32) -> Float = col => {
      1.0 + 100.0 * Float::from_int(col) + 100.0 - 16.0
    }
    let y : Float = 17.0
    rig.click(icon(0), y)
    rig.click(icon(0), y)
    rig.click(icon(0), y)
    assert_eq(delegate.sorts, [
      (0, @kit.ColumnSort::Descending),
      (0, Ascending),
      (0, Default),
    ])
    delegate.sorts.clear()
    rig.click(icon(0), y)
    rig.click(icon(1), y)
    // 列 0 被列 1 的排序重置回默认，再点它又从降序开始
    rig.click(icon(0), y)
    assert_eq(delegate.sorts, [
      (0, @kit.ColumnSort::Descending),
      (1, Descending),
      (0, Descending),
    ])
    // 没有排序的列：点同样的位置不会排序
    delegate.sorts.clear()
    rig.click(icon(2), y)
    assert_eq(delegate.sorts, [])
  })
}

///|
test "排序：多列排序按 Shift 点击加入、改变、取消次要排序，Shift+回车用键盘做同样的事" {
  let columns = [
    @kit.Column::new("region", "region").width(115.0).sortable(),
    @kit.Column::new("price", "price").width(115.0).sortable(),
    @kit.Column::new("name", "name").width(115.0).sortable(),
  ]
  let delegate = TableTestDelegate::new(1, columns)
  table_run(
    delegate,
    width=380.0,
    height=180.0,
    setup=s => s.multi_sort(true),
    rig => {
      let icon : (Int32) -> Float = col => {
        1.0 + 115.0 * Float::from_int(col) + 115.0 - 16.0
      }
      let y : Float = 17.0
      rig.click(icon(0), y)
      rig.click(icon(1), y, shift=true)
      assert_eq(delegate.order, [
        ("region", @kit.ColumnSort::Descending),
        ("price", Descending),
      ])
      // 列 1 再按 Shift 点：降序 → 升序，优先级不变
      rig.click(icon(1), y, shift=true)
      assert_eq(delegate.order, [
        ("region", @kit.ColumnSort::Descending),
        ("price", Ascending),
      ])
      // 列换位之后优先级仍按列的键，不按位置
      rig.update((table, cx) => {
        let window = rig.window
        table.move_column(1, 0, window, cx)
      })
      rig.draw()
      rig.click(icon(0), y, shift=true)
      assert_eq(delegate.order, [("region", @kit.ColumnSort::Descending)])
      // 不按 Shift 点别的列：替换整个排序
      rig.click(icon(2), y)
      assert_eq(delegate.order, [("name", @kit.ColumnSort::Descending)])
    },
  )
}

///|
test "调宽：拖表头右缘改列宽，夹在最小、最大宽度之间，松开时发 ColumnWidthsChanged" {
  let columns = table_columns(3)
  columns[1].min_width(60.0).max_width(150.0) |> ignore
  columns[2].resizable(false) |> ignore
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=500.0, rig => {
    let events = table_events(rig)
    let y : Float = 17.0
    // 列 0 的右边界在 101，手柄是边界两侧各 4 像素：从 99 拖
    rig.drag(99.0, y, 149.0, y)
    assert_eq(rig.table().col_width(0), Some(150.0))
    assert_eq(events.filter(e => e is ColumnWidthsChanged(_)), [
      ColumnWidthsChanged([150.0, 100.0, 100.0]),
    ])
    // 列 1 的范围是 60 到 150：它的右边界现在在 251，拖过头夹在 150
    rig.drag(249.0, y, 1000.0, y)
    assert_eq(rig.table().col_width(1), Some(150.0))
    // 右边界在 301，拖过头夹在 60
    rig.drag(299.0, y, -1000.0, y)
    assert_eq(rig.table().col_width(1), Some(60.0))
    // 不能调宽的列不动，也不发事件：它的右边界在 151 + 60 + 100 = 311
    let count = events.length()
    rig.drag(309.0, y, 400.0, y)
    assert_eq(rig.table().col_width(2), Some(100.0))
    assert_eq(events.length(), count)
    // 列 0：拖到负的夹在最小宽度 20，再拖过头夹在 1200
    rig.drag(149.0, y, -300.0, y)
    assert_eq(rig.table().col_width(0), Some(20.0))
    rig.drag(19.0, y, 5000.0, y)
    assert_eq(rig.table().col_width(0), Some(1200.0))
  })
}

///|
test "调宽：双击手柄让委托量内容，列宽是内容加单元格内边距，夹在范围内；再拖不会把边缘拖回去" {
  let columns = table_columns(2)
  columns[1].max_width(200.0) |> ignore
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=500.0, rig => {
    let events = table_events(rig)
    let y : Float = 17.0
    // 委托没给宽度：双击什么也不改
    rig.double_click(99.0, y)
    assert_eq(rig.table().col_width(0), Some(100.0))
    assert_true(delegate.fits.length() > 0)
    delegate.fits.clear()
    delegate.fit_width.val = Some(130.0)
    rig.double_click(99.0, y)
    // 130 加上左右各 8 像素的内边距
    assert_eq(rig.table().col_width(0), Some(146.0))
    assert_eq(delegate.fits, [0])
    assert_true(events.contains(ColumnWidthsChanged([146.0, 100.0])))
    // 超过最大宽度时夹住：列 1 的右边界在 1 + 146 + 100 = 247
    delegate.fit_width.val = Some(900.0)
    rig.double_click(245.0, y)
    assert_eq(rig.table().col_width(1), Some(200.0))
  })
}

///|
test "换位：拖表头到另一列的右半边，列移到那里，委托先收到 move_column，发 MoveColumn" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  table_run(delegate, width=400.0, rig => {
    let events = table_events(rig)
    // 拖第 0 列的表头（名字上，不是手柄）到第 1 列中心 151 的右边
    rig.drag(30.0, 17.0, 170.0, 17.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [MoveColumn(0, 1)])
    assert_eq(delegate.columns.map(c => c.key), ["col-1", "col-0", "col-2"])
    // 拖到没有变化的位置：不移动
    events.clear()
    rig.drag(30.0, 17.0, 60.0, 17.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [])
    // 拖出表头：松开时不移动
    rig.drag(30.0, 17.0, 250.0, 120.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [])
    assert_eq(delegate.columns.map(c => c.key), ["col-1", "col-0", "col-2"])
  })
}

///|
test "换位：不能移动的列拖不动；左固定列只能在固定区域里换位" {
  let columns = table_columns(4)
  columns[0].fixed_left() |> ignore
  columns[1].fixed_left() |> ignore
  columns[3].movable(false) |> ignore
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=600.0, rig => {
    let events = table_events(rig)
    // 第 3 列不能移动：拖走不是点击，什么也不会发生；原地点一下选中这一列
    rig.drag(330.0, 17.0, 20.0, 17.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [])
    assert_eq(rig.table().selected_col(), None)
    rig.click(330.0, 17.0)
    assert_eq(rig.table().selected_col(), Some(3))
    // 列 0 拖到可滚动区域里：不动（跨区域）
    rig.drag(30.0, 17.0, 330.0, 17.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [])
    // 列 0 拖到固定区域里列 1 的右半边：移动
    rig.drag(30.0, 17.0, 190.0, 17.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [MoveColumn(0, 1)])
  })
}

///|
test "选择：点行选中并发 SelectRow，双击发 DoubleClickedRow；点表头选中列；Esc 清除" {
  let delegate = TableTestDelegate::new(10, table_columns(3))
  table_run(delegate, rig => {
    let events = table_events(rig)
    rig.click(50.0, table_row_y(2))
    assert_eq(rig.table().selected_row(), Some(2))
    assert_eq(rig.table().selection(), @kit.TableSelection::Row(2))
    rig.double_click(50.0, table_row_y(3))
    assert_true(events.contains(DoubleClickedRow(3)))
    assert_eq(rig.table().selected_row(), Some(3))
    // 点表头选中列，行的选择让位
    rig.click(30.0, 17.0)
    assert_eq(rig.table().selection(), @kit.TableSelection::Column(0))
    assert_eq(rig.table().selected_row(), None)
    // 清除
    rig.focus()
    rig.key("escape")
    assert_eq(rig.table().selection(), @kit.TableSelection::NoSelection)
    assert_true(events.contains(ClearSelection))
    // 没有选择时 Esc 不处理，留给外层
    assert_false(
      rig.window.dispatch_key_down({
        keystroke: @ui.Keystroke::parse("escape"),
        is_held: false,
      }),
    )
  })
}

///|
test "键盘：上下方向键移动选中的行并滚进视野，到头时绕回；Home、End、PageUp、PageDown" {
  let delegate = TableTestDelegate::new(30, table_columns(3))
  table_run(delegate, rig => {
    let events = table_events(rig)
    rig.focus()
    rig.key("down")
    assert_eq(rig.table().selected_row(), Some(0))
    rig.key("down")
    rig.key("down")
    assert_eq(rig.table().selected_row(), Some(2))
    rig.key("up")
    assert_eq(rig.table().selected_row(), Some(1))
    // 第一行之前绕到最后一行，并滚到那里
    rig.key("home")
    assert_eq(rig.table().selected_row(), Some(0))
    rig.key("up")
    assert_eq(rig.table().selected_row(), Some(29))
    let (_, y) = rig.table().scroll_offset()
    assert_true(y > 0.0)
    // 最后一行之后绕回第一行
    rig.key("down")
    assert_eq(rig.table().selected_row(), Some(0))
    assert_eq(rig.table().scroll_offset().1, 0.0)
    rig.key("end")
    assert_eq(rig.table().selected_row(), Some(29))
    // 一页是可视高度放得下的行数：表体 166 高，5 行
    rig.key("home")
    rig.key("pagedown")
    assert_eq(rig.table().selected_row(), Some(5))
    rig.key("pagedown")
    assert_eq(rig.table().selected_row(), Some(10))
    rig.key("pageup")
    assert_eq(rig.table().selected_row(), Some(5))
    rig.key("pageup")
    rig.key("pageup")
    assert_eq(rig.table().selected_row(), Some(0))
    // 每次移动都发 SelectRow
    assert_true(events.contains(SelectRow(29)))
    // 选中的行总是完全在视野里
    rig.key("end")
    let (_, y) = rig.table().scroll_offset()
    assert_eq(y, 30.0 * 32.0 - 166.0)
  })
}

///|
test "键盘：不循环时到头就停；行不能选时方向键不动" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  table_run(delegate, setup=s => s.loop_selection(false), rig => {
    rig.focus()
    rig.key("down")
    rig.key("down")
    rig.key("down")
    rig.key("down")
    assert_eq(rig.table().selected_row(), Some(2))
    rig.key("home")
    rig.key("up")
    assert_eq(rig.table().selected_row(), Some(0))
    let delegate = TableTestDelegate::new(3, table_columns(3))
    table_run(delegate, setup=s => s.row_selectable(false), rig => {
      rig.focus()
      rig.key("down")
      assert_eq(rig.table().selected_row(), None)
      rig.click(50.0, table_row_y(1))
      assert_eq(rig.table().selected_row(), None)
    })
  })
}

///|
test "键盘：列选择模式用左右方向键换列，Home、End 到头尾" {
  let delegate = TableTestDelegate::new(3, table_columns(4))
  table_run(delegate, width=500.0, rig => {
    rig.focus()
    // 点表头选中列，进入列模式
    rig.click(30.0, 17.0)
    assert_eq(rig.table().selected_col(), Some(0))
    rig.key("right")
    rig.key("right")
    assert_eq(rig.table().selected_col(), Some(2))
    rig.key("left")
    assert_eq(rig.table().selected_col(), Some(1))
    rig.key("end")
    assert_eq(rig.table().selected_col(), Some(3))
    rig.key("right")
    assert_eq(rig.table().selected_col(), Some(0))
    rig.key("left")
    assert_eq(rig.table().selected_col(), Some(3))
    rig.key("home")
    assert_eq(rig.table().selected_col(), Some(0))
  })
}

///|
test "单元格选择：点单元格选中，方向键、Home、End、翻页在单元格间移动；双击、右键各发事件；没有行首列时再点一下升级成整行" {
  let delegate = TableTestDelegate::new(20, table_columns(3))
  table_run(delegate, setup=s => s.cell_selectable(true), rig => {
    let events = table_events(rig)
    // 行首列 12 像素，列 0 从 13 开始
    let x : (Int32) -> Float = col => 13.0 + 100.0 * Float::from_int(col) + 50.0
    rig.click(x(1), table_row_y(2))
    assert_eq(rig.table().selected_cell(), Some((2, 1)))
    assert_eq(rig.table().selection(), @kit.TableSelection::Cell(2, 1))
    assert_eq(rig.table().selected_row(), None)
    rig.focus()
    rig.key("right")
    assert_eq(rig.table().selected_cell(), Some((2, 2)))
    rig.key("right")
    assert_eq(rig.table().selected_cell(), Some((2, 0)))
    rig.key("down")
    assert_eq(rig.table().selected_cell(), Some((3, 0)))
    rig.key("end")
    assert_eq(rig.table().selected_cell(), Some((3, 2)))
    rig.key("home")
    assert_eq(rig.table().selected_cell(), Some((3, 0)))
    rig.key("pagedown")
    assert_eq(rig.table().selected_cell(), Some((8, 0)))
    rig.key("pageup")
    assert_eq(rig.table().selected_cell(), Some((3, 0)))
    // 双击单元格；先滚回顶部，等滚过头的橡皮筋弹回去，行的位置才是固定的
    rig.wheel(100.0, 100.0, 0.0, 100000.0)
    rig.rest()
    assert_eq(rig.table().scroll_offset().1, 0.0)
    rig.double_click(x(2), table_row_y(1))
    assert_true(events.contains(DoubleClickedCell(1, 2)))
    // 右键单元格：记下它，发 RightClickedCell
    rig.window.dispatch_mouse_event(
      Down({
        button: Right,
        position: { x: x(1), y: table_row_y(4), },
        modifiers: @ui.Modifiers::none(),
      }),
    )
    rig.draw()
    assert_true(events.contains(RightClickedCell(4, 1)))
    assert_eq(rig.table().right_clicked_cell(), Some((4, 1)))
    assert_eq(rig.table().right_clicked_row(), None)
    // 点行首列选中整行
    rig.click(6.0, table_row_y(3))
    assert_eq(rig.table().selected_row(), Some(3))
    // 隐藏行首列：第一次点选中单元格，再点同一个单元格升级成整行
    let delegate = TableTestDelegate::new(5, table_columns(3))
    table_run(delegate, setup=s => s.cell_selectable(true).row_header(false), rig => {
      rig.click(50.0, table_row_y(1))
      assert_eq(rig.table().selected_cell(), Some((1, 0)))
      rig.click(50.0, table_row_y(1))
      assert_eq(rig.table().selected_row(), Some(1))
    })
  })
}

///|
test "选择：Shift 点击行时，select_on_modifier_click 为假就不选这一行" {
  let delegate = TableTestDelegate::new(5, table_columns(3))
  table_run(delegate, setup=s => s.select_on_modifier_click(false), rig => {
    rig.click(50.0, table_row_y(1))
    assert_eq(rig.table().selected_row(), Some(1))
    rig.click(50.0, table_row_y(3), shift=true)
    assert_eq(rig.table().selected_row(), Some(1))
    let delegate = TableTestDelegate::new(5, table_columns(3))
    table_run(delegate, rig => {
      rig.click(50.0, table_row_y(1))
      rig.click(50.0, table_row_y(3), shift=true)
      assert_eq(rig.table().selected_row(), Some(3))
    })
  })
}

///|
test "程序设置选择：不滚动视野；键盘导航才把选中的行滚进来" {
  let delegate = TableTestDelegate::new(40, table_columns(1))
  table_run(delegate, rig => {
    // 选第 0 行，再滚到很远的地方
    rig.update((table, cx) => table.set_selected_row(0, cx))
    rig.update((table, cx) => table.scroll_to_row(39, rig.window, cx))
    rig.draw()
    let scrolled = rig.table().scroll_offset().1
    assert_true(scrolled > 0.0)
    // 再选别的屏幕外的行、单元格：视野不变
    rig.update((table, cx) => table.set_selected_row(2, cx))
    rig.draw()
    assert_eq(rig.table().scroll_offset().1, scrolled)
    rig.update((table, cx) => table.set_selected_cell(1, 0, cx))
    rig.draw()
    assert_eq(rig.table().scroll_offset().1, scrolled)
    rig.update((table, cx) => table.set_selection(Row(3), cx))
    rig.draw()
    assert_eq(rig.table().scroll_offset().1, scrolled)
    assert_eq(rig.table().selection(), @kit.TableSelection::Row(3))
    // 键盘导航把选中的行滚进视野：向下走一行到第 4 行，滚到视野里
    rig.focus()
    rig.key("down")
    assert_eq(rig.table().selected_row(), Some(4))
    assert_true(rig.table().scroll_offset().1 < scrolled)
    // set_selection(NoSelection) 清除
    rig.update((table, cx) => table.set_selection(NoSelection, cx))
    assert_eq(rig.table().selection(), @kit.TableSelection::NoSelection)
  })
}

///|
test "冻结行：表头下面的几行滚动时不动，scroll_to_row 按表格的行号，高度不够时少冻结" {
  let delegate = TableTestDelegate::new(40, table_columns(1))
  table_run(delegate, width=240.0, setup=s => s.frozen_rows(2), rig => {
    let events = table_events(rig)
    assert_eq(rig.table().frozen_row_count(rig.app), 2)
    // 冻结行在表头下面：第 1 行（下标 1）在 y = 1 + 32 + 32 + 16
    let frozen_y = table_row_y(1)
    rig.wheel(100.0, 150.0, 0.0, -96.0)
    assert_true(rig.table().visible_range().rows().0 > 2)
    // 滚走之后点冻结行的位置，选中的还是第 1 行
    rig.click(100.0, frozen_y)
    assert_true(events.contains(SelectRow(1)))
    // scroll_to_row 的行号是表格的行号，可滚动区域从冻结行之后数起
    rig.update((table, cx) => table.scroll_to_row(12, rig.window, cx))
    rig.draw()
    assert_eq(rig.table().visible_range().rows().0, 12)
    // 冻结的行数多于放得下的：少冻结，至少留一行可以滚
    rig.update((table, cx) => table.set_frozen_rows(100, cx))
    rig.draw()
    let frozen = rig.table().frozen_row_count(rig.app)
    assert_true(frozen >= 2 && frozen < 40)
    rig.update((table, cx) => table.scroll_to_row(39, rig.window, cx))
    rig.draw()
    let (start, end) = rig.table().visible_range().rows()
    assert_true(start <= 39 && 39 < end)
  })
}

///|
test "加载中：委托的 loading 为真时不建单元格也不画表头，恢复后重新出现；空表格显示空状态" {
  let delegate = TableTestDelegate::new(10, table_columns(3))
  table_run(delegate, rig => {
    assert_true(delegate.built.length() > 0)
    delegate.built.clear()
    delegate.loading.val = true
    rig.update((_, cx) => cx.notify())
    rig.draw()
    assert_eq(delegate.built, [])
    // 骨架屏：一行表头加四行数据，每行有骨架块
    let skeleton = @kit.Theme::global().colors.skeleton
    assert_true(table_quads(rig.window, skeleton).length() > 0)
    delegate.loading.val = false
    rig.update((_, cx) => cx.notify())
    rig.draw()
    assert_true(delegate.built.length() > 0)
    // 空表格：没有单元格，可见范围是 (0, 0)
    let delegate = TableTestDelegate::new(0, table_columns(3))
    table_run(delegate, rig => {
      assert_eq(delegate.built, [])
      assert_eq(rig.table().visible_range().rows(), (0, 0))
    })
  })
}

///|
test "表头底色：th_bg 填满整个表头单元格，包括内边距和排序控件的位置" {
  let columns = table_columns(3)
  columns[0].sortable().fixed_left() |> ignore
  columns[1].sortable() |> ignore
  let delegate = TableTestDelegate::new(1, columns)
  let first = @scene.rgb(0x224466U)
  let second = @scene.rgb(0x663322U)
  delegate.th_colors.push(Some(first))
  delegate.th_colors.push(Some(second))
  table_run(
    delegate,
    width=380.0,
    height=140.0,
    configure=t => t.bordered(false),
    rig => {
      let fills = table_quads(rig.window, first)
      assert_eq(fills.length(), 1)
      assert_eq(fills[0].width, 100.0)
      // 表头行 32 高，下边线占 1 像素
      assert_eq(fills[0].height, 31.0)
      let fills = table_quads(rig.window, second)
      assert_eq(fills.length(), 1)
      assert_eq(fills[0].width, 100.0)
      assert_eq(fills[0].x, 100.0)
    },
  )
}

///|
test "条纹：奇数行用 table_even 底色，行数不够时补空行铺满可视高度，补的空行不让表格滚动" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  table_run(delegate, height=300.0, configure=t => t.stripe(true), rig => {
    let even = @kit.Theme::global().colors.table_even
    let fills = table_quads(rig.window, even)
    // 第 1 行是条纹行，补的空行里第 3 行（下标 3）起每隔一行一条
    let ys = fills.map(b => b.y)
    assert_true(ys.contains(33.0 + 32.0))
    assert_true(ys.contains(33.0 + 32.0 * 3.0))
    assert_true(ys.contains(33.0 + 32.0 * 5.0))
    // 没有可滚动的内容：不能滚，也不停地重画
    assert_eq(rig.table().scroll_offset(), (0.0, 0.0))
    rig.draw()
    rig.draw()
    assert_false(rig.window.is_dirty())
  })
}

///|
test "右键：点中的行记下来并发 RightClickedRow，委托往菜单里加项就在鼠标处显示；点菜单项、按 Esc、点外面关闭" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  delegate.menu_enabled.val = true
  table_run(delegate, height=300.0, rig => {
    let events = table_events(rig)
    assert_eq(table_menu_bounds(rig.window), [])
    rig.right_click(50.0, table_row_y(1))
    assert_eq(rig.table().right_clicked_row(), Some(1))
    assert_true(events.contains(RightClickedRow(Some(1))))
    assert_eq(delegate.menu_rows, [1])
    // 菜单的左上角在鼠标位置
    let menus = table_menu_bounds(rig.window)
    assert_eq(menus.length(), 1)
    assert_eq(menus[0].x, 50.0)
    assert_eq(menus[0].y, table_row_y(1))
    // 点第一项：委托收到的行是右键点中的那一行，菜单随之关闭
    let menu = menus[0]
    rig.click(menu.x + menu.width / 2.0, menu.y + menu.height * 0.25)
    assert_eq(delegate.menu_clicks, [("复制", 1)])
    assert_eq(table_menu_bounds(rig.window), [])
    // 换一行再打开：按新的行构造；点第二项
    rig.right_click(120.0, table_row_y(2))
    assert_eq(rig.table().right_clicked_row(), Some(2))
    assert_eq(delegate.menu_rows, [1, 2])
    let menu = table_menu_bounds(rig.window)[0]
    rig.click(menu.x + menu.width / 2.0, menu.y + menu.height * 0.75)
    assert_eq(delegate.menu_clicks, [("复制", 1), ("删除", 2)])
    // Esc 关闭菜单
    rig.right_click(50.0, table_row_y(0))
    assert_eq(table_menu_bounds(rig.window).length(), 1)
    rig.key("escape")
    assert_eq(table_menu_bounds(rig.window), [])
    // 点菜单外面关闭菜单
    rig.right_click(50.0, table_row_y(0))
    assert_eq(table_menu_bounds(rig.window).length(), 1)
    rig.click(350.0, table_row_y(2))
    assert_eq(table_menu_bounds(rig.window), [])
    assert_eq(delegate.menu_clicks.length(), 2)
  })
}

///|
test "右键：表头和表体下面的空白处不是行，记 None、不构造菜单；空菜单不显示，点中的行照样记下" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  delegate.menu_enabled.val = true
  table_run(delegate, height=300.0, rig => {
    let events = table_events(rig)
    // 先点中一行，再点表头：行的标记被撤掉
    rig.right_click(50.0, table_row_y(1))
    assert_eq(rig.table().right_clicked_row(), Some(1))
    rig.key("escape")
    assert_eq(table_menu_bounds(rig.window), [])
    events.clear()
    rig.right_click(50.0, 17.0)
    assert_eq(rig.table().right_clicked_row(), None)
    assert_true(events.contains(RightClickedRow(None)))
    assert_eq(table_menu_bounds(rig.window), [])
    // 点表体下面的空白处同样
    rig.right_click(50.0, 250.0)
    assert_eq(rig.table().right_clicked_row(), None)
    assert_eq(table_menu_bounds(rig.window), [])
    // 委托只被问过点中的那一行
    assert_eq(delegate.menu_rows, [1])
    // 委托没往菜单里加项：不显示，点中的行照样记下
    delegate.menu_enabled.val = false
    rig.right_click(50.0, table_row_y(2))
    assert_eq(rig.table().right_clicked_row(), Some(2))
    assert_eq(delegate.menu_rows, [1, 2])
    assert_eq(table_menu_bounds(rig.window), [])
  })
}

///|
test "右键：单元格选择模式下右键点单元格只发 RightClickedCell，不构造行菜单" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  delegate.menu_enabled.val = true
  table_run(delegate, height=300.0, setup=s => s.cell_selectable(true), rig => {
    let events = table_events(rig)
    // 单元格选择模式左边多一格窄的行首列（12 像素）：第 1 列在 113..213
    rig.right_click(150.0, table_row_y(1))
    assert_true(events.contains(RightClickedCell(1, 1)))
    assert_eq(rig.table().right_clicked_row(), None)
    assert_eq(rig.table().right_clicked_cell(), Some((1, 1)))
    assert_eq(delegate.menu_rows, [])
    assert_eq(table_menu_bounds(rig.window), [])
  })
}

///|
let table_refresh : @ui.Action = @ui.action("table_test::Refresh")

///|
/// 表格放在一个自己也有右键菜单（"Refresh"）的容器里；`top` 大于 0 时表格
/// 上面留一块表格外面的空白。
priv struct TableMenuHarness {
  state : @ui.Entity[@kit.TableState[TableTestDelegate]]
  log : Array[String]
  top : Float
  outer_menu : Bool
}

///|
impl @ui.Render for TableMenuHarness with fn render(self, _window, _cx) {
  let list = @ui.div()
    .id("list")
    .size_full()
    .flex()
    .flex_col()
    .on_action(table_refresh, (_, _) => self.log.push("Refresh"))
  if self.top > 0.0 {
    list.child(@ui.div().id("outside").h(self.top).flex_none()) |> ignore
  }
  list.child(
    @ui.div().flex_1().min_h(0.0).child(@kit.DataTable::new(self.state)),
  )
  |> ignore
  if self.outer_menu {
    @ui.IntoElement::into_any(
      @kit.context_menu(list, "outer", (menu, _, _) => {
        menu.menu("Refresh", table_refresh)
      }),
    )
  } else {
    list.into_any()
  }
}

///|
fn table_menu_run(
  delegate : TableTestDelegate,
  outer_menu : Bool,
  body : (TableRig, Array[String]) -> Unit raise,
  top~ : Float = 0.0,
  setup~ : (@kit.TableState[TableTestDelegate]) -> @kit.TableState[
    TableTestDelegate,
  ] = s => s,
) -> Unit raise {
  kit_run(width=400.0, height=400.0, motion=true, fonts=Empty, t => {
    let app = t.app()
    let state = app.new_entity(cx => setup(@kit.TableState::new(delegate, cx)))
    let log = []
    t.mount(_ => TableMenuHarness::{ state, log, top, outer_menu, }) |> ignore
    body({ t, app, window: t.window(), state, }, log)
    t.pump_and_settle()
  })
}

///|
/// 右键点 (`x`, `y`)，再点开出来的菜单的第一项，说是哪个菜单的哪一项："复制 1"
/// 是表格给第 1 行加的，"Refresh" 是外层容器的；没有菜单打开时为 `None`。
fn TableRig::menu_pick(
  self : TableRig,
  delegate : TableTestDelegate,
  log : Array[String],
  x : Float,
  y : Float,
) -> String? {
  let clicks = delegate.menu_clicks.length()
  let refreshes = log.length()
  self.right_click(x, y)
  let menus = table_menu_bounds(self.window)
  guard menus.length() == 1 else { return None }
  self.click(menus[0].x + menus[0].width / 2.0, menus[0].y + 14.0)
  if delegate.menu_clicks.length() > clicks {
    let (label, row) = delegate.menu_clicks[clicks]
    Some("\{label} \{row}")
  } else if log.length() > refreshes {
    Some("Refresh")
  } else {
    None
  }
}

///|
test "右键：表格自己没有菜单时，行、表头、表体下面的空白处的右键都交给外层容器的菜单" {
  let delegate = TableTestDelegate::new(3, table_columns(2))
  table_menu_run(delegate, true, (rig, log) => {
    assert_eq(
      rig.menu_pick(delegate, log, 100.0, table_row_y(1)),
      Some("Refresh"),
    )
    assert_eq(rig.menu_pick(delegate, log, 50.0, 17.0), Some("Refresh"))
    assert_eq(rig.menu_pick(delegate, log, 100.0, 300.0), Some("Refresh"))
    // 点在行上时委托被问过，它没往菜单里加项
    assert_eq(delegate.menu_rows, [1])
  })
}

///|
test "右键：表格有行菜单时只在行上优先，表头和表体下面的空白处照样开外层的菜单，刚点过行也一样" {
  let delegate = TableTestDelegate::new(3, table_columns(2))
  delegate.menu_enabled.val = true
  table_menu_run(delegate, true, (rig, log) => {
    assert_eq(
      rig.menu_pick(delegate, log, 100.0, table_row_y(1)),
      Some("复制 1"),
    )
    assert_eq(rig.menu_pick(delegate, log, 50.0, 17.0), Some("Refresh"))
    assert_eq(
      rig.menu_pick(delegate, log, 100.0, table_row_y(1)),
      Some("复制 1"),
    )
    assert_eq(rig.menu_pick(delegate, log, 100.0, 300.0), Some("Refresh"))
  })
}

///|
test "右键：单元格选择模式下右键点过的单元格，下一次点击和点表格外面都撤掉它的标记" {
  let delegate = TableTestDelegate::new(3, table_columns(3))
  table_menu_run(
    delegate,
    false,
    top=40.0,
    setup=s => s.cell_selectable(true),
    (rig, _) => {
      // 单元格选择模式左边多一格窄的行首列（12 像素），第 0 列在 13..113
      rig.right_click(60.0, 40.0 + table_row_y(1))
      assert_eq(rig.table().right_clicked_cell(), Some((1, 0)))
      rig.click(60.0, 40.0 + table_row_y(2))
      assert_eq(rig.table().right_clicked_cell(), None)
      rig.right_click(60.0, 40.0 + table_row_y(1))
      assert_eq(rig.table().right_clicked_cell(), Some((1, 0)))
      rig.click(200.0, 20.0)
      assert_eq(rig.table().right_clicked_cell(), None)
    },
  )
}

///|
test "加载更多：滚到离底部不到阈值时让委托加载，没有更多数据时不调用" {
  let delegate = TableTestDelegate::new(30, table_columns(1))
  table_run(delegate, rig => {
    rig.app.poll_background() |> ignore
    assert_eq(delegate.load_mores.val, 0)
    delegate.has_more.val = true
    rig.wheel(100.0, 100.0, 0.0, -100000.0)
    rig.app.poll_background() |> ignore
    assert_true(delegate.load_mores.val > 0)
  })
}

///|
test "滚动条：一直显示时画出滑块；拖滑块按比例滚动，点轨道让滑块中心跳到点击处；横向同理" {
  let delegate = TableTestDelegate::new(1000, table_columns(3))
  table_run(delegate, configure=t => t.scrollbar_mode(Always), rig => {
    let theme = @kit.Theme::global()
    // 纵向滑块：右边缘往里 4 像素的内边距，6 像素宽，48 像素的轨道最小长度扣掉两端边距
    let thumb = theme.tokens.scrollbar_thumb.background
    let thumb_color = match thumb {
      Solid(color) => color
      _ => @scene.transparent
    }
    let drawn = table_quads(rig.window, thumb_color)
    assert_true(drawn.length() > 0)
    let vertical = drawn.filter(b => b.height > b.width)[0]
    assert_eq(vertical.width, 6.0)
    assert_eq(vertical.height, 40.0)
    assert_eq(vertical.x, 399.0 - 4.0 - 6.0)
    // 抓着滑块（x 在 385，y 在滑块里 20 处）往下拖 80 像素：(80) / (166 - 48) 的轨道比例
    let grab_y = vertical.y + 20.0
    rig.drag(385.0, grab_y, 385.0, grab_y + 80.0)
    let (_, y) = rig.table().scroll_offset()
    let expected : Float = 80.0 / (166.0 - 48.0) * (32000.0 - 166.0)
    assert_true((y - expected).abs() < 40.0)
    // 点轨道（不在滑块上）：滑块中心跳到点击处
    rig.update((table, cx) => table.scroll_to_row(0, rig.window, cx))
    rig.draw()
    rig.click(385.0, 150.0)
    let (_, y) = rig.table().scroll_offset()
    assert_true(y > 20000.0)
  })
}

///|
test "滚动条：滚动时显示，停下两秒后淡出；从不显示时不画滑块" {
  let delegate = TableTestDelegate::new(1000, table_columns(3))
  table_run(delegate, rig => {
    let theme = @kit.Theme::global()
    let thumb_color = match theme.tokens.scrollbar_thumb.background {
      Solid(color) => color
      _ => @scene.transparent
    }
    let alpha = (window : @ui.Window) => {
      let mut best : Float = 0.0
      for quad in window.scene().quads().iter() {
        if quad.bounds.width == 6.0 && quad.bounds.height == 40.0 {
          match quad.background {
            Solid(color) => best = best.max(color.a)
            _ => ()
          }
        }
      }
      best
    }
    assert_eq(alpha(rig.window), 0.0)
    rig.wheel(100.0, 100.0, 0.0, -64.0)
    for _ in 0..<30 {
      rig.t.pump(ms=16.0)
    }
    assert_true(alpha(rig.window) > thumb_color.a * 0.99)
    // 过了停留时间 2 秒，再淡出 0.5 秒
    for _ in 0..<200 {
      rig.t.pump(ms=16.0)
    }
    assert_eq(alpha(rig.window), 0.0)
    // 完全关掉：滚动也不画
    let delegate = TableTestDelegate::new(1000, table_columns(3))
    table_run(delegate, configure=t => t.scrollbar_visible(false, false), rig => {
      rig.wheel(100.0, 100.0, 0.0, -64.0)
      assert_eq(alpha(rig.window), 0.0)
    })
  })
}

///|
test "焦点环：键盘聚焦时画出，点击聚焦不画，focus_ring(false) 不画" {
  let ring = @kit.Theme::global().colors.ring.opacity(0.5)
  let has_ring = (window : @ui.Window) => {
    window
    .scene()
    .quads()
    .iter()
    .any(q => q.border_widths.top == 3.0 && near(q.border_color, ring))
  }
  let delegate = TableTestDelegate::new(3, table_columns(3))
  table_run(delegate, rig => {
    assert_false(has_ring(rig.window))
    rig.click(50.0, table_row_y(0))
    assert_false(has_ring(rig.window))
    rig.key("down")
    assert_true(has_ring(rig.window))
    let delegate = TableTestDelegate::new(3, table_columns(3))
    table_run(delegate, configure=t => t.focus_ring(false), rig => {
      rig.focus()
      rig.key("down")
      assert_false(has_ring(rig.window))
    })
  })
}

///|
test "第一次布局之前调用 scroll_to_col：等表格量出大小之后再滚" {
  let delegate = TableTestDelegate::new(3, table_columns(10))
  kit_run(width=400.0, height=400.0, motion=true, fonts=Empty, t => {
    let app = t.app()
    let window = t.window()
    let state = app.new_entity(cx => @kit.TableState::new(delegate, cx))
    state.update(app, (table, cx) => table.scroll_to_col(8, window, cx))
    assert_eq(state.read(app).scroll_offset().0, 0.0)
    t.mount(_ => TableHarness::{
      state,
      width: 320.0,
      height: 200.0,
      configure: t => t,
    })
    |> ignore
    let (offset, _) = state.read(app).scroll_offset()
    assert_true(offset > 0.0)
    let (start, end) = state.read(app).visible_range().cols()
    assert_true(start <= 8 && 8 < end)
    t.pump_and_settle()
  })
}

///|
test "导出：dump 按列取委托的 cell_text，dump_range 夹在行数内" {
  let delegate = TableTestDelegate::new(3, table_columns(2))
  table_run(delegate, rig => {
    let (headers, rows) = rig.table().dump(rig.app)
    assert_eq(headers, ["Col 0", "Col 1"])
    assert_eq(rows.length(), 3)
    let (_, part) = rig.table().dump_range(1, 100, rig.app)
    assert_eq(part.length(), 2)
    let (_, none) = rig.table().dump_range(50, 60, rig.app)
    assert_eq(none.length(), 0)
  })
}

///|
test "语义层表格：转发子元素、实例样式和点击" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let clicks = Ref(0)
    let table_bg = @scene.rgb(0x112233U)
    let child_bg = @scene.rgb(0x445566U)
    let root = () => {
      @ui.div().child(
        @kit.BaseTable::new("base-table")
        .refine(d => {
          d.w(120.0).h(60.0).bg(table_bg).on_click((_, _, _) => clicks.val += 1)
        })
        .child(
          @kit.BaseTableGroup::body("body").child(
            @kit.BaseTableRow::new("row", 1).child(
              @kit.BaseTableCell::data("cell", 1).child(
                @ui.div().size(20.0).bg(child_bg),
              ),
            ),
          ),
        ),
      )
    }
    t.mount_element(() => root().into_any())
    let tables = table_quads(window, table_bg)
    assert_eq(tables.length(), 1)
    assert_eq((tables[0].width, tables[0].height), (120.0, 60.0))
    let children = table_quads(window, child_bg)
    assert_eq(children.length(), 1)
    assert_eq((children[0].width, children[0].height), (20.0, 20.0))
    t.tap_at({ x: 10.0, y: 10.0, })
    t.tap_at({ x: 100.0, y: 50.0, })
    assert_eq(clicks.val, 2)
  })
}

///|
test "基础表格：表头、表尾带主题底色，单元格按跨度分宽度，行悬停时换底色" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let theme = @kit.Theme::global()
    let wide = @scene.rgb(0x0A0B0CU)
    let narrow = @scene.rgb(0x0D0E0FU)
    let root = () => {
      @ui.div()
      .w(300.0)
      .child(
        @kit.Table::new()
        .id("invoices")
        .small()
        .child(
          @kit.TableHeader::new().child(
            @kit.TableRow::new().child(@kit.TableHead::new().child("名称")),
          ),
        )
        .child(
          @kit.TableBody::new().child(
            @kit.TableRow::new()
            .id("only")
            .child(@kit.TableCell::new().col_span(2).refine(d => d.bg(wide)))
            .child(@kit.TableCell::new().refine(d => d.bg(narrow))),
          ),
        )
        .child(
          @kit.TableFooter::new().child(
            @kit.TableRow::new().child(@kit.TableCell::new().child("合计")),
          ),
        )
        .child(@kit.TableCaption::new().child("说明")),
      )
    }
    t.mount_element(() => root().into_any())
    // 表头、表尾的底色来自主题令牌，宽度占满
    let head = table_quads(window, theme.colors.table_head)
    assert_true(head.length() > 0)
    assert_eq(head[0].width, 300.0)
    let foot = table_quads(window, theme.colors.table_foot)
    assert_true(foot.length() > 0)
    // 跨 2 列的单元格是只跨 1 列的两倍宽
    let wide_cell = table_quads(window, wide)
    let narrow_cell = table_quads(window, narrow)
    assert_eq((wide_cell.length(), narrow_cell.length()), (1, 1))
    assert_eq(wide_cell[0].width, 200.0)
    assert_eq(narrow_cell[0].width, 100.0)
  })
}

///|
/// 让时间走一会儿（假时钟），动画和延时都走完：滚过头的橡皮筋弹回、滚动条淡出。
fn TableRig::rest(self : TableRig) -> Unit {
  for _ in 0..<80 {
    self.t.pump(ms=16.0)
  }
}

///|
/// 装着条纹表格的面板：数自己 `render` 了几次。
priv struct TableStripedPanel {
  state : @ui.Entity[@kit.TableState[TableTestDelegate]]
  renders : Ref[Int32]
}

///|
impl @ui.Render for TableStripedPanel with fn render(self, _window, _cx) {
  self.renders.val += 1
  @ui.div()
  .size_full()
  .child(@kit.DataTable::new(self.state).stripe(true))
  .into_any()
}

///|
/// 把面板当缓存视图来画（和停靠面板画它的内容一样）。
priv struct TableCachedPanel {
  panel : @ui.Entity[TableStripedPanel]
}

///|
impl @ui.Render for TableCachedPanel with fn render(self, _window, _cx) {
  @ui.div()
  .w(240.0)
  .h(400.0)
  .child(@ui.cached_view(self.panel, @ui.div().size_full().style()))
  .into_any()
}

///|
test "条纹：行数不够时补的空行不让表格滚动，也就不会每次都通知，装着表格的缓存视图能被复用" {
  kit_run(width=400.0, height=400.0, motion=true, fonts=Empty, t => {
    let app = t.app()
    let delegate = TableTestDelegate::new(3, table_columns(1))
    let state = app.new_entity(cx => @kit.TableState::new(delegate, cx))
    let renders = Ref(0)
    let panel = app.new_entity(_ => TableStripedPanel::{ state, renders, })
    t.mount(_ => TableCachedPanel::{ panel, }) |> ignore
    // 现在知道表格的高度了，带着补的空行再画一次
    state.notify(app)
    t.pump()
    let count = renders.val
    t.pump()
    t.pump()
    assert_eq(renders.val, count)
  })
}

///|
/// 窗口里纵坐标在 [`y0`, `y1`)、横坐标在 [`x0`, `x1`) 内的字形的 (最左, 最右)，
/// 没有字形时为 `None`。按裁剪后可见部分的中心点判断归属，避免把滚动列算进固定列。
fn table_glyph_span(
  window : @ui.Window,
  y0 : Float,
  y1 : Float,
  x0 : Float,
  x1 : Float,
) -> (Float, Float)? {
  let mut left : Float = 1000000.0
  let mut right : Float = -1000000.0
  let mut found = false
  for s in window.scene().sprites() {
    let visible = s.bounds.intersect(s.content_mask.bounds)
    if visible.is_empty() {
      continue
    }
    let mid_y = visible.y + visible.height / 2.0
    let mid_x = visible.x + visible.width / 2.0
    if mid_y >= y0 && mid_y < y1 && mid_x >= x0 && mid_x < x1 {
      left = left.min(visible.x)
      right = right.max(visible.right())
      found = true
    }
  }
  if found {
    Some((left, right))
  } else {
    None
  }
}

///|
/// 左边缘在 `left`、宽 `width` 的一列：表头的文字和第一行的文字对齐（从右往左
/// 时右边缘对齐，否则左边缘对齐；字形各有字距，差 2 像素以内算对齐）。
fn table_assert_col_aligned(
  window : @ui.Window,
  left : Float,
  width : Float,
  rtl : Bool,
) -> Unit raise {
  let header = table_glyph_span(window, 0.0, 33.0, left, left + width)
  let body = table_glyph_span(window, 33.0, 65.0, left, left + width)
  assert_true(
    header is Some(_) && body is Some(_),
    msg="没画出文字：left=\{left} width=\{width} rtl=\{rtl} 表头=\{header is Some(_)} 表体=\{body is Some(_)}",
  )
  let (header_left, header_right) = header.unwrap()
  let (body_left, body_right) = body.unwrap()
  if rtl {
    assert_true((header_right - body_right).abs() <= 2.0)
  } else {
    assert_true((header_left - body_left).abs() <= 2.0)
  }
}

///|
test "调宽：滚到最右的表格里把一列调窄，列宽跟着鼠标走，滚动偏移随内容变窄被收回" {
  // 四列各 300 宽，比 400 宽的表格宽
  let columns = Array::makei(4, i => {
    @kit.Column::new("col-\{i}", "Col \{i}").width(300.0)
  })
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=400.0, height=200.0, rig => {
    rig.wheel(100.0, 100.0, -5000.0, 0.0)
    // 内容 1200，表格里面 398：滚到头是 802
    let max_offset = rig.table().scroll_offset().0
    assert_true(max_offset > 790.0)
    // 列 2 的右边界在 1 + 900 - 偏移；手柄两侧各 4 像素，从边界里面 1 像素处按下
    let edge : Float = 1.0 + 900.0 - max_offset
    rig.drag(edge - 1.0, 17.0, edge - 101.0, 17.0)
    // 列宽少了鼠标移动的 100，不受表格滚动、偏移被收回的影响
    assert_eq(rig.table().col_width(2), Some(200.0))
    // 偏移被收回到新的最大值：内容少了 100
    assert_true(
      (rig.table().scroll_offset().0 - (max_offset - 100.0)).abs() < 1.0,
    )
  })
}

///|
test "调宽：委托量不出内容宽度时，第二次按下照样能开始调宽" {
  let columns = Array::makei(4, i => {
    @kit.Column::new("col-\{i}", "Col \{i}").width(300.0)
  })
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=400.0, height=200.0, rig => {
    let y : Float = 17.0
    // 列 0 的右边界在 301，从里面 2 像素处按下：第一次点击，再按第二次（双击）
    rig.click(299.0, y)
    rig.t.pump(ms=80.0)
    rig.mouse_down(299.0, y)
    rig.draw()
    for step in 1..<=4 {
      rig.mouse_move(299.0 + 10.0 * Float::from_int(step), y)
      rig.draw()
    }
    rig.mouse_up(339.0, y)
    rig.draw()
    // 委托没给宽度，双击没有适配；随后的拖动正常调宽
    assert_eq(delegate.fits, [0])
    assert_eq(rig.table().col_width(0), Some(340.0))
  })
}

///|
test "换位：调窄一列再把它换到右边，夹在固定列中间的滚动列、横向滚动、从右往左的布局下，表头和表体的文字都对齐" {
  let columns = table_columns(8)
  columns[0].fixed_left() |> ignore
  columns[7].fixed_right() |> ignore
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=400.0, height=200.0, fonts=Block, rig => {
    let events = table_events(rig)
    // 列 1 的右边界在 201：从里面 2 像素处往左拖 40，调窄到 60
    rig.drag(199.0, 17.0, 159.0, 17.0)
    assert_eq(rig.table().col_width(1), Some(60.0))
    // 把列 1（101..161，中心 131）拖过列 2（161..261，中心 211）的中心，不越过右固定列
    rig.drag(131.0, 17.0, 231.0, 17.0)
    assert_eq(events.filter(e => e is MoveColumn(_, _)), [MoveColumn(1, 2)])
    assert_eq(rig.table().col_width(1), Some(100.0))
    assert_eq(rig.table().col_width(2), Some(60.0))
    // 每一列的左边缘：左固定列从 1 起，滚动列接着它并减去滚动偏移，右固定列贴右边
    let left_of : (Int32) -> Float = col => {
      let border : Float = 1.0
      let table = rig.table()
      if col == 0 {
        border
      } else if col == 7 {
        border + 398.0 - table.col_width(7).unwrap()
      } else {
        let mut x = border + table.col_width(0).unwrap()
        for i in 1..<col {
          x = x + table.col_width(i).unwrap()
        }
        x - table.scroll_offset().0
      }
    }
    let check = (cols : Array[Int32], rtl : Bool) => {
      for col in cols {
        table_assert_col_aligned(
          rig.window,
          left_of(col),
          rig.table().col_width(col).unwrap(),
          rtl,
        )
      }
    }
    check([0, 1, 2, 7], false)
    // 横向滚动之后
    rig.update((table, cx) => table.scroll_to_col(6, rig.window, cx))
    rig.draw()
    check([0, 5, 6, 7], false)
    // 切到从右往左：左、右读作起点、终点，表头和表体一起右对齐
    @ui.LayoutDirection::Rtl.set_global(rig.app)
    rig.draw()
    check([0, 5, 6, 7], true)
    rig.update((table, cx) => table.scroll_to_col(1, rig.window, cx))
    rig.draw()
    check([0, 1, 2, 7], true)
  })
}

///|
test "对齐：列的 text_center、text_right 让表头和单元格的文字居中、靠右，靠左的贴着内边距" {
  let columns = table_columns(3)
  columns[1].text_center() |> ignore
  columns[2].text_right() |> ignore
  let delegate = TableTestDelegate::new(3, columns)
  table_run(delegate, width=400.0, fonts=Block, rig => {
    let span = (col : Int32, y0 : Float, y1 : Float) => {
      // 表格有 1 像素的边框，列宽 100
      let left : Float = 1.0 + 100.0 * Float::from_int(col)
      table_glyph_span(rig.window, y0, y1, left, left + 100.0).unwrap()
    }
    // 表头（0..33）和第一行（33..65）都一样
    let bands : Array[(Float, Float)] = [(0.0, 33.0), (33.0, 65.0)]
    for band in bands {
      let (y0, y1) = band
      // 靠左：贴着 8 像素的内边距
      let (left, _) = span(0, y0, y1)
      assert_true((left - 9.0).abs() <= 2.5)
      // 居中：文字的中点在列的中点
      let (center_left, center_right) = span(1, y0, y1)
      assert_true(((center_left + center_right) / 2.0 - 151.0).abs() <= 3.0)
      // 靠右：贴着右边的内边距
      let (_, right) = span(2, y0, y1)
      assert_true((right - 293.0).abs() <= 2.5)
    }
  })
}

///|
/// 计数的测量叶子：每次测量给 `counts` 里自己的键记一次，预绘制时把位置记进
/// `places`。用来看滚动时哪些格子重新布局了、放到了哪里。
priv struct TableCounted {
  key : String
  counts : Map[String, Int32]
  places : Map[String, @scene.Bounds]
}

///|
impl @ui.Element for TableCounted with fn request_layout(self, window) {
  window.request_measured_layout(
    @ui.Style::new(),
    (_, _, _, _) => {
      self.counts[self.key] = self.counts.get(self.key).unwrap_or(0) + 1
      (10.0, 10.0)
    },
    key=self.key,
  )
}

///|
impl @ui.Element for TableCounted with fn prepaint(self, bounds, _window) {
  self.places[self.key] = bounds
}

///|
impl @ui.Element for TableCounted with fn paint(_self, _bounds, _window) {

}

///|
/// 一百行、十列（各 100 宽，第 0 列固定在左，第 9 列固定在右）的委托，每格是
/// 键为“行:列”的计数叶子。
priv struct TableCountingDelegate {
  columns : Array[@kit.Column]
  counts : Map[String, Int32]
  places : Map[String, @scene.Bounds]
}

///|
impl @kit.TableDelegate for TableCountingDelegate with fn columns_count(self, _) {
  self.columns.length()
}

///|
impl @kit.TableDelegate for TableCountingDelegate with fn rows_count(_self, _) {
  100
}

///|
impl @kit.TableDelegate for TableCountingDelegate with fn column(self, ix, _) {
  self.columns[ix]
}

///|
impl @kit.TableDelegate for TableCountingDelegate with fn render_td(
  self,
  row_ix,
  col_ix,
  _window,
  _cx,
) {
  @ui.AnyElement::new(TableCounted::{
    key: "\{row_ix}:\{col_ix}",
    counts: self.counts,
    places: self.places,
  })
}

///|
/// 表格上面放一个键为 `outer` 的计数叶子，下面是 352 x 200 的表格。
priv struct TableCountingPage {
  state : @ui.Entity[@kit.TableState[TableCountingDelegate]]
  counts : Map[String, Int32]
  places : Map[String, @scene.Bounds]
}

///|
impl @ui.Render for TableCountingPage with fn render(self, _window, _cx) {
  @ui.div()
  .child(
    @ui.AnyElement::new(TableCounted::{
      key: "outer",
      counts: self.counts,
      places: self.places,
    }),
  )
  .child(
    @ui.div()
    .w(352.0)
    .h(200.0)
    .child(@kit.DataTable::new(self.state).scroll_bounce(true)),
  )
  .into_any()
}

///|
/// 计数表格：表格在 y = 10 处，四周 1 像素边框，32 的表头，冻结第 0 行。横向滚动
/// 区域 150 宽（350 - 两个固定列），没滚动时画第 1~3 列；表体可视 134 高，没滚动
/// 时画第 1~5 行。
fn table_counting_run(
  body : (@testing.Tester, Map[String, Int32], Map[String, @scene.Bounds]) -> Unit raise,
) -> Unit raise {
  kit_run(width=400.0, height=400.0, motion=true, fonts=Empty, t => {
    let app = t.app()
    let columns = table_columns(10)
    columns[0].fixed_left() |> ignore
    columns[9].fixed_right() |> ignore
    let counts = Map([])
    let places = Map([])
    let state = app.new_entity(cx => {
      @kit.TableState::new({ columns, counts, places, }, cx).frozen_rows(1)
    })
    t.mount(_ => TableCountingPage::{ state, counts, places, }) |> ignore
    body(t, counts, places)
    t.pump_and_settle()
  })
}

///|
/// 在 (`x`, `y`) 发一步触控板的手势（`dy` 纵向，负的往下），再画一帧。
fn table_counting_gesture(
  t : @testing.Tester,
  x : Float,
  y : Float,
  dy : Float,
  phase : @ui.TouchPhase,
) -> Unit {
  t
  .window()
  .dispatch_mouse_event(
    ScrollWheel({
      position: { x, y, },
      delta_x: 0.0,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: phase,
    }),
  )
  t.pump()
}

///|
/// 在表体上滚一下（`dx` 横向、`dy` 纵向，负的往右、往下），再画一帧。
fn table_counting_wheel(t : @testing.Tester, dx : Float, dy : Float) -> Unit {
  t.scroll_at({ x: 200.0, y: 150.0, }, dx=-dx, dy=-dy)
}

///|
fn table_copy_counts(counts : Map[String, Int32]) -> Map[String, Int32] {
  let copy = Map([])
  for key, n in counts {
    copy[key] = n
  }
  copy
}

///|
/// `before` 之后又测量过的键，排好序。
fn table_measured_keys(
  before : Map[String, Int32],
  counts : Map[String, Int32],
) -> Array[String] {
  let keys = []
  for key, n in counts {
    if before.get(key) != Some(n) {
      keys.push(key)
    }
  }
  keys.sort()
  keys
}

///|
test "滚动布局：没滚满一行时哪里都不测量，行、固定列跟着偏移走，冻结行不动" {
  table_counting_run((t, counts, places) => {
    assert_true(counts.contains("outer"))
    assert_true(counts.contains("5:3") && counts.contains("0:9"))
    assert_false(counts.contains("6:1") || counts.contains("1:4"))
    let before = table_copy_counts(counts)
    let row = places["1:1"]
    let fixed = places["1:0"]
    let frozen = places["0:1"]
    table_counting_wheel(t, 0.0, -5.0)
    assert_eq(table_measured_keys(before, counts), [])
    assert_eq(places["1:1"].y, row.y - 5.0)
    assert_eq(places["1:0"].y, fixed.y - 5.0)
    assert_eq(places["0:1"], frozen)
  })
}

///|
test "滚动布局：滚一整行时只测量新露出来那一行的格子，冻结行和固定列不再测量" {
  table_counting_run((t, counts, places) => {
    let before = table_copy_counts(counts)
    let row = places["2:1"]
    table_counting_wheel(t, 0.0, -32.0)
    assert_eq(table_measured_keys(before, counts), [
      "6:0", "6:1", "6:2", "6:3", "6:9",
    ])
    assert_eq(places["2:1"].y, row.y - 32.0)
  })
}

///|
test "滚动布局：横向在一列之内滚动时哪里都不测量，滚动列跟着走，固定列不动" {
  table_counting_run((t, counts, places) => {
    let before = table_copy_counts(counts)
    let cell = places["1:1"]
    let frozen = places["0:2"]
    let fixed = places["1:0"]
    let right = places["1:9"]
    table_counting_wheel(t, -30.0, 0.0)
    assert_eq(table_measured_keys(before, counts), [])
    assert_eq(places["1:1"].x, cell.x - 30.0)
    assert_eq(places["0:2"].x, frozen.x - 30.0)
    assert_eq(places["1:0"], fixed)
    assert_eq(places["1:9"], right)
  })
}

///|
test "滚动布局：横向滚过列边界时只测量新露出来那一列的格子，包括冻结行的" {
  table_counting_run((t, counts, places) => {
    let before = table_copy_counts(counts)
    let cell = places["3:3"]
    // 可视区域的右边缘 150 + 60 越过第 2 列的右边缘 200：多画到第 4 列
    table_counting_wheel(t, -60.0, 0.0)
    assert_eq(table_measured_keys(before, counts), [
      "0:4", "1:4", "2:4", "3:4", "4:4", "5:4",
    ])
    assert_eq(places["3:4"].x, places["3:3"].x + 100.0)
    assert_eq(places["3:3"].x, cell.x - 60.0)
  })
}

///|
/// 按 60 帧每秒推进时钟 `n` 帧，每帧看时间到点、画出来。
fn table_counting_frames(t : @testing.Tester, n : Int32) -> Unit {
  for _ in 0..<n {
    t.pump(ms=16.0)
  }
}

///|
test "滚动布局：滚过头的回弹在预绘制时把行挪开，不重新测量，松手后沿弹簧回到原位" {
  table_counting_run((t, counts, places) => {
    let before = table_copy_counts(counts)
    let row = places["1:1"]
    let frozen = places["0:1"]
    // 手指按下，在顶上继续往上拖 50：按跟踪曲线（0.075，视口 134 高）折成约 3.6 的
    // 位移，行往下拉，表格的滚动位置不动
    table_counting_gesture(t, 200.0, 150.0, 0.0, Started)
    table_counting_gesture(t, 200.0, 150.0, 50.0, Moved)
    table_counting_frames(t, 5)
    assert_eq(table_measured_keys(before, counts), [])
    let pulled = places["1:1"].y - row.y
    assert_true(pulled > 3.0 && pulled < 4.0)
    assert_eq(places["0:1"], frozen)
    // 停住再松手（不带速度）：沿弹簧回到原位，回到一半时也没有重新测量
    table_counting_gesture(t, 200.0, 150.0, 0.0, Ended)
    table_counting_frames(t, 3)
    let halfway = places["1:1"].y - row.y
    assert_true(halfway > 0.5 && halfway < pulled)
    assert_eq(table_measured_keys(before, counts), [])
    table_counting_frames(t, 60)
    assert_eq(places["1:1"], row)
    assert_eq(table_measured_keys(before, counts), [])
    // 新的一次手势再拖出去；反过来拖时先把拉出来的收回去，多出来的 10 像素才滚动
    table_counting_gesture(t, 200.0, 150.0, 0.0, Started)
    table_counting_gesture(t, 200.0, 150.0, 50.0, Moved)
    table_counting_gesture(t, 200.0, 150.0, -60.0, Moved)
    assert_true((places["1:1"].y - (row.y - 10.0)).abs() < 0.01)
    assert_eq(table_measured_keys(before, counts), [])
    table_counting_gesture(t, 200.0, 150.0, 0.0, Ended)
  })
}

///|
/// 能滚动的一页（400 x 300）：上面 50 高的空白，中间是 400 宽、200 高的表格，下面
/// 还有 300 高的空白，整页放在 300 高的滚动区域里。鼠标在 (200, 150) 时正落在表格
/// 的表体上。
priv struct TableCountingScrolledPage {
  state : @ui.Entity[@kit.TableState[TableCountingDelegate]]
  outer : @ui.ScrollHandle
  bounce : Ref[Bool]
}

///|
impl @ui.Render for TableCountingScrolledPage with fn render(self, _window, _cx) {
  @ui.div()
  .w(400.0)
  .h(300.0)
  .overflow_y_scroll(self.outer)
  .child(@ui.div().w(400.0).h(50.0))
  .child(
    @ui.div()
    .w(400.0)
    .h(200.0)
    .child(@kit.DataTable::new(self.state).scroll_bounce(self.bounce.val)),
  )
  .child(@ui.div().w(400.0).h(300.0))
  .into_any()
}

///|
/// 同 `table_counting_run` 的表格，放在能滚动的一页里。
fn table_counting_scrolled_run(
  body : (
    @testing.Tester,
    Map[String, @scene.Bounds],
    @ui.ScrollHandle,
    Ref[Bool],
    @ui.Entity[TableCountingScrolledPage],
  ) -> Unit raise,
) -> Unit raise {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let app = t.app()
    let counts = Map([])
    let places = Map([])
    let state = app.new_entity(cx => {
      @kit.TableState::new({ columns: table_columns(10), counts, places, }, cx)
    })
    let outer = @ui.ScrollHandle::new()
    let bounce = Ref(true)
    let page = t.mount(_ => TableCountingScrolledPage::{ state, outer, bounce, })
    body(t, places, outer, bounce, page)
    t.pump_and_settle()
  })
}

///|
test "回弹：鼠标在表体上时表格拿下整个手势，滚到底再拖只拉出一点；关掉 scroll_bounce 以后到头把滚轮交给外层" {
  table_counting_scrolled_run((t, places, outer, bounce, page) => {
    // 先把表格滚到底
    table_counting_gesture(t, 200.0, 150.0, -100000.0, Moved)
    let row = places["98:1"]
    assert_eq(outer.offset(), 0.0)
    // 触控板拖过底边：行往上拉出约 3.6 像素，外层不动
    table_counting_gesture(t, 200.0, 150.0, 0.0, Started)
    table_counting_gesture(t, 200.0, 150.0, -50.0, Moved)
    assert_eq(outer.offset(), 0.0)
    let pulled = row.y - places["98:1"].y
    assert_true(pulled > 3.0 && pulled < 4.0)
    // 停住再松手：回到原位
    table_counting_frames(t, 5)
    table_counting_gesture(t, 200.0, 150.0, 0.0, Ended)
    table_counting_frames(t, 60)
    assert_true((places["98:1"].y - row.y).abs() < 0.01)
    // 关掉回弹：到底以后再往下拖，表格不动，页面接着滚
    bounce.val = false
    t.update(page, (_, cx) => cx.notify())
    table_counting_gesture(t, 200.0, 150.0, 0.0, Started)
    table_counting_gesture(t, 200.0, 150.0, -50.0, Moved)
    assert_eq(outer.offset(), 50.0)
    assert_true((places["98:1"].y - (row.y - 50.0)).abs() < 0.01)
  })
}

///|
test "Shift + 滚轮：竖向滚动拨成横向，到头也拦住、不带着纵向滚；不能横向滚的表格照常纵向滚" {
  let wheel = (rig : TableRig, dy : Float) => {
    rig.window.dispatch_mouse_event(
      ScrollWheel({
        position: { x: 100.0, y: 100.0, },
        delta_x: 0.0,
        delta_y: dy,
        modifiers: { ..@ui.Modifiers::none(), shift: true, },
        precise: true,
        touch_phase: Moved,
      }),
    )
    rig.draw()
  }
  table_run(TableTestDelegate::new(1000, table_columns(10)), wide => {
    wheel(wide, -300.0)
    assert_eq(wide.table().scroll_offset(), (300.0, 0.0))
    wheel(wide, -100000.0)
    let (x, y) = wide.table().scroll_offset()
    assert_true(x > 300.0)
    assert_eq(y, 0.0)
    table_run(TableTestDelegate::new(1000, table_columns(1)), narrow => {
      wheel(narrow, -300.0)
      assert_eq(narrow.table().scroll_offset(), (0.0, 300.0))
    })
  })
}

///|
test "固定列和冻结行在卷动后仍然命中，空白处不映射到单元格" {
  let columns = table_columns(8)
  columns[0] = columns[0].fixed_left()
  columns[7] = columns[7].fixed_right()
  table_run(
    TableTestDelegate::new(100, columns),
    setup=s => s.frozen_rows(1),
    configure=t => t.bordered(false),
    rig => {
      rig.state.update(rig.app, (table, cx) => {
        table.scroll_to_col(6, rig.window, cx)
        table.scroll_to_row(64, rig.window, cx)
      })
      rig.draw()
      let state = rig.state.read(rig.app)
      for (r, c) in [(0, 0), (0, 7), (64, 6), (64, 0), (64, 7)] {
        let box = state.cell_bounds(r, c, rig.app).unwrap()
        assert_eq(
          state.cell_at({ x: box.x + 5.0, y: box.y + 5.0, }, rig.app),
          Some((r, c)),
        )
      }
      assert_true(state.cell_at({ x: 120.0, y: 1.0, }, rig.app) is None)
      assert_true(state.cell_at({ x: 120.0, y: 215.0, }, rig.app) is None)
      assert_true(state.cell_bounds(100, 1, rig.app) is None)
    },
  )
}
