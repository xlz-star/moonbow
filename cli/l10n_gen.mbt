// 由已检查的消息生成 MoonBit 源码。输出直接按 `moon fmt` 的形态排版：长度以 UTF-8 字节计，
// 超过 80 的 `分支 => 字符串` 在 `=>` 后换行，签名超过 81 时参数逐行写（换行的规则见各发射函数）。
// 生成器不依赖 `moon fmt` 是否可用，输出只取决于输入。

///|
priv enum L10nKind {
  TString
  TInt
  TDouble
  TNum
  TDateTime
}

///|
priv enum L10nFormat {
  FmtPlain
  /// 小数位数
  FmtDecimal(Int32?)
  FmtPercent(Int32?)
  /// 货币代码、是否窄符号、小数位数
  FmtCurrency(String, Bool, Int32?)
  /// 日期样式：full、long、medium、short
  FmtDateStyle(String)
  /// ICU 骨架
  FmtSkeleton(String)
  /// CLDR 模式
  FmtPattern(String)
}

///|
priv struct L10nParam {
  name : String
  kind : L10nKind
  format : L10nFormat
}

///|
priv struct L10nLocale {
  /// 规范标签，如 zh-Hant
  tag : String
  /// 枚举变体名，如 ZhHant
  variant : String
  /// 语言常量名，如 l10n_locale_zh_hant
  constant : String
}

///|
priv struct L10nMessage {
  key : String
  description : String?
  params : Array[L10nParam]
  /// 与语言顺序一一对应；第二项为真表示这种语言缺译，用模板的消息
  texts : Array[(Array[L10nNode], Bool)]
}

///|
/// 一条消息在某种语言下的表达式。
priv enum L10nExpr {
  /// 完整的字符串字面量（含引号）
  Lit(String)
  /// 被匹配的表达式，各分支
  Match(String, Array[(String, L10nExpr)])
  /// 先写的 let 绑定，最后的字符串字面量
  Block(Array[(String, L10nExpr)], String)
}

///|
priv struct L10nCompile {
  /// 这条消息用哪个语言常量做复数和格式化
  locale : String
  params : Map[String, L10nParam]
  mut counter : Int32
}

///|
fn l10n_width(text : String) -> Int32 {
  let mut n = 0
  for c in text {
    let code = c.to_int()
    n += if code < 0x80 {
      1
    } else if code < 0x800 {
      2
    } else if code < 0x10000 {
      3
    } else {
      4
    }
  }
  n
}

///|
fn l10n_spaces(n : Int32) -> String {
  " ".repeat(n)
}

///|
fn l10n_hex_digit(n : Int32) -> Char {
  (if n < 10 { 48 + n } else { 87 + n }).unsafe_to_char()
}

///|
/// 写进 MoonBit 字符串字面量的文字。
fn l10n_escape(text : String) -> String {
  let buffer = StringBuilder()
  for c in text {
    match c {
      '\\' => buffer.write_string("\\\\")
      '"' => buffer.write_string("\\\"")
      '\n' => buffer.write_string("\\n")
      '\r' => buffer.write_string("\\r")
      '\t' => buffer.write_string("\\t")
      _ => {
        let code = c.to_int()
        if code < 0x20 || code == 0x7f {
          buffer.write_string("\\u{")
          buffer.write_char(l10n_hex_digit(code / 16))
          buffer.write_char(l10n_hex_digit(code % 16))
          buffer.write_char('}')
        } else {
          buffer.write_char(c)
        }
      }
    }
  }
  buffer.to_string()
}

///|
fn l10n_type_name(kind : L10nKind) -> String {
  match kind {
    TString => "String"
    TInt => "Int32"
    TDouble | TNum => "Double"
    TDateTime => "@i18n.DateTime"
  }
}

///|
fn l10n_digits_options(digits : Int32?) -> String {
  match digits {
    Some(n) => ", min_fraction=\{n}, max_fraction=\{n}"
    None => ""
  }
}

