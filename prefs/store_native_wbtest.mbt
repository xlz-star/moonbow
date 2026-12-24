///|
extern "C" fn write_count() -> Int32 = "moonbow_prefs_test_write_count"

///|
/// 在新建的临时目录里执行 `body`，结束后连同里面的文件一起删掉。
fn with_dir(name : String, body : (String) -> Unit raise) -> Unit raise {
  @paths.set_app_id("dev.moonbow.prefs-test")
  let root = @paths.temp_dir()
  let dir = "\{root}/\{name}"
  @fs.create_dir(dir)
  defer {
    let files = @fs.read_dir(dir) catch { _ => [][:] }
    for file in files {
      @fs.remove_file("\{dir}/\{file}") catch {
        _ => ()
      }
    }
    @fs.remove_dir(dir) catch {
      _ => ()
    }
    @fs.remove_dir(root) catch {
      _ => ()
    }
  }
  body(dir)
}

///|
/// 丢掉进程里的内存数据，从文件重新读，相当于重启应用。
fn reopen(app : @ui.App, path : String) -> Prefs raise {
  opened.remove(path)
  open_at(app, path)
}

///|
fn flush_now(app : @ui.App, prefs : Prefs) -> Unit raise PrefsError {
  let result = Ref(None)
  prefs.flush(r => result.val = Some(r))
  app.wait_background()
  if result.val.unwrap() is Err(error) {
    raise error
  }
}

///|
test "重新打开后各类型的值都在，目录和文件名有中文和空格" {
  with_dir("设置 目录", dir => {
    let app = @ui.App::new()
    let path = "\{dir}/prefs.a.json"
    let prefs = open_at(app, path)
    assert_true(prefs.corrupted_backup() is None)
    fill(prefs)
    flush_now(app, prefs)
    let again = reopen(app, path)
    check(again)
    again.remove("on")
    again.set_string("off", "覆盖")
    flush_now(app, again)
    let third = reopen(app, path)
    assert_false(third.contains("on"))
    assert_eq(third.get_string("off"), Some("覆盖"))
    third.clear()
    flush_now(app, third)
    assert_eq(reopen(app, path).keys(), [])
    // 没有留下临时文件
    assert_eq(@fs.read_dir(dir).to_owned(), ["prefs.a.json"])
  })
}

///|
test "同一个命名空间打开两次是同一份数据，不同的互不影响" {
  with_dir("shared", dir => {
    let app = @ui.App::new()
    let a = open_at(app, "\{dir}/prefs.a.json")
    let b = open_at(app, "\{dir}/prefs.b.json")
    a.set_int("n", 1)
    assert_eq(open_at(app, "\{dir}/prefs.a.json").get_int("n"), Some(1))
    assert_eq(b.get_int("n"), None)
    app.wait_background()
  })
}

///|
test "一次更新里的多次改动只写一次，写的是最后的结果；值没变时不写" {
  with_dir("merge", dir => {
    let app = @ui.App::new()
    let path = "\{dir}/prefs.a.json"
    let prefs = open_at(app, path)
    let before = write_count()
    app.update(() => {
      for i in 0..<100 {
        prefs.set_int("n", i.to_int64())
        prefs.set_int("k\{i}", 0)
      }
    })
    app.wait_background()
    assert_eq(write_count() - before, 1)
    app.update(() => prefs.set_int("n", 99))
    app.wait_background()
    assert_eq(write_count() - before, 1)
    let again = reopen(app, path)
    assert_eq(again.get_int("n"), Some(99))
    assert_eq(again.keys().length(), 101)
  })
}

///|
test "写盘任务还没执行时，后面的更新并进同一次写入" {
  with_dir("queued", dir => {
    let app = @ui.App::new()
    app.set_deterministic_background(1)
    let path = "\{dir}/prefs.a.json"
    let prefs = open_at(app, path)
    let before = write_count()
    for i in 0..<50 {
      prefs.set_int("n", i.to_int64())
    }
    assert_false(@fs.path_exists(path))
    app.wait_background()
    assert_eq(write_count() - before, 1)
    assert_eq(reopen(app, path).get_int("n"), Some(49))
  })
}

