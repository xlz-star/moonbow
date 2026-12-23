// 对照测试：把复数、数字、日期、相对时间、列表的结果和 ICU（CLDR）的输出逐条比较。
// 期望值在 `oracle_data_test.mbt`，由 `i18n/tools/gen_oracle.ts` 生成。

///|
fn report(name : String, failures : Array[String], total : Int32) -> Unit raise {
  if !failures.is_empty() {
    let shown = failures[:@cmp.minimum(failures.length(), 40)].to_owned()
    fail(
      "\{name}：\{total} 条里有 \{failures.length()} 条和 ICU 不一致\n" +
      shown.join("\n"),
    )
  }
}

///|
fn category_code(category : @i18n.PluralCategory) -> Char {
  match category {
    Zero => 'z'
    One => 'o'
    Two => 't'
    Few => 'f'
    Many => 'm'
    Other => 'x'
  }
}

///|
test "对照 ICU：基数和序数复数类别" {
  let failures : Array[String] = []
  for entry in oracle_plurals {
    let (tag, kind, expected) = entry
    let locale = @i18n.Locale::of(tag)
    let expected_chars = expected.to_array()
    for i, sample in oracle_plural_samples {
      let ops = @i18n.PluralOperands::from_decimal(sample).unwrap()
      let category = @i18n.plural_category(
        locale,
        ops,
        ordinal=kind == "ordinal",
      )
      let actual = category_code(category)
      if actual != expected_chars[i] {
        failures.push(
          "  \{tag} \{kind} \{sample}：得到 \{category}，ICU 是 \{expected_chars[i]}",
        )
      }
    }
  }
  report(
    "复数",
    failures,
    oracle_plurals.length() * oracle_plural_samples.length(),
  )
}

///|
fn parse_int_option(text : String) -> Int32 {
  @string.parse_int(text) catch {
    _ => abort("选项不是整数：\{text}")
  }
}

///|
fn run_number(
  tag : String,
  spec : String,
  value : String,
  options : String,
) -> String {
  let locale = @i18n.Locale::of(tag)
  let mut min_integer : Int32? = None
  let mut min_fraction : Int32? = None
  let mut max_fraction : Int32? = None
  let mut grouping = true
  let mut sign : @i18n.SignDisplay = Auto
  let mut rounding : @i18n.RoundingMode = HalfExpand
  for item in options.split(",") {
    let item = item.to_owned()
    if item.is_empty() {
      continue
    }
    let pair = item.split("=").map(p => p.to_owned()).collect()
    match pair[0] {
      "minf" => min_fraction = Some(parse_int_option(pair[1]))
      "maxf" => max_fraction = Some(parse_int_option(pair[1]))
      "minint" => min_integer = Some(parse_int_option(pair[1]))
      "grouping" => grouping = pair[1] == "true"
      "sign" =>
        sign = match pair[1] {
          "always" => Always
          "exceptzero" => ExceptZero
          "negative" => Negative
          "never" => Never
          _ => Auto
        }
      "rounding" =>
        rounding = match pair[1] {
          "halfEven" => HalfEven
          "trunc" => Truncate
          "expand" => Expand
          "ceil" => Ceil
          "floor" => Floor
          _ => HalfExpand
        }
      other => abort("未知选项 \{other}")
    }
  }
  let parts = spec.split(":").map(p => p.to_owned()).collect()
  let formatter = match parts[0] {
    "decimal" =>
      @i18n.NumberFormat::decimal(
        locale,
        min_integer?,
        min_fraction?,
        max_fraction?,
        grouping~,
        sign~,
        rounding~,
      )
    "percent" =>
      @i18n.NumberFormat::percent(
        locale,
        min_integer?,
        min_fraction?,
        max_fraction?,
        grouping~,
        sign~,
        rounding~,
      )
    _ => {
      let display : @i18n.CurrencyDisplay = if parts.length() > 2 {
        match parts[2] {
          "narrowSymbol" => NarrowSymbol
          "code" => Code
          _ => Symbol
        }
      } else {
        Symbol
      }
      @i18n.NumberFormat::currency(
        locale,
        parts[1],
        display~,
        min_integer?,
        min_fraction?,
        max_fraction?,
        grouping~,
        sign~,
        rounding~,
      )
    }
  }
  formatter.format_decimal(value).unwrap()
}

