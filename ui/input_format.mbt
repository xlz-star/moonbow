// 输入格式化：每次编辑之后、写进输入框之前改写内容，以及常用的现成格式。
//
// 键入、删除、粘贴、输入法提交、读屏改值、系统自动填充和 `TextInput::set_text` 都经过
// 同一处（`TextInput::formatted`）。输入法组字期间不调用，组字结束时才拿组字之前的内容
// 作为 `before` 格式化一次。

///|
/// 输入框某一刻的内容和选区（UTF-16 偏移，起点不大于终点，为空时就是光标）。
#derive(Eq, Debug)
pub(all) struct InputValue {
  text : String
  selected : (Int32, Int32)
}

///|
/// 输入框的一个格式。几个格式按顺序执行，后一个拿到前一个的结果；`before` 一直是这次
/// 编辑之前的内容。
struct InputFormatter {
  format : (InputValue, InputValue) -> InputValue
}

///|
/// 自定义格式：`format(before, after)` 返回真正写进输入框的内容和选区。`before` 是编辑
/// 之前的，`after` 是照原样编辑的结果；返回 `before` 就是拒绝这次编辑。
///
/// 对已经符合格式的内容再执行一次，结果应当不变。
pub fn InputFormatter::new(
  format : (InputValue, InputValue) -> InputValue,
) -> InputFormatter {
  { format, }
}

///|
/// 单独执行一次。
pub fn InputFormatter::format(
  self : InputFormatter,
  before : InputValue,
  after : InputValue,
) -> InputValue {
  (self.format)(before, after)
}

// ---- 长度和字符 ----

///|
/// 最多 `max` 个用户看到的字符：一个 emoji 组合、一个带声调的字母都只算一个。超出时去掉
/// 这次插入的部分的末尾，原有的内容不动。
pub fn InputFormatter::max_length(max : Int32) -> InputFormatter {
  InputFormatter::new((before, after) => limit_graphemes(before, after, max))
}

///|
/// 只留下 `keep` 返回真的字符。
pub fn InputFormatter::allow(keep : (Char) -> Bool) -> InputFormatter {
  InputFormatter::new((_, after) => {
    after.map_chars(c => if keep(c) { Some(c) } else { None })
  })
}

///|
/// 只留下 0 到 9；全角数字换成半角的。
pub fn InputFormatter::digits() -> InputFormatter {
  InputFormatter::new((_, after) => after.map_chars(ascii_digit))
}

///|
fn ascii_digit(c : Char) -> Char? {
  match c {
    '0'..<='9' => Some(c)
    '０'..<='９' =>
      Some((c.to_int() - '０'.to_int() + '0'.to_int()).unsafe_to_char())
    _ => None
  }
}

///|
/// 逐个字符换成另一个或去掉，选区跟着挪。
fn InputValue::map_chars(self : InputValue, f : (Char) -> Char?) -> InputValue {
  let builder = StringBuilder()
  let mut offset = 0
  let mut written = 0
  let mut start = 0
  let mut end = 0
  for c in self.text {
    let before = offset
    offset += c.utf16_len()
    if f(c) is Some(c) {
      builder.write_char(c)
      written += c.utf16_len()
    }
    if before < self.selected.0 {
      start = written
    }
    if before < self.selected.1 {
      end = written
    }
  }
  { text: builder.to_string(), selected: (start, end), }
}

///|
/// `after` 里这次插入的文字从哪里开始，到光标为止。光标后面的文字当作没有动过。
fn inserted_start(before : String, after : InputValue) -> Int32 {
  let cursor = after.selected.1
  let limit = cursor.min(before.length() - (after.text.length() - cursor))
  let mut start = 0
  while start < limit && before[start] == after.text[start] {
    start += 1
  }
  start
}

///|
fn limit_graphemes(
  before : InputValue,
  after : InputValue,
  max : Int32,
) -> InputValue {
  let bounds = grapheme_boundaries(after.text)
  let excess = bounds.length() - 1 - max
  if excess <= 0 {
    return after
  }
  let cursor = after.selected.1
  let from = inserted_start(before.text, after)
  let mut i = bounds.length() - 1
  while i > 0 && bounds[i] >= cursor {
    i -= 1
  }
  // 插入的部分一共要去掉 `excess` 个字符。去掉以后前后的字符可能合成一个，再数一次
  i -= excess - 1
  while i >= 0 && bounds[i] >= from {
    let end = bounds[i]
    let text = splice(after.text, end, cursor, "")
    if grapheme_boundaries(text).length() - 1 <= max {
      return { text, selected: (end, end), }
    }
    i -= 1
  }
  // 插入的全部去掉还放不下（整体换成更长的内容）：去掉全文的末尾
  let text = splice(after.text, from, cursor, "")
  let bounds = grapheme_boundaries(text)
  let cut = bounds[max.clamp(min=0, max=bounds.length() - 1)]
  let end = from.min(cut)
  { text: splice(text, cut, text.length(), ""), selected: (end, end), }
}

