// 日期时间格式化：CLDR 日期模式和 ICU 骨架。
//
// 三种用法，从简单到灵活：
//
// - 样式：`format_date(locale, dt, style=Long)`（全称、长、中、短四种），
//   `format_time`、`format_date_time`。
// - 骨架：`format_skeleton(locale, dt, "yMMMd")` 只说要哪些字段（年、缩写月、日），
//   写法由语言决定：英语 `Mar 5, 2024`，中文 `2024年3月5日`，德语 `5. März 2024`。
//   `j` 表示"这个语言习惯的小时制"（`jm` 在美国是 `h:mm a`，在德国是 `HH:mm`）。
// - 模式：`format_pattern(locale, dt, "yyyy-MM-dd HH:mm")` 直接写 CLDR 模式。
//
// 支持的模式字段：G（纪元）y（年）M L（月）d（日）D（一年的第几天）E c e（星期）
// a（上午下午）B（弹性时段）h H K k（时）m（分）s（秒）S（小数秒）和时区偏移 z Z O v V x X。
// 时区只有偏移量（`DateTime::offset_minutes`），没有时区数据库，所以 `z`、`v` 显示成
// `GMT+8` 这样的偏移。不支持季度和一年的第几周。

///|
/// 日期时间的某个字段超出范围。
pub(all) suberror DateError {
  Invalid(String)
}

///|
pub impl Show for DateError with fn output(self, logger) {
  match self {
    Invalid(message) =>
      logger.write_string("日期时间不合法：\{message}")
  }
}

///|
/// 日期时间模式或骨架里有不支持的字段，或者引号没有闭合。
pub(all) suberror DateFormatError {
  UnsupportedField(Char, String)
  Malformed(String)
}

///|
pub impl Show for DateFormatError with fn output(self, logger) {
  match self {
    UnsupportedField(c, pattern) =>
      logger.write_string("不支持的日期字段 `\{c}`（\"\{pattern}\"）")
    Malformed(pattern) =>
      logger.write_string("日期模式写错了：\"\{pattern}\"")
  }
}

///|
/// 公历的日期和时间，带相对 UTC 的偏移。字段都是日历上写的本地值。
#derive(Eq, Compare, Debug)
pub(all) struct DateTime {
  /// 公历年，0 是公元前 1 年
  year : Int32
  /// 1 到 12
  month : Int32
  /// 1 到 31
  day : Int32
  /// 0 到 23
  hour : Int32
  /// 0 到 59
  minute : Int32
  /// 0 到 59
  second : Int32
  /// 0 到 999
  millisecond : Int32
  /// 相对 UTC 的偏移（分钟），东八区是 480，西五区是 -300
  offset_minutes : Int32
}

