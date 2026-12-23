///|
fn test_config(
  untranslated~ : String? = None,
  required~ : Bool = false,
  preferred~ : Array[String] = [],
) -> L10nConfig {
  let config = l10n_build_config(Map([]), "测试") catch {
    _ => abort("默认配置")
  }
  {
    ..config,
    untranslated_messages_file: untranslated,
    required_resource_attributes: required,
    preferred_supported_locales: preferred,
  }
}

///|
fn arb(file : String, text : String) -> L10nSource {
  { path: "app/l10n/\{file}", file, text, }
}

///|
/// 生成失败时的错误信息，一行一个问题。
fn generate_error(
  sources : Array[L10nSource],
  config~ : L10nConfig = test_config(),
) -> String {
  try {
    ignore(l10n_generate(sources, config))
    "没有错误"
  } catch {
    Failure(message) => message
    err => "\{err}"
  }
}

///|
/// 一个模板消息加一种翻译：`message` 是模板的键值，`meta` 是模板里 `@键` 的元数据。
fn pair(template : String, other : String) -> Array[L10nSource] {
  [arb("app_en.arb", template), arb("app_zh.arb", other)]
}

///|
test "语言标签：规范化" {
  for
    pair in [
      ("en", "en"),
      ("EN", "en"),
      ("zh_Hant", "zh-Hant"),
      ("zh-hant-tw", "zh-Hant-TW"),
      ("ZH_CN", "zh-CN"),
      ("es_419", "es-419"),
      ("fil", "fil"),
    ] {
    assert_eq(l10n_normalize_tag(pair.0), pair.1)
  }
  for
    bad in [
      "", "e", "english", "zh-Hant-TW-x", "zh-TW-Hant", "zh-12", "zh-Hant-Latn",
      "en-US-POSIX",
    ] {
    try l10n_normalize_tag(bad) catch {
      Failure(message) => assert_true(message.contains("不合法"))
      err => raise err
    } noraise {
      _ => fail("不应接受 \{bad}")
    }
  }
}

///|
test "语言标签：变体名和常量名" {
  assert_eq(l10n_variant_name("en"), "En")
  assert_eq(l10n_variant_name("zh-Hant"), "ZhHant")
  assert_eq(l10n_variant_name("zh-Hant-TW"), "ZhHantTW")
  assert_eq(l10n_variant_name("es-419"), "Es419")
  assert_eq(l10n_constant_name("zh-Hant-TW"), "l10n_locale_zh_hant_tw")
}

///|
test "标识符检查：键和占位符名" {
  assert_eq(l10n_identifier_problem("hello_world2"), None)
  assert_eq(l10n_identifier_problem("helloWorld"), None)
  assert_eq(l10n_identifier_problem(""), Some("不能为空"))
  assert_eq(l10n_identifier_problem("Hello"), Some("应以小写字母开头"))
  assert_eq(l10n_identifier_problem("_x"), Some("应以小写字母开头"))
  assert_eq(
    l10n_identifier_problem("a-b"),
    Some("只能包含字母、数字和下划线"),
  )
  assert_eq(l10n_identifier_problem("match"), Some("是 MoonBit 的关键字"))
  assert_eq(l10n_identifier_problem("self"), Some("是 MoonBit 的关键字"))
}

///|
test "日期格式：骨架和模式的检查和 i18n 一致" {
  assert_eq(l10n_skeleton_problem("yMMMd"), None)
  assert_eq(l10n_skeleton_problem("jm"), None)
  assert_eq(
    l10n_skeleton_problem("yQQQ"),
    Some("日期骨架 yQQQ 里的字段 Q 不受支持"),
  )
  assert_eq(l10n_skeleton_problem(""), Some("日期骨架不能为空"))
  assert_eq(
    l10n_skeleton_problem("y-M"),
    Some("日期骨架 y-M 里的字段 - 不受支持"),
  )
  assert_eq(l10n_pattern_problem("yyyy-MM-dd 'at' HH:mm"), None)
  assert_eq(l10n_pattern_problem("''yy''"), None)
  assert_eq(
    l10n_pattern_problem("yyyy Q"),
    Some("日期模式 yyyy Q 里的字段 Q 不受支持"),
  )
  assert_eq(
    l10n_pattern_problem("yyyy 'x"),
    Some("日期模式 yyyy 'x 的引号没有闭合"),
  )
  // 模式里没有 j
  assert_eq(
    l10n_pattern_problem("jm"),
    Some("日期模式 jm 里的字段 j 不受支持"),
  )
}

