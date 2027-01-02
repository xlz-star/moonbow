///|
test "构建模式：build 默认 release、run 默认 debug，三个选项只能选一个" {
  assert_eq(build_mode({}, run=false), "release")
  assert_eq(build_mode({}, run=true), "debug")
  assert_eq(build_mode({ "profile": true }, run=true), "profile")
  // Web 的 run 默认 profile（调试构建会触发 moonc 崩溃），显式 --debug 照旧
  assert_eq(build_mode({}, run=true, web=true), "profile")
  assert_eq(build_mode({}, run=false, web=true), "release")
  assert_eq(build_mode({ "debug": true }, run=true, web=true), "debug")
  assert_eq(build_mode({ "debug": true, "release": false }, run=false), "debug")
  // 配置里的默认模式在没有命令行标志时生效，显式标志仍然优先。
  assert_eq(build_mode({}, run=false, configured=Some("profile")), "profile")
  assert_eq(
    build_mode({ "release": true }, run=true, configured=Some("debug")),
    "release",
  )
  assert_eq(
    build_mode({}, run=true, web=true, configured=Some("debug")),
    "debug",
  )
  try build_mode({ "debug": true, "release": true }, run=false) catch {
    Failure(_) => ()
    err => raise err
  } noraise {
    _ => fail("--debug 和 --release 不能同时生效")
  }
}

///|
test "布尔开关：没有命令行标志时用配置默认值，正反标志互相冲突" {
  assert_true(flag_bool({}, "split-per-abi", "no-split-per-abi", default=true))
  assert_false(flag_bool({}, "simulator", "no-simulator", default=false))
  assert_false(
    flag_bool(
      { "no-split-per-abi": true },
      "split-per-abi",
      "no-split-per-abi",
      default=true,
    ),
  )
  assert_true(
    flag_bool({ "codesign": true }, "codesign", "no-codesign", default=false),
  )
  try {
    flag_bool(
      { "simulator": true, "no-simulator": true },
      "simulator",
      "no-simulator",
      default=false,
    )
    |> ignore
    fail("--simulator 和 --no-simulator 不能同时使用")
  } catch {
    Failure(message) => assert_true(message.contains("不能同时使用"))
    err => raise err
  }
}

///|
test "版本号：moonbow.json 的 x.y.z+N 优先，没有时用 moon.mod 的版本，命令行覆盖其中一半" {
  assert_eq(
    resolve_version(Some("0.0.2+32321"), Some("0.1.0"), None, None),
    ("0.0.2", "32321"),
  )
  assert_eq(resolve_version(Some("2.1"), None, None, None), ("2.1", "1"))
  assert_eq(
    resolve_version(None, Some("0.3.0-beta.1+sha"), None, None),
    ("0.3.0", "1"),
  )
  assert_eq(resolve_version(None, None, None, None), ("1.0.0", "1"))
  assert_eq(
    resolve_version(Some("0.0.2+5"), None, Some("0.0.3"), None),
    ("0.0.3", "5"),
  )
  assert_eq(
    resolve_version(Some("0.0.2+5"), None, None, Some("6")),
    ("0.0.2", "6"),
  )
  for
    (configured, name, number) in [
      (Some("1.2.3.4+1"), None, None),
      (Some("1.x+1"), None, None),
      (Some("1.0.0+"), None, None),
      (Some("1.0.0+0"), None, None),
      (None, Some("v1"), None),
      (None, None, Some("2100000001")),
      (None, None, Some("-3")),
    ] {
    try resolve_version(configured, None, name, number) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      (n, b) => fail("不应接受这组版本，得到 \{n}+\{b}")
    }
  }
}

///|
test "编译期常量：--define 只按第一个等号切分，文件支持 JSON 和 .env" {
  assert_eq(
    parse_define("CP_URL=https://a.example/?x=1"),
    ("CP_URL", "https://a.example/?x=1"),
  )
  assert_eq(parse_define("EMPTY="), ("EMPTY", ""))
  for bad in ["=value", "NOEQUALS"] {
    try parse_define(bad) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ => fail("不应接受 \{bad}")
    }
  }
  let json = parse_define_file(
    "config.json", "{\"URL\": \"https://x\", \"RETRY\": 3, \"RATIO\": 0.5, \"DEBUG_MENU\": false}",
  )
  assert_eq(json.get("URL"), Some("https://x"))
  assert_eq(json.get("RETRY"), Some("3"))
  assert_eq(json.get("RATIO"), Some("0.5"))
  assert_eq(json.get("DEBUG_MENU"), Some("false"))
  let env = parse_define_file(
    "prod.env", "# 注释\n\nexport API=\"https://api\"\nNAME='a b'\nRAW = x=y\n",
  )
  assert_eq(env.get("API"), Some("https://api"))
  assert_eq(env.get("NAME"), Some("a b"))
  assert_eq(env.get("RAW"), Some("x=y"))
  for
    (path, content) in [
      ("a.json", "[1]"),
      ("a.json", "{\"A\": [1]}"),
      ("a.yaml", "A: 1"),
    ] {
    try parse_define_file(path, content) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ => fail("不应接受 \{path}：\{content}")
    }
  }
  assert_eq(
    defines_json({ "B": "2", "A": "\"引号\"" }),
    "{\"A\":\"\\\"引号\\\"\",\"B\":\"2\"}",
  )
}

