///|
fn config_fixture(text : String) -> ProjectConfig raise {
  parse_project_config(@json.parse(text))
}

///|
fn config_fixture_error(text : String) -> String {
  try {
    parse_project_config(@json.parse(text)) |> ignore
    "没有错误"
  } catch {
    Failure(message) => message
    err => err.to_string()
  }
}

///|
async test "配置：build/run 段、变体和内置默认值的优先级" {
  let text =
    #|{
    #|  "default_target": "android",
    #|  "build": {
    #|    "mode": "profile",
    #|    "target_platform": "android-arm64",
    #|    "split_per_abi": true,
    #|    "simulator": true,
    #|    "codesign": false,
    #|    "export_method": "ad-hoc"
    #|  },
    #|  "run": { "target": "web" },
    #|  "variants": {
    #|    "prod": {
    #|      "build": {
    #|        "target": "android",
    #|        "mode": "release",
    #|        "target_platform": ["android-arm64", "android-x64"]
    #|      },
    #|      "run": { "mode": "debug", "device_id": "booted" }
    #|    }
    #|  }
    #|}
  let config = config_fixture(text)
  let build = resolve_defaults(config, run=false)
  assert_eq(build.target, "android")
  assert_eq(build.sources.get("target"), Some("moonbow.json > default_target"))
  assert_eq(build.mode, "profile")
  assert_eq(build.target_platforms, ["android-arm64"])
  assert_true(build.split_per_abi)
  // iOS 专用字段在 Android 上不生效，来源标为不适用。
  assert_false(build.simulator)
  assert_eq(build.sources.get("simulator"), Some("不适用"))
  assert_true(build.codesign)
  assert_eq(build.sources.get("codesign"), Some("不适用"))
  assert_eq(build.export_method, None)
  let ipa = resolve_defaults(config, run=false, target_override=Some("ipa"))
  assert_eq(ipa.target, "ipa")
  assert_false(ipa.simulator)
  assert_false(ipa.codesign)
  assert_eq(ipa.export_method, Some("ad-hoc"))
  assert_eq(ipa.target_platforms, [])
  assert_false(ipa.split_per_abi)
  let prod = resolve_defaults(config, run=false, variant=Some("prod"))
  assert_eq(prod.target, "android")
  assert_eq(
    prod.sources.get("target"),
    Some("moonbow.json > variants.prod.build.target"),
  )
  assert_eq(prod.mode, "release")
  assert_eq(prod.target_platforms, ["android-arm64", "android-x64"])
  assert_eq(
    prod.sources.get("target_platform"),
    Some("moonbow.json > variants.prod.build.target_platform"),
  )
  assert_true(prod.split_per_abi)
  assert_eq(prod.export_method, None)
  let run = resolve_defaults(config, run=true)
  assert_eq(run.target, "web")
  // Web 的 run 在没有显式配置时默认 profile。
  assert_eq(run.mode, "profile")
  assert_eq(run.sources.get("mode"), Some("内置默认"))
  let run_prod = resolve_defaults(config, run=true, variant=Some("prod"))
  assert_eq(run_prod.target, "web")
  assert_eq(run_prod.mode, "debug")
  assert_eq(run_prod.device_id, None)
  let run_ios = resolve_defaults(
    config,
    run=true,
    variant=Some("prod"),
    target_override=Some("ios"),
  )
  assert_eq(run_ios.target, "ios")
  assert_eq(run_ios.mode, "debug")
  assert_eq(run_ios.device_id, Some("booted"))
  let empty = config_fixture("{}")
  let default_build = resolve_defaults(empty, run=false)
  assert_eq(default_build.target, "desktop")
  assert_eq(default_build.mode, "release")
  let default_run = resolve_defaults(empty, run=true)
  assert_eq(default_run.target, "desktop")
  assert_eq(default_run.mode, "debug")
  // 命令行目标影响 Web run 的默认模式。
  let web_run = resolve_defaults(empty, run=true, target_override=Some("web"))
  assert_eq(web_run.target, "web")
  assert_eq(web_run.mode, "profile")
  assert_eq(web_run.sources.get("target"), Some("命令行"))
}

