// ARB 文件的读取和检查：语言标签、`@key` 元数据里的占位符、各语言之间的一致性。检查出的错误
// 都带文件路径和键名，一次报告全部。

///|
priv struct L10nSource {
  /// 报错时显示的路径
  path : String
  /// 文件名
  file : String
  text : String
}

///|
priv struct L10nArb {
  source : L10nSource
  /// 规范的语言标签
  tag : String
  entries : Map[String, Json]
}

///|
priv struct L10nOutput {
  code : String
  /// 缺译清单（JSON 文本），只在配置了 untranslated-messages-file 时有
  untranslated : String?
  /// 按生成顺序的语言标签
  locales : Array[String]
  message_count : Int32
  /// 回退到模板文字的（语言，键）数
  missing_count : Int32
}

///|
priv struct L10nTemplateMessage {
  description : String?
  params : Array[L10nParam]
  nodes : Array[L10nNode]
  /// 模板消息实际用到的占位符，按第一次出现的顺序
  used : Array[String]
}

///|
let l10n_keywords : Array[String] = [
  "abstract", "alias", "and", "as", "assert", "async", "await", "break", "catch",
  "const", "constructor", "continue", "defer", "derive", "do", "dyn", "else", "enum",
  "extern", "false", "final", "fn", "fnalias", "for", "guard", "if", "impl", "import",
  "in", "init", "is", "lazy", "let", "letrec", "loop", "macro", "match", "method",
  "mod", "module", "move", "mut", "noraise", "override", "priv", "pub", "raise",
  "readonly", "ref", "return", "self", "static", "struct", "super", "suberror", "test",
  "then", "throw", "trait", "traitalias", "true", "try", "type", "typealias", "typeof",
  "union", "unsafe", "use", "using", "virtual", "site", "while", "with", "yield",
]

///|
/// 生成的类上已有的方法名，消息的键不能用。
let l10n_reserved_methods : Array[String] = [
  "locale", "resolve", "supported_locales",
]

///|
/// 按字符（码点）逐个比较。核心库的字符串比较先比长度，生成的顺序不能依赖它。
fn l10n_compare(a : String, b : String) -> Int32 {
  let left = a.to_array()
  let right = b.to_array()
  let mut i = 0
  while i < left.length() && i < right.length() {
    let order = left[i].to_int().compare(right[i].to_int())
    if order != 0 {
      return order
    }
    i += 1
  }
  left.length().compare(right.length())
}

///|
fn l10n_sort(items : Array[String]) -> Unit {
  items.sort_by(l10n_compare)
}

///|
/// 小写字母开头，由字母、数字、下划线组成，不是关键字。返回问题描述。
fn l10n_identifier_problem(name : String) -> String? {
  let chars = name.to_array()
  if chars.is_empty() {
    return Some("不能为空")
  }
  if !(chars[0] is ('a'..<='z')) {
    return Some("应以小写字母开头")
  }
  if !chars
    .iter()
    .all(c => c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_') {
    return Some("只能包含字母、数字和下划线")
  }
  if l10n_keywords.contains(name) {
    return Some("是 MoonBit 的关键字")
  }
  None
}

///|
fn l10n_upper(c : Char) -> Char {
  if c is ('a'..<='z') {
    (c.to_int() - 32).unsafe_to_char()
  } else {
    c
  }
}

///|
fn l10n_lower(c : Char) -> Char {
  if c is ('A'..<='Z') {
    (c.to_int() + 32).unsafe_to_char()
  } else {
    c
  }
}

///|
fn l10n_title_case(text : String) -> String {
  let buffer = StringBuilder()
  for i, c in text.to_array() {
    buffer.write_char(if i == 0 { l10n_upper(c) } else { l10n_lower(c) })
  }
  buffer.to_string()
}

///|
fn l10n_all_alpha(text : String) -> Bool {
  !text.is_empty() && text.iter().all(c => c.is_ascii_alphabetic())
}

