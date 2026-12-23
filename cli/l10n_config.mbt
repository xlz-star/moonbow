// `mb gen-l10n` 的配置：`l10n.yaml`（Flutter 的写法，只有顶层键值）或 moonbow.json 的 `l10n`
// 对象，命令行参数覆盖。键写成 `arb-dir` 或 `arb_dir` 都行。

///|
priv struct L10nConfig {
  arb_dir : String
  template_arb_file : String
  output_dir : String
  output_file : String
  output_class : String
  preferred_supported_locales : Array[String]
  required_resource_attributes : Bool
  untranslated_messages_file : String?
  header : String?
}

///|
/// 配置里的一个值：字符串、布尔或字符串列表。
priv enum L10nValue {
  VStr(String)
  VBool(Bool)
  VList(Array[String])
}

///|
let l10n_option_names : Array[String] = [
  "arb_dir", "template_arb_file", "output_dir", "output_file", "output_class", "preferred_supported_locales",
  "required_resource_attributes", "untranslated_messages_file", "header",
]

///|
/// 去掉行尾注释：引号之外、前面是空白的 `#` 起到行尾。
fn l10n_yaml_strip_comment(line : String) -> String {
  let chars = line.to_array()
  let mut quote : Char? = None
  let buffer = StringBuilder()
  for i, c in chars {
    match quote {
      Some(q) => {
        buffer.write_char(c)
        if c == q {
          quote = None
        }
      }
      None =>
        if c == '#' && (i == 0 || chars[i - 1] == ' ' || chars[i - 1] == '\t') {
          break
        } else {
          if (c == '"' || c == '\'') &&
            (
              i == 0 ||
              chars[i - 1] == ' ' ||
              chars[i - 1] == '[' ||
              chars[i - 1] == ','
            ) {
            quote = Some(c)
          }
          buffer.write_char(c)
        }
    }
  }
  buffer.to_string()
}

///|
/// 一个 YAML 标量：双引号（`\\`、`\"`、`\n`、`\t`）、单引号（`''`）或不带引号。
fn l10n_yaml_scalar(text : String, site : String) -> L10nValue raise {
  let text = text.trim().to_owned()
  let chars = text.to_array()
  if chars.length() >= 2 && chars[0] == '"' {
    guard chars[chars.length() - 1] == '"' else {
      raise Failure("\{site}：双引号字符串没有闭合")
    }
    let buffer = StringBuilder()
    let mut i = 1
    while i < chars.length() - 1 {
      let c = chars[i]
      if c == '\\' && i + 1 < chars.length() - 1 {
        match chars[i + 1] {
          'n' => buffer.write_char('\n')
          't' => buffer.write_char('\t')
          '\\' => buffer.write_char('\\')
          '"' => buffer.write_char('"')
          other => raise Failure("\{site}：不支持转义 \\\{other}")
        }
        i += 2
      } else {
        buffer.write_char(c)
        i += 1
      }
    }
    return VStr(buffer.to_string())
  }
  if chars.length() >= 2 && chars[0] == '\'' {
    guard chars[chars.length() - 1] == '\'' else {
      raise Failure("\{site}：单引号字符串没有闭合")
    }
    let buffer = StringBuilder()
    let mut i = 1
    while i < chars.length() - 1 {
      if chars[i] == '\'' && i + 1 < chars.length() - 1 && chars[i + 1] == '\'' {
        buffer.write_char('\'')
        i += 2
      } else {
        buffer.write_char(chars[i])
        i += 1
      }
    }
    return VStr(buffer.to_string())
  }
  match text {
    "true" => VBool(true)
    "false" => VBool(false)
    _ => VStr(text)
  }
}

///|
/// `[a, "b", 'c']`：按引号之外的逗号分隔。
fn l10n_yaml_flow_list(text : String, site : String) -> Array[String] raise {
  guard text.has_suffix("]") else { raise Failure("\{site}：列表缺少 ]") }
  let inner = text[1:text.length() - 1].to_owned()
  let items = []
  let current = StringBuilder()
  let mut quote : Char? = None
  for c in inner {
    match quote {
      Some(q) => {
        current.write_char(c)
        if c == q {
          quote = None
        }
      }
      None =>
        if c == ',' {
          items.push(current.to_string())
          current.reset()
        } else {
          if c == '"' || c == '\'' {
            quote = Some(c)
          }
          current.write_char(c)
        }
    }
  }
  items.push(current.to_string())
  let out = []
  for item in items {
    if item.trim().is_empty() {
      continue
    }
    match l10n_yaml_scalar(item, site) {
      VStr(s) => out.push(s)
      VBool(b) => out.push(b.to_string())
      VList(_) => ()
    }
  }
  out
}

