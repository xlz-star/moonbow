// 语言数据包：数字、日期、相对时间、列表的格式化数据，加上复数规则。
//
// 内置 18 个语言区域的数据（`en`、`en-GB`、`en-IN`、`zh`、`zh-Hant`、`zh-Hant-HK`、`ja`、
// `ko`、`fr`、`de`、`es`、`es-419`、`pt`、`pt-PT`、`ru`、`ar`、`he`、`hi`），由
// `i18n/tools/gen_data.ts` 从 CLDR 生成，第一次用到时才解析。复数规则覆盖更多语言
// （见 `plural_data.mbt`）。
//
// 数据包可以整体替换：`DataPack::new` 建一个空包，用 `insert` / `insert_json` 放进自己的
// 语言数据（`LocaleData` 可以和 JSON 互转，格式就是内置数据的格式），再用
// `set_default_data` 设为默认，或者在每次格式化时用 `data~` 参数单独指定。查数据按
// `Locale::fallback_chain` 逐级回退，都没有时用回退语言（默认 `en`）。

///|
/// 一种数字系统的符号和模式。
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct NumberSymbols {
  /// 0 到 9 的十个数字，例如 `"0123456789"`、`"٠١٢٣٤٥٦٧٨٩"`
  digits : String
  decimal : String
  group : String
  percent : String
  minus : String
  plus : String
  infinity : String
  nan : String
  /// 十进制、百分比、货币的模式，语法同 CLDR（`#,##0.###`、`¤#,##0.00;(¤#,##0.00)`）；
  /// 模式随数字系统走：阿拉伯语的阿拉伯-印度数字和拉丁数字有不同的方向标记
  decimal_pattern : String
  percent_pattern : String
  currency_pattern : String
}

///|
/// 数字格式化数据。
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct NumberData {
  /// 默认数字系统，`systems` 里的键，例如 `latn`
  default_system : String
  /// 数字系统 -> 符号和模式；`-u-nu-xxx` 关键字选择其中一个
  systems : Map[String, NumberSymbols]
  /// 整数部分至少几位才分组（西班牙语、波兰语是 2：`1000` 不分组，`10 000` 分组）
  minimum_grouping_digits : Int32
  /// 货币代码 -> `[符号, 窄符号]`
  currencies : Map[String, Array[String]]
}

///|
/// 日期时间格式化数据。
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct DateData {
  /// 月份名，12 项；`months_*` 是出现在日期里的写法（俄语的 `марта`），
  /// `*_sa` 是单独出现的写法（`март`）
  months_wide : Array[String]
  months_abbr : Array[String]
  months_narrow : Array[String]
  months_wide_sa : Array[String]
  months_abbr_sa : Array[String]
  months_narrow_sa : Array[String]
  /// 星期名，7 项，周日在前
  weekdays_wide : Array[String]
  weekdays_abbr : Array[String]
  weekdays_narrow : Array[String]
  /// 单独出现的星期名（德语日期里是 `Di.`，单独是 `Di`）
  weekdays_wide_sa : Array[String]
  weekdays_abbr_sa : Array[String]
  weekdays_narrow_sa : Array[String]
  /// 上午、下午
  am_pm : Array[String]
  /// 一天 24 个小时各自的弹性时段名（`清晨`、`下午`），没有弹性时段的语言是空串
  day_periods : Array[String]
  /// 纪元：[公元前, 公元]
  eras_abbr : Array[String]
  eras_wide : Array[String]
  eras_narrow : Array[String]
  /// 全称、长、中、短四种日期模式
  date_formats : Array[String]
  /// 全称、长、中、短四种时间模式
  time_formats : Array[String]
  /// 日期和时间的连接，`{1}` 是日期、`{0}` 是时间，按日期的全称、长、中、短
  datetime_formats : Array[String]
  /// 骨架 -> 模式，例如 `yMMMd` -> `y年M月d日`
  skeletons : Map[String, String]
  /// 一周的第一天，0 是周日
  first_day : Int32
  /// 默认的小时制：`h12`、`h23`、`h11`、`h24`
  hour_cycle : String
  /// 时区偏移的写法：[短·东, 短·西, 长·东, 长·西]，`{0}` 是偏移的数字：`GMT+{0}` 配 `8`
  /// 得到 `GMT+8`，`GMT+{0}` 配 `08:00` 得到 `GMT+08:00`（符号和方向标记按语言）
  gmt_formats : Array[String]
  /// 零偏移的写法（`GMT`）
  gmt_zero : String
}

