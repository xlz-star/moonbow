///|
test "应用状态：重复的不通知，跳过的中间状态补上，来回顺序一致" {
  let app = @ui.App::new()
  let seen = []
  app.observe_lifecycle((state, app) => {
    // 回调里查到的就是这次的状态
    assert_true(app.lifecycle() == state) catch {
      _ => abort("状态对不上")
    }
    seen.push(state)
  })
  |> ignore
  assert_eq(app.lifecycle(), Inactive)
  app.set_lifecycle(Inactive)
  app.set_lifecycle(Active)
  app.set_lifecycle(Active)
  app.set_lifecycle(Background)
  app.set_lifecycle(Background)
  app.set_lifecycle(Active)
  app.set_lifecycle(Terminating)
  assert_true(
    seen
    is [
      Active,
      Inactive,
      Background,
      Inactive,
      Active,
      Inactive,
      Background,
      Terminating,
    ],
  )
}

///|
test "应用状态：更新实体期间到达的等更新结束再通知，回调里又变化时仍按先后" {
  let app = @ui.App::new()
  app.set_lifecycle(Active)
  let seen = []
  let counter = app.new_entity(_ => Ref(0))
  app.observe_lifecycle((state, app) => {
    counter.update(app, (value, _) => value.val += 1)
    seen.push(state)
    // 收到失活时系统紧接着又把应用带回前台
    if state is Inactive && seen.length() == 1 {
      app.set_lifecycle(Active)
    }
  })
  |> ignore
  counter.update(app, (_, _) => {
    app.set_lifecycle(Background)
    assert_eq(seen.length(), 0) catch {
      _ => abort("更新没结束就通知了")
    }
  })
  assert_true(seen is [Inactive, Background, Inactive, Active])
  assert_eq(counter.read(app).val, 4)
}

///|
test "应用状态：取消订阅、释放实体之后不再通知，回调里取消别的观察者立即生效" {
  let app = @ui.App::new()
  let seen = []
  let second : Ref[@ui.Subscription?] = Ref(None)
  let first = app.observe_lifecycle((_, _) => {
    seen.push("一")
    if second.val is Some(other) {
      other.unsubscribe()
    }
  })
  second.val = Some(app.observe_lifecycle((_, _) => seen.push("二")))
  let entity = app.new_entity(cx => {
    cx.observe_lifecycle((_, _, _) => seen.push("实体")) |> ignore
    0
  })
  app.set_lifecycle(Active)
  assert_eq(seen, ["一", "实体"])
  app.release(entity)
  first.unsubscribe()
  app.set_lifecycle(Background)
  assert_eq(seen, ["一", "实体"])
}

///|
test "应用状态：关掉最后一个窗口时，实体释放之前通知即将结束" {
  let app = @ui.App::new()
  let first = @ui.Window::new(app)
  let last = @ui.Window::new(app)
  app.set_lifecycle(Active)
  let events = []
  app.observe_lifecycle((state, _) => events.push("\{Repr(state)}")) |> ignore
  last.on_closed(() => events.push("释放"))
  first.request_close() |> ignore
  first.dispose()
  assert_eq(events, [])
  last.request_close() |> ignore
  last.dispose()
  assert_eq(events, ["Inactive", "Background", "Terminating", "释放"])
}
