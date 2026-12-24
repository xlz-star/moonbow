// WebSocket 客户端，分工和 `http` 相同：`Client` 统一校验参数、计算连接时限、保证
// 事件的次序和次数，收发交给可替换的 `Transport`。
//
// - `websocket/system`：按平台选一个系统实现，大多数应用用它
// - `websocket/cupertino`（macOS、iOS 的 NSURLSession）、`websocket/okhttp`
//   （Android 的 OkHttp）、`websocket/netstack`（鸿蒙的 Network Kit）、
//   `websocket/winhttp`（Windows）、`websocket/curl`（Linux 运行时加载的
//   libcurl）、`websocket/browser`（浏览器自带的 WebSocket）
// - `Client::mock`：测试用，不联网
//
// 不自动重连，带退避的写法见 docs/websocket.md。框架不记录网址、请求头和消息。

///|
/// 连接参数。用 `Request::new` 构造，省略的字段取默认值。
pub(all) struct Request {
  /// 只接受 `ws://` 和 `wss://`，不能带用户信息（`user@host`）；`#` 之后的片段
  /// 不发送。只能含可见 ASCII，其他字符要先做百分号编码。
  url : String
  /// 握手请求的头，按顺序发送。不能设置由传输层负责的头（`Host`、`Connection`、
  /// `Sec-WebSocket-*` 等）。浏览器不支持，非空时以 `Unsupported` 失败。
  headers : Array[(String, String)]
  /// 按优先顺序列出的子协议，服务器从中选一个
  protocols : Array[String]
  /// 从开始连接到握手完成的时限，毫秒
  connect_timeout_ms : Int32
  /// 一条收到的消息的上限，字节（文字按 UTF-8 计）。超出时断开，以 `TooLarge`
  /// 失败
  max_message_bytes : Int32
  /// 心跳间隔，毫秒，0 表示不发。隔这么久发一次 ping，到下一次还没收到回应就
  /// 断开，以 `Timeout` 失败。Windows 上只能发现网络断开，发现不了连着却不回应的
  /// 对方，见 docs/websocket.md；浏览器不支持，不为 0 时以 `Unsupported` 失败。
  ping_interval_ms : Int32
}

///|
/// 默认的连接时限：12 秒。
pub const DEFAULT_CONNECT_TIMEOUT_MS : Int32 = 12000

///|
/// 默认的消息上限：16 MiB。
pub const DEFAULT_MAX_MESSAGE_BYTES : Int32 = 16777216

///|
/// 还没发完的数据上限：16 MiB。加上要发的消息会超过时，`WebSocket::send_text` 和
/// `WebSocket::send_bytes` 返回 `false`，不发送。
pub const MAX_BUFFERED_BYTES : Int32 = 16777216

///|
pub fn Request::new(
  url : String,
  headers~ : Array[(String, String)] = [],
  protocols~ : Array[String] = [],
  connect_timeout_ms~ : Int32 = DEFAULT_CONNECT_TIMEOUT_MS,
  max_message_bytes~ : Int32 = DEFAULT_MAX_MESSAGE_BYTES,
  ping_interval_ms~ : Int32 = 0,
) -> Request {
  {
    url,
    headers,
    protocols,
    connect_timeout_ms,
    max_message_bytes,
    ping_interval_ms,
  }
}

///|
/// 连接上发生的事。先是一次 `Connected`，然后是任意条消息，最后是一次 `Closed` 或
/// `Failed`；连接不上时只有一次 `Failed`。
#derive(Eq, Debug)
pub(all) enum Event {
  /// 握手完成，可以发送了。`protocol` 是服务器选中的子协议
  Connected(protocol~ : String?)
  Text(String)
  Binary(Bytes)
  /// 正常关闭。对方关闭时是对方给的码和原因，没有给码时是 1005；本端调用
  /// `WebSocket::close` 关闭时是对方回应的内容，拿不到时是本端给的内容
  Closed(code~ : Int32, reason~ : String)
  /// 连接失败，或者没有正常关闭就断开了
  Failed(WebSocketError)
}

///|
/// 失败的分类。前六种和 `@http.HttpError` 相同。
#derive(Eq, Debug)
pub(all) enum WebSocketError {
  /// 参数不合法，没有发起连接
  InvalidRequest
  /// 超过 `connect_timeout_ms`，或者心跳没有回应
  Timeout
  /// 域名解析、连接失败，连接中断，或者服务器不按协议回应
  Unavailable
  /// 证书校验或 TLS 握手失败
  Tls
  /// 收到的消息超过 `max_message_bytes`
  TooLarge
  /// 被系统取消，或者 `Client` 已经关闭
  Canceled
  /// 服务器拒绝了握手，带 HTTP 状态码，例如 401。浏览器不提供状态码，那里是
  /// `Unavailable`
  Rejected(Int32)
  /// 本平台做不到：没有可用的网络栈，或者用了平台不支持的参数
  Unsupported
}

