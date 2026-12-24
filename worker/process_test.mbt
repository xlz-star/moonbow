// 真正的工作端。`moon test` 里是独立的进程：测试程序带着工作进程的参数再启动一次自己，执行到下面的
// `init` 就开始服务，不会去跑测试。`scripts/test/worker-threads.sh` 用手机的做法编译同一份测试，
// 那时是线程。

///|
fn init {
  if @worker.serve(register_real) {
    @env.exit(0)
  }
  if @env.args().contains(EXIT_FLAG) {
    exit_while_running()
  }
}

///|
/// 全局变量每个工作端各有一份。
let global_calls : Ref[Int32] = Ref(0)

///|
/// 顶层的数组字面量也是。
let global_cells : FixedArray[Int32] = [0, 0, 0, 0]

///|
/// 带着它启动测试程序，见 `exit_while_running`。
const EXIT_FLAG = "--exit-while-running"

///|
/// 扮演一个应用：工作端正在计算时退出，退出前打印工作端所在的进程号。
fn exit_while_running() -> Unit {
  let app = @ui.App::new()
  let mut pid = ""
  let mut started = false
  try {
    @worker.Pool::new(app).call("pid", b"", (output, _) => {
      pid = @utf8.decode_lossy(output.unwrap_or(b""))
    })
    |> ignore
    pump_until(app, () => pid != "")
    let pool = @worker.Pool::new(app)
    pool.call("spin", b"", (_, _) => (), on_progress=(_, _) => started = true)
    |> ignore
    pump_until(app, () => started)
  } catch {
    error => println("\{error}")
  }
  println(pid)
  @env.exit(0)
}

///|
fn register_real(registry : @worker.Registry) -> Unit {
  let words : Map[String, Int32] = Map([])
  registry.handle("count", (input, _) => {
    let word = @utf8.decode(input)
    words[word] = words.get_or_default(word, 0) + 1
    global_calls.val += 1
    global_cells[1] += 1
    text(
      "\{words[word]}/\{words.length()}/\{global_calls.val}/\{global_cells[1]}",
    )
  })
  registry.handle("reverse", (input, _) => {
    let length = input.length()
    Bytes::makei(length, i => input[length - 1 - i])
  })
  registry.handle("echo", (input, _) => input)
  registry.handle("fail", (_, _) => fail("格式不对"))
  registry.handle("steps", (input, request) => {
    for i in 0..<input.length() {
      request.progress(text("\{i}"))
    }
    input
  })
  // 一直算到取消为止，返回算了多少轮
  registry.handle("spin", (_, request) => {
    println("处理函数的输出不能混进结果")
    request.progress(text("\{@env.args().contains("--moonbow-worker")}"))
    let mut rounds = 0
    let scratch : Map[Int32, String] = Map([])
    while !request.is_canceled() {
      rounds += 1
      scratch[rounds % 100] = "第 \{rounds} 轮"
    }
    text("\{rounds}")
  })
  // 自己的进程号，也就是它启动的 shell 的父进程
  registry.handle("pid", (_, _) => {
    let shell = @process.spawn("/bin/sh", ["-c", "echo $PPID"])
    guard shell.stdout().wait_recv() is Message(pid) else {
      fail("没有输出")
    }
    pid
  })
  registry.handle("crash", (input, _) => {
    let index = input.length()
    let cells : FixedArray[Int32] = FixedArray::make(1, 0)
    text("\{cells[index + 1]}")
  })
}

///|
/// 推进 `app`，直到 `done` 或者超过 20 秒。
fn pump_until(app : @ui.App, done : () -> Bool) -> Unit raise {
  let deadline = app.now() + 20000.0
  while !done() {
    guard app.now() < deadline else { fail("等了 20 秒还没有结束") }
    app.poll_background() |> ignore
  }
}

///|
fn call_and_wait(
  app : @ui.App,
  pool : @worker.Pool,
  name : String,
  input : Bytes,
) -> Bytes raise {
  let mut result : Result[Bytes, @worker.WorkerError]? = None
  pool.call(name, input, (r, _) => result = Some(r)) |> ignore
  pump_until(app, () => result is Some(_))
  match result.unwrap() {
    Ok(output) => output
    Err(error) => raise error
  }
}

///|
test "真实工作端：状态保留在各自的工作端里，和主线程的全局变量不相通" {
  let app = @ui.App::new()
  let first = @worker.Pool::new(app)
  let second = @worker.Pool::new(app)
  global_calls.val = 100
  global_cells[1] = 100
  let call = (pool, word) => {
    @utf8.decode(call_and_wait(app, pool, "count", text(word)))
  }
  let start = call(first, "月")
  assert_true(start.has_prefix("1/1/"))
  assert_true(call(first, "月").has_prefix("2/1/"))
  assert_true(call(first, "弓").has_prefix("1/2/"))
  assert_true(call(second, "月").has_prefix("1/1/"))
  assert_eq(global_calls.val, 100)
  assert_eq(global_cells[1], 100)
  first.close()
  second.close()
}

///|
test "真实工作端：抛错、没有登记的名字，之后照常使用" {
  let app = @ui.App::new()
  let pool = @worker.Pool::new(app)
  let outcome = (name : String) => {
    try {
      call_and_wait(app, pool, name, b"x") |> ignore
      "没有出错"
    } catch {
      @worker.Failed(message) if message.contains("格式不对") => "抛错"
      @worker.UnknownHandler(name) => "没有 \{name}"
      error => "\{error}"
    }
  }
  assert_eq(outcome("fail"), "抛错")
  assert_eq(outcome("不存在"), "没有 不存在")
  assert_eq(outcome("echo"), "没有出错")
  pool.close()
}

