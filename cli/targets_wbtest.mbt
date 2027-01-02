///|
test "构建目标：和 Flutter 一样，build ios 是真机应用，ipa 归档导出，appbundle 和鸿蒙 app 各有动作" {
  let cases : Array[(String, Bool, String, Target)] = [
    ("ios", false, "macos", Mobile("ios", "build")),
    ("ipa", false, "macos", Mobile("ios", "ipa")),
    ("ios", true, "macos", Mobile("ios", "run")),
    ("apk", false, "linux", Mobile("android", "apk")),
    ("android", false, "macos", Mobile("android", "apk")),
    ("appbundle", false, "macos", Mobile("android", "appbundle")),
    ("aab", false, "macos", Mobile("android", "appbundle")),
    ("hap", false, "macos", Mobile("ohos", "hap")),
    ("app", false, "macos", Mobile("ohos", "app")),
    ("macos", true, "macos", Desktop),
    ("desktop", false, "linux", Desktop),
    ("desktop", false, "windows", Desktop),
    ("windows", true, "windows", Desktop),
    ("web", false, "macos", Web("build")),
    ("web", true, "linux", Web("run")),
  ]
  for case in cases {
    let (target, run, host, expected) = case
    let got = resolve_target(target, run~, host~)
    match (got, expected) {
      (Desktop, Desktop) => ()
      (Mobile(p, a), Mobile(ep, ea)) if p == ep && a == ea => ()
      (Web(a), Web(ea)) if a == ea => ()
      _ => fail("\{target}（run=\{run}，\{host}）解析错了")
    }
  }
  for
    (target, run, host) in [
      ("ipa", true, "macos"),
      ("ios", true, "linux"),
      ("windows", false, "macos"),
      ("appbundle", false, "windows"),
      ("hap", true, "macos"),
      ("web", true, "windows"),
      ("web", false, "windows"),
    ] {
    try resolve_target(target, run~, host~) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ =>
        fail("不应允许在 \{host} 请求目标 \{target}（run=\{run}）")
    }
  }
}

///|
test "工作区从实际依赖解析框架，支持本地路径中的空格" {
  let tree : PackageTree = {
    root: [1],
    nodes: [
      {
        "module": "xlz-star/moonbow",
        "source": { "kind": "local", "path": "/dev/Moonbow dev" },
      },
      {
        "module": "team/sample",
        "source": { "kind": "local", "path": "/dev/myapp" },
      },
    ],
  }
  let (app, path) = project_paths(tree)
  assert_eq(app, "sample")
  assert_eq(path, "/dev/Moonbow dev")
}

///|
test "moon.mod 的字段：只认 键 = \"值\" 这一行，不会把 import 里的版本当成应用版本" {
  let manifest =
    #|name = "xlz-star/anyveil"
    #|
    #|version = "0.1.0-beta.2"
    #|
    #|import {
    #|  "xlz-star/moonbow@0.7.0",
    #|}
  assert_eq(manifest_field(manifest, "name"), Some("xlz-star/anyveil"))
  assert_eq(manifest_field(manifest, "version"), Some("0.1.0-beta.2"))
  assert_eq(manifest_field(manifest, "readme"), None)
}

///|
test "热重载按原生工程里写的应用标识连接设备" {
  assert_eq(
    project_bundle_id(
      "ios", "// 注释\nPRODUCT_NAME = Runner\nPRODUCT_BUNDLE_IDENTIFIER = com.acme.my-app\n",
    ),
    Some("com.acme.my-app"),
  )
  assert_eq(
    project_bundle_id(
      "android", "    namespace = \"com.acme.my_app\"\n        applicationId = \"com.acme.my_app\"\n",
    ),
    Some("com.acme.my_app"),
  )
  assert_eq(
    project_bundle_id(
      "ohos", "{\n  \"app\": {\n    \"bundleName\": \"com.acme.my_app\",\n",
    ),
    Some("com.acme.my_app"),
  )
  assert_eq(project_bundle_id("android", "plugins {}\n"), None)
}

///|
test "桌面产物：从 moon build 的输出读路径，应用在不在工作区里、路径有没有空格都行" {
  let output =
    #|Artifacts:
    #|  local/regapp/main  native  /tmp/regapp/_build/native/release/build/main/main.exe
    #|  local/app/main  native  /Users/me/My Apps/app/_build/native/release/build/local/app/main/main.exe
    #|Finished. moon: ran 153 tasks, now up to date
  assert_eq(moon_artifacts(output), [
    "/tmp/regapp/_build/native/release/build/main/main.exe", "/Users/me/My Apps/app/_build/native/release/build/local/app/main/main.exe",
  ])
  assert_eq(moon_artifacts("Finished. moon: no work to do\n"), [])
  assert_eq(
    moon_artifacts("  local/app/main  native  C:\\My Apps\\main.exe\n"),
    ["C:\\My Apps\\main.exe"],
  )
}

