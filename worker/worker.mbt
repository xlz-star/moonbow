// 在后台执行应用自己的 MoonBit 代码，用法见 `docs/worker.md`。
//
// 工作端有自己的一份运行时和全局变量，和界面之间只传字节：手机上是同一个进程里的线程，桌面上是
// 独立的进程，浏览器里是 Web Worker，写法都一样。main 的第一句调用 `serve` 登记处理函数，界面
// 代码用 `Pool` 按名字调用。

///|
/// 一个工作端登记的处理函数，见 `serve`。
struct Registry {
  handlers : Map[String, (Bytes, Request) -> Bytes raise]
}

///|
/// 正在执行的请求，处理函数用它回报进度、查询取消。请求结束后再用没有效果。
struct Request {
  canceled : () -> Bool
  send_progress : (Bytes) -> Unit
}

///|
/// 登记处理函数。每个工作端各调用一次 `setup`，在里面创建的状态只属于这个工作端，同一个工作端的
/// 请求一个接一个执行，状态不需要加锁。
///
/// 要放在 main 的第一句，返回 `true` 时直接结束 main：
///
/// ```mbt nocheck
/// fn main {
///   if @worker.serve(register) {
///     return
///   }
///   ...
/// }
/// ```
///
/// 工作端会从头执行一遍 main，执行到这里就开始等请求。放在后面的话，前面的代码在每个工作端里都会
/// 执行一次。
pub fn serve(setup : (Registry) -> Unit) -> Bool {
  guard @worker_host.is_worker() else { return false }
  @worker_host.serve(() => {
    let registry = Registry::new(setup)
    (name, input) => {
      let request = {
        canceled: @worker_host.is_canceled,
        send_progress: data => @worker_host.reply(Progress, data),
      }
      let (kind, data) = registry.run(name, input, request)
      @worker_host.reply(kind, data)
    }
  })
  true
}

///|
fn Registry::new(setup : (Registry) -> Unit) -> Registry {
  let registry = { handlers: Map([]), }
  setup(registry)
  registry
}

///|
/// 登记名为 `name` 的处理函数：参数是输入和正在执行的请求，返回结果。抛出的错误转成调用方的
/// `WorkerError::Failed`。同一个名字登记两次会中止。
///
/// 处理函数在工作端里执行，不能碰界面：`ui`、`kit` 的对象都在主线程的那一份运行时里。
pub fn Registry::handle(
  self : Registry,
  name : String,
  handler : (Bytes, Request) -> Bytes raise,
) -> Unit {
  guard !self.handlers.contains(name) else {
    abort("处理函数重名：\{name}")
  }
  self.handlers[name] = handler
}

///|
fn Registry::run(
  self : Registry,
  name : String,
  input : Bytes,
  request : Request,
) -> (@worker_host.ReplyKind, Bytes) {
  guard self.handlers.get(name) is Some(handler) else { return (Unknown, b"") }
  try handler(input, request) catch {
    error => (Failed, @utf8.encode(error.to_string()))
  } noraise {
    output => (Done, output)
  }
}

///|
/// 请求已经取消，或者工作端已经关闭：结果没有人要了，长时间的计算应当隔一段查一次，尽早返回。
///
/// 浏览器里只有页面开启了跨源隔离才看得到，否则总是 `false`，取消只是丢掉结果。
pub fn Request::is_canceled(self : Request) -> Bool {
  (self.canceled)()
}

///|
/// 把一段中间结果交给调用方的 `on_progress`，按调用顺序送到，都在最终结果之前。
pub fn Request::progress(self : Request, data : Bytes) -> Unit {
  (self.send_progress)(data)
}

///|
/// 请求没有得到结果的原因。
#derive(Eq, Debug)
pub(all) suberror WorkerError {
  /// 处理函数抛出了错误，带上它的说明
  Failed(String)
  /// 没有登记这个名字
  UnknownHandler(String)
  /// 工作端在执行时崩溃（数组越界、`abort`、进程被结束等），带上原因
  Crashed(String)
  /// 工作端启动不了，带上原因
  Unavailable(String)
  /// 这个平台或者这次构建没有工作端，带上原因
  Unsupported(String)
  /// `Pool` 已经关闭
  Closed
}

///|
pub impl Show for WorkerError with fn output(self, logger) {
  logger.write_string(
    match self {
      Failed(message) => message
      UnknownHandler(name) => "工作端没有登记处理函数 \{name}"
      Crashed(reason) => "工作端崩溃：\{reason}"
      Unavailable(reason) => "工作端启动不了：\{reason}"
      Unsupported(reason) => "不支持工作端：\{reason}"
      Closed => "工作端已经关闭"
    },
  )
}

///|
/// 这个平台和这次构建能不能用工作端。不能用时，请求以 `WorkerError::Unsupported` 结束，不会
/// 改在主线程上执行。
pub fn supported() -> Bool {
  unsupported_reason() is None
}
