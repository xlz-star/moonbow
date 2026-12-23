// ARB 消息的 ICU MessageFormat 子集：`{name}`、plural、select、嵌套、plural 里的 `#`，
// 以及单引号转义。解析只产生语法树，类型检查和代码生成在别处。

///|
/// 消息语法树。`#` 只在 plural 分支的直接内容里表示数字，其余位置是普通文字。
priv enum L10nNode {
  Text(String)
  Arg(String)
  Pound
  Plural(String, Array[L10nPluralCase])
  Select(String, Array[L10nSelectCase])
}

///|
priv enum L10nSelector {
  /// `=0`、`=1`
  Exact(Int32)
  /// `zero`、`one`、`two`、`few`、`many`、`other`
  Category(String)
}

///|
priv struct L10nPluralCase {
  selector : L10nSelector
  body : Array[L10nNode]
}

///|
priv struct L10nSelectCase {
  key : String
  body : Array[L10nNode]
}

///|
/// 一个占位符在消息里的用法：作 plural 的参数、作 select 的参数（直接显示不需要记录）。
priv struct L10nUsage {
  mut plural : Bool
  mut select : Bool
}

///|
let l10n_plural_categories : Array[String] = [
  "zero", "one", "two", "few", "many", "other",
]

///|
priv struct L10nParser {
  chars : Array[Char]
  mut pos : Int32
}

///|
fn l10n_is_space(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn l10n_is_name_start(c : Char) -> Bool {
  c.is_ascii_alphabetic() || c == '_'
}

///|
fn l10n_is_name_char(c : Char) -> Bool {
  l10n_is_name_start(c) || c.is_ascii_digit()
}

///|
/// 错误里的位置是字符序号，从 1 起。
fn[T] L10nParser::fail(
  self : L10nParser,
  at : Int32,
  message : String,
) -> T raise {
  ignore(self)
  raise Failure("第 \{at + 1} 个字符：\{message}")
}

///|
fn L10nParser::skip_space(self : L10nParser) -> Unit {
  while self.pos < self.chars.length() && l10n_is_space(self.chars[self.pos]) {
    self.pos += 1
  }
}

///|
fn L10nParser::peek(self : L10nParser) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn L10nParser::name(self : L10nParser, what : String) -> String raise {
  let start = self.pos
  guard self.peek() is Some(c) && l10n_is_name_start(c) else {
    self.fail(
      start,
      "缺少\{what}（字母或下划线开头，由字母、数字、下划线组成）",
    )
  }
  let buffer = StringBuilder()
  while self.pos < self.chars.length() &&
        l10n_is_name_char(self.chars[self.pos]) {
    buffer.write_char(self.chars[self.pos])
    self.pos += 1
  }
  buffer.to_string()
}

///|
/// 引号：`''` 是一个单引号；`'` 紧跟 `{`、`}`（plural 里还有 `#`）时开始一段原样文字，到下一个
/// 单引号结束，段内的 `''` 仍是一个单引号；其他位置的单引号就是单引号。
fn L10nParser::quote(
  self : L10nParser,
  buffer : StringBuilder,
  plural : Bool,
) -> Unit raise {
  let start = self.pos
  let next = if start + 1 < self.chars.length() {
    Some(self.chars[start + 1])
  } else {
    None
  }
  match next {
    Some('\'') => {
      buffer.write_char('\'')
      self.pos += 2
    }
    Some('{') | Some('}') => self.quoted(buffer)
    Some('#') if plural => self.quoted(buffer)
    _ => {
      buffer.write_char('\'')
      self.pos += 1
    }
  }
}

///|
fn L10nParser::quoted(self : L10nParser, buffer : StringBuilder) -> Unit raise {
  let start = self.pos
  self.pos += 1
  while true {
    guard self.pos < self.chars.length() else {
      self.fail(start, "单引号没有闭合")
    }
    let c = self.chars[self.pos]
    if c != '\'' {
      buffer.write_char(c)
      self.pos += 1
    } else if self.pos + 1 < self.chars.length() &&
      self.chars[self.pos + 1] == '\'' {
      buffer.write_char('\'')
      self.pos += 2
    } else {
      self.pos += 1
      break
    }
  }
}

///|
/// 解析一段消息。`nested` 为真时在遇到 `}` 处停下，由调用者消费；`plural` 为真时 `#` 是数字。
fn L10nParser::nodes(
  self : L10nParser,
  plural~ : Bool,
  nested~ : Bool,
) -> Array[L10nNode] raise {
  let nodes : Array[L10nNode] = []
  let buffer = StringBuilder()
  let mut has_text = false
  let flush = () => {
    if has_text {
      nodes.push(Text(buffer.to_string()))
      buffer.reset()
      has_text = false
    }
  }
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '}' {
      if nested {
        break
      }
      self.fail(self.pos, "多余的 }")
    } else if c == '{' {
      flush()
      let open = self.pos
      self.pos += 1
      nodes.push(self.argument(open))
    } else if c == '#' && plural {
      flush()
      nodes.push(Pound)
      self.pos += 1
    } else if c == '\'' {
      self.quote(buffer, plural)
      has_text = true
    } else {
      buffer.write_char(c)
      has_text = true
      self.pos += 1
    }
  }
  flush()
  nodes
}

