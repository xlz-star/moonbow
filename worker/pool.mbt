///|
/// 一组工作端。只有一个（默认）时，请求按调用顺序执行，处理函数可以保留状态；有多个时，哪个空着就
/// 交给哪个，彼此的状态不相通。要让几份状态各自排队，建几个 `Pool`。
///
/// 工作端在第一次用到时才启动，`close` 之前一直留着。不再使用时要调用 `close`，例如在
/// `Context::on_release` 里；和应用同寿命的不用管。
struct Pool {
  app : @ui.App
  lanes : Array[Lane]
  /// 所有工作端都忙时排队的请求，只在有多个工作端时用
  waiting : @queue.Queue[Call]
  on_crash : (String, @ui.App) -> Unit
  mut next_id : Int32
  mut closed : Bool
}

///|
/// 一个工作端的位置。工作端崩溃后，下一个请求会在这里重新启动一个。
priv struct Lane {
  mut link : Link?
  mut ready : Bool
  /// 已经交出去、还没有回音的请求（编号 -> 请求），包括已经取消的
  calls : Map[Int32, Call]
}

///|
/// 到一个工作端的连接，各平台的实现见 `link_native.mbt`、`link_web.mbt`、`simulate.mbt`。
priv struct Link {
  send : (Int32, String, Bytes) -> Unit
  /// 返回 `true` 表示这个请求还没有交出去，不会再有回音
  cancel : (Int32) -> Bool
  close : () -> Unit
}

///|
/// 从工作端收到的一项。`Lost` 之后不会再有别的。
priv enum Event {
  Reply(@worker_host.ReplyKind, Int32, Bytes)
  Lost(WorkerError)
}

///|
/// 一次调用，用来取消它。
struct Call {
  pool : Pool
  id : Int32
  name : String
  mut lane : Lane?
  /// 交出去之前留着输入
  mut input : Bytes
  mut on_progress : (Bytes, @ui.App) -> Unit
  /// 取消或者交付之后是 `None`
  mut on_done : ((Result[Bytes, WorkerError], @ui.App) -> Unit)?
}

///|
/// 创建一组工作端，`size` 是数量，至少 1。
///
/// 工作端崩溃时，它手里的请求以 `WorkerError::Crashed` 结束，它保留的状态也没有了，下一个请求会
/// 启动新的。处理函数靠状态工作的（例如先建索引再查询），用 `on_crash` 得知要重新建立；默认只打印
/// 原因。
pub fn Pool::new(
  app : @ui.App,
  size~ : Int32 = 1,
  on_crash~ : (String, @ui.App) -> Unit = (reason, _) => {
    println("Moonbow: 工作端崩溃：\{reason}")
  },
) -> Pool {
  {
    app,
    lanes: Array::makei(size.max(1), _ => {
      link: None,
      ready: false,
      calls: Map([]),
    }),
    waiting: @queue.Queue([]),
    on_crash,
    next_id: 1,
    closed: false,
  }
}

///|
/// 让工作端执行名为 `name` 的处理函数。结果或错误在主线程的一次更新里交给 `on_done`，只调用一次，
/// 不会在 `call` 返回之前调用；取消之后不再调用。`on_progress` 收处理函数回报的中间结果。
pub fn Pool::call(
  self : Pool,
  name : String,
  input : Bytes,
  on_done : (Result[Bytes, WorkerError], @ui.App) -> Unit,
  on_progress~ : (Bytes, @ui.App) -> Unit = (_, _) => (),
) -> Call {
  let call = {
    pool: self,
    id: self.next_id,
    name,
    lane: None,
    input,
    on_progress,
    on_done: Some(on_done),
  }
  self.next_id += 1
  if self.closed {
    call.fail_later(Closed)
  } else if self.lanes.length() == 1 {
    // 只有一个时全部交给它排队，中间不用等主线程
    self.dispatch(self.lanes[0], call)
  } else {
    match self.lanes.iter().find_first(lane => lane.calls.is_empty()) {
      Some(lane) => self.dispatch(lane, call)
      None => self.waiting.push(call)
    }
  }
  call
}

///|
/// 同 `call`，在 `App::spawn` 启动的任务里用：等到结果返回，出错时抛出 `WorkerError`。等待时任务
/// 被取消，请求也取消。
pub async fn Pool::run(
  self : Pool,
  name : String,
  input : Bytes,
  on_progress~ : (Bytes, @ui.App) -> Unit = (_, _) => (),
) -> Bytes raise WorkerError {
  let result = self.app.wait_callback(done => {
    let call = self.call(name, input, (result, _) => done(result), on_progress~)
    () => call.cancel()
  })
  match result {
    Ok(output) => output
    Err(error) => raise error
  }
}

