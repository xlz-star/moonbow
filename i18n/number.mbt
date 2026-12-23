// 数字格式化：分组、小数、百分比、货币，按语言区域的符号和模式。
//
// 模式语法是 CLDR 的子集：`#,##0.###`（`0` 必须有的位、`#` 可有可无的位、`,` 分组、
// `.` 小数点）、`%`（先乘 100）、`¤`（货币符号，`¤¤` 是货币代码）、`-`、`+`、
// `'...'`（引号里的文字）和 `;` 分隔的负数模式。

///|
#derive(Eq, Debug)
pub(all) enum NumberStyle {
  Decimal
  Percent
  Currency
}

///|
/// 货币的显示方式。
#derive(Eq, Debug)
pub(all) enum CurrencyDisplay {
  /// 本地常用的符号：中文里的 `US$`，英文里的 `$`
  Symbol
  /// 窄符号：`$`、`¥`，不带国家前缀
  NarrowSymbol
  /// ISO 代码：`USD`
  Code
}

///|
/// 什么时候显示正负号。
#derive(Eq, Debug)
pub(all) enum SignDisplay {
  /// 负数显示负号（包括舍入后是零的负数，显示 `-0`）
  Auto
  /// 正数、零也显示正号
  Always
  /// 都不显示
  Never
  /// 非零数显示正负号，零不显示
  ExceptZero
  /// 只有负数显示负号，舍入成零的负数显示 `0`
  Negative
}

///|
#derive(Eq)
priv enum PatternToken {
  Lit(String)
  Minus
  Plus
  Percent
  Currency(Int32)
}

///|
priv struct SubPattern {
  prefix : Array[PatternToken]
  suffix : Array[PatternToken]
}

///|
priv struct NumberPattern {
  positive : SubPattern
  negative : SubPattern?
  min_integer : Int32
  min_fraction : Int32
  max_fraction : Int32
  /// 0 表示不分组
  primary_group : Int32
  secondary_group : Int32
  /// 有 `%`：先乘 100
  is_percent : Bool
}

///|
fn push_literal(tokens : Array[PatternToken], text : String) -> Unit {
  if text.is_empty() {
    return
  }
  if tokens.last() is Some(Lit(previous)) {
    tokens[tokens.length() - 1] = Lit(previous + text)
  } else {
    tokens.push(Lit(text))
  }
}

///|
/// 解析一半模式（正数或负数部分）：前缀、数字核心、后缀。
fn parse_sub_pattern(text : String) -> (SubPattern, String) {
  let prefix : Array[PatternToken] = []
  let suffix : Array[PatternToken] = []
  let core = StringBuilder()
  let chars = text.to_array()
  let mut i = 0
  // 0 = 前缀，1 = 数字核心，2 = 后缀
  let mut stage = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '#' || c == '0' || c == ',' || c == '.' {
      if stage == 0 {
        stage = 1
      }
      if stage == 1 {
        core.write_char(c)
        i += 1
        continue
      }
    } else if stage == 1 {
      stage = 2
    }
    let target = if stage == 0 { prefix } else { suffix }
    match c {
      '\'' =>
        // 引号里的文字；两个引号是一个引号
        if i + 1 < chars.length() && chars[i + 1] == '\'' {
          push_literal(target, "'")
          i += 2
        } else {
          i += 1
          let quoted = StringBuilder()
          while i < chars.length() && chars[i] != '\'' {
            quoted.write_char(chars[i])
            i += 1
          }
          push_literal(target, quoted.to_string())
          i += 1
        }
      '-' => {
        target.push(Minus)
        i += 1
      }
      '+' => {
        target.push(Plus)
        i += 1
      }
      '%' => {
        target.push(Percent)
        i += 1
      }
      '¤' => {
        let mut count = 0
        while i < chars.length() && chars[i] == '¤' {
          count += 1
          i += 1
        }
        target.push(Currency(count))
      }
      _ => {
        push_literal(target, c.to_string())
        i += 1
      }
    }
  }
  ({ prefix, suffix, }, core.to_string())
}

///|
/// 把 `;` 分成正数、负数两半（引号里的 `;` 不算）。
fn split_pattern(text : String) -> (String, String?) {
  let mut quoted = false
  let chars = text.to_array()
  for i in 0..<chars.length() {
    if chars[i] == '\'' {
      quoted = !quoted
    } else if chars[i] == ';' && !quoted {
      let before = StringBuilder()
      let after = StringBuilder()
      for k in 0..<chars.length() {
        if k < i {
          before.write_char(chars[k])
        } else if k > i {
          after.write_char(chars[k])
        }
      }
      return (before.to_string(), Some(after.to_string()))
    }
  }
  (text, None)
}