///|
fn is_leap_year(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
/// 某年某月有几天。
pub fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    2 => if is_leap_year(year) { 29 } else { 28 }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
/// 创建日期时间，字段超出范围时抛 `DateError`。
pub fn DateTime::new(
  year : Int32,
  month~ : Int32 = 1,
  day~ : Int32 = 1,
  hour~ : Int32 = 0,
  minute~ : Int32 = 0,
  second~ : Int32 = 0,
  millisecond~ : Int32 = 0,
  offset_minutes~ : Int32 = 0,
) -> DateTime raise DateError {
  if month < 1 || month > 12 {
    raise Invalid("月份 \{month}")
  }
  if day < 1 || day > days_in_month(year, month) {
    raise Invalid("\{year} 年 \{month} 月没有 \{day} 日")
  }
  if hour < 0 || hour > 23 {
    raise Invalid("小时 \{hour}")
  }
  if minute < 0 || minute > 59 {
    raise Invalid("分钟 \{minute}")
  }
  if second < 0 || second > 59 {
    raise Invalid("秒 \{second}")
  }
  if millisecond < 0 || millisecond > 999 {
    raise Invalid("毫秒 \{millisecond}")
  }
  { year, month, day, hour, minute, second, millisecond, offset_minutes, }
}

///|
fn floor_div(a : Int64, b : Int64) -> Int64 {
  let q = a / b
  if a % b != 0L && (a < 0L) != (b < 0L) {
    q - 1L
  } else {
    q
  }
}

///|
/// 1970-01-01 起的天数 -> (年, 月, 日)（Howard Hinnant 的民用历算法）。
fn civil_from_days(days : Int64) -> (Int32, Int32, Int32) {
  let z = days + 719468L
  let era = floor_div(z, 146097L)
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  let year = if m <= 2L { y + 1L } else { y }
  (year.to_int(), m.to_int(), d.to_int())
}

///|
/// (年, 月, 日) -> 1970-01-01 起的天数。
fn days_from_civil(year : Int32, month : Int32, day : Int32) -> Int64 {
  let y = if month <= 2 { year.to_int64() - 1L } else { year.to_int64() }
  let era = floor_div(y, 400L)
  let yoe = y - era * 400L
  let mp = if month > 2 { month - 3 } else { month + 9 }
  let doy = (153L * mp.to_int64() + 2L) / 5L + day.to_int64() - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  era * 146097L + doe - 719468L
}

///|
/// 由 Unix 毫秒时间戳（UTC）得到 `offset_minutes` 偏移下的本地日期时间。
pub fn DateTime::from_unix_millis(
  millis : Int64,
  offset_minutes~ : Int32 = 0,
) -> DateTime {
  let shifted = millis + offset_minutes.to_int64() * 60000L
  let days = floor_div(shifted, 86400000L)
  let rest = (shifted - days * 86400000L).to_int()
  let (year, month, day) = civil_from_days(days)
  {
    year,
    month,
    day,
    hour: rest / 3600000,
    minute: rest / 60000 % 60,
    second: rest / 1000 % 60,
    millisecond: rest % 1000,
    offset_minutes,
  }
}

///|
/// Unix 毫秒时间戳（UTC）。
pub fn DateTime::to_unix_millis(self : DateTime) -> Int64 {
  let days = days_from_civil(self.year, self.month, self.day)
  let shifted = days * 86400000L +
    (self.hour * 3600000 +
    self.minute * 60000 +
    self.second * 1000 +
    self.millisecond).to_int64()
  shifted - self.offset_minutes.to_int64() * 60000L
}

///|
/// 星期几，0 是周日。
pub fn DateTime::weekday(self : DateTime) -> Int32 {
  let days = days_from_civil(self.year, self.month, self.day)
  // 1970-01-01 是周四
  ((days + 4L) % 7L + 7L).to_int() % 7
}

///|
/// 一年的第几天，从 1 开始。
pub fn DateTime::day_of_year(self : DateTime) -> Int32 {
  (days_from_civil(self.year, self.month, self.day) -
  days_from_civil(self.year, 1, 1) +
  1L).to_int()
}

// ---- 日期、时间样式 ----

///|
/// 日期、时间的样式，从详细到简短。英语日期依次是 `Tuesday, March 5, 2024`、
/// `March 5, 2024`、`Mar 5, 2024`、`3/5/24`。
#derive(Eq, Debug)
pub(all) enum DateStyle {
  Full
  Long
  Medium
  Short
}

///|
fn DateStyle::index(self : DateStyle) -> Int32 {
  match self {
    Full => 0
    Long => 1
    Medium => 2
    Short => 3
  }
}

// ---- 模式解析 ----

///|
priv enum PatternPiece {
  Text(String)
  Field(Char, Int32)
}

///|
let pattern_cache_dates : Map[String, Array[PatternPiece]] = Map([])

///|
let supported_fields : String = "GyMLdDEceaBhHKkmsSzZOvVxX"

///|
fn parse_date_pattern(
  pattern : String,
) -> Array[PatternPiece] raise DateFormatError {
  match pattern_cache_dates.get(pattern) {
    Some(pieces) => return pieces
    None => ()
  }
  let pieces : Array[PatternPiece] = []
  let chars = pattern.to_array()
  let text = StringBuilder()
  let mut pending = false
  let flush = () => {
    if pending {
      pieces.push(Text(text.to_string()))
      text.reset()
      pending = false
    }
  }
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '\'' {
      if i + 1 < chars.length() && chars[i + 1] == '\'' {
        text.write_char('\'')
        pending = true
        i += 2
      } else {
        i += 1
        let mut closed = false
        while i < chars.length() {
          if chars[i] == '\'' {
            if i + 1 < chars.length() && chars[i + 1] == '\'' {
              text.write_char('\'')
              i += 2
              continue
            }
            closed = true
            i += 1
            break
          }
          text.write_char(chars[i])
          i += 1
        }
        if !closed {
          raise Malformed(pattern)
        }
        pending = true
      }
    } else if is_ascii_alpha(c) {
      if !supported_fields.contains_char(c) {
        raise UnsupportedField(c, pattern)
      }
      flush()
      let mut count = 0
      while i < chars.length() && chars[i] == c {
        count += 1
        i += 1
      }
      pieces.push(Field(c, count))
    } else {
      text.write_char(c)
      pending = true
      i += 1
    }
  }
  flush()
  pattern_cache_dates[pattern] = pieces
  pieces
}

