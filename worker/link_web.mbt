///|
/// 主线程一次最多花多少毫秒搬运数据，其余的留到下一帧。
const TRANSFER_BUDGET : Double = 4.0

///|
/// 浏览器都有 Web Worker。被页面禁用时，要到启动才知道。
fn unsupported_reason() -> String? {
  None
}

///|
/// 启动一个 Web Worker，它发来的内容交给 `receive`，都在主线程的更新里。
///
/// 字节进出 wasm 要逐个码元搬，10 MiB 要几十毫秒，所以分块搬，超出预算的留到下一帧。
fn connect(
  app : @ui.App,
  receive : (Event, @ui.App) -> Unit,
) -> Link raise WorkerError {
  if simulated_link(app, receive) is Some(link) {
    return link
  }
  guard @worker_host.Remote::open() is Some((remote, stream)) else {
    raise Unsupported(
      "浏览器或者页面的内容安全策略不允许 Web Worker",
    )
  }
  let mut open = true
  let mut ready = false
  let mut scheduled = false
  let schedule = (work : (@ui.App) -> Unit) => {
    if !scheduled {
      scheduled = true
      app.after(0.0, app => {
        scheduled = false
        work(app)
      })
      |> ignore
    }
  }
  fn pump(app : @ui.App) -> Unit {
    let start = app.now()
    while open {
      if remote.has_outgoing() {
        remote.push_chunk()
      } else if remote.has_incoming() {
        if remote.pull_chunk() is Some(item) {
          match item {
            Reply(kind, id, data) => {
              ready = true
              receive(Reply(kind, id, data), app)
            }
            Crashed(reason) | NotServed(reason) => {
              open = false
              remote.close()
              receive(
                Lost(if ready { Crashed(reason) } else { Unavailable(reason) }),
                app,
              )
            }
          }
        }
      } else {
        return
      }
      if app.now() - start > TRANSFER_BUDGET {
        schedule(pump)
        return
      }
    }
  }

  app.listen(stream, (_, app) => if !scheduled { pump(app) })
  {
    send: (id, name, input) => {
      let idle = !remote.has_outgoing()
      remote.send(id, name, input)
      if idle {
        // 小的输入当场发出去，剩下的分到后面几帧
        remote.push_chunk()
      }
      if remote.has_outgoing() {
        schedule(pump)
      }
    },
    cancel: id => remote.cancel(id),
    close: () => {
      open = false
      remote.close()
    },
  }
}
