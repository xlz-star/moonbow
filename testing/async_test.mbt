// 异步任务（`@ui.App::spawn`）在假时钟和确定性后台执行器下的行为。

///|
suberror TestFailure {
  TestFailure(String)
}

///|
priv struct Page {
  mut text : String
  mut renders : Int32
}

///|
impl @ui.Render for Page with fn render(self, _window, _cx) {
  self.renders += 1
  @ui.div().child(self.text).into_any()
}

///|
/// 宽 `width` 像素的一行图片。
fn image_job(width : Int32) -> @background.Job {
  @image.rgba_job(width, 1, Bytes::make(width * 4, b'\xFF'))
}

///|
fn image_width(job : @background.Job) -> Int32 raise {
  @image.take(job).width
}

///|
test "顺序等待：每一步都在上一步的时间之后，任务体不在 spawn 里执行" {
  @testing.run(iterations=3, t => {
    let app = t.app()
    let log = []
    let task = app.spawn(app => {
      log.push("开始 \{app.now()}")
      app.sleep(100.0)
      log.push("一 \{app.now()}")
      let width = image_width(app.run_background(image_job(3)))
      log.push("图片 \{width}")
      app.sleep(50.0)
      log.push("二 \{app.now()}")
      width * 2
    })
    assert_true(log.is_empty())
    assert_eq(task.status(), Pending)
    t.pump_and_settle()
    assert_eq(log, ["开始 0", "一 100", "图片 3", "二 150"])
    assert_eq(task.status(), Done)
  })
}

///|
test "并发：同时启动的任务交替执行，等待另一个任务拿到它的结果" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let slow = app.spawn(app => {
      app.sleep(30.0)
      log.push("慢")
      7
    })
    let fast = app.spawn(app => {
      app.sleep(10.0)
      log.push("快")
      slow.wait() + 1
    })
    let sum = Ref(0)
    app.spawn(_ => sum.val = fast.wait() + slow.wait()) |> ignore
    t.pump_and_settle()
    assert_eq(log, ["快", "慢"])
    assert_eq(sum.val, 15)
    assert_eq(t.now(), 30.0)
  })
}

///|
test "恢复后能更新实体并通知重画；在实体的更新里启动不会重入" {
  @testing.run(t => {
    let page = t.mount((cx : @ui.Context[Page]) => {
      cx.spawn((this, app) => {
        this.update(app, (page, cx) => {
          page.text = "加载中"
          cx.notify()
        })
        app.sleep(20.0)
        this.update(app, (page, cx) => {
          page.text = "完成"
          cx.notify()
        })
      })
      |> ignore
      { text: "", renders: 0, }
    })
    t.pump()
    t.expect_one(@testing.by_text("加载中"))
    let renders = t.read(page).renders
    t.pump(ms=20.0)
    t.expect_one(@testing.by_text("完成"))
    assert_eq(t.read(page).renders, renders + 1)
  })
}

///|
test "超时：到时限取消里面的任务，等它清理完再抛出；没到时限返回结果或原来的错误" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    app.spawn(app => {
      app.with_timeout(50.0, () => {
        defer log.push("清理")
        app.sleep(1000.0)
        log.push("不该到这里")
      }) catch {
        @ui.TaskError::Timeout => log.push("超时 \{app.now()}")
        err => log.push("错误 \{err}")
      }
      let value = app.with_timeout(50.0, () => {
        app.sleep(20.0)
        5
      })
      log.push("值 \{value}")
      app.with_timeout(50.0, () => raise TestFailure("里面")) catch {
        TestFailure(text) => log.push("失败 \{text}")
        err => log.push("错误 \{err}")
      }
    })
    |> ignore
    t.pump_and_settle()
    assert_eq(log, ["清理", "超时 50", "值 5", "失败 里面"])
    // 里面的定时器和超时的定时器都已经取消，时钟没有走到 1000
    assert_eq(t.now(), 70.0)
  })
}

///|
test "超时可以嵌套，内层先到只影响内层" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    app.spawn(app => {
      app.with_timeout(100.0, () => {
        app.with_timeout(10.0, () => app.sleep(1000.0)) catch {
          err => log.push("内层 \{err}")
        }
        app.sleep(1000.0)
      }) catch {
        err => log.push("外层 \{err} \{app.now()}")
      }
    })
    |> ignore
    t.pump_and_settle()
    assert_eq(log, ["内层 等待超时", "外层 等待超时 100"])
  })
}