///|
async test "配置：变体替换 defines_from，合并 defines，并记录值的来源" {
  let base = @fs.tmpdir(prefix="moonbow-config")
  defer @fs.rmdir(base, recursive=true)
  let common = "\{base}/common.json"
  let prod = "\{base}/prod.json"
  @fs.write_file(common, "{\"API_URL\":\"https://common\",\"DEBUG\":false}")
  @fs.write_file(prod, "{\"API_URL\":\"https://prod\",\"RETRY\":3}")
  let common_json = common.replace_all(old="\\", new="\\\\")
  let prod_json = prod.replace_all(old="\\", new="\\\\")
  let text = [
    "{\"build\":{\"defines_from\":[\"\{common_json}\"],\"defines\":{\"SHARED\":\"section\",\"ONLY_SECTION\":true}},",
    "\"variants\":{\"prod\":{\"build\":{\"defines_from\":[\"\{prod_json}\"],\"defines\":{\"SHARED\":\"variant\",\"RETRY\":5}}}}}",
  ].join("")
  let config = config_fixture(text)
  let build = resolve_defaults(config, run=false)
  assert_eq(build.defines.get("API_URL"), Some("https://common"))
  assert_eq(build.defines.get("DEBUG"), Some("false"))
  assert_eq(build.defines.get("SHARED"), Some("section"))
  assert_eq(build.defines.get("ONLY_SECTION"), Some("true"))
  assert_eq(build.define_sources.get("API_URL"), Some(common))
  let prod_defaults = resolve_defaults(config, run=false, variant=Some("prod"))
  assert_eq(prod_defaults.defines.get("API_URL"), Some("https://prod"))
  assert_eq(prod_defaults.defines.get("RETRY"), Some("5"))
  assert_eq(prod_defaults.defines.get("SHARED"), Some("variant"))
  assert_eq(prod_defaults.defines.get("ONLY_SECTION"), Some("true"))
  assert_eq(prod_defaults.define_sources.get("API_URL"), Some(prod))
  assert_eq(
    prod_defaults.define_sources.get("RETRY"),
    Some("moonbow.json > variants.prod.build.defines"),
  )
  assert_eq(prod_defaults.defines_from, [prod])
}

///|
async test "配置：不存在的变体、常量文件或非法 ABI 会报错" {
  let config = config_fixture("{\"variants\":{\"prod\":{}}}")
  try resolve_defaults(config, run=false, variant=Some("staging")) catch {
    Failure(message) => assert_true(message.contains("没有 staging"))
    err => raise err
  } noraise {
    _ => fail("不存在的变体不应解析成功")
  }
  let missing = "{\"build\":{\"defines_from\":[\"/definitely/missing/moonbow-define.json\"]}}"
  let config = config_fixture(missing)
  try resolve_defaults(config, run=false) catch {
    Failure(message) => assert_true(message.contains("找不到常量文件"))
    err => raise err
  } noraise {
    _ => fail("不存在的常量文件不应解析成功")
  }
  let bad_abi = config_fixture(
    "{\"build\":{\"target\":\"android\",\"target_platform\":[\"android-arm\"]}}",
  )
  try resolve_defaults(bad_abi, run=false) catch {
    Failure(message) => assert_true(message.contains("不支持 android-arm"))
    err => raise err
  } noraise {
    _ => fail("非法 ABI 不应解析成功")
  }
}

///|
test "配置：未知字段、类型错误和不支持的值都报错" {
  let cases : Array[(String, String)] = [
    ("{\"future\": 1}", "未知字段 future"),
    ("{\"build\": {\"parallel\": true}}", "未知字段 parallel"),
    ("{\"run\": {\"split_per_abi\": true}}", "未知字段 split_per_abi"),
    (
      "{\"build\": {\"mode\": \"fast\"}}", "只能是 debug、profile 或 release",
    ),
    ("{\"build\": {\"target\": \"switch\"}}", "不支持 switch"),
    ("{\"run\": {\"target\": \"ipa\"}}", "不支持 ipa"),
    ("{\"default_target\": \"unknown\"}", "不支持 unknown"),
    (
      "{\"build\": {\"target_platform\": 3}}", "应当是字符串或字符串数组",
    ),
    ("{\"build\": {\"target_platform\": [\"\"]}}", "不能包含空字符串"),
    ("{\"build\": {\"split_per_abi\": \"yes\"}}", "应当是 true 或 false"),
    ("{\"build\": {\"defines\": []}}", "应当是对象"),
    (
      "{\"build\": {\"defines\": {\"A\": []}}}", "只能是字符串、数字或布尔",
    ),
    ("{\"build\": {\"defines_from\": [\"a\", 1]}}", "应当是字符串数组"),
    ("{\"build\": {\"export_method\": \"store\"}}", "不支持 store"),
    ("{\"assets\": \"assets/\"}", "assets 应当是数组"),
    ("{\"links\": []}", "links 应当是对象"),
    (
      "{\"variants\": {\"prod\": {\"build\": {\"unknown\": 1}}}}", "未知字段 unknown",
    ),
    ("{\"variants\": {\"prod\": {\"extra\": {}}}}", "未知字段 extra"),
    ("[]", "moonbow.json 应当是对象"),
  ]
  for case in cases {
    let (text, expected) = case
    let message = config_fixture_error(text)
    assert_true(message.contains(expected))
  }
}

