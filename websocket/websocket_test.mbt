///|
/// 时钟由测试控制的应用。
fn clocked() -> (@ui.App, Ref[Double]) {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  (app, now)
}

///|
/// 交付所有到点的事。
fn settle(app : @ui.App) -> Unit {
  while app.poll_background() > 0 {

  }
}

///|
/// 接受所有连接、把对方记在 `peers` 里的客户端。
fn accepting(
  app : @ui.App,
  peers : Array[@websocket.MockPeer],
) -> @websocket.Client {
  @websocket.Client::mock(app, peer => {
    peers.push(peer)
    peer.accept()
  })
}

///|
let url = "wss://example.com/chat"

///|
test "连接、收发、对方关闭：事件的次序和状态" {
  let app = @ui.App::new()
  let log = []
  let urls = []
  let client = @websocket.Client::mock(app, peer => {
    urls.push(peer.handshake.url)
    peer.accept(protocol="b")
    peer.on_message(message => {
      match message {
        Text(text) => peer.send_text("echo " + text)
        Binary(data) => {
          peer.send_bytes(data)
          peer.close(code=4000, reason="完")
        }
      }
    })
  })
  let sent = []
  let socket = client.connect(
    @websocket.Request::new(url + "#x", protocols=["a", "b"]),
    (socket, event) => {
      log.push((socket.state(), event))
      if event is Connected(..) {
        sent.push(socket.send_text("你好"))
        sent.push(socket.send_bytes(b"\x00\xff"))
      }
    },
  )
  assert_eq(log, [])
  assert_eq(socket.state(), Connecting)
  assert_false(socket.send_text("还没连上"))
  settle(app)
  assert_eq(log, [
    (Open, Connected(protocol=Some("b"))),
    (Open, Text("echo 你好")),
    (Open, Binary(b"\x00\xff")),
    (Closed, Closed(code=4000, reason="完")),
  ])
  assert_eq(urls, [url])
  assert_eq(sent, [true, true])
  assert_false(socket.send_text("已经关闭"))
  assert_eq(app.pending_work(), { background: 0, timers: 0, streams: 0, })
}

///|
test "参数不合法：不发起连接，稍后得到一次 InvalidRequest" {
  let app = @ui.App::new()
  let client = @websocket.Client::mock(app, _ => abort("不应该连接"))
  let cases = [
    @websocket.Request::new("https://example.com/"),
    @websocket.Request::new("ws://user@example.com/"),
    @websocket.Request::new("ws://例子.com/"),
    @websocket.Request::new(url, headers=[("Sec-WebSocket-Protocol", "a")]),
    @websocket.Request::new(url, headers=[("sec-websocket-key", "a")]),
    @websocket.Request::new(url, headers=[("Host", "a")]),
    @websocket.Request::new(url, headers=[("X-A", "a\r\nX-B: b")]),
    @websocket.Request::new(url, protocols=["a b"]),
    @websocket.Request::new(url, protocols=[""]),
    @websocket.Request::new(url, protocols=["a", "b", "a"]),
    @websocket.Request::new(url, connect_timeout_ms=0),
    @websocket.Request::new(url, max_message_bytes=-1),
    @websocket.Request::new(url, ping_interval_ms=-1),
  ]
  for bad in cases {
    let events = []
    client.connect(bad, (_, event) => events.push(event)) |> ignore
    assert_eq(events, [])
    settle(app)
    assert_eq(events, [Failed(InvalidRequest)])
  }
}

///|
test "User-Agent：没有设置时补上，设置了就不动" {
  let app = @ui.App::new()
  let seen = []
  let client = @websocket.Client::mock(
    app,
    peer => seen.push(peer.handshake.headers),
    user_agent="app/1",
  )
  for headers in [[("X-A", "1")], [("user-agent", "mine")]] {
    let socket = client.connect(@websocket.Request::new(url, headers~), (_, _) => {
      ()
    })
    settle(app)
    socket.cancel()
  }
  assert_eq(seen, [
    [("User-Agent", "app/1"), ("X-A", "1")],
    [("user-agent", "mine")],
  ])
}