// ---- 分组和金额 ----
//
// 分隔符是显示用的，编辑按有效字符（数字、小数点、负号）算：从编辑后的内容里取出有效
// 字符和选区两端前面各有几个，限制长度，再排成带分隔符的样子，选区放回同样多的有效
// 字符后面。

///|
/// 内容里的有效字符，选区换算成前面有几个有效字符。
priv struct Significant {
  mut chars : Array[Char]
  mut start : Int32
  mut end : Int32
}

///|
fn InputValue::significant(
  self : InputValue,
  keep : (Char) -> Char?,
) -> Significant {
  let chars = []
  let mut offset = 0
  let mut start = 0
  let mut end = 0
  for c in self.text {
    let before = offset
    offset += c.utf16_len()
    if keep(c) is Some(c) {
      chars.push(c)
    }
    if before < self.selected.0 {
      start = chars.length()
    }
    if before < self.selected.1 {
      end = chars.length()
    }
  }
  { chars, start, end, }
}

///|
/// 去掉前 `count` 个有效字符。
fn Significant::drop_front(self : Significant, count : Int32) -> Unit {
  self.chars = self.chars[count:].to_owned()
  self.start = (self.start - count).max(0)
  self.end = (self.end - count).max(0)
}

///|
/// 去掉第 `index` 个有效字符。
fn Significant::remove(self : Significant, index : Int32) -> Unit {
  self.chars.remove(index) |> ignore
  if self.start > index {
    self.start -= 1
  }
  if self.end > index {
    self.end -= 1
  }
}

///|
/// 光标处的删除只删掉了分隔符：退格删的是光标前面的（`Some(true)`），Delete 删的是后面
/// 的（`Some(false)`）。这时要连同相邻的有效字符一起删，否则分隔符又补回来，怎么按都
/// 不动。
fn separator_deleted(
  before : InputValue,
  after : InputValue,
  keep : (Char) -> Char?,
) -> Bool? {
  let (start, end) = before.selected
  let cursor = after.selected.1
  let count = before.text.length() - after.text.length()
  guard start == end && after.selected.0 == cursor && count > 0 else {
    return None
  }
  let backward = cursor == end - count
  guard backward || cursor == end else { return None }
  guard cursor + count <= before.text.length() &&
    splice(before.text, cursor, cursor + count, "") == after.text else {
    return None
  }
  let removed = before.text.clamped_view(start=cursor, end=cursor + count)
  if removed.iter().any(c => keep(c) is Some(_)) {
    None
  } else {
    Some(backward)
  }
}

///|
/// 编辑之后的有效字符。`adjust` 在限制长度之前执行；`fits` 判断放不放得下，放不下时先
/// 去掉这次插入的部分的末尾，再去掉全文的末尾。返回值的第二项是这次编辑有没有插入。
fn significant_edit(
  before : InputValue,
  after : InputValue,
  keep : (Char) -> Char?,
  fits : (Array[Char]) -> Bool,
  adjust? : (Significant) -> Unit,
) -> (Significant, Bool) {
  let now = after.significant(keep)
  match separator_deleted(before, after, keep) {
    Some(true) => if now.end > 0 { now.remove(now.end - 1) }
    Some(false) => if now.end < now.chars.length() { now.remove(now.end) }
    None => ()
  }
  if adjust is Some(adjust) {
    adjust(now)
  }
  let old = before.significant(keep).chars
  let limit = now.end.min(old.length() - (now.chars.length() - now.end))
  let mut from = 0
  while from < limit && old[from] == now.chars[from] {
    from += 1
  }
  while now.end > from && !fits(now.chars) {
    now.remove(now.end - 1)
  }
  let inserted = now.end > from
  while !now.chars.is_empty() && !fits(now.chars) {
    now.remove(now.chars.length() - 1)
  }
  (now, inserted)
}

///|
/// 把有效字符排成带分隔符的内容：`separated(i)` 说第 i 个前面有没有分隔符。光标正好在
/// 分隔符旁边时放在它前面，接着退格删的就是数字。
fn Significant::render(
  self : Significant,
  separator : String,
  separated : (Int32) -> Bool,
) -> InputValue {
  let builder = StringBuilder()
  let mut length = 0
  let mut start = 0
  let mut end = 0
  for i, c in self.chars {
    if separated(i) {
      builder.write_string(separator)
      length += separator.length()
    }
    builder.write_char(c)
    length += c.utf16_len()
    if i + 1 == self.start {
      start = length
    }
    if i + 1 == self.end {
      end = length
    }
  }
  { text: builder.to_string(), selected: (start, end), }
}

///|
/// 数字按 `groups` 给的位数分组，组之间加 `separator`，超过总位数的不收。只留下数字。
///
/// 分隔符跟着数字自动增减；在分隔符旁边退格或 Delete 时删的是相邻的数字。`text()` 带着
/// 分隔符，提交前自己去掉。
pub fn InputFormatter::digit_groups(
  groups : ArrayView[Int32],
  separator~ : String = " ",
) -> InputFormatter {
  group_digits(groups.to_owned(), separator, "")
}