///|
fn NumberPattern::parse(text : String) -> NumberPattern {
  let (positive_text, negative_text) = split_pattern(text)
  let (positive, core) = parse_sub_pattern(positive_text)
  let negative = negative_text.map(t => parse_sub_pattern(t).0)
  // 小数点前是整数部分，后是小数部分
  let (integer_part, fraction_part) = match core.find(".") {
    Some(at) => (core[:at].to_owned(), core[at + 1:].to_owned())
    None => (core, "")
  }
  let mut min_integer = 0
  for c in integer_part {
    if c == '0' {
      min_integer += 1
    }
  }
  let mut min_fraction = 0
  let mut max_fraction = 0
  for c in fraction_part {
    max_fraction += 1
    if c == '0' {
      min_fraction += 1
    }
  }
  // 分组：最后一个 `,` 之后的位数是主分组，它和前一个 `,` 之间的是次分组
  let (primary_group, secondary_group) = if integer_part.contains(",") {
    let groups = integer_part.split(",").map(g => g.length()).collect()
    let last = groups[groups.length() - 1]
    let before = if groups.length() >= 3 {
      groups[groups.length() - 2]
    } else {
      last
    }
    (last, before)
  } else {
    (0, 0)
  }
  {
    positive,
    negative,
    min_integer,
    min_fraction,
    max_fraction,
    primary_group,
    secondary_group,
    is_percent: positive.prefix.contains(Percent) ||
    positive.suffix.contains(Percent),
  }
}

///|
let pattern_cache : Map[String, NumberPattern] = Map([])

///|
fn cached_number_pattern(text : String) -> NumberPattern {
  match pattern_cache.get(text) {
    Some(pattern) => pattern
    None => {
      let pattern = NumberPattern::parse(text)
      pattern_cache[text] = pattern
      pattern
    }
  }
}

// ---- 货币 ----

///|
/// ISO 4217 的小数位数：默认 2；列出的货币不是 2。
fn currency_digits(code : String) -> Int32 {
  match code {
    "JPY"
    | "KRW"
    | "VND"
    | "CLP"
    | "ISK"
    | "UGX"
    | "PYG"
    | "XAF"
    | "XOF"
    | "XPF"
    | "RWF"
    | "KMF"
    | "GNF"
    | "DJF"
    | "BIF"
    | "VUV" => 0
    "BHD" | "KWD" | "OMR" | "JOD" | "TND" | "IQD" | "LYD" => 3
    _ => 2
  }
}

///|
/// 字符是货币符号一类（Unicode 的 `Sc`）：这样的符号和数字之间不用加间隔。
fn is_currency_sign(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 0x20A0 && code <= 0x20CF) ||
  c == '$' ||
  c == '¢' ||
  c == '£' ||
  c == '¥' ||
  c == '֏' ||
  c == '؋' ||
  c == '৳' ||
  c == '฿' ||
  c == '៛' ||
  c == '﷼' ||
  c == '₪' ||
  c == '＄' ||
  c == '￥' ||
  c == '￡' ||
  c == '￠' ||
  c == '￦'
}

///|
fn is_blank(c : Char) -> Bool {
  c == ' ' || c == '\u{a0}' || c == '\u{202f}' || c == '\u{2009}'
}

// ---- 格式化器 ----

///|
/// 数字格式化器：创建一次，反复使用。创建时只记下选项，数据和模式在 `format` 时按
/// 语言区域查（有缓存）。
pub struct NumberFormat {
  priv locale : Locale
  priv style : NumberStyle
  priv currency : String
  priv currency_display : CurrencyDisplay
  priv min_integer : Int32?
  priv min_fraction : Int32?
  priv max_fraction : Int32?
  priv grouping : Bool
  priv sign : SignDisplay
  priv rounding : RoundingMode
  priv data : DataPack?
}

