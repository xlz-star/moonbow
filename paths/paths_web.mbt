///|
/// 浏览器没有文件系统目录。少量设置用 `@prefs`，它在浏览器里写 `localStorage`。
fn directory(_kind : Kind) -> String raise PathError {
  raise Unsupported
}