///|
/// 一个相对时间单位的写法。
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct RelativeUnitData {
  /// 复数类别 -> 模式，`{0}` 是数量：`"one": "{0} day ago"`
  past : Map[String, String]
  future : Map[String, String]
  /// 特殊说法：`"-1"` -> `yesterday`、`"0"` -> `today`、`"1"` -> `tomorrow`
  named : Map[String, String]
}

///|
/// 相对时间数据：风格 -> 单位 -> 写法。单位是 `second`、`minute`、`hour`、`day`、
/// `week`、`month`、`quarter`、`year`。
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct RelativeData {
  long : Map[String, RelativeUnitData]
  short : Map[String, RelativeUnitData]
  narrow : Map[String, RelativeUnitData]
}

///|
/// 一个语言区域的全部格式化数据。
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct LocaleData {
  /// 这份数据对应的标签，也是它在数据包里的键
  tag : String
  numbers : NumberData
  dates : DateData
  relative : RelativeData
  /// `类型-宽度` -> `[两项, 开头, 中间, 结尾]` 四个模式，类型是 `and`、`or`、`unit`，
  /// 宽度是 `long`、`short`、`narrow`
  lists : Map[String, Array[String]]
}

///|
/// 数据包：语言数据和复数规则的集合，可以整体替换（见本文件开头）。
pub struct DataPack {
  /// 还没解析的 JSON 文本
  priv sources : Map[String, String]
  priv locales : Map[String, LocaleData]
  /// 语言区域标签 -> 回退链上找到的数据，加速重复查询
  priv resolved : Map[String, LocaleData]
  priv cardinal_rules : Map[String, String]
  priv ordinal_rules : Map[String, String]
  priv rules_cache : Map[String, PluralRules]
  priv mut fallback : String
}

///|
/// 空的数据包：没有语言数据，也没有复数规则（所有数都是 `other`）。
pub fn DataPack::new() -> DataPack {
  {
    sources: Map([]),
    locales: Map([]),
    resolved: Map([]),
    cardinal_rules: Map([]),
    ordinal_rules: Map([]),
    rules_cache: Map([]),
    fallback: "en",
  }
}

///|
/// 内置数据的数据包（每次调用得到独立的一份，可以放心增删）。
pub fn DataPack::builtin() -> DataPack {
  let pack = DataPack::new()
  for tag, text in builtin_data_sources() {
    pack.sources[tag] = text
  }
  for lang, text in builtin_cardinal_rules() {
    pack.cardinal_rules[lang] = text
  }
  for lang, text in builtin_ordinal_rules() {
    pack.ordinal_rules[lang] = text
  }
  pack
}

///|
fn DataPack::invalidate(self : DataPack) -> Unit {
  self.resolved.clear()
  self.rules_cache.clear()
}

///|
/// 放入（或替换）一个语言区域的数据，键是 `data.tag`。
pub fn DataPack::insert(self : DataPack, data : LocaleData) -> Unit {
  self.sources.remove(data.tag)
  self.locales[data.tag] = data
  self.invalidate()
}

///|
/// 放入 JSON 格式的语言数据（和内置数据同一格式，见 `LocaleData`）。JSON 不合法
/// 或缺字段时抛错，数据包不变。
pub fn DataPack::insert_json(self : DataPack, json : String) -> Unit raise {
  let data : LocaleData = @json.from_json(@json.parse(json))
  self.insert(data)
}

///|
/// 去掉一个语言区域的数据。
pub fn DataPack::remove(self : DataPack, tag : String) -> Unit {
  self.sources.remove(tag)
  self.locales.remove(tag)
  self.invalidate()
}

