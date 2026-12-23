///|
fn config_error(
  yaml~ : String? = None,
  moonbow~ : String? = None,
  overrides~ : Map[String, L10nValue] = Map([]),
) -> String {
  try {
    ignore(
      l10n_resolve_config(
        yaml,
        moonbow.map(text => @json.parse(text) catch { _ => abort("json") }),
        overrides,
      ),
    )
    "没有错误"
  } catch {
    Failure(message) => message
    err => "\{err}"
  }
}

///|
fn yaml_error(text : String) -> String {
  try {
    ignore(l10n_parse_yaml(text))
    "没有错误"
  } catch {
    Failure(message) => message
    err => "\{err}"
  }
}

///|
fn show_config(config : L10nConfig) -> String {
  [
    "arb-dir: \{config.arb_dir}",
    "template-arb-file: \{config.template_arb_file}",
    "output-dir: \{config.output_dir}",
    "output-file: \{config.output_file}",
    "output-class: \{config.output_class}",
    "preferred-supported-locales: \{Json::array(config.preferred_supported_locales.map(Json::string)).stringify()}",
    "required-resource-attributes: \{config.required_resource_attributes}",
    "untranslated-messages-file: \{config.untranslated_messages_file.unwrap_or("None")}",
    "header: \{config.header.map(h => Json::string(h).stringify()).unwrap_or("None")}",
  ].join("\n")
}

///|
test "配置：没有任何来源时用默认值，输出目录跟随 arb-dir" {
  inspect(
    show_config(l10n_resolve_config(None, None, Map([]))),
    content=(
      #|arb-dir: app/l10n
      #|template-arb-file: app_en.arb
      #|output-dir: app/l10n
      #|output-file: app_localizations.mbt
      #|output-class: AppLocalizations
      #|preferred-supported-locales: []
      #|required-resource-attributes: false
      #|untranslated-messages-file: None
      #|header: None
    ),
  )
  let config = l10n_resolve_config(None, None, { "arb_dir": VStr("i18n/arb/") })
  assert_eq(config.arb_dir, "i18n/arb")
  assert_eq(config.output_dir, "i18n/arb")
}

///|
test "配置：l10n.yaml 的标量、引号、注释和列表" {
  let yaml =
    #|# 注释行
    #|arb-dir: lang/arb   # 行尾注释
    #|template-arb-file: "app_zh.arb"
    #|output-dir: 'lang/gen'
    #|output-class: Strings
    #|required-resource-attributes: true
    #|preferred-supported-locales:
    #|  - zh
    #|  - "en"
    #|untranslated-messages-file: build/untranslated.json
    #|header: "第一行\n第二行 # 不是注释"
    #|
  inspect(
    show_config(l10n_resolve_config(Some(yaml), None, Map([]))),
    content=(
      #|arb-dir: lang/arb
      #|template-arb-file: app_zh.arb
      #|output-dir: lang/gen
      #|output-file: app_localizations.mbt
      #|output-class: Strings
      #|preferred-supported-locales: ["zh","en"]
      #|required-resource-attributes: true
      #|untranslated-messages-file: build/untranslated.json
      #|header: "第一行\n第二行 # 不是注释"
    ),
  )
  let flow = l10n_parse_yaml(
    "preferred-supported-locales: [zh, 'en', \"zh_Hant\"]\n",
  )
  assert_true(
    flow["preferred_supported_locales"] is VList(["zh", "en", "zh_Hant"]),
  )
  // 单引号里的 '' 是一个单引号，CRLF 行尾照常
  let crlf = l10n_parse_yaml("header: 'it''s'\r\narb-dir: a\r\n")
  assert_true(crlf["header"] is VStr("it's"))
  assert_true(crlf["arb_dir"] is VStr("a"))
}

///|
test "配置：l10n.yaml 存在时 moonbow.json 的 l10n 不参与" {
  let moonbow = "{\"l10n\": {\"arb-dir\": \"from_json\", \"output_class\": \"Json\"}}"
  let config = l10n_resolve_config(
    Some("arb-dir: from_yaml\n"),
    Some(@json.parse(moonbow)),
    Map([]),
  )
  assert_eq(config.arb_dir, "from_yaml")
  assert_eq(config.output_class, "AppLocalizations")
}

///|
test "配置：没有 l10n.yaml 时读 moonbow.json 的 l10n，连字符和下划线都行" {
  let moonbow =
    #|{
    #|  "version": "1.0.0+1",
    #|  "l10n": {
    #|    "arb-dir": "res/arb",
    #|    "output_class": "Strings",
    #|    "required-resource-attributes": true,
    #|    "preferred_supported_locales": ["zh", "en"]
    #|  }
    #|}
  let config = l10n_resolve_config(None, Some(@json.parse(moonbow)), Map([]))
  assert_eq(config.arb_dir, "res/arb")
  assert_eq(config.output_dir, "res/arb")
  assert_eq(config.output_class, "Strings")
  assert_true(config.required_resource_attributes)
  assert_eq(config.preferred_supported_locales, ["zh", "en"])
  // moonbow.json 没有 l10n 对象时和没有配置一样
  let none = l10n_resolve_config(
    None,
    Some(@json.parse("{\"version\": \"1.0.0\"}")),
    Map([]),
  )
  assert_eq(none.arb_dir, "app/l10n")
}