///|
/// 解析 l10n.yaml：顶层的 `键: 值`，值是标量、`[a, b]` 或下面缩进的 `- 项` 列表。键里的连字符
/// 换成下划线。
fn l10n_parse_yaml(text : String) -> Map[String, L10nValue] raise {
  let values : Map[String, L10nValue] = Map([])
  let mut list : Array[String]? = None
  for number, raw in text.split("\n").map(l => l.to_owned()).collect() {
    let site = "l10n.yaml 第 \{number + 1} 行"
    let line = l10n_yaml_strip_comment(raw.trim_end(chars="\r").to_owned())
      .trim_end()
      .to_owned()
    if line.trim().is_empty() {
      continue
    }
    let body = line.trim_start().to_owned()
    if body.has_prefix("- ") || body == "-" {
      guard list is Some(items) else {
        raise Failure("\{site}：列表项前面没有键")
      }
      match l10n_yaml_scalar(body[1:].to_owned(), site) {
        VStr(s) => items.push(s)
        VBool(b) => items.push(b.to_string())
        VList(_) => ()
      }
      continue
    }
    if line.has_prefix(" ") || line.has_prefix("\t") {
      raise Failure("\{site}：只支持顶层的 键: 值")
    }
    let colon = match line.find(":") {
      Some(i) => i
      None => raise Failure("\{site}：应为 键: 值")
    }
    let key = line[:colon].trim().to_owned()
    if key.is_empty() ||
      !key
      .iter()
      .all(c => {
        c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '-' || c == '_'
      }) {
      raise Failure("\{site}：键 \{key} 不合法")
    }
    let rest = line[colon + 1:].to_owned()
    if !rest.is_empty() && !rest.has_prefix(" ") && !rest.has_prefix("\t") {
      raise Failure("\{site}：冒号后面要有空格")
    }
    let key = key.replace_all(old="-", new="_")
    if values.contains(key) {
      raise Failure("\{site}：键 \{key.replace_all(old="_", new="-")} 重复")
    }
    let value = rest.trim().to_owned()
    if value.is_empty() {
      let items = []
      values[key] = VList(items)
      list = Some(items)
    } else if value.has_prefix("[") {
      values[key] = VList(l10n_yaml_flow_list(value, site))
      list = None
    } else {
      values[key] = l10n_yaml_scalar(value, site)
      list = None
    }
  }
  values
}

///|
/// moonbow.json 的 `l10n` 对象。
fn l10n_json_options(
  object : Map[String, Json],
) -> Map[String, L10nValue] raise {
  let values : Map[String, L10nValue] = Map([])
  for key, value in object {
    let key = key.replace_all(old="-", new="_")
    values[key] = match value {
      String(s) => VStr(s)
      True => VBool(true)
      False => VBool(false)
      Array(items) => {
        let list = []
        for item in items {
          guard item is String(s) else {
            raise Failure(
              "moonbow.json 的 l10n.\{key.replace_all(old="_", new="-")} 的列表项应当是字符串",
            )
          }
          list.push(s)
        }
        VList(list)
      }
      _ =>
        raise Failure(
          "moonbow.json 的 l10n.\{key.replace_all(old="_", new="-")} 应当是字符串、布尔或字符串列表",
        )
    }
  }
  values
}

///|
fn l10n_option_label(key : String) -> String {
  key.replace_all(old="_", new="-")
}

///|
fn l10n_string_option(
  values : Map[String, L10nValue],
  key : String,
  source : String,
) -> String? raise {
  match values.get(key) {
    None => None
    Some(VStr(s)) => Some(s)
    Some(_) =>
      raise Failure("\{source}：\{l10n_option_label(key)} 应当是字符串")
  }
}

///|
fn l10n_trim_dir(path : String) -> String {
  let trimmed = path.trim_end(chars="/").to_owned()
  if trimmed.is_empty() {
    path
  } else {
    trimmed
  }
}