///|
fn l10n_all_digits(text : String) -> Bool {
  !text.is_empty() && text.iter().all(c => c.is_ascii_digit())
}

///|
/// `zh_Hant`、`zh-hant-tw` 规范成 BCP 47：语言小写、文字首字母大写、地区大写。只支持
/// `语言[-文字][-地区]`，地区是两个字母或三个数字（`es-419`）。
fn l10n_normalize_tag(text : String) -> String raise {
  let parts : Array[String] = text
    .replace_all(old="_", new="-")
    .split("-")
    .map(p => p.to_owned())
    .collect()
  let bad = Failure(
    "语言标签 \{text} 不合法，应形如 en、zh-Hant、zh-Hant-TW、es-419（下划线或连字符分隔，只支持语言、文字、地区）",
  )
  guard parts.length() <= 3 else { raise bad }
  let language = parts[0]
  guard (language.length() == 2 || language.length() == 3) &&
    l10n_all_alpha(language) else {
    raise bad
  }
  let mut script : String? = None
  let mut region : String? = None
  for part in parts[1:] {
    if part.length() == 4 &&
      l10n_all_alpha(part) &&
      script is None &&
      region is None {
      script = Some(l10n_title_case(part))
    } else if region is None &&
      (
        (part.length() == 2 && l10n_all_alpha(part)) ||
        (part.length() == 3 && l10n_all_digits(part))
      ) {
      region = Some(part.to_upper())
    } else {
      raise bad
    }
  }
  let tag = StringBuilder()
  tag.write_string(language.to_lower())
  if script is Some(s) {
    tag.write_string("-\{s}")
  }
  if region is Some(r) {
    tag.write_string("-\{r}")
  }
  tag.to_string()
}

///|
/// `zh-Hant-TW` → `ZhHantTW`。
fn l10n_variant_name(tag : String) -> String {
  let buffer = StringBuilder()
  for i, part in tag.split("-").map(p => p.to_owned()).collect() {
    buffer.write_string(if i == 0 { l10n_title_case(part) } else { part })
  }
  buffer.to_string()
}

///|
/// `zh-Hant-TW` → `l10n_locale_zh_hant_tw`。
fn l10n_constant_name(tag : String) -> String {
  "l10n_locale_" + tag.to_lower().replace_all(old="-", new="_")
}

///|
/// 骨架和模式里 i18n 支持的字段，和 `i18n/date.mbt` 的 `supported_fields` 保持一致；
/// 骨架另外接受 `j`（按语言的小时制）。
let l10n_date_fields : String = "GyMLdDEceaBhHKkmsSzZOvVxX"

///|
fn l10n_skeleton_problem(skeleton : String) -> String? {
  if skeleton.is_empty() {
    return Some("日期骨架不能为空")
  }
  for c in skeleton {
    if !(c.is_ascii_alphabetic() &&
      (l10n_date_fields.contains_char(c) || c == 'j')) {
      return Some("日期骨架 \{skeleton} 里的字段 \{c} 不受支持")
    }
  }
  None
}

///|
/// CLDR 模式：引号里的文字原样，引号外的字母必须是支持的字段，引号要闭合。
fn l10n_pattern_problem(pattern : String) -> String? {
  if pattern.is_empty() {
    return Some("日期模式不能为空")
  }
  let chars = pattern.to_array()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '\'' {
      if i + 1 < chars.length() && chars[i + 1] == '\'' {
        i += 2
        continue
      }
      i += 1
      let mut closed = false
      while i < chars.length() {
        if chars[i] == '\'' {
          if i + 1 < chars.length() && chars[i + 1] == '\'' {
            i += 2
            continue
          }
          closed = true
          i += 1
          break
        }
        i += 1
      }
      if !closed {
        return Some("日期模式 \{pattern} 的引号没有闭合")
      }
    } else if c.is_ascii_alphabetic() {
      if !l10n_date_fields.contains_char(c) {
        return Some("日期模式 \{pattern} 里的字段 \{c} 不受支持")
      }
      i += 1
    } else {
      i += 1
    }
  }
  None
}

