// 物理键位的名字（W3C `KeyboardEvent.code` 的写法：`KeyZ`、`BracketLeft`、`Digit1`），以及
// 每个键位在美式键盘上的按键名。宿主用它把系统的键码换成 `Keystroke::code`；绑定用
// `cmd-[KeyZ]` 按键位匹配。

///|
/// 一个物理键位。
priv struct PhysicalKey {
  /// W3C 的键位名
  code : String
  /// USB HID 键盘页（0x07）的用法编号；SDL 的扫描码、iOS 的 `UIKey.keyCode` 就是它
  usage : Int32
  /// 美式键盘上的按键名（`Keystroke::key` 的写法）
  key : String
}

///|
fn physical(code : String, usage : Int32, key : String) -> PhysicalKey {
  { code, usage, key, }
}

///|
/// 修饰键不产生按键事件，不在表里。
let physical_keys : Array[PhysicalKey] = [
  physical("KeyA", 4, "a"),
  physical("KeyB", 5, "b"),
  physical("KeyC", 6, "c"),
  physical("KeyD", 7, "d"),
  physical("KeyE", 8, "e"),
  physical("KeyF", 9, "f"),
  physical("KeyG", 10, "g"),
  physical("KeyH", 11, "h"),
  physical("KeyI", 12, "i"),
  physical("KeyJ", 13, "j"),
  physical("KeyK", 14, "k"),
  physical("KeyL", 15, "l"),
  physical("KeyM", 16, "m"),
  physical("KeyN", 17, "n"),
  physical("KeyO", 18, "o"),
  physical("KeyP", 19, "p"),
  physical("KeyQ", 20, "q"),
  physical("KeyR", 21, "r"),
  physical("KeyS", 22, "s"),
  physical("KeyT", 23, "t"),
  physical("KeyU", 24, "u"),
  physical("KeyV", 25, "v"),
  physical("KeyW", 26, "w"),
  physical("KeyX", 27, "x"),
  physical("KeyY", 28, "y"),
  physical("KeyZ", 29, "z"),
  physical("Digit1", 30, "1"),
  physical("Digit2", 31, "2"),
  physical("Digit3", 32, "3"),
  physical("Digit4", 33, "4"),
  physical("Digit5", 34, "5"),
  physical("Digit6", 35, "6"),
  physical("Digit7", 36, "7"),
  physical("Digit8", 37, "8"),
  physical("Digit9", 38, "9"),
  physical("Digit0", 39, "0"),
  physical("Enter", 40, "enter"),
  physical("Escape", 41, "escape"),
  physical("Backspace", 42, "backspace"),
  physical("Tab", 43, "tab"),
  physical("Space", 44, "space"),
  physical("Minus", 45, "-"),
  physical("Equal", 46, "="),
  physical("BracketLeft", 47, "["),
  physical("BracketRight", 48, "]"),
  physical("Backslash", 49, "\\"),
  // 欧洲键盘回车左边的键在 HID 里另有编号，W3C 仍叫 Backslash
  physical("Backslash", 50, "\\"),
  physical("Semicolon", 51, ";"),
  physical("Quote", 52, "'"),
  physical("Backquote", 53, "`"),
  physical("Comma", 54, ","),
  physical("Period", 55, "."),
  physical("Slash", 56, "/"),
  physical("F1", 58, "f1"),
  physical("F2", 59, "f2"),
  physical("F3", 60, "f3"),
  physical("F4", 61, "f4"),
  physical("F5", 62, "f5"),
  physical("F6", 63, "f6"),
  physical("F7", 64, "f7"),
  physical("F8", 65, "f8"),
  physical("F9", 66, "f9"),
  physical("F10", 67, "f10"),
  physical("F11", 68, "f11"),
  physical("F12", 69, "f12"),
  physical("Insert", 73, "insert"),
  physical("Home", 74, "home"),
  physical("PageUp", 75, "pageup"),
  physical("Delete", 76, "delete"),
  physical("End", 77, "end"),
  physical("PageDown", 78, "pagedown"),
  physical("ArrowRight", 79, "right"),
  physical("ArrowLeft", 80, "left"),
  physical("ArrowDown", 81, "down"),
  physical("ArrowUp", 82, "up"),
  physical("NumpadDivide", 84, "/"),
  physical("NumpadMultiply", 85, "*"),
  physical("NumpadSubtract", 86, "-"),
  physical("NumpadAdd", 87, "+"),
  physical("NumpadEnter", 88, "enter"),
  physical("Numpad1", 89, "1"),
  physical("Numpad2", 90, "2"),
  physical("Numpad3", 91, "3"),
  physical("Numpad4", 92, "4"),
  physical("Numpad5", 93, "5"),
  physical("Numpad6", 94, "6"),
  physical("Numpad7", 95, "7"),
  physical("Numpad8", 96, "8"),
  physical("Numpad9", 97, "9"),
  physical("Numpad0", 98, "0"),
  physical("NumpadDecimal", 99, "."),
  physical("IntlBackslash", 100, "\\"),
  physical("NumpadEqual", 103, "="),
  physical("F13", 104, "f13"),
  physical("F14", 105, "f14"),
  physical("F15", 106, "f15"),
  physical("F16", 107, "f16"),
  physical("F17", 108, "f17"),
  physical("F18", 109, "f18"),
  physical("F19", 110, "f19"),
  physical("F20", 111, "f20"),
  physical("F21", 112, "f21"),
  physical("F22", 113, "f22"),
  physical("F23", 114, "f23"),
  physical("F24", 115, "f24"),
  physical("IntlRo", 135, "\\"),
  physical("IntlYen", 137, "\\"),
]

///|
/// USB HID 键盘用法编号对应的物理键位名（`KeyZ`），给宿主填 `Keystroke::code`；修饰键和
/// 不认识的编号返回 `None`。
pub fn physical_key_name(usage : Int32) -> String? {
  for key in physical_keys {
    if key.usage == usage {
      return Some(key.code)
    }
  }
  None
}

///|
/// 物理键位 `code` 在美式键盘上的按键名。
fn us_key(code : String) -> String? {
  for key in physical_keys {
    if key.code == code {
      return Some(key.key)
    }
  }
  None
}
