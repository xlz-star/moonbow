// 用 `async fn` 写异步流程：任务的启动、恢复、取消和等待。用法见 docs/async.md，
// 任务里能等的操作见 `task_wait.mbt`。
//
// 挂起和恢复直接用语言的原语，由 `App::poll_background` 驱动，不用
// `moonbitlang/core/async`：它的协程部分是内部包，公开的部分自带事件循环和线程池，
// 而且不支持 wasm-gc。
//
// - 启动和恢复都先进 `Tasks::ready` 排队，在主循环的下一轮执行，不在调用方的
//   更新里嵌套执行，也不会一层层递归。
// - 取消的清理走效果队列，在当前最外层更新结束时执行，之后没有下一轮（窗口关闭、
//   应用退出）也能执行到。

///|
/// 挂起当前的 async 函数，把恢复它的函数交给 `f`。不能在 `f` 里直接恢复：循环里
/// 每次都会多占一层栈。
async fn[T] async_suspend(f : ((T) -> Unit) -> Unit) -> T noraise + nocancel = "%async.suspend"

///|
/// 开始执行 `f`，执行到第一次挂起时返回。
fn async_run(f : async () -> Unit noraise + nocancel) = "%async.run"

///|
/// 发出语言自带的取消信号：像错误一样往外传，执行 `defer` 和 `errdefer`，但
/// `catch` 接不住。
async fn[T] async_cancel() -> T noraise = "%async.raise_cancellation_signal"

///|
/// 执行 `f`，它被取消信号结束时返回 `handler` 的结果。
async fn[T] async_capture(
  f : async () -> T,
  handler~ : async () -> T nocancel,
) -> T nocancel = "%async.capture_cancellation"

///|
/// 等待任务或子任务时的失败。
#derive(Eq, Debug)
pub(all) suberror TaskError {
  /// 等待的任务被取消了
  Canceled
  /// `App::with_timeout` 到了时限
  Timeout
  /// 任务等待自己，或者几个任务互相等待，永远等不到
  Deadlock
}

///|
pub impl Show for TaskError with fn output(self, logger) {
  logger.write_string(
    match self {
      Canceled => "等待的任务已经取消"
      Timeout => "等待超时"
      Deadlock => "任务在等待自己，或者几个任务互相等待"
    },
  )
}

///|
/// 任务的状态。
#derive(Eq, Debug)
pub(all) enum TaskStatus {
  /// 还没结束（可能还没开始）
  Pending
  /// 正常结束，有结果
  Done
  /// 因为没接住的错误结束
  Failed
  /// 已经取消。`Task::cancel` 之后立即是它，清理代码可能还没执行完
  Canceled
}

///|
/// 任务句柄，由 `App::spawn` 和 `Context::spawn` 返回。丢掉句柄不影响任务执行。
pub struct Task[R] {
  priv cell : TaskCell
  /// 正常结束时的结果
  priv value : Ref[R?]
}

///|
/// 任务里和结果类型无关的部分。
priv struct TaskCell {
  app : App
  id : Int32
  /// 在哪里启动的，报告错误时用
  loc : SourceLoc
  /// `App::wait_all` 等启动的子任务，由启动它的任务负责
  child : Bool
  /// 给了窗口时，窗口关闭后取消
  window : Window?
  /// 所属的实体还没释放，见 `Context::spawn`；任务结束时换掉，不再引用实体
  mut alive : () -> Bool
  /// 对所属实体释放的观察，任务结束时撤销
  mut release : Subscription?
  mut step : TaskStep
  /// 在 `Tasks::ready` 里
  mut queued : Bool
  mut canceled : Bool
  /// 中止正在等的操作；操作已经完成时为 `None`
  mut abort : (() -> Unit)?
  mut failure : Error?
  /// `failure` 已经交给等待它的任务
  mut observed : Bool
  /// 正在等它结束的任务：（等待者的编号，结束时调用）。撤掉时整个换掉：`Array` 删除
  /// 元素后仍留着对它的引用，会和回调引用的任务形成环，永远不释放
  mut listeners : Array[(Int32, (TaskCell) -> Unit)]
  /// 正在等哪些任务，用来发现互相等待
  mut waiting_on : Array[TaskCell]
}

///|
priv enum TaskStep {
  /// 还没开始，调用后执行任务体
  Created(() -> Unit)
  Running
  /// 调用后从挂起处继续；参数为 `false` 时在挂起处发出取消信号
  Suspended((Bool) -> Unit)
  Finished
}

