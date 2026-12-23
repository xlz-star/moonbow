///|
priv enum Target {
  Desktop
  /// 平台和动作：ios 的 run、build、ipa，android 的 run、apk、appbundle，ohos 的 run、
  /// hap、app
  Mobile(String, String)
  /// 浏览器：build 或 run，产物是静态目录（见 docs/host-web.md）
  Web(String)
}

///|
#derive(FromJson)
priv struct ProjectConfig {
  default_target : String?
  mobile_script : String?
  /// 应用版本 `x.y.z+N`，相当于 pubspec.yaml 的 version
  version : String?
}

///|
async fn project_config() -> ProjectConfig {
  let path = "moonbow.json"
  if !@fs.exists(path) {
    return { default_target: None, mobile_script: None, version: None, }
  }
  let data = @fs.read_file(path)
  @json.from_json(@json.parse(data.text()))
}

///|
fn resolve_target(target : String, run~ : Bool, host~ : String) -> Target raise {
  if target == "desktop" || target == host {
    return Desktop
  }
  match target {
    "macos" | "windows" | "linux" =>
      raise Failure("本机只能构建 \{host} 桌面应用")
    "ios" | "ipa" if host != "macos" =>
      raise Failure("iOS 需要 macOS 和 Xcode")
    "android" | "apk" | "appbundle" | "aab" | "ohos" | "hap" | "app" if host ==
      "windows" =>
      raise Failure("Android 和鸿蒙构建脚本需要 macOS 或 Linux")
    "web" if host == "windows" =>
      raise Failure("Web 构建脚本需要 macOS 或 Linux")
    _ => ()
  }
  match (run, target) {
    (true, "web") => Web("run")
    (false, "web") => Web("build")
    (true, "ios" | "android" | "ohos") => Mobile(target, "run")
    (false, "apk" | "android") => Mobile("android", "apk")
    (false, "appbundle" | "aab") => Mobile("android", "appbundle")
    (false, "ios") => Mobile("ios", "build")
    (false, "ipa") => Mobile("ios", "ipa")
    (false, "hap" | "ohos") => Mobile("ohos", "hap")
    (false, "app") => Mobile("ohos", "app")
    _ =>
      raise Failure("不支持的目标 \{target}，请用 --help 查看用法")
  }
}

///|
/// 通过 Moon 解析依赖，保持工作区源码和应用选定的注册表版本一致。
#derive(FromJson)
priv struct PackageTree {
  root : Array[Int32]
  nodes : Array[Json]
}

///|
async fn package_tree(cwd~ : String = ".") -> PackageTree {
  let (code, data) = @process.collect_stdout(
    "moon",
    ["tree", "--package", "--target", "native", "--json"],
    cwd~,
  )
  if code != 0 {
    @stdio.stderr.write(data)
    @env.exit(code)
  }
  @json.from_json(@json.parse(data.text()))
}

///|
fn project_paths(tree : PackageTree) -> (String, String) raise {
  guard tree.root is [index, ..] &&
    tree.nodes.get(index) is Some(Object({ "module": String(name), .. })) else {
    raise Failure("当前应用没有 MoonBit 包")
  }
  let app = name.split("/").last().unwrap().to_owned()
  for pkg in tree.nodes {
    if pkg
      is Object({ "module": String("xlz-star/moonbow"), "source": source, .. }) {
      match source {
        Object({ "path": String(path), .. }) => return (app, path)
        Object({ "kind": String("registry"), .. }) =>
          return (app, ".mooncakes/xlz-star/moonbow")
        _ => raise Failure("无法定位 Moonbow 依赖的源码目录")
      }
    }
  }
  raise Failure(
    "当前应用尚未依赖 xlz-star/moonbow，请先运行 moon add xlz-star/moonbow",
  )
}

///|
/// moon.mod 里 `键 = "值"` 的值。
fn manifest_field(manifest : String, key : String) -> String? {
  for line in manifest.split("\n") {
    let line = line.trim()
    guard line.has_prefix(key) else { continue }
    let rest = line[key.length():].trim()
    guard rest.has_prefix("=") else { continue }
    let value = rest[1:].trim()
    if value.length() >= 2 && value.has_prefix("\"") && value.has_suffix("\"") {
      return Some(value[1:value.length() - 1].to_owned())
    }
  }
  None
}