///|
test "全部等待：结果按原来的顺序；一个失败时取消其余的，清理完再抛出" {
  @testing.run(iterations=3, t => {
    let app = t.app()
    let log = []
    app.spawn(app => {
      try {
        let widths = app.wait_all([
          () => {
            app.sleep(30.0)
            image_width(app.run_background(image_job(1)))
          },
          () => image_width(app.run_background(image_job(2))),
          () => 3,
        ])
        log.push(widths.map(width => width.to_string()).join(" "))
        let none : Array[Int32] = app.wait_all([])
        log.push("\{none.length()}")
        app.wait_all([
          () => {
            defer log.push("清理")
            app.sleep(1000.0)
          },
          () => {
            app.sleep(5.0)
            raise TestFailure("坏了")
          },
        ])
        |> ignore
      } catch {
        TestFailure(text) => log.push("失败 \{text}")
        err => log.push("错误 \{err}")
      }
    })
    |> ignore
    t.pump_and_settle()
    assert_eq(log, ["1 2 3", "0", "清理", "失败 坏了"])
    assert_eq(t.now(), 35.0)
  })
}

///|
test "全部等待：同一轮里又有一个失败，没人拿到的那个交给处理函数" {
  @testing.run(t => {
    let app = t.app()
    let caught = []
    app.spawn(app => {
      try {
        let _ : Array[Unit] = app.wait_all([
          () => raise TestFailure("一"),
          () => raise TestFailure("二"),
        ])
      } catch {
        TestFailure(text) => caught.push(text)
        _ => ()
      }
    })
    |> ignore
    t.run_until_parked()
    assert_eq(caught, ["一"])
    guard t.take_task_errors() is [TestFailure(text)] else {
      fail("应当报告一个错误")
    }
    assert_eq(text, "二")
  })
}

///|
test "取最先完成的：返回它的结果或错误，取消其余的" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    app.spawn(app => {
      try {
        let first = app.wait_any([
          () => {
            defer log.push("清理")
            app.sleep(100.0)
            "慢"
          },
          () => {
            app.sleep(10.0)
            "快"
          },
        ])
        log.push(first)
        app.wait_any([
          () => app.sleep(100.0),
          () => raise TestFailure("先失败"),
        ])
      } catch {
        TestFailure(text) => log.push(text)
        err => log.push("错误 \{err}")
      }
    })
    |> ignore
    t.pump_and_settle()
    assert_eq(log, ["清理", "快", "先失败"])
    assert_eq(t.now(), 10.0)
  })
}

///|
test "挂起中取消定时：立即撤掉定时器，执行 defer 和 errdefer，catch 接不住" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let task = app.spawn(app => {
      defer log.push("defer")
      errdefer log.push("errdefer")
      app.with_timeout(5000.0, () => {
        defer log.push("里层")
        app.sleep(1000.0)
      }) catch {
        _ => log.push("不该接住")
      }
      log.push("不该到这里")
    })
    t.pump()
    assert_eq(app.pending_work().timers, 2)
    task.cancel()
    assert_eq(app.pending_work().timers, 0)
    assert_eq(log, ["里层", "errdefer", "defer"])
    assert_eq(task.status(), Canceled)
    // 重复取消没有副作用，取消不算错误
    task.cancel()
    t.pump_and_settle()
    assert_eq(log.length(), 3)
    assert_true(t.take_task_errors().is_empty())
  })
}

///|
test "挂起中取消后台任务：任务被丢弃" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let task = app.spawn(app => {
      defer log.push("清理")
      app.run_background(image_job(1)) |> ignore
      log.push("不该到这里")
    })
    // 只开始任务，不执行后台任务：确定性执行器在 poll 里先执行后台任务，再开始任务
    app.poll_background() |> ignore
    assert_eq(app.pending_work().background, 1)
    task.cancel()
    assert_eq(app.pending_work().background, 0)
    assert_eq(log, ["清理"])
  })
}