///|
/// 一个应用的全部任务。
priv struct Tasks {
  /// 可以开始或继续执行的任务，按就绪的顺序
  ready : @deque.Deque[TaskCell]
  /// 还没结束的任务，按启动的顺序
  live : Map[Int32, TaskCell]
  /// 出错结束、错误还没有着落的任务
  failed : Array[TaskCell]
  mut on_error : (Error, SourceLoc) -> Unit
  /// 正在 `App::poll_background` 里，不必再唤醒宿主
  mut polling : Bool
  /// 应用已经退出，不再启动任务
  mut stopped : Bool
}

///|
/// 主循环的一轮里，恢复任务最多占用的时间（毫秒）。用完后剩下的留到下一轮，中间
/// 能处理输入、画一帧。
const TASK_BUDGET : Double = 4.0

///|
/// 主循环的一轮最多恢复几次。测试的假时钟不会自己前进，任务互相唤醒停不下来时靠
/// 它结束这一轮。
const MAX_RESUMES : Int32 = 10000

///|
fn Tasks::new() -> Tasks {
  {
    ready: Deque([]),
    live: Map([]),
    failed: [],
    on_error: (err, loc) => {
      println("Moonbow: 任务出错（在 \{loc} 启动）：\{err}")
    },
    polling: false,
    stopped: false,
  }
}

///|
/// 正在执行的任务。所有应用共用：同一时刻只有一个任务在执行。
let current_task : Ref[TaskCell?] = Ref(None)

///|
/// 正在执行的任务，每个能挂起的操作开头都要调用；它已经取消时在这里结束。
async fn waiting_task() -> TaskCell noraise {
  guard current_task.val is Some(task) else {
    abort("只能在 App::spawn 或 Context::spawn 启动的任务里等待")
  }
  if task.canceled {
    async_cancel()
  }
  task
}

///|
/// 启动任务：执行 `body` 这个 async 函数，返回句柄。
///
/// `body` 不会在 `spawn` 里执行，而是排队到主循环的下一轮（下一次
/// `App::poll_background`，在画下一帧之前）开始，所以在实体的更新里也能启动。之后
/// 每次恢复都在主线程的一次 `App::update` 里，改状态、`notify` 和普通回调一样。
///
/// 给了 `window` 时，窗口关闭后任务自动取消。应用退出（`App::request_quit` 通过，
/// 或者最后一个窗口关闭）时取消全部任务，之后启动的任务直接是取消状态。
#callsite(autofill(loc))
pub fn[R] App::spawn(
  self : App,
  body : async (App) -> R,
  window? : Window,
  loc~ : SourceLoc,
) -> Task[R] {
  let task = self.new_task(() => body(self), window?, loc~)
  task.cell.start()
  task
}

///|
/// 同 `App::spawn`，任务跟着本实体：实体释放后自动取消。`body` 的第一个参数是本实体
/// 的弱句柄，用 `WeakEntity::update` 修改状态。
#callsite(autofill(loc))
pub fn[T, R] Context::spawn(
  self : Context[T],
  body : async (WeakEntity[T], App) -> R,
  window? : Window,
  loc~ : SourceLoc,
) -> Task[R] {
  let app = self.app
  let this = self.weak_entity()
  let task = app.new_task(
    () => body(this, app),
    window?,
    alive=() => !this.slot.released,
    loc~,
  )
  let cell = task.cell
  if !this.slot.released {
    cell.release = Some(
      app.observe_release(self.entity, (_, _) => cell.cancel()),
    )
  }
  cell.start()
  task
}

///|
/// 在实体的更新中调用 `f`；实体已经释放时什么也不做。需要返回值时先用 `upgrade`
/// 取回实体。
pub fn[T] WeakEntity::update(
  self : WeakEntity[T],
  app : App,
  f : (T, Context[T]) -> Unit,
) -> Unit {
  if self.upgrade() is Some(entity) {
    entity.update(app, f)
  }
}

///|
fn[R] App::new_task(
  self : App,
  body : async () -> R,
  child~ : Bool = false,
  window? : Window,
  alive~ : () -> Bool = () => true,
  loc~ : SourceLoc,
) -> Task[R] {
  let value : Ref[R?] = Ref(None)
  let cell = {
    app: self,
    id: self.next_id(),
    loc,
    child,
    window,
    alive,
    release: None,
    step: Finished,
    queued: false,
    canceled: false,
    abort: None,
    failure: None,
    observed: false,
    listeners: [],
    waiting_on: [],
  }
  cell.step = Created(() => {
    async_run(() => {
      let failure : Error? = try
        async_capture(() => value.val = Some(body()), handler=() => ())
      catch {
        err => Some(err)
      } noraise {
        _ => None
      }
      cell.finish(failure)
    })
  })
  { cell, value, }
}

