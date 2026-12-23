///|
fn generated(
  sources : Array[L10nSource],
  config~ : L10nConfig = test_config(),
) -> L10nOutput raise {
  l10n_generate(sources, config)
}

///|
/// 一条消息在各语言下的生成结果，不含文件头和固定的辅助函数。
fn method_of(code : String, name : String) -> String {
  let marker = "pub fn AppLocalizations::\{name}("
  let start = code.find(marker).unwrap()
  // 回退到这一块开头的 ///|
  let head = code[:start].to_owned()
  let from = head.rev_find("///|").unwrap()
  let tail = code[start:].to_owned()
  let end = match tail.find("\n///|\n") {
    Some(i) => start + i + 1
    None => code.length()
  }
  code[from:end].trim_end().to_owned()
}

///|
fn simple_sources() -> Array[L10nSource] {
  [
    arb(
      "app_en.arb",
      (
        #|{
        #|  "@@locale": "en",
        #|  "title": "Moonbow",
        #|  "@title": { "description": "应用标题" },
        #|  "greeting": "Hello, {name}!",
        #|  "@greeting": {
        #|    "placeholders": { "name": { "type": "String" } }
        #|  }
        #|}
      ),
    ),
    arb(
      "app_zh.arb",
      (
        #|{
        #|  "title": "月弓",
        #|  "greeting": "你好，{name}！"
        #|}
      ),
    ),
  ]
}

///|
test "生成：两种语言的完整输出" {
  inspect(
    generated(simple_sources()).code,
    content=(
      #|// 由 mb gen-l10n 生成，不要手改。修改 ARB 后重新运行 mb gen-l10n。
      #|// 模板：app_en.arb；语言：en、zh
      #|
      #|///|
      #|/// 生成的本地化文字：每个变体是一种语言，每条消息是一个方法。
      #|#derive(Eq, Hash, @debug.Debug)
      #|pub(all) enum AppLocalizations {
      #|  En
      #|  Zh
      #|}
      #|
      #|///|
      #|let l10n_locale_en : @i18n.Locale = @i18n.Locale::of("en")
      #|
      #|///|
      #|let l10n_locale_zh : @i18n.Locale = @i18n.Locale::of("zh")
      #|
      #|///|
      #|/// 这种语言的语言区域。
      #|pub fn AppLocalizations::locale(self : Self) -> @i18n.Locale {
      #|  match self {
      #|    En => l10n_locale_en
      #|    Zh => l10n_locale_zh
      #|  }
      #|}
      #|
      #|///|
      #|/// 支持的语言，第一项是没有匹配时用的默认语言。
      #|pub fn AppLocalizations::supported_locales() -> Array[@i18n.Locale] {
      #|  let locales : Array[@i18n.Locale] = []
      #|  locales.push(l10n_locale_en)
      #|  locales.push(l10n_locale_zh)
      #|  locales
      #|}
      #|
      #|///|
      #|/// 按 `@i18n.resolve_locale` 的规则从支持的语言里选一种，没有匹配时用默认语言。
      #|pub fn AppLocalizations::resolve(locale : @i18n.Locale) -> Self {
      #|  let supported = AppLocalizations::supported_locales()
      #|  let resolved = @i18n.resolve_locale([locale], supported, supported[0])
      #|  match supported.search(resolved) {
      #|    Some(1) => Zh
      #|    _ => En
      #|  }
      #|}
      #|
      #|///|
      #|pub fn AppLocalizations::greeting(self : Self, name : String) -> String {
      #|  match self {
      #|    En => "Hello, \{name}!"
      #|    Zh => "你好，\{name}！"
      #|  }
      #|}
      #|
      #|///|
      #|/// 应用标题
      #|pub fn AppLocalizations::title(self : Self) -> String {
      #|  match self {
      #|    En => "Moonbow"
      #|    Zh => "月弓"
      #|  }
      #|}
      #|
    ),
  )
}

