// 浏览器里的工作端是 Web Worker：`web/runtime/worker.js` 在里面再实例化一份应用的 wasm，两份
// 之间只传字符串（`@jsbridge` 打包的字节）。页面一侧的队列在 `web/runtime/workers.js`。

///|
/// 一次打包或解包多少字节。主线程上按块处理，块之间看时间，不占住一帧。
const CHUNK : Int32 = 65536

///|
extern "wasm" fn js_worker_role() -> Int32 = "moonbow" "worker_role"

///|
/// 当前的 wasm 实例在 Web Worker 里。
pub fn is_worker() -> Bool {
  js_worker_role() != 0
}

// ---- 工作端一侧 ----

///|
extern "wasm" fn js_worker_serve(
  entry : FuncRef[(String, Int32, Int32) -> Unit],
) = "moonbow" "worker_serve"

///|
extern "wasm" fn js_worker_input(index : Int32) -> String = "moonbow" "worker_input"

///|
extern "wasm" fn js_worker_is_canceled() -> Int32 = "moonbow" "worker_is_canceled"

///|
extern "wasm" fn js_worker_reply(kind : Int32, packed : String, length : Int32) = "moonbow" "worker_reply"

///|
/// 正在执行的请求已经取消。页面没有跨源隔离时看不到，总是 `false`。
pub fn is_canceled() -> Bool {
  js_worker_is_canceled() != 0
}

///|
/// 发送进度，或者结束正在执行的请求。
pub fn reply(kind : ReplyKind, data : Bytes) -> Unit {
  js_worker_reply(kind.code(), @jsbridge.pack_bytes(data[:]), data.length())
}

///|
let handler : Ref[(String, Bytes) -> Unit] = Ref((_, _) => ())

///|
/// 登记执行请求的函数后返回，之后由 `worker.js` 收到请求时调用。一个 Web Worker 只服务一个
/// 工作端，`start` 只调用一次。
pub fn serve(start : () -> (String, Bytes) -> Unit) -> Unit {
  handler.val = start()
  js_worker_serve((name, length, parts) => {
    let input : FixedArray[Byte] = FixedArray::make(length, 0)
    for i in 0..<parts {
      let at = i * CHUNK
      @jsbridge.unpack_into(
        js_worker_input(i),
        input,
        at,
        (length - at).min(CHUNK),
      )
    }
    (handler.val)(name, input.unsafe_reinterpret_as_bytes())
  })
}

// ---- 页面一侧 ----

///|
extern "wasm" fn js_worker_listen(
  entry : FuncRef[(Int32, Int32, Int32, String, Int32) -> Unit],
) = "moonbow" "worker_listen"

///|
extern "wasm" fn js_worker_open(link : Int32) -> Int32 = "moonbow" "worker_open"

///|
extern "wasm" fn js_worker_part(link : Int32, packed : String) = "moonbow" "worker_part"

///|
extern "wasm" fn js_worker_send(
  link : Int32,
  id : Int32,
  name : String,
  length : Int32,
) = "moonbow" "worker_send"

///|
extern "wasm" fn js_worker_cancel(link : Int32, id : Int32) = "moonbow" "worker_cancel"

///|
extern "wasm" fn js_worker_close(link : Int32) = "moonbow" "worker_close"

///|
/// `worker.js` 报告的结束原因，占用 `ReplyKind` 之外的编号。
const LOST_CRASHED : Int32 = -1

///|
priv struct Event {
  kind : Int32
  id : Int32
  packed : String
  length : Int32
}

///|
/// 正在分块发出的请求。
priv struct Outgoing {
  id : Int32
  name : String
  input : Bytes
  mut sent : Int32
}

///|
/// 从一个 Web Worker 收到的一项。
pub(all) enum Incoming {
  Reply(ReplyKind, Int32, Bytes)
  /// 崩溃，带上原因
  Crashed(String)
  /// 启动了，但 main 没有调用 `@worker.serve`，或者脚本加载失败，带上原因
  NotServed(String)
}