///|
/// 登记并排队，等主循环的下一轮开始。
fn TaskCell::start(self : TaskCell) -> Unit {
  let tasks = self.app.tasks
  tasks.live.set(self.id, self)
  if tasks.stopped || !self.is_alive() {
    self.cancel()
  } else {
    self.enqueue()
  }
}

///|
/// 所属的实体和窗口都还在。
fn TaskCell::is_alive(self : TaskCell) -> Bool {
  (self.alive)() && !(self.window is Some(window) && window.disposed)
}

///|
fn TaskCell::enqueue(self : TaskCell) -> Unit {
  guard !self.queued else { return }
  self.queued = true
  self.app.tasks.ready.push_back(self)
  self.app.wake_host()
}

///|
/// 让宿主再跑一轮主循环。多数宿主处理完事件都会再跑一轮；网页只在窗口需要重绘时
/// 才跑，这里请求一帧（窗口没变时不会重画）。
fn App::wake_host(self : App) -> Unit {
  guard !self.tasks.polling else { return }
  for window in self.windows {
    if window.on_invalidate is Some(f) {
      f()
      return
    }
  }
}

///|
/// 正在等的操作完成了，排队继续执行。任务不在等待时什么也不做。
fn TaskCell::wake(self : TaskCell) -> Unit {
  if self.step is Suspended(_) {
    self.abort = None
    self.enqueue()
  }
}

///|
/// 开始或继续执行，直到下一次挂起或结束。
fn TaskCell::advance(self : TaskCell) -> Unit {
  let step = self.step
  guard step is (Created(_) | Suspended(_)) else { return }
  // 释放的回调要等最外层更新结束才来，可能晚于这次恢复
  if !self.canceled && !self.is_alive() {
    self.cancel()
    return
  }
  self.app.update(() => {
    let last = current_task.val
    current_task.val = Some(self)
    self.step = Running
    match step {
      Created(run) => run()
      Suspended(proceed) => proceed(!self.canceled)
      Running | Finished => ()
    }
    current_task.val = last
  })
}

///|
/// 挂起到 `wake`。等待期间任务被取消时调用 `abort`，然后在这里结束。
async fn TaskCell::suspend(
  self : TaskCell,
  abort : () -> Unit,
  on~ : Array[TaskCell] = [],
) -> Unit noraise {
  self.abort = Some(abort)
  self.waiting_on = on
  let alive = async_suspend(proceed => self.step = Suspended(proceed))
  self.waiting_on = []
  if !alive {
    async_cancel()
  }
}

///|
fn TaskCell::cancel(self : TaskCell) -> Unit {
  guard !self.canceled && !(self.step is Finished) else { return }
  self.canceled = true
  match self.step {
    Created(_) => self.finish(None)
    Suspended(_) => {
      if self.abort is Some(abort) {
        self.abort = None
        abort()
      }
      self.app.push_effect(Callback(() => self.advance()))
    }
    // 正在执行：到下一个等待点结束
    Running | Finished => ()
  }
}

///|
fn TaskCell::finish(self : TaskCell, failure : Error?) -> Unit {
  let tasks = self.app.tasks
  self.step = Finished
  self.alive = () => true
  tasks.live.remove(self.id)
  if self.release is Some(release) {
    self.release = None
    release.unsubscribe()
  }
  if failure is Some(_) {
    self.failure = failure
    tasks.failed.push(self)
    self.app.wake_host()
  }
  // 等待者恢复之后才撤掉自己的登记，见 `App::report_failures`
  for listener in self.listeners {
    (listener.1)(self)
  }
}

///|
/// 正在（直接或间接）等待 `other`，或者就是它。
fn TaskCell::depends_on(self : TaskCell, other : TaskCell) -> Bool {
  // 没有任务在等 `other`，从别的任务出发就到不了它
  if other.listeners.is_empty() {
    return physical_equal(self, other)
  }
  let seen = @hashset.HashSet([])
  let pending = [self]
  while pending.pop() is Some(task) {
    if physical_equal(task, other) {
      return true
    }
    if seen.insert_and_check(task.id) {
      pending.append(task.waiting_on)
    }
  }
  false
}

///|
/// 取消任务，它正在等的定时器、后台任务、请求立即中止。任务在当前的等待处结束，
/// 执行已经登记的 `defer` 和 `errdefer`，时机是当前最外层更新结束时（不在更新里
/// 调用就是立即）。还没开始的任务不再开始。
///
/// 已经结束或取消过的不受影响。任务取消自己时，执行到下一个等待处结束。
pub fn[R] Task::cancel(self : Task[R]) -> Unit {
  self.cell.cancel()
}

