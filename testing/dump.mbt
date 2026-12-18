// 检查树的文本形式，用来做快照（`inspect(t.dump(), content=...)`，
// `moon test --update` 更新）。

///|
/// 一个元素值不值得出现在精简的树里：有编号、文字、焦点、命中区域、可以滚动，
/// 或者不是 `Div`。
fn notable(node : @ui.InspectNode) -> Bool {
  node.kind != Div ||
  node.id is Some(_) ||
  node.text is Some(_) ||
  node.focus is Some(_) ||
  node.clickable ||
  node.scrollable
}

///|
fn dump_line(node : @ui.InspectNode) -> String {
  let buf = StringBuilder()
  buf.write_string(@debug.to_string(node.kind))
  if node.id is Some(id) {
    buf.write_string(" #\{id}")
  }
  if node.text is Some(text) {
    buf.write_string(" \{@debug.to_string(text)}")
  }
  let b = node.bounds
  buf.write_string(
    " [\{b.x.round().to_int()}, \{b.y.round().to_int()}, \{b.width.round().to_int()}x\{b.height.round().to_int()}]",
  )
  match node.visible {
    None => buf.write_string(" 不可见")
    Some(v) =>
      if v != b {
        buf.write_string(
          " 可见 [\{v.x.round().to_int()}, \{v.y.round().to_int()}, \{v.width.round().to_int()}x\{v.height.round().to_int()}]",
        )
      }
  }
  if node.focused {
    buf.write_string(" 焦点")
  }
  if node.clickable {
    buf.write_string(" 可点")
  }
  if node.scrollable {
    buf.write_string(" 可滚动")
  }
  buf.to_string()
}

///|
fn dump_into(
  node : @ui.InspectNode,
  depth : Int32,
  all : Bool,
  out : StringBuilder,
) -> Unit {
  let shown = all || notable(node)
  if shown {
    for _ in 0..<depth {
      out.write_string("  ")
    }
    out.write_string(dump_line(node))
    out.write_char('\n')
  }
  let next = if shown { depth + 1 } else { depth }
  for child in node.children {
    dump_into(child, next, all, out)
  }
}

///|
/// 检查树的文本形式：每行一个元素（种类、编号、文字、位置和状态），缩进表示
/// 层级。默认省略没有编号、文字和交互的 `Div`（它们的子元素上提一层），
/// `all=true` 时全部列出。`of` 只列出它找到的那个元素的子树。坐标取整。
pub fn Tester::dump(
  self : Tester,
  of? : Finder,
  all~ : Bool = false,
) -> String raise TesterError {
  let out = StringBuilder()
  match of {
    Some(finder) => dump_into(self.one(finder).node, 0, all, out)
    None =>
      for child in self.window.inspect().children {
        dump_into(child, 0, all, out)
      }
  }
  out.to_string()
}