///|
fn l10n_json_int(value : Json, low : Int32, high : Int32) -> Int32? {
  match value {
    Number(n, ..) => {
      let i = n.to_int()
      if i.to_double() == n && i >= low && i <= high {
        Some(i)
      } else {
        None
      }
    }
    _ => None
  }
}

///|
/// 数字占位符的 format 和 optionalParameters。支持 Flutter 的 decimalPattern、
/// decimalPatternDigits、percentPattern、decimalPercentPattern、currency、simpleCurrency；
/// 紧凑、科学计数和自定义模式没有对应的 `@i18n.NumberFormat`，直接报错。
fn l10n_number_format(
  format : String,
  optional : Map[String, Json],
  site : String,
  errors : Array[String],
) -> L10nFormat? {
  let allowed = match format {
    "decimalPattern" | "percentPattern" => []
    "decimalPatternDigits" | "decimalPercentPattern" => ["decimalDigits"]
    "currency" | "simpleCurrency" => ["name", "decimalDigits"]
    _ => {
      errors.push(
        "\{site}：不支持的 format \{format}，数字可用 decimalPattern、decimalPatternDigits、percentPattern、decimalPercentPattern、currency、simpleCurrency",
      )
      return None
    }
  }
  let mut ok = true
  for key, _ in optional {
    if !allowed.contains(key) {
      ok = false
      errors.push(
        if key == "symbol" || key == "customPattern" {
          "\{site}：optionalParameters.\{key} 不支持"
        } else {
          "\{site}：format \{format} 不接受 optionalParameters.\{key}"
        },
      )
    }
  }
  let mut digits : Int32? = None
  if optional.get("decimalDigits") is Some(value) {
    digits = l10n_json_int(value, 0, 20)
    if digits is None {
      ok = false
      errors.push("\{site}：decimalDigits 应当是 0 到 20 的整数")
    }
  } else if format == "decimalPatternDigits" ||
    format == "decimalPercentPattern" {
    ok = false
    errors.push(
      "\{site}：format \{format} 需要 optionalParameters.decimalDigits",
    )
  }
  let mut code = ""
  if format == "currency" || format == "simpleCurrency" {
    match optional.get("name") {
      Some(String(name)) if name.length() == 3 &&
        name.iter().all(c => c is ('A'..<='Z')) => code = name
      Some(_) => {
        ok = false
        errors.push(
          "\{site}：optionalParameters.name 应当是三个大写字母的货币代码，如 USD",
        )
      }
      None => {
        ok = false
        errors.push(
          "\{site}：format \{format} 需要 optionalParameters.name（货币代码，如 USD）",
        )
      }
    }
  }
  if !ok {
    return None
  }
  Some(
    match format {
      "percentPattern" | "decimalPercentPattern" => FmtPercent(digits)
      "currency" => FmtCurrency(code, false, digits)
      "simpleCurrency" => FmtCurrency(code, true, digits)
      _ => FmtDecimal(digits)
    },
  )
}