// ---- 字段格式化 ----

///|
priv struct FormatContext {
  dates : DateData
  symbols : NumberSymbols
  digit_chars : Array[Char]
  dt : DateTime
}

///|
fn FormatContext::number(
  self : FormatContext,
  value : Int32,
  min_digits : Int32,
) -> String {
  let sb = StringBuilder()
  let text = value.abs().to_string()
  for _ in 0..<(min_digits - text.length()) {
    sb.write_char(self.digit_chars[0])
  }
  for c in text {
    sb.write_char(self.digit_chars[c.to_int() - 48])
  }
  if value < 0 {
    "-" + sb.to_string()
  } else {
    sb.to_string()
  }
}

///|
fn name_at(names : Array[String], index : Int32) -> String {
  if index >= 0 && index < names.length() {
    names[index]
  } else {
    ""
  }
}

///|
/// 偏移的 GMT 写法：`GMT+8`、`GMT+08:00`，零偏移是 `GMT`。符号和方向标记取自语言数据。
fn FormatContext::gmt_offset(self : FormatContext, long : Bool) -> String {
  let offset = self.dt.offset_minutes
  if offset == 0 {
    return self.dates.gmt_zero
  }
  let total = offset.abs()
  let hours = total / 60
  let minutes = total % 60
  let body = if long {
    self.number(hours, 2) + ":" + self.number(minutes, 2)
  } else if minutes == 0 {
    self.number(hours, 1)
  } else {
    self.number(hours, 1) + ":" + self.number(minutes, 2)
  }
  let index = (if long { 2 } else { 0 }) + (if offset < 0 { 1 } else { 0 })
  name_at(self.dates.gmt_formats, index).replace(old="{0}", new=body)
}

///|
/// ISO 8601 风格的偏移：`+0800`、`+08:00`、`+08`；`z_for_zero` 时零偏移写 `Z`。
fn FormatContext::iso_offset(
  self : FormatContext,
  colon : Bool,
  with_minutes : Bool,
  z_for_zero : Bool,
) -> String {
  let offset = self.dt.offset_minutes
  if offset == 0 && z_for_zero {
    return "Z"
  }
  let sign = if offset < 0 { "-" } else { "+" }
  let total = offset.abs()
  let hours = self.number(total / 60, 2)
  let minutes = self.number(total % 60, 2)
  // 单字母的 x/X：分钟为零时省略
  if !with_minutes && total % 60 == 0 {
    return sign + hours
  }
  sign + hours + (if colon { ":" } else { "" }) + minutes
}

