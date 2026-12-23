// 描述列表，移植自 gpui-kit 的 `description_list.rs`（Apache-2.0）：一组“标签 -
// 值”，按列数排成若干行；横向布局时标签在左（固定宽度，带 `description_list_label`
// 底色）、值在右，竖向布局时标签在值的上面。条目可以跨多列，放不下当前行就换行；
// 分隔条占满一行。带边框时外面圆角描边、行与行、标签与值之间画分隔线。
//
// 与 gpui-kit 的不同：
//
// - 标签和值可以是字符串或任意元素（`DescriptionText::Text`、`Element`），没有
//   gpui-kit 的富文本 `Text`，要富文本自己拼元素；
// - `label_width` 只给像素；
// - 从右往左的布局里整个列表镜像：第一列在右边，标签在值的右边，分隔线跟着换边；
// - 读屏：整个列表是一个 `DescriptionList`，标签是 `Term`、值是 `Definition`；标签、值是字符串
//   时各合成一个节点（名字就是那段文字），是元素时里面的节点（按钮、链接）原样保留。

///|
/// 标签或值：字符串，或者任意元素。
pub enum DescriptionText {
  Text(String)
  Element(@ui.AnyElement)
}

///|
fn DescriptionText::build(self : DescriptionText) -> @ui.AnyElement {
  match self {
    Text(text) => @ui.div().child(text).into_any()
    Element(element) => element
  }
}

///|
/// 列表里的一项：带标签和值、可以跨列的条目，或者一条分隔。
pub enum DescriptionItem {
  Item(label~ : DescriptionText, value~ : DescriptionText, span~ : Int32)
  Separator
}

///|
/// 新条目：标签是 `label`，值是空串，跨 1 列。
pub fn DescriptionItem::new(label : String) -> DescriptionItem {
  Item(label=Text(label), value=Text(""), span=1)
}

///|
/// 新条目，标签是任意元素。
pub fn[E : @ui.IntoElement] DescriptionItem::with_label(
  label : E,
) -> DescriptionItem {
  Item(label=Element(label.into_any()), value=Text(""), span=1)
}

///|
/// 设值（字符串）。分隔条没有值，原样返回。
pub fn DescriptionItem::value(
  self : DescriptionItem,
  value : String,
) -> DescriptionItem {
  match self {
    Item(label~, span~, ..) => Item(label~, value=Text(value), span~)
    Separator => Separator
  }
}

///|
/// 设值（任意元素）。
pub fn[E : @ui.IntoElement] DescriptionItem::value_element(
  self : DescriptionItem,
  value : E,
) -> DescriptionItem {
  match self {
    Item(label~, span~, ..) =>
      Item(label~, value=Element(value.into_any()), span~)
    Separator => Separator
  }
}

///|
/// 跨几列，默认 1。只对条目有效。
pub fn DescriptionItem::span(
  self : DescriptionItem,
  span : Int32,
) -> DescriptionItem {
  match self {
    Item(label~, value~, ..) => Item(label~, value~, span~)
    Separator => Separator
  }
}

///|
pub struct DescriptionList {
  priv items : Array[DescriptionItem]
  priv mut size : Size
  priv mut axis : @ui.Axis
  priv mut label_width : Float
  priv mut bordered : Bool
  priv mut columns : Int32
}

///|
/// 新建描述列表：横向、带边框、3 列、标签宽 120 像素、中号。
pub fn DescriptionList::new() -> DescriptionList {
  {
    items: [],
    size: Medium,
    axis: Horizontal,
    label_width: 120.0,
    bordered: true,
    columns: 3,
  }
}

///|
/// 竖向的描述列表：标签在值的上面。
pub fn DescriptionList::vertical() -> DescriptionList {
  DescriptionList::new().layout(Vertical)
}

///|
pub fn DescriptionList::horizontal() -> DescriptionList {
  DescriptionList::new().layout(Horizontal)
}

///|
pub fn DescriptionList::layout(
  self : DescriptionList,
  axis : @ui.Axis,
) -> DescriptionList {
  self.axis = axis
  self
}

///|
/// 标签的宽度（像素），只对横向有效，默认 120。
pub fn DescriptionList::label_width(
  self : DescriptionList,
  width : Float,
) -> DescriptionList {
  self.label_width = width
  self
}

///|
/// 是不是带边框，默认带。不带边框时没有内边距，行与行之间留间隔。
pub fn DescriptionList::bordered(
  self : DescriptionList,
  bordered : Bool,
) -> DescriptionList {
  self.bordered = bordered
  self
}

///|
/// 列数，钳在 1 到 10，默认 3。
pub fn DescriptionList::columns(
  self : DescriptionList,
  columns : Int32,
) -> DescriptionList {
  self.columns = columns.clamp(min=1, max=10)
  self
}

///|
pub fn DescriptionList::with_size(
  self : DescriptionList,
  size : Size,
) -> DescriptionList {
  self.size = size
  self
}

///|
pub fn DescriptionList::small(self : DescriptionList) -> DescriptionList {
  self.with_size(Small)
}

///|
pub fn DescriptionList::large(self : DescriptionList) -> DescriptionList {
  self.with_size(Large)
}

///|
/// 加一个条目：标签、值、跨几列。
pub fn DescriptionList::item(
  self : DescriptionList,
  label : String,
  value : String,
  span : Int32,
) -> DescriptionList {
  self.items.push(Item(label=Text(label), value=Text(value), span~))
  self
}

