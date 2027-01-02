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
/// 一次构建：版本、模式、常量写好，产物清单清空。`output_dir` 是最终产物的输出根目录
/// （绝对路径，默认 `_build`），中间文件仍在 `_build` 下。
priv struct Prepared {
  spec : BuildSpec
  defines_file : String
  artifacts : String
  output_dir : String
  app_root : String
}

///|
async fn prepare_build(
  args : @argparse.Matches,
  config : ProjectConfig,
  defaults : ResolvedDefaults,
  platform : String,
  run~ : Bool,
) -> Prepared {
  let mode = build_mode(
    args.flags,
    run~,
    web=platform == "web",
    configured=Some(defaults.mode),
  )
  let manifest = @fs.read_file("moon.mod").text()
  let (name, number) = resolve_version(
    config.version,
    manifest_field(manifest, "version"),
    value(args, "build-name"),
    value(args, "build-number"),
  )
  let defines = Map([])
  for key, value in defaults.defines {
    defines[key] = value
  }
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
  let app_root = @fs.realpath(".")
  let base = app_root + "/_build"
  let dir = if args.flags.get("watch") == Some(true) {
    "\{base}/moonbow-watch/\{platform}"
  } else {
    "\{base}/moonbow/\{platform}/\{mode}"
  }
  @fs.mkdir(dir, recursive=true, allow_exist=true)
  let output_dir = defaults.output_dir
  @fs.mkdir(output_dir, recursive=true, allow_exist=true) catch {
    err => raise Failure("无法创建输出目录 \{output_dir}：\{err}")
  }
  let defines_file = dir + "/defines.json"
  @fs.write_file(defines_file, defines_json(defines))
  let artifacts = dir + "/artifacts.txt"
  @fs.write_file(artifacts, "")
  {
    spec: { mode, name, number, },
    defines_file,
    artifacts,
    output_dir,
    app_root,
  }
}

///|
/// 产物路径：相对路径按应用根目录解析，存在时解析符号链接，用于去重。
async fn artifact_path_normalized(path : String, app_root : String) -> String {
  let absolute = config_resolve_absolute_path(path, app_root)
  let exists = @fs.exists(absolute) catch { _ => false }
  let canonical = if exists {
    @fs.realpath(absolute) catch {
      _ => absolute
    }
  } else {
    absolute
  }
  config_normalize_absolute_path(canonical)
}

///|
/// 展示用的路径：在应用根目录下时相对应用根目录，否则是绝对路径。
fn artifact_display_path(path : String, app_root : String) -> String {
  let root = config_normalize_absolute_path(app_root)
  if path.has_prefix(root) && path[root.length():] is ['/' | '\\', .. rest] {
    rest.to_owned()
  } else {
    path
  }
}

///|
fn artifact_format_size(bytes : Int64) -> String {
  let value = bytes.to_double()
  if bytes < 1024L {
    "\{bytes} B"
  } else if bytes < 1048576L {
    let kb = (value / 1024.0 * 10.0).round() / 10.0
    "\{kb} KB"
  } else if bytes < 1073741824L {
    let mb = (value / 1048576.0 * 10.0).round() / 10.0
    "\{mb} MB"
  } else {
    let gb = (value / 1073741824.0 * 10.0).round() / 10.0
    "\{gb} GB"
  }
}

///|
/// 普通文件的大小，目录按里面的文件递归求和。路径不存在或不是文件、目录时返回 `None`。
async fn artifact_size(path : String) -> Int64? {
  let kind = @fs.kind(path) catch { _ => return None }
  match kind {
    Regular => Some(@fs.file_size(path))
    Directory => {
      let mut total = 0L
      let stack = [path]
      while stack.length() > 0 {
        let dir = stack.pop().unwrap()
        let names = @fs.readdir(dir) catch { _ => continue }
        for name in names {
          let child = config_join_path(dir, name)
          let child_kind = @fs.kind(child, follow_symlink=false) catch {
            _ => continue
          }
          match child_kind {
            Regular => total += @fs.file_size(child)
            Directory => stack.push(child)
            _ => ()
          }
        }
      }
      Some(total)
    }
    _ => None
  }
}

///|
/// 构建总结里的目标名：桌面带上当前系统，移动端带上动作。
fn summary_target(platform : String, action : String, host : String) -> String {
  match platform {
    "desktop" => "desktop（\{host}）"
    "web" => "web"
    "ios" =>
      if action == "build" {
        "ios"
      } else if action == "ipa" {
        "ios ipa"
      } else {
        "ios \{action}"
      }
    _ => "\{platform} \{action}"
  }
}