///|
fn FormatContext::field(
  self : FormatContext,
  letter : Char,
  count : Int32,
) -> String raise DateFormatError {
  let dt = self.dt
  let dates = self.dates
  match letter {
    'G' => {
      let names = if count == 4 {
        dates.eras_wide
      } else if count == 5 {
        dates.eras_narrow
      } else {
        dates.eras_abbr
      }
      name_at(names, if dt.year > 0 { 1 } else { 0 })
    }
    'y' => {
      let year = if dt.year > 0 { dt.year } else { 1 - dt.year }
      if count == 2 {
        self.number(year % 100, 2)
      } else {
        self.number(year, count)
      }
    }
    'M' | 'L' =>
      if count <= 2 {
        self.number(dt.month, count)
      } else {
        let standalone = letter == 'L'
        let names = match count {
          3 => if standalone { dates.months_abbr_sa } else { dates.months_abbr }
          4 => if standalone { dates.months_wide_sa } else { dates.months_wide }
          _ =>
            if standalone {
              dates.months_narrow_sa
            } else {
              dates.months_narrow
            }
        }
        name_at(names, dt.month - 1)
      }
    'd' => self.number(dt.day, count)
    'D' => self.number(dt.day_of_year(), count)
    'E' | 'c' | 'e' =>
      if letter != 'E' && count <= 2 {
        // 本地化的星期序号：从一周的第一天起算为 1
        let ordinal_in_week = (dt.weekday() - dates.first_day + 7) % 7 + 1
        self.number(ordinal_in_week, count)
      } else {
        // `E` 是日期里的写法，`c`、`e` 是单独出现的写法
        let standalone = letter != 'E'
        let names = match count {
          4 =>
            if standalone {
              dates.weekdays_wide_sa
            } else {
              dates.weekdays_wide
            }
          5 =>
            if standalone {
              dates.weekdays_narrow_sa
            } else {
              dates.weekdays_narrow
            }
          _ =>
            if standalone {
              dates.weekdays_abbr_sa
            } else {
              dates.weekdays_abbr
            }
        }
        name_at(names, dt.weekday())
      }
    'a' => name_at(dates.am_pm, if dt.hour < 12 { 0 } else { 1 })
    'B' => {
      let flexible = name_at(dates.day_periods, dt.hour)
      if flexible.is_empty() {
        name_at(dates.am_pm, if dt.hour < 12 { 0 } else { 1 })
      } else {
        flexible
      }
    }
    'h' => self.number(if dt.hour % 12 == 0 { 12 } else { dt.hour % 12 }, count)
    'H' => self.number(dt.hour, count)
    'K' => self.number(dt.hour % 12, count)
    'k' => self.number(if dt.hour == 0 { 24 } else { dt.hour }, count)
    'm' => self.number(dt.minute, count)
    's' => self.number(dt.second, count)
    'S' => {
      // 小数秒：取毫秒的前 `count` 位，不够补零
      let sb = StringBuilder()
      let ms = self.number(dt.millisecond, 3)
      let digits = ms.to_array()
      for i in 0..<count {
        sb.write_char(
          if i < digits.length() {
            digits[i]
          } else {
            self.digit_chars[0]
          },
        )
      }
      sb.to_string()
    }
    'z' | 'v' => self.gmt_offset(count == 4)
    'V' => self.gmt_offset(true)
    'O' => self.gmt_offset(count == 4)
    'Z' =>
      if count <= 3 {
        self.iso_offset(false, true, false)
      } else if count == 4 {
        self.gmt_offset(true)
      } else {
        self.iso_offset(true, true, true)
      }
    'x' => self.iso_offset(count == 3 || count == 5, count != 1, false)
    'X' => self.iso_offset(count == 3 || count == 5, count != 1, true)
    _ => raise UnsupportedField(letter, "")
  }
}

///|
fn format_with_pattern(
  locale : Locale,
  dt : DateTime,
  pattern : String,
  pack : DataPack,
) -> String raise DateFormatError {
  let pieces = parse_date_pattern(pattern)
  let data = pack.locale_data(locale)
  let symbols = symbols_for(locale, data.numbers)
  let context : FormatContext = {
    dates: data.dates,
    symbols,
    digit_chars: symbols.digits.to_array(),
    dt,
  }
  let sb = StringBuilder()
  for piece in pieces {
    match piece {
      Text(text) => sb.write_string(text)
      Field(letter, count) => sb.write_string(context.field(letter, count))
    }
  }
  sb.to_string()
}

///|
/// 按 CLDR 模式格式化，模式里的字段见本文件开头。模式有不支持的字段或引号没闭合时抛
/// `DateFormatError`。
pub fn format_pattern(
  locale : Locale,
  dt : DateTime,
  pattern : String,
  data? : DataPack,
) -> String raise DateFormatError {
  format_with_pattern(locale, dt, pattern, pack_of(data))
}

// ---- 骨架 ----

///|
/// 骨架字段的规范顺序：骨架里字母不分先后，按这个顺序排。
let skeleton_order : String = "GyYuUQqMLwWEecdDFgabBhHKkjJmsSAzZOvVXx"

///|
fn skeleton_rank(c : Char) -> Int32 {
  skeleton_order.find(c.to_string()).unwrap_or(99)
}

///|
priv struct SkeletonField {
  letter : Char
  count : Int32
}