///|
test "文件损坏时留一份备份，从空的开始，之后照常使用" {
  with_dir("corrupt", dir => {
    let app = @ui.App::new()
    let path = "\{dir}/prefs.a.json"
    // 截断的 JSON 和不合法的 UTF-8
    let half : Bytes = b"{\"version\":1,\"values\":{\"a\":"
    for data in [half, b"", b"\xff\xfe\x00"] {
      @fs.write_bytes_to_file(path, data)
      let prefs = reopen(app, path)
      assert_eq(prefs.corrupted_backup(), Some("\{path}.corrupt"))
      assert_eq(@fs.read_file_to_bytes("\{path}.corrupt"), data)
      assert_eq(prefs.keys(), [])
      prefs.set_string("a", "新")
      flush_now(app, prefs)
      let again = reopen(app, path)
      assert_eq(again.corrupted_backup(), None)
      assert_eq(again.get_string("a"), Some("新"))
    }
  })
}

///|
/// 写到 `path` 应当失败：两种回调都带上原因，改动留在内存里；`repair` 之后重试成功。
fn check_failure(
  app : @ui.App,
  path : String,
  repair : () -> Unit raise,
) -> Unit raise {
  let prefs = open_at(app, path)
  let errors = []
  prefs.on_write_error(error => errors.push("\{error}"))
  prefs.set_string("a", "1")
  app.wait_background()
  assert_eq(errors.length(), 1)
  let reason = try flush_now(app, prefs) catch {
    Io(reason) => reason
    error => raise error
  } noraise {
    _ => fail("应当失败")
  }
  assert_true(reason.has_prefix("\{path}："))
  assert_true(errors[0].contains(reason))
  assert_eq(prefs.get_string("a"), Some("1"))
  repair()
  flush_now(app, prefs)
  assert_eq(reopen(app, path).get_string("a"), Some("1"))
}

///|
test "目录不存在时写失败有回调，能写之后重试成功" {
  with_dir("missing", dir => {
    let parent = "\{dir}/后来才有"
    let path = "\{parent}/prefs.a.json"
    check_failure(@ui.App::new(), path, () => @fs.create_dir(parent))
    @fs.remove_file(path)
    @fs.remove_dir(parent)
  })
}

///|
#borrow(path)
extern "C" fn set_read_only(path : Bytes, on : Bool) -> Bool = "moonbow_prefs_test_read_only"

///|
test "只读目录写失败有回调，原来的内容不变，恢复权限后重试成功" {
  with_dir("readonly", dir => {
    let app = @ui.App::new()
    let path = "\{dir}/prefs.a.json"
    let first = open_at(app, path)
    first.set_string("old", "旧")
    flush_now(app, first)
    opened.remove(path)
    let bytes = @utf8.encode(dir)
    defer set_read_only(bytes, false) |> ignore
    // Windows 的目录没有只读权限，root 用户不受权限限制
    guard set_read_only(bytes, true) else { return }
    let saved = @fs.read_file_to_bytes(path)
    check_failure(app, path, () => {
      assert_eq(@fs.read_file_to_bytes(path), saved)
      set_read_only(bytes, false) |> ignore
    })
    assert_eq(reopen(app, path).get_string("old"), Some("旧"))
  })
}

///|
test "读不出来时报错，不当成空的" {
  with_dir("unreadable", dir => {
    let app = @ui.App::new()
    // 路径是目录，存在但读不了
    let path = "\{dir}/prefs.a.json"
    @fs.create_dir(path)
    let failed = try open_at(app, path) |> ignore catch {
      Io(_) => true
      _ => false
    } noraise {
      _ => false
    }
    assert_true(failed)
    @fs.remove_dir(path)
  })
}

///|
test "上次崩溃留下的临时文件在打开时清掉，别的文件不动" {
  with_dir("stale", dir => {
    let app = @ui.App::new()
    // 进程号的上限远小于它，不会有这个进程
    for
      name in [
        "prefs.a.json.2000000000.tmp", "prefs.ab.json.2000000000.tmp", "prefs.a.json.x.tmp",
      ] {
      @fs.write_string_to_file("\{dir}/\{name}", "半截")
    }
    open_at(app, "\{dir}/prefs.a.json") |> ignore
    let left = @fs.read_dir(dir).to_owned()
    left.sort()
    if @host.WINDOWS {
      assert_eq(left, ["prefs.ab.json.2000000000.tmp"])
    } else {
      assert_eq(left, ["prefs.a.json.x.tmp", "prefs.ab.json.2000000000.tmp"])
    }
  })
}
