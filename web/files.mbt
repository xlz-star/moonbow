// 拖进页面的文件。浏览器拿不到文件路径，`Window::dispatch_file_drop` 的 `Submit` 里每个
// “路径”是 `URL.createObjectURL` 给的 `blob:` 地址，后面用 `#` 接上百分号编码的文件名。

///|
/// 放下的“路径”里的文件名（`blob:...#<百分号编码的名字>`）。没有 `#` 时原样返回。
pub fn dropped_file_name(path : String) -> String {
  guard path.find("#") is Some(i) else { return path }
  percent_decode(path[i + 1:].to_owned())
}

///|
/// 百分号解码，`%XX` 按 UTF-8 还原；不合法的 `%` 原样保留。
fn percent_decode(text : String) -> String {
  let bytes : Array[Byte] = []
  let chars = text.to_array()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '%' &&
      i + 2 < chars.length() &&
      hex(chars[i + 1]) >= 0 &&
      hex(chars[i + 2]) >= 0 {
      bytes.push((hex(chars[i + 1]) * 16 + hex(chars[i + 2])).to_byte())
      i += 3
    } else {
      for b in @utf8.encode(c.to_string()) {
        bytes.push(b)
      }
      i += 1
    }
  }
  @utf8.decode_lossy(Bytes::from_array(bytes))
}

///|
fn hex(c : Char) -> Int32 {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else if c >= 'A' && c <= 'F' {
    c.to_int() - 'A'.to_int() + 10
  } else {
    -1
  }
}