///|
/// 连接所处的阶段。
#derive(Eq, Debug)
pub(all) enum State {
  Connecting
  /// 可以收发消息
  Open
  /// 调用了 `WebSocket::close`，等对方回应
  Closing
  Closed
}

///|
/// 一条连接，由 `Client::connect` 创建。
struct WebSocket {
  app : @ui.App
  max_message_bytes : Int32
  protocols : Array[String]
  mut state : State
  /// 平台上的连接。没有发起、或者已经结束时是 `None`
  mut link : &Link?
  /// 连接时限，或者关闭时限
  mut timer : @ui.Timer?
  /// 本端关闭时给的码和原因
  mut closing : (Int32, String)
  mut on_event : (WebSocket, Event) -> Unit
  /// 连接结束时从 `Client` 除名、撤销对实体的观察
  mut on_end : () -> Unit
}

///|
pub fn WebSocket::state(self : WebSocket) -> State {
  self.state
}

///|
/// 还没发完的消息字节数，文字按 UTF-8 计。
pub fn WebSocket::buffered_bytes(self : WebSocket) -> Int32 {
  match self.link {
    Some(link) => link.buffered()
    None => 0
  }
}

///|
/// 发送一条文字消息。返回 `true` 表示已经排队，不表示对方收到了。没有连上、正在
/// 关闭、已经关闭，超过 `MAX_BUFFERED_BYTES`，或者平台发不了这条消息时返回 `false`，
/// 不发送。
pub fn WebSocket::send_text(self : WebSocket, text : String) -> Bool {
  guard self.ready() is Some(link) &&
    fits(text, MAX_BUFFERED_BYTES - link.buffered()) else {
    return false
  }
  link.send_text(text)
}

///|
/// 发送一条二进制消息，返回值同 `WebSocket::send_text`。
pub fn WebSocket::send_bytes(self : WebSocket, data : Bytes) -> Bool {
  guard self.ready() is Some(link) &&
    data.length() <= MAX_BUFFERED_BYTES - link.buffered() else {
    return false
  }
  link.send_bytes(data)
}

///|
fn WebSocket::ready(self : WebSocket) -> &Link? {
  if self.state is Open {
    self.link
  } else {
    None
  }
}

///|
/// 文字编码成 UTF-8 后不超过 `limit` 字节。一个 UTF-16 码元最多三个字节，绝大多数
/// 消息不用逐字计算。
fn fits(text : String, limit : Int32) -> Bool {
  if text.length().to_int64() * 3L <= limit.to_int64() {
    return true
  }
  if text.length() > limit {
    return false
  }
  @http_syntax.utf8_length(text) <= limit.to_int64()
}

///|
/// 对方多久没有回应关闭就直接断开。还有数据在发时顺延。
const CLOSE_TIMEOUT_MS : Double = 5000.0

///|
/// 关闭连接：先发完已经排队的消息，再发关闭帧。之后不再收到消息，只有一次
/// `Closed`；对方 5 秒没有回应时直接断开，同样得到 `Closed`。还在连接时放弃连接。
/// 已经在关闭或者已经关闭时没有效果。
///
/// `code` 只能是 1000 或 3000 到 4999（浏览器的规定，各端统一），给别的值属于程序
/// 缺陷，直接中止。`reason` 按 UTF-8 最多 123 字节，超出的部分去掉。
pub fn WebSocket::close(
  self : WebSocket,
  code~ : Int32 = 1000,
  reason~ : String = "",
) -> Unit {
  guard code == 1000 || (code >= 3000 && code <= 4999) else {
    abort("WebSocket 的关闭码只能是 1000 或 3000 到 4999：\{code}")
  }
  let reason = clip_reason(reason)
  match self.state {
    Connecting => {
      self.closing = (code, reason)
      self.state = Closing
      self.disconnect()
      // 不在 `close` 里直接回调
      self.set_timer(0.0, () => self.end(Closed(code~, reason~)))
    }
    Open => {
      self.closing = (code, reason)
      self.state = Closing
      if self.link is Some(link) {
        link.close(code, reason)
        self.watch_close(link.buffered())
      }
    }
    Closing | Closed => ()
  }
}

///|
/// 放弃连接：立即断开，之后不再有任何事件。已经结束时没有效果。
pub fn WebSocket::cancel(self : WebSocket) -> Unit {
  guard self.state != Closed else { return }
  self.disconnect()
  self.finish() |> ignore
}

///|
/// `reason` 的前 123 个 UTF-8 字节，不切开字符。
fn clip_reason(reason : String) -> String {
  if fits(reason, 123) {
    return reason
  }
  let buf = StringBuilder()
  let mut size = 0L
  for c in reason {
    size += @http_syntax.utf8_length(c.to_string())
    if size > 123L {
      break
    }
    buf.write_char(c)
  }
  buf.to_string()
}

///|
fn WebSocket::set_timer(
  self : WebSocket,
  delay : Double,
  callback : () -> Unit,
) -> Unit {
  self.clear_timer()
  self.timer = Some(self.app.after(delay, _ => callback()))
}