///|
test "生成：自定义类名、文件头和单语言" {
  let sources = [arb("app_en.arb", "{\"hi\": \"Hi\"}")]
  let config = {
    ..test_config(),
    output_class: "Strings",
    header: Some("版权所有\n\n第三行"),
  }
  let code = generated(sources, config~).code
  inspect(
    code,
    content=(
      #|// 版权所有
      #|//
      #|// 第三行
      #|// 由 mb gen-l10n 生成，不要手改。修改 ARB 后重新运行 mb gen-l10n。
      #|// 模板：app_en.arb；语言：en
      #|
      #|///|
      #|/// 生成的本地化文字：每个变体是一种语言，每条消息是一个方法。
      #|#derive(Eq, Hash, @debug.Debug)
      #|pub(all) enum Strings {
      #|  En
      #|}
      #|
      #|///|
      #|let l10n_locale_en : @i18n.Locale = @i18n.Locale::of("en")
      #|
      #|///|
      #|/// 这种语言的语言区域。
      #|pub fn Strings::locale(self : Self) -> @i18n.Locale {
      #|  match self {
      #|    En => l10n_locale_en
      #|  }
      #|}
      #|
      #|///|
      #|/// 支持的语言，第一项是没有匹配时用的默认语言。
      #|pub fn Strings::supported_locales() -> Array[@i18n.Locale] {
      #|  let locales : Array[@i18n.Locale] = []
      #|  locales.push(l10n_locale_en)
      #|  locales
      #|}
      #|
      #|///|
      #|/// 按 `@i18n.resolve_locale` 的规则从支持的语言里选一种，没有匹配时用默认语言。
      #|pub fn Strings::resolve(_ : @i18n.Locale) -> Self {
      #|  En
      #|}
      #|
      #|///|
      #|pub fn Strings::hi(self : Self) -> String {
      #|  match self {
      #|    En => "Hi"
      #|  }
      #|}
      #|
    ),
  )
}

///|
fn rich_sources() -> Array[L10nSource] {
  [
    arb(
      "app_en.arb",
      (
        #|{
        #|  "inbox": "{count, plural, =0{No messages} =1{One message} one{# message} other{# messages}}",
        #|  "@inbox": { "placeholders": { "count": { "type": "int" } } },
        #|  "files": "{n, plural, =0.5{unreachable} other{{n} files}}",
        #|  "@files": { "placeholders": { "n": { "type": "num" } } },
        #|  "score": "{n, plural, =1{one point} few{few} other{{n} points}}",
        #|  "@score": { "placeholders": { "n": { "type": "double" } } },
        #|  "invite": "{gender, select, male{He has {count, plural, one{# friend} other{# friends}}} other{They have {count, plural, one{# friend} other{# friends}}}}",
        #|  "@invite": {
        #|    "placeholders": {
        #|      "gender": { "type": "String" },
        #|      "count": { "type": "int", "format": "decimalPattern" }
        #|    }
        #|  },
        #|  "mixed": "Hi {name}: {count, plural, one{one} other{{count}}} left, {on, select, a{A} other{B}}.",
        #|  "@mixed": {
        #|    "placeholders": {
        #|      "name": { "type": "String" },
        #|      "count": { "type": "int" },
        #|      "on": { "type": "String" }
        #|    }
        #|  },
        #|  "quote": "It''s '{'braces'}' \"q\" \\ done",
        #|  "tab": "a\tb\u0001c"
        #|}
      ),
    ),
    arb(
      "app_zh.arb",
      (
        #|{
        #|  "inbox": "{count, plural, =0{没有消息} other{# 条消息}}",
        #|  "files": "{n, plural, =0.5{x} other{{n} 个文件}}",
        #|  "score": "{n, plural, other{{n} 分}}",
        #|  "invite": "{gender, select, male{他有 # 位朋友} other{{count, plural, other{# 位朋友}}}}",
        #|  "mixed": "你好 {name}：剩 {count, plural, other{{count}}}，{on, select, a{甲} other{乙}}。",
        #|  "quote": "It''s",
        #|  "tab": "x"
        #|}
      ),
    ),
  ]
}

