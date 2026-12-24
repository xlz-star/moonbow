// 表格加载中的样子，移植自 gpui-kit 的 `table/loading.rs`（Apache-2.0）：一行
// 表头和四行数据的骨架屏，行高、内边距按表格尺寸。

///|
priv struct TableLoading {
  mut size : Size
}

///|
fn TableLoading::new() -> TableLoading {
  { size: Medium, }
}

///|
fn TableLoading::size(self : TableLoading, size : Size) -> TableLoading {
  self.size = size
  self
}

///|
/// 一行骨架屏，高 `row_height`：左边三块、右边一块；表头行有底色，数据行上面有分隔线。
fn table_loading_row(
  header : Bool,
  size : Size,
  row_height : Float,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let paddings = size.table_cell_padding()
  let height = row_height * 0.5
  let block = (width : Float) => {
    Skeleton::new().secondary(header).refine(d => d.h(height).w(width))
  }
  let row = h_flex()
    .gap(rem(0.75))
    .h(row_height)
    .overflow_hidden()
    .pt(paddings.top)
    .pb(paddings.bottom)
    .pl(paddings.left)
    .pr(paddings.right)
    .items_center()
    .justify_between()
  if header {
    row.bg(theme.tokens.table_head) |> ignore
  } else {
    row.border_t(1.0).border_color(theme.colors.table_row_border) |> ignore
  }
  row
  .child(
    h_flex()
    .gap(rem(0.75))
    .flex_1()
    .child(block(rem(6.0)))
    .child(block(rem(12.0)))
    .child(block(rem(4.0))),
  )
  .child(block(rem(6.0)))
  .into_any()
}

///|
impl @ui.RenderOnce for TableLoading with fn render(self, window, _app) {
  let height = fit_text_height(
    window,
    self.size.table_row_height(),
    self.size.table_line_height(),
  )
  v_flex()
  .gap(0.0)
  .child(table_loading_row(true, self.size, height))
  .child(table_loading_row(false, self.size, height))
  .child(table_loading_row(false, self.size, height))
  .child(table_loading_row(false, self.size, height))
  .child(table_loading_row(false, self.size, height))
  .into_any()
}
