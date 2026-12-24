///|
/// 用 `id` 作为应用标识执行 `body`，结束后恢复。
fn[T] with_app_id(id : String?, body : () -> T raise?) -> T raise? {
  let saved = explicit_app_id.val
  explicit_app_id.val = id
  defer {
    explicit_app_id.val = saved
  }
  body()
}

///|
test "应用标识：代码里设置的优先，其次是系统的；都没有时报错" {
  assert_eq(
    with_app_id(Some("com.a.b"), () => resolve_app_id("com.x")),
    "com.a.b",
  )
  assert_eq(with_app_id(None, () => resolve_app_id("com.x")), "com.x")
  let error = try with_app_id(None, () => resolve_app_id("")) |> ignore catch {
    e => Some(e)
  } noraise {
    _ => None
  }
  assert_true(error is Some(MissingAppId))
}

///|
test "应用标识不能带路径成分" {
  for id in ["com.example.app", "a", "A-1_b", "3d"] {
    assert_true(valid_app_id(id))
  }
  for
    id in [
      "",
      ".",
      "..",
      "../x",
      "a/b",
      "a\\b",
      "a:b",
      ".hidden",
      "-a",
      "a.",
      "a b",
      "应用",
      "a\u{0}",
      "a".repeat(101),
    ] {
    assert_false(valid_app_id(id))
  }
}

///|
test "临时目录：不存在就创建，删掉后再取会重建" {
  guard @host.MACOS || @host.LINUX || @host.WINDOWS else { return }
  with_app_id(Some("dev.moonbow.paths-test"), () => {
    let dir = temp_dir()
    assert_true(@fs.is_dir(dir))
    @fs.remove_dir(dir)
    assert_eq(temp_dir(), dir)
    assert_true(@fs.is_dir(dir))
    @fs.remove_dir(dir)
  })
}

///|
test "建目录：逐级创建，路径可以有中文和空格；被文件挡住时说明原因" {
  guard @host.MACOS || @host.LINUX || @host.WINDOWS else { return }
  with_app_id(Some("dev.moonbow.paths-test-tree"), () => {
    let root = temp_dir()
    let deep = "\{root}/我的 数据/二 级/c"
    let file = "\{deep}/文件 1.txt"
    defer {
      @fs.remove_file(file) catch {
        _ => ()
      }
      for
        dir in [
          deep,
          "\{root}/我的 数据/二 级",
          "\{root}/我的 数据",
          root,
        ] {
        @fs.remove_dir(dir) catch {
          _ => ()
        }
      }
    }
    make_dir(deep)
    make_dir(deep)
    @fs.write_string_to_file(file, "你好")
    assert_eq(@fs.read_file_to_string(file), "你好")
    let error = try make_dir("\{file}/x") catch {
      e => Some(e)
    } noraise {
      _ => None
    }
    guard error is Some(CreateFailed(path~, reason~)) else {
      fail("应当失败")
    }
    assert_eq(path, "\{file}/x")
    assert_false(reason.is_empty())
  })
}
