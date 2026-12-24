// 等高行的虚拟列表（与 GPUI 的 `uniform_list` 相同）。
//
// 列表在外层布局里只有一个节点：高度按全部行算（测量叶子，行数和行高不变时
// 不再测量），没有子节点。预绘制时按自己的位置和滚动偏移算出看得见的行，只
// 构建这些行，各自单独布局（`layout_as_root`，布局树按行号保留在滚动句柄里），
// 放到“内容顶边 + 行号 x 行高 - 滚动偏移”处，容器的裁剪区域把露出去的部分
// 裁掉。滚动只改预绘制时的位置，不改任何布局样式：外层的布局树不因滚动重新
// 计算，滚动后还看得见的行沿用自己的布局，只有新露出来的行要布局。

///|
/// 等高行的虚拟列表，见 `uniform_list`。行由容器的 `LazyChildren` 在预绘制时
/// 构建。
priv struct UniformList {
  container : Div
  item_count : Int32
  item_height : Float
}

///|
/// 行内容里 [`top`, `bottom`) 范围（逻辑像素，从第一行顶边算起）碰到的行
/// [start, end)，限制在 [0, `count`) 里。
fn rows_in(
  top : Float,
  bottom : Float,
  count : Int32,
  height : Float,
) -> (Int32, Int32) {
  let h = height.to_double()
  let start = (top.to_double() / h).floor().to_int()
  let start = if start < 0 { 0 } else if start > count { count } else { start }
  let end = (bottom.to_double() / h).ceil().to_int()
  let end = if end < start { start } else if end > count { count } else { end }
  (start, end)
}

///|
impl Element for UniformList with fn request_layout(self, window) {
  let container = self.container
  container.check_id()
  let style = container.style
  let inset_x = style.padding.left +
    style.padding.right +
    style.border_widths.left +
    style.border_widths.right
  let height = Float::from_int(self.item_count) * self.item_height
  // 内容高度是全部行的高度；宽度不看行的内容，由父元素（拉伸）或样式定，
  // 都没有时撑满确定的可用宽度
  container.layout_id = window.request_measured_layout(
    style,
    (known_width, _, available_width, _) => {
      let width = match (known_width, available_width) {
        (Some(w), _) => w
        (None, Definite(w)) => (w - inset_x).max(0.0)
        _ => 0.0
      }
      (width, height)
    },
    key="uniform_list \{self.item_count} \{self.item_height}",
  )
  container.layout_id
}

///|
/// 行高变了（文字倍数变化、切换紧凑排列）时，顶上的行和它滚出去的比例不变。滚动位置
/// 在两帧之间被改过就不换算：用户滚过，或者调用方已经按新行高算好了（表格、树）。
impl Element for UniformList with fn prepaint(self, bounds, window) {
  guard self.container.scroll is Some(scroll) else {
    return Element::prepaint(self.container, bounds, window)
  }
  if scroll.row_height > 0.0 &&
    scroll.row_height != self.item_height &&
    scroll.offset == scroll.row_offset {
    let inset = self.container.style.padding.top
    if scroll.offset > inset {
      scroll.offset = inset +
        (scroll.offset - inset) * self.item_height / scroll.row_height
    }
  }
  Element::prepaint(self.container, bounds, window)
  scroll.row_height = self.item_height
  scroll.row_offset = scroll.offset
}

///|
impl Element for UniformList with fn paint(self, bounds, window) {
  Element::paint(self.container, bounds, window)
}

///|
/// 一行按 `width` x `height` 单独布局，放到 (`x`, `y`)。
fn prepaint_row(
  row : AnyElement,
  root : LayoutRoot,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  window : Window,
) -> Unit {
  row.layout_as_root(root, Definite(width), Definite(height), window) |> ignore
  row.prepaint_at(x, y, window)
}

