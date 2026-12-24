// 在一条字节流上收发 WebSocket 消息，给只有 TCP 和 TLS 可用的平台（Linux、鸿蒙）。平台提供
// `Stream`，并且把发生的事告诉 `Link`：连上时 `connected`，收到字节时 `receive`，断开时
// `finished`，都在主线程上。握手和帧见 session.mbt。

///|
/// 平台上的一条 TCP 或 TLS 连接。
pub(open) trait Stream {
  /// 排队发送一帧。后两个参数是其中消息本身的字节数（控制帧是 0），以及要不要插到还没开始
  /// 发的帧前面
  fn send(Self, Bytes, Int32, Bool) -> Unit
  /// 还没发完的消息字节数
  fn buffered(Self) -> Int32
  /// 发完排队的帧后断开，对方一直不收时等一小会儿就放弃
  fn end(Self) -> Unit
  /// 立即断开
  fn abort(Self) -> Unit
}

///|
struct Link {
  app : @ui.App
  handshake : @websocket.Handshake
  sink : @websocket.Sink
  stream : &Stream
  session : Session
  mut ping_timer : @ui.Timer?
  mut waiting_pong : Bool
}

///|
extern "C" fn native_random(len : Int32) -> Bytes = "moonbow_ws_random"

///|
/// 掩码和握手的随机数取不到时没法安全地连接，这在现代系统上不会发生。
fn random(len : Int32) -> Bytes {
  let bytes = native_random(len)
  guard bytes.length() == len else { abort("读取系统随机数失败") }
  bytes
}

///|
pub fn Link::new(
  app : @ui.App,
  handshake : @websocket.Handshake,
  sink : @websocket.Sink,
  stream : &Stream,
) -> Link {
  {
    app,
    handshake,
    sink,
    stream,
    session: Session::new(handshake.max_message_bytes, random, (
      frame,
      payload,
      urgent,
    ) => stream.send(frame, payload, urgent)),
    ping_timer: None,
    waiting_pong: false,
  }
}

///|
/// 已经连上：发出握手请求。`user_agent` 非空时，请求头里没有 User-Agent 就补上它。
pub fn Link::connected(self : Link, user_agent~ : String = "") -> Unit {
  self.stream.send(self.session.request(self.handshake, user_agent), 0, false)
}

///|
/// 收到的一段字节。
pub fn Link::receive(self : Link, chunk : BytesView) -> Unit {
  self.session.receive(chunk, outcome => self.handle(outcome))
}

///|
/// 字节流已经断开，`code` 同 `@websocket.Sink::finished`。
pub fn Link::finished(self : Link, code : Int32) -> Unit {
  self.stop_ping()
  self.sink.finished(code)
}

///|
fn Link::stop_ping(self : Link) -> Unit {
  if self.ping_timer is Some(timer) {
    self.ping_timer = None
    timer.cancel()
  }
}

///|
/// 每隔一段时间发一次 ping，发下一次时上一次还没有回应就断开。
fn Link::start_ping(self : Link) -> Unit {
  let interval = self.handshake.ping_interval_ms
  guard interval > 0 else { return }
  self.ping_timer = Some(
    self.app.after(interval.to_double(), _ => {
      if self.waiting_pong {
        self.sink.fail(Timeout)
        return
      }
      self.waiting_pong = true
      self.session.send({ fin: true, opcode: Ping, payload: b"", }, urgent=true)
      self.start_ping()
    }),
  )
}

///|
fn Link::handle(self : Link, outcome : Outcome) -> Unit {
  match outcome {
    Opened(protocol) => {
      self.start_ping()
      self.sink.opened(protocol)
    }
    Text(text) => self.sink.text(text)
    Binary(data) => self.sink.binary(data)
    Pong => self.waiting_pong = false
    Closed(code, reason) => {
      self.finish()
      self.sink.closed(code, reason)
    }
    Failed(error) => {
      self.finish()
      self.sink.failed(error)
    }
  }
}

///|
/// 协议已经结束：把关闭帧发完后断开。
fn Link::finish(self : Link) -> Unit {
  self.stop_ping()
  self.stream.end()
}

///|
pub impl @websocket.Link for Link with fn send_text(self, text) {
  self.session.send({ fin: true, opcode: Text, payload: @utf8.encode(text), })
  true
}

///|
pub impl @websocket.Link for Link with fn send_bytes(self, data) {
  self.session.send({ fin: true, opcode: Binary, payload: data, })
  true
}

///|
pub impl @websocket.Link for Link with fn buffered(self) {
  self.stream.buffered()
}

///|
pub impl @websocket.Link for Link with fn close(self, code, reason) {
  self.session.close(code, reason)
}

///|
pub impl @websocket.Link for Link with fn abort(self) {
  self.stop_ping()
  self.session.stage = Ended
  self.stream.abort()
}