///|
test "生成：plural 的 =N、类别、# 和嵌套" {
  // =0.5 不是整数
  inspect(
    generate_error(rich_sources()).contains("=0.5 不是 =整数 的写法"),
    content="true",
  )
  let fixed = rich_sources().map(s => {
    ..s,
    text: s.text
    .replace_all(old="=0.5{unreachable} ", new="")
    .replace_all(old="=0.5{x} ", new=""),
  })
  let code = generated(fixed).code
  inspect(
    method_of(code, "inbox"),
    content=(
      #|///|
      #|pub fn AppLocalizations::inbox(self : Self, count : Int32) -> String {
      #|  match self {
      #|    En =>
      #|      match count {
      #|        0 => "No messages"
      #|        1 => "One message"
      #|        _ =>
      #|          match @i18n.cardinal(l10n_locale_en, count) {
      #|            One =>
      #|              "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(count.to_int64())} message"
      #|            _ =>
      #|              "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(count.to_int64())} messages"
      #|          }
      #|      }
      #|    Zh =>
      #|      match count {
      #|        0 => "没有消息"
      #|        _ =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_zh).format_int(count.to_int64())} 条消息"
      #|      }
      #|  }
      #|}
    ),
  )
  // Double/num 参数：=N 写成 N.0，类别用 cardinal_double，# 用 format
  inspect(
    method_of(code, "score"),
    content=(
      #|///|
      #|pub fn AppLocalizations::score(self : Self, n : Double) -> String {
      #|  match self {
      #|    En =>
      #|      match n {
      #|        1.0 => "one point"
      #|        _ =>
      #|          match @i18n.cardinal_double(l10n_locale_en, n) {
      #|            Few => "few"
      #|            _ => "\{n} points"
      #|          }
      #|      }
      #|    Zh => "\{n} 分"
      #|  }
      #|}
    ),
  )
}

///|
test "生成：select 嵌套 plural，# 只属于最近的 plural" {
  let fixed = rich_sources().map(s => {
    ..s,
    text: s.text
    .replace_all(old="=0.5{unreachable} ", new="")
    .replace_all(old="=0.5{x} ", new=""),
  })
  let code = generated(fixed).code
  inspect(
    method_of(code, "mixed"),
    content=(
      #|///|
      #|pub fn AppLocalizations::mixed(
      #|  self : Self,
      #|  name : String,
      #|  count : Int32,
      #|  on : String,
      #|) -> String {
      #|  match self {
      #|    En => {
      #|      let p0 = match @i18n.cardinal(l10n_locale_en, count) {
      #|        One => "one"
      #|        _ => "\{count}"
      #|      }
      #|      let p1 = match on {
      #|        "a" => "A"
      #|        _ => "B"
      #|      }
      #|      "Hi \{name}: \{p0} left, \{p1}."
      #|    }
      #|    Zh => {
      #|      let p0 = "\{count}"
      #|      let p1 = match on {
      #|        "a" => "甲"
      #|        _ => "乙"
      #|      }
      #|      "你好 \{name}：剩 \{p0}，\{p1}。"
      #|    }
      #|  }
      #|}
    ),
  )
  // select 里的 # 是普通文字（ICU 规则）
  inspect(
    method_of(code, "invite").contains("\"他有 # 位朋友\""),
    content="true",
  )
}

