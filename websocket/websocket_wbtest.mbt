///|
/// 记下调用、不回应关闭的连接。
priv struct SilentLink {
  mut buffered : Int32
  calls : Array[String]
}

///|
impl Link for SilentLink with fn send_text(self, text) {
  self.calls.push(text)
  true
}

///|
impl Link for SilentLink with fn send_bytes(self, data) {
  self.calls.push("\{data.length()}")
  true
}

///|
impl Link for SilentLink with fn buffered(self) {
  self.buffered
}

///|
impl Link for SilentLink with fn close(self, code, reason) {
  self.calls.push("close \{code} \{reason}")
}

///|
impl Link for SilentLink with fn abort(self) {
  self.calls.push("abort")
}

///|
priv struct SilentTransport {
  link : SilentLink
  mut sink : Sink?
}

///|
impl Transport for SilentTransport with fn connect(self, _, sink) {
  self.sink = Some(sink)
  self.link
}

///|
impl Transport for SilentTransport with fn close(self) {
  self.link.calls.push("transport closed")
}

///|
/// 已经连上的连接，时钟由测试控制。
fn silent() -> (@ui.App, Ref[Double], WebSocket, Sink, SilentLink, Array[Event]) {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  let transport : SilentTransport = {
    link: { buffered: 0, calls: [], },
    sink: None,
  }
  let events = []
  let socket = Client::new(app, transport).connect(Request::new("ws://a/"), (
    _,
    event,
  ) => events.push(event))
  guard transport.sink is Some(sink) else { abort("没有发起连接") }
  sink.opened(None)
  events.clear()
  (app, now, socket, sink, transport.link, events)
}

///|
test "对方不回应关闭：5 秒后断开，按本端的码结束" {
  let (app, now, socket, sink, link, events) = silent()
  socket.close(code=4000, reason="走了")
  now.val = 4999.0
  app.poll_background() |> ignore
  assert_eq(events, [])
  now.val = 5000.0
  app.poll_background() |> ignore
  assert_eq(events, [Closed(code=4000, reason="走了")])
  assert_eq(link.calls, ["close 4000 走了", "abort"])
  sink.closed(1000, "")
  assert_eq(events.length(), 1)
}

///|
test "关闭时还在发数据：有进展就继续等，停住 5 秒才断开" {
  let (app, now, socket, _, link, events) = silent()
  link.buffered = 100
  socket.close()
  for step in 1..<4 {
    link.buffered = 100 - step * 10
    now.val = step.to_double() * 5000.0
    app.poll_background() |> ignore
    assert_eq(events, [])
  }
  now.val = 20000.0
  app.poll_background() |> ignore
  assert_eq(events, [Closed(code=1000, reason="")])
}

///|
test "关闭途中连接中断也算正常关闭；没有要求关闭时是失败" {
  let (_, _, socket, sink, _, events) = silent()
  socket.close(code=3000)
  sink.failed(Unavailable)
  assert_eq(events, [Closed(code=3000, reason="")])
  let (_, _, _, sink, link, events) = silent()
  sink.failed(Timeout)
  sink.failed(Unavailable)
  sink.text("之后")
  assert_eq(events, [Failed(Timeout)])
  // 平台已经结束，不用再断开
  assert_eq(link.calls, [])
}

///|
test "C 实现的结束码" {
  let cases : Array[(Int32, WebSocketError)] = [
    (0, Unavailable),
    (1, InvalidRequest),
    (2, Timeout),
    (3, Unavailable),
    (4, Tls),
    (5, TooLarge),
    (6, Canceled),
    (7, Unsupported),
    (1401, Rejected(401)),
  ]
  for entry in cases {
    let (_, _, _, sink, _, events) = silent()
    sink.finished(entry.0)
    assert_eq(events, [Failed(entry.1)])
  }
}
