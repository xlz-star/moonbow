// 模拟移动平台的输入法（相当于 Flutter 的 `TestTextInput`）。框架这一侧和
// 移动宿主走的是同一份协议（`@ui.PlatformEditor`）：每画一帧，框架把文字、选区、
// 键盘选项发给原生编辑器；输入法改了文字，原生编辑器把新的全文、选区和组字区
// 交回框架。这里扮演原生编辑器，记录框架发来的每一次同步，也可以像输入法那样
// 提交文字、开始组字、删字、按软键盘上的键。
//
// 协议里的偏移都是 UTF-16 码元。

///|
struct FakeTextInput {
  editor : @ui.PlatformEditor
  window : @ui.Window
  /// 框架发来的同步，按顺序；只记有变化的（文字、选区、重启、键盘选项、焦点）
  log : Array[@ui.EditorSync]
  mut last : @ui.EditorSync?
  /// 原生编辑器这一侧的状态
  mut text : String
  mut selection : (Int32, Int32)
  mut marked : (Int32, Int32)?
  /// 编辑之后画一帧（由 `Tester` 设置）
  mut after_edit : () -> Unit
}

///|
fn FakeTextInput::new(window : @ui.Window) -> FakeTextInput {
  {
    editor: @ui.PlatformEditor::new(window),
    window,
    log: [],
    last: None,
    text: "",
    selection: (0, 0),
    marked: None,
    after_edit: () => (),
  }
}

///|
/// 取走框架要发给原生编辑器的同步，更新这一侧的状态。
fn FakeTextInput::sync(self : FakeTextInput) -> Unit {
  guard self.editor.sync() is Some(sync) else { return }
  if sync.focus < 0 {
    self.text = ""
    self.selection = (0, 0)
    self.marked = None
  } else {
    if sync.changed || sync.reset {
      self.text = sync.text
    }
    if sync.reset {
      self.marked = None
    }
    self.selection = (sync.start, sync.end)
  }
  let interesting = match self.last {
    None => true
    Some(last) =>
      sync.changed ||
      sync.reset ||
      last.focus != sync.focus ||
      last.start != sync.start ||
      last.end != sync.end ||
      last.keyboard != sync.keyboard ||
      last.caret != sync.caret
  }
  self.last = Some(sync)
  if interesting {
    self.log.push(sync)
  }
}

///|
/// 框架发来的同步（只记有变化的：文字、选区、重启、键盘选项、焦点、光标框），
/// 按顺序。每条的 `caret` 是那次同步时的光标框（逻辑像素）。
pub fn FakeTextInput::log(self : FakeTextInput) -> Array[@ui.EditorSync] {
  self.log
}

///|
/// 最近一次同步的光标框（逻辑像素，窗口坐标），输入法据此摆放候选框、移动端
/// 据此把光标滚进可见区域。没有输入框拥有焦点（编辑器已关闭）时是 `None`。
/// 测“光标留在视口里”时和输入框的 `visible` 区域比较。
pub fn FakeTextInput::caret_bounds(self : FakeTextInput) -> @scene.Bounds? {
  match self.last {
    Some(sync) if sync.focus >= 0 => Some(sync.caret)
    _ => None
  }
}

///|
/// 清空记录。
pub fn FakeTextInput::clear_log(self : FakeTextInput) -> Unit {
  self.log.clear()
}

///|
/// 原生编辑器正在编辑（有输入框拥有焦点，键盘应当弹出）。
pub fn FakeTextInput::is_active(self : FakeTextInput) -> Bool {
  self.editor.editing() is Some(_)
}

///|
/// 原生编辑器这一侧的全文。
pub fn FakeTextInput::text(self : FakeTextInput) -> String {
  self.text
}

///|
/// 原生编辑器这一侧的选区。
pub fn FakeTextInput::selection(self : FakeTextInput) -> (Int32, Int32) {
  self.selection
}

///|
/// 原生编辑器这一侧的组字区。
pub fn FakeTextInput::marked(self : FakeTextInput) -> (Int32, Int32)? {
  self.marked
}

///|
/// 把新的全文、选区和组字区交给框架（输入法改了文字），再画一帧。
fn FakeTextInput::apply(
  self : FakeTextInput,
  text : String,
  selection : (Int32, Int32),
  marked : (Int32, Int32)?,
) -> Unit {
  self.text = text
  self.selection = selection
  self.marked = marked
  self.editor.edit(text, selection, marked)
  (self.after_edit)()
}

///|
/// 正在替换的区间：有组字区时是组字区，否则是选区。
fn FakeTextInput::target(self : FakeTextInput) -> (Int32, Int32) {
  match self.marked {
    Some(range) => range
    None => {
      let (a, b) = self.selection
      (a.min(b), a.max(b))
    }
  }
}

///|
fn splice(text : String, lo : Int32, hi : Int32, insert : String) -> String {
  let lo = lo.clamp(min=0, max=text.length())
  let hi = hi.clamp(min=lo, max=text.length())
  text[:lo].to_owned() + insert + text[hi:].to_owned()
}

///|
/// 提交文字：替换组字区（没有时替换选区），光标放在提交的文字后面，结束组字。
pub fn FakeTextInput::commit(self : FakeTextInput, text : String) -> Unit {
  let (lo, hi) = self.target()
  let caret = lo + text.length()
  self.apply(splice(self.text, lo, hi, text), (caret, caret), None)
}

///|
/// 组字（例如拼音）：替换组字区（没有时替换选区），把 `text` 标成组字区，
/// 光标在组字区内的 `cursor` 处（默认在末尾）。
pub fn FakeTextInput::compose(
  self : FakeTextInput,
  text : String,
  cursor~ : Int32 = text.length(),
) -> Unit {
  let (lo, hi) = self.target()
  let caret = lo + cursor.clamp(min=0, max=text.length())
  self.apply(
    splice(self.text, lo, hi, text),
    (caret, caret),
    Some((lo, lo + text.length())),
  )
}

///|
/// 按原样接受组字区的文字，结束组字。
pub fn FakeTextInput::finish_composing(self : FakeTextInput) -> Unit {
  self.apply(self.text, self.selection, None)
}

///|
/// 删掉光标（或选区）前 `before`、后 `after` 个 UTF-16 码元，结束组字。
pub fn FakeTextInput::delete_surrounding(
  self : FakeTextInput,
  before : Int32,
  after : Int32,
) -> Unit {
  let (a, b) = self.selection
  let lo = a.min(b)
  let hi = a.max(b)
  let start = (lo - before).max(0)
  let end = (hi + after).min(self.text.length())
  let text = splice(splice(self.text, hi, end, ""), start, lo, "")
  let selection = (start, start + (hi - lo))
  self.apply(text, selection, None)
}

///|
/// 移动光标或改变选区。
pub fn FakeTextInput::select(
  self : FakeTextInput,
  start : Int32,
  end : Int32,
) -> Unit {
  self.apply(self.text, (start, end), self.marked)
}

///|
/// 软键盘上的键：`enter`、`backspace`、方向键等。返回框架是否处理了。
pub fn FakeTextInput::key(self : FakeTextInput, name : String) -> Bool {
  let handled = self.window.dispatch_soft_key(name, @ui.Modifiers::none())
  (self.after_edit)()
  handled
}
