///|
#borrow(text)
extern "C" fn sync_editor(
  focus : Int32,
  text : String,
  changed : Bool,
  start : Int32,
  end : Int32,
  reset : Bool,
  options : Int32,
  x : Float,
  y : Float,
  height : Float,
) -> Unit = "gpui_mobile_sync_editor"

///|
// 和 GPUIActivity、GPUIEditor 共用。每帧只传一个整数，文字仍然按需同步。
fn keyboard_flags(options : @ui.KeyboardOptions) -> Int32 {
  let kind = match options.keyboard_type {
    Text => 0
    Number => 1
    Email => 8
    Password => 16
    Url => 128
    Decimal => 256
  }
  let action = match options.return_key {
    Default => 0
    Done => 2
    Next => 32
    Newline => 64
  }
  let code = if options.one_time_code && options.keyboard_type != Password {
    4
  } else {
    0
  }
  kind | action | code
}

///|
fn Host::sync_input(self : Host) -> Unit {
  let window = self.window
  let reset = window.take_ime_reset()
  guard window.active_input_handler() is Some(handler) &&
    window.focused_id() is Some(focus) else {
    if self.editing is Some(_) {
      self.editing = None
      self.marked = None
      self.last_text = None
      sync_editor(-1, "", true, 0, 0, true, 0, 0.0, 0.0, 0.0)
    }
    return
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
  let caret = (handler.cursor_bounds)().unwrap_or(
    @scene.Bounds::new(0.0, 0.0, 1.0, 16.0),
  )
  sync_editor(
    focus,
    text,
    changed,
    start,
    end,
    reset,
    keyboard_flags(window.keyboard_options().unwrap()),
    caret.x,
    caret.y,
    caret.height,
  )
}

///|
/// 原生回调在帧间修改了编辑内容，下一次输入事件前同步给已连接的输入法。
pub fn flush_input() -> Unit {
  if running.val is Some(host) && host.editing is Some(_) {
    host.sync_input()
  }
}

///|
pub fn key(name : String, flags : Int32) -> Bool {
  let host = running.val.unwrap()
  let window = host.window
  let handled = dispatch_key(window, name, flags)
  // 下一个输入事件可能早于下一帧，必须先交还 Ctrl+A、退格等操作后的选区。
  // Next 切换焦点后，新处理器要到下一帧才登记；中间不要关闭键盘。
  if (@host.ANDROID || @host.OHOS) &&
    handled &&
    host.editing is Some(_) &&
    (window.focused_id() is None || host.editing == window.focused_id()) {
    host.sync_input()
  }
  handled
}

///|
fn dispatch_key(window : @ui.Window, name : String, flags : Int32) -> Bool {
  let done = flags == 0 &&
    name == "enter" &&
    window.keyboard_options() is Some({ return_key: Done, .. })
  let modifiers : @ui.Modifiers = {
    control: (flags & 1) != 0,
    alt: (flags & 2) != 0,
    shift: (flags & 4) != 0,
    platform: (flags & 8) != 0,
  }
  window.set_modifiers(modifiers)
  let handled = window.dispatch_key_down({
    keystroke: { modifiers, key: name, key_char: None, },
    is_held: false,
  })
  // 外层提交动作可以保留焦点（例如校验未通过）或把焦点交给下一项。
  if done && !handled && window.accepts_text_input() {
    window.blur()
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
pub fn edit(
  text : String,
  start : Int32,
  end : Int32,
  mark_start : Int32,
  mark_end : Int32,
) -> Unit {
  let host = running.val.unwrap()
  let window = host.window
  guard host.editing == window.focused_id() &&
    window.active_input_handler() is Some(handler) else {
    return
  }
  let marked = if mark_start < 0 { None } else { Some((mark_start, mark_end)) }
  window
  .app()
  .update(() => {
    apply_edit(handler, text, (start, end), host.marked, marked)
    if (handler.selected_range)() != (start, end) {
      window.dispatch_ime_selection((start, end))
    }
  })
  host.marked = marked
  // 单行输入框会把粘贴的换行归一化；下次同步时将归一化结果写回系统编辑器。
  let content = (handler.text)()
  host.last_text = if content == text { Some(content) } else { None }
}

///|
fn apply_edit(
  handler : @ui.InputHandler,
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
