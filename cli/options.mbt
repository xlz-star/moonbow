// build 和 run 的打包选项：构建模式、版本号、编译期常量和各平台的参数，以及传给构建
// 脚本（框架自带的 scripts/app/*.sh 或应用的 mobile_script）的环境变量。变量的约定见
// README 的“打包与发布”。

///|
/// 一次构建的模式、版本和常量，各平台一致。
priv struct BuildSpec {
  mode : String
  name : String
  number : String
}

///|
/// 平台相关的选项。
priv struct PackOptions {
  abis : Array[String]
  split_per_abi : Bool
  simulator : Bool
  codesign : Bool
  export_method : String?
  export_options_plist : String?
  device_id : String?
  /// 是否通过命令行或 moonbow.json 指定过 target_platform
  has_target_platforms : Bool
}

///|
/// `--debug`、`--profile`、`--release` 至多一个。和 Flutter 一样，build 默认 release，
/// run 默认 debug。`web` 为真时 run 默认 profile：moonc 0.1.20261126 的 wasm-gc 调试
/// 构建遇到常见写法会崩溃（见 docs/host-web.md），moonc 修好后改回 debug。
fn build_mode(
  flags : Map[String, Bool],
  run~ : Bool,
  web~ : Bool = false,
  configured~ : String? = None,
) -> String raise {
  let chosen = ["debug", "profile", "release"].filter(m => {
    flags.get(m) == Some(true)
  })
  match chosen {
    [] =>
      match configured {
        Some(mode) => mode
        None => if !run { "release" } else if web { "profile" } else { "debug" }
      }
    [mode] => mode
    _ => raise Failure("--debug、--profile、--release 只能选一个")
  }
}

///|
/// 正反两个命令行开关覆盖配置默认值。两个同时给出时报错。
fn flag_bool(
  flags : Map[String, Bool],
  yes : String,
  no : String,
  default~ : Bool,
) -> Bool raise {
  let positive = flags.get(yes) == Some(true)
  let negative = flags.get(no) == Some(true)
  if positive && negative {
    raise Failure("--\{yes} 和 --\{no} 不能同时使用")
  }
  if positive {
    return true
  }
  if negative {
    return false
  }
  default
}

///|
/// JSON 里的编译期常量值，转换成 appinfo 用的字符串。
fn json_define_value(at : String, key : String, value : Json) -> String raise {
  match value {
    String(s) => s
    Number(_, repr=Some(repr)) => repr
    Number(n, ..) => n.to_string()
    True => "true"
    False => "false"
    _ =>
      raise Failure(
        "\{at} 中 \{key} 的值只能是字符串、数字或布尔",
      )
  }
}

///|
fn export_method_allowed(choice : String) -> Bool {
  choice
  is ("app-store"
  | "app-store-connect"
  | "ad-hoc"
  | "release-testing"
  | "development"
  | "debugging"
  | "enterprise")
}

///|
fn all_digits(text : StringView) -> Bool {
  !text.is_empty() && text.iter().all(c => c is ('0'..<='9'))
}

///|
/// 版本号：一到三段数字，例如 1.2.3（iOS 的 CFBundleShortVersionString 的要求）。
fn valid_build_name(text : StringView) -> Bool {
  let parts = text.split(".").collect()
  parts.length() <= 3 && parts.iter().all(all_digits)
}

///|
/// 构建号：正整数，不超过 Google Play 的 versionCode 上限 2100000000。
fn valid_build_number(text : StringView) -> Bool {
  guard all_digits(text) && text.length() <= 10 else { return false }
  let n = @string.parse_int64(text) catch { _ => return false }
  n >= 1L && n <= 2100000000L
}

///|
fn check_build_name(text : StringView) -> String raise {
  guard valid_build_name(text) else {
    raise Failure("版本号应为一到三段数字，例如 1.2.3：\{text}")
  }
  text.to_owned()
}

///|
fn check_build_number(text : StringView) -> String raise {
  guard valid_build_number(text) else {
    raise Failure("构建号应为 1 到 2100000000 之间的整数：\{text}")
  }
  text.to_owned()
}

///|
/// `x.y.z+N`，没有 `+N` 时构建号是 1。
fn parse_version(text : StringView) -> (String, String) raise {
  match text.find("+") {
    Some(i) => (check_build_name(text[:i]), check_build_number(text[i + 1:]))
    None => (check_build_name(text), "1")
  }
}