///|
/// 十进制数：`1234567.891` 在英语是 `1,234,567.891`，德语是 `1.234.567,891`。
/// 小数位默认最多 3 位，`min_fraction` / `max_fraction` 调整。
pub fn NumberFormat::decimal(
  locale : Locale,
  min_integer? : Int32,
  min_fraction? : Int32,
  max_fraction? : Int32,
  grouping~ : Bool = true,
  sign~ : SignDisplay = Auto,
  rounding~ : RoundingMode = HalfExpand,
  data? : DataPack,
) -> NumberFormat {
  {
    locale,
    style: Decimal,
    currency: "",
    currency_display: Symbol,
    min_integer,
    min_fraction,
    max_fraction,
    grouping,
    sign,
    rounding,
    data,
  }
}

///|
/// 百分比：`0.256` 格式化成 `26%`（英语）、`26 %`（法语、德语）。默认不留小数。
pub fn NumberFormat::percent(
  locale : Locale,
  min_integer? : Int32,
  min_fraction? : Int32,
  max_fraction? : Int32,
  grouping~ : Bool = true,
  sign~ : SignDisplay = Auto,
  rounding~ : RoundingMode = HalfExpand,
  data? : DataPack,
) -> NumberFormat {
  {
    locale,
    style: Percent,
    currency: "",
    currency_display: Symbol,
    min_integer,
    min_fraction,
    max_fraction,
    grouping,
    sign,
    rounding,
    data,
  }
}

///|
/// 货币，`code` 是 ISO 4217 代码（`USD`、`CNY`）。小数位按货币（日元 0 位，美元 2 位，
/// 科威特第纳尔 3 位）。符号取自语言数据：英语 `$1,234.50`，法语 `1 234,50 $US`。
pub fn NumberFormat::currency(
  locale : Locale,
  code : String,
  display~ : CurrencyDisplay = Symbol,
  min_integer? : Int32,
  min_fraction? : Int32,
  max_fraction? : Int32,
  grouping~ : Bool = true,
  sign~ : SignDisplay = Auto,
  rounding~ : RoundingMode = HalfExpand,
  data? : DataPack,
) -> NumberFormat {
  {
    locale,
    style: Currency,
    currency: code.to_upper(),
    currency_display: display,
    min_integer,
    min_fraction,
    max_fraction,
    grouping,
    sign,
    rounding,
    data,
  }
}

///|
/// 内置的数字系统：数据包里没有这个系统时，用默认系统的符号和模式，只换数字，阿拉伯
/// 数字系统再换成它自己的小数点、分组、百分号和正负号。
fn builtin_system(system : String, base : NumberSymbols) -> NumberSymbols? {
  match system {
    "latn" => Some({ ..base, digits: "0123456789", })
    "arab" =>
      Some({
        ..base,
        digits: "٠١٢٣٤٥٦٧٨٩",
        decimal: "٫",
        group: "٬",
        percent: "٪\u{61c}",
        minus: "\u{61c}-",
        plus: "\u{61c}+",
      })
    "arabext" =>
      Some({
        ..base,
        digits: "۰۱۲۳۴۵۶۷۸۹",
        decimal: "٫",
        group: "٬",
        percent: "٪",
        minus: "\u{200e}-",
        plus: "\u{200e}+",
      })
    "deva" => Some({ ..base, digits: "०१२३४५६७८९", })
    "beng" => Some({ ..base, digits: "০১২৩৪৫৬৭৮৯", })
    "thai" => Some({ ..base, digits: "๐๑๒๓๔๕๖๗๘๙", })
    "fullwide" => Some({ ..base, digits: "０１２３４５６７８９", })
    "hanidec" => Some({ ..base, digits: "〇一二三四五六七八九", })
    _ => None
  }
}

///|
/// `locale` 实际用的数字系统的符号和模式：`-u-nu-xxx` 关键字选的系统，没有就是语言的
/// 默认系统；不认识的系统用默认系统。
fn symbols_for(locale : Locale, data : NumberData) -> NumberSymbols {
  let system = locale.keyword("nu").unwrap_or(data.default_system)
  match data.systems.get(system) {
    Some(symbols) => symbols
    None => {
      let base = match data.systems.get(data.default_system) {
        Some(symbols) => symbols
        None =>
          abort("语言数据缺少默认数字系统 \{data.default_system}")
      }
      builtin_system(system, base).unwrap_or(base)
    }
  }
}

///|
fn pack_of(data : DataPack?) -> DataPack {
  match data {
    Some(pack) => pack
    None => default_data()
  }
}

///|
fn NumberFormat::pattern_text(
  self : NumberFormat,
  symbols : NumberSymbols,
) -> String {
  match self.style {
    Decimal => symbols.decimal_pattern
    Percent => symbols.percent_pattern
    Currency => symbols.currency_pattern
  }
}

