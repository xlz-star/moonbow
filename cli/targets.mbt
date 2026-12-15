///|
priv enum Target {
  Desktop
  Mobile(String, String)
}

///|
#derive(FromJson)
priv struct ProjectConfig {
  default_target : String?
  mobile_script : String?
}

///|
async fn project_config() -> ProjectConfig {
  let path = "moonbow.json"
  if !@fs.exists(path) {
    return { default_target: None, mobile_script: None, }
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
    "android" | "apk" | "ohos" | "hap" if host == "windows" =>
      raise Failure("Android 和鸿蒙构建脚本需要 macOS 或 Linux")
    _ => ()
  }
  match (run, target) {
    (true, "ios" | "android" | "ohos") => Mobile(target, "run")
    (false, "apk" | "android") => Mobile("android", "apk")
    (false, "hap" | "ohos") => Mobile("ohos", "hap")
    (false, "ios") => Mobile("ios", "simulator")
    (false, "ipa") => Mobile("ios", "ipa")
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
async fn package_tree() -> PackageTree {
  let (code, data) = @process.collect_stdout("moon", [
    "tree", "--package", "--target", "native", "--json",
  ])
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
fn mobile_env(
  platform : String,
  app : String,
  id : String?,
  abi : String?,
  bundle : String?,
) -> Map[String, String] raise {
  let ios = platform == "ios"
  let suffix = if ios {
    app.to_lower().replace_all(old="_", new="-")
  } else {
    app.to_lower().replace_all(old="-", new="_")
  }
  let env = {
    "MOONBOW_APP_NAME": app,
    "BUNDLE_ID": bundle.unwrap_or("dev.moonbow." + suffix),
  }
  if id is Some(value) {
    guard !value.is_empty() else { raise Failure("设备标识不能为空") }
    let key = match platform {
      "android" => "ANDROID_SERIAL"
      "ios" => "SIMULATOR_UDID"
      _ => "HDC_TARGET"
    }
    env[key] = value
  }
  if abi is Some(value) {
    guard !ios && (value == "arm64-v8a" || value == "x86_64") else {
      raise Failure(
        "--abi 仅适用于 Android 和鸿蒙，可选 arm64-v8a 或 x86_64",
      )
    }
    let key = if platform == "android" { "ANDROID_ABI" } else { "OHOS_ABI" }
    env[key] = value
  }
  env
}

///|
async fn mobile(
  platform : String,
  action : String,
  id : String?,
  abi : String?,
  mobile_script : String?,
  watch~ : Bool,
) -> Int32 {
  let entry = "cmd/" + platform
  guard @fs.exists(entry + "/moon.pkg") else {
    raise Failure(
      "缺少移动端入口 \{entry}/moon.pkg，请在 Moonbow 应用根目录运行",
    )
  }
  if platform == "ohos" &&
    action == "run" &&
    @env.get_env_var("OHOS_SIGNING_CONFIG") is None {
    raise Failure(
      "安装鸿蒙应用需要 OHOS_SIGNING_CONFIG，生成未签名包请使用 build hap",
    )
  }
  let (app, root) = project_paths(package_tree())
  let script = match mobile_script {
    Some(path) => "./" + path
    None => "\{root}/scripts/\{platform}.sh"
  }
  guard @fs.exists(script) else {
    raise Failure(
      "找不到 \{script}，请检查 moonbow.json 和 Moonbow 依赖",
    )
  }
  let env = mobile_env(platform, app, id, abi, @env.get_env_var("BUNDLE_ID"))
  env["GPUI_APP_ROOT"] = @fs.realpath(".")
  if platform == "android" &&
    action == "run" &&
    abi is None &&
    @env.get_env_var("ANDROID_ABI") is None {
    let (status, cpu) = @process.collect_stdout(
      android_adb(),
      ["shell", "getprop", "ro.product.cpu.abi"],
      extra_env=env,
    )
    if status != 0 {
      return status
    }
    env["ANDROID_ABI"] = cpu.text().trim().to_owned()
  }
  if watch {
    env["GPUI_ROOT"] = @fs.realpath(root)
    return watch_project(platform, entry, script, mobile_script, env)
  }
  if mobile_script is Some(_) {
    // 原生宿主必须使用应用实际解析到的框架，避免混入其他工作区的源码。
    env["GPUI_ROOT"] = @fs.realpath(root)
    return @process.run("sh", [script, platform, action, entry], extra_env=env)
  }
  @process.run("sh", [script, action, entry], extra_env=env)
}