///|
/// 把 `container` 变成纵向滚动的虚拟列表（与 GPUI 的 `uniform_list` 相同）：
/// 一共 `item_count` 行，每行高 `item_height` 逻辑像素，每帧只调用
/// `render(start, end)` 构建看得见的行 [start, end)。滚动位置存在 `scroll` 里。
///
/// `container` 里只放行，不能有别的子元素（需要的话放在列表外面）。列表的
/// 高度按全部行算（可以用 `h`、`max_h`、`flex_1` 等限制），宽度不看行的内容。
/// 每行单独布局在宽为内容宽度（容器去掉边框和内边距）、高为 `item_height` 的
/// 块里，行之间没有间距（需要的话算进行高）。
///
/// `sticky_headers` 是分组标题的行号，升序：滚动时当前分组的标题停在顶边，被下一组的
/// 标题推走，和 `list` 的相同。标题也占一行，高 `item_height`。
///
/// 例：`div().flex_1() |> uniform_list(scroll, 10000, 32.0, (start, end) => Array::makei(end - start, i => row(start + i)))`
pub fn[E : IntoElement] uniform_list(
  container : Div,
  scroll : ScrollHandle,
  item_count : Int32,
  item_height : Float,
  render : (Int32, Int32) -> Array[E],
  sticky_headers~ : Array[Int32] = no_sticky_headers,
) -> AnyElement {
  guard item_height > 0.0 else { abort("uniform_list 的行高必须大于 0") }
  let container = container.overflow_y_scroll(scroll)
  let border = container.style.border_widths
  let padding = container.style.padding
  container.lazy_children(
    border.top + padding.top + Float::from_int(item_count) * item_height,
    (bounds, offset_x, offset_y, window) => {
      // 行排在边框和内边距以内；第 0 行顶边在 `top`
      let left = bounds.x + border.left + padding.left - offset_x
      let top = bounds.y + border.top + padding.top - offset_y
      let width = (bounds.width -
      border.left -
      border.right -
      padding.left -
      padding.right).max(0.0)
      // 看得见的行：当前的裁剪区域（容器自己的裁剪和外层的交集）碰到的行
      let visible = window.content_mask().bounds
      if visible.is_empty() {
        return []
      }
      let (start, end) = rows_in(
        visible.y - top,
        visible.bottom() - top,
        item_count,
        item_height,
      )
      if start >= end {
        return []
      }
      let roots = match scroll.rows {
        Some(roots) => roots
        None => {
          let roots = LayoutRoots::new()
          scroll.rows = Some(roots)
          roots
        }
      }
      let rows = []
      let (pinned, pinned_y) = if sticky_headers.is_empty() {
        (-1, 0.0F)
      } else {
        pinned_row(sticky_headers, bounds.y + border.top, top, item_height)
      }
      if pinned < 0 {
        for i, row in render(start, end) {
          let index = start + i
          let row = sticky_heading(
            row.into_any(),
            index,
            sticky_headers,
            window,
          )
          prepaint_row(
            row,
            roots.root(index, window),
            left,
            top + Float::from_int(index) * item_height,
            width,
            item_height,
            window,
          )
          rows.push(row)
        }
        return rows
      }
      let mut header : AnyElement? = None
      // 标题盖住的那一条不能点到下面的行：命中区域按标题以下的部分裁剪
      let covered = @scene.Bounds::new(
        bounds.x,
        visible.y,
        bounds.width,
        (pinned_y + item_height - visible.y).max(0.0),
      )
      let below = @scene.Bounds::new(
        visible.x,
        covered.bottom(),
        visible.width,
        (visible.bottom() - covered.bottom()).max(0.0),
      )
      window.with_content_mask(below, () => {
        for i, row in render(start, end) {
          let index = start + i
          let row = sticky_heading(
            row.into_any(),
            index,
            sticky_headers,
            window,
          )
          if index == pinned {
            header = Some(row)
            continue
          }
          prepaint_row(
            row,
            roots.root(index, window),
            left,
            top + Float::from_int(index) * item_height,
            width,
            item_height,
            window,
          )
          rows.push(row)
        }
      })
      let header = match header {
        Some(header) => header
        None =>
          sticky_heading(
            render(pinned, pinned + 1)[0].into_any(),
            pinned,
            sticky_headers,
            window,
          )
      }
      if window.a11y_on {
        window.a11y_occluder(covered)
      }
      prepaint_row(
        header,
        roots.root(pinned, window),
        left,
        pinned_y,
        width,
        item_height,
        window,
      )
      rows.push(header)
      rows
    },
  )
  |> ignore
  AnyElement::new(UniformList::{ container, item_count, item_height, })
}