///|
fn group_integer(
  digits : Array[Int32],
  symbols : NumberSymbols,
  primary : Int32,
  secondary : Int32,
  minimum_grouping : Int32,
  digit_chars : Array[Char],
) -> String {
  let sb = StringBuilder()
  let length = digits.length()
  // 位数不够（比如西班牙语的 1000）就不分组
  let grouped = primary > 0 && length >= primary + minimum_grouping
  for i in 0..<length {
    sb.write_char(digit_chars[digits[i]])
    let remaining = length - 1 - i
    if grouped && remaining > 0 {
      let at_primary = remaining == primary
      let at_secondary = remaining > primary &&
        secondary > 0 &&
        (remaining - primary) % secondary == 0
      if at_primary || at_secondary {
        sb.write_string(symbols.group)
      }
    }
  }
  sb.to_string()
}

///|
fn render_tokens(
  tokens : Array[PatternToken],
  symbols : NumberSymbols,
  currency : String,
  out : StringBuilder,
) -> Unit {
  for token in tokens {
    match token {
      Lit(s) => out.write_string(s)
      Minus => out.write_string(symbols.minus)
      Plus => out.write_string(symbols.plus)
      Percent => out.write_string(symbols.percent)
      Currency(_) => out.write_string(currency)
    }
  }
}

///|
/// 把前后缀里的 `-` 换成 `+`。
fn minus_to_plus(tokens : Array[PatternToken]) -> Array[PatternToken] {
  tokens.map(t => {
    match t {
      Minus => Plus
      other => other
    }
  })
}

///|
fn NumberFormat::currency_text(
  self : NumberFormat,
  numbers : NumberData,
  count : Int32,
) -> String {
  if count >= 2 || self.currency_display == Code {
    return self.currency
  }
  match numbers.currencies.get(self.currency) {
    Some(names) =>
      if self.currency_display == NarrowSymbol && names.length() > 1 {
        names[1]
      } else {
        names[0]
      }
    None => self.currency
  }
}