///|
test "生成：字符串转义" {
  let fixed = rich_sources().map(s => {
    ..s,
    text: s.text
    .replace_all(old="=0.5{unreachable} ", new="")
    .replace_all(old="=0.5{x} ", new=""),
  })
  let code = generated(fixed).code
  inspect(
    method_of(code, "quote"),
    content=(
      #|///|
      #|pub fn AppLocalizations::quote(self : Self) -> String {
      #|  match self {
      #|    En => "It's {braces} \"q\" \\ done"
      #|    Zh => "It's"
      #|  }
      #|}
    ),
  )
  inspect(
    method_of(code, "tab"),
    content=(
      #|///|
      #|pub fn AppLocalizations::tab(self : Self) -> String {
      #|  match self {
      #|    En => "a\tb\u{01}c"
      #|    Zh => "x"
      #|  }
      #|}
    ),
  )
}

///|
fn format_sources() -> Array[L10nSource] {
  [
    arb(
      "app_en.arb",
      (
        #|{
        #|  "plain": "{n} / {d} / {x}",
        #|  "@plain": { "placeholders": { "n": { "type": "int" }, "d": { "type": "double" }, "x": { "type": "num" } } },
        #|  "dec": "{n} {d}",
        #|  "@dec": {
        #|    "placeholders": {
        #|      "n": { "type": "int", "format": "decimalPattern" },
        #|      "d": { "type": "double", "format": "decimalPatternDigits", "optionalParameters": { "decimalDigits": 3 } }
        #|    }
        #|  },
        #|  "pct": "{a} {b}",
        #|  "@pct": {
        #|    "placeholders": {
        #|      "a": { "type": "double", "format": "percentPattern" },
        #|      "b": { "type": "num", "format": "decimalPercentPattern", "optionalParameters": { "decimalDigits": 1 } }
        #|    }
        #|  },
        #|  "money": "{a} {b} {c}",
        #|  "@money": {
        #|    "placeholders": {
        #|      "a": { "type": "double", "format": "currency", "optionalParameters": { "name": "EUR" } },
        #|      "b": { "type": "int", "format": "simpleCurrency", "optionalParameters": { "name": "JPY", "decimalDigits": 0 } },
        #|      "c": { "type": "num", "format": "simpleCurrency", "optionalParameters": { "name": "USD" } }
        #|    }
        #|  },
        #|  "dates": "{a} / {b} / {c} / {d}",
        #|  "@dates": {
        #|    "placeholders": {
        #|      "a": { "type": "DateTime", "format": "yMd" },
        #|      "b": { "type": "DateTime", "format": "HH:mm 'o''clock'", "isCustomDateFormat": true },
        #|      "c": { "type": "DateTime", "format": "jm" },
        #|      "d": { "type": "DateTime", "format": "medium" }
        #|    }
        #|  }
        #|}
      ),
    ),
    arb(
      "app_zh_Hant_TW.arb",
      (
        #|{
        #|  "plain": "{n} / {d} / {x}",
        #|  "dec": "{n} {d}",
        #|  "pct": "{a} {b}",
        #|  "money": "{a} {b} {c}",
        #|  "dates": "{a} / {b} / {c} / {d}"
        #|}
      ),
    ),
  ]
}