///|
test "握手被拒绝、服务器选了没请求过的子协议" {
  let app = @ui.App::new()
  let peers = []
  let client = @websocket.Client::mock(app, peer => {
    peers.push(peer)
    if peers.length() == 1 {
      peer.fail(Rejected(401))
    } else {
      peer.accept(protocol="other")
      peer.send_text("不会收到")
    }
  })
  for
    expected in ([Rejected(401), Unavailable] : Array[@websocket.WebSocketError]) {
    let events = []
    client.connect(@websocket.Request::new(url, protocols=["chat"]), (_, event) => {
      events.push(event)
    })
    |> ignore
    settle(app)
    assert_eq(events, [Failed(expected)])
  }
  assert_true(peers[1].aborted)
}

///|
test "连接超时：断开并失败；连上之后不再计时" {
  let (app, now) = clocked()
  let peers = []
  let client = @websocket.Client::mock(app, peer => {
    peers.push(peer)
    if peers.length() == 2 {
      peer.accept()
    }
  })
  let events = []
  let request = @websocket.Request::new(url, connect_timeout_ms=1000)
  client.connect(request, (_, event) => events.push(event)) |> ignore
  settle(app)
  now.val = 999.0
  settle(app)
  assert_eq(events, [])
  now.val = 1000.0
  settle(app)
  assert_eq(events, [Failed(Timeout)])
  assert_true(peers[0].aborted)
  events.clear()
  let socket = client.connect(request, (_, event) => events.push(event))
  settle(app)
  now.val = 100000.0
  settle(app)
  assert_eq(events, [Connected(protocol=None)])
  assert_eq(socket.state(), Open)
}

///|
test "连接中关闭：放弃连接，不在 close 里回调，只有一次 Closed" {
  let app = @ui.App::new()
  let peers = []
  let client = @websocket.Client::mock(app, peer => peers.push(peer))
  let events = []
  let socket = client.connect(@websocket.Request::new(url), (_, event) => {
    events.push(event)
  })
  settle(app)
  // 接受已经在路上
  peers[0].accept()
  socket.close(code=3000, reason="算了")
  assert_eq(events, [])
  assert_true(peers[0].aborted)
  settle(app)
  assert_eq(events, [Closed(code=3000, reason="算了")])
  socket.close()
  settle(app)
  assert_eq(events.length(), 1)
}

///|
test "本端关闭之后：不能再发送，不再有消息，只有一次 Closed" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let events = []
  let socket = client.connect(@websocket.Request::new(url), (_, event) => {
    events.push(event)
  })
  settle(app)
  events.clear()
  // 在路上的消息
  peers[0].send_text("一")
  socket.close(reason="再见")
  assert_eq(socket.state(), Closing)
  assert_false(socket.send_text("二"))
  peers[0].send_text("三")
  peers[0].close(code=1001)
  settle(app)
  assert_eq(events, [Closed(code=1000, reason="再见")])
  assert_eq(peers[0].closed, Some((1000, "再见")))
  assert_eq(peers[0].received, [])
}

///|
test "关闭原因超过 123 字节时在字符边界截断" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let socket = client.connect(@websocket.Request::new(url), (_, _) => ())
  settle(app)
  socket.close(reason="a" + "汉".repeat(50))
  guard peers[0].closed is Some((_, reason)) else { fail("没有关闭") }
  // 1 + 40 * 3 = 121，再加一个字就超过了
  assert_eq(reason, "a" + "汉".repeat(40))
}

///|
test "panic 关闭码不在允许的范围" {
  let app = @ui.App::new()
  let client = accepting(app, [])
  client.connect(@websocket.Request::new(url), (_, _) => ()).close(code=1001)
}