///|
test "读取 ARB：语言来自 @@locale 或文件名，两者必须一致" {
  let errors = []
  let read = (file : String, text : String) => {
    l10n_read_arb(arb(file, text), errors).map(a => a.tag)
  }
  assert_eq(read("app_en.arb", "{}"), Some("en"))
  assert_eq(read("app_zh_Hant.arb", "{}"), Some("zh-Hant"))
  assert_eq(read("app_zh_hant_tw.arb", "{}"), Some("zh-Hant-TW"))
  assert_eq(read("strings.arb", "{\"@@locale\": \"fr\"}"), Some("fr"))
  assert_eq(
    read("my_app_zh_Hant.arb", "{\"@@locale\": \"zh_hant\"}"),
    Some("zh-Hant"),
  )
  assert_eq(errors, [])
  assert_eq(read("app_en.arb", "{\"@@locale\": \"fr\"}"), None)
  assert_eq(read("app.arb", "{}"), None)
  assert_eq(read("app_xx_yy_zz.arb", "{}"), None)
  assert_eq(read("app_en.arb", "[]"), None)
  assert_eq(read("app_en.arb", "{\"@@locale\": 1}"), None)
  assert_eq(read("app_en.arb", "{"), None)
  assert_eq(errors.length(), 6)
  assert_true(
    errors[0].has_prefix(
      "app/l10n/app_en.arb: 文件名和 @@locale fr 不一致",
    ),
  )
  assert_true(errors[1].contains("无法确定语言"))
  assert_true(errors[2].contains("无法从文件名确定语言"))
  assert_eq(errors[3], "app/l10n/app_en.arb: 顶层应当是 JSON 对象")
  assert_eq(errors[4], "app/l10n/app_en.arb: @@locale 应当是字符串")
  assert_true(errors[5].has_prefix("app/l10n/app_en.arb: JSON 解析失败"))
}

///|
test "错误：找不到模板、重复的语言" {
  assert_eq(
    generate_error([arb("app_zh.arb", "{}")]),
    "ARB 有 1 处问题：\n  app/l10n/app_en.arb: 找不到模板 ARB 文件（template-arb-file）",
  )
  // 模板存在但 JSON 写坏了：只报 JSON 的问题，不再说找不到
  let broken = generate_error([arb("app_en.arb", "{")])
  assert_true(broken.contains("JSON 解析失败"))
  assert_false(broken.contains("找不到"))
  // 两个文件是同一种语言
  assert_eq(
    generate_error([
      arb("app_en.arb", "{\"a\": \"x\"}"),
      arb("other_en.arb", "{\"a\": \"y\"}"),
    ]),
    "ARB 有 1 处问题：\n  app/l10n/other_en.arb: 语言 en 和 app/l10n/app_en.arb 重复",
  )
}

///|
test "错误：键名" {
  inspect(
    generate_error([
      arb(
        "app_en.arb", "{\"Hello\": \"x\", \"match\": \"y\", \"locale\": \"z\", \"a-b\": \"w\"}",
      ),
    ]),
    content=(
      #|ARB 有 4 处问题：
      #|  app/l10n/app_en.arb: Hello: 键应以小写字母开头，它要用作方法名
      #|  app/l10n/app_en.arb: a-b: 键只能包含字母、数字和下划线，它要用作方法名
      #|  app/l10n/app_en.arb: locale: 键和生成的方法 locale 重名
      #|  app/l10n/app_en.arb: match: 键是 MoonBit 的关键字，它要用作方法名
    ),
  )
  inspect(
    generate_error([arb("app_en.arb", "{\"a\": 1}")]),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: a: 消息应当是字符串
    ),
  )
}