///|
/// 读产物清单并按规范化后的绝对路径去重，保留第一次出现的顺序。
async fn collect_artifacts(prepared : Prepared) -> Array[String] {
  let root = prepared.app_root
  let seen : Map[String, Bool] = Map([])
  let paths : Array[String] = []
  if @fs.exists(prepared.artifacts) {
    let lines = @fs.read_file(prepared.artifacts).text().split("\n").collect()
    for raw in lines {
      let line = if raw.has_suffix("\r") {
        raw[:raw.length() - 1].to_owned()
      } else {
        raw.to_owned()
      }
      if line.is_empty() {
        continue
      }
      let path = artifact_path_normalized(line, root)
      if !seen.contains(path) {
        seen[path] = true
        paths.push(path)
      }
    }
  }
  paths
}

///|
/// 所有构建共用的总结：目标、模式、版本号，以及去重后的产物路径和大小。
/// 产物来自构建脚本写进 `MOONBOW_ARTIFACTS` 的清单，一行一个路径（相对应用根目录或绝对路径）。
async fn print_build_summary(prepared : Prepared, target~ : String) -> Unit {
  let root = prepared.app_root
  let paths = collect_artifacts(prepared)
  // 不用 println：它有缓冲，接到管道时会排到之后启动的子进程的输出后面
  @stdio.stdout.write(
    "\n✓ \{target} \{prepared.spec.mode} 构建完成，版本 \{prepared.spec.name}+\{prepared.spec.number}\n",
  )
  if paths.is_empty() {
    @stdio.stdout.write("  （没有报告产物）\n")
    return
  }
  for path in paths {
    let shown = artifact_display_path(path, root)
    let suffix = match artifact_size(path) {
      Some(bytes) => "（\{artifact_format_size(bytes)}）"
      None => "（未找到）"
    }
    @stdio.stdout.write("  \{shown}\{suffix}\n")
  }
}

///|
/// 一次 `--analyze-size`：链接器写的 map 和结果放在 `dir`，构建成功后由框架的 `script` 分析。
priv struct SizeAnalysis {
  kind : String
  dir : String
  script : String
}

///|
/// 构建之前调用：检查能不能分析，备好目录。没有 `--analyze-size` 时是 `None`。
async fn size_analysis(
  args : @argparse.Matches,
  tree : PackageTree,
  platform : String,
  action : String,
  mode : String,
  options : PackOptions,
) -> SizeAnalysis? {
  let chosen = value(args, "code-size-directory")
  if args.flags.get("analyze-size") != Some(true) {
    guard chosen is None else {
      raise Failure("--code-size-directory 要和 --analyze-size 一起用")
    }
    return None
  }
  let kind = analyze_size_kind(platform, action, mode, options)
  let (_, framework) = project_paths(tree)
  let script = "\{framework}/scripts/lib/analyze-size.cjs"
  guard @fs.exists(script) else {
    raise Failure(
      "--analyze-size 需要更新的 Moonbow 框架，请先运行 mb upgrade",
    )
  }
  let dir = match chosen {
    Some(dir) => dir
    None => {
      let mut index = 1
      while @fs.exists("_build/moonbow_size_\{index}") {
        index += 1
      }
      "_build/moonbow_size_\{index}"
    }
  }
  @fs.mkdir(dir, recursive=true, allow_exist=true)
  Some({ kind, dir: @fs.realpath(dir), script, })
}

///|
/// 传给构建脚本的变量，见 scripts/lib/analyze-size.cjs。
fn SizeAnalysis::add_env(
  self : SizeAnalysis,
  env : Map[String, String],
) -> Unit {
  env["MOONBOW_CODE_SIZE_DIRECTORY"] = self.dir
}

