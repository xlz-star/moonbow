// 虚拟列表的吸顶分组标题，`list` 和 `uniform_list` 共用：按升序的标题下标二分找到当前
// 分组，标题滚出顶边时停在那里，被下一组的标题推走。

///|
/// 没有吸顶标题时共用的空数组，绝不能 `push`。
let no_sticky_headers : Array[Int32] = []

///|
/// 升序的 `headers` 里不超过 `index` 的最后一个的位置，没有时是 -1。
fn last_at_most(headers : Array[Int32], index : Int32) -> Int32 {
  let mut low = 0
  let mut high = headers.length()
  while low < high {
    let mid = low + (high - low) / 2
    if headers[mid] <= index {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low - 1
}

///|
/// 停在顶边 `edge` 的分组标题是第几行、画在哪里；`top` 是第 0 行的顶边。没有该停住的
/// 标题时行号是 -1。
fn pinned_row(
  sticky : Array[Int32],
  edge : Float,
  top : Float,
  height : Float,
) -> (Int32, Float) {
  guard edge > top else { return (-1, 0.0) }
  let first = ((edge - top).to_double() / height.to_double()).floor().to_int()
  let k = last_at_most(sticky, first)
  guard k >= 0 else { return (-1, 0.0) }
  let index = sticky[k]
  if top + Float::from_int(index) * height >= edge {
    return (-1, 0.0)
  }
  let y = if k + 1 < sticky.length() {
    edge.min(top + Float::from_int(sticky[k + 1] - 1) * height)
  } else {
    edge
  }
  (index, y)
}

///|
/// 第 `index` 项是分组标题时，给读屏包上标题角色；没有读屏时原样返回。
fn sticky_heading(
  element : AnyElement,
  index : Int32,
  headers : Array[Int32],
  window : Window,
) -> AnyElement {
  guard window.a11y_on && !headers.is_empty() else { return element }
  let k = last_at_most(headers, index)
  guard k >= 0 && headers[k] == index else { return element }
  AnyElement::new(StickyHeading::{
    root: div().w_full().a11y_heading(2).child(element),
  })
}

///|
/// 分组标题的读屏节点。
priv struct StickyHeading {
  root : Div
}

///|
impl Element for StickyHeading with fn request_layout(self, window) {
  Element::request_layout(self.root, window)
}

///|
/// 标题的名字取里面的文字。文字在可点击的元素里时归那个元素，标题自己就没有名字，这时
/// 把它们抄过来：整行可点的标题读出来是标题，里面的按钮也还在。
impl Element for StickyHeading with fn prepaint(self, bounds, window) {
  let entries = window.a11y.entries
  let own = entries.length()
  Element::prepaint(self.root, bounds, window)
  let mut nested = false
  let name = StringBuilder()
  for i in (own + 1)..<entries.length() {
    let entry = entries[i]
    if entry.text is Some(text) && !(entry.kind is Element) && !text.is_empty() {
      if !name.is_empty() {
        name.write_char(' ')
      }
      name.write_string(text)
      nested = nested || entry.parent != own
    }
  }
  if nested {
    self.root.a11y_label(name.to_string()) |> ignore
  }
}

///|
impl Element for StickyHeading with fn paint(self, bounds, window) {
  Element::paint(self.root, bounds, window)
}