///|
test "挂起中取消回调式接口：调用一次取消函数；之后才来的结果忽略，多次结果取第一个" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let finish : Ref[(Int32) -> Unit] = Ref(_ => ())
    let start = (done : (Int32) -> Unit) => {
      finish.val = done
      () => log.push("中止")
    }
    let canceled = app.spawn(app => log.push("\{app.wait_callback(start)}"))
    t.pump()
    canceled.cancel()
    canceled.cancel()
    (finish.val)(1)
    t.pump()
    assert_eq(log, ["中止"])
    let kept = app.spawn(app => app.wait_callback(start))
    t.pump()
    (finish.val)(2)
    (finish.val)(3)
    t.pump()
    let value = Ref(0)
    app.spawn(_ => value.val = kept.wait()) |> ignore
    t.pump()
    assert_eq(value.val, 2)
    // 已经完成的取消不了，也不调用取消函数
    kept.cancel()
    assert_eq(kept.status(), Done)
    assert_eq(log, ["中止"])
  })
}

///|
test "结果已经到了、还没恢复时取消：按取消处理，不调用取消函数" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let finish : Ref[() -> Unit] = Ref(() => ())
    let task = app.spawn(app => {
      defer log.push("清理")
      app.wait_callback(done => {
        finish.val = () => done(())
        () => log.push("中止")
      })
      log.push("不该到这里")
    })
    t.pump()
    (finish.val)()
    task.cancel()
    t.pump()
    assert_eq(log, ["清理"])
  })
}

///|
test "还没开始就取消的任务不执行；任务取消自己时到下一个等待处结束" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let early = app.spawn(_ => log.push("不该执行"))
    early.cancel()
    assert_eq(early.status(), Canceled)
    let own : Ref[@ui.Task[Unit]?] = Ref(None)
    own.val = Some(
      app.spawn(app => {
        defer log.push("清理")
        own.val.unwrap().cancel()
        log.push("还在执行")
        app.sleep(0.0)
        log.push("不该到这里")
      }),
    )
    t.pump_and_settle()
    assert_eq(log, ["还在执行", "清理"])
  })
}

///|
test "在实体自己的更新里取消：清理等更新结束才执行，能更新这个实体" {
  @testing.run(t => {
    let app = t.app()
    let page = app.new_entity(_ => { text: "", renders: 0, })
    let task = page.update(app, (_, cx) => {
      cx.spawn((this, app) => {
        defer this.update(app, (page, _) => page.text = "已清理")
        app.sleep(1000.0)
      })
    })
    t.pump()
    let during = page.update(app, (page, _) => {
      task.cancel()
      page.text
    })
    assert_eq(during, "")
    assert_eq(t.read(page).text, "已清理")
  })
}

///|
test "等待被取消的任务得到 Canceled；等待方取消不影响被等的任务" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let target = app.spawn(app => app.sleep(1000.0))
    app.spawn(_ => {
      target.wait() catch {
        @ui.TaskError::Canceled => log.push("取消了")
        err => log.push("错误 \{err}")
      }
    })
    |> ignore
    t.pump()
    target.cancel()
    t.pump()
    assert_eq(log, ["取消了"])
    let kept = app.spawn(app => {
      app.sleep(10.0)
      1
    })
    let waiter = app.spawn(_ => kept.wait())
    t.pump()
    waiter.cancel()
    t.pump_and_settle()
    assert_eq(waiter.status(), Canceled)
    assert_eq(kept.status(), Done)
  })
}

///|
test "实体释放后取消它的任务，清理里更新它什么也不做" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let page = app.new_entity(cx => {
      cx.spawn((this, app) => {
        defer {
          this.update(app, (_, _) => log.push("不该更新"))
          log.push("清理")
        }
        app.sleep(100.0)
        log.push("不该到这里")
      })
      |> ignore
      { text: "", renders: 0, }
    })
    t.pump()
    app.release(page)
    assert_eq(log, ["清理"])
    assert_eq(app.pending_work().timers, 0)
    t.pump_and_settle()
    assert_eq(log.length(), 1)
  })
}