///|
test "生成：数字和日期占位符的格式" {
  let code = generated(format_sources()).code
  inspect(
    method_of(code, "plain"),
    content=(
      #|///|
      #|pub fn AppLocalizations::plain(
      #|  self : Self,
      #|  n : Int32,
      #|  d : Double,
      #|  x : Double,
      #|) -> String {
      #|  match self {
      #|    En => "\{n} / \{d} / \{x}"
      #|    ZhHantTW => "\{n} / \{d} / \{x}"
      #|  }
      #|}
    ),
  )
  inspect(
    method_of(code, "dec"),
    content=(
      #|///|
      #|pub fn AppLocalizations::dec(self : Self, n : Int32, d : Double) -> String {
      #|  match self {
      #|    En =>
      #|      "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} \{@i18n.NumberFormat::decimal(l10n_locale_en, min_fraction=3, max_fraction=3).format(d)}"
      #|    ZhHantTW =>
      #|      "\{@i18n.NumberFormat::decimal(l10n_locale_zh_hant_tw).format_int(n.to_int64())} \{@i18n.NumberFormat::decimal(l10n_locale_zh_hant_tw, min_fraction=3, max_fraction=3).format(d)}"
      #|  }
      #|}
    ),
  )
  inspect(
    method_of(code, "pct"),
    content=(
      #|///|
      #|pub fn AppLocalizations::pct(self : Self, a : Double, b : Double) -> String {
      #|  match self {
      #|    En =>
      #|      "\{@i18n.NumberFormat::percent(l10n_locale_en).format(a)} \{@i18n.NumberFormat::percent(l10n_locale_en, min_fraction=1, max_fraction=1).format(b)}"
      #|    ZhHantTW =>
      #|      "\{@i18n.NumberFormat::percent(l10n_locale_zh_hant_tw).format(a)} \{@i18n.NumberFormat::percent(l10n_locale_zh_hant_tw, min_fraction=1, max_fraction=1).format(b)}"
      #|  }
      #|}
    ),
  )
  inspect(
    method_of(code, "money"),
    content=(
      #|///|
      #|pub fn AppLocalizations::money(
      #|  self : Self,
      #|  a : Double,
      #|  b : Int32,
      #|  c : Double,
      #|) -> String {
      #|  match self {
      #|    En =>
      #|      "\{@i18n.NumberFormat::currency(l10n_locale_en, "EUR").format(a)} \{@i18n.NumberFormat::currency(l10n_locale_en, "JPY", display=NarrowSymbol, min_fraction=0, max_fraction=0).format_int(b.to_int64())} \{@i18n.NumberFormat::currency(l10n_locale_en, "USD", display=NarrowSymbol).format(c)}"
      #|    ZhHantTW =>
      #|      "\{@i18n.NumberFormat::currency(l10n_locale_zh_hant_tw, "EUR").format(a)} \{@i18n.NumberFormat::currency(l10n_locale_zh_hant_tw, "JPY", display=NarrowSymbol, min_fraction=0, max_fraction=0).format_int(b.to_int64())} \{@i18n.NumberFormat::currency(l10n_locale_zh_hant_tw, "USD", display=NarrowSymbol).format(c)}"
      #|  }
      #|}
    ),
  )
  inspect(
    method_of(code, "dates"),
    content=(
      #|///|
      #|pub fn AppLocalizations::dates(
      #|  self : Self,
      #|  a : @i18n.DateTime,
      #|  b : @i18n.DateTime,
      #|  c : @i18n.DateTime,
      #|  d : @i18n.DateTime,
      #|) -> String {
      #|  match self {
      #|    En =>
      #|      "\{l10n_skeleton(l10n_locale_en, a, "yMd")} / \{l10n_pattern(l10n_locale_en, b, "HH:mm 'o''clock'")} / \{l10n_skeleton(l10n_locale_en, c, "jm")} / \{@i18n.format_date(l10n_locale_en, d, style=Medium)}"
      #|    ZhHantTW =>
      #|      "\{l10n_skeleton(l10n_locale_zh_hant_tw, a, "yMd")} / \{l10n_pattern(l10n_locale_zh_hant_tw, b, "HH:mm 'o''clock'")} / \{l10n_skeleton(l10n_locale_zh_hant_tw, c, "jm")} / \{@i18n.format_date(l10n_locale_zh_hant_tw, d, style=Medium)}"
      #|  }
      #|}
    ),
  )
  // 日期辅助函数只在用到时生成
  assert_true(code.contains("fn l10n_skeleton("))
  assert_true(code.contains("fn l10n_pattern("))
  assert_false(generated(simple_sources()).code.contains("l10n_skeleton"))
}