///|
async test "配置：pack_options_from 合并配置文件默认值和命令行覆盖" {
  let text =
    #|{
    #|  "build": {
    #|    "target_platform": ["android-arm64"],
    #|    "split_per_abi": true,
    #|    "simulator": true,
    #|    "codesign": false,
    #|    "export_method": "ad-hoc"
    #|  },
    #|  "run": { "device_id": "config-device" }
    #|}
  let config = config_fixture(text)
  let android_defaults = resolve_defaults(
    config,
    run=false,
    target_override=Some("android"),
  )
  let ios_defaults = resolve_defaults(
    config,
    run=false,
    target_override=Some("ios"),
  )
  let ipa_defaults = resolve_defaults(
    config,
    run=false,
    target_override=Some("ipa"),
  )
  let cmd = commands("mb")
  let build_args = match
    cmd.parse_outcome(argv=["build", "android"], env=Map([])) {
    Parsed(matches) =>
      match matches.subcommand {
        Some(("build", sub)) => sub
        _ => fail("没有解析到 build")
      }
    _ => fail("build 解析失败")
  }
  let android = pack_options_from(
    build_args, "android", "apk", android_defaults,
  )
  assert_eq(android.abis, ["arm64-v8a"])
  assert_true(android.split_per_abi)
  // 只适用于 iOS 的配置默认值不会在 Android 上生效，也不会让目标切换失败。
  assert_false(android.simulator)
  assert_true(android.codesign)
  assert_eq(android.export_method, None)
  assert_true(android.has_target_platforms)
  let ios_build = pack_options_from(build_args, "ios", "build", ios_defaults)
  assert_true(ios_build.simulator)
  assert_false(ios_build.codesign)
  assert_eq(ios_build.export_method, None)
  let ios_ipa = pack_options_from(build_args, "ios", "ipa", ipa_defaults)
  assert_false(ios_ipa.simulator)
  assert_false(ios_ipa.codesign)
  assert_eq(ios_ipa.export_method, Some("ad-hoc"))
  let override_args = match
    cmd.parse_outcome(
      argv=[
        "build", "--no-split-per-abi", "--no-simulator", "--codesign", "--target-platform",
        "android-x64", "--export-method", "enterprise", "android",
      ],
      env=Map([]),
    ) {
    Parsed(matches) =>
      match matches.subcommand {
        Some(("build", sub)) => sub
        _ => fail("没有解析到 build")
      }
    _ => fail("build 解析失败")
  }
  let overridden = pack_options_from(
    override_args, "android", "apk", android_defaults,
  )
  assert_eq(overridden.abis, ["x86_64"])
  assert_false(overridden.split_per_abi)
  let overridden_ios = pack_options_from(
    override_args, "ios", "ipa", ipa_defaults,
  )
  assert_false(overridden_ios.simulator)
  assert_true(overridden_ios.codesign)
  assert_eq(overridden_ios.export_method, Some("enterprise"))
  try {
    let bad = match
      cmd.parse_outcome(
        argv=["build", "--simulator", "--no-simulator", "android"],
        env=Map([]),
      ) {
      Parsed(matches) =>
        match matches.subcommand {
          Some(("build", sub)) => sub
          _ => fail("没有解析到 build")
        }
      _ => fail("build 解析失败")
    }
    pack_options_from(bad, "android", "apk", android_defaults) |> ignore
    fail("--simulator 和 --no-simulator 不能同时使用")
  } catch {
    Failure(message) => assert_true(message.contains("不能同时使用"))
    err => raise err
  }
  let run_defaults = resolve_defaults(
    config,
    run=true,
    target_override=Some("android"),
  )
  let run_args = match cmd.parse_outcome(argv=["run"], env=Map([])) {
    Parsed(matches) =>
      match matches.subcommand {
        Some(("run", sub)) => sub
        _ => fail("没有解析到 run")
      }
    _ => fail("run 解析失败")
  }
  assert_eq(
    pack_options_from(run_args, "android", "run", run_defaults).device_id,
    Some("config-device"),
  )
  let run_override = match
    cmd.parse_outcome(argv=["run", "--device-id", "cli-device"], env=Map([])) {
    Parsed(matches) =>
      match matches.subcommand {
        Some(("run", sub)) => sub
        _ => fail("没有解析到 run")
      }
    _ => fail("run 解析失败")
  }
  assert_eq(
    pack_options_from(run_override, "android", "run", run_defaults).device_id,
    Some("cli-device"),
  )
}

///|
test "配置：config 子命令解析 variant" {
  let matches = match
    commands("mb").parse_outcome(
      argv=["config", "show", "--variant", "prod"],
      env=Map([]),
    ) {
    Parsed(matches) => matches
    _ => fail("config 命令解析失败")
  }
  match matches.subcommand {
    Some(("config", config_args)) =>
      match config_args.subcommand {
        Some(("show", show_args)) =>
          assert_eq(value(show_args, "variant"), Some("prod"))
        _ => fail("没有解析到 config show")
      }
    _ => fail("没有解析到 config 命令")
  }
}