///|
test "同一次更新里先唤醒任务再释放实体：任务不再恢复；没开始的也不开始" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let finish : Ref[() -> Unit] = Ref(() => ())
    let page = app.new_entity(cx => {
      cx.spawn((_, app) => {
        defer log.push("清理")
        app.wait_callback(done => {
          finish.val = () => done(())
          () => ()
        })
        log.push("不该到这里")
      })
      |> ignore
      { text: "", renders: 0, }
    })
    t.pump()
    // 网页宿主把整轮主循环包在一次更新里：释放的回调在恢复任务之后才来
    app.update(() => {
      (finish.val)()
      page.update(app, (_, cx) => {
        cx.spawn((_, _) => log.push("不该开始")) |> ignore
      })
      app.release(page)
      app.poll_background() |> ignore
    })
    t.pump()
    assert_eq(log, ["清理"])
  })
}

///|
test "窗口关闭：跟着它的任务取消，清理在 on_closed 之前执行；别的任务继续" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let second = t.open_window()
    second.window().on_closed(() => log.push("on_closed"))
    app.spawn(window=second.window(), app => {
      defer log.push("清理")
      app.sleep(100.0)
      log.push("不该到这里")
    })
    |> ignore
    app.spawn(app => {
      app.sleep(100.0)
      log.push("应用的任务")
    })
    |> ignore
    t.pump()
    let window = second.window()
    second.close_window()
    assert_eq(log, ["清理", "on_closed"])
    let late = app.spawn(window~, _ => log.push("不该开始"))
    assert_eq(late.status(), Canceled)
    t.pump_and_settle()
    assert_eq(log, ["清理", "on_closed", "应用的任务"])
  })
}

///|
test "应用退出：被拒绝时任务照常；通过后全部取消并清理，不再启动新任务" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let allow = Ref(false)
    t.window().on_close_requested(() => allow.val)
    app.spawn(app => {
      defer {
        log.push("清理")
        app.spawn(_ => log.push("不该开始")) |> ignore
      }
      app.sleep(100.0)
    })
    |> ignore
    t.pump()
    assert_false(app.request_quit())
    assert_true(log.is_empty())
    allow.val = true
    assert_true(app.request_quit())
    assert_eq(log, ["清理"])
    assert_eq(app.spawn(_ => ()).status(), Canceled)
    t.pump()
    assert_eq(log.length(), 1)
  })
}

///|
test "任务里再启动任务：各自独立，父任务结束或取消不影响它" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let parent = app.spawn(app => {
      app.spawn(app => {
        app.sleep(20.0)
        log.push("子")
      })
      |> ignore
      log.push("父")
      app.sleep(1000.0)
    })
    t.pump()
    parent.cancel()
    t.pump_and_settle()
    assert_eq(log, ["父", "子"])
  })
}

///|
test "没人接的错误只报一次；有任务在等的交给它；之后再等仍然抛出" {
  @testing.run(t => {
    let app = t.app()
    let caught = []
    let failed = app.spawn(_ => {
      if caught.is_empty() {
        raise TestFailure("没人接")
      }
    })
    t.run_until_parked()
    assert_eq(failed.status(), Failed)
    assert_eq(t.take_task_errors().length(), 1)
    let watched = app.spawn(app => {
      app.sleep(10.0)
      if caught.is_empty() {
        raise TestFailure("有人接")
      }
    })
    app.spawn(_ => {
      watched.wait() catch {
        TestFailure(text) => caught.push(text)
        _ => ()
      }
      failed.wait() catch {
        TestFailure(text) => caught.push(text)
        _ => ()
      }
    })
    |> ignore
    t.pump_and_settle()
    assert_eq(caught, ["有人接", "没人接"])
    assert_true(t.take_task_errors().is_empty())
  })
}

///|
test "等待方在拿到错误之前被取消：错误交给处理函数，不会丢" {
  @testing.run(t => {
    let app = t.app()
    let finish : Ref[() -> Unit] = Ref(() => ())
    let failed = app.spawn(app => {
      app.wait_callback(done => {
        finish.val = () => done(())
        () => ()
      })
      if app.now() >= 0.0 {
        raise TestFailure("丢了")
      }
    })
    // 排在 `failed` 后面、`waiter` 前面：`failed` 刚出错、`waiter` 还没恢复时取消它
    let waiter : Ref[@ui.Task[Unit]?] = Ref(None)
    let canceler = app.spawn(app => {
      app.wait_callback(done => {
        let last = finish.val
        finish.val = () => {
          last()
          done(())
        }
        () => ()
      })
      waiter.val.unwrap().cancel()
    })
    waiter.val = Some(app.spawn(_ => failed.wait()))
    t.pump()
    (finish.val)()
    t.pump()
    assert_eq(canceler.status(), Done)
    assert_eq(waiter.val.unwrap().status(), Canceled)
    guard t.take_task_errors() is [TestFailure(text)] else {
      fail("应当报告一个错误")
    }
    assert_eq(text, "丢了")
  })
}

