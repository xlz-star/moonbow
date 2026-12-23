///|
fn host_os() -> String {
  match @async.platform {
    MacOS => "macos"
    Windows => "windows"
    Linux => "linux"
  }
}

///|
fn doctor_env(name : String, fallback : String) -> String {
  match @env.get_env_var(name) {
    Some(value) if !value.is_empty() => value
    _ => fallback
  }
}

///|
fn android_sdk() -> String {
  doctor_env("ANDROID_HOME", doctor_env("ANDROID_SDK_ROOT", ""))
}

///|
fn ohos_sdk() -> String {
  doctor_env("DEVECO_SDK_HOME", doctor_env("HOS_SDK_HOME", ""))
}

///|
fn sdk_command(root : String, dir : String, name : String) -> String {
  if root.is_empty() {
    return name
  }
  let suffix = if host_os() == "windows" { ".exe" } else { "" }
  "\{root}/\{dir}/\{name}\{suffix}"
}

///|
fn android_adb() -> String {
  sdk_command(android_sdk(), "platform-tools", "adb")
}

///|
fn ohos_hdc() -> String {
  sdk_command(ohos_sdk(), "default/openharmony/toolchains", "hdc")
}

///|
// 不把工具的 stderr 当作设备列表。未安装、启动失败或超时只影响当前检测项。
async fn probe(program : String, args : ArrayView[String]) -> String? {
  try {
    let (code, out, _) = @async.with_timeout(10_000, () => {
      @process.collect_output(program, args)
    })
    if code == 0 {
      Some(out.text())
    } else {
      None
    }
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}

///|
async fn desktop_issues(host : String, issues : Array[String]) -> Unit {
  match host {
    "macos" =>
      if probe("xcrun", ["--sdk", "macosx", "--find", "clang"]) is None ||
        probe("xcrun", ["--sdk", "macosx", "--show-sdk-path"]) is None {
        issues.push(
          "请运行 xcode-select --install 安装 macOS SDK 和 Clang",
        )
      }
    "windows" => {
      if probe("where.exe", ["cl.exe"]) is None ||
        probe("where.exe", ["fxc.exe"]) is None {
        issues.push(
          "请安装 Visual Studio C++ 桌面开发工具和 Windows SDK，在 x64 Native Tools 命令行中运行",
        )
      }
      let root = doctor_env("SDL3_DIR", "")
      let sdl = if root.is_empty() {
        probe("where.exe", ["$INCLUDE:SDL3\\SDL.h"]) is Some(_) &&
        probe("where.exe", ["$LIB:SDL3.lib"]) is Some(_)
      } else {
        @fs.can_read("\{root}/include/SDL3/SDL.h") &&
        @fs.can_read("\{root}/lib/x64/SDL3.lib")
      }
      if !sdl {
        issues.push(
          "请安装 SDL3 VC 开发包并将 SDL3_DIR 指向解压目录",
        )
      }
    }
    _ => {
      let cc = doctor_env("MOON_CC", doctor_env("CC", "cc"))
      if probe(cc, ["--version"]) is None {
        issues.push(
          "请安装 GCC 并将 C 编译器加入 PATH，或设置 MOON_CC",
        )
      } else if probe(cc, [
          "-x", "c", "-fsyntax-only", "-include", "SDL3/SDL.h", "-include", "fontconfig/fontconfig.h",
          "/dev/null",
        ])
        is None {
        issues.push(
          "请安装 SDL3 和 Fontconfig 开发包并检查 C 编译器的头文件搜索路径",
        )
      }
    }
  }
}

///|
async fn llvm_tools(bin : String, compiler : String) -> Bool {
  @fs.can_execute("\{bin}/\{compiler}") &&
  @fs.can_execute("\{bin}/llvm-ar") &&
  @fs.can_execute("\{bin}/llvm-strip")
}

///|
async fn android_ndk_ready(sdk : String, host : String) -> Bool {
  let triple = match doctor_env("ANDROID_ABI", "arm64-v8a") {
    "arm64-v8a" => "aarch64-linux-android"
    "x86_64" => "x86_64-linux-android"
    _ => raise Failure("请将 ANDROID_ABI 设为 arm64-v8a 或 x86_64")
  }
  let os = if host == "macos" { "darwin" } else { "linux" }
  let bin = "toolchains/llvm/prebuilt/\{os}-x86_64/bin"
  let compiler = "\{triple}29-clang"
  let ndk = doctor_env("ANDROID_NDK_HOME", "")
  if !ndk.is_empty() {
    return llvm_tools("\{ndk}/\{bin}", compiler)
  }
  let root = "\{sdk}/ndk"
  if @fs.exists(root) {
    for version in @fs.readdir(root) {
      if llvm_tools("\{root}/\{version}/\{bin}", compiler) {
        return true
      }
    }
  }
  false
}

///|
// 对齐 android.sh 的 PATH 顺序，优先使用 JAVA_HOME 下的工具。
async fn java_tool(name : String) -> String {
  let home = doctor_env("JAVA_HOME", "")
  if !home.is_empty() && @fs.can_execute("\{home}/bin/\{name}") {
    "\{home}/bin/\{name}"
  } else {
    name
  }
}

///|
async fn android_issues(host : String, issues : Array[String]) -> Unit {
  let sdk = android_sdk()
  if sdk.is_empty() || !@fs.exists(sdk) {
    issues.push(
      "请用 Android Studio 安装 Android SDK，并将 ANDROID_HOME 指向 SDK 目录",
    )
    return
  }
  if !android_ndk_ready(sdk, host) {
    issues.push(
      "请用 SDK Manager 安装 NDK r28，或将 ANDROID_NDK_HOME 指向完整 NDK",
    )
  }
  if !@fs.can_read("\{sdk}/platforms/android-36/android.jar") {
    issues.push("请用 SDK Manager 安装 Android SDK Platform 36")
  }
  let version = doctor_env("ANDROID_BUILD_TOOLS", "36.0.0")
  for tool in ["d8", "aapt2", "zipalign", "apksigner"] {
    if !@fs.can_execute("\{sdk}/build-tools/\{version}/\{tool}") {
      issues.push(
        "缺少 \{tool}，请用 SDK Manager 安装 Build Tools \{version}",
      )
      break
    }
  }
  if probe(android_adb(), ["version"]) is None {
    issues.push("请用 SDK Manager 安装 Platform Tools（adb）")
  }
  let help = probe(java_tool("javac"), ["--help"]).unwrap_or("")
  if !help.contains("17") ||
    probe(java_tool("jar"), ["--version"]) is None ||
    probe(java_tool("keytool"), ["-help"]) is None {
    issues.push(
      "请安装支持 --release 17 的完整 JDK，并设置 JAVA_HOME",
    )
  }
  if probe("zip", ["-v"]) is None {
    issues.push("请安装 zip 并加入 PATH")
  }
}

///|
async fn ohos_issues(issues : Array[String]) -> Unit {
  let root = ohos_sdk()
  let sdk = "\{root}/default/openharmony"
  if root.is_empty() ||
    !@fs.can_read("\{root}/default/sdk-pkg.json") ||
    !@fs.exists("\{sdk}/native/sysroot") ||
    !llvm_tools("\{sdk}/native/llvm/bin", "clang") {
    issues.push(
      "请安装 DevEco 的 HarmonyOS Native SDK，将 DEVECO_SDK_HOME 指向含 default 的 SDK 目录",
    )
    return
  }
  if probe(ohos_hdc(), ["version"]) is None {
    issues.push("请在 DevEco 中安装含 hdc 的 SDK Toolchains")
  }
  for tool in ["ohpm", "hvigorw"] {
    // hvigorw --version 也会在当前目录创建 .hvigor 日志。
    if probe("sh", ["-c", "command -v \"$1\"", "moonbow", tool]) is None {
      issues.push(
        "请安装 DevEco Command Line Tools 并将 \{tool} 加入 PATH",
      )
    }
  }
  if probe("javac", ["-version"]) is None {
    issues.push("请将 JDK 的 bin 目录加入 PATH")
  }
}

///|
async fn platform_issues(target : String, host : String) -> Array[String] {
  let issues = []
  match resolve_target(target, run=true, host~) {
    Desktop => desktop_issues(host, issues)
    // 构建只要 moon 和 node（上面已经检查），页面在用户自己的浏览器里打开
    Web(_) => ()
    Mobile(platform, _) => {
      if probe("rsync", ["--version"]) is None {
        issues.push("请安装 rsync 并加入 PATH")
      }
      match platform {
        "android" => android_issues(host, issues)
        "ohos" => ohos_issues(issues)
        _ =>
          if probe("xcrun", ["--find", "simctl"]) is None ||
            probe("xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
            is None ||
            probe("xcrun", ["--sdk", "iphoneos", "--show-sdk-path"]) is None {
            issues.push(
              "请安装完整 Xcode 和 iOS SDK，在 Xcode 设置中选择 Command Line Tools",
            )
          }
      }
    }
  }
  issues
}

///|
async fn doctor(target : String?) -> Int32 {
  let host = host_os()
  let mut status = 0
  for (tool, name) in [("moon", "MoonBit"), ("node", "Node.js")] {
    match probe(tool, ["--version"]) {
      Some(output) =>
        println(
          "[通过] \{name}  \{output.split("\n").next().unwrap_or("").trim()}",
        )
      None => {
        println("[缺失] 请安装 \{name} 并将 \{tool} 加入 PATH")
        status = 1
      }
    }
  }
  let targets = match target {
    None => [host, "ios", "android", "ohos"]
    Some("desktop") => [host]
    Some(name) => [name]
  }
  for name in targets {
    let optional = target is None && name != host
    let issues = platform_issues(name, host) catch {
      Failure(msg) => [msg]
      err if @async.is_being_cancelled() => raise err
      err => ["请检查 SDK 路径和访问权限，\{err}"]
    }
    if issues.is_empty() {
      println("[通过] \{name}")
    } else {
      let label = if optional { "可选" } else { "缺失" }
      println("[\{label}] \{name}  \{issues.join("\n       ")}")
      if !optional {
        status = 1
      }
    }
  }
  status
}

///|
fn ios_simulators(output : String) -> Array[(String, String)] {
  let result = []
  let data = @json.parse(output) catch { _ => return [] }
  guard data is Object({ "devices": Object(runtimes), .. }) else { return [] }
  for runtime, entries in runtimes {
    if !runtime.has_prefix("com.apple.CoreSimulator.SimRuntime.iOS-") {
      continue
    }
    guard entries is Array(devices) else { continue }
    for device in devices {
      if device
        is Object(
          {
            "state": String("Booted"),
            "name": String(name),
            "udid": String(id),
            ..
          },
        ) &&
        !id.is_empty() &&
        !(device is Object({ "isAvailable": False, .. })) {
        result.push((name, id))
      }
    }
  }
  result
}

///|
// adb 的状态在第二列，hdc -v 在连接方式之后才给出连接状态。
fn connected_ids(output : String, hdc~ : Bool) -> Iter[StringView] {
  output
  .split("\n")
  .filter_map(line => {
    let fields = line
      .trim()
      .split(" ")
      .flat_map(s => s.split("\t"))
      .filter(s => !s.is_empty())
    guard fields.next() is Some(id) else { return None }
    if hdc {
      guard fields.next() is Some("USB" | "TCP") &&
        fields.next() == Some("Connected") else {
        return None
      }
    } else if fields.next() != Some("device") {
      return None
    }
    Some(id)
  })
}

///|
async fn devices() -> Unit {
  println("本机桌面  moonbow run -d \{host_os()}")
  if host_os() == "macos" &&
    probe("xcrun", ["simctl", "list", "devices", "booted", "--json"])
    is Some(output) {
    for (name, id) in ios_simulators(output) {
      println("iOS 模拟器 \{name}  moonbow run -d ios --device-id \{id}")
    }
  }
  if probe(android_adb(), ["devices"]) is Some(output) {
    for id in connected_ids(output, hdc=false) {
      println("Android  moonbow run -d android --device-id \{id}")
    }
  }
  if probe(ohos_hdc(), ["list", "targets", "-v"]) is Some(output) {
    for id in connected_ids(output, hdc=true) {
      println("HarmonyOS  moonbow run -d ohos --device-id \{id}")
    }
  }
}
