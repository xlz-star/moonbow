// 相对时间：`3 天前`、`明天`、`in 2 hours`。
//
// 数量按语言的复数规则选模式（俄语 `1 день`、`2 дня`、`5 дней`），数字按语言格式化。
// `numeric: Auto` 时 -1、0、1（日还有 ±2）用特殊说法（`yesterday`、`今天`、`明天`）。

///|
#derive(Eq, Debug)
pub(all) enum RelativeUnit {
  Second
  Minute
  Hour
  Day
  Week
  Month
  Quarter
  Year
}

///|
fn RelativeUnit::key(self : RelativeUnit) -> String {
  match self {
    Second => "second"
    Minute => "minute"
    Hour => "hour"
    Day => "day"
    Week => "week"
    Month => "month"
    Quarter => "quarter"
    Year => "year"
  }
}

///|
/// 相对时间的详细程度：`3 days ago`、`3 days ago`（缩写）、`3d ago`（窄）。
#derive(Eq, Debug)
pub(all) enum RelativeStyle {
  Long
  Short
  Narrow
}

///|
/// 数量为 -1、0、1 等时是否用特殊说法。
#derive(Eq, Debug)
pub(all) enum RelativeNumeric {
  /// 总是写数字：`in 1 day`
  Always
  /// 有特殊说法就用：`tomorrow`
  Auto
}

///|
/// 相对时间。`value` 为负是过去，为正是将来（`-0.0` 也算过去）；可以带小数
/// （`1.5 days ago`）。NaN 和无穷返回数字格式化的结果。
pub fn format_relative(
  locale : Locale,
  value : Double,
  unit : RelativeUnit,
  numeric~ : RelativeNumeric = Always,
  style~ : RelativeStyle = Long,
  data? : DataPack,
) -> String {
  let pack = pack_of(data)
  let ldata = pack.locale_data(locale)
  let styles = match style {
    Long => ldata.relative.long
    Short => ldata.relative.short
    Narrow => ldata.relative.narrow
  }
  let unit_data = match styles.get(unit.key()) {
    Some(found) => found
    None => abort("语言数据缺少相对时间单位 \{unit.key()}")
  }
  if numeric == Auto && value == value.floor() && value.abs() < 3.0 {
    let key = value.to_int().to_string()
    if unit_data.named.get(key) is Some(text) {
      return text
    }
  }
  let past = value < 0.0 || (value == 0.0 && 1.0 / value < 0.0)
  let patterns = if past { unit_data.past } else { unit_data.future }
  // 数量按语言的数字格式写；类别按写出来的数（保留的小数位）选
  let formatter = NumberFormat::decimal(locale, data=pack)
  let amount = value.abs()
  let amount_text = formatter.format(amount)
  let operands = match
    Decimal::from_double(amount).map(d => {
      d.round(3, HalfExpand).trim_frac(0).operands()
    }) {
    Some(ops) => ops
    None => PluralOperands::from_int64(0L)
  }
  let category = plural_category(locale, operands, data=pack)
  let pattern = match patterns.get(category.to_string()) {
    Some(found) => found
    None =>
      match patterns.get("other") {
        Some(found) => found
        None => abort("语言数据缺少相对时间模式 other")
      }
  }
  pattern.replace(old="{0}", new=amount_text)
}

///|
/// 从 `now_millis` 到 `target_millis` 的相对时间，单位按间隔大小自动选，向零取整：
/// 不到 1 分钟用秒，不到 1 小时用分钟，不到 1 天用小时，不到 7 天用天，不到 30 天用周，
/// 不到 365 天用月（按 30 天），其余用年（按 365 天）。`numeric` 默认 `Auto`。
pub fn format_relative_between(
  locale : Locale,
  target_millis : Int64,
  now_millis : Int64,
  numeric~ : RelativeNumeric = Auto,
  style~ : RelativeStyle = Long,
  data? : DataPack,
) -> String {
  let diff = target_millis - now_millis
  let seconds = diff / 1000L
  let magnitude = seconds.abs()
  let (count, unit) = if magnitude < 60L {
    (seconds, Second)
  } else if magnitude < 3600L {
    (seconds / 60L, Minute)
  } else if magnitude < 86400L {
    (seconds / 3600L, Hour)
  } else if magnitude < 7L * 86400L {
    (seconds / 86400L, Day)
  } else if magnitude < 30L * 86400L {
    (seconds / (7L * 86400L), Week)
  } else if magnitude < 365L * 86400L {
    (seconds / (30L * 86400L), Month)
  } else {
    (seconds / (365L * 86400L), Year)
  }
  // 间隔为负但取整后是 0（比如 -30 秒用分钟表示不到）：保持过去的符号
  let value = if count == 0L && diff < 0L { -0.0 } else { count.to_double() }
  format_relative(locale, value, unit, numeric~, style~, data?)
}