///|
test "配置：output_dir 路径规范化与非法配置" {
  assert_eq(config_normalize_absolute_path("/a/b/../c/./d/"), "/a/c/d")
  assert_eq(config_normalize_absolute_path("/"), "/")
  assert_eq(
    config_resolve_absolute_path("dist/out", "/work/app"),
    "/work/app/dist/out",
  )
  assert_eq(config_resolve_absolute_path("../dist", "/work/app"), "/work/dist")
  assert_eq(
    config_resolve_absolute_path("/opt/../srv/./out", "/work/app"),
    "/srv/out",
  )
  assert_true(config_path_is_ancestor("/work", "/work/app"))
  assert_true(config_path_is_ancestor("/work/app", "/work/app"))
  assert_false(config_path_is_ancestor("/work/app", "/work/application"))
  for text in ["", "   ", "a\nb", "a\tb"] {
    try {
      config_check_output_dir_text(text, "测试 output_dir")
      fail("不应接受输出目录 \{text}")
    } catch {
      Failure(_) => ()
      err => raise err
    }
  }
  let cases : Array[(String, String)] = [
    ("{\"build\": {\"output_dir\": \"\"}}", "不能为空"),
    ("{\"build\": {\"output_dir\": \"  \"}}", "不能为空"),
    ("{\"build\": {\"output_dir\": \"dist\\nnext\"}}", "控制字符"),
    ("{\"build\": {\"output_dir\": 3}}", "应当是字符串"),
    ("{\"run\": {\"output_dir\": \"dist\"}}", "未知字段 output_dir"),
    (
      "{\"variants\": {\"prod\": {\"build\": {\"output_dir\": []}}}}", "应当是字符串",
    ),
    ("{\"mobile_script\": \"  \"}", "mobile_script 不能为空"),
  ]
  for case in cases {
    let (text, expected) = case
    let message = config_fixture_error(text)
    assert_true(message.contains(expected))
  }
}

///|
async test "配置：output_dir 拒绝应用根目录、上级目录、根目录和文件路径" {
  let base = @fs.realpath(@fs.tmpdir(prefix="moonbow-outdir"))
  defer @fs.rmdir(base, recursive=true)
  let existing = base + "/existing"
  @fs.mkdir(existing, recursive=true)
  let file = base + "/file.txt"
  @fs.write_file(file, "x")
  let normalized_base = config_normalize_absolute_path(base)
  assert_eq(
    config_resolve_output_dir("nested/dist", base, "测试 output_dir"),
    normalized_base + "/nested/dist",
  )
  assert_eq(
    config_resolve_output_dir("existing", base, "测试 output_dir"),
    normalized_base + "/existing",
  )
  for value in [".", base, base + "/..", "/", file, file + "/sub"] {
    try config_resolve_output_dir(value, base, "测试 output_dir") catch {
      Failure(message) => assert_true(message.contains("测试 output_dir"))
      err => raise err
    } noraise {
      _ => fail("不应接受输出目录 \{value}")
    }
  }
}

///|
async test "配置：output_dir 按命令行 > 变体 > build 段 > 内置默认解析" {
  let text =
    #|{
    #|  "build": { "output_dir": "dist" },
    #|  "variants": {
    #|    "prod": { "build": { "output_dir": "out/prod" } },
    #|    "plain": {}
    #|  }
    #|}
  let config = config_fixture(text)
  let root = config_normalize_absolute_path(@fs.realpath("."))
  let build = resolve_defaults(config, run=false)
  assert_eq(build.output_dir, root + "/dist")
  assert_eq(
    build.sources.get("output_dir"),
    Some("moonbow.json > build.output_dir"),
  )
  let prod = resolve_defaults(config, run=false, variant=Some("prod"))
  assert_eq(prod.output_dir, root + "/out/prod")
  assert_eq(
    prod.sources.get("output_dir"),
    Some("moonbow.json > variants.prod.build.output_dir"),
  )
  let plain = resolve_defaults(config, run=false, variant=Some("plain"))
  assert_eq(plain.output_dir, root + "/dist")
  let cli = resolve_defaults(
    config,
    run=false,
    variant=Some("prod"),
    output_dir_override=Some("override/out"),
  )
  assert_eq(cli.output_dir, root + "/override/out")
  assert_eq(cli.sources.get("output_dir"), Some("命令行"))
  let run = resolve_defaults(config, run=true, variant=Some("prod"))
  assert_eq(run.output_dir, root + "/_build")
  assert_eq(run.sources.get("output_dir"), Some("不适用"))
  let empty = resolve_defaults(config_fixture("{}"), run=false)
  assert_eq(empty.output_dir, root + "/_build")
  assert_eq(empty.sources.get("output_dir"), Some("内置默认"))
}
