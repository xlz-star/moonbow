// 在检查树（`@ui.Window::inspect`）里找元素。查找条件可以组合，每次都在最新
// 一帧的检查树上求值，和 Flutter 的 Finder 相同的用法。

///|
/// 检查树里的一个元素，带着它在树里的位置。
pub struct Element {
  node : @ui.InspectNode
  /// 从根到它的祖先（不含根和它自己），由近到远是倒序：最后一个是父节点
  ancestors : Array[@ui.InspectNode]
}

///|
/// 查找条件。
pub struct Finder {
  /// 出错时显示的说明，例如 `文字 "登录"`
  describe : String
  priv select : (Array[Element]) -> Array[Element]
}

///|
pub impl Show for Finder with fn output(self, logger) {
  logger.write_string(self.describe)
}

///|
/// 查找结果。
#derive(Debug)
pub enum Found {
  Nothing
  One(Element)
  Many(Array[Element])
}

///|
pub impl @debug.Debug for Element with fn to_repr(self) {
  @debug.Repr(describe_node(self.node))
}

///|
fn filter(describe : String, pred : (Element) -> Bool) -> Finder {
  { describe, select: all => all.filter(pred), }
}

///|
/// `Div::id` 等给的编号。
pub fn by_id(id : String) -> Finder {
  filter("编号 \"\{id}\"", e => e.node.id == Some(id))
}

///|
/// 文字元素（`text`、字符串子元素、输入框）的内容。`exact=false` 时包含即可。
pub fn by_text(text : String, exact~ : Bool = true) -> Finder {
  filter(
    if exact {
      "文字 \"\{text}\""
    } else {
      "含有 \"\{text}\" 的文字"
    },
    e => {
      match e.node.text {
        Some(content) =>
          if exact {
            content == text
          } else {
            content.contains(text)
          }
        None => false
      }
    },
  )
}

///|
/// 某种元素。
pub fn by_kind(kind : @ui.InspectKind) -> Finder {
  filter("\{@debug.to_string(kind)} 元素", e => e.node.kind == kind)
}

///|
/// 视图 `entity` 画出来的元素里最外层的那些（MoonBit 没有运行时类型，用它代替
/// Flutter 的 `find.byType`）。
pub fn[V] by_view(entity : @ui.Entity[V]) -> Finder {
  let id = entity.id()
  filter("视图 \{id}", e => {
    e.node.view == id &&
    !(e.ancestors.length() > 0 &&
    e.ancestors[e.ancestors.length() - 1].view == id)
  })
}

///|
/// 拥有焦点的元素。
pub fn focused() -> Finder {
  filter("拥有焦点的元素", e => e.node.focused)
}

///|
/// 满足 `pred` 的元素。
pub fn by_predicate(
  describe : String,
  pred : (@ui.InspectNode) -> Bool,
) -> Finder {
  filter(describe, e => pred(e.node))
}

///|
/// 位于 `of` 找到的某个元素里面的元素。
pub fn Finder::descendant(self : Finder, of~ : Finder) -> Finder {
  {
    describe: "\{of.describe} 里的 \{self.describe}",
    select: all => {
      let outer = (of.select)(all).map(e => e.node.path)
      (self.select)(all).filter(e => {
        e.ancestors.iter().any(a => outer.iter().any(p => p == a.path))
      })
    },
  }
}

///|
/// 包含 `of` 找到的某个元素的元素。
pub fn Finder::ancestor(self : Finder, of~ : Finder) -> Finder {
  {
    describe: "包含 \{of.describe} 的 \{self.describe}",
    select: all => {
      let inner = (of.select)(all)
      (self.select)(all).filter(e => {
        inner
        .iter()
        .any(i => i.ancestors.iter().any(a => a.path == e.node.path))
      })
    },
  }
}

///|
/// 第 `index` 个（从 0 开始，按绘制顺序）。
pub fn Finder::at(self : Finder, index : Int32) -> Finder {
  {
    describe: "\{self.describe} 中的第 \{index + 1} 个",
    select: all => {
      let found = (self.select)(all)
      if index >= 0 && index < found.length() {
        [found[index]]
      } else {
        []
      }
    },
  }
}

///|
/// 第一个。
pub fn Finder::first(self : Finder) -> Finder {
  self.at(0)
}

///|
/// 最后一个。
pub fn Finder::last(self : Finder) -> Finder {
  {
    describe: "\{self.describe} 中的最后一个",
    select: all => {
      let found = (self.select)(all)
      if found.is_empty() {
        []
      } else {
        [found[found.length() - 1]]
      }
    },
  }
}

///|
/// 只要没有被完全裁掉的。
pub fn Finder::visible(self : Finder) -> Finder {
  {
    describe: "可见的 \{self.describe}",
    select: all => (self.select)(all).filter(e => e.node.visible is Some(_)),
  }
}

///|
/// 把检查树摊平成按绘制顺序排列的元素。
fn flatten(root : @ui.InspectNode) -> Array[Element] {
  let out = []
  fn walk(node : @ui.InspectNode, ancestors : Array[@ui.InspectNode]) -> Unit {
    for child in node.children {
      out.push({ node: child, ancestors, })
      walk(child, [..ancestors, child])
    }
  }

  walk(root, [])
  out
}

///|
/// 一个元素的简短说明：种类、编号、文字和位置。
fn describe_node(node : @ui.InspectNode) -> String {
  let buf = StringBuilder()
  buf.write_string(@debug.to_string(node.kind))
  if node.id is Some(id) {
    buf.write_string(" #\{id}")
  }
  if node.text is Some(text) {
    let shown = if text.length() > 40 {
      text[:40].to_owned() + "…"
    } else {
      text
    }
    buf.write_string(" \"\{shown}\"")
  }
  let b = node.bounds
  buf.write_string(
    " [\{b.x.round().to_int()}, \{b.y.round().to_int()}, \{b.width.round().to_int()}x\{b.height.round().to_int()}]",
  )
  if node.visible is None {
    buf.write_string(" 不可见")
  }
  buf.to_string()
}
