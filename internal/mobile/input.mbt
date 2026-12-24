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
  guard self.editor.sync() is Some(sync) else { return }
  sync_editor(
    sync.focus,
    sync.text,
    sync.changed,
    sync.start,
    sync.end,
    sync.reset,
    match sync.keyboard {
      Some(options) => keyboard_flags(options)
      None => 0
    },
    sync.caret.x,
    sync.caret.y,
    sync.caret.height,
  )
}

///|
/// 原生回调在帧间修改了编辑内容，下一次输入事件前同步给已连接的输入法。
pub fn flush_input() -> Unit {
  if running.val is Some(host) && host.editor.editing() is Some(_) {
    host.sync_input()
  }
}

///|
/// 宿主送来的按键，返回框架有没有处理。`flags` 的位：1 Ctrl，2 Alt，4 Shift，8 Meta，16 按住
/// 产生的重复，32 松开，64 外接键盘（按下和松开分开送；没有这一位的是软键盘的按键，按下后马上
/// 松开），第 8 位起是系统的键码，见 `hardware_code`。
pub fn key(name : String, flags : Int32) -> Bool {
  let host = running.val.unwrap()
  let handled = dispatch_key(host.window, name, flags)
  // 下一个输入事件可能早于下一帧，必须先交还 Ctrl+A、退格等操作后的选区。
  // Next 切换焦点后，新处理器要到下一帧才登记；中间不要关闭键盘。
  if (@host.ANDROID || @host.OHOS) && handled && host.editor.editing_focused() {
    host.sync_input()
  }
  handled
}

///|
fn dispatch_key(window : @ui.Window, name : String, flags : Int32) -> Bool {
  let modifiers : @ui.Modifiers = {
    control: (flags & 1) != 0,
    alt: (flags & 2) != 0,
    shift: (flags & 4) != 0,
    platform: (flags & 8) != 0,
  }
  if (flags & 64) == 0 {
    return window.dispatch_soft_key(name, modifiers)
  }
  let keystroke : @ui.Keystroke = {
    modifiers,
    key: name,
    key_char: None,
    code: hardware_code(flags >> 8),
  }
  if (flags & 32) != 0 {
    window.set_modifiers(modifiers)
    window.dispatch_key_up({ keystroke, })
  } else {
    window.dispatch_editor_key({ keystroke, is_held: (flags & 16) != 0, })
  }
}

///|
pub fn edit(
  text : String,
  start : Int32,
  end : Int32,
  mark_start : Int32,
  mark_end : Int32,
) -> Unit {
  let marked = if mark_start < 0 { None } else { Some((mark_start, mark_end)) }
  running.val.unwrap().editor.edit(text, (start, end), marked)
}
