///|
fn dump_selector(selector : L10nSelector) -> String {
  match selector {
    Exact(n) => "=\{n}"
    Category(name) => name
  }
}

///|
fn dump_node(node : L10nNode) -> String {
  match node {
    Text(text) => Json::string(text).stringify()
    Arg(name) => "{\{name}}"
    Pound => "#"
    Plural(name, cases) => {
      let items = cases.map(c => {
        "\{dump_selector(c.selector)}:[\{dump_nodes(c.body)}]"
      })
      "plural(\{name}; \{items.join("; ")})"
    }
    Select(name, cases) => {
      let items = cases.map(c => "\{c.key}:[\{dump_nodes(c.body)}]")
      "select(\{name}; \{items.join("; ")})"
    }
  }
}

///|
fn dump_nodes(nodes : Array[L10nNode]) -> String {
  nodes.map(dump_node).join(" ")
}

///|
fn parse_ok(text : String) -> String raise {
  dump_nodes(l10n_parse_message(text))
}

///|
fn parse_error(text : String) -> String {
  try {
    ignore(l10n_parse_message(text))
    "没有错误"
  } catch {
    Failure(message) => message
    err => "\{err}"
  }
}

///|
test "ICU：文字和简单参数" {
  inspect(parse_ok(""), content="")
  inspect(parse_ok("你好"), content="\"你好\"")
  inspect(
    parse_ok("Hello, {name}! {  count }"),
    content="\"Hello, \" {name} \"! \" {count}",
  )
  // 单个 # 和单独的反斜杠、引号都是普通文字
  inspect(parse_ok("a # b \\ \"c\""), content="\"a # b \\\\ \\\"c\\\"\"")
}

///|
test "ICU：plural 的 =N、类别、# 和空白" {
  inspect(
    parse_ok("{count, plural, =0{none} one{# item} other{# items}}"),
    content="plural(count; =0:[\"none\"]; one:[# \" item\"]; other:[# \" items\"])",
  )
  inspect(
    parse_ok("{ n ,plural, zero { z } two{b}few{c}many{d} =12{e} other{x}}"),
    content="plural(n; zero:[\" z \"]; two:[\"b\"]; few:[\"c\"]; many:[\"d\"]; =12:[\"e\"]; other:[\"x\"])",
  )
  // 分支体里还能有参数和文字
  inspect(
    parse_ok("{n, plural, other{{n} 个，共 {total}}}"),
    content="plural(n; other:[{n} \" 个，共 \" {total}])",
  )
}

///|
test "ICU：select 和嵌套" {
  inspect(
    parse_ok("{g, select, male{He} female{She} other{They}}"),
    content="select(g; male:[\"He\"]; female:[\"She\"]; other:[\"They\"])",
  )
  inspect(
    parse_ok(
      "{g, select, a{{n, plural, one{# x} other{# xs}} for {who}} other{-}}",
    ),
    content="select(g; a:[plural(n; one:[# \" x\"]; other:[# \" xs\"]) \" for \" {who}]; other:[\"-\"])",
  )
  // plural 里嵌 plural：# 属于最内层的 plural
  inspect(
    parse_ok("{a, plural, other{{b, plural, other{#}} #}}"),
    content="plural(a; other:[plural(b; other:[#]) \" \" #])",
  )
}

///|
test "ICU：# 只在 plural 分支的直接内容里是数字" {
  inspect(parse_ok("# 号"), content="\"# 号\"")
  inspect(
    parse_ok("{n, plural, other{{g, select, a{# a} other{#}}}}"),
    content="plural(n; other:[select(g; a:[\"# a\"]; other:[\"#\"])])",
  )
}

///|
test "ICU：单引号转义" {
  // '' 是一个单引号
  inspect(parse_ok("It''s"), content="\"It's\"")
  // ' 紧跟 { 或 } 开始原样文字，到下一个 ' 结束
  inspect(parse_ok("'{'name'}'"), content="\"{name}\"")
  inspect(parse_ok("a '{b}' c"), content="\"a {b} c\"")
  // 其他位置的单引号就是单引号
  inspect(parse_ok("don't {x}"), content="\"don't \" {x}")
  inspect(parse_ok("'x"), content="\"'x\"")
  // 引号段里的 '' 仍是一个单引号
  inspect(parse_ok("'{it''s}'"), content="\"{it's}\"")
  // plural 里 '#' 也能转义，其他地方 '#' 不特殊
  inspect(
    parse_ok("{n, plural, other{'#' is #}}"),
    content="plural(n; other:[\"# is \" #])",
  )
  inspect(parse_ok("'#' x"), content="\"'#' x\"")
  // 引号段可以跨过分支结束符
  inspect(
    parse_ok("{n, plural, other{'}'}}"),
    content="plural(n; other:[\"}\"])",
  )
}

