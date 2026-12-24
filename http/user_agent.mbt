// 默认 User-Agent：`<应用名>/<版本> (<系统> <版本>)`。不能退回平台网络栈的默认值
// （例如 Android 的 Dalvik、okhttp/x.y），有的 CDN 会直接拦截这些请求。

///|
/// 平台报告的应用和系统信息，用来拼默认 User-Agent。
pub(all) struct AppInfo {
  /// 显示名
  name : String
  /// 包名或可执行文件名，显示名里没有可用字符时用它
  id : String
  version : String
  os : String
  os_version : String
}

///|
/// 只保留 tchar，空格等字符直接去掉。
fn keep_token(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    if @http_syntax.is_tchar(c) {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// 括号里的注释：可见 ASCII 加空格，去掉括号和反斜杠，合并连续空格。
fn keep_comment(s : String) -> String {
  let buf = StringBuilder()
  let mut space = true
  for c in s {
    if c == ' ' || c == '\t' {
      if !space {
        buf.write_char(' ')
        space = true
      }
    } else if c > ' ' && c <= '~' && c != '(' && c != ')' && c != '\\' {
      buf.write_char(c)
      space = false
    }
  }
  buf.to_string().trim_end(chars=" ").to_owned()
}

///|
/// 默认 User-Agent：`<应用名>/<版本> (<系统> <版本>)`，只含可见 ASCII。显示名
/// 没有可用字符时用 `id`，再没有用 `app`；没有版本时用 `0`。
pub fn AppInfo::user_agent(self : AppInfo) -> String {
  let info = self
  let name = match keep_token(info.name) {
    "" =>
      match keep_token(info.id) {
        "" => "app"
        id => id
      }
    name => name
  }
  let version = match keep_token(info.version) {
    "" => "0"
    version => version
  }
  let system = keep_comment(info.os + " " + info.os_version)
  if system.is_empty() {
    "\{name}/\{version}"
  } else {
    "\{name}/\{version} (\{system})"
  }
}

///|
/// 解码 C 实现给的平台信息：五个字段依次用 NUL 分隔，缺的字段为空。
pub fn AppInfo::decode(bytes : Bytes) -> AppInfo {
  let text = @utf8.decode_lossy(bytes)
  let parts : Array[String] = text
    .split("\u0000")
    .map(s => s.to_owned())
    .collect()
  let part = (i : Int32) => if i < parts.length() { parts[i] } else { "" }
  {
    name: part(0),
    id: part(1),
    version: part(2),
    os: part(3),
    os_version: part(4),
  }
}
