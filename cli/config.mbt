// `moonbow.json` 的构建、运行默认值和命名变体。字段都可以省略，命令行参数优先于
// 变体，变体又优先于 `build`/`run` 段；`default_target` 仍然作为目标的后备默认值。

///|
/// 一段 `build` 或 `run` 的默认值；字段为空表示没有写。
priv struct CommandDefaults {
  target : String?
  mode : String?
  target_platforms : Array[String]?
  split_per_abi : Bool?
  simulator : Bool?
  codesign : Bool?
  export_method : String?
  export_options_plist : String?
  device_id : String?
  defines : Map[String, String]
  defines_from : Array[String]?
}

///|
priv struct ProjectVariant {
  build : CommandDefaults?
  run : CommandDefaults?
}

///|
priv struct ProjectConfig {
  default_target : String?
  mobile_script : String?
  version : String?
  assets : Json?
  fonts : Json?
  links : Json?
  desktop : Json?
  build : CommandDefaults
  run : CommandDefaults
  variants : Map[String, ProjectVariant]
}

///|
/// 合并项目配置和变体以后的一组默认值，以及每个值的来源。
priv struct ResolvedDefaults {
  target : String
  mode : String
  target_platforms : Array[String]
  split_per_abi : Bool
  simulator : Bool
  codesign : Bool
  export_method : String?
  export_options_plist : String?
  device_id : String?
  defines : Map[String, String]
  define_sources : Map[String, String]
  defines_from : Array[String]
  sources : Map[String, String]
}

///|
let config_build_targets : Array[String] = [
  "desktop", "macos", "windows", "linux", "web", "android", "ios", "apk", "appbundle",
  "aab", "ipa", "ohos", "hap", "app",
]

///|
let config_run_targets : Array[String] = [
  "desktop", "macos", "windows", "linux", "web", "android", "ios", "ohos",
]

///|
let config_modes : Array[String] = ["debug", "profile", "release"]

///|
fn config_root_fields() -> Array[String] {
  [
    "default_target", "mobile_script", "version", "assets", "fonts", "links", "desktop",
    "l10n", "watch", "build", "run", "variants",
  ]
}

///|
fn config_build_fields() -> Array[String] {
  [
    "target", "mode", "target_platform", "split_per_abi", "simulator", "codesign",
    "export_method", "export_options_plist", "defines", "defines_from",
  ]
}

///|
fn config_run_fields() -> Array[String] {
  ["target", "mode", "target_platform", "device_id", "defines", "defines_from"]
}

///|
fn config_json_object(value : Json, at : String) -> Map[String, Json] raise {
  match value {
    Object(object) => object
    _ => raise Failure("\{at} 应当是对象")
  }
}

///|
fn config_check_keys(
  object : Map[String, Json],
  allowed : Array[String],
  at : String,
) -> Unit raise {
  for key, _ in object {
    if !allowed.contains(key) {
      raise Failure(
        "\{at} 有未知字段 \{key}，可用：\{allowed.join("、")}",
      )
    }
  }
}

///|
fn config_get_string(
  object : Map[String, Json],
  key : String,
  path : String,
) -> String? raise {
  match object.get(key) {
    None => None
    Some(String(value)) => Some(value)
    Some(_) => raise Failure("\{path} 应当是字符串")
  }
}

