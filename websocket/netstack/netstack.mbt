// 鸿蒙：字节流来自 Network Kit 的 TCPSocket 和 TLSSocket，由插件自带的 ArkTS 代码
// （ohos/MoonbowWebSocketPlugin.ets）经由方法通道转交。握手、帧和心跳由 internal/ws_session
// 处理。
//
// 不用系统的 `@ohos.net.webSocket` 和它的 C 接口：6.1 和更早的系统连接 wss 时接受自签名证书，
// 也不核对主机名，没有选项可以改。关闭时它还会丢掉没写完的消息，不发 1015 以上的关闭码。

///|
let channel : @channel.MethodChannel = MethodChannel(
  "xlz-star/moonbow/websocket",
)

///|
/// 描述符指着的套接字的 inode，已经关闭时是 -1。
extern "C" fn native_inode(fd : Int32) -> Int64 = "moonbow_ws_netstack_inode"

///|
/// 描述符还指着那个套接字时打断它，进行中的操作马上返回。
extern "C" fn native_shutdown(fd : Int32, inode : Int64) -> Unit = "moonbow_ws_netstack_shutdown"

///|
/// 描述符还指着那个套接字时关闭它。
extern "C" fn native_close(fd : Int32, inode : Int64) -> Unit = "moonbow_ws_netstack_close"

///|
/// `host`（以 NUL 结尾）是 IP 地址时，它作为证书备用名称的 DER 编码，否则为空。
#borrow(host)
extern "C" fn native_ip_name(host : Bytes) -> Bytes = "moonbow_ws_netstack_ip_name"

///|
fn ip_name(host : String) -> Bytes {
  native_ip_name(@utf8.encode("\{host}\u0000"))
}

// 结束码，同 websocket/transport.h。

///|
const UNAVAILABLE : Int32 = 3

///|
const TLS : Int32 = 4

///|
const UNSUPPORTED : Int32 = 7

///|
/// 要求发完后断开时，对方一直不收也最多等这么久。
const DRAIN_MS : Double = 2000.0

///|
let next_id : Ref[Int64] = Ref(0L)

///|
priv struct Socket {
  app : @ui.App
  id : Int64
  /// 描述符和 inode。还没有建立、已经释放时是 `None`
  mut handle : (Int32, Int64)?
  queue : Queue
  /// 还没发完的消息字节数，包括正在发的
  mut buffered : Int32
  mut sending : Bool
  /// 发完队列后断开
  mut ending : Bool
  /// 等下一批字节的请求
  mut waiting : @channel.ChannelTask?
  /// 已经要求宿主关闭，之后不再用它
  mut closed : Bool
}

///|
/// 网址里的主机名（IPv6 不带方括号）和端口。网址已经校验过。
fn endpoint(url : String) -> (String, Int32) {
  let (authority, _) = @ws_session.split_url(url)
  let bracketed = authority.has_prefix("[")
  let end = if bracketed {
    authority.find("]").unwrap_or(0) + 1
  } else {
    authority.find(":").unwrap_or(authority.length())
  }
  let host = if bracketed { authority[1:end - 1] } else { authority[:end] }
  let digits = authority[end:]
  let port = if digits.length() > 1 {
    digits[1:].iter().fold(init=0, (n, c) => n * 10 + (c.to_int() - '0'))
  } else if url.has_prefix("wss:") {
    443
  } else {
    80
  }
  (host.to_owned(), port)
}

///|
fn Socket::call(
  self : Socket,
  name : String,
  reply : (Result[@channel.Value, @channel.ChannelError]) -> Unit,
) -> @channel.ChannelTask {
  channel.invoke(name, arguments=Int(self.id), reply)
}

///|
fn Socket::connect(
  self : Socket,
  link : @ws_session.Link,
  user_agent : String,
) -> Unit {
  self.call("connect", result => {
    if self.closed {
      return
    }
    match result {
      Ok(_) => {
        self.read(link)
        link.connected(user_agent~)
      }
      Err({ code: "tls", .. }) => self.fail(link, TLS)
      Err(_) => self.fail(link, UNAVAILABLE)
    }
  })
  |> ignore
}

