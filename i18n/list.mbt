// 列表格式化：`A、B和C`、`A, B, and C`、`A, B or C`。

///|
/// 列表的连接方式。
#derive(Eq, Debug)
pub(all) enum ListType {
  /// 并列：`A, B, and C`
  And
  /// 选择：`A, B, or C`
  Or
  /// 带单位的值：`5 ft, 2 in`
  Unit
}

///|
/// 列表的详细程度：`A, B, and C`、`A, B, & C`、`A, B, C`。
#derive(Eq, Debug)
pub(all) enum ListStyle {
  Long
  Short
  Narrow
}

///|
/// 西班牙语的并列 `y` 在 `i`、`hi` 开头（`hie`、`hia` 除外）的词前变 `e`，选择 `o`
/// 在 `o`、`ho`、`8`、`11` 开头的词前变 `u`。
fn spanish_conjunction(item : String, pattern : String) -> String {
  let lower = item.to_lower()
  let alt = if pattern.contains(" y ") {
    lower.has_prefix("i") ||
    (
      lower.has_prefix("hi") &&
      !(lower.has_prefix("hia") || lower.has_prefix("hie"))
    )
  } else if pattern.contains(" o ") {
    lower.has_prefix("o") ||
    lower.has_prefix("ho") ||
    lower.has_prefix("8") ||
    (
      lower.has_prefix("11") &&
      (lower.length() == 2 || lower[2:].get_char(0) is Some(' '))
    )
  } else {
    false
  }
  if !alt {
    return pattern
  }
  if pattern.contains(" y ") {
    pattern.replace(old=" y ", new=" e ")
  } else {
    pattern.replace(old=" o ", new=" u ")
  }
}

///|
/// 希伯来语的 `ו`（和）后面跟的不是希伯来字母（拉丁字母、数字）时要加连字符。
fn hebrew_conjunction(item : String, pattern : String) -> String {
  let first = item.get_char(0)
  let hebrew = match first {
    Some(c) => c.to_int() >= 0x0590 && c.to_int() <= 0x05FF
    None => true
  }
  if hebrew {
    pattern.replace(old="ו-", new="ו")
  } else {
    pattern
  }
}

///|
fn adjust_pattern(language : String, item : String, pattern : String) -> String {
  match language {
    "es" => spanish_conjunction(item, pattern)
    "he" => hebrew_conjunction(item, pattern)
    _ => pattern
  }
}

///|
/// 把几项连成一句：`format_list(en, ["A", "B", "C"])` 是 `A, B, and C`。空列表是空串，
/// 一项原样返回，两项用"两项"的写法。
pub fn format_list(
  locale : Locale,
  items : Array[String],
  kind~ : ListType = And,
  style~ : ListStyle = Long,
  data? : DataPack,
) -> String {
  match items.length() {
    0 => return ""
    1 => return items[0]
    _ => ()
  }
  let pack = pack_of(data)
  let ldata = pack.locale_data(locale)
  let key = (match kind {
      And => "and"
      Or => "or"
      Unit => "unit"
    }) +
    "-" +
    (match style {
      Long => "long"
      Short => "short"
      Narrow => "narrow"
    })
  // 模式：[两项, 开头, 中间, 结尾]
  let patterns = match ldata.lists.get(key) {
    Some(found) if found.length() == 4 => found
    _ => abort("语言数据缺少列表格式 \{key}")
  }
  let language = locale.language()
  let fill = (pattern : String, left : String, right : String) => {
    adjust_pattern(language, right, pattern)
    .replace(old="{0}", new=left)
    .replace(old="{1}", new=right)
  }
  if items.length() == 2 {
    return fill(patterns[0], items[0], items[1])
  }
  // 从后往前拼：先拼结尾，再依次加中间、开头
  let last = items.length() - 1
  let mut text = fill(patterns[3], items[last - 1], items[last])
  let mut i = last - 2
  while i >= 0 {
    let pattern = if i == 0 { patterns[1] } else { patterns[2] }
    text = fill(pattern, items[i], text)
    i -= 1
  }
  text
}
