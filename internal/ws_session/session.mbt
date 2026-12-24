// 一条连接上的 WebSocket 协议（RFC 6455 的客户端一侧）：握手、拼接收到的帧、回应 ping 和
// 关闭。只处理字节，不做 I/O，收到的字节从哪里来、要发的帧送到哪里由调用方决定。帧的编解码和
// 握手的计算来自 `moonbitstack/moonhttp`。

///|
/// 协议处理的结果，依次交给 `Sink`。
priv enum Outcome {
  Opened(String?)
  Text(String)
  Binary(Bytes)
  /// 收到了对 ping 的回应
  Pong
  /// 对方关闭了连接，或者回应了本端的关闭
  Closed(Int32, String)
  Failed(@websocket.WebSocketError)
}

///|
priv enum Stage {
  /// 等握手的响应
  Shaking
  Talking
  /// 已经给出 `Closed` 或 `Failed`，之后收到的都丢掉
  Ended
}

///|
priv struct Session {
  key : String
  max_message_bytes : Int32
  reader : @ws.Reader
  /// 给出 `n` 个不可预测的字节
  random : (Int32) -> Bytes
  /// 发出一帧。参数是整帧、其中消息本身的字节数，以及要不要插到还没开始发的帧前面
  output : (Bytes, Int32, Bool) -> Unit
  /// 还不完整的响应头或帧
  partial : @buffer.Buffer
  /// `partial` 至少要有这么多字节才值得再解析一次
  mut needed : Int32
  mut stage : Stage
  /// 已经发过关闭帧，之后不能再发任何帧
  mut close_sent : Bool
}

///|
/// 握手响应头的上限（字节）和条数上限。
let head_limits : @http1.Limits = @http1.Limits::new(head=16384, fields=100)

///|
fn Session::new(
  max_message_bytes : Int32,
  random : (Int32) -> Bytes,
  output : (Bytes, Int32, Bool) -> Unit,
) -> Session {
  {
    key: @upgrade.key(random(16)),
    max_message_bytes,
    reader: @ws.Reader::new(limit=max_message_bytes),
    random,
    output,
    partial: @buffer.Buffer(capacity=0),
    needed: 0,
    stage: Shaking,
    close_sent: false,
  }
}

///|
/// 连上之后先发的握手请求。调用方没设置 User-Agent、`user_agent` 又非空时补上它。
fn Session::request(
  self : Session,
  handshake : @websocket.Handshake,
  user_agent : String,
) -> Bytes {
  let (host, path) = split_url(handshake.url)
  let named = user_agent.is_empty() ||
    handshake.headers
    .iter()
    .any(entry => @http_syntax.ascii_lower(entry.0) == "user-agent")
  @upgrade.request(
    host~,
    key=self.key,
    path~,
    protocols=handshake.protocols,
    extra=if named {
      handshake.headers
    } else {
      [("User-Agent", user_agent), ..handshake.headers]
    },
  )
}

///|
/// 校验过的网址拆成 `Host` 头的值和请求目标。
pub fn split_url(url : String) -> (String, String) {
  let start = url.find("://").unwrap_or(-3) + 3
  let rest = url[start:]
  let end = rest.find_by(c => c == '/' || c == '?').unwrap_or(rest.length())
  let target = rest[end:]
  (
    rest[:end].to_owned(),
    if target.has_prefix("/") {
      target.to_owned()
    } else {
      "/\{target}"
    },
  )
}

///|
/// 处理收到的一段字节，结果依次交给 `emit`。
fn Session::receive(
  self : Session,
  chunk : BytesView,
  emit : (Outcome) -> Unit,
) -> Unit {
  let mut data = chunk
  if !self.partial.is_empty() {
    self.partial.write_bytesview(chunk)
    if self.partial.length() < self.needed {
      return
    }
    data = self.partial.to_bytes()
    self.partial.reset()
  }
  while true {
    let used = match self.stage {
      Shaking => self.read_head(data, emit)
      Talking =>
        self.read_frame(data, emit) catch {
          error => {
            self.refuse(error, emit)
            return
          }
        }
      Ended => return
    }
    if used == 0 {
      break
    }
    data = data[used:]
  }
  self.partial.write_bytesview(data)
}