///|
/// 取下一批收到的字节，宿主在没有时先留着请求。不用事件通道：应用进入后台时它会停掉事件源，
/// 连接会跟着断开。
fn Socket::read(self : Socket, link : @ws_session.Link) -> Unit {
  self.waiting = Some(
    self.call("next", result => {
      self.waiting = None
      guard result is Ok(List(chunks)) else {
        self.fail(link, UNAVAILABLE)
        return
      }
      for chunk in chunks {
        // 处理前一段时可能已经断开
        guard !self.closed else { return }
        match chunk {
          Bytes(data) => link.receive(data)
          // 对方断开，或者连接中断
          _ => self.fail(link, UNAVAILABLE)
        }
      }
      if !self.closed {
        self.read(link)
      }
    }),
  )
}

///|
/// 发出队列里的下一段，发完再发下一段：宿主同时只能有一个进行中的操作。
fn Socket::flush(self : Socket) -> Unit {
  guard !self.sending && !self.queue.is_empty() else { return }
  self.sending = true
  let (data, payload) = self.queue.take()
  channel.invoke(
    "send",
    arguments=Map({ "id": Int(self.id), "data": Bytes(data) }),
    // 发送失败时宿主在收到的字节末尾送来结束
    _ => {
      self.sending = false
      self.buffered -= payload
      guard !self.closed else { return }
      if self.ending && self.queue.is_empty() {
        self.release()
      } else {
        self.flush()
      }
    },
  )
  |> ignore
}

///|
fn Socket::fail(self : Socket, link : @ws_session.Link, code : Int32) -> Unit {
  guard !self.closed else { return }
  self.release()
  link.finished(code)
}

///|
/// 让宿主关闭套接字，它会先等进行中的操作返回。
fn Socket::release(self : Socket) -> Unit {
  self.closed = true
  if self.waiting is Some(task) {
    self.waiting = None
    task.cancel()
  }
  self.call("close", _ => {
    if self.handle is Some((fd, inode)) {
      self.handle = None
      native_close(fd, inode)
    }
  })
  |> ignore
}

///|
impl @ws_session.Stream for Socket with fn send(self, frame, payload, urgent) {
  guard !self.closed else { return }
  self.buffered += payload
  self.queue.push(frame, payload, urgent)
  self.flush()
}

///|
impl @ws_session.Stream for Socket with fn buffered(self) {
  self.buffered
}

///|
impl @ws_session.Stream for Socket with fn end(self) {
  guard !self.closed && !self.ending else { return }
  self.ending = true
  if self.sending {
    self.app.after(DRAIN_MS, _ => self.interrupt()) |> ignore
  } else {
    self.release()
  }
}

///|
impl @ws_session.Stream for Socket with fn abort(self) {
  self.interrupt()
}

///|
/// 立即断开。
fn Socket::interrupt(self : Socket) -> Unit {
  guard !self.closed else { return }
  if self.handle is Some((fd, inode)) {
    native_shutdown(fd, inode)
  }
  self.release()
}

///|
priv struct Transport {
  app : @ui.App
}

///|
impl @websocket.Transport for Transport with fn connect(self, handshake, sink) {
  next_id.val += 1L
  let socket : Socket = {
    app: self.app,
    id: next_id.val,
    handle: None,
    queue: Queue::new(),
    buffered: 0,
    sending: false,
    ending: false,
    waiting: None,
    closed: false,
  }
  let link = @ws_session.Link::new(self.app, handshake, sink, socket)
  let (host, port) = endpoint(handshake.url)
  channel.invoke(
    "open",
    arguments=Map({
      "id": Int(socket.id),
      "host": String(host),
      "ip_name": Bytes(ip_name(host)),
      "port": Int(port.to_int64()),
      "secure": Bool(handshake.url.has_prefix("wss:")),
    }),
    result => {
      match result {
        Ok(List([Int(fd), String(user_agent)])) => {
          let fd = fd.to_int()
          // 这时已经断开也要记下来，关闭之后释放
          socket.handle = Some((fd, native_inode(fd)))
          if !socket.closed {
            socket.connect(link, user_agent)
          }
        }
        // 没有注册插件：不是鸿蒙，或者 EntryAbility 里没有 GPUIPlugins.attach
        Err({ code: "not_implemented" | "unavailable", .. }) =>
          socket.fail(link, UNSUPPORTED)
        _ => socket.fail(link, UNAVAILABLE)
      }
    },
  )
  |> ignore
  link
}

///|
impl @websocket.Transport for Transport with fn close(_) {
  ()
}

///|
/// Network Kit 客户端。只在鸿蒙上、并且应用注册了插件时可用，否则连接都以 `Unsupported`
/// 失败。默认 User-Agent 是 `<包名>/<版本> (<系统> <版本>)`。
pub fn client(app : @ui.App) -> @websocket.Client {
  @websocket.Client::new(app, Transport::{ app, })
}