///|
fn parse_skeleton(
  skeleton : String,
) -> Array[SkeletonField] raise DateFormatError {
  let fields : Array[SkeletonField] = []
  let chars = skeleton.to_array()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if !is_ascii_alpha(c) || !(supported_fields.contains_char(c) || c == 'j') {
      raise UnsupportedField(c, skeleton)
    }
    let mut count = 0
    while i < chars.length() && chars[i] == c {
      count += 1
      i += 1
    }
    fields.push({ letter: c, count, })
  }
  fields.sort_by(fn(a, b) {
    skeleton_rank(a.letter).compare(skeleton_rank(b.letter))
  })
  fields
}

///|
fn skeleton_text(fields : Array[SkeletonField]) -> String {
  let sb = StringBuilder()
  for f in fields {
    for _ in 0..<f.count {
      sb.write_char(f.letter)
    }
  }
  sb.to_string()
}

///|
/// 日期字段（骨架的前半）。
fn is_date_field(c : Char) -> Bool {
  "GyMLdDEce".contains_char(c)
}

///|
/// 时区字段：附加在时间模式后面。
fn is_zone_field(c : Char) -> Bool {
  "zZOvVxX".contains_char(c)
}

///|
/// 两个字母算同一个字段（`L` 和 `M`、`c`/`e` 和 `E`）。
fn field_class(c : Char) -> Char {
  match c {
    'L' => 'M'
    'c' | 'e' => 'E'
    other => other
  }
}

///|
/// 字段的"类型"：数字、窄、缩写、全称是不同的类型，距离按类型算（ICU 的
/// `DateTimeMatcher::getDistance`）：数字的宽度差一位算 1，缩写和全称差 1，文字和数字差得很远。
fn field_type(letter : Char, count : Int32) -> Int32 {
  let text = if count == 4 {
    -0x103
  } else if count == 5 {
    -0x101
  } else {
    -0x102
  }
  match letter {
    'M' | 'L' | 'c' | 'e' =>
      if count <= 2 {
        0x100 + count
      } else if count == 3 {
        -0x102
      } else {
        text
      }
    'E' | 'G' | 'a' | 'B' => text
    _ => 0x100 + count
  }
}

///|
/// 在数据的骨架表里找最接近 `fields` 的模式：字段集合相同，类型距离最小（相同时靠前
/// 的字段更接近的优先），找到后按 ICU 的规则把模式里各字段的宽度调成要求的宽度。没有字段
/// 集合相同的，就把各字段单独的写法按顺序用空格连起来。
fn lookup_skeleton_pattern(
  dates : DateData,
  fields : Array[SkeletonField],
) -> String {
  if fields.is_empty() {
    return ""
  }
  let key = skeleton_text(fields)
  if dates.skeletons.get(key) is Some(pattern) {
    return pattern
  }
  let wanted = fields.map(f => field_class(f.letter))
  let mut best : String? = None
  let mut best_key = ""
  let mut best_fields : Array[SkeletonField] = []
  let mut best_diffs : Array[Int32] = []
  let mut best_distance = 0x7fffffff
  for candidate, _ in dates.skeletons {
    let candidate_fields = parse_skeleton(candidate) catch { _ => continue }
    let classes = candidate_fields.map(f => field_class(f.letter))
    if classes != wanted {
      continue
    }
    let diffs : Array[Int32] = []
    let mut distance = 0
    for i in 0..<fields.length() {
      let diff = (field_type(fields[i].letter, fields[i].count) -
      field_type(candidate_fields[i].letter, candidate_fields[i].count)).abs()
      diffs.push(diff)
      distance += diff
    }
    // 距离相同时：前面的字段（年、月……）更接近的优先；还一样就取字典序小的，结果不依赖
    // 映射的遍历顺序
    let better = if distance != best_distance {
      distance < best_distance
    } else if diffs != best_diffs {
      diffs < best_diffs
    } else {
      candidate < best_key
    }
    if better {
      best_distance = distance
      best_key = candidate
      best_fields = candidate_fields
      best_diffs = diffs
      best = Some(dates.skeletons[candidate])
    }
  }
  match best {
    Some(pattern) => adjust_widths(pattern, fields, best_fields)
    None => {
      // 没有现成的：各字段单独的写法按规范顺序用空格连起来
      let parts : Array[String] = []
      for f in fields {
        let single = [f]
        if dates.skeletons.get(skeleton_text(single)) is Some(pattern) {
          parts.push(pattern)
        } else {
          parts.push(String::make(f.count, f.letter))
        }
      }
      parts.join(" ")
    }
  }
}

