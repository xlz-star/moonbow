///|
/// 后台任务的句柄，用来取消任务。
pub struct BackgroundTask {
  priv app : App
  priv id : @background.TaskId
}

///|
/// 取消任务：任务被丢弃，回调不会调用。已经交付的任务不受影响。
pub fn BackgroundTask::cancel(self : BackgroundTask) -> Unit {
  if self.app.background_callbacks.contains(self.id) &&
    self.app.background is Some(executor) {
    self.app.background_callbacks.remove(self.id)
    executor.cancel(self.id)
  }
}

///|
/// 还没交付：排队中、执行中，或已完成但回调还没调用。
pub fn BackgroundTask::is_pending(self : BackgroundTask) -> Bool {
  self.app.background_callbacks.contains(self.id)
}

///|
/// 把 `job` 交给后台线程执行，完成后在主线程的一次更新中调用
/// `on_done(job, app)`，用创建任务的包提供的函数取结果（例如 `@image.take`）。
///
/// 任务由 C 代码创建，工作线程上不执行 MoonBit 代码，见 `@background.Job`。
/// 窗口程序里由平台层在事件循环空闲前交付；离屏渲染和测试里用
/// `wait_background` 等待。
pub fn App::spawn_background(
  self : App,
  job : @background.Job,
  on_done : (@background.Job, App) -> Unit,
) -> BackgroundTask {
  let executor = match self.background {
    Some(executor) => executor
    None => {
      let executor = @background.Executor::new()
      self.background = Some(executor)
      executor
    }
  }
  let id = executor.spawn(job)
  self.background_callbacks.set(id, on_done)
  { app: self, id, }
}

///|
/// 同 `App::spawn_background`，回调在本实体的更新中调用；实体已经释放时
/// 丢弃结果。
pub fn[T] Context::spawn_background(
  self : Context[T],
  job : @background.Job,
  on_done : (T, @background.Job, Context[T]) -> Unit,
) -> BackgroundTask {
  let this = self.weak_entity()
  self.app.spawn_background(job, (job, app) => {
    if this.upgrade() is Some(this) {
      this.update(app, (state, cx) => on_done(state, job, cx))
    }
  })
}

///|
fn App::deliver_background(
  self : App,
  id : @background.TaskId,
  job : @background.Job,
) -> Bool {
  guard self.background_callbacks.get(id) is Some(on_done) else { return false }
  self.background_callbacks.remove(id)
  self.update(() => on_done(job, self))
  true
}

///|
/// 把已经完成的后台任务交给回调，把消息流里已有的消息交给 `listen` 登记的
/// 回调，调用到点的定时器，执行可以继续的任务（`App::spawn`），返回交付了几项。
/// 不等待；平台层在事件循环空闲前调用。
pub fn App::poll_background(self : App) -> Int32 {
  let polling = self.tasks.polling
  self.tasks.polling = true
  defer {
    self.tasks.polling = polling
  }
  let mut delivered = 0
  if self.background is Some(executor) {
    while executor.try_next() is Some((id, job)) {
      if self.deliver_background(id, job) {
        delivered += 1
      }
    }
  }
  delivered += self.poll_streams()
  delivered += self.fire_timers()
  delivered + self.run_tasks()
}

///|
/// 等所有后台任务完成并交付，回调和 `App::spawn` 的任务里新提交的也会等（不等消息流
/// 和定时器）。会阻塞调用线程：离屏渲染和测试用，窗口程序里用 `poll_background`。
pub fn App::wait_background(self : App) -> Unit {
  while self.run_tasks() > 0 {

  }
  while self.background is Some(executor) &&
        executor.wait_next() is Some((id, job)) {
    self.deliver_background(id, job) |> ignore
    while self.run_tasks() > 0 {

    }
  }
}

///|
/// 改用确定性的后台执行器（见 `@background.Executor::deterministic`）：之后提交的
/// 后台任务不在工作线程上执行，而是在 `poll_background` / `wait_background`
/// 时于当前线程按 `seed` 决定的顺序执行并交付。界面测试用它让后台任务的完成
/// 顺序可以重现。必须在提交任何后台任务之前调用。
pub fn App::set_deterministic_background(self : App, seed : UInt64) -> Unit {
  guard self.background_callbacks.is_empty() else {
    abort(
      "set_deterministic_background 必须在提交后台任务之前调用",
    )
  }
  self.background = Some(@background.Executor::deterministic(seed))
}

///|
/// 还没完成的异步工作，测试结束时据此检查有没有遗留。
#derive(Eq, Debug)
pub(all) struct PendingWork {
  /// 还没交付的后台任务
  background : Int32
  /// 还没调用的定时器
  timers : Int32
  /// 还在收听的消息流
  streams : Int32
}

///|
pub fn App::pending_work(self : App) -> PendingWork {
  {
    background: self.background_callbacks.length(),
    timers: self.timers.length(),
    streams: self.streams.length(),
  }
}

///|
/// `App::listen` 登记的一个消息流。
priv struct StreamListener {
  stream : @background.Stream
  on_message : (Bytes, App) -> Unit
  on_finished : (Int32, App) -> Unit
}

///|
/// 收听消息流：每条消息在主线程的一次更新中交给 `on_message`，流结束时调用
/// `on_finished`（参数是结束码），之后不再收听。窗口程序里由平台层在事件循环
/// 空闲前交付（`poll_background`）；`wait_background` 不等消息流。
pub fn App::listen(
  self : App,
  stream : @background.Stream,
  on_message : (Bytes, App) -> Unit,
  on_finished~ : (Int32, App) -> Unit = (_, _) => (),
) -> Unit {
  self.streams.push({ stream, on_message, on_finished, })
}

///|
/// 同 `App::listen`，回调在本实体的更新中调用；实体已经释放时丢弃消息。
pub fn[T] Context::listen(
  self : Context[T],
  stream : @background.Stream,
  on_message : (T, Bytes, Context[T]) -> Unit,
  on_finished~ : (T, Int32, Context[T]) -> Unit = (_, _, _) => (),
) -> Unit {
  let this = self.weak_entity()
  self.app.listen(
    stream,
    (bytes, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => on_message(state, bytes, cx))
      }
    },
    on_finished=(code, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => on_finished(state, code, cx))
      }
    },
  )
}

///|
/// 交付消息流里已有的消息，结束的流不再收听。返回交付了几项。
fn App::poll_streams(self : App) -> Int32 {
  guard !self.streams.is_empty() else { return 0 }
  let mut delivered = 0
  let finished = []
  // 回调里可能登记新的流，按这一刻的列表交付
  for listener in self.streams.copy() {
    while listener.stream.try_recv() is Some(event) {
      delivered += 1
      match event {
        Message(bytes) => self.update(() => (listener.on_message)(bytes, self))
        Finished(code) => {
          finished.push(listener)
          self.update(() => (listener.on_finished)(code, self))
          break
        }
      }
    }
  }
  if !finished.is_empty() {
    // 换成新数组：从数组里删掉的元素仍被它的缓冲区引用，回调和它捕获的对象放不掉
    self.streams = self.streams.filter(listener => {
      !finished.iter().any(done => physical_equal(done, listener))
    })
  }
  delivered
}
