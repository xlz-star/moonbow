///|
async fn expect_create_rejected(path : String) -> Unit {
  try create_project(path) catch {
    Failure(_) => ()
    err => raise err
  } noraise {
    _ => fail("不应在此路径创建项目：\{path}")
  }
}

///|
async test "创建项目前先验证目录名，不在无效路径下留下文件" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  for name in ["1App", "_App", "-App", "A B", "A.B", "应用", "A月"] {
    expect_create_rejected("\{base}/with spaces/\{name}")
  }
  assert_true(@fs.readdir(base).is_empty())
  let dest = "\{base}/with spaces/My-App_2"
  create_project("\{dest}/")
  let manifest = @fs.read_file("\{dest}/moon.mod").text()
  assert_true(manifest.contains("\"local/My-App_2\""))
}

///|
async test "仅含隐藏文件的目录也不能写入" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  let dest = "\{base}/Example"
  @fs.mkdir(dest)
  @fs.write_file("\{dest}/.gitignore", "keep")
  expect_create_rejected(dest)
  assert_eq(@fs.readdir(dest, include_hidden=true), [".gitignore"])
  assert_eq(@fs.read_file("\{dest}/.gitignore").text(), "keep")
}

///|
async test "拒绝目录内的符号链接及指向空目录的项目路径" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  let empty = "\{base}/Empty"
  let dest = "\{base}/Example"
  @fs.mkdir(empty)
  @fs.mkdir(dest)
  @fs.symlink("\{dest}/Alias", target=empty)
  expect_create_rejected(dest)
  expect_create_rejected("\{dest}/Alias/")
  assert_eq(@fs.readdir(dest), ["Alias"])
  assert_true(@fs.readdir(empty).is_empty())
}

///|
test "平台：逗号、空格和交互输入的编号都接受，重复的去掉，未知的报错" {
  assert_eq(parse_platforms(["ios,android", "ios"]), ["ios", "android"])
  assert_eq(parse_platforms(["1 4"]), ["desktop", "ohos"])
  assert_eq(parse_platforms([" Android "]), ["android"])
  for bad in [["windows"], ["6"], [" , "]] {
    try parse_platforms(bad) catch {
      Failure(_) => ()
      err => raise err
    } noraise {
      _ => fail("不应接受 \{bad.join(",")}")
    }
  }
}

///|
async test "只选桌面时只生成桌面入口和 moonbow.json，不生成移动端入口" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  let dest = "\{base}/Desk"
  create_project(dest, platforms=["desktop"], org="com.my_team")
  assert_true(@fs.exists("\{dest}/main/moon.pkg"))
  assert_false(@fs.exists("\{dest}/cmd"))
  assert_true(
    @fs.read_file("\{dest}/main/moon.pkg").text().contains("\"local/Desk/app\""),
  )
  let config = @json.parse(@fs.read_file("\{dest}/moonbow.json").text())
  assert_true(
    config
    is {
      "version": "1.0.0+1",
      "assets": ["assets/"],
      "desktop": { "id": "com.my-team.desk", .. },
      ..
    },
  )
  assert_true(@fs.exists("\{dest}/assets/hint.txt"))
}

///|
test "起始配置：没选桌面时不写 desktop，组织标识不合法时报错" {
  assert_false(
    starter_config("demo", "com.example", ["ios"]).contains("desktop"),
  )
  for org in ["", "com..example", "1com.example", "com.exa mple"] {
    try starter_config("demo", org, ["desktop"]) catch {
      Failure(text) => assert_true(text.contains("无效的组织标识"))
      err => raise err
    } noraise {
      _ => fail("不应接受 \{org}")
    }
  }
}

///|
test "新项目依赖的框架版本：同一个 minor 里最新的，跳过撤回的、预发布的和其他 minor" {
  let index =
    #|{"name":"xlz-star/moonbow","version":"0.10.9","yanked":false}
    #|{"name":"xlz-star/moonbow","version":"0.11.3","yanked":false}
    #|{"name":"xlz-star/moonbow","version":"0.11.10","yanked":false}
    #|{"name":"xlz-star/moonbow","version":"0.11.2","yanked":false}
    #|{"name":"xlz-star/moonbow","version":"0.11.12-rc.1","yanked":false}
    #|{"name":"xlz-star/moonbow","version":"0.11.11","yanked":true}
    #|{"name":"xlz-star/moonbow","version":"0.12.0","yanked":false}
    #|不是 JSON 的一行
    #|
  assert_eq(newest_patch(index, "0.11.1"), "0.11.10")
  // 索引比 CLI 旧
  assert_eq(newest_patch(index, "0.11.30"), "0.11.30")
  assert_eq(newest_patch("", "0.11.1"), "0.11.1")
  assert_true(
    starter_manifest("demo", "0.11.10").contains("xlz-star/moonbow@0.11.10"),
  )
}

///|
async test "web 平台：补加时生成 wasm-gc 入口，共享界面改为支持 wasm-gc，不生成原生工程" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  let dest = "\{base}/Site"
  create_project(dest, platforms=["desktop"])
  add_platforms(dest, ["web"], "com.example")
  assert_true(
    @fs.read_file("\{dest}/app/moon.pkg")
    .text()
    .contains("supported_targets = \"native+wasm-gc\""),
  )
  let entry = @fs.read_file("\{dest}/cmd/web/moon.pkg").text()
  assert_true(entry.contains("supported_targets = \"wasm-gc\""))
  assert_true(entry.contains("\"local/Site/app\""))
  assert_true(@fs.exists("\{dest}/cmd/web/main.mbt"))
  assert_false(@fs.exists("\{dest}/web"))
}