///|
/// 字段写成数字还是文字：`M` 两位以内是数字，`E` 总是文字，其余的字母总是数字。
fn is_numeric_field(letter : Char, count : Int32) -> Bool {
  match letter {
    'M' | 'L' | 'c' | 'e' => count <= 2
    'E' | 'G' | 'a' | 'B' => false
    _ => true
  }
}

///|
/// 把现成的模式（匹配到骨架 `matched`）调成骨架 `requested` 要的宽度，规则同 ICU 的
/// `adjustFieldTypes`（小时字段也按要求调，和 ECMA-402 一样）：要求的宽度和匹配到的骨架
/// 一样，或者模式里的字段和匹配到的骨架字段一个是数字一个是文字时，保持模式自己的写法；
/// 其余按要求的宽度。
fn adjust_widths(
  pattern : String,
  requested : Array[SkeletonField],
  matched : Array[SkeletonField],
) -> String {
  let pieces = parse_date_pattern(pattern) catch { _ => return pattern }
  let sb = StringBuilder()
  for piece in pieces {
    match piece {
      // 文字里的 ASCII 字母和单引号要重新加引号
      Text(text) => sb.write_string(quote_pattern_text(text))
      Field(letter, count) => {
        let class = field_class(letter)
        let wanted = requested.search_by(f => field_class(f.letter) == class)
        let found = matched.search_by(f => field_class(f.letter) == class)
        let width = match (wanted, found) {
          (Some(w), Some(m)) =>
            if requested[w].count == matched[m].count ||
              is_numeric_field(letter, count) !=
              is_numeric_field(matched[m].letter, matched[m].count) {
              count
            } else {
              requested[w].count
            }
          _ => count
        }
        sb.write_string(String::make(width, letter))
      }
    }
  }
  sb.to_string()
}

///|
fn quote_pattern_text(text : String) -> String {
  let sb = StringBuilder()
  let mut in_letters = false
  for c in text {
    let needs = is_ascii_alpha(c)
    if needs && !in_letters {
      sb.write_char('\'')
      in_letters = true
    } else if !needs && in_letters {
      sb.write_char('\'')
      in_letters = false
    }
    if c == '\'' {
      sb.write_string("''")
    } else {
      sb.write_char(c)
    }
  }
  if in_letters {
    sb.write_char('\'')
  }
  sb.to_string()
}

///|
/// 骨架 -> 模式。时间部分的 `j` 按语言的小时制换成 `h` 或 `H`。
fn resolve_skeleton(
  locale : Locale,
  dates : DateData,
  skeleton : String,
) -> String raise DateFormatError {
  let fields = parse_skeleton(skeleton)
  let cycle = locale.keyword("hc").unwrap_or(dates.hour_cycle)
  let twelve = cycle == "h12" || cycle == "h11"
  let date_fields : Array[SkeletonField] = []
  let time_fields : Array[SkeletonField] = []
  let zone_fields : Array[SkeletonField] = []
  for f in fields {
    if is_date_field(f.letter) {
      date_fields.push(f)
    } else if is_zone_field(f.letter) {
      zone_fields.push(f)
    } else if f.letter == 'j' {
      time_fields.push({
        letter: if twelve {
          'h'
        } else {
          'H'
        },
        count: f.count,
      })
    } else if f.letter != 'a' && f.letter != 'B' {
      // 骨架里的 a、B 由小时制决定，不单独要
      time_fields.push(f)
    }
  }
  // 小时字段统一用表里有的 `h` / `H` 查，再把字母换回来（K、k）
  let hour_letter = time_fields.search_by(f => "hHKk".contains_char(f.letter))
  let lookup_fields = time_fields.map(f => {
    if "Kk".contains_char(f.letter) {
      { letter: if f.letter == 'K' { 'h' } else { 'H' }, count: f.count, }
    } else {
      f
    }
  })
  let date_pattern = lookup_skeleton_pattern(dates, date_fields)
  let mut time_pattern = lookup_skeleton_pattern(dates, lookup_fields)
  if hour_letter is Some(index) && "Kk".contains_char(time_fields[index].letter) {
    let from = if time_fields[index].letter == 'K' { "h" } else { "H" }
    time_pattern = time_pattern.replace_all(
      old=from,
      new=time_fields[index].letter.to_string(),
    )
  }
  if !zone_fields.is_empty() {
    let zone = zone_fields.map(f => String::make(f.count, f.letter)).join(" ")
    time_pattern = if time_pattern.is_empty() {
      zone
    } else {
      time_pattern + " " + zone
    }
  }
  if date_pattern.is_empty() {
    return time_pattern
  }
  if time_pattern.is_empty() {
    return date_pattern
  }
  // 日期和时间用哪种连接，看月份写得多详细
  let month = date_fields.search_by(f => field_class(f.letter) == 'M')
  let has_weekday = date_fields.any(f => field_class(f.letter) == 'E')
  let month_count = match month {
    Some(index) => date_fields[index].count
    None => 0
  }
  let glue_index = if month_count >= 4 && has_weekday {
    0
  } else if month_count >= 4 {
    1
  } else if month_count == 3 {
    2
  } else {
    3
  }
  let glue = name_at(dates.datetime_formats, glue_index)
  glue.replace(old="{1}", new=date_pattern).replace(old="{0}", new=time_pattern)
}