///|
/// 占位符显示成文字的表达式。`pound` 为真时是 plural 里的 `#`：没有写格式的数字按语言的
/// 小数格式显示，普通的 `{count}` 不写格式时直接转成字符串（和 Flutter 一致）。
fn l10n_value_expr(param : L10nParam, locale : String, pound : Bool) -> String {
  let name = param.name
  let format = match (param.format, pound) {
    (FmtPlain, true) => FmtDecimal(None)
    (format, _) => format
  }
  match format {
    FmtPlain => name
    FmtDateStyle(style) =>
      "@i18n.format_date(\{locale}, \{name}, style=\{l10n_title_case(style)})"
    FmtSkeleton(skeleton) =>
      "l10n_skeleton(\{locale}, \{name}, \"\{l10n_escape(skeleton)}\")"
    FmtPattern(pattern) =>
      "l10n_pattern(\{locale}, \{name}, \"\{l10n_escape(pattern)}\")"
    _ => {
      let maker = match format {
        FmtDecimal(digits) =>
          "@i18n.NumberFormat::decimal(\{locale}\{l10n_digits_options(digits)})"
        FmtPercent(digits) =>
          "@i18n.NumberFormat::percent(\{locale}\{l10n_digits_options(digits)})"
        FmtCurrency(code, narrow, digits) => {
          let display = if narrow { ", display=NarrowSymbol" } else { "" }
          "@i18n.NumberFormat::currency(\{locale}, \"\{code}\"\{display}\{l10n_digits_options(digits)})"
        }
        _ => name
      }
      match param.kind {
        TInt => "\{maker}.format_int(\{name}.to_int64())"
        _ => "\{maker}.format(\{name})"
      }
    }
  }
}

///|
fn L10nCompile::fresh(self : L10nCompile) -> String {
  let name = "p\{self.counter}"
  self.counter += 1
  if self.params.contains(name) {
    self.fresh()
  } else {
    name
  }
}

///|
fn L10nCompile::nodes(
  self : L10nCompile,
  nodes : Array[L10nNode],
  pound : L10nParam?,
) -> L10nExpr {
  if nodes.length() == 1 &&
    (nodes[0] is Plural(_, _) || nodes[0] is Select(_, _)) {
    return self.complex(nodes[0])
  }
  let lets : Array[(String, L10nExpr)] = []
  let literal = StringBuilder()
  for node in nodes {
    match node {
      Text(text) => literal.write_string(l10n_escape(text))
      Arg(name) => {
        literal.write_string("\\{")
        literal.write_string(
          l10n_value_expr(self.params[name], self.locale, false),
        )
        literal.write_string("}")
      }
      Pound => {
        // 解析保证 `#` 只出现在 plural 分支里。
        let param = pound.unwrap()
        literal.write_string("\\{")
        literal.write_string(l10n_value_expr(param, self.locale, true))
        literal.write_string("}")
      }
      Plural(_, _) | Select(_, _) => {
        let name = self.fresh()
        lets.push((name, self.complex(node)))
        literal.write_string("\\{\{name}}")
      }
    }
  }
  let text = "\"\{literal.to_string()}\""
  if lets.is_empty() {
    Lit(text)
  } else {
    Block(lets, text)
  }
}

///|
fn L10nCompile::complex(self : L10nCompile, node : L10nNode) -> L10nExpr {
  match node {
    Plural(name, cases) => {
      let param = self.params[name]
      let explicit : Array[(Int32, L10nExpr)] = []
      let categories : Map[String, L10nExpr] = Map([])
      let mut other = Lit("\"\"")
      for case in cases {
        let expr = self.nodes(case.body, Some(param))
        match case.selector {
          Exact(n) => explicit.push((n, expr))
          Category("other") => other = expr
          Category(category) => categories[category] = expr
        }
      }
      let arms = []
      for category in ["zero", "one", "two", "few", "many"] {
        if categories.get(category) is Some(expr) {
          let variant = match category {
            "zero" => "Zero"
            "one" => "One"
            "two" => "Two"
            "few" => "Few"
            _ => "Many"
          }
          arms.push((variant, expr))
        }
      }
      let inner = if arms.is_empty() {
        other
      } else {
        arms.push(("_", other))
        let function = if param.kind is TInt {
          "@i18n.cardinal"
        } else {
          "@i18n.cardinal_double"
        }
        Match("\{function}(\{self.locale}, \{name})", arms)
      }
      if explicit.is_empty() {
        inner
      } else {
        let arms = explicit.map(item => {
          let (n, expr) = item
          (if param.kind is TInt { "\{n}" } else { "\{n}.0" }, expr)
        })
        arms.push(("_", inner))
        Match(name, arms)
      }
    }
    Select(name, cases) => {
      let arms = []
      let mut other = Lit("\"\"")
      for case in cases {
        let expr = self.nodes(case.body, None)
        if case.key == "other" {
          other = expr
        } else {
          arms.push(("\"\{l10n_escape(case.key)}\"", expr))
        }
      }
      if arms.is_empty() {
        other
      } else {
        arms.push(("_", other))
        Match(name, arms)
      }
    }
    _ => self.nodes([node], None)
  }
}