///|
/// 格式化十进制数。`value` 为 `None` 表示 NaN（`infinity` 为真时是无穷）。
fn NumberFormat::render(
  self : NumberFormat,
  decimal : Decimal?,
  infinite_negative : Bool?,
) -> String {
  let pack = pack_of(self.data)
  let ldata = pack.locale_data(self.locale)
  let numbers = ldata.numbers
  let symbols = symbols_for(self.locale, numbers)
  let pattern = cached_number_pattern(self.pattern_text(symbols))
  let digit_chars = symbols.digits.to_array()
  // 货币符号的文字（取模式里第一个货币标记的写法）
  let mut currency_count = 1
  for token in pattern.positive.prefix + pattern.positive.suffix {
    if token is Currency(n) {
      currency_count = n
    }
  }
  let currency = if self.style == Currency {
    self.currency_text(numbers, currency_count)
  } else {
    ""
  }
  // 小数位：选项优先；货币按币种；否则按模式
  let default_min = match self.style {
    Currency => currency_digits(self.currency)
    _ => pattern.min_fraction
  }
  let default_max = match self.style {
    Currency => currency_digits(self.currency)
    _ => pattern.max_fraction
  }
  let min_fraction = match (self.min_fraction, self.max_fraction) {
    (Some(m), _) => m
    (None, Some(x)) => default_min.min(x)
    (None, None) => default_min
  }
  let max_fraction = match (self.min_fraction, self.max_fraction) {
    (_, Some(x)) => x.max(min_fraction)
    (Some(m), None) => default_max.max(m)
    (None, None) => default_max
  }
  let min_integer = self.min_integer.unwrap_or(pattern.min_integer.max(1))
  // 数字主体
  let mut negative = false
  let body = StringBuilder()
  match (decimal, infinite_negative) {
    (Some(d), _) => {
      let scaled = if pattern.is_percent { d.shift(2) } else { d }
      let rounded = scaled.round(max_fraction, self.rounding)
      let fixed = rounded.trim_frac(min_fraction).pad_frac(min_fraction)
      negative = d.negative
      let int_digits = fixed.int_digits.copy()
      // 整数位不足时补零，`[0]` 本身算一位
      while int_digits.length() < min_integer {
        int_digits.insert(0, 0)
      }
      body.write_string(
        group_integer(
          int_digits,
          symbols,
          if self.grouping {
            pattern.primary_group
          } else {
            0
          },
          pattern.secondary_group,
          numbers.minimum_grouping_digits,
          digit_chars,
        ),
      )
      if !fixed.frac_digits.is_empty() {
        body.write_string(symbols.decimal)
        for digit in fixed.frac_digits {
          body.write_char(digit_chars[digit])
        }
      }
    }
    (None, Some(is_negative)) => {
      negative = is_negative
      body.write_string(symbols.infinity)
    }
    (None, None) => body.write_string(symbols.nan)
  }
  let is_nan = decimal is None && infinite_negative is None
  // 零（舍入之后）决定 `ExceptZero` 和 `Negative`
  let is_zero = match decimal {
    Some(d) => {
      let scaled = if pattern.is_percent { d.shift(2) } else { d }
      scaled.round(max_fraction, self.rounding).is_zero()
    }
    None => false
  }
  let show_minus = !is_nan &&
    negative &&
    (match self.sign {
      Auto => true
      Always => true
      Never => false
      ExceptZero => !is_zero
      Negative => !is_zero
    })
  let show_plus = !is_nan &&
    !negative &&
    (match self.sign {
      Always => true
      ExceptZero => !is_zero
      _ => false
    })
  // 选前缀、后缀
  let (prefix, suffix) = if show_minus {
    match pattern.negative {
      Some(sub) => (sub.prefix, sub.suffix)
      None => ([Minus] + pattern.positive.prefix, pattern.positive.suffix)
    }
  } else if show_plus {
    match pattern.negative {
      Some(sub) => (minus_to_plus(sub.prefix), minus_to_plus(sub.suffix))
      None => ([Plus] + pattern.positive.prefix, pattern.positive.suffix)
    }
  } else {
    (pattern.positive.prefix, pattern.positive.suffix)
  }
  let out = StringBuilder()
  render_tokens(prefix, symbols, currency, out)
  // 货币符号紧挨数字、而且是字母时，中间加一个不换行空格（CLDR 的 currencySpacing）
  let body_text = body.to_string()
  if self.style == Currency && !currency.is_empty() {
    if prefix.last() is Some(Currency(_)) {
      let last = currency.get_char(currency.length() - 1)
      if last is Some(c) && !is_currency_sign(c) && !is_blank(c) {
        out.write_char('\u{a0}')
      }
    }
  }
  out.write_string(body_text)
  if self.style == Currency && !currency.is_empty() {
    if suffix.length() > 0 && suffix[0] is Currency(_) {
      let first = currency.get_char(0)
      if first is Some(c) && !is_currency_sign(c) && !is_blank(c) {
        out.write_char('\u{a0}')
      }
    }
  }
  render_tokens(suffix, symbols, currency, out)
  out.to_string()
}

///|
/// 格式化浮点数；NaN 和无穷按语言的写法（`NaN`、`∞`）。
pub fn NumberFormat::format(self : NumberFormat, value : Double) -> String {
  if value.is_nan() {
    return self.render(None, None)
  }
  if value.is_inf() {
    return self.render(None, Some(value < 0.0))
  }
  self.render(Decimal::from_double(value), None)
}

///|
/// 格式化整数，不经过浮点数，大整数也精确。
pub fn NumberFormat::format_int(self : NumberFormat, value : Int64) -> String {
  self.render(Some(Decimal::from_int64(value)), None)
}

///|
/// 格式化十进制文字（`"1234.50"`、`"-3e5"`），位数不受 `Double` 限制。不是数字时
/// 返回 `None`。
pub fn NumberFormat::format_decimal(
  self : NumberFormat,
  text : String,
) -> String? {
  Decimal::parse(text).map(d => self.render(Some(d), None))
}

///|
/// 一次性格式化十进制数（`NumberFormat::decimal(locale).format(value)` 的简写）。
pub fn format_number(
  locale : Locale,
  value : Double,
  data? : DataPack,
) -> String {
  NumberFormat::decimal(locale, data?).format(value)
}

///|
/// 一次性格式化百分比：`format_percent(en, 0.256)` 是 `26%`。
pub fn format_percent(
  locale : Locale,
  value : Double,
  data? : DataPack,
) -> String {
  NumberFormat::percent(locale, data?).format(value)
}

///|
/// 一次性格式化货币：`format_currency(en, 1234.5, "USD")` 是 `$1,234.50`。
pub fn format_currency(
  locale : Locale,
  value : Double,
  code : String,
  data? : DataPack,
) -> String {
  NumberFormat::currency(locale, code, data?).format(value)
}
