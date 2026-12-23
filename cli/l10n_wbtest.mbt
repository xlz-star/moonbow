///|
fn cli_overrides(argv : Array[String]) -> Map[String, L10nValue] raise {
  match commands("mb").parse_outcome(argv~) {
    Parsed(matches) =>
      match matches.subcommand {
        Some(("gen-l10n", sub)) => l10n_cli_options(sub)
        _ => fail("不是 gen-l10n 子命令")
      }
    _ => fail("解析失败")
  }
}

///|
test "命令行：选项变成覆盖项，preferred 可重复也可逗号分隔，没给的不覆盖" {
  let none = cli_overrides(["gen-l10n"])
  assert_eq(none.length(), 0)
  let given = cli_overrides([
    "gen-l10n", "--arb-dir", "res/arb", "--template-arb-file", "app_zh.arb", "--output-dir",
    "gen", "--output-file", "text.mbt", "--output-class", "Text", "--preferred-supported-locales",
    "zh, en", "--preferred-supported-locales", "fr", "--untranslated-messages-file",
    "u.json", "--header", "版权", "--required-resource-attributes",
  ])
  let config = l10n_resolve_config(
    Some("arb-dir: yaml\noutput-class: FromYaml\nheader: yaml\n"),
    None,
    given,
  )
  assert_eq(config.arb_dir, "res/arb")
  assert_eq(config.template_arb_file, "app_zh.arb")
  assert_eq(config.output_dir, "gen")
  assert_eq(config.output_file, "text.mbt")
  assert_eq(config.output_class, "Text")
  assert_eq(config.preferred_supported_locales, ["zh", "en", "fr"])
  assert_eq(config.untranslated_messages_file, Some("u.json"))
  assert_eq(config.header, Some("版权"))
  assert_true(config.required_resource_attributes)
  // 只给一个选项时，其余仍取文件里的值
  let partial = l10n_resolve_config(
    Some("arb-dir: yaml\noutput-class: FromYaml\n"),
    None,
    cli_overrides(["gen-l10n", "--output-class", "Cli"]),
  )
  assert_eq(partial.arb_dir, "yaml")
  assert_eq(partial.output_class, "Cli")
}

///|
async fn write_arb(dir : String, name : String, text : String) -> Unit {
  @fs.write_file("\{dir}/\{name}", text)
}

///|
async test "gen-l10n：读 arb-dir、写输出、缺 moon.pkg 时创建，内容没变就不改写" {
  let base = @fs.tmpdir(prefix="moonbow-l10n")
  defer @fs.rmdir(base, recursive=true)
  @fs.mkdir("\{base}/arb")
  write_arb(
    base + "/arb",
    "app_en.arb",
    "{\"hi\": \"Hi {name}\", \"@hi\": {\"placeholders\": {\"name\": {}}}}",
  )
  write_arb(base + "/arb", "app_zh.arb", "{\"hi\": \"你好 {name}\"}")
  // 不是 .arb 的文件被忽略
  write_arb(base + "/arb", "notes.txt", "不是 ARB")
  let overrides : Map[String, L10nValue] = {
    "arb_dir": VStr("\{base}/arb"),
    "output_dir": VStr("\{base}/out/l10n"),
  }
  l10n_generate_project(overrides)
  let out = "\{base}/out/l10n"
  let code = @fs.read_file("\{out}/app_localizations.mbt").text()
  assert_true(
    code.contains(
      "pub fn AppLocalizations::hi(self : Self, name : String) -> String {",
    ),
  )
  assert_eq(@fs.read_file("\{out}/moon.pkg").text(), l10n_package_manifest)
  // 再运行一次：内容没变，不写文件
  assert_false(l10n_write_if_changed("\{out}/app_localizations.mbt", code))
  // 已有的 moon.pkg 不改
  let custom = "import {\n  \"moonbitlang/core/debug\",\n  \"xlz-star/moonbow/i18n\",\n  \"other\",\n}\n"
  @fs.write_file("\{out}/moon.pkg", custom)
  l10n_generate_project(overrides)
  assert_eq(@fs.read_file("\{out}/moon.pkg").text(), custom)
  // ARB 变了，输出跟着变
  write_arb(base + "/arb", "app_zh.arb", "{\"hi\": \"嗨 {name}\"}")
  l10n_generate_project(overrides)
  assert_true(
    @fs.read_file("\{out}/app_localizations.mbt")
    .text()
    .contains("嗨 \\{name}"),
  )
  assert_eq(@fs.readdir(out).length(), 2)
}

///|
async test "gen-l10n：配置缺译回退时写清单文件，其所在目录不存在也行" {
  let base = @fs.tmpdir(prefix="moonbow-l10n")
  defer @fs.rmdir(base, recursive=true)
  @fs.mkdir("\{base}/arb")
  write_arb(base + "/arb", "app_en.arb", "{\"a\": \"A\", \"b\": \"B\"}")
  write_arb(base + "/arb", "app_zh.arb", "{\"a\": \"甲\"}")
  let overrides : Map[String, L10nValue] = {
    "arb_dir": VStr("\{base}/arb"),
    "output_dir": VStr("\{base}/out"),
    "untranslated_messages_file": VStr("\{base}/reports/deep/untranslated.json"),
  }
  l10n_generate_project(overrides)
  assert_eq(
    @fs.read_file("\{base}/reports/deep/untranslated.json").text(),
    "{\n  \"zh\": [\n    \"b\"\n  ]\n}\n",
  )
  // 补上翻译后清单变成空对象，不留过期内容
  write_arb(base + "/arb", "app_zh.arb", "{\"a\": \"甲\", \"b\": \"乙\"}")
  l10n_generate_project(overrides)
  assert_eq(
    @fs.read_file("\{base}/reports/deep/untranslated.json").text(),
    "{}\n",
  )
}

///|
async test "gen-l10n：失败时不写任何文件" {
  let base = @fs.tmpdir(prefix="moonbow-l10n")
  defer @fs.rmdir(base, recursive=true)
  @fs.mkdir("\{base}/arb")
  write_arb(base + "/arb", "app_en.arb", "{\"a\": \"A\"}")
  write_arb(base + "/arb", "app_zh.arb", "{}")
  let overrides : Map[String, L10nValue] = {
    "arb_dir": VStr("\{base}/arb"),
    "output_dir": VStr("\{base}/out"),
  }
  try l10n_generate_project(overrides) catch {
    Failure(message) =>
      assert_true(message.contains("app_zh.arb: a: 缺少翻译"))
    err => raise err
  } noraise {
    _ => fail("应当失败")
  }
  assert_false(@fs.exists("\{base}/out"))
}

///|
async test "gen-l10n：arb-dir 不存在时给出提示" {
  let base = @fs.tmpdir(prefix="moonbow-l10n")
  defer @fs.rmdir(base, recursive=true)
  try l10n_generate_project({ "arb_dir": VStr("\{base}/nope") }) catch {
    Failure(message) => assert_true(message.contains("找不到 arb-dir"))
    err => raise err
  } noraise {
    _ => fail("应当失败")
  }
}