///|
fn config_get_bool(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Bool? raise {
  match object.get(key) {
    None => None
    Some(True) => Some(true)
    Some(False) => Some(false)
    Some(_) => raise Failure("\{path} 应当是 true 或 false")
  }
}

///|
fn config_get_string_list(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Array[String]? raise {
  match object.get(key) {
    None => None
    Some(Array(items)) => {
      let result = []
      for item in items {
        guard item is String(text) else {
          raise Failure("\{path} 应当是字符串数组")
        }
        if text.is_empty() {
          raise Failure("\{path} 不能包含空字符串")
        }
        result.push(text)
      }
      Some(result)
    }
    Some(_) => raise Failure("\{path} 应当是字符串数组")
  }
}

///|
fn config_get_target_platforms(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Array[String]? raise {
  match object.get(key) {
    None => None
    Some(String(text)) => {
      let value = text.trim().to_owned()
      if value.is_empty() {
        raise Failure("\{path} 不能是空字符串")
      }
      Some([value])
    }
    Some(Array(items)) => {
      let result : Array[String] = []
      for item in items {
        guard item is String(text) else {
          raise Failure("\{path} 应当是字符串或字符串数组")
        }
        let value = text.trim().to_owned()
        if value.is_empty() {
          raise Failure("\{path} 不能包含空字符串")
        }
        result.push(value)
      }
      Some(result)
    }
    Some(_) => raise Failure("\{path} 应当是字符串或字符串数组")
  }
}

///|
fn config_get_defines(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Map[String, String] raise {
  let result = Map([])
  match object.get(key) {
    None => ()
    Some(Object(values)) =>
      for key, value in values {
        result[key] = json_define_value(path, key, value)
      }
    Some(_) => raise Failure("\{path} 应当是对象")
  }
  result
}

///|
fn config_parse_defaults(
  value : Json,
  at : String,
  run~ : Bool,
) -> CommandDefaults raise {
  let object = config_json_object(value, at)
  let allowed = if run { config_run_fields() } else { config_build_fields() }
  config_check_keys(object, allowed, at)
  let target = match config_get_string(object, "target", "\{at}.target") {
    Some(text) => {
      let targets = if run { config_run_targets } else { config_build_targets }
      if !targets.contains(text) {
        raise Failure(
          "\{at}.target 不支持 \{text}，可用：\{targets.join("、")}",
        )
      }
      Some(text)
    }
    None => None
  }
  let mode = match config_get_string(object, "mode", "\{at}.mode") {
    Some(text) => {
      if !config_modes.contains(text) {
        raise Failure(
          "\{at}.mode 只能是 debug、profile 或 release：\{text}",
        )
      }
      Some(text)
    }
    None => None
  }
  let target_platforms = config_get_target_platforms(
    object,
    "target_platform",
    "\{at}.target_platform",
  )
  let defines = config_get_defines(object, "defines", "\{at}.defines")
  let defines_from = config_get_string_list(
    object,
    "defines_from",
    "\{at}.defines_from",
  )
  let split_per_abi = config_get_bool(
    object,
    "split_per_abi",
    "\{at}.split_per_abi",
  )
  let simulator = config_get_bool(object, "simulator", "\{at}.simulator")
  let codesign = config_get_bool(object, "codesign", "\{at}.codesign")
  let export_method = match
    config_get_string(object, "export_method", "\{at}.export_method") {
    Some(choice) => {
      if !export_method_allowed(choice) {
        raise Failure(
          "\{at}.export_method 不支持 \{choice}，可用：app-store、ad-hoc、development、enterprise",
        )
      }
      Some(choice)
    }
    None => None
  }
  let export_options_plist = config_get_string(
    object,
    "export_options_plist",
    "\{at}.export_options_plist",
  )
  let device_id = config_get_string(object, "device_id", "\{at}.device_id")
  {
    target,
    mode,
    target_platforms,
    split_per_abi,
    simulator,
    codesign,
    export_method,
    export_options_plist,
    device_id,
    defines,
    defines_from,
  }
}

///|
/// 解析 `moonbow.json` 的 JSON 值。未知字段、类型错误和不认识的模式直接报错。
fn parse_project_config(value : Json) -> ProjectConfig raise {
  let object = config_json_object(value, "moonbow.json")
  config_check_keys(object, config_root_fields(), "moonbow.json")
  let default_target = match
    config_get_string(
      object, "default_target", "moonbow.json 的 default_target",
    ) {
    Some(target) => {
      if !config_build_targets.contains(target) {
        raise Failure(
          "moonbow.json 的 default_target 不支持 \{target}，可用：\{config_build_targets.join("、")}",
        )
      }
      Some(target)
    }
    None => None
  }
  let mobile_script = config_get_string(
    object, "mobile_script", "moonbow.json 的 mobile_script",
  )
  let version = config_get_string(object, "version", "moonbow.json 的 version")
  let assets = match object.get("assets") {
    None => None
    Some(value) => {
      if !(value is Array(_)) {
        raise Failure("moonbow.json 的 assets 应当是数组")
      }
      Some(value)
    }
  }
  let fonts = match object.get("fonts") {
    None => None
    Some(value) => {
      if !(value is Array(_)) {
        raise Failure("moonbow.json 的 fonts 应当是数组")
      }
      Some(value)
    }
  }
  let links = match object.get("links") {
    None => None
    Some(value) => {
      if !(value is Object(_)) {
        raise Failure("moonbow.json 的 links 应当是对象")
      }
      Some(value)
    }
  }
  let desktop = match object.get("desktop") {
    None => None
    Some(value) => {
      if !(value is Object(_)) {
        raise Failure("moonbow.json 的 desktop 应当是对象")
      }
      Some(value)
    }
  }
  match object.get("l10n") {
    None => ()
    Some(value) =>
      if !(value is Object(_)) {
        raise Failure("moonbow.json 的 l10n 应当是对象")
      }
  }
  match object.get("watch") {
    None => ()
    Some(value) =>
      if !(value is Object(_)) {
        raise Failure("moonbow.json 的 watch 应当是对象")
      }
  }
  let build = match object.get("build") {
    None => empty_command_defaults()
    Some(value) =>
      config_parse_defaults(value, "moonbow.json 的 build", run=false)
  }
  let run = match object.get("run") {
    None => empty_command_defaults()
    Some(value) =>
      config_parse_defaults(value, "moonbow.json 的 run", run=true)
  }
  let variants = match object.get("variants") {
    None => Map([])
    Some(value) => parse_config_variants(value)
  }
  {
    default_target,
    mobile_script,
    version,
    assets,
    fonts,
    links,
    desktop,
    build,
    run,
    variants,
  }
}

///|
fn parse_config_variants(value : Json) -> Map[String, ProjectVariant] raise {
  let object = config_json_object(value, "moonbow.json 的 variants")
  let result = Map([])
  for name, item in object {
    if name.is_empty() {
      raise Failure("moonbow.json 的 variants 的变体名不能为空")
    }
    let at = "moonbow.json 的 variants.\{name}"
    let variant = config_json_object(item, at)
    config_check_keys(variant, ["build", "run"], at)
    let build = match variant.get("build") {
      None => None
      Some(value) =>
        Some(config_parse_defaults(value, "\{at}.build", run=false))
    }
    let run = match variant.get("run") {
      None => None
      Some(value) => Some(config_parse_defaults(value, "\{at}.run", run=true))
    }
    result[name] = { build, run, }
  }
  result
}

///|
fn empty_command_defaults() -> CommandDefaults {
  {
    target: None,
    mode: None,
    target_platforms: None,
    split_per_abi: None,
    simulator: None,
    codesign: None,
    export_method: None,
    export_options_plist: None,
    device_id: None,
    defines: Map([]),
    defines_from: None,
  }
}

///|
fn default_project_config() -> ProjectConfig {
  {
    default_target: None,
    mobile_script: None,
    version: None,
    assets: None,
    fonts: None,
    links: None,
    desktop: None,
    build: empty_command_defaults(),
    run: empty_command_defaults(),
    variants: Map([]),
  }
}

///|
async fn project_config() -> ProjectConfig {
  let path = "moonbow.json"
  if !@fs.exists(path) {
    return default_project_config()
  }
  let text = @fs.read_file(path).text()
  let value = @json.parse(text) catch {
    err =>
      raise Failure("moonbow.json 不是有效的 JSON：\{err.to_string()}")
  }
  parse_project_config(value)
}

///|
fn config_target_action(target : String, run : Bool) -> (String, String)? {
  if run {
    match target {
      "desktop" | "macos" | "windows" | "linux" => Some(("desktop", "run"))
      "web" => Some(("web", "run"))
      "android" => Some(("android", "run"))
      "ios" => Some(("ios", "run"))
      "ohos" => Some(("ohos", "run"))
      _ => None
    }
  } else {
    match target {
      "desktop" | "macos" | "windows" | "linux" => Some(("desktop", "build"))
      "web" => Some(("web", "build"))
      "android" | "apk" => Some(("android", "apk"))
      "appbundle" | "aab" => Some(("android", "appbundle"))
      "ios" => Some(("ios", "build"))
      "ipa" => Some(("ios", "ipa"))
      "ohos" | "hap" => Some(("ohos", "hap"))
      "app" => Some(("ohos", "app"))
      _ => None
    }
  }
}

///|
fn config_pick_string(
  variant_value : String?,
  variant_source : String,
  section_value : String?,
  section_source : String,
  default_value : String,
  default_source : String,
) -> (String, String) {
  match variant_value {
    Some(value) => (value, variant_source)
    None =>
      match section_value {
        Some(value) => (value, section_source)
        None => (default_value, default_source)
      }
  }
}

///|
fn config_pick_bool(
  variant_value : Bool?,
  variant_source : String,
  section_value : Bool?,
  section_source : String,
  default_value : Bool,
) -> (Bool, String) {
  match variant_value {
    Some(value) => (value, variant_source)
    None =>
      match section_value {
        Some(value) => (value, section_source)
        None => (default_value, "内置默认")
      }
  }
}

///|
fn config_pick_array(
  variant_value : Array[String]?,
  variant_source : String,
  section_value : Array[String]?,
  section_source : String,
) -> (Array[String], String) {
  match variant_value {
    Some(value) => (value, variant_source)
    None =>
      match section_value {
        Some(value) => (value, section_source)
        None => ([], "内置默认")
      }
  }
}

///|
fn config_pick_optional(
  variant_value : String?,
  variant_source : String,
  section_value : String?,
  section_source : String,
) -> (String?, String) {
  match variant_value {
    Some(value) => (Some(value), variant_source)
    None =>
      match section_value {
        Some(value) => (Some(value), section_source)
        None => (None, "内置默认")
      }
  }
}

///|
/// 合并项目配置和选中的变体。`target_override` 只用于让运行默认模式按实际目标决定
/// （例如 Web 的 run 默认 profile），本身不写入配置。
async fn resolve_defaults(
  config : ProjectConfig,
  run~ : Bool,
  variant~ : String? = None,
  target_override~ : String? = None,
) -> ResolvedDefaults {
  let variant_section = match variant {
    None => None
    Some(name) =>
      match config.variants.get(name) {
        Some(value) => Some(value)
        None => {
          let names = config.variants.keys().collect()
          names.sort()
          let available = if names.is_empty() {
            "（没有配置 variants）"
          } else {
            names.join("、")
          }
          raise Failure(
            "moonbow.json 的 variants 里没有 \{name}，可用：\{available}",
          )
        }
      }
  }
  let variant_command = match variant_section {
    None => empty_command_defaults()
    Some(value) =>
      match (if run { value.run } else { value.build }) {
        None => empty_command_defaults()
        Some(defaults) => defaults
      }
  }
  let section = if run { config.run } else { config.build }
  let command = if run { "run" } else { "build" }
  let variant_name = variant.unwrap_or("")
  let variant_prefix = "moonbow.json > variants.\{variant_name}.\{command}"
  let section_prefix = "moonbow.json > \{command}"
  let sources = Map([])
  let (target, target_source) = match target_override {
    Some(value) => (value, "命令行")
    None =>
      config_pick_string(
        variant_command.target,
        "\{variant_prefix}.target",
        section.target,
        "\{section_prefix}.target",
        config.default_target.unwrap_or("desktop"),
        if config.default_target is Some(_) {
          "moonbow.json > default_target"
        } else {
          "内置默认"
        },
      )
  }
  sources["target"] = target_source
  let (mode, mode_source) = config_pick_string(
    variant_command.mode,
    "\{variant_prefix}.mode",
    section.mode,
    "\{section_prefix}.mode",
    if run && target == "web" {
      "profile"
    } else if run {
      "debug"
    } else {
      "release"
    },
    "内置默认",
  )
  sources["mode"] = mode_source
  let (platform, action) = match config_target_action(target, run) {
    Some(pair) => pair
    None => ("", "")
  }
  let (configured_platforms, configured_platforms_source) = config_pick_array(
    variant_command.target_platforms,
    "\{variant_prefix}.target_platform",
    section.target_platforms,
    "\{section_prefix}.target_platform",
  )
  let platform_supported = platform is ("android" | "ohos")
  let target_platforms = if platform_supported {
    configured_platforms
  } else {
    []
  }
  sources["target_platform"] = if platform_supported {
    configured_platforms_source
  } else {
    "不适用"
  }
  if platform_supported && !target_platforms.is_empty() {
    target_abis(target_platforms, platform) |> ignore
  }
  let (configured_split, configured_split_source) = config_pick_bool(
    variant_command.split_per_abi,
    "\{variant_prefix}.split_per_abi",
    section.split_per_abi,
    "\{section_prefix}.split_per_abi",
    false,
  )
  let split_applies = platform == "android" && action == "apk"
  let split_per_abi = if split_applies { configured_split } else { false }
  sources["split_per_abi"] = if split_applies {
    configured_split_source
  } else {
    "不适用"
  }
  let (configured_simulator, configured_simulator_source) = config_pick_bool(
    variant_command.simulator,
    "\{variant_prefix}.simulator",
    section.simulator,
    "\{section_prefix}.simulator",
    false,
  )
  let simulator_applies = platform == "ios" && action == "build"
  let simulator = if simulator_applies { configured_simulator } else { false }
  sources["simulator"] = if simulator_applies {
    configured_simulator_source
  } else {
    "不适用"
  }
  let (configured_codesign, configured_codesign_source) = config_pick_bool(
    variant_command.codesign,
    "\{variant_prefix}.codesign",
    section.codesign,
    "\{section_prefix}.codesign",
    true,
  )
  let codesign_applies = platform == "ios" && action is ("build" | "ipa")
  let codesign = if codesign_applies { configured_codesign } else { true }
  sources["codesign"] = if codesign_applies {
    configured_codesign_source
  } else {
    "不适用"
  }
  let ipa = platform == "ios" && action == "ipa"
  let (configured_export_method, configured_export_method_source) = config_pick_optional(
    variant_command.export_method,
    "\{variant_prefix}.export_method",
    section.export_method,
    "\{section_prefix}.export_method",
  )
  let export_method = if ipa { configured_export_method } else { None }
  sources["export_method"] = if ipa {
    configured_export_method_source
  } else {
    "不适用"
  }
  let (configured_plist, configured_plist_source) = config_pick_optional(
    variant_command.export_options_plist,
    "\{variant_prefix}.export_options_plist",
    section.export_options_plist,
    "\{section_prefix}.export_options_plist",
  )
  let export_options_plist = if ipa { configured_plist } else { None }
  sources["export_options_plist"] = if ipa {
    configured_plist_source
  } else {
    "不适用"
  }
  let (configured_device_id, configured_device_id_source) = config_pick_optional(
    variant_command.device_id,
    "\{variant_prefix}.device_id",
    section.device_id,
    "\{section_prefix}.device_id",
  )
  let device_applies = platform is ("android" | "ios" | "ohos")
  let device_id = if device_applies { configured_device_id } else { None }
  sources["device_id"] = if device_applies {
    configured_device_id_source
  } else {
    "不适用"
  }
  let (defines_from, defines_from_source) = config_pick_array(
    variant_command.defines_from,
    "\{variant_prefix}.defines_from",
    section.defines_from,
    "\{section_prefix}.defines_from",
  )
  sources["defines_from"] = defines_from_source
  let defines = Map([])
  let define_sources = Map([])
  for path in defines_from {
    guard @fs.exists(path) else {
      raise Failure(
        "找不到常量文件 \{path}（来自 \{defines_from_source}）",
      )
    }
    let content = @fs.read_file(path).text()
    for key, value in parse_define_file(path, content) {
      defines[key] = value
      define_sources[key] = path
    }
  }
  for key, value in section.defines {
    defines[key] = value
    define_sources[key] = "\{section_prefix}.defines"
  }
  if variant is Some(_) {
    for key, value in variant_command.defines {
      defines[key] = value
      define_sources[key] = "\{variant_prefix}.defines"
    }
  }
  {
    target,
    mode,
    target_platforms,
    split_per_abi,
    simulator,
    codesign,
    export_method,
    export_options_plist,
    device_id,
    defines,
    define_sources,
    defines_from,
    sources,
  }
}

///|
fn config_source(sources : Map[String, String], key : String) -> String {
  sources.get(key).unwrap_or("内置默认")
}

///|
fn config_optional_text(value : String?) -> String {
  match value {
    Some(text) => text
    None => "(未设置)"
  }
}

///|
fn config_bool_text(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

///|
fn config_append_defines(
  lines : Array[String],
  defaults : ResolvedDefaults,
) -> Unit {
  let keys = defaults.defines.keys().collect()
  keys.sort()
  if keys.is_empty() {
    lines.push("  defines = (无)")
    return
  }
  for key in keys {
    lines.push(
      "  defines.\{key} = \{defaults.defines[key]}  [\{config_source(defaults.define_sources, key)}]",
    )
  }
}

///|
fn config_format_section(
  lines : Array[String],
  defaults : ResolvedDefaults,
  run~ : Bool,
) -> Unit {
  let command = if run { "run" } else { "build" }
  lines.push("\{command}:")
  lines.push(
    "  target = \{defaults.target}  [\{config_source(defaults.sources, "target")}]",
  )
  lines.push(
    "  mode = \{defaults.mode}  [\{config_source(defaults.sources, "mode")}]",
  )
  let platforms = if defaults.target_platforms.is_empty() {
    "(无)"
  } else {
    defaults.target_platforms.join(",")
  }
  lines.push(
    "  target_platform = \{platforms}  [\{config_source(defaults.sources, "target_platform")}]",
  )
  if run {
    lines.push(
      "  device_id = \{config_optional_text(defaults.device_id)}  [\{config_source(defaults.sources, "device_id")}]",
    )
  } else {
    lines.push(
      "  split_per_abi = \{config_bool_text(defaults.split_per_abi)}  [\{config_source(defaults.sources, "split_per_abi")}]",
    )
    lines.push(
      "  simulator = \{config_bool_text(defaults.simulator)}  [\{config_source(defaults.sources, "simulator")}]",
    )
    lines.push(
      "  codesign = \{config_bool_text(defaults.codesign)}  [\{config_source(defaults.sources, "codesign")}]",
    )
    lines.push(
      "  export_method = \{config_optional_text(defaults.export_method)}  [\{config_source(defaults.sources, "export_method")}]",
    )
    lines.push(
      "  export_options_plist = \{config_optional_text(defaults.export_options_plist)}  [\{config_source(defaults.sources, "export_options_plist")}]",
    )
  }
  if !defaults.defines_from.is_empty() {
    lines.push(
      "  defines_from = \{defaults.defines_from.join(",")}  [\{config_source(defaults.sources, "defines_from")}]",
    )
  }
  config_append_defines(lines, defaults)
}

///|
async fn config_show(variant : String?) -> Unit {
  let config = project_config()
  let build = resolve_defaults(config, run=false, variant~)
  let run = resolve_defaults(config, run=true, variant~)
  let lines = []
  if variant is Some(name) {
    lines.push("variant = \{name}")
  }
  config_format_section(lines, build, run=false)
  config_format_section(lines, run, run=true)
  @stdio.stdout.write(lines.join("\n") + "\n")
}

///|
async fn config_check(variant : String?) -> Unit {
  let config = project_config()
  resolve_defaults(config, run=false, variant~) |> ignore
  resolve_defaults(config, run=true, variant~) |> ignore
  // 资源和桌面配置的详细校验仍由框架脚本负责，这里复用它们，让 config check
  // 在构建之前就能发现全部问题。
  if config.assets is Some(_) ||
    config.fonts is Some(_) ||
    config.links is Some(_) ||
    config.desktop is Some(_) {
    let tree = package_tree()
    if has_framework(tree) {
      let (_, framework) = project_paths(tree)
      if config.assets is Some(_) || config.fonts is Some(_) {
        asset_script(config, framework) |> ignore
      }
      if config.links is Some(_) {
        link_script(config, framework) |> ignore
      }
      if config.desktop is Some(_) {
        bundle_script(config, tree) |> ignore
      }
    }
  }
  let exists = @fs.exists("moonbow.json")
  if exists {
    @stdio.stdout.write("moonbow.json 配置有效\n")
  } else {
    @stdio.stdout.write("没有 moonbow.json，使用内置默认配置\n")
  }
}