///|
test "真实工作端：进度按顺序到，都在结果之前" {
  let app = @ui.App::new()
  let pool = @worker.Pool::new(app)
  let log : Array[String] = []
  pool.call("steps", Bytes::make(50, 0), (_, _) => log.push("done"), on_progress=(
    step,
    _,
  ) => log.push(@utf8.decode_lossy(step)))
  |> ignore
  pump_until(app, () => log.last() == Some("done"))
  assert_eq(log, [..Array::makei(50, i => "\{i}"), "done"])
  pool.close()
}

///|
test "真实工作端：取消执行中的，处理函数得知后返回；排队的不执行" {
  let app = @ui.App::new()
  let pool = @worker.Pool::new(app)
  let mut started = false
  let mut callbacks = 0
  let mut in_process = false
  let spinning = pool.call("spin", b"", (_, _) => callbacks += 1, on_progress=(
    process,
    _,
  ) => {
    started = true
    in_process = process == b"true"
  })
  let queued = pool.call("count", text("排队"), (_, _) => callbacks += 1)
  pump_until(app, () => started)
  queued.cancel()
  spinning.cancel()
  // 处理函数不返回的话，这个请求等不到结果
  let after = call_and_wait(app, pool, "count", text("排队"))
  assert_true(@utf8.decode(after).has_prefix("1/1/"))
  assert_eq(callbacks, 0)
  // 线程和进程用的是同一份测试，确认测到的是想测的那种
  assert_eq(in_process, @env.get_env_var("WORKER_TEST_THREADS") is None)
  pool.close()
}

///|
test "真实工作端：几个同时执行" {
  let app = @ui.App::new()
  let pool = @worker.Pool::new(app, size=3)
  let started : Array[Int32] = []
  let calls = Array::makei(3, i => {
    pool.call("spin", b"", (_, _) => (), on_progress=(_, _) => started.push(i))
  })
  // 三个都要等取消才返回，都开始了说明是同时执行的
  pump_until(app, () => started.length() == 3)
  for call in calls {
    call.cancel()
  }
  assert_eq(call_and_wait(app, pool, "echo", b"ok"), b"ok")
  pool.close()
}

///|
test "真实工作端：10 MiB 来回，内容不变；空的也行" {
  let app = @ui.App::new()
  let pool = @worker.Pool::new(app)
  let size = 10 * 1024 * 1024
  let input = Bytes::makei(size, i => (i * 31 + i / 256).to_byte())
  let output = call_and_wait(app, pool, "reverse", input)
  assert_eq(output.length(), size)
  assert_true(
    (0).until(size, step=4099).all(i => output[size - 1 - i] == input[i]),
  )
  assert_true(call_and_wait(app, pool, "echo", input) == input)
  assert_eq(call_and_wait(app, pool, "echo", b""), b"")
  pool.close()
}

///|
test "真实工作端：崩溃只影响它自己，手里的请求失败，之后启动新的" {
  let app = @ui.App::new()
  let mut crashes = 0
  let pool = @worker.Pool::new(app, on_crash=(_, _) => crashes += 1)
  call_and_wait(app, pool, "count", text("月")) |> ignore
  let crashed = try {
    call_and_wait(app, pool, "crash", b"") |> ignore
    false
  } catch {
    @worker.Crashed(_) => true
    _ => false
  }
  assert_true(crashed)
  assert_eq(crashes, 1)
  let after = call_and_wait(app, pool, "count", text("月"))
  assert_true(@utf8.decode(after).has_prefix("1/1/"))
  pool.close()
}

///|
test "真实工作端：关闭正在执行的，请求以 Closed 结束，消息流不残留" {
  let app = @ui.App::new()
  let pool = @worker.Pool::new(app)
  let mut started = false
  let mut result : Result[Bytes, @worker.WorkerError]? = None
  pool.call("spin", b"", (r, _) => result = Some(r), on_progress=(_, _) => {
    started = true
  })
  |> ignore
  pump_until(app, () => started)
  pool.close()
  pump_until(app, () => result is Some(_))
  assert_eq(result, Some(Err(Closed)))
  pump_until(app, () => app.pending_work().streams == 0)
}

///|
#cfg(platform="windows")
let windows : Bool = true

///|
#cfg(not(platform="windows"))
let windows : Bool = false

///|
test "真实工作端：应用退出时还在执行，退出不受影响，工作进程跟着结束" {
  // 查进程用的是 POSIX 的命令
  guard !windows else { return }
  let child = @process.spawn(@env.args()[0], [EXIT_FLAG])
  let lines = []
  let mut code = -1
  while code < 0 {
    match child.stdout().wait_recv() {
      Message(line) => lines.push(@utf8.decode_lossy(line))
      Finished(status) => code = status
    }
  }
  assert_eq(code, 0)
  let pid = @string.parse_int(lines.last().unwrap_or(""))
  let alive = () => {
    let probe = @process.spawn("/bin/sh", ["-c", "kill -0 \{pid} 2>/dev/null"])
    probe.stdout().wait_recv() == Finished(0)
  }
  let app = @ui.App::new()
  let deadline = app.now() + 5000.0
  while alive() {
    guard app.now() < deadline else { fail("工作进程 \{pid} 没有结束") }
  }
}
