///|
/// 系统默认文件和网址打开程序。目标始终作为独立参数交给系统。
pub fn opener() -> String {
  if MACOS {
    "/usr/bin/open"
  } else if WINDOWS {
    "explorer.exe"
  } else {
    "xdg-open"
  }
}

///|
/// Windows 路径和 Git 输出统一用 `/`。POSIX 文件名里的反斜杠是普通字符。
pub fn slashes(path : String) -> String {
  if WINDOWS && path.contains("\\") {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
}

///|
/// 只认盘符根目录（C:/），C:foo 仍然是相对路径。
pub fn drive_rooted(path : StringView) -> Bool {
  WINDOWS &&
  path.length() >= 3 &&
  path[1] == ':' &&
  (path[2] == '/' || path[2] == '\\') &&
  ((path[0] >= 'a' && path[0] <= 'z') || (path[0] >= 'A' && path[0] <= 'Z'))
}

///|
/// 相对路径从 `base` 起算，绝对路径（含 UNC）直接使用。
pub fn absolute_path(base : String, path : String) -> String {
  let path = slashes(path)
  if path.has_prefix("/") || drive_rooted(path) {
    path
  } else {
    let base = slashes(base).trim_end(chars="/")
    "\{base}/\{path}"
  }
}
