// 用替身检查调用方看到的行为。真正的进程和线程见 `process_test.mbt`。

///|
fn text(s : String) -> Bytes {
  @utf8.encode(s)
}

///|
/// 测试用的处理函数。`runs` 记下执行过的请求。
fn register(runs : Array[String]) -> (@worker.Registry) -> Unit {
  registry => {
    let mut total = 0
    registry.handle("echo", (input, _) => {
      runs.push(@utf8.decode(input))
      input
    })
    registry.handle("add", (input, _) => {
      total += input.length()
      text("\{total}")
    })
    registry.handle("fail", (_, _) => fail("格式不对"))
    registry.handle("steps", (input, request) => {
      for i in 0..<input.length() {
        if request.is_canceled() {
          runs.push("在第 \{i} 步取消")
          return b""
        }
        request.progress(text("\{i}"))
      }
      b"done"
    })
  }
}

///|
/// 登记一个把结果记成文字的回调。
fn log_result(
  log : Array[String],
) -> (Result[Bytes, @worker.WorkerError], @ui.App) -> Unit {
  (result, _) => {
    log.push(
      match result {
        Ok(output) => @utf8.decode_lossy(output)
        Err(error) => "错误：\{error}"
      },
    )
  }
}

///|
test "调用：结果不在 call 里交付，按顺序返回，状态留在工作端里" {
  @testing.run(t => {
    let runs = []
    t.serve_workers(register(runs))
    let pool = @worker.Pool::new(t.app())
    let log = []
    pool.call("add", b"123", log_result(log)) |> ignore
    pool.call("echo", text("你好"), log_result(log)) |> ignore
    pool.call("add", b"45", log_result(log)) |> ignore
    assert_eq(log, [])
    t.run_until_parked()
    assert_eq(log, ["3", "你好", "5"])
  })
}

///|
test "错误：处理函数抛错、名字没有登记，之后照常使用" {
  @testing.run(t => {
    t.serve_workers(register([]))
    let pool = @worker.Pool::new(t.app())
    let results : Array[Result[Bytes, @worker.WorkerError]] = []
    for name in ["fail", "没有这个", "echo"] {
      pool.call(name, b"x", (result, _) => results.push(result)) |> ignore
    }
    t.run_until_parked()
    assert_true(
      results[0] is Err(Failed(message)) && message.contains("格式不对"),
    )
    assert_eq(results[1], Err(UnknownHandler("没有这个")))
    assert_eq(results[2], Ok(b"x"))
  })
}

///|
test "取消：没开始的不执行，执行中的看得到取消，两者都不再回调" {
  @testing.run(t => {
    let runs = []
    t.serve_workers(register(runs))
    let pool = @worker.Pool::new(t.app())
    let log = []
    let progress = []
    let running : Ref[@worker.Call?] = Ref(None)
    running.val = Some(
      pool.call("steps", b"abcdef", log_result(log), on_progress=(step, _) => {
        progress.push(@utf8.decode_lossy(step))
        if progress.length() == 2 && running.val is Some(call) {
          call.cancel()
        }
      }),
    )
    let queued = pool.call("echo", text("排队"), log_result(log))
    pool.call("echo", text("最后"), log_result(log)) |> ignore
    assert_true(queued.is_pending())
    queued.cancel()
    queued.cancel()
    assert_false(queued.is_pending())
    t.run_until_parked()
    assert_eq(progress, ["0", "1"])
    assert_eq(runs, ["在第 2 步取消", "最后"])
    assert_eq(log, ["最后"])
  })
}

///|
test "多个工作端：空着的先接，都忙时排队，排队的也能取消" {
  @testing.run(t => {
    let runs = []
    t.serve_workers(register(runs), latency=10.0)
    let pool = @worker.Pool::new(t.app(), size=2)
    let log = []
    let calls = ["a", "b", "c", "d"].map(name => {
      pool.call("echo", text(name), log_result(log))
    })
    t.pump(ms=10.0)
    assert_eq(log, ["a", "b"])
    calls[2].cancel()
    t.pump(ms=20.0)
    assert_eq(log, ["a", "b", "d"])
    assert_eq(runs, ["a", "b", "d"])
  })
}

