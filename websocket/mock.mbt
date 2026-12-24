///|
/// 收到的一条消息，见 `MockPeer`。
#derive(Eq, Debug)
pub(all) enum Message {
  Text(String)
  Binary(Bytes)
}

///|
/// 假连接的对方，由 `Client::mock` 的 `on_connect` 收到。测试用它决定服务器怎么回应，并
/// 检查应用发来的东西。它的动作都在之后的 `App::poll_background`（界面测试里是
/// `t.pump()`）按调用顺序交付。
pub struct MockPeer {
  handshake : Handshake
  /// 应用发来的消息
  received : Array[Message]
  /// 应用关闭连接时给的码和原因
  mut closed : (Int32, String)?
  /// 应用取消了连接，或者连接超时
  mut aborted : Bool
  /// 应用看到的“还没发完的字节数”，用来测试发送太快时的处理
  mut buffered : Int32
  priv app : @ui.App
  priv sink : Sink
  priv mut on_message : (Message) -> Unit
}

///|
fn MockPeer::later(self : MockPeer, action : () -> Unit) -> Unit {
  self.app.after(0.0, _ => if !self.aborted { action() }) |> ignore
}

///|
/// 接受连接，选中子协议 `protocol`。
pub fn MockPeer::accept(self : MockPeer, protocol? : String) -> Unit {
  self.later(() => self.sink.opened(protocol))
}

///|
pub fn MockPeer::send_text(self : MockPeer, text : String) -> Unit {
  self.later(() => self.sink.text(text))
}

///|
pub fn MockPeer::send_bytes(self : MockPeer, data : Bytes) -> Unit {
  self.later(() => self.sink.binary(data))
}

///|
/// 由服务器关闭连接。
pub fn MockPeer::close(
  self : MockPeer,
  code~ : Int32 = 1000,
  reason~ : String = "",
) -> Unit {
  self.later(() => self.sink.closed(code, reason))
}

///|
/// 连接失败，或者中途断开。`Rejected(401)` 是握手被拒绝。
pub fn MockPeer::fail(self : MockPeer, error : WebSocketError) -> Unit {
  self.later(() => self.sink.failed(error))
}

///|
/// 应用每发来一条消息就调用 `handler`，例如用来回显。
pub fn MockPeer::on_message(
  self : MockPeer,
  handler : (Message) -> Unit,
) -> Unit {
  self.on_message = handler
}

///|
pub fn MockPeer::set_buffered(self : MockPeer, bytes : Int32) -> Unit {
  self.buffered = bytes
}

///|
impl Link for MockPeer with fn send_text(self, text) {
  self.received.push(Text(text))
  (self.on_message)(Text(text))
  true
}

///|
impl Link for MockPeer with fn send_bytes(self, data) {
  self.received.push(Binary(data))
  (self.on_message)(Binary(data))
  true
}

///|
impl Link for MockPeer with fn buffered(self) {
  self.buffered
}

///|
/// 和真实的服务器一样回应同样的码和原因。
impl Link for MockPeer with fn close(self, code, reason) {
  self.closed = Some((code, reason))
  self.close(code~, reason~)
}

///|
impl Link for MockPeer with fn abort(self) {
  self.aborted = true
  self.on_message = _ => ()
}

///|
priv struct MockTransport {
  app : @ui.App
  on_connect : (MockPeer) -> Unit
}

///|
impl Transport for MockTransport with fn connect(self, handshake, sink) {
  let peer : MockPeer = {
    handshake,
    received: [],
    closed: None,
    aborted: false,
    buffered: 0,
    app: self.app,
    sink,
    on_message: _ => (),
  }
  peer.later(() => (self.on_connect)(peer))
  peer
}

///|
impl Transport for MockTransport with fn close(_) {
  ()
}

///|
/// 测试用的客户端：不联网，每次连接把对方交给 `on_connect`，由它接受、拒绝或者先留着。
/// 校验、时限和事件的次序与真实客户端相同。
pub fn Client::mock(
  app : @ui.App,
  on_connect : (MockPeer) -> Unit,
  user_agent~ : String = "",
) -> Client {
  Client::new(app, MockTransport::{ app, on_connect, }, user_agent~)
}
