// 复数规则：CLDR 基数（`1 个`、`2 个`）和序数（`第 1`、`第 2`）规则。
//
// 规则以 CLDR `plurals.xml` / `ordinals.xml` 的规则语法存放在数据包里（见
// `DataPack::set_plural_rules`），这里负责解析和求值。语法：
//
//   类别: 条件; 类别: 条件
//   条件   = 与条件 { "or" 与条件 }
//   与条件 = 关系 { "and" 关系 }
//   关系   = 操作数 [ "%" 整数 ] ( "=" | "!=" ) 范围列表
//   范围列表 = ( 整数 | 整数 ".." 整数 ) { "," ... }
//
// 操作数 n、i、v、w、f、t、e 见 `PluralOperands`。没有写的类别是 `other`。

///|
/// 复数类别，CLDR 的六个。
#derive(Eq, Hash, Debug)
pub(all) enum PluralCategory {
  Zero
  One
  Two
  Few
  Many
  Other
}

///|
/// 类别名：`zero`、`one`、`two`、`few`、`many`、`other`。
pub fn PluralCategory::to_string(self : PluralCategory) -> String {
  match self {
    Zero => "zero"
    One => "one"
    Two => "two"
    Few => "few"
    Many => "many"
    Other => "other"
  }
}

///|
/// 由类别名得到类别，不是这六个名字时返回 `None`。
pub fn PluralCategory::parse(name : String) -> PluralCategory? {
  match name {
    "zero" => Some(Zero)
    "one" => Some(One)
    "two" => Some(Two)
    "few" => Some(Few)
    "many" => Some(Many)
    "other" => Some(Other)
    _ => None
  }
}

///|
pub impl Show for PluralCategory with fn output(self, logger) {
  logger.write_string(self.to_string())
}

///|
/// 复数规则文字有语法错误。
pub(all) suberror PluralRuleError {
  Syntax(String)
}

///|
pub impl Show for PluralRuleError with fn output(self, logger) {
  match self {
    Syntax(message) =>
      logger.write_string("复数规则语法错误：\{message}")
  }
}

///|
priv struct Relation {
  operand : Char
  /// 0 表示没有 `%`
  modulus : Int64
  negate : Bool
  ranges : Array[(Int64, Int64)]
}

///|
/// 解析后的一套复数规则：按书写顺序，第一个条件成立的类别生效。
pub struct PluralRules {
  priv rules : Array[(PluralCategory, Array[Array[Relation]])]
}

///|
fn syntax(text : String) -> PluralRuleError {
  Syntax(text)
}

///|
fn parse_rule_int(text : String, rule : String) -> Int64 raise PluralRuleError {
  @string.parse_int64(text) catch {
    _ => raise syntax("\"\{text}\" 不是整数（规则 \"\{rule}\"）")
  }
}

///|
fn parse_ranges(
  text : String,
  rule : String,
) -> Array[(Int64, Int64)] raise PluralRuleError {
  let out : Array[(Int64, Int64)] = []
  for item in text.split(",") {
    let item = item.to_owned()
    match item.find("..") {
      Some(at) => {
        let lo = parse_rule_int(item[:at].to_owned(), rule)
        let hi = parse_rule_int(item[at + 2:].to_owned(), rule)
        out.push((lo, hi))
      }
      None => {
        let value = parse_rule_int(item, rule)
        out.push((value, value))
      }
    }
  }
  out
}

///|
fn parse_relation(
  tokens : ArrayView[String],
  rule : String,
) -> Relation raise PluralRuleError {
  // 操作数 [% 数] (=|!=) 范围
  if tokens.length() != 3 && tokens.length() != 5 {
    raise syntax(
      "关系应为 `操作数 [% 数] = 范围`（规则 \"\{rule}\"）",
    )
  }
  let operand = tokens[0]
  if operand.length() != 1 || !"nivwftec".contains(operand) {
    raise syntax("未知的操作数 \"\{operand}\"（规则 \"\{rule}\"）")
  }
  let mut modulus = 0L
  let mut at = 1
  if tokens.length() == 5 {
    if tokens[1] != "%" {
      raise syntax("缺少 `%`（规则 \"\{rule}\"）")
    }
    modulus = parse_rule_int(tokens[2], rule)
    if modulus <= 0L {
      raise syntax("`%` 的除数必须为正（规则 \"\{rule}\"）")
    }
    at = 3
  }
  let negate = match tokens[at] {
    "=" => false
    "!=" => true
    other =>
      raise syntax(
        "应为 `=` 或 `!=`，得到 \"\{other}\"（规则 \"\{rule}\"）",
      )
  }
  {
    operand: operand.get_char(0).unwrap(),
    modulus,
    negate,
    ranges: parse_ranges(tokens[at + 1], rule),
  }
}

