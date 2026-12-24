///|
/// 手机上只能用线程，桌面上没有线程时用进程。
let mobile : Bool = @host.IOS || @host.ANDROID || @host.OHOS

///|
fn unsupported_reason() -> String? {
  if mobile && !@worker_host.has_threads() {
    Some(
      "main 没有调用 @worker.serve，或者没有用 Moonbow 的构建脚本编译",
    )
  } else {
    None
  }
}

///|
/// 启动一个工作端，它发来的内容交给 `receive`，都在主线程的更新里。
fn connect(
  app : @ui.App,
  receive : (Event, @ui.App) -> Unit,
) -> Link raise WorkerError {
  if simulated_link(app, receive) is Some(link) {
    return link
  }
  if unsupported_reason() is Some(reason) {
    raise Unsupported(reason)
  }
  if @worker_host.has_threads() {
    connect_thread(app, receive)
  } else {
    connect_process(app, receive, @worker_host.program(), [
      @worker_host.PROCESS_FLAG,
    ])
  }
}

///|
const NOT_SERVED = "main 没有先调用 @worker.serve"

///|
fn connect_thread(
  app : @ui.App,
  receive : (Event, @ui.App) -> Unit,
) -> Link raise WorkerError {
  guard @worker_host.Thread::start() is Some((thread, stream)) else {
    raise Unavailable("系统没有更多线程可用")
  }
  let mut open = true
  app.listen(
    stream,
    (message, app) => {
      let data = thread.take()
      if open {
        let (kind, id) = @worker_host.parse_header(message)
        receive(Reply(kind, id, data), app)
      }
    },
    on_finished=(code, app) => {
      if open {
        open = false
        receive(
          Lost(
            if code == 2 {
              Unavailable(NOT_SERVED)
            } else {
              Crashed(
                "处理函数越界、abort 或者解开了空值，详情见日志",
              )
            },
          ),
          app,
        )
      }
    },
  )
  {
    send: (id, name, input) => thread.send(id, name, input),
    cancel: id => {
      thread.cancel(id)
      false
    },
    close: () => {
      open = false
      thread.close()
    },
  }
}

///|
/// 工作进程就是当前程序自己，带上 `PROCESS_FLAG` 启动。请求写进它的标准输入，结果从标准输出按帧
/// 读回；它的标准错误（包括处理函数的 `println`）转到主进程的标准错误。
fn connect_process(
  app : @ui.App,
  receive : (Event, @ui.App) -> Unit,
  program : String,
  args : Array[String],
) -> Link raise WorkerError {
  let child = @process.spawn(program, args, frames=true) catch {
    @process.ProcessError(reason) => raise Unavailable(reason)
  }
  let mut open = true
  let mut ready = false
  // 每条结果两帧：先是种类和编号，再是内容
  let mut header : (@worker_host.ReplyKind, Int32)? = None
  app.listen(child.stderr(), (line, _) => eprintln(@utf8.decode_lossy(line)))
  app.listen(
    child.stdout(),
    (frame, app) => {
      match header {
        None => header = Some(@worker_host.parse_header(frame))
        Some((kind, id)) => {
          header = None
          ready = true
          if open {
            receive(Reply(kind, id, frame), app)
          }
        }
      }
    },
    on_finished=(code, app) => {
      if open {
        open = false
        receive(
          Lost(
            if ready {
              Crashed("工作进程意外退出，退出码 \{code}")
            } else {
              Unavailable(
                "工作进程没有开始服务就退出了，退出码 \{code}；\{NOT_SERVED}？",
              )
            },
          ),
          app,
        )
      }
    },
  )
  // 写失败说明进程已经退出，随后会收到 `Lost`
  let write = (data : Bytes) => child.write(data) catch { _ => () }
  {
    send: (id, name, input) => {
      write(@worker_host.encode_call(id, name, input.length()))
      write(input)
    },
    cancel: id => {
      write(@worker_host.encode_cancel(id))
      false
    },
    close: () => {
      open = false
      child.kill()
    },
  }
}
