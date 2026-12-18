///|
fn valid(request : Request) -> Bool {
  prepare(request, "") is Some(_)
}

///|
test "URL 只接受 http 和 https，拒绝用户信息、空白和非 ASCII，去掉片段" {
  assert_eq(check_url("https://example.com"), Some("https://example.com"))
  assert_eq(
    check_url("HTTPS://Example.com:8443/a/b?q=1#frag"),
    Some("https://Example.com:8443/a/b?q=1"),
  )
  assert_eq(
    check_url("http://127.0.0.1:8787/x"),
    Some("http://127.0.0.1:8787/x"),
  )
  assert_eq(check_url("http://[::1]:80/"), Some("http://[::1]:80/"))
  assert_eq(check_url("http://[::1]"), Some("http://[::1]"))
  assert_eq(check_url("ftp://example.com"), None)
  assert_eq(check_url("file:///etc/passwd"), None)
  assert_eq(check_url("https://user:pw@example.com/"), None)
  assert_eq(check_url("https://@example.com/"), None)
  assert_eq(check_url("https://example.com/a b"), None)
  assert_eq(check_url("https://例子.com/"), None)
  assert_eq(check_url("https://example.com\\@evil.com/"), None)
  assert_eq(check_url("https://"), None)
  assert_eq(check_url("https://:443/"), None)
  assert_eq(check_url("https://example.com:/"), None)
  assert_eq(check_url("https://example.com:65536/"), None)
  assert_eq(check_url("https://example.com:0/"), None)
  assert_eq(check_url("http://[::1]x/"), None)
  assert_eq(check_url("example.com"), None)
}

///|
test "方法、正文和参数" {
  let url = "https://example.com/"
  for verb in ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"] {
    assert_true(valid(Request::new(url, verb~)))
  }
  assert_false(valid(Request::new(url, verb="get")))
  assert_false(valid(Request::new(url, verb="OPTIONS")))
  assert_false(valid(Request::new(url, verb="GET", body=b"x")))
  assert_false(valid(Request::new(url, verb="HEAD", body=b"x")))
  assert_true(valid(Request::new(url, verb="DELETE", body=b"{}")))
  assert_false(valid(Request::new(url, timeout_ms=0)))
  assert_false(valid(Request::new(url, max_bytes=-1)))
  assert_true(valid(Request::new(url, max_bytes=0)))
}

///|
test "请求头：名字是 token，值不含控制字符和非 ASCII，传输层的头不能设置" {
  let with_header = (name : String, value : String) => {
    valid(Request::new("https://example.com/", headers=[(name, value)]))
  }
  assert_true(with_header("X-Token", "a b\tc"))
  assert_true(with_header("Cookie", "a=1; b=2"))
  assert_true(with_header("X-Empty", ""))
  assert_false(with_header("", "x"))
  assert_false(with_header("Bad Name", "x"))
  assert_false(with_header("Bad:Name", "x"))
  assert_false(with_header("X-A", "line\r\nInjected: 1"))
  assert_false(with_header("X-A", "a\nb"))
  assert_false(with_header("X-A", "a\u0000b"))
  assert_false(with_header("X-A", "中文"))
  for
    name in [
      "Host", "content-length", "Transfer-Encoding", "Connection", "Keep-Alive",
      "Upgrade", "TE", "Trailer", "Expect", "Accept-Encoding", "Proxy-Authorization",
      "proxy-connection",
    ] {
    assert_false(with_header(name, "x"))
  }
}

///|
test "调用方没设置时才补 User-Agent，最后补不压缩的正文编码" {
  guard prepare(
      Request::new("https://example.com/", headers=[("X-A", "1"), ("X-A", "2")]),
      "App/1.0 (macOS 15.2)",
    )
    is Some(outgoing) else {
    fail("请求应当合法")
  }
  assert_eq(outgoing.headers, [
    ("User-Agent", "App/1.0 (macOS 15.2)"),
    ("X-A", "1"),
    ("X-A", "2"),
    ("Accept-Encoding", "identity"),
  ])
  guard prepare(
      Request::new("https://example.com/", headers=[("user-agent", "Mine/2")]),
      "App/1.0",
    )
    is Some(custom) else {
    fail("请求应当合法")
  }
  assert_eq(custom.headers, [
    ("user-agent", "Mine/2"),
    ("Accept-Encoding", "identity"),
  ])
  guard prepare(Request::new("https://example.com/"), "") is Some(bare) else {
    fail("请求应当合法")
  }
  assert_eq(bare.headers, [("Accept-Encoding", "identity")])
}

///|
test "哪些方法要发送正文" {
  let sends = (verb : String, body : Bytes) => {
    guard prepare(Request::new("https://a/", verb~, body~), "") is Some(o) else {
      fail("请求应当合法")
    }
    o.sends_body()
  }
  assert_false(sends("GET", b""))
  assert_false(sends("HEAD", b""))
  assert_false(sends("DELETE", b""))
  assert_true(sends("DELETE", b"{}"))
  assert_true(sends("POST", b""))
  assert_true(sends("PUT", b""))
  assert_true(sends("PATCH", b""))
}

