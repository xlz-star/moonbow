// Linux 的目录规则：XDG Base Directory 规范和 xdg-user-dirs 的配置文件。只做推导，环境变量
// 和文件由调用方提供。

///|
fn xdg_dir(
  kind : Kind,
  app_id : String,
  uid : Int32,
  env : (String) -> String?,
  read : (String) -> String,
) -> String raise PathError {
  // 规范要求忽略相对路径
  let absolute = (name : String) => {
    match env(name) {
      Some(path) if path.has_prefix("/") =>
        Some(path.trim_end(chars="/").to_owned())
      _ => None
    }
  }
  if kind is Temporary {
    // 多个用户共用 /tmp，目录名带上用户编号
    return "\{absolute("TMPDIR").unwrap_or("/tmp")}/\{app_id}-\{uid}"
  }
  let under_home = (name : String) => {
    match absolute("HOME") {
      Some(home) => "\{home}/\{name}"
      None =>
        raise Unavailable(
          "环境变量 HOME 没有设置成绝对路径，取不到应用目录",
        )
    }
  }
  let base = match kind {
    Data =>
      match absolute("XDG_DATA_HOME") {
        Some(path) => path
        None => under_home(".local/share")
      }
    Cache =>
      match absolute("XDG_CACHE_HOME") {
        Some(path) => path
        None => under_home(".cache")
      }
    _ => {
      let config = match absolute("XDG_CONFIG_HOME") {
        Some(path) => path
        None => under_home(".config")
      }
      let home = under_home("").trim_end(chars="/").to_owned()
      match documents_entry(read("\{config}/user-dirs.dirs"), home) {
        Some(path) => path
        None => "\{home}/Documents"
      }
    }
  }
  "\{base}/\{app_id}"
}

///|
/// `user-dirs.dirs` 里的文档目录。格式是 `XDG_DOCUMENTS_DIR="$HOME/文档"` 或引号里写绝对
/// 路径，反斜杠转义下一个字符；后面的行覆盖前面的。
fn documents_entry(text : String, home : String) -> String? {
  let mut found = None
  for line in text.split("\n") {
    let line = line.trim()
    guard line.has_prefix("XDG_DOCUMENTS_DIR=\"") else { continue }
    let value = StringBuilder()
    let mut escaped = false
    let mut closed = false
    for c in line["XDG_DOCUMENTS_DIR=\"".length():] {
      if escaped {
        value.write_char(c)
        escaped = false
      } else if c == '\\' {
        escaped = true
      } else if c == '"' {
        closed = true
        break
      } else {
        value.write_char(c)
      }
    }
    guard closed else { continue }
    let path = value.to_string().trim_end(chars="/").to_owned()
    if path == "$HOME" {
      found = Some(home)
    } else if path.has_prefix("$HOME/") {
      found = Some("\{home}\{path["$HOME".length():]}")
    } else if path.has_prefix("/") {
      found = Some(path)
    }
  }
  found
}