///|
/// `match 表达式 {`：整行超过 80 字节时，表达式另起一行缩进两格，` {` 跟在它后面。
fn l10n_emit_match_head(
  out : StringBuilder,
  indent : Int32,
  prefix : String,
  scrutinee : String,
) -> Unit {
  let pad = l10n_spaces(indent)
  let line = "\{pad}\{prefix}match \{scrutinee} {"
  if l10n_width(line) > 80 {
    out.write_string("\{pad}\{prefix}match\n\{pad}  \{scrutinee} {\n")
  } else {
    out.write_string("\{line}\n")
  }
}

///|
fn l10n_emit_match(
  out : StringBuilder,
  indent : Int32,
  scrutinee : String,
  arms : Array[(String, L10nExpr)],
) -> Unit {
  l10n_emit_match_head(out, indent, "", scrutinee)
  for arm in arms {
    l10n_emit_arm(out, indent + 2, arm.0, arm.1)
  }
  out.write_string("\{l10n_spaces(indent)}}\n")
}

///|
/// `let 名字 = 表达式`：字符串不换行，match 接在 `=` 之后，块先写它的 let。
fn l10n_emit_let(
  out : StringBuilder,
  indent : Int32,
  name : String,
  expr : L10nExpr,
) -> Unit {
  match expr {
    Lit(text) =>
      out.write_string("\{l10n_spaces(indent)}let \{name} = \{text}\n")
    Match(scrutinee, arms) => {
      l10n_emit_match_head(out, indent, "let \{name} = ", scrutinee)
      for arm in arms {
        l10n_emit_arm(out, indent + 2, arm.0, arm.1)
      }
      out.write_string("\{l10n_spaces(indent)}}\n")
    }
    Block(lets, text) => {
      for item in lets {
        l10n_emit_let(out, indent, item.0, item.1)
      }
      l10n_emit_let(out, indent, name, Lit(text))
    }
  }
}

///|
/// `模式 => 表达式`。字符串超过 80 字节时在 `=>` 后换行；match 总是换行缩进；块用花括号。
fn l10n_emit_arm(
  out : StringBuilder,
  indent : Int32,
  pattern : String,
  expr : L10nExpr,
) -> Unit {
  let pad = l10n_spaces(indent)
  match expr {
    Lit(text) => {
      let line = "\{pad}\{pattern} => \{text}"
      if l10n_width(line) > 80 {
        out.write_string("\{pad}\{pattern} =>\n\{pad}  \{text}\n")
      } else {
        out.write_string("\{line}\n")
      }
    }
    Match(scrutinee, arms) => {
      out.write_string("\{pad}\{pattern} =>\n")
      l10n_emit_match(out, indent + 2, scrutinee, arms)
    }
    Block(lets, text) => {
      out.write_string("\{pad}\{pattern} => {\n")
      for item in lets {
        l10n_emit_let(out, indent + 2, item.0, item.1)
      }
      out.write_string("\{l10n_spaces(indent + 2)}\{text}\n")
      out.write_string("\{pad}}\n")
    }
  }
}

///|
fn l10n_emit_doc(out : StringBuilder, text : String) -> Unit {
  for line in text.split("\n") {
    let line = line.trim_end()
    if line.is_empty() {
      out.write_string("///\n")
    } else {
      out.write_string("/// \{line}\n")
    }
  }
}

///|
/// 函数签名：不超过 81 列（含结尾的 ` {`）写一行，否则每个参数一行。
fn l10n_emit_signature(
  out : StringBuilder,
  name : String,
  params : Array[String],
  result : String,
) -> Unit {
  let line = "pub fn \{name}(\{params.join(", ")}) -> \{result} {"
  if l10n_width(line) <= 81 {
    out.write_string("\{line}\n")
  } else {
    out.write_string("pub fn \{name}(\n")
    for param in params {
      out.write_string("  \{param},\n")
    }
    out.write_string(") -> \{result} {\n")
  }
}

///|
fn l10n_uses_format(
  message : L10nMessage,
  wanted : (L10nFormat) -> Bool,
) -> Bool {
  message.params.any(param => wanted(param.format))
}