///|
/// 版本号的来源：moonbow.json 的 `version`；没写时用 moon.mod 的版本（去掉预发布和构建
/// 元数据），构建号 1；`--build-name`、`--build-number` 覆盖。
fn resolve_version(
  configured : String?,
  module_version : String?,
  build_name : String?,
  build_number : String?,
) -> (String, String) raise {
  let (name, number) = match (configured, module_version) {
    (Some(text), _) => parse_version(text)
    (None, Some(text)) => {
      let core = match text.find("-") {
        Some(i) => text[:i]
        None => text[:]
      }
      let core = match core.find("+") {
        Some(i) => core[:i]
        None => core
      }
      (check_build_name(core), "1")
    }
    (None, None) => ("1.0.0", "1")
  }
  let name = match build_name {
    Some(text) => check_build_name(text)
    None => name
  }
  let number = match build_number {
    Some(text) => check_build_number(text)
    None => number
  }
  (name, number)
}

///|
/// `--define 名字=值`。
fn parse_define(text : StringView) -> (String, String) raise {
  guard text.find("=") is Some(i) && i > 0 else {
    raise Failure("--define 的格式是 名字=值：\{text}")
  }
  (text[:i].to_owned(), text[i + 1:].to_owned())
}

///|
/// `--define-from-file` 的内容：`.json` 是对象，值可以是字符串、数字或布尔；`.env` 每行
/// 一个 `名字=值`，`#` 开头的是注释，值两边的引号去掉。和 Flutter 的
/// `--dart-define-from-file` 一样。
fn parse_define_file(
  path : String,
  content : String,
) -> Map[String, String] raise {
  let result = Map([])
  if path.has_suffix(".json") {
    guard @json.parse(content) is Object(object) else {
      raise Failure("\{path} 应当是 JSON 对象")
    }
    for key, value in object {
      result[key] = json_define_value(path, key, value)
    }
    return result
  }
  guard path.has_suffix(".env") else {
    raise Failure("常量文件只支持 .json 和 .env：\{path}")
  }
  for raw in content.split("\n") {
    let line = raw.trim()
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    let line = if line.has_prefix("export ") { line[7:].trim() } else { line }
    let (key, value) = parse_define(line)
    let key = key.trim().to_owned()
    let value = value.trim()
    let value = if value.length() >= 2 &&
      (
        (value.has_prefix("\"") && value.has_suffix("\"")) ||
        (value.has_prefix("'") && value.has_suffix("'"))
      ) {
      value[1:value.length() - 1].to_owned()
    } else {
      value.to_owned()
    }
    result[key] = value
  }
  result
}

///|
/// 常量文件的内容：按名字排序的 JSON 对象，appinfo 和各平台脚本都读它。
fn defines_json(defines : Map[String, String]) -> String {
  let keys = defines.keys().collect()
  keys.sort()
  let object : Map[String, Json] = Map([])
  for key in keys {
    object[key] = Json::string(defines[key])
  }
  Json::object(object).stringify()
}

///|
/// `--target-platform` 的取值。和 Flutter 一样用 android-arm64、android-x64，鸿蒙用
/// ohos-arm64、ohos-x64；也接受 arm64-v8a、x86_64，可以逗号分隔。
fn target_abis(
  values : Array[String],
  platform : String,
) -> Array[String] raise {
  let abis = []
  for value in values {
    for item in value.split(",") {
      let item = item.trim()
      let abi = match (platform, item) {
        ("android", "android-arm64")
        | ("ohos", "ohos-arm64")
        | (_, "arm64-v8a") => "arm64-v8a"
        ("android", "android-x64") | ("ohos", "ohos-x64") | (_, "x86_64") =>
          "x86_64"
        _ =>
          raise Failure(
            "--target-platform 不支持 \{item}，\{platform} 可选 \{platform}-arm64、\{platform}-x64",
          )
      }
      if !abis.contains(abi) {
        abis.push(abi)
      }
    }
  }
  abis
}

///|
/// 每个平台的动作对哪些选项有意义；不适用的选项直接报错，免得以为生效了。
fn check_options(
  platform : String,
  action : String,
  options : PackOptions,
  target_platforms : Bool,
) -> Unit raise {
  if target_platforms && !(platform is ("android" | "ohos")) {
    raise Failure("--target-platform 只用于 Android 和鸿蒙")
  }
  if options.split_per_abi && !(platform == "android" && action == "apk") {
    raise Failure("--split-per-abi 只用于 build apk")
  }
  if options.simulator && !(platform == "ios" && action == "build") {
    raise Failure("--simulator 只用于 build ios")
  }
  if !options.codesign && !(platform == "ios" && action is ("build" | "ipa")) {
    raise Failure("--no-codesign 只用于 build ios 和 build ipa")
  }
  if (
      options.export_method is Some(_) ||
      options.export_options_plist is Some(_)
    ) &&
    !(platform == "ios" && action == "ipa") {
    raise Failure(
      "--export-method、--export-options-plist 只用于 build ipa",
    )
  }
  if options.export_method is Some(_) && options.export_options_plist is Some(_) {
    raise Failure(
      "--export-method 和 --export-options-plist 只能用一个：导出方式写在 plist 的 method 里",
    )
  }
  if options.export_method is Some(m) && !export_method_allowed(m) {
    raise Failure(
      "--export-method 可选 app-store、ad-hoc、development 或 enterprise：\{m}",
    )
  }
}

