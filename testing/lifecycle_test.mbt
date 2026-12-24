///|
test "模拟生命周期：窗口的前台状态跟着变，中间状态都经过" {
  let setup_seen = []
  @testing.run(
    setup=app => {
      app.observe_lifecycle((state, _) => setup_seen.push(state)) |> ignore
    },
    t => {
      debug_inspect(setup_seen, content="[Active]")
      assert_true(t.window().is_active())
      t.set_lifecycle(Background)
      assert_false(t.window().is_active())
      t.set_lifecycle(Active)
      assert_true(t.window().is_active())
      debug_inspect(
        setup_seen,
        content="[Active, Inactive, Background, Inactive, Active]",
      )
    },
  )
}

///|
test "模拟链接：登记之前打开的是冷启动，登记之后的立即交付" {
  @testing.run(t => {
    let seen = []
    t.open_link("reader://cold")
    t.app().on_open_link((url, _) => seen.push(url))
    t.pump()
    t.open_link("reader://warm")
    assert_eq(seen, ["reader://cold", "reader://warm"])
  })
}

///|
test "重新启动：setup 再跑一遍，状态和剪贴板还在，旧应用没做完的工作不算遗留" {
  let starts = Ref(0)
  @testing.run(width=320.0, setup=_ => starts.val += 1, t => {
    let n = Ref(7)
    t.app().restorable("n", () => Some(Json::number(n.val.to_double())))
    |> ignore
    t.app().after(1000.0, _ => abort("进程已经不在了")) |> ignore
    t.set_clipboard(Some("复制的"))
    n.val = 8
    let next = t.restart()
    assert_eq(starts.val, 2)
    assert_eq(next.size(), (320.0, 600.0))
    assert_eq(next.clipboard(), Some("复制的"))
    assert_eq(next.app().take_restored("n"), Some(Json::number(8.0)))
    next.pump(ms=2000.0)
    // 第二次重启从第二个应用保存的状态开始
    let last = next.restart()
    assert_eq(last.app().take_restored("n"), None)
  })
}

///|
test "重新启动之后遗留的工作照样报出来" {
  let result : Result[Unit, Error] = Ok(
    @testing.run(t => t.restart().app().after(1000.0, _ => ()) |> ignore),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(@testing.PendingAtEnd(..)))
}

///|
test "从保存的文字启动，和 save_state 配对" {
  let first = @testing.Tester::new()
  first.app().restorable("k", () => Some(Json::string("v"))) |> ignore
  let saved_state = first.save_state()
  first.finish()
  let next = @testing.Tester::new(saved_state~)
  assert_eq(next.app().take_restored("k"), Some(Json::string("v")))
  next.finish()
}