///|
/// 一个 Web Worker。它的消息先排在 `inbox`，每来一条往 `stream` 推一个空消息，由主循环
/// 调用 `pull_chunk` 取。
pub struct Remote {
  priv link : Int32
  priv inbox : @queue.Queue[Event]
  priv outbox : @queue.Queue[Outgoing]
  priv stream : @background.Stream
  /// 正在分块解开的内容，以及解到哪里
  priv mut partial : (FixedArray[Byte], Int32)?
}

///|
let remotes : Map[Int32, Remote] = Map([])

///|
let next_link : Ref[Int32] = Ref(0)

///|
/// 启动一个 Web Worker，立即返回；加载失败时稍后收到 `NotServed`。不允许创建时返回 `None`。
pub fn Remote::open() -> (Remote, @background.Stream)? {
  if next_link.val == 0 {
    js_worker_listen((link, kind, id, packed, length) => {
      if remotes.get(link) is Some(remote) {
        remote.inbox.push({ kind, id, packed, length, })
        remote.stream.push(b"")
      }
    })
  }
  next_link.val += 1
  let remote = {
    link: next_link.val,
    inbox: @queue.Queue([]),
    outbox: @queue.Queue([]),
    stream: @background.Stream::new(),
    partial: None,
  }
  guard js_worker_open(remote.link) != 0 else { return None }
  remotes[remote.link] = remote
  Some((remote, remote.stream))
}

///|
/// 排队发出一个请求，由 `push_chunk` 分块交给 Web Worker。
pub fn Remote::send(
  self : Remote,
  id : Int32,
  name : String,
  input : Bytes,
) -> Unit {
  self.outbox.push({ id, name, input, sent: 0, })
}

///|
/// 取消一个请求。返回 `true` 表示它还没有发出去，不会再有回音。
pub fn Remote::cancel(self : Remote, id : Int32) -> Bool {
  // 正在分块发出的那个照常发完，再由 JS 一侧丢掉，免得留下半个请求
  if self.outbox.peek() is Some(first) && (first.id != id || first.sent == 0) {
    let kept = self.outbox.iter().filter(item => item.id != id).collect()
    if kept.length() < self.outbox.length() {
      self.outbox.clear()
      for item in kept {
        self.outbox.push(item)
      }
      return true
    }
  }
  js_worker_cancel(self.link, id)
  false
}

///|
pub fn Remote::close(self : Remote) -> Unit {
  remotes.remove(self.link)
  self.outbox.clear()
  self.inbox.clear()
  self.partial = None
  self.stream.finish(0)
  js_worker_close(self.link)
}

///|
/// 有请求还没有完整地发出去。
pub fn Remote::has_outgoing(self : Remote) -> Bool {
  !self.outbox.is_empty()
}

///|
/// 发出下一块。
pub fn Remote::push_chunk(self : Remote) -> Unit {
  guard self.outbox.peek() is Some(item) else { return }
  let length = item.input.length()
  if item.sent < length {
    let size = (length - item.sent).min(CHUNK)
    js_worker_part(
      self.link,
      @jsbridge.pack_bytes(item.input[item.sent:item.sent + size]),
    )
    item.sent += size
  }
  if item.sent == length {
    self.outbox.pop() |> ignore
    js_worker_send(self.link, item.id, item.name, length)
  }
}

///|
/// 有收到的内容还没有取走。
pub fn Remote::has_incoming(self : Remote) -> Bool {
  !self.inbox.is_empty()
}

///|
/// 取下一块，有一项完整了就返回它。
pub fn Remote::pull_chunk(self : Remote) -> Incoming? {
  guard self.inbox.peek() is Some(event) else { return None }
  if event.kind < 0 {
    self.inbox.pop() |> ignore
    return Some(
      if event.kind == LOST_CRASHED {
        Crashed(event.packed)
      } else {
        NotServed(event.packed)
      },
    )
  }
  let (out, at) = match self.partial {
    Some(partial) => partial
    None => (FixedArray::make(event.length, b'\x00'), 0)
  }
  let size = (event.length - at).min(CHUNK)
  @jsbridge.unpack_into(event.packed, out, at, size, start=at / 2)
  if at + size < event.length {
    self.partial = Some((out, at + size))
    return None
  }
  self.partial = None
  self.inbox.pop() |> ignore
  Some(
    Reply(
      ReplyKind::from_code(event.kind),
      event.id,
      out.unsafe_reinterpret_as_bytes(),
    ),
  )
}