///|
test "默认 User-Agent 只保留可见 ASCII" {
  assert_eq(
    {
      name: "AnyVeil",
      id: "com.anyveil.app",
      version: "1.2.3",
      os: "Android",
      os_version: "15",
    }.user_agent(),
    "AnyVeil/1.2.3 (Android 15)",
  )
  // 显示名没有可用字符时用包名；括号、反斜杠和非 ASCII 去掉
  assert_eq(
    {
      name: "任意 门",
      id: "dev.gpui.demo",
      version: "",
      os: "HarmonyOS",
      os_version: "5.0.1 (Beta)\\",
    }.user_agent(),
    "dev.gpui.demo/0 (HarmonyOS 5.0.1 Beta)",
  )
  assert_eq(
    AppInfo::{
      name: "My App",
      id: "",
      version: "2.0 beta",
      os: "",
      os_version: "",
    }.user_agent(),
    "MyApp/2.0beta",
  )
  assert_eq(
    AppInfo::{
      name: "",
      id: "",
      version: "1",
      os: "Linux",
      os_version: "6.8.0",
    }.user_agent(),
    "app/1 (Linux 6.8.0)",
  )
}

///|
test "平台信息按 NUL 分隔，缺的字段为空" {
  let info = AppInfo::decode(b"Moonbow\x00dev.gpui\x001.0\x00macOS\x0015.2")
  assert_eq(info.name, "Moonbow")
  assert_eq(info.id, "dev.gpui")
  assert_eq(info.version, "1.0")
  assert_eq(info.os, "macOS")
  assert_eq(info.os_version, "15.2")
  let short = AppInfo::decode(b"x")
  assert_eq(short.name, "x")
  assert_eq(short.os_version, "")
}

///|
/// C 实现送来的状态码和响应头消息（见 transport.h）。
fn wire_head(status : Int32, headers : Array[(String, String)]) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_byte(0)
  buf.write_int_be(status)
  buf.write_int_be(headers.length())
  for entry in headers {
    let name = @utf8.encode(entry.0)
    let value = @utf8.encode(entry.1)
    buf.write_int_be(name.length())
    buf.write_bytesview(name)
    buf.write_int_be(value.length())
    buf.write_bytesview(value)
  }
  buf.to_bytes()
}

///|
test "解码响应头消息：保留同名头的顺序，格式不对时拒绝" {
  let headers = [
    ("Set-Cookie", "a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT"),
    ("Content-Type", "application/json"),
    ("set-cookie", "b=2"),
    ("X-Empty", ""),
  ]
  assert_eq(decode_head(wire_head(302, headers)), Some((302, headers)))
  assert_eq(decode_head(wire_head(204, [])), Some((204, [])))
  let full = wire_head(200, [("A", "b")])
  // 截断、多出字节、长度越界都不解码
  assert_eq(decode_head(full[:full.length() - 1].to_owned()), None)
  assert_eq(decode_head(full + b"x"), None)
  assert_eq(decode_head(b"\x00\x00\x00\x00"), None)
  assert_eq(
    decode_head(b"\x00\x00\x00\x00\xC8\x00\x00\x00\x01\x00\x00\x00\x09ab"),
    None,
  )
}

///|
test "请求头编码成 NUL 分隔，C 字符串以 0 结尾" {
  guard prepare(Request::new("https://a/", headers=[("A", "1"), ("B", "")]), "")
    is Some(o) else {
    fail("请求应当合法")
  }
  assert_eq(
    o.header_block(),
    b"A\x001\x00B\x00\x00Accept-Encoding\x00identity\x00",
  )
  assert_eq(c_string("https://例"), b"https://\xE4\xBE\x8B\x00")
}

///|
test "结束码对应的错误" {
  assert_eq(error_of_code(1), InvalidRequest)
  assert_eq(error_of_code(2), Timeout)
  assert_eq(error_of_code(3), Unavailable)
  assert_eq(error_of_code(4), Tls)
  assert_eq(error_of_code(5), TooLarge)
  assert_eq(error_of_code(6), Canceled)
  assert_eq(error_of_code(99), Unavailable)
}

///|
/// 用假时钟的应用：`advance` 推进时钟并交付到点的定时器。
fn fake_app() -> (@ui.App, (Double) -> Unit) {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  (
    app,
    ms => {
      now.val += ms
      app.poll_background() |> ignore
    },
  )
}

