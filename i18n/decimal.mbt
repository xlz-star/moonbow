// 十进制数：数字格式化和复数规则都在十进制数字串上做，不经过二进制浮点的舍入。
//
// `Double` 先转成最短的往返十进制表示（和 ICU、ECMA-402 一样），所以 `1.005`
// 保留两位小数得到 `1.01`（按它写出来的十进制数舍入），不会因为二进制误差得到 `1.00`。

///|
/// 舍入方式，用于数字格式化把多余的小数位舍掉时。
#derive(Eq, Debug)
pub(all) enum RoundingMode {
  /// 四舍五入，正好一半时远离零（ECMA-402 的默认，也是人们通常的预期）
  HalfExpand
  /// 四舍六入五成双（IEEE 754 和 ICU 的默认）
  HalfEven
  /// 向零截断
  Truncate
  /// 远离零进位（只要舍掉的部分非零）
  Expand
  /// 向正无穷
  Ceil
  /// 向负无穷
  Floor
}

///|
/// 带符号的十进制数：整数部分和小数部分各是一串 0..9 的数字。
priv struct Decimal {
  negative : Bool
  /// 整数部分，没有前导零，零是 `[0]`
  int_digits : Array[Int32]
  /// 小数部分，保留写出来的位数（包括末尾的零）
  frac_digits : Array[Int32]
}

///|
fn Decimal::zero() -> Decimal {
  { negative: false, int_digits: [0], frac_digits: [], }
}

///|
fn trim_leading_zeros(digits : Array[Int32]) -> Array[Int32] {
  let mut start = 0
  while start < digits.length() - 1 && digits[start] == 0 {
    start += 1
  }
  digits[start:].to_owned()
}

///|
/// 解析十进制数字串：可带正负号、小数点和指数（`-12.50`、`.5`、`1e-7`、`3E+2`）。
/// 不是数字时返回 `None`。
fn Decimal::parse(text : String) -> Decimal? {
  let chars = text.to_array()
  let mut i = 0
  let mut negative = false
  if i < chars.length() && (chars[i] == '-' || chars[i] == '+') {
    negative = chars[i] == '-'
    i += 1
  }
  let int_digits : Array[Int32] = []
  let frac_digits : Array[Int32] = []
  while i < chars.length() && is_ascii_digit(chars[i]) {
    int_digits.push(chars[i].to_int() - 48)
    i += 1
  }
  if i < chars.length() && chars[i] == '.' {
    i += 1
    while i < chars.length() && is_ascii_digit(chars[i]) {
      frac_digits.push(chars[i].to_int() - 48)
      i += 1
    }
  }
  if int_digits.is_empty() && frac_digits.is_empty() {
    return None
  }
  let mut exponent = 0
  if i < chars.length() && (chars[i] == 'e' || chars[i] == 'E') {
    i += 1
    let mut exp_negative = false
    if i < chars.length() && (chars[i] == '-' || chars[i] == '+') {
      exp_negative = chars[i] == '-'
      i += 1
    }
    let start = i
    while i < chars.length() && is_ascii_digit(chars[i]) {
      // 指数大到没有意义（超过 1 万）时按溢出处理
      if exponent < 100000 {
        exponent = exponent * 10 + (chars[i].to_int() - 48)
      }
      i += 1
    }
    if i == start {
      return None
    }
    if exp_negative {
      exponent = -exponent
    }
  }
  if i != chars.length() {
    return None
  }
  if int_digits.is_empty() {
    int_digits.push(0)
  }
  let result : Decimal = {
    negative,
    int_digits: trim_leading_zeros(int_digits),
    frac_digits,
  }
  Some(if exponent == 0 { result } else { result.shift(exponent) })
}

///|
fn Decimal::from_int64(value : Int64) -> Decimal {
  if value == 0L {
    return Decimal::zero()
  }
  // `Int64::min_value` 取反会溢出，所以按字符串处理符号
  let text = value.to_string()
  Decimal::parse(text).unwrap()
}