///|
/// 分析这次构建的第一个产物，返回退出码。
async fn SizeAnalysis::run(self : SizeAnalysis, prepared : Prepared) -> Int32 {
  let text = @fs.read_file(prepared.artifacts).text()
  guard text.split("\n").find_first(line => !line.is_empty()) is Some(artifact) else {
    raise Failure("构建脚本没有报告产物，无法分析大小")
  }
  @process.run("node", [self.script, self.kind, self.dir, artifact.to_owned()])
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
fn has_framework(tree : PackageTree) -> Bool {
  tree.nodes.any(node => {
    node is Object({ "module": String("xlz-star/moonbow"), .. })
  })
}

///|
/// 框架负责生成编译器包装，旧框架和没有 Moonbow 依赖的测试包沿用 moon 默认行为。
async fn desktop_plugins(
  tree : PackageTree,
  entry : String,
  env : Map[String, String],
) -> Unit {
  guard has_framework(tree) else { return }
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
/// 声明了应用资源时，编译前先校验声明，返回打包资源的脚本；没有声明时返回 `None`。
async fn asset_script(config : ProjectConfig, framework : String) -> String? {
  guard config.assets is Some(_) || config.fonts is Some(_) else { return None }
  Some(checked_script(framework, "assets", "assets 和 fonts"))
}

///|
/// 同上，声明的是应用能打开的链接。
async fn link_script(config : ProjectConfig, framework : String) -> String? {
  guard config.links is Some(_) else { return None }
  Some(checked_script(framework, "links", "links"))
}

///|
/// 把可执行文件打包成应用的脚本，0.12.0 起的框架才有。编译前先校验 moonbow.json 的 `desktop`。
/// 没有 Moonbow 依赖的包只编译，返回 `None`。
async fn bundle_script(
  config : ProjectConfig,
  tree : PackageTree,
) -> (String, String)? {
  guard has_framework(tree) else { return None }
  let (app, framework) = project_paths(tree)
  if config.desktop is Some(_) {
    return Some((app, checked_script(framework, "desktop", "desktop")))
  }
  let script = "\{framework}/scripts/lib/desktop.cjs"
  if @fs.exists(script) {
    Some((app, script))
  } else {
    None
  }
}

///|
/// 用框架的 `scripts/lib/<name>.cjs` 校验 moonbow.json，有问题时它已经列出每一条，直接退出。
async fn checked_script(
  framework : String,
  name : String,
  fields : String,
) -> String {
  let script = "\{framework}/scripts/lib/\{name}.cjs"
  guard @fs.exists(script) else {
    raise Failure(
      "moonbow.json 的 \{fields} 需要更新的 Moonbow 框架，请先运行 mb upgrade",
    )
  }
  let status = @process.run("node", [script, "check"])
  if status != 0 {
    @env.exit(status)
  }
  script
}

///|
/// 桌面的应用资源和链接的注册文件放在可执行文件旁边的 `name` 目录，返回放好的目录。`command`
/// 按目标目录和可执行文件名给出 node 的参数，没有声明时是 `None`。`record` 记下放过的位置（debug
/// 和 release 的可执行文件不在一处），声明去掉以后，下一次构建据此全部清掉。
async fn place_beside(
  command : ((String, String) -> Array[String])?,
  executables : Array[String],
  name : String,
  record : String,
) -> Array[String] {
  let known = if @fs.exists(record) {
    @fs.read_file(record)
    .text()
    .split("\n")
    .filter(line => !line.is_empty())
    .map(line => line.to_owned())
    .collect()
  } else {
    []
  }
  guard command is Some(command) else {
    for dir in known {
      if @fs.exists(dir) {
        @fs.rmdir(dir, recursive=true)
      }
    }
    if !known.is_empty() {
      @fs.remove(record)
    }
    return []
  }
  let placed = []
  for path in executables {
    let slash = path.rev_find("/").unwrap_or(-1)
    let end = slash.max(path.rev_find("\\").unwrap_or(-1))
    let dir = path[:end + 1].to_owned() + name
    let (status, _) = @process.collect_stdout(
      "node",
      command(dir, path[end + 1:].to_owned()),
    )
    if status != 0 {
      @env.exit(status)
    }
    guard @fs.exists(dir) else { continue }
    placed.push(dir)
    if !known.contains(dir) {
      known.push(dir)
    }
  }
  @fs.write_file(record, known.join("\n") + "\n", create_mode=CreateOrTruncate)
  placed
}

///|
/// 放在可执行文件旁边的全部内容。链接只有 Windows 和 Linux 要：macOS 的协议写在 .app 里。
priv struct Beside {
  assets : String?
  links : String?
  dir : String
}

///|
fn Beside::is_empty(self : Beside) -> Bool {
  self.assets is None && self.links is None
}

///|
async fn Beside::place(
  self : Beside,
  executables : Array[String],
) -> Array[String] {
  let placed = place_beside(
    self.assets.map(script => (dir, _) => [script, "sync", ".", dir]),
    executables,
    "moonbow_assets",
    self.dir + "/assets.txt",
  )
  placed.append(
    place_beside(
      self.links.map(script => {
        (dir, exe) => [script, "desktop", ".", dir, host_os(), exe]
      }),
      executables,
      "moonbow_links",
      self.dir + "/links.txt",
    ),
  )
  placed
}

///|
async fn desktop(
  command : String,
  args : @argparse.Matches,
  config : ProjectConfig,
  defaults : ResolvedDefaults,
) -> Int32 {
  let run = command == "run"
  let prepared = prepare_build(args, config, defaults, "desktop", run~)
  let profile = if prepared.spec.mode == "debug" {
    "--debug"
  } else {
    "--release"
  }
  let env = desktop_env(
    prepared.spec,
    prepared.defines_file,
    output_dir=prepared.output_dir,
  )
  for key, value in plugin_env(args) {
    env[key] = value
  }
  let tree = package_tree()
  let analysis = size_analysis(
    args,
    tree,
    host_os(),
    command,
    prepared.spec.mode,
    pack_options_from(args, "desktop", command, defaults),
  )
  if analysis is Some(analysis) {
    analysis.add_env(env)
  }
  let dir = @fs.realpath(".") + "/_build/moonbow/desktop"
  let beside : Beside = if config.assets is None &&
    config.fonts is None &&
    config.links is None {
    { assets: None, links: None, dir, }
  } else {
    let (_, framework) = project_paths(tree)
    let assets = asset_script(config, framework)
    let links = link_script(config, framework)
    { assets, links: if host_os() == "macos" { None } else { links }, dir, }
  }
  let bundler = if run { None } else { bundle_script(config, tree) }
  desktop_plugins(tree, "main", env)
  if run {
    if beside.is_empty() {
      beside.place([]) |> ignore
      return @process.run(
        "moon",
        [command, "main", "--target", "native", profile],
        extra_env=env,
      )
    }
    // 有文件要放在可执行文件旁边：先编译，放好，再直接启动
    let (status, output) = @process.collect_stdout(
      "moon",
      ["run", "main", "--target", "native", profile, "--build-only"],
      extra_env=env,
    )
    if status != 0 {
      @stdio.stdout.write(output)
      return status
    }
    guard run_artifact(output.text()) is Some(executable) else {
      raise Failure("moon run 没有报告可执行文件的路径")
    }
    beside.place([executable]) |> ignore
    return @process.run(executable, [], extra_env=env)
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
    let paths = moon_artifacts(text)
    if bundler is Some((app, script)) {
      guard paths is [executable, ..] else {
        raise Failure("moon build 没有报告可执行文件的路径")
      }
      let status = @process.run(
        "node",
        [script, "bundle", executable, app, prepared.artifacts],
        extra_env=env,
      )
      if status != 0 {
        return status
      }
    } else {
      // 旧框架不打包。分发时 moonbow_assets、moonbow_links 要和可执行文件放在一起，一并列出
      paths.append(beside.place(paths))
      @fs.write_file(prepared.artifacts, paths.join("\n") + "\n")
    }
    print_build_summary(
      prepared,
      target=summary_target("desktop", "build", host_os()),
    )
    if analysis is Some(analysis) {
      return analysis.run(prepared)
    }
  }
  status
}

///|
/// `moon run --build-only` 的输出：最后一行是 JSON，`artifacts_path` 列出可执行文件。
fn run_artifact(output : String) -> String? {
  for line in output.split("\n") {
    guard line.trim().has_prefix("{") else { continue }
    let json = @json.parse(line) catch { _ => continue }
    if json is Object({ "artifacts_path": Array([String(path), ..]), .. }) {
      return Some(path)
    }
  }
  None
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
    if fields is [_, "native", path, ..] &&
      (path.has_prefix("/") || path is [_, ':', '/' | '\\', ..]) {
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
  action : String,
  defaults : ResolvedDefaults,
) -> PackOptions {
  let cli_platforms = args.values.get("target-platform").unwrap_or([])
  let abi_platform = platform is ("android" | "ohos")
  let target_platforms = if !cli_platforms.is_empty() {
    cli_platforms
  } else if abi_platform {
    defaults.target_platforms
  } else {
    []
  }
  let abis = if abi_platform {
    target_abis(target_platforms, platform)
  } else {
    []
  }
  let ios_ipa = platform == "ios" && action == "ipa"
  let export_method = match value(args, "export-method") {
    Some(choice) => Some(choice)
    None => if ios_ipa { defaults.export_method } else { None }
  }
  let export_options_plist = match value(args, "export-options-plist") {
    Some(path) => Some(path)
    None => if ios_ipa { defaults.export_options_plist } else { None }
  }
  let export_options_plist = match export_options_plist {
    Some(path) => {
      guard @fs.exists(path) else {
        raise Failure("找不到导出选项 \{path}")
      }
      Some(@fs.realpath(path))
    }
    None => None
  }
  let device_id = match value(args, "device-id") {
    Some(id) => Some(id)
    None =>
      if platform is ("android" | "ios" | "ohos") {
        defaults.device_id
      } else {
        None
      }
  }
  {
    abis,
    split_per_abi: flag_bool(
      args.flags,
      "split-per-abi",
      "no-split-per-abi",
      default=if platform == "android" && action == "apk" {
        defaults.split_per_abi
      } else {
        false
      },
    ),
    simulator: flag_bool(
      args.flags,
      "simulator",
      "no-simulator",
      default=if platform == "ios" && action == "build" {
        defaults.simulator
      } else {
        false
      },
    ),
    codesign: flag_bool(
      args.flags,
      "codesign",
      "no-codesign",
      default=if platform == "ios" && action is ("build" | "ipa") {
        defaults.codesign
      } else {
        true
      },
    ),
    export_method,
    export_options_plist,
    device_id,
    has_target_platforms: !target_platforms.is_empty(),
  }
}

///|
/// 浏览器目标：构建脚本是 scripts/app/web.sh，入口包是 cmd/web。产物是静态目录
/// `_build/web/<应用名>/`，run 再在本机起服务（端口用环境变量 MOONBOW_WEB_PORT）。
async fn web(
  action : String,
  args : @argparse.Matches,
  config : ProjectConfig,
  defaults : ResolvedDefaults,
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
  let options = pack_options_from(args, "web", action, defaults)
  check_options("web", action, options, options.has_target_platforms)
  let tree = package_tree()
  let (app, root) = project_paths(tree)
  size_analysis(
    args,
    tree,
    "web",
    action,
    build_mode(
      args.flags,
      run=action == "run",
      web=true,
      configured=Some(defaults.mode),
    ),
    options,
  )
  |> ignore
  let script = "\{root}/scripts/app/web.sh"
  guard @fs.exists(script) else {
    raise Failure(
      "找不到 \{script}，请先 mb upgrade 升级 Moonbow 框架依赖",
    )
  }
  asset_script(config, root) |> ignore
  let run = action == "run"
  let prepared = prepare_build(args, config, defaults, "web", run~)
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
    output_dir=prepared.output_dir,
  )
  for key, value in plugin_env(args) {
    env[key] = value
  }
  let status = @process.run("sh", [script, action, entry], extra_env=env)
  if status == 0 && !run {
    print_build_summary(
      prepared,
      target=summary_target("web", action, host_os()),
    )
  }
  status
}

///|
async fn mobile(
  platform : String,
  action : String,
  args : @argparse.Matches,
  config : ProjectConfig,
  defaults : ResolvedDefaults,
  watch~ : Bool,
) -> Int32 {
  let entry = "cmd/" + platform
  guard @fs.exists(entry + "/moon.pkg") else {
    raise Failure(
      "缺少移动端入口 \{entry}/moon.pkg，请运行 mb create --platforms \{platform} .",
    )
  }
  let mobile_script = config.mobile_script
  let tree = package_tree()
  let (app, root) = project_paths(tree)
  let script = match mobile_script {
    Some(path) => "./" + path
    None => "\{root}/scripts/app/\{platform}.sh"
  }
  guard @fs.exists(script) else {
    raise Failure(
      "找不到 \{script}，请检查 moonbow.json 和 Moonbow 依赖（需要 0.7.0 以上）",
    )
  }
  // 开发会话自己校验：声明写错时留在会话里，改好保存就能继续
  if !watch {
    asset_script(config, root) |> ignore
    link_script(config, root) |> ignore
  }
  let run = action == "run"
  let prepared = prepare_build(args, config, defaults, platform, run~)
  guard !watch || prepared.spec.mode == "debug" else {
    raise Failure(
      "--watch 只用于开发，不能与 --profile、--release 同用",
    )
  }
  let options = pack_options_from(args, platform, action, defaults)
  check_options(platform, action, options, options.has_target_platforms)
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
  let analysis = size_analysis(
    args,
    tree,
    platform,
    action,
    prepared.spec.mode,
    options,
  )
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
    output_dir=prepared.output_dir,
  )
  for key, value in plugin_env(args) {
    env[key] = value
  }
  if analysis is Some(analysis) {
    analysis.add_env(env)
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
    print_build_summary(
      prepared,
      target=summary_target(platform, action, host_os()),
    )
    if analysis is Some(analysis) {
      return analysis.run(prepared)
    }
  }
  status
}