///|
test "桌面运行：从 moon run --build-only 的 JSON 里取可执行文件，其他输出行跳过" {
  let output =
    #|{不是 JSON
    #|{"artifacts_path":["/Users/me/My Apps/_build/native/debug/build/main/main.exe"]}
    #|
  assert_eq(
    run_artifact(output),
    Some("/Users/me/My Apps/_build/native/debug/build/main/main.exe"),
  )
  assert_eq(run_artifact("{\"artifacts_path\":[]}"), None)
  assert_eq(run_artifact(""), None)
}

///|
async test "桌面资源：放在每个可执行文件旁边，换构建模式都保留，去掉声明后全部清掉" {
  let base = @fs.tmpdir(prefix="moonbow assets")
  defer @fs.rmdir(base, recursive=true)
  let record = "\{base}/assets.txt"
  // 代替 assets.cjs：把第四个参数当目标目录建出来
  let script = "\{base}/sync.cjs"
  @fs.write_file(
    script, "require('fs').mkdirSync(process.argv[4], { recursive: true })",
  )
  let debug = "\{base}/debug/moonbow_assets"
  let release = "\{base}/release/moonbow_assets"
  let names = []
  let place = path => {
    place_beside(
      Some((dir, exe) => {
        names.push(exe)
        [script, "sync", ".", dir]
      }),
      [path],
      "moonbow_assets",
      record,
    )
  }
  assert_eq(place("\{base}/debug/main.exe"), [debug])
  assert_eq(place("\{base}/release/main.exe"), [release])
  assert_eq(names, ["main.exe", "main.exe"])
  assert_true(@fs.exists(debug) && @fs.exists(release))
  assert_eq(place_beside(None, [], "moonbow_assets", record), [])
  assert_false(@fs.exists(debug) || @fs.exists(release) || @fs.exists(record))
}

///|
async test "构建总结：规范化去重产物路径，目录按文件求和，展示相对路径" {
  let base = @fs.realpath(@fs.tmpdir(prefix="moonbow-summary"))
  defer @fs.rmdir(base, recursive=true)
  let artifacts = base + "/_build/moonbow/desktop/release/artifacts.txt"
  @fs.mkdir(base + "/dist/app", recursive=true)
  @fs.mkdir(base + "/_build/moonbow/desktop/release", recursive=true)
  @fs.write_file(base + "/dist/a.txt", "12345")
  @fs.write_file(base + "/dist/app/b.txt", "1234567890")
  let prepared : Prepared = {
    spec: { mode: "release", name: "1.2.3", number: "42", },
    defines_file: base + "/_build/defines.json",
    artifacts,
    output_dir: base + "/dist",
    app_root: base,
  }
  @fs.write_file(
    artifacts,
    "dist/a.txt\n" +
    base +
    "/dist/a.txt\n" +
    "dist/app\n" +
    "./dist/../dist/app\n\n" +
    base +
    "/dist/missing.apk\n",
  )
  let paths = collect_artifacts(prepared)
  let normalized_base = config_normalize_absolute_path(base)
  assert_eq(paths, [
    normalized_base + "/dist/a.txt",
    normalized_base + "/dist/app",
    normalized_base + "/dist/missing.apk",
  ])
  assert_eq(artifact_display_path(paths[0], base), "dist/a.txt")
  assert_eq(artifact_display_path(paths[1], base), "dist/app")
  assert_eq(artifact_size(paths[0]), Some(5L))
  assert_eq(artifact_size(paths[1]), Some(10L))
  assert_eq(artifact_size(paths[2]), None)
  assert_eq(artifact_format_size(5L), "5 B")
  assert_eq(artifact_format_size(1536L), "1.5 KB")
  assert_eq(artifact_format_size(1572864L), "1.5 MB")
  assert_eq(summary_target("desktop", "build", "macos"), "desktop（macos）")
  assert_eq(summary_target("android", "apk", "macos"), "android apk")
  assert_eq(summary_target("ios", "ipa", "macos"), "ios ipa")
  @fs.write_file(artifacts, "")
  assert_eq(collect_artifacts(prepared), [])
}