///|
/// `Double` 转十进制：用最短的往返表示。NaN 和无穷返回 `None`。
fn Decimal::from_double(value : Double) -> Decimal? {
  if value.is_nan() || value.is_inf() {
    return None
  }
  let parsed = Decimal::parse(value.to_string())
  match parsed {
    Some(d) =>
      // `-0.0` 的文字是 "0"，符号靠数值判断
      if value == 0.0 && 1.0 / value < 0.0 {
        Some({ ..d, negative: true, })
      } else {
        parsed
      }
    None => None
  }
}

///|
fn Decimal::is_zero(self : Decimal) -> Bool {
  self.int_digits.all(d => d == 0) && self.frac_digits.all(d => d == 0)
}

///|
/// 小数点向右移 `by` 位（负数向左），相当于乘以 10 的 `by` 次方。
fn Decimal::shift(self : Decimal, by : Int32) -> Decimal {
  if by == 0 {
    return self
  }
  let all = self.int_digits + self.frac_digits
  let point = self.int_digits.length() + by
  if point <= 0 {
    // 小数点移到所有数字的左边：补零
    let frac : Array[Int32] = Array::make(-point, 0)
    frac.append(all)
    { negative: self.negative, int_digits: [0], frac_digits: frac, }
  } else if point >= all.length() {
    let int_part = all.copy()
    for _ in 0..<(point - all.length()) {
      int_part.push(0)
    }
    {
      negative: self.negative,
      int_digits: trim_leading_zeros(int_part),
      frac_digits: [],
    }
  } else {
    {
      negative: self.negative,
      int_digits: trim_leading_zeros(all[:point].to_owned()),
      frac_digits: all[point:].to_owned(),
    }
  }
}

///|
/// 在最低位加 1 并向高位进位，整数部分进位到最高位时多出一位。
fn Decimal::increment(
  int_digits : Array[Int32],
  frac_digits : Array[Int32],
) -> (Array[Int32], Array[Int32]) {
  // 从小数部分最后一位开始进位
  let frac = frac_digits.copy()
  let int_part = int_digits.copy()
  let mut carry = true
  let mut i = frac.length() - 1
  while carry && i >= 0 {
    if frac[i] == 9 {
      frac[i] = 0
    } else {
      frac[i] = frac[i] + 1
      carry = false
    }
    i -= 1
  }
  i = int_part.length() - 1
  while carry && i >= 0 {
    if int_part[i] == 9 {
      int_part[i] = 0
    } else {
      int_part[i] = int_part[i] + 1
      carry = false
    }
    i -= 1
  }
  if carry {
    int_part.insert(0, 1)
  }
  (int_part, frac)
}

///|
/// 保留最多 `max_frac` 位小数。小数位不超过 `max_frac` 时原样返回。
fn Decimal::round(
  self : Decimal,
  max_frac : Int32,
  mode : RoundingMode,
) -> Decimal {
  if self.frac_digits.length() <= max_frac {
    return self
  }
  let kept = self.frac_digits[:max_frac].to_owned()
  let dropped = self.frac_digits[max_frac:]
  let first = dropped[0]
  let rest_nonzero = dropped[1:].iter().any(d => d != 0)
  let dropped_nonzero = first != 0 || rest_nonzero
  let last_kept = if max_frac > 0 {
    kept[max_frac - 1]
  } else {
    self.int_digits[self.int_digits.length() - 1]
  }
  let up = match mode {
    HalfExpand => first >= 5
    HalfEven =>
      first > 5 || (first == 5 && (rest_nonzero || last_kept % 2 == 1))
    Truncate => false
    Expand => dropped_nonzero
    Ceil => dropped_nonzero && !self.negative
    Floor => dropped_nonzero && self.negative
  }
  if up {
    let (int_part, frac) = Decimal::increment(self.int_digits, kept)
    { negative: self.negative, int_digits: int_part, frac_digits: frac, }
  } else {
    { negative: self.negative, int_digits: self.int_digits, frac_digits: kept, }
  }
}