///|
fn parse_condition(
  text : String,
) -> Array[Array[Relation]] raise PluralRuleError {
  let groups : Array[Array[Relation]] = []
  let mut current : Array[Relation] = []
  let mut tokens : Array[String] = []
  let tokens_all = text
    .split(" ")
    .filter(t => !t.is_empty())
    .map(t => t.to_owned())
    .collect()
  for token in tokens_all {
    if token == "and" || token == "or" {
      current.push(parse_relation(tokens[:], text))
      tokens = []
      if token == "or" {
        groups.push(current)
        current = []
      }
    } else {
      tokens.push(token)
    }
  }
  current.push(parse_relation(tokens[:], text))
  groups.push(current)
  groups
}

///|
/// 解析规则文字（语法见本文件开头）。空串是只有 `other` 的规则（中文、日语……）。
pub fn PluralRules::parse(text : String) -> PluralRules raise PluralRuleError {
  let rules : Array[(PluralCategory, Array[Array[Relation]])] = []
  for entry in text.split(";") {
    let entry = entry.trim(chars=" \t\r\n").to_owned()
    if entry.is_empty() {
      continue
    }
    guard entry.find(":") is Some(colon) else {
      raise syntax("缺少 `:`（\"\{entry}\"）")
    }
    let name = entry[:colon].trim(chars=" ").to_owned()
    guard PluralCategory::parse(name) is Some(category) else {
      raise syntax("未知的类别 \"\{name}\"")
    }
    if category == Other {
      // `other` 是兜底，规则里写了条件也不影响结果
      continue
    }
    rules.push((category, parse_condition(entry[colon + 1:].to_owned())))
  }
  { rules, }
}

///|
fn fmod(x : Double, m : Int64) -> Double {
  let divisor = m.to_double()
  x - (x / divisor).floor() * divisor
}

///|
fn in_ranges_double(x : Double, ranges : Array[(Int64, Int64)]) -> Bool {
  // 范围只匹配整数值：`n = 2..4` 不匹配 2.5
  if x != x.floor() {
    return false
  }
  ranges.any(r => x >= r.0.to_double() && x <= r.1.to_double())
}

///|
fn Relation::matches(self : Relation, ops : PluralOperands) -> Bool {
  let hit = if self.operand == 'n' {
    let x = if self.modulus == 0L { ops.n } else { fmod(ops.n, self.modulus) }
    in_ranges_double(x, self.ranges)
  } else {
    let raw : Int64 = match self.operand {
      'i' => ops.i
      'v' => ops.v.to_int64()
      'w' => ops.w.to_int64()
      'f' => ops.f
      't' => ops.t
      _ => ops.e.to_int64()
    }
    let x = if self.modulus == 0L { raw } else { raw % self.modulus }
    self.ranges.any(r => x >= r.0 && x <= r.1)
  }
  hit != self.negate
}

///|
/// 按规则给数选类别。
pub fn PluralRules::select(
  self : PluralRules,
  ops : PluralOperands,
) -> PluralCategory {
  for rule in self.rules {
    if rule.1.any(group => group.all(relation => relation.matches(ops))) {
      return rule.0
    }
  }
  Other
}

///|
/// 这套规则会产生的类别，按 CLDR 顺序，最后一个一定是 `Other`。
pub fn PluralRules::categories(self : PluralRules) -> Array[PluralCategory] {
  let out : Array[PluralCategory] = []
  for rule in self.rules {
    if !out.contains(rule.0) {
      out.push(rule.0)
    }
  }
  out.push(Other)
  out
}

// ---- 按语言区域取类别 ----

///|
/// 取 `locale` 的复数类别。`ordinal` 为真时用序数规则，否则用基数规则。
pub fn plural_category(
  locale : Locale,
  ops : PluralOperands,
  ordinal~ : Bool = false,
  data? : DataPack,
) -> PluralCategory {
  let pack = match data {
    Some(pack) => pack
    None => default_data()
  }
  pack.plural_rules(locale, ordinal~).select(ops)
}

///|
/// 整数的基数类别：`cardinal(Locale::of("ru"), 2)` 是 `Few`。
pub fn cardinal(locale : Locale, n : Int32, data? : DataPack) -> PluralCategory {
  plural_category(locale, PluralOperands::from_int64(n.to_int64()), data?)
}

///|
/// 整数的序数类别：`ordinal(Locale::of("en"), 2)` 是 `Two`（2nd）。
pub fn ordinal(locale : Locale, n : Int32, data? : DataPack) -> PluralCategory {
  plural_category(
    locale,
    PluralOperands::from_int64(n.to_int64()),
    ordinal=true,
    data?,
  )
}

///|
/// 浮点数的基数类别，小数位按最短的往返表示算；NaN 和无穷是 `Other`。
pub fn cardinal_double(
  locale : Locale,
  n : Double,
  data? : DataPack,
) -> PluralCategory {
  match PluralOperands::from_double(n) {
    Some(ops) => plural_category(locale, ops, data?)
    None => Other
  }
}

///|
/// 十进制文字的基数类别，保留写出来的位数：`"1.0"` 在英语里是 `Other`。不是数字时是
/// `Other`。
pub fn cardinal_text(
  locale : Locale,
  text : String,
  data? : DataPack,
) -> PluralCategory {
  match PluralOperands::from_decimal(text) {
    Some(ops) => plural_category(locale, ops, data?)
    None => Other
  }
}