///|
/// 原生工程里写的应用标识，热重载要用它连接设备上的应用。
fn project_bundle_id(platform : String, file : String) -> String? {
  let (key, quote) = match platform {
    "ios" => ("PRODUCT_BUNDLE_IDENTIFIER", false)
    "android" => ("applicationId", true)
    _ => ("\"bundleName\"", true)
  }
  for line in file.split("\n") {
    let line = line.trim()
    guard line.has_prefix(key) else { continue }
    let rest = line[key.length():].trim_start()
    guard rest.has_prefix("=") || rest.has_prefix(":") else { continue }
    let value = rest[1:].trim().trim_end(chars=",")
    if !quote {
      return Some(value.to_owned())
    }
    if value.length() >= 2 && value.has_prefix("\"") && value.has_suffix("\"") {
      return Some(value[1:value.length() - 1].to_owned())
    }
  }
  None
}

///|
let bundle_files : Map[String, String] = {
  "ios": "ios/Config/App.xcconfig",
  "android": "android/app/build.gradle.kts",
  "ohos": "ohos/AppScope/app.json5",
}

///|
/// 一次构建：版本、模式、常量写好，产物清单清空。
priv struct Prepared {
  spec : BuildSpec
  defines_file : String
  artifacts : String
}

///|
async fn prepare_build(
  args : @argparse.Matches,
  config : ProjectConfig,
  platform : String,
  run~ : Bool,
) -> Prepared {
  let mode = build_mode(args.flags, run~, web=platform == "web")
  let manifest = @fs.read_file("moon.mod").text()
  let (name, number) = resolve_version(
    config.version,
    manifest_field(manifest, "version"),
    value(args, "build-name"),
    value(args, "build-number"),
  )
  let defines = Map([])
  for path in args.values.get("define-from-file").unwrap_or([]) {
    guard @fs.exists(path) else {
      raise Failure("找不到常量文件 \{path}")
    }
    for key, v in parse_define_file(path, @fs.read_file(path).text()) {
      defines[key] = v
    }
  }
  for item in args.values.get("define").unwrap_or([]) {
    let (key, v) = parse_define(item)
    defines[key] = v
  }
  // Xcode 会保留常量文件路径。其他平台或开发会话不能改写它或清空本次产物。
  let base = @fs.realpath(".") + "/_build"
  let dir = if args.flags.get("watch") == Some(true) {
    "\{base}/moonbow-watch/\{platform}"
  } else {
    "\{base}/moonbow/\{platform}/\{mode}"
  }
  @fs.mkdir(dir, recursive=true, allow_exist=true)
  let defines_file = dir + "/defines.json"
  @fs.write_file(defines_file, defines_json(defines))
  let artifacts = dir + "/artifacts.txt"
  @fs.write_file(artifacts, "")
  { spec: { mode, name, number, }, defines_file, artifacts, }
}

///|
/// 列出构建脚本报告的产物，路径相对应用根目录。
async fn print_artifacts(prepared : Prepared) -> Unit {
  guard @fs.exists(prepared.artifacts) else { return }
  let root = @fs.realpath(".") + "/"
  let lines = @fs.read_file(prepared.artifacts).text().split("\n").collect()
  let paths = lines.filter(line => !line.is_empty())
  guard !paths.is_empty() else { return }
  println(
    "\n✓ \{prepared.spec.mode} 构建完成，版本 \{prepared.spec.name}+\{prepared.spec.number}",
  )
  for path in paths {
    let shown = if path.has_prefix(root) {
      path[root.length():].to_owned()
    } else {
      path.to_owned()
    }
    let size = if @fs.exists(path) && @fs.kind(path) is Regular {
      let bytes = @fs.file_size(path).to_double()
      let mb = (bytes / 1048576.0 * 10.0).round() / 10.0
      "（\{mb} MB）"
    } else {
      ""
    }
    println("  \{shown}\{size}")
  }
}

///|
fn plugin_env(args : @argparse.Matches) -> Map[String, String] {
  if args.flags.get("locked") == Some(true) {
    { "MOONBOW_PLUGINS_LOCKED": "1" }
  } else {
    Map([])
  }
}