///|
pub fn DescriptionList::child(
  self : DescriptionList,
  child : DescriptionItem,
) -> DescriptionList {
  self.items.push(child)
  self
}

///|
pub fn DescriptionList::children(
  self : DescriptionList,
  children : Array[DescriptionItem],
) -> DescriptionList {
  for child in children {
    self.items.push(child)
  }
  self
}

///|
/// 加一条分隔：独占一行。
pub fn DescriptionList::separator(self : DescriptionList) -> DescriptionList {
  self.items.push(Separator)
  self
}

///|
/// 把条目按列数分行：`spans` 是每个条目跨的列数（分隔条给 `columns`），返回每行里
/// 条目的序号。条目跨的列数不超过 `columns`（超过的按 `columns` 算，不然会在它
/// 前面空出一行）；放不下当前行就另起一行。
pub fn DescriptionList::group_rows(
  spans : Array[Int32],
  columns : Int32,
) -> Array[Array[Int32]] {
  let rows : Array[Array[Int32]] = []
  let mut current = 0
  for index, raw in spans {
    let span = raw.clamp(min=1, max=columns)
    if rows.is_empty() {
      rows.push([])
    }
    if current + span > columns {
      rows.push([])
      current = 0
    }
    rows[rows.length() - 1].push(index.to_int())
    current += span
  }
  rows
}

///|
pub impl @ui.IntoElement for DescriptionList with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend DescriptionList with @ui.IntoElement::{into_any}

///|
/// 设弹性基准：占一行的 `fraction`。
fn description_basis(element : @ui.Div, fraction : Float) -> @ui.Div {
  element.style().flex_basis = @ui.Length::Fraction(fraction)
  element
}

///|
pub impl @ui.RenderOnce for DescriptionList with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let (base_gap, pad_x, pad_y) : (Float, Float, Float) = match self.size {
    XSmall | Small => (2.0, 4.0, 2.0)
    Large => (8.0, 12.0, 6.0)
    _ => (4.0, 8.0, 4.0)
  }
  let horizontal = self.axis is Horizontal
  let (pad_x, pad_y) = if self.bordered { (pad_x, pad_y) } else { (0.0, 0.0) }
  let gap : Float = if self.bordered { 0.0 } else { base_gap }
  let columns = self.columns
  // 每一项实际占的列数：钳在 columns 以内，分隔条占满一行
  let spans = self.items.map(item => {
    match item {
      Item(span~, ..) => span.clamp(min=1, max=columns)
      Separator => columns
    }
  })
  let rows = DescriptionList::group_rows(spans, columns)
  let root = v_flex().gap(gap).overflow_hidden()
  let recording = window.accessibility_recording()
  if recording {
    root.a11y_role(DescriptionList) |> ignore
  }
  if self.bordered {
    root.rounded(theme.radius).border(1.0).border_color(c.border) |> ignore
  }
  let taken : Array[DescriptionItem?] = self.items.map(item => Some(item))
  for row_index, row in rows {
    let is_last = row_index == rows.length() - 1
    let line = h_flex().flex_row_dir(app).items_stretch()
    if self.bordered && !is_last {
      line.border_b(1.0).border_color(c.border) |> ignore
    }
    for item_index, index in row {
      let is_first_col = item_index == 0
      guard taken[index] is Some(item) else { continue }
      taken[index] = None
      match item {
        Item(label~, value~, span~) => {
          let span = span.clamp(min=1, max=columns)
          let cell = if horizontal {
            @ui.div().flex().flex_row_dir(app).h_full()
          } else {
            v_flex()
          }
          cell.flex_1().overflow_hidden() |> ignore
          description_basis(
            cell,
            Float::from_int(span.to_int()) / Float::from_int(columns.to_int()),
          )
          |> ignore
          let label_box = @ui.div()
            .text_color(c.description_list_label_foreground)
            .text_size(rem(0.875))
            .px(pad_x)
            .py(pad_y)
          if horizontal {
            label_box.h_full().w(self.label_width).flex_none() |> ignore
          }
          if self.bordered {
            if horizontal {
              label_box.border_e(1.0, app) |> ignore
              if !is_first_col {
                label_box.border_s(1.0, app) |> ignore
              }
            } else {
              label_box.border_b(1.0) |> ignore
            }
            label_box
            .border_color(c.border)
            .bg(theme.tokens.description_list_label)
            |> ignore
          }
          label_box.child(label.build()) |> ignore
          let value_box = @ui.div()
            .flex_1()
            .min_w(0.0)
            .px(pad_x)
            .py(pad_y)
            .overflow_hidden()
            .child(value.build())
          if recording {
            label_box.a11y_role(Term) |> ignore
            if label is Text(_) {
              label_box.a11y_merge_descendants() |> ignore
            }
            value_box.a11y_role(Definition) |> ignore
            if value is Text(_) {
              value_box.a11y_merge_descendants() |> ignore
            }
          }
          cell.child(label_box).child(value_box) |> ignore
          line.child(cell) |> ignore
        }
        Separator => {
          let bar = @ui.div().h(8.0).w_full()
          if self.bordered {
            bar.bg(theme.tokens.description_list_label) |> ignore
          }
          line.child(bar) |> ignore
        }
      }
    }
    root.child(line) |> ignore
  }
  root.into_any()
}