///|
/// 按 ICU 骨架格式化：骨架只说要哪些字段，写法由语言决定（见本文件开头）。
/// 常用骨架：`yMd`、`yMMMd`、`yMMMMd`、`yMMMEd`、`yMMMMEEEEd`、`yM`、`yMMM`、`yMMMM`、
/// `y`、`Md`、`MMMd`、`MMMMd`、`MMMEd`、`E`、`d`、`jm`、`jms`、`Hm`、`hm`，
/// 日期和时间的组合如 `yMMMdjm`。骨架有不支持的字段时抛 `DateFormatError`。
pub fn format_skeleton(
  locale : Locale,
  dt : DateTime,
  skeleton : String,
  data? : DataPack,
) -> String raise DateFormatError {
  let pack = pack_of(data)
  let dates = pack.locale_data(locale).dates
  let pattern = resolve_skeleton(locale, dates, skeleton)
  format_with_pattern(locale, dt, pattern, pack)
}

// ---- 样式 ----

///|
/// 按样式格式化日期部分，默认 `Medium`。
pub fn format_date(
  locale : Locale,
  dt : DateTime,
  style~ : DateStyle = Medium,
  data? : DataPack,
) -> String {
  let pack = pack_of(data)
  let pattern = name_at(
    pack.locale_data(locale).dates.date_formats,
    style.index(),
  )
  format_with_pattern(locale, dt, pattern, pack) catch {
    err => abort("语言数据里的日期模式有误：\{err}")
  }
}

///|
/// 按样式格式化时间部分，默认 `Short`。`Full` 和 `Long` 带时区偏移。
pub fn format_time(
  locale : Locale,
  dt : DateTime,
  style~ : DateStyle = Short,
  data? : DataPack,
) -> String {
  let pack = pack_of(data)
  let pattern = name_at(
    pack.locale_data(locale).dates.time_formats,
    style.index(),
  )
  format_with_pattern(locale, dt, pattern, pack) catch {
    err => abort("语言数据里的时间模式有误：\{err}")
  }
}

///|
/// 日期加时间，连接词由语言和日期样式决定（英语的 `Full`、`Long` 是 `at`）。
pub fn format_date_time(
  locale : Locale,
  dt : DateTime,
  date_style~ : DateStyle = Medium,
  time_style~ : DateStyle = Short,
  data? : DataPack,
) -> String {
  let pack = pack_of(data)
  let dates = pack.locale_data(locale).dates
  let glue = name_at(dates.datetime_formats, date_style.index())
  let pattern = glue
    .replace(old="{1}", new=name_at(dates.date_formats, date_style.index()))
    .replace(old="{0}", new=name_at(dates.time_formats, time_style.index()))
  format_with_pattern(locale, dt, pattern, pack) catch {
    err => abort("语言数据里的日期时间模式有误：\{err}")
  }
}
