///|
/// 后台任务。浏览器里没有可共享内存的工作线程，任务在主线程上协作式执行：
///
/// - `Job::new` 的任务带一段同步工作，在 `Executor::try_next` 取到它时才执行；
/// - `Job::deferred` 的任务由宿主在异步操作（例如浏览器的图片解码）结束时调用
///   `Job::finish` 完成，没有完成之前不会被取回。
///
/// 任务只能提交一次：提交给 `Executor` 或 `run_now` 之后不能再提交。
struct Job {
  id : Int32
  mut run : (() -> Unit)?
  mut ready : Bool
  mut canceled : Bool
}

///|
let next_job_id : Ref[Int32] = Ref(0)

///|
/// 创建一个同步任务：`run` 在取回任务时执行一次。
pub fn Job::new(run : () -> Unit) -> Job {
  next_job_id.val += 1
  { id: next_job_id.val, run: Some(run), ready: false, canceled: false, }
}

///|
/// 创建一个等待宿主完成的任务，见 `Job::finish`。
pub fn Job::deferred() -> Job {
  next_job_id.val += 1
  { id: next_job_id.val, run: None, ready: false, canceled: false, }
}

///|
/// 任务编号，全进程唯一，供创建任务的包保存结果。
pub fn Job::id(self : Job) -> Int32 {
  self.id
}

///|
/// 标记 `Job::deferred` 创建的任务已经完成，`Executor` 之后才会交回它。
pub fn Job::finish(self : Job) -> Unit {
  self.ready = true
}

///|
/// 任务已经取消，结果不会有人取：等宿主完成的任务据此丢弃结果。
pub fn Job::is_canceled(self : Job) -> Bool {
  self.canceled
}

///|
/// 在当前线程上立即执行任务，同步路径和测试用。
pub fn Job::run_now(self : Job) -> Unit {
  if self.run is Some(run) {
    self.run = None
    run()
  }
  self.ready = true
}

///|
fn Job::is_ready(self : Job) -> Bool {
  self.ready || self.run is Some(_)
}

///|
/// 后台任务的编号，在同一个 `Executor` 里唯一。
#derive(Eq, Hash, Debug)
pub struct TaskId(Int64)

///|
/// 后台执行器：在提交任务的线程上取回完成的任务。浏览器里没有工作线程，
/// 同步任务在 `try_next` / `wait_next` 里按提交顺序执行；等宿主完成的任务
/// （`Job::deferred`）在 `Job::finish` 之后按提交顺序交回。
///
/// `Executor::deterministic` 创建的执行器按 `seed` 决定的伪随机顺序在已就绪的
/// 任务里挑选，与原生后端的同名执行器行为一致，用来暴露依赖完成顺序的竞态。
struct Executor {
  jobs : Array[(Int64, Job)]
  mut next_id : Int64
  /// 为 `None` 时按提交顺序，否则是 splitmix64 的状态
  mut state : UInt64?
}

///|
pub fn Executor::new() -> Executor {
  { jobs: [], next_id: 0L, state: None, }
}

///|
/// 确定性执行器，见 `Executor` 的说明。
pub fn Executor::deterministic(seed : UInt64) -> Executor {
  { jobs: [], next_id: 0L, state: Some(seed), }
}

///|
fn Executor::next_random(self : Executor, state : UInt64) -> UInt64 {
  let state = state + 0x9E3779B97F4A7C15UL
  self.state = Some(state)
  let mut z = state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
/// 提交任务，返回它的编号。之后 `job` 不能再提交或执行；任务完成后由
/// `try_next` / `wait_next` 交回。
pub fn Executor::spawn(self : Executor, job : Job) -> TaskId {
  self.next_id += 1L
  self.jobs.push((self.next_id, job))
  TaskId(self.next_id)
}

///|
/// 取消任务：还没取回的不再执行，也不会交回。对已经取走的任务没有效果。
pub fn Executor::cancel(self : Executor, task : TaskId) -> Unit {
  self.jobs.retain(entry => {
    if entry.0 == task.0 {
      entry.1.canceled = true
      false
    } else {
      true
    }
  })
}

///|
/// 取一个已完成的任务，没有时返回 `None`，不等待。
pub fn Executor::try_next(self : Executor) -> (TaskId, Job)? {
  let ready = []
  for i, entry in self.jobs {
    if entry.1.is_ready() {
      ready.push(i)
    }
  }
  guard !ready.is_empty() else { return None }
  let pick = match self.state {
    None => ready[0]
    Some(state) =>
      ready[(self.next_random(state) % ready.length().to_uint64()).to_int()]
  }
  let (id, job) = self.jobs.remove(pick)
  job.run_now()
  Some((TaskId(id), job))
}

///|
/// 取一个已完成的任务。没有未完成的任务时返回 `None`。浏览器的主线程不能
/// 阻塞，仍在等待宿主完成的任务（`Job::deferred`）没法等，直接中止。
pub fn Executor::wait_next(self : Executor) -> (TaskId, Job)? {
  if self.jobs.is_empty() {
    return None
  }
  match self.try_next() {
    Some(done) => Some(done)
    None =>
      abort(
        "浏览器里不能阻塞等待宿主异步完成的后台任务，请改用 poll_background",
      )
  }
}

///|
/// 排队中和执行中、没有取消的任务数（不含已完成、还没取走的）。
pub fn Executor::outstanding(self : Executor) -> Int32 {
  self.jobs.length()
}
