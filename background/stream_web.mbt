///|
/// 消息流：宿主代码（例如 WebSocket 的回调）不断送出消息，在主线程上按顺序
/// 取走。浏览器里生产者和消费者在同一个线程，没有等待。
struct Stream {
  messages : Array[Bytes]
  mut head : Int32
  mut finished : Int32?
}

///|
/// 一项消息或结束。
#derive(Eq, Debug)
pub(all) enum StreamEvent {
  /// 一条消息
  Message(Bytes)
  /// 生产者已结束，消息也取完了，带上生产者给的结束码；之后一直返回它
  Finished(Int32)
}

///|
pub fn Stream::new() -> Stream {
  { messages: [], head: 0, finished: None, }
}

///|
/// 推送一条消息。流结束之后推送的消息被丢弃。
pub fn Stream::push(self : Stream, message : Bytes) -> Unit {
  if self.finished is None {
    self.messages.push(message)
  }
}

///|
/// 生产者结束：消息取完后收到结束和 `code`。
pub fn Stream::finish(self : Stream, code : Int32) -> Unit {
  if self.finished is None {
    self.finished = Some(code)
  }
}

///|
/// 取下一项，暂时没有时返回 `None`，不等待。
pub fn Stream::try_recv(self : Stream) -> StreamEvent? {
  if self.head < self.messages.length() {
    let message = self.messages[self.head]
    self.head += 1
    if self.head == self.messages.length() {
      self.messages.clear()
      self.head = 0
    }
    return Some(Message(message))
  }
  match self.finished {
    Some(code) => Some(Finished(code))
    None => None
  }
}

///|
/// 取下一项。浏览器的主线程不能阻塞，流里没有东西时直接中止。
pub fn Stream::wait_recv(self : Stream) -> StreamEvent {
  match self.try_recv() {
    Some(event) => event
    None =>
      abort("浏览器里不能阻塞等待消息流，请用 App::listen")
  }
}

///|
/// 等到有消息可取、或者流已结束。浏览器里不能等待，没有东西时直接中止。
pub fn Stream::wait_ready(self : Stream) -> Unit {
  if self.head >= self.messages.length() && self.finished is None {
    abort("浏览器里不能阻塞等待消息流，请用 App::listen")
  }
}
