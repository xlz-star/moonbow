///|
test "iOS 模拟器和真机归档使用不同平台，不能把归档当作可运行的设备" {
  assert_true(
    resolve_target("ios", run=false, host="macos") is Mobile("ios", "simulator"),
  )
  assert_true(
    resolve_target("ipa", run=false, host="macos") is Mobile("ios", "ipa"),
  )
  for
    (target, run, host) in [
      ("ipa", true, "macos"),
      ("ios", true, "linux"),
      ("windows", false, "macos"),
    ] {
    try resolve_target(target, run~, host~) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ => fail("不应允许在 \{host} 请求目标 \{target}")
    }
  }
}

///|
test "同一个项目按平台生成合法包名并保留指定设备和签名标识" {
  let apple = mobile_env("ios", "Demo_App", Some("udid"), None, None)
  assert_eq(apple["BUNDLE_ID"], "dev.moonbow.demo-app")
  assert_eq(apple["SIMULATOR_UDID"], "udid")
  let android = mobile_env(
    "android",
    "Demo-App",
    Some("emulator-5554"),
    Some("x86_64"),
    None,
  )
  assert_eq(android["BUNDLE_ID"], "dev.moonbow.demo_app")
  assert_eq(android["ANDROID_SERIAL"], "emulator-5554")
  assert_eq(android["ANDROID_ABI"], "x86_64")
  let ohos = mobile_env(
    "ohos",
    "Demo-App",
    Some("target"),
    None,
    Some("com.acme.app"),
  )
  assert_eq(ohos["BUNDLE_ID"], "com.acme.app")
  assert_eq(ohos["HDC_TARGET"], "target")
  try mobile_env("ios", "demo", None, Some("x86_64"), None) catch {
    Failure(_) => ()
    err => raise err
  } noraise {
    _ => fail("iOS 不应接受 Android ABI")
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