///|
/// 握手的响应。返回用掉的字节数，0 表示还没收全。
fn Session::read_head(
  self : Session,
  data : BytesView,
  emit : (Outcome) -> Unit,
) -> Int32 {
  let (response, used) = @http1.response(data, limits=head_limits) catch {
    Partial => {
      self.needed = 0
      return 0
    }
    _ => {
      self.fail(Unavailable, emit)
      return 0
    }
  }
  if response.status != 101 {
    self.fail(Rejected(response.status), emit)
    return 0
  }
  let headers = response.fields.map(field => field.ascii())
  let protocol = headers
    .iter()
    .find_first(entry => entry.0.to_lower() == "sec-websocket-protocol")
    .map(entry => entry.1)
  // 没有请求过任何扩展，服务器启用了就没法解读之后的帧
  let extended = headers
    .iter()
    .any(entry => entry.0.to_lower() == "sec-websocket-extensions")
  @upgrade.read_response(self.key, headers) catch {
    _ => {
      self.fail(Unavailable, emit)
      return 0
    }
  }
  if extended {
    self.fail(Unavailable, emit)
    return 0
  }
  self.stage = Talking
  emit(Opened(protocol))
  used
}

///|
/// 开头的一帧。返回用掉的字节数，0 表示还没收全。
fn Session::read_frame(
  self : Session,
  data : BytesView,
  emit : (Outcome) -> Unit,
) -> Int32 raise @ws.Refused {
  if data.length() >= 2 && (data[1] & 0x80) != 0 {
    raise Protocol("服务器的帧带了掩码")
  }
  // 长度超过上限时，读到帧头就会报错
  guard @ws.decode(data, client=false, limit=self.max_message_bytes)
    is Some((frame, used)) else {
    self.needed = frame_size(data)
    return 0
  }
  let step = self.reader.feed(frame)
  if step.reply is Some(reply) {
    self.send(reply, urgent=true)
  }
  match step.message {
    Some(Text(text)) => emit(Text(text))
    Some(Binary(data)) => emit(Binary(data))
    Some(Close(status~, reason~)) => {
      self.stage = Ended
      emit(Closed(status, @utf8.decode_lossy(reason)))
      return 0
    }
    None => if frame.opcode is Pong { emit(Pong) }
  }
  used
}

///|
/// 开头这一帧的总字节数，帧头不全时是能继续判断的最少字节数。服务器的帧没有掩码，长度已经由
/// `@ws.decode` 检查过。
fn frame_size(data : BytesView) -> Int32 {
  guard data.length() >= 2 else { return 2 }
  let short = data[1].to_int()
  let (head, wide) = match short {
    126 => (4, 2)
    127 => (10, 8)
    _ => return 2 + short
  }
  guard data.length() >= head else { return head }
  let mut size = 0
  for i in 0..<wide {
    size = (size << 8) | data[2 + i].to_int()
  }
  head + size
}

///|
/// 对方违反协议或消息太大：告诉对方原因后断开。
fn Session::refuse(
  self : Session,
  error : @ws.Refused,
  emit : (Outcome) -> Unit,
) -> Unit {
  self.close(error.status(), "")
  self.fail(if error is Exceeded(..) { TooLarge } else { Unavailable }, emit)
}

///|
fn Session::fail(
  self : Session,
  error : @websocket.WebSocketError,
  emit : (Outcome) -> Unit,
) -> Unit {
  self.stage = Ended
  emit(Failed(error))
}

///|
fn Session::send(
  self : Session,
  frame : @ws.Frame,
  urgent~ : Bool = false,
) -> Unit {
  guard !self.close_sent else { return }
  // 关闭帧要排在已经排队的消息之后
  let is_close = frame.opcode is Close
  self.close_sent = is_close
  let payload = if frame.opcode.is_control() {
    0
  } else {
    frame.payload.length()
  }
  (self.output)(
    frame.encode(mask=(self.random)(4)),
    payload,
    urgent && !is_close,
  )
}

///|
fn Session::close(self : Session, code : Int32, reason : String) -> Unit {
  self.send({ fin: true, opcode: Close, payload: @ws.close(code, reason~), })
}