///|
/// 解析 `@key` 元数据里的 placeholders。没写 type 的占位符是 String。
fn l10n_parse_params(
  meta : Json?,
  site : String,
  errors : Array[String],
) -> (Array[L10nParam], String?) {
  let params : Array[L10nParam] = []
  guard meta is Some(Object(object)) else { return (params, None) }
  let description = match object.get("description") {
    Some(String(text)) => Some(text)
    _ => None
  }
  let placeholders = match object.get("placeholders") {
    None => return (params, description)
    Some(Object(map)) => map
    Some(_) => {
      errors.push("\{site}：placeholders 应当是对象")
      return (params, description)
    }
  }
  for name, spec in placeholders {
    let site = "\{site}：占位符 \{name}"
    if l10n_identifier_problem(name) is Some(problem) {
      errors.push("\{site}：名字\{problem}")
      continue
    }
    guard spec is Object(fields) else {
      errors.push("\{site}：应当是对象")
      continue
    }
    let kind = match fields.get("type") {
      None | Some(String("String")) => TString
      Some(String("int")) => TInt
      Some(String("double")) => TDouble
      Some(String("num")) => TNum
      Some(String("DateTime")) => TDateTime
      Some(String("Object")) => {
        errors.push(
          "\{site}：不支持 type Object，请用 String、int、double、num 或 DateTime",
        )
        continue
      }
      Some(String(other)) => {
        errors.push(
          "\{site}：不支持 type \{other}，可用 String、int、double、num、DateTime",
        )
        continue
      }
      Some(_) => {
        errors.push("\{site}：type 应当是字符串")
        continue
      }
    }
    let format = match fields.get("format") {
      None => None
      Some(String(text)) => Some(text)
      Some(_) => {
        errors.push("\{site}：format 应当是字符串")
        continue
      }
    }
    let optional = match fields.get("optionalParameters") {
      None => Map([])
      Some(Object(map)) => map
      Some(_) => {
        errors.push("\{site}：optionalParameters 应当是对象")
        continue
      }
    }
    let custom = fields.get("isCustomDateFormat")
      is (Some(String("true")) | Some(True))
    let resolved : L10nFormat? = match (kind, format) {
      (TString, Some(_)) => {
        errors.push("\{site}：String 占位符不能有 format")
        None
      }
      (TString, None) => Some(FmtPlain)
      (TDateTime, None) => {
        errors.push(
          "\{site}：DateTime 占位符必须有 format（ICU 骨架如 yMd，或 full、long、medium、short；自定义模式要加 isCustomDateFormat）",
        )
        None
      }
      (TDateTime, Some(text)) =>
        if !optional.is_empty() {
          errors.push(
            "\{site}：DateTime 占位符不接受 optionalParameters",
          )
          None
        } else if custom {
          match l10n_pattern_problem(text) {
            Some(problem) => {
              errors.push("\{site}：\{problem}")
              None
            }
            None => Some(FmtPattern(text))
          }
        } else if ["full", "long", "medium", "short"].contains(text) {
          Some(FmtDateStyle(text))
        } else {
          match l10n_skeleton_problem(text) {
            Some(problem) => {
              errors.push("\{site}：\{problem}")
              None
            }
            None => Some(FmtSkeleton(text))
          }
        }
      (_, None) =>
        if optional.is_empty() {
          Some(FmtPlain)
        } else {
          errors.push("\{site}：没有 format 时不能有 optionalParameters")
          None
        }
      (_, Some(text)) => l10n_number_format(text, optional, site, errors)
    }
    if resolved is Some(format) {
      params.push({ name, kind, format, })
    }
  }
  (params, description)
}

///|
/// `site` 之前的前缀：`路径: 键: `。
fn l10n_where(path : String, key : String) -> String {
  "\{path}: \{key}"
}