///|
test "生成：签名行含结尾的 { 恰为 81 字节时不换行，多一个就逐参数换行" {
  let sources = [
    arb(
      "app_en.arb",
      (
        #|{
        #|  "abcdef": "{aa}{b}",
        #|  "@abcdef": { "placeholders": { "aa": {}, "b": {} } },
        #|  "abcdefg": "{aa}{b}",
        #|  "@abcdefg": { "placeholders": { "aa": {}, "b": {} } }
        #|}
      ),
    ),
  ]
  let code = generated(sources).code
  let line = "pub fn AppLocalizations::abcdef(self : Self, aa : String, b : String) -> String {"
  assert_eq(l10n_width(line), 81)
  assert_true(code.contains("\{line}\n"))
  assert_true(
    code.contains(
      "pub fn AppLocalizations::abcdefg(\n  self : Self,\n  aa : String,\n  b : String,\n) -> String {\n",
    ),
  )
}

///|
test "生成：分支恰好 80 字节不换行，81 字节换行；中文按 UTF-8 字节计" {
  let make = (en : String, zh : String) => {
    [
      arb("app_en.arb", "{\"k\": \"\{en}\"}"),
      arb("app_zh.arb", "{\"k\": \"\{zh}\"}"),
    ]
  }
  // `    En => "…"` 前缀 4 + 2 + 4 + 引号 2 = 12 字节，文字 68 字节恰为 80
  let fits = generated(make("a".repeat(68), "好".repeat(22))).code
  assert_true(fits.contains("    En => \"\{"a".repeat(68)}\"\n"))
  // `    Zh => "…"`：12 字节前缀，22 个汉字 66 字节，78 字节，不换行
  assert_true(fits.contains("    Zh => \"\{"好".repeat(22)}\"\n"))
  let wraps = generated(make("a".repeat(69), "好".repeat(23))).code
  assert_true(wraps.contains("    En =>\n      \"\{"a".repeat(69)}\"\n"))
  assert_true(wraps.contains("    Zh =>\n      \"\{"好".repeat(23)}\"\n"))
}

///|
test "生成：缺译默认报错，配置 untranslated-messages-file 后回退到模板并写清单" {
  let sources = [
    arb(
      "app_en.arb", "{\"a\": \"A\", \"b\": \"{n, plural, one{# item} other{# items}}\", \"@b\": {\"placeholders\": {\"n\": {\"type\": \"int\"}}}, \"c\": \"C\"}",
    ),
    arb("app_zh.arb", "{\"a\": \"甲\", \"c\": \"丙\"}"),
    arb("app_fr.arb", "{\"a\": \"a\"}"),
  ]
  assert_true(generate_error(sources).contains("缺少翻译"))
  let output = generated(
    sources,
    config=test_config(untranslated=Some("untranslated.json")),
  )
  inspect(output.missing_count, content="3")
  inspect(
    output.untranslated.unwrap(),
    content=(
      #|{
      #|  "fr": [
      #|    "b",
      #|    "c"
      #|  ],
      #|  "zh": [
      #|    "b"
      #|  ]
      #|}
      #|
    ),
  )
  // 回退的消息按模板的语言规则计复数：zh 里的 b 用的是 en 的语言常量
  inspect(
    method_of(output.code, "b"),
    content=(
      #|///|
      #|pub fn AppLocalizations::b(self : Self, n : Int32) -> String {
      #|  match self {
      #|    En =>
      #|      match @i18n.cardinal(l10n_locale_en, n) {
      #|        One =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} item"
      #|        _ =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} items"
      #|      }
      #|    Fr =>
      #|      match @i18n.cardinal(l10n_locale_en, n) {
      #|        One =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} item"
      #|        _ =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} items"
      #|      }
      #|    Zh =>
      #|      match @i18n.cardinal(l10n_locale_en, n) {
      #|        One =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} item"
      #|        _ =>
      #|          "\{@i18n.NumberFormat::decimal(l10n_locale_en).format_int(n.to_int64())} items"
      #|      }
      #|  }
      #|}
    ),
  )
  // 没有缺译时清单是空对象
  let complete = generated(
    simple_sources(),
    config=test_config(untranslated=Some("u.json")),
  )
  inspect(complete.untranslated.unwrap(), content="{}\n")
  // 没配置时不产生清单
  assert_true(generated(simple_sources()).untranslated is None)
  // 回退时多余的键仍然报错
  let extra = [
    arb("app_en.arb", "{\"a\": \"A\"}"),
    arb("app_zh.arb", "{\"z\": \"Z\"}"),
  ]
  inspect(
    generate_error(extra, config=test_config(untranslated=Some("u.json"))),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: z: 多余的键，模板 app_en.arb 里没有
    ),
  )
}

