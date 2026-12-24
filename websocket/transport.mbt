// 收发消息的实现方。实现方只管建立连接、收发完整的消息；校验、连接时限、关闭时限和
// 事件的次序都由 `Client` 和 `WebSocket` 负责。

///|
/// 平台网络栈。
pub(open) trait Transport {
  /// 开始连接。发生的事交给 `sink`，只能在主线程上、`connect` 返回之后调用它。
  fn connect(Self, Handshake, Sink) -> &Link
  /// 释放平台资源。`Client::close` 调用，之前已经断开了所有连接。
  fn close(Self) -> Unit
}

///|
/// 一条平台上的连接。发送和关闭只在 `Sink::opened` 之后调用。
pub(open) trait Link {
  /// 排队发送，不等待。平台发不了这条消息时返回 `false`，不影响连接
  fn send_text(Self, String) -> Bool
  fn send_bytes(Self, Bytes) -> Bool
  /// 还没发完的消息字节数，不含帧头
  fn buffered(Self) -> Int32
  /// 发完已经排队的消息后发关闭帧。对方回应或断开时调用 `Sink::closed`
  fn close(Self, Int32, String) -> Unit
  /// 立即断开，不再使用 `Sink`
  fn abort(Self) -> Unit
}

///|
/// 校验过的连接参数。`url` 的协议名是小写的 `ws` 或 `wss`；`headers` 已经补上
/// User-Agent（调用方没设置时），名字都是 token，值都是可见 ASCII。
pub struct Handshake {
  url : String
  headers : Array[(String, String)]
  protocols : Array[String]
  max_message_bytes : Int32
  ping_interval_ms : Int32
}

///|
/// 请求头编码成 `名字\0值\0名字\0值\0`，给 C 实现用；有子协议时最后加上
/// `Sec-WebSocket-Protocol`。
pub fn Handshake::header_block(self : Handshake) -> Bytes {
  let headers = self.headers.copy()
  if !self.protocols.is_empty() {
    headers.push(("Sec-WebSocket-Protocol", self.protocols.join(", ")))
  }
  @http_syntax.header_block(headers)
}

///|
/// 一条连接的接收端，由 `Client` 创建，交给 `Transport`。连接已经结束或取消时，对它的
/// 调用都被忽略。
struct Sink(WebSocket)

///|
/// 握手完成。服务器选了没有请求过的子协议时断开。
pub fn Sink::opened(self : Sink, protocol : String?) -> Unit {
  let socket = self.0
  guard socket.state is Connecting else { return }
  if protocol is Some(protocol) && !socket.protocols.contains(protocol) {
    self.fail(Unavailable)
    return
  }
  socket.clear_timer()
  socket.state = Open
  socket.emit(Connected(protocol~))
}

///|
/// 一条完整的文字消息。
pub fn Sink::text(self : Sink, text : String) -> Unit {
  let socket = self.0
  guard socket.state is Open else { return }
  if fits(text, socket.max_message_bytes) {
    socket.emit(Text(text))
  } else {
    self.fail(TooLarge)
  }
}

///|
/// 一条完整的二进制消息。
pub fn Sink::binary(self : Sink, data : Bytes) -> Unit {
  let socket = self.0
  guard socket.state is Open else { return }
  if data.length() <= socket.max_message_bytes {
    socket.emit(Binary(data))
  } else {
    self.fail(TooLarge)
  }
}

///|
/// 正常关闭，平台上的连接已经结束或者正在自行结束。`code` 是对方给的，没有给时是
/// 1005。
pub fn Sink::closed(self : Sink, code : Int32, reason : String) -> Unit {
  let socket = self.0
  if socket.state is Connecting {
    socket.end(Failed(Unavailable))
  } else {
    socket.end(Closed(code~, reason~))
  }
}

///|
/// 连接失败或中断，平台上的连接已经结束。本端已经要求关闭时，对方不回应就断开也算
/// 正常关闭。
pub fn Sink::failed(self : Sink, error : WebSocketError) -> Unit {
  let socket = self.0
  if socket.state is Closing {
    let (code, reason) = socket.closing
    socket.end(Closed(code~, reason~))
  } else {
    socket.end(Failed(error))
  }
}

///|
/// 主动断开并失败，连接还在时用。
pub fn Sink::fail(self : Sink, error : WebSocketError) -> Unit {
  self.0.disconnect()
  self.failed(error)
}

///|
/// 在主线程上收取 C 实现经由消息流送来的事件（格式见 `transport.h`），交给本接收端。
pub fn Sink::listen(
  self : Sink,
  app : @ui.App,
  stream : @background.Stream,
) -> Unit {
  app.listen(
    stream,
    (bytes, _) => {
      let body = bytes[1:]
      match bytes[0] {
        0 =>
          self.opened(
            if body.is_empty() {
              None
            } else {
              Some(@utf8.decode_lossy(body))
            },
          )
        1 =>
          // 先按字节数检查，超出上限的不用解码
          if body.length() > self.0.max_message_bytes {
            self.fail(TooLarge)
          } else {
            let text = @utf8.decode(body) catch {
              _ => {
                self.fail(Unavailable)
                return
              }
            }
            self.text(text)
          }
        2 => self.binary(body.to_owned())
        _ =>
          self.closed(
            (body[0].to_int() << 8) | body[1].to_int(),
            @utf8.decode_lossy(body[2:]),
          )
      }
    },
    on_finished=(code, _) => self.finished(code),
  )
}

///|
/// C 实现的消息流已经结束，`code` 是结束码（与 `transport.h` 一致）：1000 以上是被拒绝的
/// 握手的状态码。之前已经交过 `closed` 或 `failed` 时没有效果。
pub fn Sink::finished(self : Sink, code : Int32) -> Unit {
  self.failed(
    match code {
      1 => InvalidRequest
      2 => Timeout
      4 => Tls
      5 => TooLarge
      6 => Canceled
      7 => Unsupported
      _ => if code >= 1000 { Rejected(code - 1000) } else { Unavailable }
    },
  )
}