///|
/// `{` 之后：`name}` 或 `name, plural|select, 分支...}`。
fn L10nParser::argument(self : L10nParser, open : Int32) -> L10nNode raise {
  self.skip_space()
  let name = self.name("参数名")
  self.skip_space()
  match self.peek() {
    Some('}') => {
      self.pos += 1
      Arg(name)
    }
    Some(',') => {
      self.pos += 1
      self.skip_space()
      let kind_at = self.pos
      let kind = self.name("参数类型")
      if kind != "plural" && kind != "select" {
        self.fail(
          kind_at,
          "不支持 \{kind}，只支持 plural 和 select（数字和日期的格式写在 ARB 的 placeholders 里）",
        )
      }
      self.skip_space()
      guard self.peek() is Some(',') else {
        self.fail(self.pos, "\{kind} 之后应为 ,")
      }
      self.pos += 1
      let plural = kind == "plural"
      let cases = self.cases(plural, open)
      if plural {
        self.plural_node(name, cases, open)
      } else {
        self.select_node(name, cases, open)
      }
    }
    _ => self.fail(self.pos, "参数 \{name} 之后应为 } 或 ,")
  }
}

///|
/// 分支：`选择符 { 消息 }` 重复，直到参数的结束 `}`（已消费）。
fn L10nParser::cases(
  self : L10nParser,
  plural : Bool,
  open : Int32,
) -> Array[(String, Int32, Array[L10nNode])] raise {
  let cases = []
  while true {
    self.skip_space()
    guard self.peek() is Some(c) else {
      self.fail(open, "参数缺少结尾的 }")
    }
    if c == '}' {
      self.pos += 1
      break
    }
    let at = self.pos
    let selector = StringBuilder()
    while self.pos < self.chars.length() &&
          !l10n_is_space(self.chars[self.pos]) &&
          self.chars[self.pos] != '{' &&
          self.chars[self.pos] != '}' {
      selector.write_char(self.chars[self.pos])
      self.pos += 1
    }
    let selector = selector.to_string()
    if selector.is_empty() {
      self.fail(at, "缺少分支名")
    }
    if plural && selector.has_prefix("offset:") {
      self.fail(at, "不支持 plural 的 offset")
    }
    self.skip_space()
    guard self.peek() is Some('{') else {
      self.fail(self.pos, "分支 \{selector} 之后应为 {")
    }
    self.pos += 1
    let body = self.nodes(plural~, nested=true)
    guard self.peek() is Some('}') else {
      self.fail(at, "分支 \{selector} 缺少结尾的 }")
    }
    self.pos += 1
    cases.push((selector, at, body))
  }
  cases
}

///|
fn L10nParser::plural_node(
  self : L10nParser,
  name : String,
  cases : Array[(String, Int32, Array[L10nNode])],
  open : Int32,
) -> L10nNode raise {
  let out = []
  let seen : Map[String, Bool] = Map([])
  for case in cases {
    let (selector, at, body) = case
    let parsed = if selector.has_prefix("=") {
      let digits = selector[1:].to_owned()
      let value = if digits.is_empty() ||
        !digits.iter().all(c => c.is_ascii_digit()) {
        self.fail(at, "\{selector} 不是 =整数 的写法")
      } else {
        @string.parse_int(digits) catch {
          _ => self.fail(at, "\{selector} 的数字太大")
        }
      }
      Exact(value)
    } else if l10n_plural_categories.contains(selector) {
      Category(selector)
    } else {
      self.fail(
        at,
        "非法的复数类别 \{selector}，可用 =数字、zero、one、two、few、many、other",
      )
    }
    let key = match parsed {
      Exact(n) => "=\{n}"
      Category(c) => c
    }
    if seen.contains(key) {
      self.fail(at, "plural 分支 \{key} 重复")
    }
    seen[key] = true
    out.push({ selector: parsed, body, })
  }
  if !seen.contains("other") {
    self.fail(open, "plural 缺少 other 分支")
  }
  Plural(name, out)
}

///|
fn L10nParser::select_node(
  self : L10nParser,
  name : String,
  cases : Array[(String, Int32, Array[L10nNode])],
  open : Int32,
) -> L10nNode raise {
  let out = []
  let seen : Map[String, Bool] = Map([])
  for case in cases {
    let (key, at, body) = case
    if key.has_prefix("=") {
      self.fail(at, "select 的分支名不能以 = 开头：\{key}")
    }
    if seen.contains(key) {
      self.fail(at, "select 分支 \{key} 重复")
    }
    seen[key] = true
    out.push({ key, body, })
  }
  if !seen.contains("other") {
    self.fail(open, "select 缺少 other 分支")
  }
  Select(name, out)
}

///|
/// 解析一条消息。语法错误抛 `Failure`，信息以“第 N 个字符”开头。
fn l10n_parse_message(text : String) -> Array[L10nNode] raise {
  let parser : L10nParser = { chars: text.to_array(), pos: 0, }
  parser.nodes(plural=false, nested=false)
}

///|
fn l10n_usage_of(usages : Map[String, L10nUsage], name : String) -> L10nUsage {
  match usages.get(name) {
    Some(usage) => usage
    None => {
      let usage = { plural: false, select: false, }
      usages[name] = usage
      usage
    }
  }
}

///|
/// 收集消息用到的全部占位符，顺序是第一次出现的顺序。
fn l10n_collect_usage(
  nodes : Array[L10nNode],
  usages : Map[String, L10nUsage],
) -> Unit {
  for node in nodes {
    match node {
      Text(_) | Pound => ()
      Arg(name) => ignore(l10n_usage_of(usages, name))
      Plural(name, cases) => {
        l10n_usage_of(usages, name).plural = true
        for case in cases {
          l10n_collect_usage(case.body, usages)
        }
      }
      Select(name, cases) => {
        l10n_usage_of(usages, name).select = true
        for case in cases {
          l10n_collect_usage(case.body, usages)
        }
      }
    }
  }
}
