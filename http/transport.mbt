// 收发请求的实现方（相当于 `package:http` 的 `BaseClient.send`）。实现方只管
// 把请求发出去、把响应以流的形式交给 `Sink`；校验、User-Agent、正文上限和总时限
// 都由 `Client` 负责。

///|
/// 平台网络栈。
pub(open) trait Transport {
  /// 发出请求，返回中止它的函数。结果交给 `sink`：`Sink::head` 交状态码和
  /// 响应头，`Sink::chunk` 交一段正文（可以在 `head` 之前），最后 `Sink::finish`。
  /// 只能在主线程上、`start` 返回之后调用 `sink`。中止之后不必再调用它。
  fn start(Self, Outgoing, Sink) -> () -> Unit
  /// 释放连接池。`Client::close` 调用，之前已经中止了所有进行中的请求。
  fn close(Self) -> Unit
}

///|
/// 校验过的请求：交给 `Transport` 发送。`headers` 已经补上 User-Agent（调用方
/// 没设置时）和 `Accept-Encoding: identity`，名字都是 token，值都是可见 ASCII。
pub struct Outgoing {
  url : String
  verb : String
  headers : Array[(String, String)]
  body : Bytes
  timeout_ms : Int32
  max_bytes : Int32
  follow_redirects : Bool
}

///|
/// POST、PUT、PATCH 即使正文为空也要发送 0 字节正文（带 `Content-Length: 0`），
/// 其他方法只在有正文时发送。
pub fn Outgoing::sends_body(self : Outgoing) -> Bool {
  !self.body.is_empty() ||
  self.verb == "POST" ||
  self.verb == "PUT" ||
  self.verb == "PATCH"
}

///|
/// 请求头编码成 `名字\0值\0名字\0值\0`，给 C 实现用。名字和值都不含 NUL。
pub fn Outgoing::header_block(self : Outgoing) -> Bytes {
  let buf = @buffer.Buffer(capacity=64)
  for entry in self.headers {
    buf.write_string_utf8(entry.0)
    buf.write_byte(0)
    buf.write_string_utf8(entry.1)
    buf.write_byte(0)
  }
  buf.to_bytes()
}

///|
/// 以 0 结尾的 UTF-8，给 C 实现用。
pub fn c_string(s : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=s.length() + 1)
  buf.write_string_utf8(s)
  buf.write_byte(0)
  buf.to_bytes()
}

///|
/// 一次请求的响应接收端，由 `Client` 创建。
struct Sink {
  max_bytes : Int32
  mut status : Int32?
  mut headers : Array[(String, String)]
  body : @buffer.Buffer
  mut received : Int32
  mut done : Bool
  /// 交付结果；`Client` 在这里停止计时、中止传输
  deliver : (Result[Response, HttpError]) -> Unit
}

///|
fn Sink::new(
  max_bytes : Int32,
  deliver : (Result[Response, HttpError]) -> Unit,
) -> Sink {
  {
    max_bytes,
    status: None,
    headers: [],
    body: @buffer.Buffer(capacity=0),
    received: 0,
    done: false,
    deliver,
  }
}

///|
fn Sink::fail(self : Sink, error : HttpError) -> Unit {
  guard !self.done else { return }
  self.done = true
  (self.deliver)(Err(error))
}

///|
/// 状态码和响应头。跟随重定向时只交最后一个响应的。
pub fn Sink::head(
  self : Sink,
  status : Int32,
  headers : Array[(String, String)],
) -> Unit {
  self.status = Some(status)
  self.headers = headers
}

///|
/// 一段正文。累计超过 `max_bytes` 时结果是 `TooLarge`，`Client` 随即中止传输。
pub fn Sink::chunk(self : Sink, data : BytesView) -> Unit {
  guard !self.done else { return }
  self.received += data.length()
  if self.received > self.max_bytes {
    self.fail(TooLarge)
    return
  }
  self.body.write_bytesview(data)
}

///|
/// 传输结束。成功时必须已经交过 `head`。
pub fn Sink::finish(self : Sink, result : Result[Unit, HttpError]) -> Unit {
  guard !self.done else { return }
  match (result, self.status) {
    (Ok(_), Some(status)) => {
      self.done = true
      (self.deliver)(
        Ok({ status, headers: self.headers, body: self.body.to_bytes(), }),
      )
    }
    (Ok(_), None) => self.fail(Unavailable)
    (Err(error), _) => self.fail(error)
  }
}

///|
/// 在主线程上收取 C 实现经由消息流送来的响应（各端共用的格式，见
/// `transport.h`），交给本接收端。
pub fn Sink::listen(
  self : Sink,
  app : @ui.App,
  stream : @background.Stream,
) -> Unit {
  app.listen(
    stream,
    (bytes, _) => {
      guard !self.done && bytes.length() > 0 else { return }
      if bytes[0] == 0 {
        match decode_head(bytes) {
          Some((status, headers)) => self.head(status, headers)
          None => self.fail(Unavailable)
        }
      } else {
        self.chunk(bytes[1:])
      }
    },
    on_finished=(code, _) => {
      self.finish(if code == 0 { Ok(()) } else { Err(error_of_code(code)) })
    },
  )
}

///|
fn read_u32(bytes : Bytes, at : Int32) -> Int32 {
  (bytes[at].to_int() << 24) |
  (bytes[at + 1].to_int() << 16) |
  (bytes[at + 2].to_int() << 8) |
  bytes[at + 3].to_int()
}

///|
/// 状态码和响应头：标记 0、大端 u32 状态码、u32 头的条数、每个头各自是 u32
/// 长度加名字和 u32 长度加值。格式不对时返回 `None`。名字和值按 UTF-8 解码，
/// 不合法的字节换成 U+FFFD。
fn decode_head(bytes : Bytes) -> (Int32, Array[(String, String)])? {
  let len = bytes.length()
  guard len >= 9 else { return None }
  let status = read_u32(bytes, 1)
  let count = read_u32(bytes, 5)
  guard count >= 0 else { return None }
  let mut at = 9
  let headers = []
  let field = () => {
    guard at + 4 <= len else { return None }
    let n = read_u32(bytes, at)
    guard n >= 0 && n <= len - at - 4 else { return None }
    let text = @utf8.decode_lossy(bytes[at + 4:at + 4 + n])
    at += 4 + n
    Some(text)
  }
  for _ in 0..<count {
    guard field() is Some(name) && field() is Some(value) else { return None }
    headers.push((name, value))
  }
  guard at == len else { return None }
  Some((status, headers))
}

///|
/// 消息流的结束码：0 成功，其余是失败的种类（与 `transport.h` 一致）。
fn error_of_code(code : Int32) -> HttpError {
  match code {
    1 => InvalidRequest
    2 => Timeout
    4 => Tls
    5 => TooLarge
    6 => Canceled
    _ => Unavailable
  }
}
