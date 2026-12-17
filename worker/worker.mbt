///|
/// 使用独立运行时执行 MoonBit 任务，只支持桌面端。输入输出按 UTF-8 行传递，回调在 UI 线程执行。
/// 单次任务写入首条请求后关闭输入；交互式任务可继续 send。
struct Worker {
  child : @process.Child
  mut running : Bool
}

///|
pub fn Worker::cancel(self : Worker) -> Unit {
  if self.running {
    self.running = false
    self.child.kill()
  }
}

///|
pub fn Worker::send(
  self : Worker,
  line : String,
) -> Unit raise @process.ProcessError {
  self.child.write_line(line)
}

///|
pub fn Worker::finish_input(self : Worker) -> Unit {
  self.child.close_stdin()
}

///|
/// 启动工作进程。`program` 默认是当前程序，入口需要先识别 `args` 并执行任务。
pub fn spawn(
  app : @ui.App,
  args : Array[String],
  request : String,
  on_message : (Worker, Bytes, @ui.App) -> Unit,
  on_finished~ : (Int32, @ui.App) -> Unit,
  interactive~ : Bool = false,
  program~ : String = @env.args()[0],
  on_stderr~ : (Bytes, @ui.App) -> Unit = (line, _) => {
    eprintln(@utf8.decode_lossy(line))
  },
) -> Worker raise @process.ProcessError {
  let child = @process.spawn(program, args)
  errdefer child.kill()
  child.write_line(request)
  if !interactive {
    child.close_stdin()
  }
  let worker = Worker::{ child, running: true, }
  app.listen(child.stderr(), (line, app) => {
    if worker.running {
      on_stderr(line, app)
    }
  })
  app.listen(
    child.stdout(),
    (line, app) => if worker.running { on_message(worker, line, app) },
    on_finished=(code, app) => {
      if worker.running {
        worker.running = false
        on_finished(code, app)
      }
    },
  )
  worker
}