///|
test "模拟客户端：下一次交付时回调，带上默认 User-Agent" {
  let (app, advance) = fake_app()
  let seen = []
  let client = Client::mock(
    app,
    outgoing => {
      seen.push(outgoing.headers)
      Ok({ status: 201, headers: [("X", "1")], body: b"ok", })
    },
    user_agent="Test/1",
  )
  let results = []
  let task = client.send(Request::new("https://a/"), r => results.push(r))
  assert_true(task.is_pending())
  assert_eq(results.length(), 0)
  advance(0.0)
  assert_eq(results, [Ok({ status: 201, headers: [("X", "1")], body: b"ok", })])
  assert_false(task.is_pending())
  assert_eq(seen, [[("User-Agent", "Test/1"), ("Accept-Encoding", "identity")]])
}

///|
test "不合法的请求不交给实现方，下一次交付时得到 InvalidRequest" {
  let (app, advance) = fake_app()
  let calls = Ref(0)
  let client = Client::mock(app, _ => {
    calls.val += 1
    Ok({ status: 200, headers: [], body: b"", })
  })
  let results = []
  client.send(Request::new("ftp://a/"), r => results.push(r)) |> ignore
  client.send(Request::new("https://a/", headers=[("Host", "x")]), r => {
    results.push(r)
  })
  |> ignore
  assert_eq(results.length(), 0)
  advance(0.0)
  assert_eq(results, [Err(InvalidRequest), Err(InvalidRequest)])
  assert_eq(calls.val, 0)
}

///|
test "正文正好等于上限时成功，超过时中止并得到 TooLarge" {
  let (app, advance) = fake_app()
  let client = Client::mock(app, _ => {
    Ok({ status: 200, headers: [], body: Bytes::make(10, b'a'), })
  })
  let results = []
  client.send(Request::new("https://a/", max_bytes=10), r => {
    results.push(r.map(response => response.body.length()))
  })
  |> ignore
  client.send(Request::new("https://a/", max_bytes=9), r => {
    results.push(r.map(response => response.body.length()))
  })
  |> ignore
  advance(0.0)
  assert_eq(results, [Ok(10), Err(TooLarge)])
}

///|
/// 一直不响应的实现方：记下中止的次数。
priv struct Hanging {
  sinks : Array[Sink]
  stopped : Ref[Int32]
  closed : Ref[Bool]
}

///|
impl Transport for Hanging with fn start(self, _, sink) {
  self.sinks.push(sink)
  () => self.stopped.val += 1
}

///|
impl Transport for Hanging with fn close(self) {
  self.closed.val = true
}

///|
fn hanging() -> Hanging {
  { sinks: [], stopped: Ref(0), closed: Ref(false), }
}

///|
test "到了时限中止传输，得到 Timeout；之后实现方再交结果也不回调" {
  let (app, advance) = fake_app()
  let transport = hanging()
  let client = Client::new(app, transport)
  let results = []
  client.send(Request::new("https://a/", timeout_ms=1000), r => results.push(r))
  |> ignore
  advance(999.0)
  assert_eq(results.length(), 0)
  advance(1.0)
  assert_eq(results, [Err(Timeout)])
  assert_eq(transport.stopped.val, 1)
  let sink = transport.sinks[0]
  sink.head(200, [])
  sink.finish(Ok(()))
  assert_eq(results.length(), 1)
}

///|
test "取消后中止传输、停止计时，不再回调" {
  let (app, advance) = fake_app()
  let transport = hanging()
  let client = Client::new(app, transport)
  let results = []
  let task = client.send(Request::new("https://a/", timeout_ms=1000), r => {
    results.push(r)
  })
  task.cancel()
  task.cancel()
  assert_false(task.is_pending())
  assert_eq(transport.stopped.val, 1)
  transport.sinks[0].finish(Err(Unavailable))
  advance(5000.0)
  assert_eq(results.length(), 0)
}

///|
test "实现方分段交正文，响应头可以晚到；没有响应头就结束算不可用" {
  let (app, _) = fake_app()
  let transport = hanging()
  let client = Client::new(app, transport)
  let results = []
  client.send(Request::new("https://a/"), r => results.push(r)) |> ignore
  client.send(Request::new("https://a/"), r => results.push(r)) |> ignore
  let sink = transport.sinks[0]
  sink.chunk(b"ab")
  sink.chunk(b"c")
  sink.head(200, [("A", "1")])
  sink.finish(Ok(()))
  transport.sinks[1].finish(Ok(()))
  assert_eq(results, [
    Ok({ status: 200, headers: [("A", "1")], body: b"abc", }),
    Err(Unavailable),
  ])
}

///|
test "关闭客户端：进行中的请求得到 Canceled，之后的请求也是" {
  let (app, advance) = fake_app()
  let transport = hanging()
  let client = Client::new(app, transport)
  let results = []
  client.send(Request::new("https://a/"), r => results.push(r)) |> ignore
  client.close()
  assert_eq(results, [Err(Canceled)])
  assert_eq(transport.stopped.val, 1)
  assert_true(transport.closed.val)
  client.send(Request::new("https://a/"), r => results.push(r)) |> ignore
  advance(0.0)
  assert_eq(results, [Err(Canceled), Err(Canceled)])
  assert_eq(transport.sinks.length(), 1)
}
