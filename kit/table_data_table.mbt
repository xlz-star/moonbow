// 数据表格组件，移植自 gpui-kit 的 `table/data_table.rs`（Apache-2.0）：把
// `TableState` 实体画成带边框、焦点环的表格，并接上键盘导航。
//
// 例：
//
// ```mbt nocheck
// let state = app.new_entity(cx => TableState::new(MyDelegate::new(), cx))
// DataTable::new(state).stripe(true).small()
// ```

///|
/// 表格的按键绑定，`setup` 调用。方向键在行、单元格或列之间移动，Home、End
/// 到第一个、最后一个，PageUp、PageDown 翻页，Esc 清除选择。
pub fn table_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("escape", cancel, context="DataTable"),
    @ui.KeyBinding::new("up", select_up, context="DataTable"),
    @ui.KeyBinding::new("down", select_down, context="DataTable"),
    @ui.KeyBinding::new("left", select_prev_column, context="DataTable"),
    @ui.KeyBinding::new("right", select_next_column, context="DataTable"),
    @ui.KeyBinding::new("home", select_first, context="DataTable"),
    @ui.KeyBinding::new("end", select_last, context="DataTable"),
    @ui.KeyBinding::new("pageup", select_page_up, context="DataTable"),
    @ui.KeyBinding::new("pagedown", select_page_down, context="DataTable"),
  ]
}

///|
/// 数据表格：支持行、列、单元格三种选择，虚拟滚动、拖动调宽、拖动换位、固定列、
/// 排序、右键菜单。状态在 `TableState` 里，数据由 `TableDelegate` 提供。
pub struct DataTable[D] {
  priv state : @ui.Entity[TableState[D]]
  priv options : TableOptions
  priv mut focus_ring : Bool
  priv mut accessibility_label : String?
}

///|
/// 用表格状态新建数据表格。
pub fn[D] DataTable::new(state : @ui.Entity[TableState[D]]) -> DataTable[D] {
  {
    state,
    options: TableOptions::new(),
    focus_ring: true,
    accessibility_label: None,
  }
}

///|
/// 读屏用：表格的名字。
pub fn[D] DataTable::accessibility_label(
  self : DataTable[D],
  label : String,
) -> DataTable[D] {
  self.accessibility_label = Some(label)
  self
}

///|
pub fn[D] DataTable::get_accessibility_label(self : DataTable[D]) -> String? {
  self.accessibility_label
}

///|
/// 条纹表格：奇数行用 `table_even` 色，行数不够时补空行铺满。默认关。
pub fn[D] DataTable::stripe(self : DataTable[D], stripe : Bool) -> DataTable[D] {
  self.options.stripe = stripe
  self
}

///|
/// 表体纵向滚到头时回弹（`ScrollBounce`）：触控板拖过顶上或底下时把行拉出一点，
/// 表头、冻结行和滚动条不动，松手后沿弹簧回到原位；惯性滚动撞到边缘时抛出去再
/// 回来。macOS 上默认开，系统的“减少动态效果”关掉位移。关掉以后表格照常滚动，
/// 到头把滚轮交给外层。
pub fn[D] DataTable::scroll_bounce(
  self : DataTable[D],
  enabled : Bool,
) -> DataTable[D] {
  self.options.scroll_bounce = Some(enabled)
  self
}

///|
/// 是否画边框和圆角，默认画。
pub fn[D] DataTable::bordered(
  self : DataTable[D],
  bordered : Bool,
) -> DataTable[D] {
  self.options.bordered = bordered
  self
}

///|
/// 一行表头的高度；分组表头的每一行也是这个高度，整个表头是它乘行数。
/// 数据行的高度仍由尺寸决定。不设置时表头行和数据行一样高。
pub fn[D] DataTable::header_row_height(
  self : DataTable[D],
  height : Float,
) -> DataTable[D] {
  self.options.header_row_height = Some(height)
  self
}

///|
/// 是否在固定列的内侧边缘画边线（左固定列的右边、右固定列的左边），默认画。
/// 固定列的单元格自己画这条边时关掉，免得画两遍。
pub fn[D] DataTable::fixed_cols_border(
  self : DataTable[D],
  fixed_cols_border : Bool,
) -> DataTable[D] {
  self.options.fixed_cols_border = fixed_cols_border
  self
}

///|
/// 纵向、横向滚动条是否显示，默认都显示。
pub fn[D] DataTable::scrollbar_visible(
  self : DataTable[D],
  vertical : Bool,
  horizontal : Bool,
) -> DataTable[D] {
  self.options.scrollbar_visible = (vertical, horizontal)
  self
}