///|
/// 读一份 ARB：解析 JSON，确定语言。语言来自 `@@locale`，没有时取文件名第一个下划线之后的
/// 部分（`app_zh_Hant.arb` 是 zh-Hant）；两者都有时，文件名必须以 `_语言` 结尾。
fn l10n_read_arb(source : L10nSource, errors : Array[String]) -> L10nArb? {
  let json = @json.parse(source.text) catch {
    err => {
      errors.push("\{source.path}: JSON 解析失败：\{err}")
      return None
    }
  }
  guard json is Object(entries) else {
    errors.push("\{source.path}: 顶层应当是 JSON 对象")
    return None
  }
  let stem = if source.file.has_suffix(".arb") {
    source.file[:source.file.length() - 4].to_owned()
  } else {
    source.file
  }
  let declared = match entries.get("@@locale") {
    None => None
    Some(String(text)) => Some(text)
    Some(_) => {
      errors.push("\{source.path}: @@locale 应当是字符串")
      return None
    }
  }
  let tag = match declared {
    Some(text) => {
      let tag = l10n_normalize_tag(text) catch {
        Failure(message) => {
          errors.push("\{source.path}: @@locale：\{message}")
          return None
        }
        err => {
          errors.push("\{source.path}: @@locale：\{err}")
          return None
        }
      }
      if stem.contains("_") && !l10n_name_ends_with_tag(stem, tag) {
        errors.push(
          "\{source.path}: 文件名和 @@locale \{text} 不一致，文件名应形如 app_\{tag.replace_all(old="-", new="_")}.arb",
        )
        return None
      }
      tag
    }
    None =>
      match stem.find("_") {
        Some(i) =>
          l10n_normalize_tag(stem[i + 1:].to_owned()) catch {
            Failure(message) => {
              errors.push(
                "\{source.path}: 无法从文件名确定语言：\{message}",
              )
              return None
            }
            err => {
              errors.push(
                "\{source.path}: 无法从文件名确定语言：\{err}",
              )
              return None
            }
          }
        None => {
          errors.push(
            "\{source.path}: 无法确定语言，文件名应形如 app_zh_Hant.arb，或写 @@locale",
          )
          return None
        }
      }
  }
  Some({ source, tag, entries, })
}

///|
fn l10n_name_ends_with_tag(stem : String, tag : String) -> Bool {
  let chars = stem.to_array()
  for i, c in chars {
    if c == '_' {
      let suffix = stem[i + 1:].to_owned()
      let found : String? = Some(l10n_normalize_tag(suffix)) catch { _ => None }
      if found == Some(tag) {
        return true
      }
    }
  }
  false
}

///|
/// 消息的键：去掉 `@@` 全局属性和 `@key` 元数据，排序。同时检查每个 `@key` 都有对应的消息。
fn l10n_message_keys(arb : L10nArb, errors : Array[String]) -> Array[String] {
  let keys = []
  for key, value in arb.entries {
    if key.has_prefix("@@") {
      continue
    }
    if key.has_prefix("@") {
      let base = key[1:].to_owned()
      if !arb.entries.contains(base) {
        errors.push(
          "\{l10n_where(arb.source.path, key)}: 多余的元数据，没有对应的消息 \{base}",
        )
      }
      if !(value is Object(_)) {
        errors.push(
          "\{l10n_where(arb.source.path, key)}: 元数据应当是对象",
        )
      }
      continue
    }
    keys.push(key)
  }
  l10n_sort(keys)
  keys
}

///|
/// 检查一条消息的占位符：和模板的集合一致（`expected` 为空时是模板本身，占位符必须都已声明
/// 且都用到），plural 的参数是数值，select 的参数是 String。
fn l10n_check_usage(
  usages : Map[String, L10nUsage],
  params : Map[String, L10nParam],
  expected : Array[String]?,
  site : String,
  errors : Array[String],
) -> Unit {
  let used = usages.keys().collect()
  match expected {
    None => {
      for name in used {
        if !params.contains(name) {
          errors.push(
            "\{site}: 占位符 \{name} 没有在 @key 的 placeholders 里声明",
          )
        }
      }
      for name, _ in params {
        if !usages.contains(name) {
          errors.push(
            "\{site}: placeholders 声明了 \{name}，但消息里没有用到",
          )
        }
      }
    }
    Some(names) => {
      let missing = names.filter(name => !usages.contains(name))
      let extra = used.filter(name => !names.contains(name))
      if !missing.is_empty() || !extra.is_empty() {
        let parts = []
        if !missing.is_empty() {
          parts.push("缺少 \{missing.join("、")}")
        }
        if !extra.is_empty() {
          parts.push("多出 \{extra.join("、")}")
        }
        errors.push(
          "\{site}: 占位符与模板不一致（模板：\{names.join("、")}）：\{parts.join("，")}",
        )
      }
    }
  }
  for name, usage in usages {
    guard params.get(name) is Some(param) else { continue }
    if usage.plural && !(param.kind is (TInt | TDouble | TNum)) {
      errors.push(
        "\{site}: plural 的参数 \{name} 必须是 int、double 或 num，声明的类型是 \{l10n_kind_label(param.kind)}",
      )
    }
    if usage.select && !(param.kind is TString) {
      errors.push(
        "\{site}: select 的参数 \{name} 必须是 String，声明的类型是 \{l10n_kind_label(param.kind)}",
      )
    }
  }
}