///|
test "测试结束时：没接住的错误、没结束的任务都算失败，并指出在哪里启动" {
  let mut errors = []
  @testing.run(t => {
    t.app().spawn(app => if app.now() == 0.0 { raise TestFailure("甲") })
    |> ignore
  }) catch {
    @testing.TaskFailed(errors=found) => errors = found
    err => fail("应当报告任务的错误：\{err}")
  }
  assert_eq(errors.length(), 1)
  assert_true(errors[0].contains("async_test.mbt"))
  let mut pending = ""
  @testing.run(t => {
    t.app().spawn(app => app.wait_callback((_ : (Unit) -> Unit) => () => ()))
    |> ignore
  }) catch {
    @testing.PendingAtEnd(pending=found) => pending = found
    err => fail("应当报告没结束的任务：\{err}")
  }
  assert_true(pending.contains("1 个异步任务"))
  assert_true(pending.contains("async_test.mbt"))
}

///|
test "等待已经完成的任务立即返回，可以等多次" {
  @testing.run(t => {
    let app = t.app()
    let done = app.spawn(_ => "结果")
    t.pump()
    let got = []
    app.spawn(_ => {
      got.push(done.wait())
      got.push(done.wait())
    })
    |> ignore
    t.pump()
    assert_eq(got, ["结果", "结果"])
  })
}

///|
test "等待自己、互相等待、子任务等父任务都抛出 Deadlock" {
  @testing.run(t => {
    let app = t.app()
    let log = []
    let own : Ref[@ui.Task[Unit]?] = Ref(None)
    own.val = Some(
      app.spawn(_ => {
        own.val.unwrap().wait() catch {
          @ui.TaskError::Deadlock => log.push("自己")
          err => log.push("错误 \{err}")
        }
      }),
    )
    t.pump()
    let second : Ref[@ui.Task[Unit]?] = Ref(None)
    let first = app.spawn(_ => second.val.unwrap().wait())
    second.val = Some(
      app.spawn(_ => {
        first.wait() catch {
          @ui.TaskError::Deadlock => log.push("互相")
          err => log.push("错误 \{err}")
        }
      }),
    )
    t.pump()
    assert_eq(first.status(), Done)
    let parent : Ref[@ui.Task[Unit]?] = Ref(None)
    parent.val = Some(
      app.spawn(app => {
        app.with_timeout(100.0, () => parent.val.unwrap().wait()) catch {
          @ui.TaskError::Deadlock => log.push("父子")
          err => log.push("错误 \{err}")
        }
      }),
    )
    t.pump()
    assert_eq(log, ["自己", "互相", "父子"])
  })
}

///|
test "10 万次立即完成的等待、10 万次启动并等待、10 万层等待链都不爆栈" {
  @testing.run(t => {
    let app = t.app()
    let count = 100000
    let done = app.spawn(_ => 1)
    let sum = Ref(0)
    app.spawn(app => {
      for _ in 0..<count {
        sum.val += done.wait()
      }
      for _ in 0..<count {
        sum.val += app.wait_callback(done => {
          done(1)
          () => ()
        })
      }
      for _ in 0..<count {
        sum.val += app.spawn(_ => 1).wait()
      }
    })
    |> ignore
    t.run_until_parked()
    assert_eq(sum.val, 3 * count)
    let mut last = app.spawn(app => {
      app.sleep(1.0)
      0
    })
    for _ in 0..<count {
      let previous = last
      last = app.spawn(_ => previous.wait() + 1)
    }
    let depth = Ref(0)
    app.spawn(_ => depth.val = last.wait()) |> ignore
    t.pump_and_settle()
    assert_eq(depth.val, count)
  })
}
