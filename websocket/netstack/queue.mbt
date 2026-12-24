///|
/// 一次交给系统的最多字节数。小帧合起来发，大帧分段发，关闭时才看得出还有进展。
const CHUNK : Int32 = 262144

///|
priv struct Frame {
  data : Bytes
  /// 还没发的消息字节数，不含帧头，控制帧是 0
  mut payload : Int32
  mut sent : Int32
}

///|
/// 等着发送的帧。
priv struct Queue {
  frames : Array[Frame]
}

///|
fn Queue::new() -> Queue {
  { frames: [], }
}

///|
fn Queue::is_empty(self : Queue) -> Bool {
  self.frames.is_empty()
}

///|
/// 排一帧。`urgent` 的帧插到还没开始发的帧前面。
fn Queue::push(
  self : Queue,
  data : Bytes,
  payload : Int32,
  urgent : Bool,
) -> Unit {
  let frame : Frame = { data, payload, sent: 0, }
  if !urgent {
    self.frames.push(frame)
  } else if self.frames is [first, ..] && first.sent > 0 {
    self.frames.insert(1, frame)
  } else {
    self.frames.insert(0, frame)
  }
}

///|
/// 取出接下来要发的一段，和其中消息本身的字节数。队列不能是空的。
fn Queue::take(self : Queue) -> (Bytes, Int32) {
  if self.frames is [{ data, payload, sent: 0, }] && data.length() <= CHUNK {
    self.frames.clear()
    return (data, payload)
  }
  let buffer = @buffer.Buffer(capacity=4096)
  let mut payload = 0
  let mut done = 0
  for frame in self.frames {
    let n = (CHUNK - buffer.length()).min(frame.data.length() - frame.sent)
    buffer.write_bytesview(frame.data[frame.sent:frame.sent + n])
    frame.sent += n
    let part = n.min(frame.payload)
    frame.payload -= part
    payload += part
    if frame.sent < frame.data.length() {
      break
    }
    done += 1
  }
  self.frames.drain(0, done) |> ignore
  (buffer.to_bytes(), payload)
}