///|
/// `--analyze-size` 要分析的产物类型。和 Flutter 一样只分析 release，一次一个架构；
/// 不能分析时报错。`platform` 是移动平台、`web` 或桌面的系统名。
fn analyze_size_kind(
  platform : String,
  action : String,
  mode : String,
  options : PackOptions,
) -> String raise {
  if mode != "release" {
    raise Failure("--analyze-size 只能用于 release 构建")
  }
  let kind = match (platform, action) {
    ("android", "appbundle") => "aab"
    ("android", _) => "apk"
    ("ohos", "app") =>
      raise Failure(
        "--analyze-size 不能用于 build app：.app 里套着 HAP，请用 build hap",
      )
    ("ohos", _) => "hap"
    ("web", _) => raise Failure("--analyze-size 不支持 Web")
    _ => platform
  }
  if options.simulator {
    raise Failure(
      "--analyze-size 只分析真机版本，不能和 --simulator 同用",
    )
  }
  if options.abis.length() > 1 {
    raise Failure(
      "--analyze-size 一次只能分析一个 ABI，请用 --target-platform 指定 \{platform}-arm64 或 \{platform}-x64",
    )
  }
  kind
}

///|
/// 构建脚本的环境变量。框架自带的脚本和 mobile_script 收到的完全一样。
fn script_env(
  platform~ : String,
  action~ : String,
  entry~ : String,
  app~ : String,
  app_root~ : String,
  framework~ : String,
  spec~ : BuildSpec,
  options~ : PackOptions,
  defines_file~ : String,
  artifacts~ : String,
  output_dir~ : String,
) -> Map[String, String] {
  let env = {
    "MOONBOW_PLATFORM": platform,
    "MOONBOW_ACTION": action,
    "MOONBOW_ENTRY": entry,
    "MOONBOW_APP_NAME": app,
    "MOONBOW_APP_ROOT": app_root,
    "MOONBOW_ROOT": framework,
    // 底层编译脚本（scripts/android.sh lib 等）沿用旧的变量名。
    "GPUI_APP_ROOT": app_root,
    "GPUI_ROOT": framework,
    "MOONBOW_OUTPUT_DIR": output_dir,
    "MOONBOW_BUILD_MODE": spec.mode,
    "MOONBOW_BUILD_NAME": spec.name,
    "MOONBOW_BUILD_NUMBER": spec.number,
    "MOONBOW_DEFINES_FILE": defines_file,
    "MOONBOW_ARTIFACTS": artifacts,
  }
  if options.device_id is Some(id) {
    env["MOONBOW_DEVICE_ID"] = id
  }
  match platform {
    "android" => {
      env["MOONBOW_ANDROID_ABIS"] = options.abis.join(",")
      env["MOONBOW_ANDROID_SPLIT_PER_ABI"] = if options.split_per_abi {
        "1"
      } else {
        "0"
      }
    }
    "ohos" => env["MOONBOW_OHOS_ABIS"] = options.abis.join(",")
    "ios" => {
      env["MOONBOW_IOS_SIMULATOR"] = if options.simulator { "1" } else { "0" }
      env["MOONBOW_IOS_CODESIGN"] = if options.codesign { "1" } else { "0" }
      env["MOONBOW_IOS_EXPORT_METHOD"] = options.export_method.unwrap_or(
        "app-store",
      )
      if options.export_options_plist is Some(path) {
        env["MOONBOW_IOS_EXPORT_OPTIONS_PLIST"] = path
      }
    }
    _ => ()
  }
  env
}

///|
/// 桌面构建只需要 appinfo 和输出目录用的几个变量。
fn desktop_env(
  spec : BuildSpec,
  defines_file : String,
  output_dir~ : String,
) -> Map[String, String] {
  {
    "MOONBOW_PLATFORM": "desktop",
    "MOONBOW_OUTPUT_DIR": output_dir,
    "MOONBOW_BUILD_MODE": spec.mode,
    "MOONBOW_BUILD_NAME": spec.name,
    "MOONBOW_BUILD_NUMBER": spec.number,
    "MOONBOW_DEFINES_FILE": defines_file,
  }
}