///|
/// 生成完整的 `.mbt` 源码。`locales` 已按生成顺序排好，第一项是默认语言；`template` 是模板的
/// 语言；`messages` 已按键排序。
fn l10n_render(
  class : String,
  header : String?,
  template_file : String,
  template : L10nLocale,
  locales : Array[L10nLocale],
  messages : Array[L10nMessage],
) -> String {
  let out = StringBuilder()
  if header is Some(text) {
    for line in text.split("\n") {
      let line = line.trim_end()
      out.write_string(if line.is_empty() { "//\n" } else { "// \{line}\n" })
    }
  }
  out.write_string(
    "// 由 mb gen-l10n 生成，不要手改。修改 ARB 后重新运行 mb gen-l10n。\n",
  )
  out.write_string(
    "// 模板：\{template_file}；语言：\{locales.map(l => l.tag).join("、")}\n",
  )
  out.write_string("\n///|\n")
  l10n_emit_doc(
    out, "生成的本地化文字：每个变体是一种语言，每条消息是一个方法。",
  )
  out.write_string("#derive(Eq, Hash, @debug.Debug)\n")
  out.write_string("pub(all) enum \{class} {\n")
  for locale in locales {
    out.write_string("  \{locale.variant}\n")
  }
  out.write_string("}\n")
  for locale in locales {
    out.write_string(
      "\n///|\nlet \{locale.constant} : @i18n.Locale = @i18n.Locale::of(\"\{locale.tag}\")\n",
    )
  }
  out.write_string("\n///|\n")
  l10n_emit_doc(out, "这种语言的语言区域。")
  l10n_emit_signature(out, "\{class}::locale", ["self : Self"], "@i18n.Locale")
  out.write_string("  match self {\n")
  for locale in locales {
    l10n_emit_arm(out, 4, locale.variant, Lit(locale.constant))
  }
  out.write_string("  }\n}\n")
  out.write_string("\n///|\n")
  l10n_emit_doc(
    out, "支持的语言，第一项是没有匹配时用的默认语言。",
  )
  l10n_emit_signature(
    out,
    "\{class}::supported_locales",
    [],
    "Array[@i18n.Locale]",
  )
  out.write_string("  let locales : Array[@i18n.Locale] = []\n")
  for locale in locales {
    out.write_string("  locales.push(\{locale.constant})\n")
  }
  out.write_string("  locales\n}\n")
  out.write_string("\n///|\n")
  l10n_emit_doc(
    out, "按 `@i18n.resolve_locale` 的规则从支持的语言里选一种，没有匹配时用默认语言。",
  )
  if locales.length() == 1 {
    l10n_emit_signature(out, "\{class}::resolve", ["_ : @i18n.Locale"], "Self")
    out.write_string("  \{locales[0].variant}\n}\n")
  } else {
    l10n_emit_signature(
      out,
      "\{class}::resolve",
      ["locale : @i18n.Locale"],
      "Self",
    )
    out.write_string("  let supported = \{class}::supported_locales()\n")
    out.write_string(
      "  let resolved = @i18n.resolve_locale([locale], supported, supported[0])\n",
    )
    out.write_string("  match supported.search(resolved) {\n")
    for i, locale in locales {
      if i > 0 {
        out.write_string("    Some(\{i}) => \{locale.variant}\n")
      }
    }
    out.write_string("    _ => \{locales[0].variant}\n  }\n}\n")
  }
  let skeletons = messages.any(m => {
    l10n_uses_format(m, f => f is FmtSkeleton(_))
  })
  let patterns = messages.any(m => l10n_uses_format(m, f => f is FmtPattern(_)))
  if skeletons {
    out.write_string(l10n_skeleton_helper)
  }
  if patterns {
    out.write_string(l10n_pattern_helper)
  }
  for message in messages {
    out.write_string("\n///|\n")
    if message.description is Some(text) {
      l10n_emit_doc(out, text)
    }
    let params = ["self : Self"]
    for param in message.params {
      params.push("\{param.name} : \{l10n_type_name(param.kind)}")
    }
    l10n_emit_signature(out, "\{class}::\{message.key}", params, "String")
    out.write_string("  match self {\n")
    let by_name : Map[String, L10nParam] = Map([])
    for param in message.params {
      by_name[param.name] = param
    }
    for i, locale in locales {
      let (nodes, fallback) = message.texts[i]
      let compile : L10nCompile = {
        locale: if fallback {
          template.constant
        } else {
          locale.constant
        },
        params: by_name,
        counter: 0,
      }
      l10n_emit_arm(out, 4, locale.variant, compile.nodes(nodes, None))
    }
    out.write_string("  }\n}\n")
  }
  out.to_string()
}

///|
let l10n_skeleton_helper : String =
  #|
  #|///|
  #|fn l10n_skeleton(
  #|  locale : @i18n.Locale,
  #|  value : @i18n.DateTime,
  #|  skeleton : String,
  #|) -> String {
  #|  @i18n.format_skeleton(locale, value, skeleton) catch {
  #|    error => abort("日期骨架 \{skeleton} 无法格式化：\{error}")
  #|  }
  #|}
  #|

///|
let l10n_pattern_helper : String =
  #|
  #|///|
  #|fn l10n_pattern(
  #|  locale : @i18n.Locale,
  #|  value : @i18n.DateTime,
  #|  pattern : String,
  #|) -> String {
  #|  @i18n.format_pattern(locale, value, pattern) catch {
  #|    error => abort("日期模式 \{pattern} 无法格式化：\{error}")
  #|  }
  #|}
  #|