///|
test "崩溃：手里的请求都失败并通知，之后的请求用新的工作端，状态从头开始" {
  @testing.run(t => {
    t.serve_workers(register([]), latency=5.0)
    let crashes = []
    let pool = @worker.Pool::new(t.app(), on_crash=(reason, _) => {
      crashes.push(reason)
    })
    let log = []
    pool.call("add", b"123", log_result(log)) |> ignore
    t.pump(ms=5.0)
    pool.call("add", b"1", log_result(log)) |> ignore
    pool.call("add", b"1", log_result(log)) |> ignore
    t.crash_workers()
    assert_eq(crashes, ["模拟的崩溃"])
    pool.call("add", b"12", log_result(log)) |> ignore
    t.pump(ms=5.0)
    assert_eq(log, [
      "3", "错误：工作端崩溃：模拟的崩溃", "错误：工作端崩溃：模拟的崩溃",
      "2",
    ])
  })
}

///|
test "关闭：没完成的和之后的请求都以 Closed 结束" {
  @testing.run(t => {
    let runs = []
    t.serve_workers(register(runs), latency=5.0)
    let pool = @worker.Pool::new(t.app(), size=2)
    let log = []
    for name in ["a", "b", "c"] {
      pool.call("echo", text(name), log_result(log)) |> ignore
    }
    pool.close()
    pool.close()
    pool.call("echo", b"d", log_result(log)) |> ignore
    assert_eq(log, [])
    t.pump(ms=20.0)
    assert_eq(log, Array::make(4, "错误：工作端已经关闭"))
    assert_eq(runs, [])
  })
}

///|
test "async：等到结果，错误在等待处抛出，任务取消时请求也取消" {
  @testing.run(t => {
    let runs = []
    t.serve_workers(register(runs), latency=10.0)
    let app = t.app()
    let pool = @worker.Pool::new(app)
    let log = []
    app.spawn(app => {
      log.push(@utf8.decode_lossy(pool.run("echo", b"one")))
      ignore(pool.run("fail", b"")) catch {
        Failed(_) => log.push("接住了错误")
        error => raise error
      }
      ignore(app.with_timeout(5.0, () => pool.run("echo", b"slow"))) catch {
        @ui.Timeout => log.push("超时")
        error => raise error
      }
    })
    |> ignore
    for _ in 0..<5 {
      t.pump(ms=10.0)
    }
    assert_eq(log, ["one", "接住了错误", "超时"])
    assert_eq(runs, ["one"])
  })
}

///|
test "表：按行列读回文字和数字，空表也行，截断的报错" {
  let writer = @worker.TableWriter::new([Text, Int, Double])
  writer.text("名字 🌙")
  writer.int(-9007199254740993L)
  writer.double(0.1)
  writer.text("")
  writer.int(7L)
  writer.double(-1.0e300)
  let data = writer.finish()
  let table = @worker.Table::open(data)
  assert_eq(table.rows(), 2)
  assert_eq(table.text(0, 0), "名字 🌙")
  assert_eq(table.int(0, 1), -9007199254740993L)
  assert_eq(table.double(0, 2), 0.1)
  assert_eq(table.text(1, 0), "")
  assert_eq(table.int(1, 1), 7L)
  assert_eq(table.double(1, 2), -1.0e300)
  assert_eq(
    @worker.Table::open(@worker.TableWriter::new([Text]).finish()).rows(),
    0,
  )
  for bad in [b"", data[:20].to_owned(), Bytes::make(16, b'\xFF')] {
    let opened = Some(@worker.Table::open(bad)) catch { _ => None }
    assert_true(opened is None)
  }
}