///|
fn l10n_kind_label(kind : L10nKind) -> String {
  match kind {
    TString => "String"
    TInt => "int"
    TDouble => "double"
    TNum => "num"
    TDateTime => "DateTime"
  }
}

///|
fn[T] l10n_fail(errors : Array[String]) -> T raise {
  raise Failure(
    "ARB 有 \{errors.length()} 处问题：\n" +
    errors.map(e => "  " + e).join("\n"),
  )
}

///|
/// 检查全部 ARB 并生成源码。有任何问题都不生成，错误一次报全。
fn l10n_generate(
  sources : Array[L10nSource],
  config : L10nConfig,
) -> L10nOutput raise {
  let errors : Array[String] = []
  let arbs : Array[L10nArb] = []
  for source in sources {
    if l10n_read_arb(source, errors) is Some(arb) {
      arbs.push(arb)
    }
  }
  let mut found : L10nArb? = None
  for arb in arbs {
    if arb.source.file == config.template_arb_file {
      found = Some(arb)
    }
  }
  guard found is Some(template) else {
    if !sources.any(s => s.file == config.template_arb_file) {
      errors.push(
        "\{config.arb_dir}/\{config.template_arb_file}: 找不到模板 ARB 文件（template-arb-file）",
      )
    }
    l10n_fail(errors)
  }
  let by_tag : Map[String, L10nArb] = Map([])
  for arb in arbs {
    if by_tag.get(arb.tag) is Some(other) {
      errors.push(
        "\{arb.source.path}: 语言 \{arb.tag} 和 \{other.source.path} 重复",
      )
    } else {
      by_tag[arb.tag] = arb
    }
  }
  // 模板：声明全部键、占位符和类型。
  let template_keys = l10n_message_keys(template, errors)
  let messages : Map[String, L10nTemplateMessage] = Map([])
  for key in template_keys {
    let site = l10n_where(template.source.path, key)
    if l10n_identifier_problem(key) is Some(problem) {
      errors.push("\{site}: 键\{problem}，它要用作方法名")
      continue
    }
    if l10n_reserved_methods.contains(key) {
      errors.push("\{site}: 键和生成的方法 \{key} 重名")
      continue
    }
    guard template.entries[key] is String(text) else {
      errors.push("\{site}: 消息应当是字符串")
      continue
    }
    let meta = template.entries.get("@\{key}")
    if meta is None && config.required_resource_attributes {
      errors.push(
        "\{site}: 缺少 @\{key} 元数据（required-resource-attributes）",
      )
      continue
    }
    let before = errors.length()
    let (params, description) = l10n_parse_params(
      meta,
      "\{site}: @\{key}",
      errors,
    )
    // 元数据有问题时，占位符是否声明、是否用到没有意义，不再检查。
    let meta_ok = errors.length() == before
    let nodes = l10n_parse_message(text) catch {
      Failure(message) => {
        errors.push("\{site}: \{message}")
        continue
      }
      err => raise err
    }
    let usages : Map[String, L10nUsage] = Map([])
    l10n_collect_usage(nodes, usages)
    let by_name : Map[String, L10nParam] = Map([])
    for param in params {
      by_name[param.name] = param
    }
    if meta_ok {
      l10n_check_usage(usages, by_name, None, site, errors)
    }
    if errors.length() == before {
      messages[key] = {
        description,
        params,
        nodes,
        used: usages.keys().collect(),
      }
    }
  }
  // 其他语言：键、占位符集合和类型都要和模板一致。
  let fallback = config.untranslated_messages_file is Some(_)
  let parsed : Map[String, Map[String, (Array[L10nNode], Bool)]] = Map([])
  let untranslated : Map[String, Array[String]] = Map([])
  let mut missing_count = 0
  for arb in arbs {
    guard by_tag.get(arb.tag) is Some(owner) &&
      owner.source.path == arb.source.path else {
      continue
    }
    if arb.source.path == template.source.path {
      continue
    }
    let table : Map[String, (Array[L10nNode], Bool)] = Map([])
    parsed[arb.tag] = table
    for key in l10n_message_keys(arb, errors) {
      if !template_keys.contains(key) {
        errors.push(
          "\{l10n_where(arb.source.path, key)}: 多余的键，模板 \{template.source.file} 里没有",
        )
      }
    }
    for key in template_keys {
      guard messages.get(key) is Some(message) else { continue }
      let site = l10n_where(arb.source.path, key)
      match arb.entries.get(key) {
        None =>
          if fallback {
            table[key] = (message.nodes, true)
            missing_count += 1
            if !untranslated.contains(arb.tag) {
              untranslated[arb.tag] = []
            }
            untranslated[arb.tag].push(key)
          } else {
            errors.push(
              "\{site}: 缺少翻译（模板 \{template.source.file} 有这个键）",
            )
          }
        Some(String(text)) => {
          let nodes = l10n_parse_message(text) catch {
            Failure(detail) => {
              errors.push("\{site}: \{detail}")
              continue
            }
            err => raise err
          }
          let usages : Map[String, L10nUsage] = Map([])
          l10n_collect_usage(nodes, usages)
          let by_name : Map[String, L10nParam] = Map([])
          for param in message.params {
            by_name[param.name] = param
          }
          l10n_check_usage(usages, by_name, Some(message.used), site, errors)
          table[key] = (nodes, false)
        }
        Some(_) => errors.push("\{site}: 消息应当是字符串")
      }
    }
  }
  // 生成顺序：preferred-supported-locales，然后模板语言，其余按标签排序。
  let order : Array[String] = []
  for text in config.preferred_supported_locales {
    let tag = l10n_normalize_tag(text) catch {
      Failure(message) => {
        errors.push("preferred-supported-locales: \{message}")
        continue
      }
      err => raise err
    }
    if !by_tag.contains(tag) {
      errors.push(
        "preferred-supported-locales: \{tag} 没有对应的 ARB 文件",
      )
    } else if !order.contains(tag) {
      order.push(tag)
    }
  }
  if !order.contains(template.tag) {
    order.push(template.tag)
  }
  let rest = by_tag.keys().filter(tag => !order.contains(tag)).collect()
  l10n_sort(rest)
  order.append(rest)
  if !errors.is_empty() {
    l10n_fail(errors)
  }
  let locales = order.map(tag => {
    tag,
    variant: l10n_variant_name(tag),
    constant: l10n_constant_name(tag),
  })
  let generated = []
  for key in template_keys {
    let message = messages[key]
    let texts = locales.map(locale => {
      if locale.tag == template.tag {
        (message.nodes, false)
      } else {
        parsed[locale.tag][key]
      }
    })
    generated.push({
      key,
      description: message.description,
      params: message.params,
      texts,
    })
  }
  let template_locale = locales
    .iter()
    .find_first(l => l.tag == template.tag)
    .unwrap()
  let code = l10n_render(
    config.output_class,
    config.header,
    template.source.file,
    template_locale,
    locales,
    generated,
  )
  let report = if config.untranslated_messages_file is Some(_) {
    let object : Map[String, Json] = Map([])
    let tags = untranslated.keys().collect()
    l10n_sort(tags)
    for tag in tags {
      object[tag] = Json::array(untranslated[tag].map(key => Json::string(key)))
    }
    Some(Json::object(object).stringify(indent=2) + "\n")
  } else {
    None
  }
  {
    code,
    untranslated: report,
    locales: order,
    message_count: template_keys.length(),
    missing_count,
  }
}