///|
fn group_digits(
  groups : Array[Int32],
  separator : String,
  country_code : String,
) -> InputFormatter {
  let starts = []
  let mut total = 0
  for group in groups {
    if total > 0 {
      starts.push(total)
    }
    total += group
  }
  let prefixes = if country_code.is_empty() {
    []
  } else {
    [country_code.to_array(), "00\{country_code}".to_array()]
  }
  InputFormatter::new((before, after) => {
    let (now, _) = significant_edit(
      before,
      after,
      ascii_digit,
      chars => chars.length() <= total,
      adjust=now => {
        for prefix in prefixes {
          if now.chars.length() > total && now.chars.starts_with(prefix) {
            now.drop_front(prefix.length())
            break
          }
        }
      },
    )
    now.render(separator, i => starts.contains(i))
  })
}

///|
/// 手机号，默认是中国大陆的 3-4-4（`138 1234 5678`）。粘贴或自动填充的号码带国际区号
/// （`+86 138…`、`0086138…`）、位数又超出时去掉区号。
pub fn InputFormatter::phone(
  groups~ : ArrayView[Int32] = [3, 4, 4],
  separator~ : String = " ",
  country_code~ : String = "86",
) -> InputFormatter {
  group_digits(groups.to_owned(), separator, country_code)
}

///|
/// 银行卡号：每 4 位一组，最多 19 位。
pub fn InputFormatter::bank_card(separator~ : String = " ") -> InputFormatter {
  group_digits([4, 4, 4, 4, 3], separator, "")
}

///|
/// 金额：整数部分每三位加 `group`（空字符串表示不分组），小数最多 `decimals` 位，整数最多
/// `max_digits` 位，超出的不收。`decimal` 是小数点；全角数字、全角小数点和句号换成半角。
///
/// 只有一个小数点：在已有的小数点前面再按一次，光标越过它。开头多余的 0 在接着输入时
/// 去掉，先输入小数点时补上 0。`negative` 为真时开头可以有负号。
pub fn InputFormatter::money(
  decimals~ : Int32 = 2,
  max_digits~ : Int32 = 12,
  negative~ : Bool = false,
  decimal~ : Char = '.',
  group~ : String = ",",
) -> InputFormatter {
  let keep = (c : Char) => {
    match c {
      _ if c == decimal => if decimals > 0 { Some('.') } else { None }
      '．' | '。' => if decimals > 0 { Some('.') } else { None }
      '-' | '－' => if negative { Some('-') } else { None }
      _ => ascii_digit(c)
    }
  }
  let fits = (chars : Array[Char]) => {
    let (first, point) = money_parts(chars)
    point - first <= max_digits &&
    chars.length() - point - 1 <= decimals &&
    !chars[(point + 1).min(chars.length()):].contains('.')
  }
  InputFormatter::new((before, after) => {
    let (now, inserted) = significant_edit(before, after, keep, fits, adjust=now => {
      // 负号只能在开头
      for i = now.chars.length() - 1; i > 0; i = i - 1 {
        if now.chars[i] == '-' {
          now.remove(i)
        }
      }
      // 在小数点前面又输入了一个小数点：去掉多的，光标越过原来的
      if now.end > 0 &&
        now.end < now.chars.length() &&
        now.start == now.end &&
        now.chars[now.end - 1] == '.' &&
        now.chars[now.end] == '.' {
        now.chars.remove(now.end) |> ignore
      }
    })
    let (first, point) = money_parts(now.chars)
    let mut point = point
    // 删除时不动开头的 0：`1,005` 删掉 1 再输入 2 还是 `2,005`
    if inserted {
      while point - first > 1 && now.chars[first] == '0' {
        now.remove(first)
        point -= 1
      }
      if point == first && point < now.chars.length() {
        now.chars.insert(first, '0')
        now.start += 1
        now.end += 1
        point += 1
      }
    }
    let value = now.render(group, i => {
      !group.is_empty() && i > first && i < point && (point - i) % 3 == 0
    })
    if decimal == '.' {
      value
    } else {
      // 分隔符可能就是点，所以只换小数点那一个
      let index = value.text.length() - (now.chars.length() - point)
      if point < now.chars.length() {
        {
          ..value,
          text: splice(value.text, index, index + 1, decimal.to_string()),
        }
      } else {
        value
      }
    }
  })
}

///|
/// 金额的有效字符里，整数部分的起点和终点（小数点的下标，没有时是长度）。
fn money_parts(chars : Array[Char]) -> (Int32, Int32) {
  let first = if chars.length() > 0 && chars[0] == '-' { 1 } else { 0 }
  let mut point = first
  while point < chars.length() && chars[point] != '.' {
    point += 1
  }
  (first, point)
}
