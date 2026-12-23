///|
/// 快捷键的主修饰键是不是 Cmd（`Modifiers::platform`）：macOS 和 iOS（外接键盘）是，
/// 其余平台用 Ctrl。浏览器里要看运行的系统，见 `command_web.mbt`。
pub fn command_is_platform() -> Bool {
  MACOS || IOS
}