///|
test "ICU：语法错误带字符位置" {
  inspect(parse_error("a }"), content="第 3 个字符：多余的 }")
  inspect(
    parse_error("{"),
    content="第 2 个字符：缺少参数名（字母或下划线开头，由字母、数字、下划线组成）",
  )
  inspect(
    parse_error("{a"),
    content="第 3 个字符：参数 a 之后应为 } 或 ,",
  )
  inspect(
    parse_error("{1}"),
    content="第 2 个字符：缺少参数名（字母或下划线开头，由字母、数字、下划线组成）",
  )
  inspect(
    parse_error("x {a b}"),
    content="第 6 个字符：参数 a 之后应为 } 或 ,",
  )
  inspect(
    parse_error("{a, plural"),
    content="第 11 个字符：plural 之后应为 ,",
  )
  inspect(
    parse_error("{a, plural, one{x}"),
    content="第 1 个字符：参数缺少结尾的 }",
  )
  inspect(
    parse_error("{a, plural, other{x"),
    content="第 13 个字符：分支 other 缺少结尾的 }",
  )
  inspect(
    parse_error("{a, plural, other x}"),
    content="第 19 个字符：分支 other 之后应为 {",
  )
  inspect(
    parse_error("{a, plural, {x}}"),
    content="第 13 个字符：缺少分支名",
  )
  inspect(
    parse_error("it '{x"),
    content="第 4 个字符：单引号没有闭合",
  )
}

///|
test "ICU：非法的 plural 和 select" {
  inspect(
    parse_error("{n, plural, one{x}}"),
    content="第 1 个字符：plural 缺少 other 分支",
  )
  inspect(
    parse_error("{g, select, a{x}}"),
    content="第 1 个字符：select 缺少 other 分支",
  )
  inspect(
    parse_error("{n, plural, some{x} other{y}}"),
    content="第 13 个字符：非法的复数类别 some，可用 =数字、zero、one、two、few、many、other",
  )
  inspect(
    parse_error("{n, plural, =a{x} other{y}}"),
    content="第 13 个字符：=a 不是 =整数 的写法",
  )
  inspect(
    parse_error("{n, plural, =1.5{x} other{y}}"),
    content="第 13 个字符：=1.5 不是 =整数 的写法",
  )
  inspect(
    parse_error("{n, plural, =99999999999{x} other{y}}"),
    content="第 13 个字符：=99999999999 的数字太大",
  )
  inspect(
    parse_error("{n, plural, one{x} one{y} other{z}}"),
    content="第 20 个字符：plural 分支 one 重复",
  )
  inspect(
    parse_error("{n, plural, =1{x} =1{y} other{z}}"),
    content="第 19 个字符：plural 分支 =1 重复",
  )
  inspect(
    parse_error("{g, select, a{x} a{y} other{z}}"),
    content="第 18 个字符：select 分支 a 重复",
  )
  inspect(
    parse_error("{g, select, =1{x} other{z}}"),
    content="第 13 个字符：select 的分支名不能以 = 开头：=1",
  )
  inspect(
    parse_error("{n, plural, offset:1 other{x}}"),
    content="第 13 个字符：不支持 plural 的 offset",
  )
}

///|
test "ICU：不支持的参数类型" {
  inspect(
    parse_error("{n, number}"),
    content="第 5 个字符：不支持 number，只支持 plural 和 select（数字和日期的格式写在 ARB 的 placeholders 里）",
  )
  inspect(
    parse_error("{d, date, short}"),
    content="第 5 个字符：不支持 date，只支持 plural 和 select（数字和日期的格式写在 ARB 的 placeholders 里）",
  )
  inspect(
    parse_error("{n, selectordinal, other{x}}"),
    content="第 5 个字符：不支持 selectordinal，只支持 plural 和 select（数字和日期的格式写在 ARB 的 placeholders 里）",
  )
}

///|
test "收集占位符：顺序和用法" {
  let usages : Map[String, L10nUsage] = Map([])
  l10n_collect_usage(
    l10n_parse_message(
      "{a} {g, select, x{{n, plural, other{# {b}}}} other{{a}}} {n}",
    ),
    usages,
  )
  assert_eq(usages.keys().collect(), ["a", "g", "n", "b"])
  assert_true(usages["g"].select && !usages["g"].plural)
  assert_true(usages["n"].plural && !usages["n"].select)
  assert_true(!usages["a"].plural && !usages["a"].select)
}