///|
fn WebSocket::clear_timer(self : WebSocket) -> Unit {
  if self.timer is Some(timer) {
    self.timer = None
    timer.cancel()
  }
}

///|
/// 每过一个时限检查一次：还有数据在发、并且有进展时继续等，否则断开。
fn WebSocket::watch_close(self : WebSocket, buffered : Int32) -> Unit {
  self.set_timer(CLOSE_TIMEOUT_MS, () => {
    let left = self.buffered_bytes()
    if left < buffered {
      self.watch_close(left)
    } else {
      self.disconnect()
      self.end(Closed(code=self.closing.0, reason=self.closing.1))
    }
  })
}

///|
/// 立即断开平台上的连接，它之后不会再交来任何东西。
fn WebSocket::disconnect(self : WebSocket) -> Unit {
  if self.link is Some(link) {
    self.link = None
    link.abort()
  }
}

///|
/// 连接结束：停止计时、除名，放掉回调和它引用的对象。返回原来的回调。
fn WebSocket::finish(self : WebSocket) -> (WebSocket, Event) -> Unit {
  self.state = Closed
  self.link = None
  self.clear_timer()
  let on_event = self.on_event
  self.on_event = (_, _) => ()
  let on_end = self.on_end
  self.on_end = () => ()
  on_end()
  on_event
}

///|
/// 交付最后一个事件。
fn WebSocket::end(self : WebSocket, event : Event) -> Unit {
  guard self.state != Closed else { return }
  let on_event = self.finish()
  self.app.update(() => on_event(self, event))
}

///|
fn WebSocket::emit(self : WebSocket, event : Event) -> Unit {
  self.app.update(() => (self.on_event)(self, event))
}

///|
/// WebSocket 客户端，一般整个应用共用一个，不再使用时调用 `Client::close`。
struct Client {
  app : @ui.App
  transport : &Transport
  user_agent : String
  mut closed : Bool
  live : Map[Int32, WebSocket]
  mut next_id : Int32
}

///|
/// 用 `transport` 收发的客户端。`user_agent` 非空时，请求头里没有 User-Agent 就补上
/// 它。
pub fn Client::new(
  app : @ui.App,
  transport : &Transport,
  user_agent~ : String = "",
) -> Client {
  { app, transport, user_agent, closed: false, live: {}, next_id: 0, }
}

///|
/// 发起连接。事件都在主线程的一次更新中交给 `on_event`，不会在 `connect`、
/// `WebSocket::close` 里直接回调。`WebSocket::cancel` 和 `Client::close` 之后不再
/// 回调。
///
/// 连接在结束之前一直保持，不随返回的 `WebSocket` 离开作用域而断开。和视图同寿命的
/// 连接用 `Client::connect_in`。
pub fn Client::connect(
  self : Client,
  request : Request,
  on_event : (WebSocket, Event) -> Unit,
) -> WebSocket {
  let app = self.app
  self.next_id += 1
  let id = self.next_id
  let socket : WebSocket = {
    app,
    max_message_bytes: request.max_message_bytes,
    protocols: request.protocols,
    state: Connecting,
    link: None,
    timer: None,
    closing: (1000, ""),
    on_event,
    on_end: () => self.live.remove(id),
  }
  let handshake = if self.closed {
    None
  } else {
    prepare(request, self.user_agent)
  }
  guard handshake is Some(handshake) else {
    let error : WebSocketError = if self.closed {
      Canceled
    } else {
      InvalidRequest
    }
    socket.set_timer(0.0, () => socket.end(Failed(error)))
    return socket
  }
  self.live.set(id, socket)
  socket.link = Some(self.transport.connect(handshake, Sink(socket)))
  socket.set_timer(request.connect_timeout_ms.to_double(), () => {
    socket.disconnect()
    socket.end(Failed(Timeout))
  })
  socket
}

///|
/// 同 `Client::connect`，回调在 `cx` 的实体的更新中调用。实体释放时断开连接，之后不再
/// 回调。
pub fn[T] Client::connect_in(
  self : Client,
  cx : @ui.Context[T],
  request : Request,
  on_event : (T, WebSocket, Event, @ui.Context[T]) -> Unit,
) -> WebSocket {
  let app = self.app
  let this = cx.weak_entity()
  let socket = self.connect(request, (socket, event) => {
    if this.upgrade() is Some(this) {
      this.update(app, (state, cx) => on_event(state, socket, event, cx))
    }
  })
  let release = cx.on_release((_, _) => socket.cancel())
  // 实体可能活得比连接久、反复重连，连接结束时要撤销观察
  let on_end = socket.on_end
  socket.on_end = () => {
    release.unsubscribe()
    on_end()
  }
  socket
}

///|
/// 关闭客户端：断开所有连接，不再回调，释放平台资源。之后发起的连接直接得到
/// `Failed(Canceled)`。
pub fn Client::close(self : Client) -> Unit {
  guard !self.closed else { return }
  self.closed = true
  for socket in self.live.values().collect() {
    socket.cancel()
  }
  self.transport.close()
}
