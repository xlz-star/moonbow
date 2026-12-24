///|
/// 用假时钟的应用，返回应用和它的当前时间。
fn task_app() -> (App, Ref[Double]) {
  let app = App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  (app, now)
}

///|
test "一轮恢复用完时间就停，剩下的留到下一轮，并让宿主马上再来" {
  let (app, now) = task_app()
  let order = []
  for i in 0..<10 {
    app.spawn(_ => {
      order.push(i)
      now.val += 1.0
    })
    |> ignore
  }
  assert_eq(app.next_timer_at(), Some(0.0))
  assert_eq(app.poll_background(), 4)
  assert_eq(app.next_timer_at(), Some(now.val))
  assert_eq(app.poll_background(), 4)
  assert_eq(app.poll_background(), 2)
  assert_eq(app.next_timer_at(), None)
  assert_eq(order, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
}

///|
test "互相唤醒停不下来的任务不会卡住一轮" {
  let (app, _) = task_app()
  let stop = Ref(false)
  app.spawn(app => {
    while !stop.val {
      app.spawn(_ => ()).wait()
    }
  })
  |> ignore
  assert_eq(app.poll_background(), MAX_RESUMES)
  stop.val = true
  app.poll_background() |> ignore
  assert_true(app.tasks.live.is_empty())
}

///|
test "长期存活的实体反复启动任务，不积累登记" {
  let (app, now) = task_app()
  let entity = app.new_entity(_ => 0)
  let registered = () => {
    entity.slot.release_observers.map_or(0, observers => observers.length())
  }
  for _ in 0..<100 {
    entity.update(app, (_, cx) => {
      cx.spawn((_, app) => app.sleep(1.0)) |> ignore
      cx.spawn((_, _) => ()).cancel()
    })
    app.poll_background() |> ignore
    assert_eq(registered(), 1)
    now.val += 1.0
    app.poll_background() |> ignore
  }
  assert_eq(registered(), 0)
  assert_true(app.owned.is_empty())
  assert_true(app.tasks.live.is_empty())
  assert_true(app.timers.is_empty())
}

///|
test "任务在事件里就绪时唤醒宿主一次，在一轮主循环里就绪时不用" {
  let (app, now) = task_app()
  let window = Window::new(app)
  window.dirty = false
  let wakes = Ref(0)
  window.on_invalidate(() => wakes.val += 1)
  app.update(() => app.spawn(app => app.sleep(5.0)) |> ignore)
  assert_eq(wakes.val, 1)
  app.poll_background() |> ignore
  now.val += 5.0
  app.poll_background() |> ignore
  assert_eq(wakes.val, 1)
  assert_false(window.is_dirty())
}

///|
test "最后一个窗口按正常流程关闭时取消全部任务；直接释放窗口时不影响应用的任务" {
  let (app, _) = task_app()
  let kept = Window::new(app)
  let log = []
  app.spawn(app => {
    defer log.push("清理")
    app.sleep(100.0)
  })
  |> ignore
  app.poll_background() |> ignore
  kept.dispose()
  assert_true(log.is_empty())
  let first = Window::new(app)
  let last = Window::new(app)
  assert_true(first.request_close())
  first.dispose()
  assert_true(log.is_empty())
  assert_true(last.request_close())
  last.dispose()
  assert_eq(log, ["清理"])
  assert_eq(app.spawn(_ => ()).status(), Canceled)
}

///|
test "退出时清理代码出的错当场报告" {
  let (app, _) = task_app()
  let errors = []
  app.set_task_error_handler((err, _) => errors.push(err.to_string()))
  let task = app.spawn(app => {
    defer (if errors.is_empty() { raise TaskError::Timeout })
    app.sleep(100.0)
  })
  app.poll_background() |> ignore
  assert_true(app.request_quit())
  assert_eq(errors, ["等待超时"])
  assert_eq(task.status(), Canceled)
}

///|
test "同时到点的定时器按时间、再按登记的顺序调用；回调里取消的不调用，新建的留到下一次" {
  let (app, now) = task_app()
  let log = []
  let dropped = app.after(6.0, _ => log.push("取消的"))
  app.after(5.0, app => {
    log.push("五")
    dropped.cancel()
    app.after(0.0, _ => log.push("新建的")) |> ignore
  })
  |> ignore
  app.after(3.0, _ => log.push("三甲")) |> ignore
  app.after(3.0, _ => log.push("三乙")) |> ignore
  now.val = 10.0
  assert_eq(app.poll_background(), 3)
  assert_eq(log, ["三甲", "三乙", "五"])
  assert_eq(app.poll_background(), 1)
  assert_eq(log.last(), Some("新建的"))
}

///|
test "wait_background 也等任务里提交的后台任务" {
  let app = App::new()
  app.set_deterministic_background(1UL)
  let widths = []
  app.spawn(app => {
    for width in 1..<=3 {
      let job = @image.rgba_job(width, 1, Bytes::make(width * 4, b'\xFF'))
      widths.push(@image.take(app.run_background(job)).width)
    }
  })
  |> ignore
  app.wait_background()
  assert_eq(widths, [1, 2, 3])
}
