// 框架和移动平台原生编辑器（Android 的 InputConnection、iOS 的 UITextInput、
// 鸿蒙的输入法框架）之间的同步协议。移动宿主和测试里的 `FakeTextInput` 共用
// 这一份逻辑：什么时候把文字、选区和键盘选项发给原生编辑器，什么时候要求它
// 重启输入；原生编辑器改了文字后怎样换算成对输入框的编辑。

///|
/// 发给原生编辑器的一次同步。`focus` 为 -1 表示关闭编辑器、收起键盘。
#derive(Eq, Debug)
pub(all) struct EditorSync {
  /// 正在编辑的焦点编号
  focus : Int32
  text : String
  /// 文字和上次同步时不同（或换了输入框），原生编辑器要替换内容
  changed : Bool
  start : Int32
  end : Int32
  /// 原生编辑器要重启输入：换了输入框、框架改了组字中的文字或元素请求结束组字
  reset : Bool
  keyboard : KeyboardOptions?
  /// 光标位置（逻辑像素），输入法据此摆放候选框
  caret : @scene.Bounds
}

///|
/// 一个窗口和原生编辑器之间的同步状态。
struct PlatformEditor {
  window : Window
  /// 原生编辑器正在编辑的焦点编号
  mut editing : Int32?
  /// 原生编辑器的组字区
  mut marked : (Int32, Int32)?
  /// 上次发给原生编辑器的文字（同一个字符串对象表示没有变化）
  mut last_text : String?
}

///|
pub fn PlatformEditor::new(window : Window) -> PlatformEditor {
  { window, editing: None, marked: None, last_text: None, }
}

///|
/// 原生编辑器正在编辑的焦点编号。
pub fn PlatformEditor::editing(self : PlatformEditor) -> Int32? {
  self.editing
}

///|
/// 原生编辑器正在编辑、而且编辑的就是当前焦点（或焦点刚离开）。
pub fn PlatformEditor::editing_focused(self : PlatformEditor) -> Bool {
  self.editing is Some(_) &&
  (self.window.focused_id() is None || self.editing == self.window.focused_id())
}

///|
/// 原生视图被销毁：之后重新连接时整体重发。
pub fn PlatformEditor::detach(self : PlatformEditor) -> Unit {
  self.editing = None
  self.last_text = None
  self.marked = None
}

///|
/// 算出这一次要发给原生编辑器的同步，没有要发的时返回 `None`。宿主在每帧画完、
/// 处理完按键和输入事件之前调用。
pub fn PlatformEditor::sync(self : PlatformEditor) -> EditorSync? {
  let window = self.window
  let reset = window.take_ime_reset()
  guard window.active_input_handler() is Some(handler) &&
    window.focused_id() is Some(focus) else {
    guard self.editing is Some(_) else { return None }
    self.detach()
    return Some({
      focus: -1,
      text: "",
      changed: true,
      start: 0,
      end: 0,
      reset: true,
      keyboard: None,
      caret: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    })
  }
  let text = (handler.text)()
  // 即使两个输入框共享同一个字符串，切换安全模式时也必须重新初始化原生编辑器。
  let changed = self.editing != Some(focus) ||
    !(self.last_text is Some(last) && physical_equal(last, text))
  let reset = reset ||
    self.editing != Some(focus) ||
    (changed && self.marked is Some(_))
  if reset {
    self.marked = None
  }
  self.editing = Some(focus)
  self.last_text = Some(text)
  let (start, end) = (handler.selected_range)()
  Some({
    focus,
    text,
    changed,
    start,
    end,
    reset,
    keyboard: window.keyboard_options(),
    caret: (handler.cursor_bounds)().unwrap_or(
      @scene.Bounds::new(0.0, 0.0, 1.0, 16.0),
    ),
  })
}