///|
test "ABI：Flutter 的平台名和 ABI 名都接受，可以逗号分隔，重复的去掉" {
  assert_eq(
    target_abis(["android-arm64,android-x64", "arm64-v8a"], "android"),
    ["arm64-v8a", "x86_64"],
  )
  assert_eq(target_abis(["ohos-arm64"], "ohos"), ["arm64-v8a"])
  for
    (value, platform) in [
      ("android-arm", "android"),
      ("ohos-arm64", "android"),
      ("android-x64", "ohos"),
    ] {
    try target_abis([value], platform) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ => fail("\{platform} 不应接受 \{value}")
    }
  }
}

///|
fn pack_options(
  abis~ : Array[String] = [],
  split_per_abi~ : Bool = false,
  simulator~ : Bool = false,
  codesign~ : Bool = true,
  export_method? : String,
  export_options_plist? : String,
  device_id? : String,
) -> PackOptions {
  {
    abis,
    split_per_abi,
    simulator,
    codesign,
    export_method,
    export_options_plist,
    device_id,
    has_target_platforms: false,
  }
}

///|
test "平台选项只在用得上的动作里接受" {
  check_options(
    "android",
    "apk",
    pack_options(split_per_abi=true, abis=["x86_64"]),
    true,
  )
  check_options("ios", "ipa", pack_options(export_method="ad-hoc"), false)
  check_options("ios", "ipa", pack_options(codesign=false), false)
  check_options("ios", "build", pack_options(simulator=true), false)
  check_options("web", "build", pack_options(), false)
  check_options("web", "run", pack_options(device_id="x"), false)
  let rejected : Array[(String, String, PackOptions, Bool)] = [
    ("android", "appbundle", pack_options(split_per_abi=true), false),
    ("ios", "ipa", pack_options(), true),
    ("ios", "ipa", pack_options(simulator=true), false),
    ("ios", "run", pack_options(codesign=false), false),
    ("android", "apk", pack_options(export_method="app-store"), false),
    ("web", "build", pack_options(split_per_abi=true), false),
    ("web", "build", pack_options(simulator=true), false),
    ("web", "run", pack_options(codesign=false), false),
    ("web", "build", pack_options(export_method="ad-hoc"), false),
    ("web", "build", pack_options(), true),
    ("ios", "ipa", pack_options(export_method="store"), false),
    (
      "ios",
      "ipa",
      pack_options(export_method="ad-hoc", export_options_plist="/x.plist"),
      false,
    ),
  ]
  for case in rejected {
    let (platform, action, options, target_platforms) = case
    try check_options(platform, action, options, target_platforms) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ => fail("\{platform} \{action} 不应接受这些选项")
    }
  }
}

///|
test "体积分析：只接受 release 和单个 ABI，报错说明怎么改" {
  let arm64 = pack_options(abis=["arm64-v8a"])
  for
    (platform, action, options, kind) in [
      ("android", "apk", arm64, "apk"),
      ("android", "appbundle", arm64, "aab"),
      ("ohos", "hap", arm64, "hap"),
      ("ios", "build", pack_options(), "ios"),
      ("ios", "ipa", pack_options(), "ios"),
      ("linux", "build", pack_options(), "linux"),
    ] {
    assert_eq(analyze_size_kind(platform, action, "release", options), kind)
  }
  let both = pack_options(abis=["arm64-v8a", "x86_64"])
  for
    (platform, action, mode, options, message) in [
      ("android", "apk", "debug", arm64, "release"),
      ("macos", "build", "profile", pack_options(), "release"),
      (
        "android", "apk", "release", both, "--target-platform 指定 android-arm64",
      ),
      ("ohos", "hap", "release", both, "--target-platform 指定 ohos-arm64"),
      ("ohos", "app", "release", arm64, "build hap"),
      ("ios", "build", "release", pack_options(simulator=true), "--simulator"),
      ("web", "build", "release", pack_options(), "Web"),
    ] {
    try analyze_size_kind(platform, action, mode, options) catch {
      Failure(text) => assert_true(text.contains(message))
      err => raise err
    } noraise {
      _ => fail("\{platform} \{action} \{mode} 不应接受 --analyze-size")
    }
  }
}

