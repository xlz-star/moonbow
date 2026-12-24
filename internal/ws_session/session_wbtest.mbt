///|
/// 对着一个会话扮演服务器：记下它给出的结果和发出的帧。
priv struct Harness {
  session : Session
  outcomes : Array[String]
  /// 解码后的帧，`!` 表示要求插到前面
  sent : Array[String]
}

///|
fn Harness::new(max~ : Int32 = 1000) -> Harness {
  let sent = []
  let session = Session::new(
    max,
    len => Bytes::makei(len, i => (i * 37 + 11).to_byte()),
    (bytes, payload, urgent) => {
      // `client` 默认为真：没有掩码的帧会在这里报错
      let frame = @ws.decode(bytes) catch { error => abort(error.to_string()) }
      guard frame is Some((frame, used)) && used == bytes.length() else {
        abort("发出的不是一整帧")
      }
      let size = if frame.opcode.is_control() {
        0
      } else {
        frame.payload.length()
      }
      guard payload == size else { abort("消息字节数不对") }
      let text = match frame.opcode {
        Close =>
          "Close \{@ws.status(frame.payload)} \{@utf8.decode_lossy(@ws.reason(frame.payload))}"
        opcode =>
          "\{@debug.to_string(opcode)} \{@utf8.decode_lossy(frame.payload)}"
      }
      sent.push((if urgent { "!" } else { "" }) + text)
    },
  )
  { session, outcomes: [], sent, }
}

///|
fn Harness::feed(self : Harness, bytes : BytesView) -> Unit {
  self.session.receive(bytes, outcome => {
    self.outcomes.push(
      match outcome {
        Opened(protocol) => "opened \{protocol.unwrap_or("-")}"
        Text(text) => "text \{text}"
        Binary(data) => "binary \{data.length()}"
        Pong => "pong"
        Closed(code, reason) => "closed \{code} \{reason}"
        Failed(error) => "failed \{@debug.to_string(error)}"
      },
    )
  })
}

///|
/// 握手完成之后的会话。
fn opened(max~ : Int32 = 1000) -> Harness {
  let h = Harness::new(max~)
  h.feed(@upgrade.response(h.session.key))
  h.outcomes.clear()
  h
}

///|
/// 服务器发出的一帧，没有掩码。
fn frame(opcode : @ws.Opcode, payload : Bytes, fin~ : Bool = true) -> Bytes {
  @ws.Frame::{ fin, opcode, payload, }.encode()
}

///|
test "网址拆成 Host 和请求目标" {
  assert_eq(split_url("ws://a.com"), ("a.com", "/"))
  assert_eq(split_url("wss://a.com:8443/x/y?q=1"), ("a.com:8443", "/x/y?q=1"))
  assert_eq(split_url("ws://a.com?q=/1"), ("a.com", "/?q=/1"))
  assert_eq(split_url("ws://[::1]:80/"), ("[::1]:80", "/"))
}

///|
test "握手：逐字节到达、后面紧跟着消息都能处理" {
  let whole = @buffer.Buffer()
  let h = Harness::new()
  whole.write_bytesview(@upgrade.response(h.session.key, protocol="chat"))
  whole.write_bytesview(frame(Text, @utf8.encode("你好")))
  whole.write_bytesview(frame(Binary, Bytes::make(300, b'x')))
  let bytes = whole.to_bytes()
  for i in 0..<bytes.length() {
    h.feed(bytes[i:i + 1])
  }
  assert_eq(h.outcomes, ["opened chat", "text 你好", "binary 300"])
  let h = Harness::new()
  // 随机数固定，两个会话的 key 相同
  h.feed(bytes)
  assert_eq(h.outcomes, ["opened chat", "text 你好", "binary 300"])
}