///|
/// 框架负责生成编译器包装，旧框架和没有 Moonbow 依赖的测试包沿用 moon 默认行为。
async fn desktop_plugins(
  tree : PackageTree,
  entry : String,
  env : Map[String, String],
) -> Unit {
  guard tree.nodes.any(node => {
    node is Object({ "module": String("xlz-star/moonbow"), .. })
  }) else {
    return
  }
  let (_, framework) = project_paths(tree)
  let script = "\{framework}/scripts/lib/plugins.cjs"
  guard @fs.exists(script) else { return }
  let (status, output) = @process.collect_stdout(
    "node",
    [script, "desktop", host_os(), entry],
    extra_env=env,
  )
  if status != 0 {
    @env.exit(status)
  }
  let extra : Map[String, String] = @json.from_json(@json.parse(output.text()))
  for key, value in extra {
    env[key] = value
  }
}

///|
async fn desktop(
  command : String,
  args : @argparse.Matches,
  config : ProjectConfig,
) -> Int32 {
  let run = command == "run"
  let prepared = prepare_build(args, config, "desktop", run~)
  let profile = if prepared.spec.mode == "debug" {
    "--debug"
  } else {
    "--release"
  }
  let env = desktop_env(prepared.spec, prepared.defines_file)
  for key, value in plugin_env(args) {
    env[key] = value
  }
  desktop_plugins(package_tree(), "main", env)
  if run {
    return @process.run(
      "moon",
      [command, "main", "--target", "native", profile],
      extra_env=env,
    )
  }
  // 构建成功时 moon 在标准输出列出产物（包、后端、绝对路径）。不在工作区里时路径不带
  // 模块名，所以读它的输出，不自己拼路径。
  let (status, output) = @process.collect_stdout(
    "moon",
    ["build", "main", "--target", "native", profile],
    extra_env=env,
  )
  let text = output.text()
  @stdio.stdout.write(text)
  if status == 0 {
    @fs.write_file(prepared.artifacts, moon_artifacts(text).join("\n") + "\n")
    print_artifacts(prepared)
  }
  status
}

///|
/// `moon build` 输出里的产物路径：`  <包>  <后端>  <绝对路径>` 这样的行。
fn moon_artifacts(output : String) -> Array[String] {
  let paths = []
  for line in output.split("\n") {
    let fields = line
      .split(" ")
      .filter(field => !field.is_empty())
      .map(field => field.to_owned())
      .collect()
    if fields is [_, "native", path, ..] && path.has_prefix("/") {
      // 路径里可能有空格：第三列起都是路径
      paths.push(fields[2:].join(" "))
    }
  }
  paths
}

///|
/// 命令行里和打包有关的选项。
async fn pack_options_from(
  args : @argparse.Matches,
  platform : String,
) -> PackOptions {
  let target_platforms = args.values.get("target-platform").unwrap_or([])
  {
    abis: target_abis(target_platforms, platform),
    split_per_abi: args.flags.get("split-per-abi") == Some(true),
    simulator: args.flags.get("simulator") == Some(true),
    codesign: args.flags.get("no-codesign") != Some(true),
    export_method: value(args, "export-method"),
    export_options_plist: match value(args, "export-options-plist") {
      Some(path) => {
        guard @fs.exists(path) else {
          raise Failure("找不到导出选项 \{path}")
        }
        Some(@fs.realpath(path))
      }
      None => None
    },
    device_id: value(args, "device-id"),
  }
}