///|
test "配置：命令行参数覆盖文件里的值" {
  let overrides : Map[String, L10nValue] = {
    "arb_dir": VStr("cli/arb"),
    "preferred_supported_locales": VList(["fr"]),
    "required_resource_attributes": VBool(true),
  }
  let config = l10n_resolve_config(
    Some(
      "arb-dir: yaml/arb\noutput-dir: yaml/out\npreferred-supported-locales: [en]\n",
    ),
    None,
    overrides,
  )
  assert_eq(config.arb_dir, "cli/arb")
  assert_eq(config.output_dir, "yaml/out")
  assert_eq(config.preferred_supported_locales, ["fr"])
  assert_true(config.required_resource_attributes)
  // 覆盖也作用于 moonbow.json 的来源
  let from_json = l10n_resolve_config(
    None,
    Some(@json.parse("{\"l10n\": {\"output-class\": \"A\"}}")),
    { "output_class": VStr("B") },
  )
  assert_eq(from_json.output_class, "B")
}

///|
test "配置：preferred-supported-locales 接受逗号分隔的字符串" {
  let config = l10n_resolve_config(
    Some("preferred-supported-locales: zh, en\n"),
    None,
    Map([]),
  )
  assert_eq(config.preferred_supported_locales, ["zh", "en"])
}

///|
test "配置：YAML 的错误带行号" {
  inspect(
    yaml_error("arb-dir\n"),
    content="l10n.yaml 第 1 行：应为 键: 值",
  )
  inspect(
    yaml_error("a: 1\na: 2\n"),
    content="l10n.yaml 第 2 行：键 a 重复",
  )
  inspect(
    yaml_error("  arb-dir: x\n"),
    content="l10n.yaml 第 1 行：只支持顶层的 键: 值",
  )
  inspect(
    yaml_error("- x\n"),
    content="l10n.yaml 第 1 行：列表项前面没有键",
  )
  inspect(
    yaml_error("arb-dir:x\n"),
    content="l10n.yaml 第 1 行：冒号后面要有空格",
  )
  inspect(
    yaml_error("a b: x\n"),
    content="l10n.yaml 第 1 行：键 a b 不合法",
  )
  inspect(
    yaml_error("x: \"abc\n"),
    content="l10n.yaml 第 1 行：双引号字符串没有闭合",
  )
  inspect(
    yaml_error("x: 'abc\n"),
    content="l10n.yaml 第 1 行：单引号字符串没有闭合",
  )
  inspect(
    yaml_error("x: \"a\\qb\"\n"),
    content="l10n.yaml 第 1 行：不支持转义 \\q",
  )
  inspect(
    yaml_error("x: [a, b\n"),
    content="l10n.yaml 第 1 行：列表缺少 ]",
  )
  inspect(
    yaml_error("x: 1\n- y\n"),
    content="l10n.yaml 第 2 行：列表项前面没有键",
  )
}

///|
test "配置：未知选项、类型和取值错误" {
  inspect(
    config_error(yaml=Some("synthetic-package: false\n")),
    content="l10n.yaml：不支持的选项 synthetic-package，可用：arb-dir、template-arb-file、output-dir、output-file、output-class、preferred-supported-locales、required-resource-attributes、untranslated-messages-file、header",
  )
  inspect(
    config_error(yaml=Some("arb-dir: true\n")),
    content="l10n.yaml：arb-dir 应当是字符串",
  )
  inspect(
    config_error(yaml=Some("required-resource-attributes: yes\n")),
    content="l10n.yaml：required-resource-attributes 应当是 true 或 false",
  )
  inspect(
    config_error(yaml=Some("preferred-supported-locales: true\n")),
    content="l10n.yaml：preferred-supported-locales 应当是语言列表",
  )
  inspect(
    config_error(yaml=Some("template-arb-file: sub/app_en.arb\n")),
    content="l10n.yaml：template-arb-file 应当是 arb-dir 里的 .arb 文件名：sub/app_en.arb",
  )
  inspect(
    config_error(yaml=Some("template-arb-file: app_en.json\n")),
    content="l10n.yaml：template-arb-file 应当是 arb-dir 里的 .arb 文件名：app_en.json",
  )
  for name in ["a/b.mbt", "a.txt", "a_test.mbt", "a_wbtest.mbt"] {
    assert_eq(
      config_error(yaml=Some("output-file: \{name}\n")),
      "l10n.yaml：output-file 应当是 output-dir 里的 .mbt 文件名，不能是测试文件：\{name}",
    )
  }
  inspect(
    config_error(yaml=Some("output-class: app\n")),
    content="l10n.yaml：output-class 应当是大写字母开头的类型名：app",
  )
  inspect(
    config_error(moonbow=Some("{\"l10n\": 1}")),
    content="moonbow.json 的 l10n 应当是对象",
  )
  inspect(
    config_error(moonbow=Some("{\"l10n\": {\"output-dir\": 1}}")),
    content="moonbow.json 的 l10n.output-dir 应当是字符串、布尔或字符串列表",
  )
  inspect(
    config_error(
      moonbow=Some("{\"l10n\": {\"preferred-supported-locales\": [1]}}"),
    ),
    content="moonbow.json 的 l10n.preferred-supported-locales 的列表项应当是字符串",
  )
  inspect(
    config_error(overrides={ "arb_dir": VStr("") }),
    content="默认配置：arb-dir 不能为空",
  )
}