///|
test "取消：立即断开，之后没有任何事件，在回调里取消也一样" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let events = []
  let socket = client.connect(@websocket.Request::new(url), (socket, event) => {
    events.push(event)
    if event is Text("停") {
      socket.cancel()
    }
  })
  settle(app)
  peers[0].send_text("停")
  peers[0].send_text("之后")
  peers[0].close()
  settle(app)
  assert_eq(events, [Connected(protocol=None), Text("停")])
  assert_true(peers[0].aborted)
  assert_eq(socket.state(), Closed)
  assert_eq(app.pending_work(), { background: 0, timers: 0, streams: 0, })
}

///|
test "超过最大消息：按 UTF-8 字节数计，正好等于上限可以" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let events = []
  client.connect(@websocket.Request::new(url, max_message_bytes=6), (_, event) => {
    events.push(event)
  })
  |> ignore
  settle(app)
  peers[0].send_text("汉字")
  peers[0].send_bytes(b"123456")
  peers[0].send_text("汉字a")
  peers[0].send_text("之后")
  settle(app)
  assert_eq(events[1:].to_owned(), [
    Text("汉字"),
    Binary(b"123456"),
    Failed(TooLarge),
  ])
  assert_true(peers[0].aborted)
}

///|
test "未发完的数据加上新消息超过上限时不发送" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let socket = client.connect(@websocket.Request::new(url), (_, _) => ())
  settle(app)
  peers[0].set_buffered(@websocket.MAX_BUFFERED_BYTES - 6)
  assert_eq(socket.buffered_bytes(), @websocket.MAX_BUFFERED_BYTES - 6)
  assert_false(socket.send_text("汉字a"))
  assert_false(socket.send_bytes(b"1234567"))
  assert_true(socket.send_text("汉字"))
  assert_true(socket.send_bytes(b"123456"))
  assert_eq(peers[0].received, [Text("汉字"), Binary(b"123456")])
}

///|
test "关闭客户端：断开所有连接，不再回调，之后的连接得到 Canceled" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let events = []
  for _ in 0..<2 {
    client.connect(@websocket.Request::new(url), (_, event) => {
      events.push(event)
    })
    |> ignore
  }
  settle(app)
  events.clear()
  client.close()
  client.close()
  settle(app)
  assert_eq(events, [])
  assert_true(peers.iter().all(peer => peer.aborted))
  client.connect(@websocket.Request::new(url), (_, event) => events.push(event))
  |> ignore
  assert_eq(events, [])
  settle(app)
  assert_eq(events, [Failed(Canceled)])
}

///|
/// 收到的事件记在状态里的实体。
priv struct Feed {
  events : Array[@websocket.Event]
}

///|
test "connect_in：回调在实体的更新中，释放时断开，不再回调" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let seen = []
  let feed = app.new_entity(cx => {
    client.connect_in(cx, @websocket.Request::new(url), (
      feed : Feed,
      _,
      event,
      cx,
    ) => {
      feed.events.push(event)
      seen.push(event)
      cx.notify()
    })
    |> ignore
    { events: [], }
  })
  settle(app)
  peers[0].send_text("一")
  settle(app)
  assert_eq(feed.read(app).events, [Connected(protocol=None), Text("一")])
  peers[0].send_text("二")
  app.release(feed)
  settle(app)
  assert_eq(seen.length(), 2)
  assert_true(peers[0].aborted)
}

///|
test "connect_in：同一实体反复重连后再释放，只断开还在的那条" {
  let app = @ui.App::new()
  let peers = []
  let client = accepting(app, peers)
  let feed = app.new_entity(_ => Feed::{ events: [], })
  for i in 0..<5 {
    feed.update(app, (_, cx) => {
      client.connect_in(cx, @websocket.Request::new(url), (feed, _, event, _) => {
        feed.events.push(event)
      })
      |> ignore
    })
    settle(app)
    if i < 4 {
      peers[i].close()
      settle(app)
    }
  }
  assert_eq(feed.read(app).events.length(), 9)
  app.release(feed)
  settle(app)
  assert_eq(peers.map(peer => peer.aborted), [false, false, false, false, true])
}