///|
/// 浏览器目标：构建脚本是 scripts/app/web.sh，入口包是 cmd/web。产物是静态目录
/// `_build/web/<应用名>/`，run 再在本机起服务（端口用环境变量 MOONBOW_WEB_PORT）。
async fn web(
  action : String,
  args : @argparse.Matches,
  config : ProjectConfig,
) -> Int32 {
  let entry = "cmd/web"
  guard @fs.exists(entry + "/moon.pkg") else {
    raise Failure(
      "缺少 Web 入口 \{entry}/moon.pkg：新建一个 wasm-gc 可执行包，在 main 里调用 @web.run，见 docs/host-web.md",
    )
  }
  guard args.values.get("device-id") is None else {
    raise Failure("Web 不接受 --device-id")
  }
  let options = pack_options_from(args, "web")
  let target_platforms = args.values.get("target-platform").unwrap_or([])
  check_options("web", action, options, !target_platforms.is_empty())
  let (app, root) = project_paths(package_tree())
  let script = "\{root}/scripts/app/web.sh"
  guard @fs.exists(script) else {
    raise Failure(
      "找不到 \{script}，请先 mb upgrade 升级 Moonbow 框架依赖",
    )
  }
  let run = action == "run"
  let prepared = prepare_build(args, config, "web", run~)
  let env = script_env(
    platform="web",
    action~,
    entry~,
    app~,
    app_root=@fs.realpath("."),
    framework=@fs.realpath(root),
    spec=prepared.spec,
    options~,
    defines_file=prepared.defines_file,
    artifacts=prepared.artifacts,
  )
  for key, value in plugin_env(args) {
    env[key] = value
  }
  let status = @process.run("sh", [script, action, entry], extra_env=env)
  if status == 0 && !run {
    print_artifacts(prepared)
  }
  status
}

///|
async fn mobile(
  platform : String,
  action : String,
  args : @argparse.Matches,
  config : ProjectConfig,
  watch~ : Bool,
) -> Int32 {
  let entry = "cmd/" + platform
  guard @fs.exists(entry + "/moon.pkg") else {
    raise Failure(
      "缺少移动端入口 \{entry}/moon.pkg，请运行 mb create --platforms \{platform} .",
    )
  }
  let mobile_script = config.mobile_script
  let (app, root) = project_paths(package_tree())
  let script = match mobile_script {
    Some(path) => "./" + path
    None => "\{root}/scripts/app/\{platform}.sh"
  }
  guard @fs.exists(script) else {
    raise Failure(
      "找不到 \{script}，请检查 moonbow.json 和 Moonbow 依赖（需要 0.7.0 以上）",
    )
  }
  let run = action == "run"
  let prepared = prepare_build(args, config, platform, run~)
  guard !watch || prepared.spec.mode == "debug" else {
    raise Failure(
      "--watch 只用于开发，不能与 --profile、--release 同用",
    )
  }
  let target_platforms = args.values.get("target-platform").unwrap_or([])
  let options = pack_options_from(args, platform)
  check_options(platform, action, options, !target_platforms.is_empty())
  let options = if !options.abis.is_empty() || platform == "ios" {
    options
  } else if platform == "android" && run {
    // 运行时只编译设备的 ABI。
    let adb_args = match options.device_id {
      Some(id) => ["-s", id, "shell", "getprop", "ro.product.cpu.abi"]
      None => ["shell", "getprop", "ro.product.cpu.abi"]
    }
    let (status, cpu) = @process.collect_stdout(android_adb(), adb_args)
    if status != 0 {
      return status
    }
    { ..options, abis: [cpu.text().trim().to_owned()], }
  } else if platform == "android" {
    // 和 Flutter 一样，默认打 arm64 和 x64 两种。
    { ..options, abis: ["arm64-v8a", "x86_64"], }
  } else {
    { ..options, abis: ["arm64-v8a"], }
  }
  let app_root = @fs.realpath(".")
  let env = script_env(
    platform~,
    action~,
    entry~,
    app~,
    app_root~,
    framework=@fs.realpath(root),
    spec=prepared.spec,
    options~,
    defines_file=prepared.defines_file,
    artifacts=prepared.artifacts,
  )
  for key, value in plugin_env(args) {
    env[key] = value
  }
  if watch {
    let bundle = match bundle_files.get(platform) {
      Some(file) if @fs.exists(file) =>
        project_bundle_id(platform, @fs.read_file(file).text())
      _ => None
    }
    if bundle is Some(id) {
      env["BUNDLE_ID"] = id
    }
    return watch_project(platform, entry, script, mobile_script, env)
  }
  let status = if mobile_script is Some(_) {
    @process.run("sh", [script, platform, action, entry], extra_env=env)
  } else {
    @process.run("sh", [script, action, entry], extra_env=env)
  }
  if status == 0 {
    print_artifacts(prepared)
  }
  status
}