///|
/// 合并后的选项 → 配置：补默认值、检查类型和取值。`source` 用在错误里。
fn l10n_build_config(
  values : Map[String, L10nValue],
  source : String,
) -> L10nConfig raise {
  for key, _ in values {
    if !l10n_option_names.contains(key) {
      raise Failure(
        "\{source}：不支持的选项 \{l10n_option_label(key)}，可用：\{l10n_option_names.map(l10n_option_label).join("、")}",
      )
    }
  }
  let arb_dir = l10n_trim_dir(
    l10n_string_option(values, "arb_dir", source).unwrap_or("app/l10n"),
  )
  let template = l10n_string_option(values, "template_arb_file", source).unwrap_or(
    "app_en.arb",
  )
  let output_dir = match l10n_string_option(values, "output_dir", source) {
    Some(dir) => l10n_trim_dir(dir)
    None => arb_dir
  }
  let output_file = l10n_string_option(values, "output_file", source).unwrap_or(
    "app_localizations.mbt",
  )
  let output_class = l10n_string_option(values, "output_class", source).unwrap_or(
    "AppLocalizations",
  )
  let untranslated = l10n_string_option(
    values, "untranslated_messages_file", source,
  )
  let header = l10n_string_option(values, "header", source)
  let preferred = match values.get("preferred_supported_locales") {
    None => []
    Some(VList(items)) => items
    Some(VStr(text)) => text.split(",").map(p => p.trim().to_owned()).collect()
    Some(VBool(_)) =>
      raise Failure(
        "\{source}：preferred-supported-locales 应当是语言列表",
      )
  }
  let required = match values.get("required_resource_attributes") {
    None => false
    Some(VBool(b)) => b
    Some(_) =>
      raise Failure(
        "\{source}：required-resource-attributes 应当是 true 或 false",
      )
  }
  if arb_dir.is_empty() {
    raise Failure("\{source}：arb-dir 不能为空")
  }
  if template.is_empty() ||
    template.contains("/") ||
    !template.has_suffix(".arb") {
    raise Failure(
      "\{source}：template-arb-file 应当是 arb-dir 里的 .arb 文件名：\{template}",
    )
  }
  if output_file.contains("/") ||
    !output_file.has_suffix(".mbt") ||
    output_file.has_suffix("_test.mbt") ||
    output_file.has_suffix("_wbtest.mbt") {
    raise Failure(
      "\{source}：output-file 应当是 output-dir 里的 .mbt 文件名，不能是测试文件：\{output_file}",
    )
  }
  let class_chars = output_class.to_array()
  if class_chars.is_empty() ||
    !(class_chars[0] is ('A'..<='Z')) ||
    !class_chars
    .iter()
    .all(c => c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_') {
    raise Failure(
      "\{source}：output-class 应当是大写字母开头的类型名：\{output_class}",
    )
  }
  if untranslated is Some("") {
    raise Failure("\{source}：untranslated-messages-file 不能为空")
  }
  {
    arb_dir,
    template_arb_file: template,
    output_dir,
    output_file,
    output_class,
    preferred_supported_locales: preferred,
    required_resource_attributes: required,
    untranslated_messages_file: untranslated,
    header,
  }
}

///|
/// 命令行参数里给出的选项，覆盖文件里的。`preferred-supported-locales` 可重复，也可逗号分隔。
fn l10n_cli_options(args : @argparse.Matches) -> Map[String, L10nValue] {
  let values : Map[String, L10nValue] = Map([])
  for
    key in [
      "arb-dir", "template-arb-file", "output-dir", "output-file", "output-class",
      "untranslated-messages-file", "header",
    ] {
    if value(args, key) is Some(text) {
      values[key.replace_all(old="-", new="_")] = VStr(text)
    }
  }
  if args.values.get("preferred-supported-locales") is Some(items) {
    let list = []
    for item in items {
      for part in item.split(",") {
        let part = part.trim()
        if !part.is_empty() {
          list.push(part.to_owned())
        }
      }
    }
    values["preferred_supported_locales"] = VList(list)
  }
  if args.flags.get("required-resource-attributes") == Some(true) {
    values["required_resource_attributes"] = VBool(true)
  }
  values
}

///|
/// 选出配置来源并合并：有 l10n.yaml 就只用它，否则用 moonbow.json 的 `l10n`，最后用命令行
/// 参数覆盖。
fn l10n_resolve_config(
  yaml : String?,
  moonbow : Json?,
  overrides : Map[String, L10nValue],
) -> L10nConfig raise {
  let mut source = "默认配置"
  let values : Map[String, L10nValue] = Map([])
  if yaml is Some(text) {
    source = "l10n.yaml"
    for key, item in l10n_parse_yaml(text) {
      values[key] = item
    }
  } else if moonbow is Some(Object({ "l10n": l10n, .. })) {
    guard l10n is Object(object) else {
      raise Failure("moonbow.json 的 l10n 应当是对象")
    }
    source = "moonbow.json 的 l10n"
    for key, item in l10n_json_options(object) {
      values[key] = item
    }
  }
  for key, item in overrides {
    values[key] = item
  }
  l10n_build_config(values, source)
}

///|
async fn l10n_load_config(overrides : Map[String, L10nValue]) -> L10nConfig {
  let yaml = if @fs.exists("l10n.yaml") {
    Some(@fs.read_file("l10n.yaml").text())
  } else {
    None
  }
  let moonbow = if @fs.exists("moonbow.json") {
    Some(@json.parse(@fs.read_file("moonbow.json").text()))
  } else {
    None
  }
  l10n_resolve_config(yaml, moonbow, overrides)
}