///|
/// 滚动条的显示方式，默认滚动时显示。数据网格可以用 `Always`，让看不见的列
/// 不用滚动就能知道。
pub fn[D] DataTable::scrollbar_mode(
  self : DataTable[D],
  mode : ScrollbarMode,
) -> DataTable[D] {
  self.options.scrollbar_mode = Some(mode)
  self
}

///|
/// 表格的尺寸：行高、单元格内边距和字号。
pub fn[D] DataTable::with_size(
  self : DataTable[D],
  size : Size,
) -> DataTable[D] {
  self.options.size = size
  self
}

///|
pub fn[D] DataTable::xsmall(self : DataTable[D]) -> DataTable[D] {
  self.with_size(XSmall)
}

///|
pub fn[D] DataTable::small(self : DataTable[D]) -> DataTable[D] {
  self.with_size(Small)
}

///|
pub fn[D] DataTable::large(self : DataTable[D]) -> DataTable[D] {
  self.with_size(Large)
}

///|
/// 获得键盘焦点时是否画焦点环，默认画。
pub fn[D] DataTable::focus_ring(
  self : DataTable[D],
  enabled : Bool,
) -> DataTable[D] {
  self.focus_ring = enabled
  self
}

///|
pub fn[D] DataTable::is_focus_ring_enabled(self : DataTable[D]) -> Bool {
  self.focus_ring
}

///|
pub impl[D : TableDelegate] @ui.IntoElement for DataTable[D] with fn into_any(
  self,
) {
  @ui.component(self)
}

///|
pub impl[D : TableDelegate] @ui.RenderOnce for DataTable[D] with fn render(
  self,
  window,
  app,
) {
  let theme = Theme::global()
  let state = self.state
  let table = state.read(app)
  let focus_handle = table.focus_handle
  let bordered = self.options.bordered
  state.update(app, (table, _) => table.options = self.options)
  // 点中行也会让表格获得焦点，所以只有键盘操作时才画焦点环，和 CSS 的
  // `:focus-visible` 一样
  let focus_visible = self.focus_ring && focus_handle.is_focus_visible(window)
  let on = (
    run : (TableState[D], @ui.Window, @ui.Context[TableState[D]]) -> Unit,
  ) => {
    (window : @ui.Window, app : @ui.App) => {
      state.update(app, (table, cx) => run(table, window, cx))
    }
  }
  let outer = @ui.div()
    .id("table-\{state.id()}")
    .size_full()
    .key_context("DataTable")
    .track_focus(focus_handle)
    .on_action(select_up, on((t, w, cx) => t.action_select_prev(w, cx)))
    .on_action(select_down, on((t, w, cx) => t.action_select_next(w, cx)))
    .on_action(
      select_prev_column,
      on((t, w, cx) => t.action_select_prev_col(w, cx)),
    )
    .on_action(
      select_next_column,
      on((t, w, cx) => t.action_select_next_col(w, cx)),
    )
    .on_action(
      select_first,
      on((t, w, cx) => t.action_select_first_column(w, cx)),
    )
    .on_action(
      select_last,
      on((t, w, cx) => t.action_select_last_column(w, cx)),
    )
    .on_action(select_page_up, on((t, w, cx) => t.action_select_page_up(w, cx)))
    .on_action(
      select_page_down,
      on((t, w, cx) => t.action_select_page_down(w, cx)),
    )
    .bg(theme.tokens.table)
  // 没有选择时不登记取消：让 Esc 交给外层（对话框、弹出框）
  if table.has_selection() {
    outer.on_action(cancel, on((t, _, cx) => t.action_cancel(cx))) |> ignore
  }
  // 圆角的裁剪放在里面一层：焦点环画在外面，不能被裁掉
  let clip = @ui.div().size_full().overflow_hidden().child(state)
  if bordered {
    outer.rounded(theme.radius).border(1.0).border_color(theme.colors.border)
    |> ignore
    clip.rounded((theme.radius - 1.0).max(0.0)) |> ignore
  }
  outer.child(clip) |> ignore
  if focus_visible {
    focus_ring(
      outer,
      radius=theme.radius,
      border=if bordered { 1.0 } else { 0.0 },
    )
    |> ignore
  }
  if window.accessibility_recording() {
    // 单元格能选中时是可交互的网格，否则是只读的表格。行数含表头行，和 ARIA 的
    // `aria-rowcount` 一致；虚拟化时没画出来的行也算在内
    outer
    .a11y_role(if table.cell_selectable { Grid } else { Table })
    .a11y_table_size(
      table.header_layout.length() + table.delegate.rows_count(app),
      table.col_groups.length(),
    )
    |> ignore
    if self.accessibility_label is Some(label) {
      outer.a11y_label(label) |> ignore
    }
    if table.delegate.loading(app) {
      outer.a11y_busy() |> ignore
    }
  }
  outer.into_any()
}

///|
pub extend DataTable with @ui.IntoElement::{into_any}