///|
test "握手：拒绝、证明不对、启用了没请求过的扩展、响应头过大都失败，之后不再处理" {
  let cases : Array[((String) -> Bytes, String)] = [
    (
      _ => b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 2\r\n\r\n{}",
      "failed Rejected(401)",
    ),
    (_ => @upgrade.response("另一个 key"), "failed Unavailable"),
    (
      key => {
        @upgrade.response(key, extra=[
          ("Sec-WebSocket-Extensions", "permessage-deflate"),
        ])
      },
      "failed Unavailable",
    ),
    (_ => b"SSH-2.0-OpenSSH_9.9\r\n\r\n", "failed Unavailable"),
    (_ => Bytes::make(20000, b'a'), "failed Unavailable"),
  ]
  for entry in cases {
    let h = Harness::new()
    h.feed((entry.0)(h.session.key))
    h.feed(frame(Text, b"late"))
    assert_eq(h.outcomes, [entry.1])
    assert_eq(h.sent, [])
  }
}

///|
test "分片合成一条消息，中间的 ping 立即回应" {
  let h = opened()
  let data = @utf8.encode("分片的消息")
  h.feed(frame(Text, data[:4].to_owned(), fin=false))
  h.feed(frame(Ping, b"hi"))
  h.feed(frame(Continuation, data[4:10].to_owned(), fin=false))
  h.feed(frame(Continuation, data[10:].to_owned()))
  h.feed(frame(Pong, b""))
  assert_eq(h.outcomes, ["text 分片的消息", "pong"])
  assert_eq(h.sent, ["!Pong hi"])
}

///|
test "过大的消息：读到帧头就拒绝，分片累计超过也拒绝，用 1009 关闭" {
  let h = opened()
  // 声明 4 GB，没有内容
  h.feed(b"\x82\x7f\x00\x00\x00\x00\xee\x6b\x28\x00")
  h.feed(Bytes::make(100, b'x'))
  assert_eq(h.outcomes, ["failed TooLarge"])
  assert_eq(h.sent, ["Close 1009 "])
  let h = opened()
  h.feed(frame(Binary, Bytes::make(1000, b'x')))
  h.feed(frame(Binary, Bytes::make(600, b'x'), fin=false))
  h.feed(frame(Continuation, Bytes::make(401, b'x')))
  assert_eq(h.outcomes, ["binary 1000", "failed TooLarge"])
  assert_eq(h.sent, ["Close 1009 "])
}

///|
test "违反协议的帧：按规定的码关闭并失败" {
  let cases = [
    (frame(Text, b"a\xff"), "Close 1007 "),
    // 服务器的帧不能有掩码，保留位和操作码不能乱用
    (
      @ws.Frame::{ fin: true, opcode: Text, payload: b"a", }.encode(
        mask=b"abcd",
      ),
      "Close 1002 ",
    ),
    (b"\xc1\x01a", "Close 1002 "),
    (b"\x83\x00", "Close 1002 "),
    (frame(Continuation, b"a"), "Close 1002 "),
    (frame(Close, @ws.close(1005)), "Close 1002 "),
  ]
  for entry in cases {
    let h = opened()
    h.feed(entry.0)
    assert_eq(h.outcomes, ["failed Unavailable"])
    assert_eq(h.sent, [entry.1])
  }
}

///|
test "对方关闭：回应同样的码，之后收到和要发的都丢掉" {
  let h = opened()
  h.session.send({ fin: true, opcode: Text, payload: b"before", })
  h.feed(frame(Close, @ws.close(4001, reason="再见")))
  h.feed(frame(Text, b"late"))
  h.session.send({ fin: true, opcode: Text, payload: b"after", })
  h.session.close(1000, "")
  assert_eq(h.outcomes, ["closed 4001 再见"])
  // 关闭帧排在已经排队的消息之后，不插队
  assert_eq(h.sent, ["Text before", "Close 4001 "])
  let h = opened()
  h.feed(frame(Close, b""))
  assert_eq(h.outcomes, ["closed 1005 "])
  assert_eq(h.sent, ["Close 1005 "])
}

///|
test "本端关闭：对方回应后结束，不再发第二个关闭帧" {
  let h = opened()
  h.session.close(3000, "走了")
  h.session.close(1000, "")
  h.feed(frame(Ping, b""))
  h.feed(frame(Close, @ws.close(3000)))
  assert_eq(h.outcomes, ["closed 3000 "])
  assert_eq(h.sent, ["Close 3000 走了"])
}