///|
pub fn[R] Task::status(self : Task[R]) -> TaskStatus {
  let cell = self.cell
  if cell.canceled {
    Canceled
  } else if !(cell.step is Finished) {
    Pending
  } else if cell.failure is Some(_) {
    Failed
  } else {
    Done
  }
}

///|
/// 还没结束，也没有取消。
pub fn[R] Task::is_pending(self : Task[R]) -> Bool {
  self.status() is Pending
}

///|
/// 在另一个任务里等它结束，返回它的结果。它出错时抛出同一个错误，被取消时抛出
/// `TaskError::Canceled`，等待会造成死锁时抛出 `TaskError::Deadlock`。已经结束的
/// 立即返回，可以等待多次。
///
/// 等待方被取消只是不再等，不会取消它。
pub async fn[R] Task::wait(self : Task[R]) -> R {
  let me = waiting_task()
  let cell = self.cell
  if !(cell.step is Finished) {
    if cell.depends_on(me) {
      raise TaskError::Deadlock
    }
    cell.listeners.push((me.id, _ => me.wake()))
    defer {
      cell.listeners = cell.listeners.filter(entry => entry.0 != me.id)
    }
    me.suspend(() => (), on=[cell])
  }
  self.take()
}

///|
/// 取已经结束的任务的结果。
fn[R] Task::take(self : Task[R]) -> R raise {
  let cell = self.cell
  if cell.canceled {
    raise TaskError::Canceled
  }
  if cell.failure is Some(err) {
    cell.observed = true
    raise err
  }
  self.value.val.unwrap()
}

///|
/// 恢复已经就绪的任务，直到没有就绪的、用完这一轮的时间或次数，再报告没人接的
/// 错误。返回恢复和报告了几次。
fn App::run_tasks(self : App) -> Int32 {
  let ready = self.tasks.ready
  let mut done = 0
  if !ready.is_empty() {
    let deadline = self.now() + TASK_BUDGET
    while ready.pop_front() is Some(task) {
      task.queued = false
      task.advance()
      done += 1
      if done >= MAX_RESUMES || self.now() >= deadline {
        break
      }
    }
  }
  done + self.report_failures()
}

///|
/// 把没有任务接的错误交给处理函数。还有任务在等的先留着：等它恢复后取走，或者它
/// 自己也取消了，下一次再看。
fn App::report_failures(self : App) -> Int32 {
  let tasks = self.tasks
  guard !tasks.failed.is_empty() else { return 0 }
  let failed = tasks.failed.copy()
  tasks.failed.clear()
  let mut reported = 0
  for task in failed {
    if task.observed {
      continue
    }
    if !task.listeners.is_empty() {
      tasks.failed.push(task)
      continue
    }
    guard task.failure is Some(err) else { continue }
    reported += 1
    self.update(() => (tasks.on_error)(err, task.loc))
  }
  reported
}

///|
/// 有任务或错误等着下一轮处理。
fn App::has_task_work(self : App) -> Bool {
  !self.tasks.ready.is_empty() || !self.tasks.failed.is_empty()
}

///|
/// 设置任务出错又没有别的任务在等它时的处理函数，参数是错误和启动任务的位置，在
/// 主线程的一次更新中调用，每个错误只报一次。默认打印出来，不中止进程。取消不算
/// 错误。
pub fn App::set_task_error_handler(
  self : App,
  handler : (Error, SourceLoc) -> Unit,
) -> Unit {
  self.tasks.on_error = handler
}

///|
/// 还没结束的任务各自在哪里启动，测试结束时据此检查有没有遗留。不含
/// `App::wait_all` 等启动的子任务。
pub fn App::pending_tasks(self : App) -> Array[SourceLoc] {
  let pending = []
  for _, task in self.tasks.live {
    if !task.child {
      pending.push(task.loc)
    }
  }
  pending
}

///|
/// 取消跟着 `window` 的任务，窗口释放时调用。
fn App::cancel_window_tasks(self : App, window : Window) -> Unit {
  // 取消会改动 `live`，先收集
  let tasks = self.tasks.live
    .values()
    .filter(task => task.window is Some(w) && physical_equal(w, window))
    .collect()
  for task in tasks {
    task.cancel()
  }
}

///|
/// 应用退出：取消全部任务，之后不再启动。
fn App::stop_tasks(self : App) -> Unit {
  self.tasks.stopped = true
  for task in self.tasks.live.values().collect() {
    task.cancel()
  }
  // 之后可能没有下一轮，清理代码出的错在这里报告
  self.after_update(() => self.report_failures() |> ignore)
}
