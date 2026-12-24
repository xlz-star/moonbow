// 任务里能等的操作：定时、后台任务、回调式接口，以及超时、全部等待、取最先完成的。
// 只能在 `App::spawn`、`Context::spawn` 启动的任务里调用，别处调用直接中止。

///|
/// 把回调式接口包成能等的。`start` 立即调用：发起操作，返回取消它的函数；操作完成时
/// 把结果交给参数 `done`，这里就返回它。
///
/// `done` 只有第一次有效，可以在 `start` 里直接调用，也可以在任务取消之后才调用
/// （忽略）。取消函数只在结果还没到、任务被取消时调用一次，这时可能在别的实体的更新里，
/// 不要在里面更新实体。
///
/// 会失败的接口让结果是 `Result`，再用 `unwrap_or_error` 转成错误。
pub async fn[R] App::wait_callback(
  _self : App,
  start : ((R) -> Unit) -> () -> Unit,
) -> R noraise {
  let me = waiting_task()
  let result : Ref[R?] = Ref(None)
  let cancel = start(value => {
    if result.val is None {
      result.val = Some(value)
      me.wake()
    }
  })
  if result.val is None {
    me.suspend(cancel)
  }
  result.val.unwrap()
}

///|
/// 等 `ms` 毫秒，按 `App::now` 的时钟。为 0 时让出一轮主循环：中间能处理输入、画一帧。
pub async fn App::sleep(self : App, ms : Double) -> Unit noraise {
  self.wait_callback(done => {
    let timer = self.after(ms, _ => done(()))
    () => timer.cancel()
  })
}

///|
/// 把 `job` 交给后台线程执行，等它完成后返回它，用创建任务的包提供的函数取结果
/// （例如 `@image.take`）。见 `App::spawn_background`。
pub async fn App::run_background(
  self : App,
  job : @background.Job,
) -> @background.Job noraise {
  self.wait_callback(done => {
    let task = self.spawn_background(job, (job, _) => done(job))
    () => task.cancel()
  })
}

///|
/// 等一组子任务结束。`first` 为真时有一个结束就停，否则有一个出错才停；停下时取消
/// 其余的，等它们清理完再返回。返回让它停下的那个，没有就是全部结束了。等待方被取消时
/// 子任务一起取消。
async fn TaskCell::join(
  self : TaskCell,
  children : Array[TaskCell],
  first~ : Bool,
) -> TaskCell? noraise {
  let mut running = children.length()
  let mut decisive : TaskCell? = None
  let on_finish = (child : TaskCell) => {
    running -= 1
    if decisive is None && (first || child.failure is Some(_)) {
      decisive = Some(child)
      self.wake()
    } else if running == 0 {
      self.wake()
    }
  }
  for child in children {
    child.listeners.push((self.id, on_finish))
    child.start()
  }
  defer (for child in children {
    child.listeners = []
  })
  let cancel = () => {
    for child in children {
      child.cancel()
    }
  }
  if running > 0 {
    self.suspend(cancel, on=children)
  }
  if decisive is Some(_) {
    cancel()
    if running > 0 {
      self.suspend(() => (), on=children)
    }
  }
  decisive
}

///|
/// 执行 `body`，`ms` 毫秒内没有结束就取消它，等它清理完后抛出 `TaskError::Timeout`。
/// `body` 自己抛出的错误照常抛出。只能打断等待，打断不了一直在计算的代码。
#callsite(autofill(loc))
pub async fn[R] App::with_timeout(
  self : App,
  ms : Double,
  body : async () -> R,
  loc~ : SourceLoc,
) -> R {
  let me = waiting_task()
  let child = self.new_task(body, child=true, loc~)
  let mut expired = false
  let timer = self.after(ms, _ => {
    if child.is_pending() {
      expired = true
      child.cancel()
    }
  })
  defer timer.cancel()
  me.join([child.cell], first=true) |> ignore
  if expired {
    raise TaskError::Timeout
  }
  child.take()
}

///|
/// 同时执行 `bodies`，全部结束后按原来的顺序返回结果。有一个出错就取消其余的，等
/// 它们清理完后抛出那个错误；其余的在这期间也出了错时，交给
/// `App::set_task_error_handler` 设置的函数。
#callsite(autofill(loc))
pub async fn[R] App::wait_all(
  self : App,
  bodies : Array[async () -> R],
  loc~ : SourceLoc,
) -> Array[R] {
  let me = waiting_task()
  let children = bodies.map(body => self.new_task(body, child=true, loc~))
  if me.join(children.map(child => child.cell), first=false) is Some(failed) &&
    failed.failure is Some(err) {
    failed.observed = true
    raise err
  }
  children.map(child => child.take())
}

///|
/// 同时执行 `bodies`，取最先结束的那个：返回它的结果，它出错时抛出它的错误。其余的
/// 取消，等它们清理完再返回。`bodies` 不能为空。
#callsite(autofill(loc))
pub async fn[R] App::wait_any(
  self : App,
  bodies : Array[async () -> R],
  loc~ : SourceLoc,
) -> R {
  guard !bodies.is_empty() else {
    abort("App::wait_any 至少要有一个任务")
  }
  let me = waiting_task()
  let children = bodies.map(body => self.new_task(body, child=true, loc~))
  let winner = me.join(children.map(child => child.cell), first=true)
  for child in children {
    if winner is Some(cell) && physical_equal(cell, child.cell) {
      return child.take()
    }
  }
  // 有一个结束 `join` 才返回
  abort("App::wait_any 没有等到结束的任务")
}