///|
/// 包里有数据的语言区域标签，按字典序。
pub fn DataPack::tags(self : DataPack) -> Array[String] {
  let out : Array[String] = []
  for tag, _ in self.sources {
    out.push(tag)
  }
  for tag, _ in self.locales {
    if !out.contains(tag) {
      out.push(tag)
    }
  }
  out.sort()
  out
}

///|
/// 设置没有任何回退链命中时用的语言区域标签（默认 `en`），它必须有数据。
pub fn DataPack::set_fallback(self : DataPack, tag : String) -> Unit {
  self.fallback = tag
  self.invalidate()
}

///|
/// 设置某个语言（或 `语言-地区`）的复数规则，语法见 `PluralRules`。不传的那一种不变。
/// 规则有语法错误时抛错，数据包不变。
pub fn DataPack::set_plural_rules(
  self : DataPack,
  tag : String,
  cardinal? : String,
  ordinal? : String,
) -> Unit raise PluralRuleError {
  // 先全部解析一遍，错了就不改
  if cardinal is Some(text) {
    PluralRules::parse(text) |> ignore
  }
  if ordinal is Some(text) {
    PluralRules::parse(text) |> ignore
  }
  if cardinal is Some(text) {
    self.cardinal_rules[tag] = text
  }
  if ordinal is Some(text) {
    self.ordinal_rules[tag] = text
  }
  self.invalidate()
}

///|
/// 按标签取数据，必要时解析内置的 JSON 文本。
fn DataPack::load(self : DataPack, tag : String) -> LocaleData? {
  match self.locales.get(tag) {
    Some(data) => Some(data)
    None =>
      match self.sources.get(tag) {
        Some(text) => {
          let data : LocaleData = @json.from_json(@json.parse(text)) catch {
            err => abort("语言数据 \{tag} 不合法：\{err}")
          }
          self.locales[tag] = data
          self.sources.remove(tag)
          Some(data)
        }
        None => None
      }
  }
}

///|
/// 按回退链找 `locale` 的数据；都没有时用回退语言。回退语言也没有时中止程序。
pub fn DataPack::locale_data(self : DataPack, locale : Locale) -> LocaleData {
  match self.resolved.get(locale.to_tag()) {
    Some(data) => return data
    None => ()
  }
  for candidate in locale.fallback_chain() {
    if self.load(candidate.to_tag()) is Some(data) {
      self.resolved[locale.to_tag()] = data
      return data
    }
  }
  match self.load(self.fallback) {
    Some(data) => {
      self.resolved[locale.to_tag()] = data
      data
    }
    None =>
      abort(
        "数据包里没有 \{locale} 的数据，回退语言 \{self.fallback} 也没有",
      )
  }
}

///|
/// `locale` 的复数规则（解析过的，带缓存）：沿回退链找，没有规则的语言只有 `other`。
pub fn DataPack::plural_rules(
  self : DataPack,
  locale : Locale,
  ordinal~ : Bool = false,
) -> PluralRules {
  let key = if ordinal {
    "o:" + locale.to_tag()
  } else {
    "c:" + locale.to_tag()
  }
  match self.rules_cache.get(key) {
    Some(rules) => return rules
    None => ()
  }
  let table = if ordinal { self.ordinal_rules } else { self.cardinal_rules }
  let mut text = ""
  for candidate in locale.fallback_chain() {
    let tag = candidate.to_tag()
    if table.get(tag) is Some(found) {
      text = found
      break
    }
  }
  let rules = PluralRules::parse(text) catch {
    err => abort("\{locale} 的复数规则不合法：\{err}")
  }
  self.rules_cache[key] = rules
  rules
}

///|
let default_pack : Ref[DataPack?] = Ref(None)

///|
/// 没有指定 `data~` 时格式化函数用的数据包，第一次用到时创建（内置数据）。
pub fn default_data() -> DataPack {
  match default_pack.val {
    Some(pack) => pack
    None => {
      let pack = DataPack::builtin()
      default_pack.val = Some(pack)
      pack
    }
  }
}

///|
/// 换掉默认数据包。已经创建的 `NumberFormat` 等不受影响，之后的调用用新的包。
pub fn set_default_data(pack : DataPack) -> Unit {
  default_pack.val = Some(pack)
}