///|
/// 小数位补零到至少 `min_frac` 位。
fn Decimal::pad_frac(self : Decimal, min_frac : Int32) -> Decimal {
  if self.frac_digits.length() >= min_frac {
    return self
  }
  let frac = self.frac_digits.copy()
  while frac.length() < min_frac {
    frac.push(0)
  }
  { ..self, frac_digits: frac, }
}

///|
/// 去掉小数部分末尾超过 `min_frac` 位的零。
fn Decimal::trim_frac(self : Decimal, min_frac : Int32) -> Decimal {
  let mut end = self.frac_digits.length()
  while end > min_frac && self.frac_digits[end - 1] == 0 {
    end -= 1
  }
  if end == self.frac_digits.length() {
    self
  } else {
    { ..self, frac_digits: self.frac_digits[:end].to_owned(), }
  }
}

///|
/// 转成 `Double`（按它的十进制表示取最近的二进制数）。
fn Decimal::to_double(self : Decimal) -> Double {
  let text = self.to_plain_string()
  @string.parse_double(text) catch {
    _ => 0.0
  }
}

///|
/// 普通十进制文字：`-12.50`。
fn Decimal::to_plain_string(self : Decimal) -> String {
  let sb = StringBuilder()
  if self.negative {
    sb.write_char('-')
  }
  for d in self.int_digits {
    sb.write_char((d + 48).unsafe_to_char())
  }
  if !self.frac_digits.is_empty() {
    sb.write_char('.')
    for d in self.frac_digits {
      sb.write_char((d + 48).unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
/// 复数规则用的操作数（CLDR `plurals.xml` 的 n、i、v、w、f、t、e）。
///
/// 写出来的小数位也算：`1` 和 `1.0` 的 `v` 不同，英语里 `1` 是 `one`、`1.0` 是 `other`。
/// 用 `PluralOperands::from_decimal` 从文字创建就能保留位数。
#derive(Eq, Debug)
pub(all) struct PluralOperands {
  /// 绝对值
  n : Double
  /// 整数部分
  i : Int64
  /// 小数位数（带末尾的零）
  v : Int32
  /// 小数位数（去掉末尾的零）
  w : Int32
  /// 小数部分的整数值（带末尾的零）
  f : Int64
  /// 小数部分的整数值（去掉末尾的零）
  t : Int64
  /// 紧凑记数法的指数，这里一直是 0
  e : Int32
}

///|
fn digits_to_int64(digits : ArrayView[Int32]) -> Int64 {
  let mut value = 0L
  // 最多取 18 位，避免溢出；复数规则只看低位和相等比较
  let start = if digits.length() > 18 { digits.length() - 18 } else { 0 }
  for k in start..<digits.length() {
    value = value * 10L + digits[k].to_int64()
  }
  value
}

///|
fn Decimal::operands(self : Decimal) -> PluralOperands {
  let mut w_len = self.frac_digits.length()
  while w_len > 0 && self.frac_digits[w_len - 1] == 0 {
    w_len -= 1
  }
  {
    n: { ..self, negative: false, }.to_double(),
    i: digits_to_int64(self.int_digits[:]),
    v: self.frac_digits.length(),
    w: w_len,
    f: digits_to_int64(self.frac_digits[:]),
    t: digits_to_int64(self.frac_digits[:w_len]),
    e: 0,
  }
}

///|
/// 整数的操作数（没有小数位）。
pub fn PluralOperands::from_int64(value : Int64) -> PluralOperands {
  Decimal::from_int64(value).operands()
}

///|
/// 浮点数的操作数：按最短的往返十进制表示取小数位，`1.5` 的 `v` 是 1，`2.0` 的 `v`
/// 是 0（`Double` 不记得写了几位小数）。需要保留位数时用 `from_decimal`。
/// NaN 和无穷返回 `None`。
pub fn PluralOperands::from_double(value : Double) -> PluralOperands? {
  Decimal::from_double(value).map(d => d.operands())
}

///|
/// 十进制文字的操作数，保留写出来的位数：`"1.50"` 的 `v` 是 2。不是数字时返回 `None`。
pub fn PluralOperands::from_decimal(text : String) -> PluralOperands? {
  Decimal::parse(text).map(d => d.operands())
}