///|
test "生成：语言顺序——preferred 在前，然后模板，其余按标签排序" {
  let sources = [
    arb("app_zh_Hant.arb", "{\"a\": \"繁\"}"),
    arb("app_en.arb", "{\"a\": \"A\"}"),
    arb("app_fr.arb", "{\"a\": \"F\"}"),
    arb("app_zh.arb", "{\"a\": \"中\"}"),
  ]
  assert_eq(generated(sources).locales, ["en", "fr", "zh", "zh-Hant"])
  assert_eq(
    generated(sources, config=test_config(preferred=["zh", "zh_hant"])).locales,
    ["zh", "zh-Hant", "en", "fr"],
  )
  // preferred 里重复和已经是模板的语言不重复出现
  assert_eq(
    generated(sources, config=test_config(preferred=["en", "fr", "en"])).locales,
    ["en", "fr", "zh", "zh-Hant"],
  )
  // 默认语言是第一项：resolve 的兜底分支和 supported_locales()[0] 一致
  let code = generated(sources, config=test_config(preferred=["zh"])).code
  assert_true(
    code.contains(
      "    Some(1) => En\n    Some(2) => Fr\n    Some(3) => ZhHant\n    _ => Zh\n",
    ),
  )
}

///|
test "生成：输出只取决于输入，与文件顺序和键的书写顺序无关" {
  let forward = simple_sources()
  let reversed = [forward[1], forward[0]]
  assert_eq(generated(forward).code, generated(reversed).code)
  let shuffled = [
    arb(
      "app_en.arb", "{\"greeting\": \"Hello, {name}!\", \"@greeting\": {\"placeholders\": {\"name\": {\"type\": \"String\"}}}, \"title\": \"Moonbow\", \"@title\": {\"description\": \"应用标题\"}}",
    ),
    arb(
      "app_zh.arb", "{\"greeting\": \"你好，{name}！\", \"title\": \"月弓\"}",
    ),
  ]
  assert_eq(generated(forward).code, generated(shuffled).code)
  // 同样的输入重复生成，结果逐字节相同
  assert_eq(generated(forward).code, generated(simple_sources()).code)
}

///|
test "生成：参数顺序是模板 placeholders 里声明的顺序，与消息里出现的顺序无关" {
  let sources = [
    arb(
      "app_en.arb", "{\"m\": \"{b} then {a}\", \"@m\": {\"placeholders\": {\"a\": {}, \"b\": {\"type\": \"int\"}}}}",
    ),
  ]
  assert_true(
    generated(sources).code.contains(
      "pub fn AppLocalizations::m(self : Self, a : String, b : Int32) -> String {",
    ),
  )
}

///|
test "生成：同名占位符的类型取自模板，翻译可以换用法" {
  let sources = [
    arb(
      "app_en.arb", "{\"m\": \"{n} items\", \"@m\": {\"placeholders\": {\"n\": {\"type\": \"int\"}}}}",
    ),
    arb("app_zh.arb", "{\"m\": \"{n, plural, =1{一项} other{# 项}}\"}"),
  ]
  let code = generated(sources).code
  assert_true(code.contains("    En => \"\\{n} items\"\n"))
  assert_true(code.contains("        1 => \"一项\"\n"))
}