///|
/// 关闭：没有完成的请求以 `WorkerError::Closed` 结束，之后的也是。重复调用没有效果。
///
/// 正在执行的请求，桌面和浏览器上立即中止；手机上线程不能从外面中止，只能让 `Request::is_canceled`
/// 变成 `true`，等处理函数自己返回。
pub fn Pool::close(self : Pool) -> Unit {
  guard !self.closed else { return }
  self.closed = true
  for lane in self.lanes {
    if lane.link is Some(link) {
      lane.link = None
      (link.close)()
    }
    let calls = lane.calls.values().collect()
    lane.calls.clear()
    for call in calls {
      call.fail_later(Closed)
    }
  }
  while self.waiting.pop() is Some(call) {
    call.fail_later(Closed)
  }
}

///|
/// 还没有结束。取消、交付之后是 `false`。
pub fn Call::is_pending(self : Call) -> Bool {
  self.on_done is Some(_)
}

///|
/// 取消：不再调用 `on_done` 和 `on_progress`。还没开始的不会执行；正在执行的，处理函数从
/// `Request::is_canceled` 得知，结果丢掉。已经结束的没有效果。
pub fn Call::cancel(self : Call) -> Unit {
  guard self.is_pending() else { return }
  self.settle() |> ignore
  match self.lane {
    Some(lane) =>
      if lane.link is Some(link) &&
        lane.calls.contains(self.id) &&
        (link.cancel)(self.id) {
        lane.calls.remove(self.id)
        self.pool.feed(lane)
      }
    None => {
      let waiting = self.pool.waiting
      let kept = waiting.iter().filter(call => call.id != self.id).collect()
      waiting.clear()
      for call in kept {
        waiting.push(call)
      }
    }
  }
}

///|
/// 不会再调用回调，放掉它们捕获的对象。返回原来的 `on_done`。
fn Call::settle(
  self : Call,
) -> ((Result[Bytes, WorkerError], @ui.App) -> Unit)? {
  let on_done = self.on_done
  self.on_done = None
  self.on_progress = (_, _) => ()
  self.input = b""
  on_done
}

///|
fn Call::finish(
  self : Call,
  result : Result[Bytes, WorkerError],
  app : @ui.App,
) -> Unit {
  if self.settle() is Some(on_done) {
    on_done(result, app)
  }
}

///|
/// 在主循环的下一轮以错误结束：现在可能还在 `Pool::call` 里，或者正处在别的实体的更新里。
fn Call::fail_later(self : Call, error : WorkerError) -> Unit {
  self.input = b""
  if self.is_pending() {
    self.pool.app.after(0.0, app => self.finish(Err(error), app)) |> ignore
  }
}

///|
/// 把 `call` 交给 `lane` 的工作端，还没有启动就先启动。
fn Pool::dispatch(self : Pool, lane : Lane, call : Call) -> Unit {
  let link = match lane.link {
    Some(link) => link
    None =>
      connect(self.app, (event, app) => self.receive(lane, event, app)) catch {
        error => {
          call.fail_later(error)
          return
        }
      }
  }
  lane.link = Some(link)
  lane.calls[call.id] = call
  call.lane = Some(lane)
  let input = call.input
  call.input = b""
  (link.send)(call.id, call.name, input)
}

///|
/// `lane` 空出来了，交给它下一个排队的请求。
fn Pool::feed(self : Pool, lane : Lane) -> Unit {
  while lane.calls.is_empty() && self.waiting.pop() is Some(call) {
    self.dispatch(lane, call)
  }
}

///|
fn Pool::receive(
  self : Pool,
  lane : Lane,
  event : Event,
  app : @ui.App,
) -> Unit {
  match event {
    Reply(Ready, _, _) => lane.ready = true
    Reply(Progress, id, data) =>
      if lane.calls.get(id) is Some(call) {
        (call.on_progress)(data, app)
      }
    Reply(kind, id, data) => {
      guard lane.calls.get(id) is Some(call) else { return }
      lane.calls.remove(id)
      // 先安排下一个再调用回调，工作端不用等它
      self.feed(lane)
      match kind {
        Done => call.finish(Ok(data), app)
        Failed => call.finish(Err(Failed(@utf8.decode_lossy(data))), app)
        Unknown => call.finish(Err(UnknownHandler(call.name)), app)
        _ => ()
      }
    }
    Lost(error) => {
      let ready = lane.ready
      lane.link = None
      lane.ready = false
      let calls = lane.calls.values().collect()
      lane.calls.clear()
      if !ready {
        // 启动不了，再试也一样，排队的一起结束
        while self.waiting.pop() is Some(call) {
          calls.push(call)
        }
      }
      if error is Crashed(reason) {
        (self.on_crash)(reason, app)
      }
      for call in calls {
        call.finish(Err(error), app)
      }
      self.feed(lane)
    }
  }
}