///|
test "对照 ICU：数字、百分比、货币格式化" {
  let failures : Array[String] = []
  for entry in oracle_numbers {
    let (tag, spec, value, options, expected) = entry
    let actual = run_number(tag, spec, value, options)
    if actual != expected {
      failures.push(
        "  \{tag} \{spec} \{value} [\{options}]：得到 \{actual.escape()}，ICU 是 \{expected.escape()}",
      )
    }
  }
  report("数字", failures, oracle_numbers.length())
}

///|
fn style_of(name : String) -> @i18n.DateStyle {
  match name {
    "full" => Full
    "long" => Long
    "medium" => Medium
    _ => Short
  }
}

///|
fn run_date(
  tag : String,
  kind : String,
  millis : Int64,
  offset : Int32,
  spec : String,
) -> String {
  let locale = @i18n.Locale::of(tag)
  let dt = @i18n.DateTime::from_unix_millis(millis, offset_minutes=offset)
  match kind {
    "skeleton" =>
      @i18n.format_skeleton(locale, dt, spec) catch {
        err => "错误：\{err}"
      }
    "date" => @i18n.format_date(locale, dt, style=style_of(spec))
    "time" => @i18n.format_time(locale, dt, style=style_of(spec))
    _ => {
      let pair = spec.split("/").map(p => p.to_owned()).collect()
      @i18n.format_date_time(
        locale,
        dt,
        date_style=style_of(pair[0]),
        time_style=style_of(pair[1]),
      )
    }
  }
}

///|
test "对照 ICU：日期时间的骨架和样式" {
  let failures : Array[String] = []
  for entry in oracle_dates {
    let (tag, kind, millis, offset, spec, expected) = entry
    let actual = run_date(tag, kind, millis, offset, spec)
    if actual != expected {
      failures.push(
        "  \{tag} \{kind} \{spec} @\{millis}(\{offset})：得到 \{actual.escape()}，ICU 是 \{expected.escape()}",
      )
    }
  }
  report("日期", failures, oracle_dates.length())
}

///|
fn unit_of(name : String) -> @i18n.RelativeUnit {
  match name {
    "second" => Second
    "minute" => Minute
    "hour" => Hour
    "day" => Day
    "week" => Week
    "month" => Month
    "quarter" => Quarter
    _ => Year
  }
}

///|
test "对照 ICU：相对时间" {
  let failures : Array[String] = []
  for entry in oracle_relative {
    let (tag, unit, numeric, style, value, expected) = entry
    let actual = @i18n.format_relative(
      @i18n.Locale::of(tag),
      @string.parse_double(value) catch {
        _ => abort("数值 \{value}")
      },
      unit_of(unit),
      numeric=if numeric == "auto" { Auto } else { Always },
      style=match style {
        "short" => Short
        "narrow" => Narrow
        _ => Long
      },
    )
    if actual != expected {
      failures.push(
        "  \{tag} \{unit} \{numeric}/\{style} \{value}：得到 \{actual.escape()}，ICU 是 \{expected.escape()}",
      )
    }
  }
  report("相对时间", failures, oracle_relative.length())
}

///|
test "对照 ICU：列表格式化" {
  let failures : Array[String] = []
  for entry in oracle_lists {
    let (tag, kind, style, items, expected) = entry
    let actual = @i18n.format_list(
      @i18n.Locale::of(tag),
      items,
      kind=match kind {
        "disjunction" => Or
        "unit" => Unit
        _ => And
      },
      style=match style {
        "short" => Short
        "narrow" => Narrow
        _ => Long
      },
    )
    if actual != expected {
      failures.push(
        "  \{tag} \{kind}/\{style} \{items}：得到 \{actual.escape()}，ICU 是 \{expected.escape()}",
      )
    }
  }
  report("列表", failures, oracle_lists.length())
}