///|
test "错误：缺译、多余的键、多余的元数据" {
  inspect(
    generate_error(
      pair(
        "{\"a\": \"x\", \"b\": \"y\"}", "{\"a\": \"X\", \"c\": \"Z\", \"@d\": {}}",
      ),
    ),
    content=(
      #|ARB 有 3 处问题：
      #|  app/l10n/app_zh.arb: @d: 多余的元数据，没有对应的消息 d
      #|  app/l10n/app_zh.arb: c: 多余的键，模板 app_en.arb 里没有
      #|  app/l10n/app_zh.arb: b: 缺少翻译（模板 app_en.arb 有这个键）
    ),
  )
  inspect(
    generate_error(pair("{\"a\": \"x\"}", "{\"a\": 2}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: a: 消息应当是字符串
    ),
  )
  inspect(
    generate_error(pair("{\"a\": \"x\", \"@a\": 1}", "{\"a\": \"x\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: @a: 元数据应当是对象
    ),
  )
}

///|
test "错误：required-resource-attributes" {
  let sources = pair(
    "{\"a\": \"x\", \"b\": \"y\", \"@b\": {}}", "{\"a\": \"x\", \"b\": \"y\"}",
  )
  assert_true(generate_error(sources) == "没有错误")
  inspect(
    generate_error(sources, config=test_config(required=true)),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: a: 缺少 @a 元数据（required-resource-attributes）
    ),
  )
}

///|
test "错误：占位符的声明" {
  inspect(
    generate_error(
      pair(
        "{\"m\": \"{a} {b}\", \"@m\": {\"placeholders\": {\"a\": {}}}}", "{\"m\": \"{a} {b}\"}",
      ),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: 占位符 b 没有在 @key 的 placeholders 里声明
    ),
  )
  inspect(
    generate_error(
      pair(
        "{\"m\": \"{a}\", \"@m\": {\"placeholders\": {\"a\": {}, \"zzz\": {}}}}",
        "{\"m\": \"{a}\"}",
      ),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: placeholders 声明了 zzz，但消息里没有用到
    ),
  )
  inspect(
    generate_error(pair("{\"m\": \"{a}\"}", "{\"m\": \"{a}\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: 占位符 a 没有在 @key 的 placeholders 里声明
    ),
  )
}

///|
test "错误：占位符集合与模板不一致" {
  let template = "{\"m\": \"{a} {b}\", \"@m\": {\"placeholders\": {\"a\": {}, \"b\": {}}}}"
  inspect(
    generate_error(pair(template, "{\"m\": \"{a}\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: m: 占位符与模板不一致（模板：a、b）：缺少 b
    ),
  )
  inspect(
    generate_error(pair(template, "{\"m\": \"{a} {b} {c}\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: m: 占位符与模板不一致（模板：a、b）：多出 c
    ),
  )
  inspect(
    generate_error(pair(template, "{\"m\": \"{b} {c}\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: m: 占位符与模板不一致（模板：a、b）：缺少 a，多出 c
    ),
  )
}

///|
test "错误：plural 和 select 的参数类型" {
  inspect(
    generate_error(
      pair(
        "{\"m\": \"{n, plural, other{x}}\", \"@m\": {\"placeholders\": {\"n\": {\"type\": \"String\"}}}}",
        "{\"m\": \"{n, plural, other{x}}\"}",
      ),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: plural 的参数 n 必须是 int、double 或 num，声明的类型是 String
    ),
  )
  // 没写 type 的占位符是 String，所以也不能作 plural 参数；模板有问题时不再检查翻译
  inspect(
    generate_error(
      pair(
        "{\"m\": \"{n, plural, other{x}}\", \"@m\": {\"placeholders\": {\"n\": {}}}}",
        "{\"m\": \"{n, plural, other{x}}\"}",
      ),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: plural 的参数 n 必须是 int、double 或 num，声明的类型是 String
    ),
  )
  inspect(
    generate_error(
      pair(
        "{\"m\": \"{g, select, a{x} other{y}}\", \"@m\": {\"placeholders\": {\"g\": {\"type\": \"int\"}}}}",
        "{\"m\": \"{g, select, other{y}}\"}",
      ),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: select 的参数 g 必须是 String，声明的类型是 int
    ),
  )
  // 同一占位符在翻译里换了用法也要检查：模板直接显示，翻译拿它做 plural
  inspect(
    generate_error(
      pair(
        "{\"m\": \"{n}\", \"@m\": {\"placeholders\": {\"n\": {\"type\": \"String\"}}}}",
        "{\"m\": \"{n, plural, other{x}}\"}",
      ),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: m: plural 的参数 n 必须是 int、double 或 num，声明的类型是 String
    ),
  )
}

///|
test "错误：ICU 语法带文件、键名和位置" {
  inspect(
    generate_error(pair("{\"m\": \"a {b\"}", "{\"m\": \"a }\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: 第 5 个字符：参数 b 之后应为 } 或 ,
    ),
  )
  inspect(
    generate_error(pair("{\"m\": \"x\"}", "{\"m\": \"{n, plural, one{x}}\"}")),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: m: 第 1 个字符：plural 缺少 other 分支
    ),
  )
  inspect(
    generate_error(
      pair("{\"m\": \"x\"}", "{\"m\": \"{n, plural, many2{x} other{y}}\"}"),
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_zh.arb: m: 第 13 个字符：非法的复数类别 many2，可用 =数字、zero、one、two、few、many、other
    ),
  )
}

///|
test "错误：占位符元数据" {
  let one = (spec : String) => {
    generate_error(
      pair(
        "{\"m\": \"{a}\", \"@m\": {\"placeholders\": {\"a\": \{spec}}}}",
        "{\"m\": \"{a}\"}",
      ),
    )
  }
  inspect(
    one("{\"type\": \"Object\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：不支持 type Object，请用 String、int、double、num 或 DateTime
    ),
  )
  inspect(
    one("{\"type\": \"bool\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：不支持 type bool，可用 String、int、double、num、DateTime
    ),
  )
  inspect(
    one("{\"type\": \"String\", \"format\": \"decimalPattern\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：String 占位符不能有 format
    ),
  )
  inspect(
    one("{\"type\": \"int\", \"format\": \"compact\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：不支持的 format compact，数字可用 decimalPattern、decimalPatternDigits、percentPattern、decimalPercentPattern、currency、simpleCurrency
    ),
  )
  inspect(
    one("{\"type\": \"int\", \"format\": \"currency\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：format currency 需要 optionalParameters.name（货币代码，如 USD）
    ),
  )
  inspect(
    one(
      "{\"type\": \"int\", \"format\": \"currency\", \"optionalParameters\": {\"name\": \"usd\"}}",
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：optionalParameters.name 应当是三个大写字母的货币代码，如 USD
    ),
  )
  inspect(
    one(
      "{\"type\": \"int\", \"format\": \"currency\", \"optionalParameters\": {\"name\": \"USD\", \"symbol\": \"$\"}}",
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：optionalParameters.symbol 不支持
    ),
  )
  inspect(
    one("{\"type\": \"int\", \"format\": \"decimalPatternDigits\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：format decimalPatternDigits 需要 optionalParameters.decimalDigits
    ),
  )
  inspect(
    one(
      "{\"type\": \"int\", \"format\": \"decimalPatternDigits\", \"optionalParameters\": {\"decimalDigits\": 2.5}}",
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：decimalDigits 应当是 0 到 20 的整数
    ),
  )
  inspect(
    one(
      "{\"type\": \"int\", \"format\": \"percentPattern\", \"optionalParameters\": {\"decimalDigits\": 2}}",
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：format percentPattern 不接受 optionalParameters.decimalDigits
    ),
  )
  inspect(
    one("{\"type\": \"int\", \"optionalParameters\": {\"decimalDigits\": 2}}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：没有 format 时不能有 optionalParameters
    ),
  )
  inspect(
    one("{\"type\": \"DateTime\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：DateTime 占位符必须有 format（ICU 骨架如 yMd，或 full、long、medium、short；自定义模式要加 isCustomDateFormat）
    ),
  )
  inspect(
    one("{\"type\": \"DateTime\", \"format\": \"yQQQ\"}"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：日期骨架 yQQQ 里的字段 Q 不受支持
    ),
  )
  inspect(
    one(
      "{\"type\": \"DateTime\", \"format\": \"yyyy 'x\", \"isCustomDateFormat\": \"true\"}",
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：日期模式 yyyy 'x 的引号没有闭合
    ),
  )
  inspect(
    one(
      "{\"type\": \"DateTime\", \"format\": \"yMd\", \"optionalParameters\": {}}",
    ),
    content="没有错误",
  )
  inspect(
    one(
      "{\"type\": \"DateTime\", \"format\": \"yMd\", \"optionalParameters\": {\"x\": 1}}",
    ),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：DateTime 占位符不接受 optionalParameters
    ),
  )
  inspect(
    one("5"),
    content=(
      #|ARB 有 1 处问题：
      #|  app/l10n/app_en.arb: m: @m：占位符 a：应当是对象
    ),
  )
}

///|
test "错误：占位符名必须是标识符，错误一次报全" {
  inspect(
    generate_error(
      pair(
        "{\"a\": \"{x\", \"b\": \"{Y}\", \"@b\": {\"placeholders\": {\"Y\": {}}}, \"c\": 7}",
        "{\"a\": \"x\", \"b\": \"y\", \"c\": \"z\"}",
      ),
    ),
    content=(
      #|ARB 有 3 处问题：
      #|  app/l10n/app_en.arb: a: 第 3 个字符：参数 x 之后应为 } 或 ,
      #|  app/l10n/app_en.arb: b: @b：占位符 Y：名字应以小写字母开头
      #|  app/l10n/app_en.arb: c: 消息应当是字符串
    ),
  )
}

///|
test "错误：preferred-supported-locales" {
  let sources = pair("{\"a\": \"x\"}", "{\"a\": \"y\"}")
  inspect(
    generate_error(sources, config=test_config(preferred=["fr", "!!"])),
    content=(
      #|ARB 有 2 处问题：
      #|  preferred-supported-locales: fr 没有对应的 ARB 文件
      #|  preferred-supported-locales: 语言标签 !! 不合法，应形如 en、zh-Hant、zh-Hant-TW、es-419（下划线或连字符分隔，只支持语言、文字、地区）
    ),
  )
}