///|
/// 原生编辑器改了编辑内容：新的全文、选区和组字区（UTF-16 偏移）。换算成对
/// 输入框的替换，保留没有变化的前后缀。
pub fn PlatformEditor::edit(
  self : PlatformEditor,
  text : String,
  selection : (Int32, Int32),
  marked : (Int32, Int32)?,
) -> Unit {
  let window = self.window
  guard self.editing == window.focused_id() &&
    window.active_input_handler() is Some(handler) else {
    return
  }
  window.input_reveal.typed = true
  window.app.update(() => {
    apply_edit(handler, text, selection, self.marked, marked)
    if (handler.selected_range)() != selection {
      window.dispatch_ime_selection(selection)
    }
  })
  self.marked = marked
  // 单行输入框会把粘贴的换行归一化；下次同步时将归一化结果写回系统编辑器。
  let content = (handler.text)()
  self.last_text = if content == text { Some(content) } else { None }
}

///|
/// 软键盘发来的按键（`enter`、`backspace`、方向键等）。返回是否已处理。
///
/// 回车键类型是“完成”时，没有人消费普通回车就让输入框失焦、收起键盘；外层
/// 提交动作可以保留焦点（例如校验未通过）或把焦点交给下一项。
pub fn Window::dispatch_soft_key(
  self : Window,
  name : String,
  modifiers : Modifiers,
) -> Bool {
  let done = modifiers == Modifiers::none() &&
    name == "enter" &&
    self.keyboard_options() is Some({ return_key: Done, .. })
  self.set_modifiers(modifiers)
  let handled = self.dispatch_key_down({
    keystroke: { modifiers, key: name, key_char: None, },
    is_held: false,
  })
  if done && !handled && self.accepts_text_input() {
    self.blur()
  }
  handled || done
}

///|
// 系统输入法可能一次替换几个字符（联想、听写、拼音选词）。保留未变化的前后缀，
// 但旧、新预编辑区必须整段替换，边界不能切开代理对。
fn replacement(
  old : String,
  text : String,
  previous : (Int32, Int32)?,
  marked : (Int32, Int32)?,
) -> (Int32, Int32, Int32) {
  let mut start = 0
  let mut a = old.length()
  let mut b = text.length()
  let (old_start, old_end) = previous.unwrap_or((a, 0))
  let (new_start, new_end) = marked.unwrap_or((b, 0))
  while start < old_start &&
        start < new_start &&
        old.code_unit_at(start) == text.code_unit_at(start) {
    start += 1
  }
  if start > 0 && high_surrogate(old, start - 1) {
    start -= 1
  }
  while a > start &&
        b > start &&
        a > old_end &&
        b > new_end &&
        old.code_unit_at(a - 1) == text.code_unit_at(b - 1) {
    a -= 1
    b -= 1
  }
  if a > start && a < old.length() && high_surrogate(old, a - 1) {
    a += 1
    b += 1
  }
  (start, a, b)
}

///|
fn high_surrogate(text : String, index : Int32) -> Bool {
  let code = text.code_unit_at(index).to_int()
  code >= 0xD800 && code <= 0xDBFF
}

///|
fn apply_edit(
  handler : InputHandler,
  text : String,
  selection : (Int32, Int32),
  previous : (Int32, Int32)?,
  marked : (Int32, Int32)?,
) -> Unit {
  let old = (handler.text)()
  if old == text && previous == marked {
    return
  }
  let (start, a, b) = replacement(old, text, previous, marked)
  match marked {
    None => (handler.replace_text)(Some((start, a)), text[start:b].to_owned())
    Some((lo, hi)) => {
      // 分段选词可能同时提交前一段、开始下一段组字。
      let range = if lo == start && hi == b {
        (start, a)
      } else {
        (handler.replace_text)(Some((start, a)), text[start:b].to_owned())
        (lo, hi)
      }
      (handler.replace_and_mark_text)(
        Some(range),
        text[lo:hi].to_owned(),
        Some((selection.0 - lo, selection.1 - lo)),
      )
    }
  }
}
