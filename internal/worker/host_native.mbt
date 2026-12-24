///|
/// 主进程启动工作进程时带的参数。
pub const PROCESS_FLAG : String = "--moonbow-worker"

///|
extern "C" fn worker_role() -> Int32 = "gpui_worker_role"

///|
/// 当前线程或进程是工作端。
pub fn is_worker() -> Bool {
  worker_role() != 0 || @env.args().contains(PROCESS_FLAG)
}

// ---- 工作端一侧 ----

///|
extern "C" fn worker_attach() -> Bool = "gpui_worker_attach"

///|
extern "C" fn worker_next() -> Int32 = "gpui_worker_next"

///|
extern "C" fn worker_name() -> Bytes = "gpui_worker_name"

///|
extern "C" fn worker_input() -> Bytes = "gpui_worker_input"

///|
extern "C" fn worker_is_canceled() -> Bool = "gpui_worker_is_canceled"

///|
#owned(data)
extern "C" fn worker_reply_with(kind : Int32, data : Bytes) = "gpui_worker_reply_with"

///|
/// 正在执行的请求已经取消，或者工作端已经关闭。
pub fn is_canceled() -> Bool {
  worker_is_canceled()
}

///|
/// 发送进度，或者结束正在执行的请求。
pub fn reply(kind : ReplyKind, data : Bytes) -> Unit {
  worker_reply_with(kind.code(), data)
}

///|
/// 执行请求，直到工作端不再使用。每服务一个工作端先调用一次 `start`，它返回执行一个请求
/// 的函数，参数是名字和输入。
pub fn serve(start : () -> (String, Bytes) -> Unit) -> Unit {
  while worker_attach() {
    let handle = start()
    while worker_next() != 0 {
      let name = @utf8.decode_lossy(worker_name())
      handle(name, worker_input())
    }
  }
}

// ---- 主线程一侧，工作线程 ----

///|
extern "C" fn worker_has_threads() -> Bool = "gpui_worker_has_threads"

///|
/// 这次构建能不能用工作线程：手机的构建脚本处理过，而且应用调用了 `@worker.serve`。
pub fn has_threads() -> Bool {
  worker_has_threads()
}

///|
/// 一个工作线程的句柄。被释放时关闭这个工作端。
type Thread

///|
extern "C" fn worker_start() -> Thread = "gpui_worker_start"

///|
#borrow(thread)
extern "C" fn worker_started(thread : Thread) -> Bool = "gpui_worker_started"

///|
#borrow(thread)
extern "C" fn worker_stream(thread : Thread) -> @background.Stream = "gpui_worker_stream"

///|
#borrow(thread)
extern "C" fn worker_take(thread : Thread) -> Bytes = "gpui_worker_take"

///|
#borrow(thread)
#owned(name, input)
extern "C" fn worker_send(
  thread : Thread,
  id : Int32,
  name : Bytes,
  input : Bytes,
) = "gpui_worker_send"

///|
#borrow(thread)
extern "C" fn worker_cancel(thread : Thread, id : Int32) = "gpui_worker_cancel"

///|
#borrow(thread)
extern "C" fn worker_close(thread : Thread) = "gpui_worker_close"

///|
/// 启动一个工作线程（有空闲的就接着用）和它的消息流。系统不给线程时返回 `None`。
///
/// 流里每条消息是种类和编号，见 `parse_header`；收到一条就调用一次 `take` 取内容。结束码 0 是
/// 正常关闭，1 是崩溃，2 是 main 没有调用 `@worker.serve`。
pub fn Thread::start() -> (Thread, @background.Stream)? {
  let thread = worker_start()
  if worker_started(thread) {
    Some((thread, worker_stream(thread)))
  } else {
    None
  }
}

///|
pub fn Thread::take(self : Thread) -> Bytes {
  worker_take(self)
}

///|
pub fn Thread::send(
  self : Thread,
  id : Int32,
  name : String,
  input : Bytes,
) -> Unit {
  worker_send(self, id, @utf8.encode(name), input)
}

///|
pub fn Thread::cancel(self : Thread, id : Int32) -> Unit {
  worker_cancel(self, id)
}

///|
/// 不再使用：排队的请求丢掉，正在执行的得知取消。
pub fn Thread::close(self : Thread) -> Unit {
  worker_close(self)
}

///|
/// 工作线程的消息，或者工作进程一条结果的第一帧：种类和编号。
pub fn parse_header(message : Bytes) -> (ReplyKind, Int32) {
  (
    ReplyKind::from_code(message[0].to_int()),
    message[1].to_int() |
    (message[2].to_int() << 8) |
    (message[3].to_int() << 16) |
    (message[4].to_int() << 24),
  )
}

// ---- 主线程一侧，工作进程 ----

///|
extern "C" fn worker_program() -> Bytes = "gpui_worker_program"

///|
/// 当前可执行文件的完整路径。
pub fn program() -> String {
  @utf8.decode_lossy(worker_program())
}

///|
fn write_int(out : Buffer, value : Int32) -> Unit {
  for shift in [0, 8, 16, 24] {
    out.write_byte((value >> shift).to_byte())
  }
}

///|
/// 发给工作进程的请求，后面接着写输入本身。
pub fn encode_call(id : Int32, name : String, input_length : Int32) -> Bytes {
  let name = @utf8.encode(name)
  let out = Buffer()
  out.write_byte(1)
  write_int(out, id)
  write_int(out, name.length())
  write_int(out, input_length)
  out.write_bytesview(name[:])
  out.to_bytes()
}

///|
/// 发给工作进程的取消。
pub fn encode_cancel(id : Int32) -> Bytes {
  let out = Buffer()
  out.write_byte(2)
  write_int(out, id)
  write_int(out, 0)
  write_int(out, 0)
  out.to_bytes()
}