///|
test "构建脚本的环境变量：框架脚本和 mobile_script 收到同一组，平台各有自己的选项" {
  let spec : BuildSpec = { mode: "profile", name: "0.0.2", number: "32321", }
  let common = (platform, action, options) => {
    script_env(
      platform~,
      action~,
      entry="cmd/\{platform}",
      app="anyveil",
      app_root="/apps/anyveil",
      framework="/apps/anyveil/.mooncakes/xlz-star/moonbow",
      spec~,
      options~,
      defines_file="/apps/anyveil/_build/moonbow/\{platform}/profile/defines.json",
      artifacts="/apps/anyveil/_build/moonbow/\{platform}/profile/artifacts.txt",
      output_dir="/apps/anyveil/dist",
    )
  }
  let ios = common(
    "ios",
    "ipa",
    pack_options(export_options_plist="/apps/anyveil/ExportOptions.plist"),
  )
  assert_eq(ios["MOONBOW_PLATFORM"], "ios")
  assert_eq(ios["MOONBOW_ACTION"], "ipa")
  assert_eq(ios["MOONBOW_ENTRY"], "cmd/ios")
  assert_eq(ios["MOONBOW_BUILD_MODE"], "profile")
  assert_eq(ios["MOONBOW_BUILD_NAME"], "0.0.2")
  assert_eq(ios["MOONBOW_BUILD_NUMBER"], "32321")
  assert_eq(
    ios["MOONBOW_DEFINES_FILE"],
    "/apps/anyveil/_build/moonbow/ios/profile/defines.json",
  )
  assert_eq(
    ios["MOONBOW_ARTIFACTS"],
    "/apps/anyveil/_build/moonbow/ios/profile/artifacts.txt",
  )
  assert_eq(ios["MOONBOW_ROOT"], ios["GPUI_ROOT"])
  assert_eq(ios["MOONBOW_APP_ROOT"], ios["GPUI_APP_ROOT"])
  assert_eq(ios["MOONBOW_OUTPUT_DIR"], "/apps/anyveil/dist")
  assert_eq(ios["MOONBOW_IOS_CODESIGN"], "1")
  assert_eq(ios["MOONBOW_IOS_SIMULATOR"], "0")
  assert_eq(ios["MOONBOW_IOS_EXPORT_METHOD"], "app-store")
  assert_eq(
    ios.get("MOONBOW_IOS_EXPORT_OPTIONS_PLIST"),
    Some("/apps/anyveil/ExportOptions.plist"),
  )
  assert_eq(ios.get("MOONBOW_ANDROID_ABIS"), None)
  assert_eq(ios.get("MOONBOW_DEVICE_ID"), None)
  let android = common(
    "android",
    "apk",
    pack_options(
      abis=["arm64-v8a", "x86_64"],
      split_per_abi=true,
      device_id="emulator-5554",
    ),
  )
  assert_eq(android["MOONBOW_ANDROID_ABIS"], "arm64-v8a,x86_64")
  assert_eq(android["MOONBOW_ANDROID_SPLIT_PER_ABI"], "1")
  assert_eq(android["MOONBOW_DEVICE_ID"], "emulator-5554")
  assert_eq(android.get("MOONBOW_IOS_EXPORT_METHOD"), None)
  let ohos = common("ohos", "app", pack_options(abis=["arm64-v8a"]))
  assert_eq(ohos["MOONBOW_OHOS_ABIS"], "arm64-v8a")
  assert_eq(ohos["MOONBOW_ACTION"], "app")
  let web = common("web", "run", pack_options())
  assert_eq(web["MOONBOW_PLATFORM"], "web")
  assert_eq(web["MOONBOW_ACTION"], "run")
  assert_eq(web["MOONBOW_ENTRY"], "cmd/web")
  assert_eq(web["MOONBOW_BUILD_MODE"], "profile")
  assert_eq(web.get("MOONBOW_ANDROID_ABIS"), None)
  assert_eq(web.get("MOONBOW_IOS_CODESIGN"), None)
  assert_eq(web.get("MOONBOW_OHOS_ABIS"), None)
  let desktop = desktop_env(spec, "/d.json", output_dir="/apps/anyveil/dist")
  assert_eq(desktop["MOONBOW_BUILD_MODE"], "profile")
  assert_eq(desktop["MOONBOW_DEFINES_FILE"], "/d.json")
  assert_eq(desktop["MOONBOW_OUTPUT_DIR"], "/apps/anyveil/dist")
}
