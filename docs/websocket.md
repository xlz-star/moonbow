# WebSocket

`xlz-star/moonbow/websocket` 是跨平台的 WebSocket 客户端，结构和 `http` 相同：`Client` 统一校验参数、计算时限、保证事件的次序，收发交给各平台的系统网络栈。大多数应用只需要 `websocket/system`，它按平台选实现。

```moonbit
import {
  "xlz-star/moonbow/websocket",
  "xlz-star/moonbow/websocket/system" @websocket_system,
}
```

## 收发消息

```moonbit
let client = @websocket_system.client(app)   // 整个应用共用一个
let socket = client.connect(
  @websocket.Request::new("wss://example.com/chat", protocols=["chat.v2", "chat.v1"]),
  (socket, event) => {
    match event {
      Connected(protocol~) => socket.send_text("你好") |> ignore
      Text(text) => println(text)
      Binary(data) => println("\{data.length()} 字节")
      Closed(code~, reason~) => println("已关闭：\{code} \{reason}")
      Failed(error) => println("连接失败：\{@debug.to_string(error)}")
    }
  },
)
```

视图里用 `Client::connect_in(cx, request, (state, socket, event, cx) => ...)`：回调在实体的更新中调用，实体释放时自动断开。`Client::connect` 的连接不随返回值离开作用域而断开，要自己 `close` 或 `cancel`。

### 连接参数

| `Request` 字段 | 默认 | 说明 |
|---|---|---|
| `url` | | 只接受 `ws`、`wss`，不能带用户信息（`user@host`）。只能是可见 ASCII，其他字符先做百分号编码；`#` 之后的部分不发送 |
| `headers` | 空 | 握手请求的头，校验规则同 `http`，另外不能设置 `Sec-WebSocket-*`。没有 User-Agent 时自动补上。浏览器不支持 |
| `protocols` | 空 | 按优先顺序排列的子协议，不能重复 |
| `connect_timeout_ms` | 12000 | 从开始连接到握手完成的时限 |
| `max_message_bytes` | 16 MiB | 收到的一条消息的上限，文字按 UTF-8 计 |
| `ping_interval_ms` | 0（不发） | 心跳间隔。发下一次时上一次还没有回应，就断开并以 `Timeout` 失败。Windows 上只能发现网络断开，见[各平台的实现](#各平台的实现)。浏览器不支持 |

### 事件

- 次序固定：一次 `Connected`，任意条消息，最后一次 `Closed` 或 `Failed`。连接不上时只有一次 `Failed`。
- 都在主线程的一次更新里交付，不会在 `connect`、`close` 里直接回调。
- 握手不跟随重定向，得到 `Failed(Rejected(302))`。服务器选了没有请求过的子协议时以 `Unavailable` 失败。

| `Failed` 的分类 | 什么时候 |
|---|---|
| `InvalidRequest` | 参数不合法，没有发起连接 |
| `Timeout` | 超过连接时限，或者心跳没有回应 |
| `Unavailable` | 域名解析、连接失败，连接中断，服务器不按协议回应 |
| `Tls` | 证书校验或 TLS 握手失败 |
| `TooLarge` | 收到的消息超过上限 |
| `Canceled` | 被系统取消，或者 `Client` 已经关闭 |
| `Rejected(状态码)` | 服务器拒绝握手，例如 401 |
| `Unsupported` | 本平台做不到：没有可用的网络栈，或者用了平台不支持的参数 |

前六种和 `@http.HttpError` 同名同义。

### 发送和关闭

- `send_text`、`send_bytes` 只排队，不等待。返回 `false` 表示没有发送：没有连上、正在关闭、已经关闭，或者未发完的数据会超过 16 MiB（`MAX_BUFFERED_BYTES`）。
- `buffered_bytes()` 是还没发完的字节数。连续发大量数据时先看它，降下来再发。
- `close(code~, reason~)` 先发完已经排队的消息，再发关闭帧。之后不再有消息事件，只有一次 `Closed`。对方 5 秒没有回应、也没有发送进展时直接断开，同样得到 `Closed`。
- `code` 只能是 1000 或 3000 到 4999，其他值直接中止程序。`reason` 按 UTF-8 最多 123 字节，超出的部分去掉。
- 对方关闭时没有给码，`Closed` 里是 1005。
- `cancel()` 立即断开，之后没有任何事件。`Client::close()` 取消所有连接并释放平台资源。

## 断线重连

框架不自动重连：要不要重试、隔多久、重连后怎样补上漏掉的消息，只有应用知道。下面的写法间隔逐次加倍，连上之后重新从 1 秒算起：

```moonbit
struct Feed {
  client : @websocket.Client
  lines : Array[String]
  mut attempts : Int32
  mut online : Bool
}

fn Feed::connect(self : Feed, cx : @ui.Context[Feed]) -> Unit {
  let request = @websocket.Request::new(
    "wss://example.com/feed",
    // 浏览器不支持心跳
    ping_interval_ms=if @host.WEB { 0 } else { 30000 },
  )
  self.client.connect_in(cx, request, (feed, _, event, cx) => {
    match event {
      Connected(..) => {
        feed.attempts = 0
        feed.online = true
      }
      Text(line) => feed.lines.push(line)
      Binary(_) => ()
      // 再试也不会成功的
      Failed(InvalidRequest | Unsupported | Canceled | Rejected(401 | 403)) =>
        feed.online = false
      Closed(..) | Failed(_) => {
        feed.online = false
        feed.reconnect(cx)
      }
    }
    cx.notify()
  })
  |> ignore
}

/// 1、2、4、8、16 秒，之后一直是 30 秒。
fn Feed::reconnect(self : Feed, cx : @ui.Context[Feed]) -> Unit {
  let delay = if self.attempts < 5 { 1000 << self.attempts } else { 30000 }
  self.attempts += 1
  cx.after(delay.to_double(), (feed, cx) => feed.connect(cx)) |> ignore
}
```

- 用户主动断开时调用 `cancel()`：没有 `Closed` 事件，不会触发重连。
- 用户很多时给间隔加上随机量，避免服务器重启后所有客户端同时连上来。
- 手机应用进入后台后，系统可能挂起进程、断开网络，回到前台才收到 `Failed`。设了心跳能更早发现已经断掉的连接。

## 各平台的实现

| 平台 | 包 | 网络栈 | 要求 |
|---|---|---|---|
| macOS、iOS | `websocket/cupertino` | `NSURLSessionWebSocketTask` | |
| Android | `websocket/okhttp` | OkHttp 4.12，和 `http/okhttp` 同一份依赖 | 网络权限自动合并 |
| 鸿蒙 | `websocket/netstack` | Network Kit 的 `TCPSocket` 和 `TLSSocket`，ArkTS 代码随插件提供，握手和帧由 `moonbitstack/moonhttp` 编解码 | `ohos.permission.INTERNET`，`EntryAbility` 接入 `GPUIPlugins`（新模板已有） |
| Windows | `websocket/winhttp` | WinHTTP | Windows 8 |
| Linux | `websocket/curl` | 运行时加载的 libcurl 负责 TCP、TLS 和代理，握手和帧由 `moonbitstack/moonhttp` 编解码 | libcurl 7.45。没有安装或版本太旧时以 `Unsupported` 失败 |
| 浏览器 | `websocket/browser` | 浏览器自带的 `WebSocket` | 用 `@web.run` 启动 |

各平台做不到的事：

| | 请求头 | 心跳 | 握手状态码 | `Tls` 分类 | 其他 |
|---|---|---|---|---|---|
| macOS、iOS、Linux、鸿蒙 | 支持 | 支持 | 有 | 有 | 读到帧头就能拒绝过大的消息 |
| Android | 支持 | 支持 | 有 | 有 | 消息收完之后才检查上限。不合法的 UTF-8 文字换成 U+FFFD 照常交付，不断开 |
| Windows | 支持 | 只能发现网络断开，结果是 `Unavailable`，见下文 | 有 | 有 | 边收边检查上限 |
| 浏览器 | 不支持 | 不支持 | 无，是 `Unavailable` | 无，是 `Unavailable` | 见下文 |

**macOS、iOS**

- 发过消息的连接，关闭前先发一个 ping，等到 pong 再发关闭帧，所以关闭多一次往返。系统的关闭接口会丢掉还没写出去的数据，这样才能保证之前的消息都送到。
- 服务器不回应 ping 时，5 秒后直接断开，服务器收不到关闭码。

**Windows**

- 系统不发 ping，只按间隔发一个不要求回应的 PONG。间隔最短 15 秒，更小的值按 15 秒；设成 0 时系统也每 30 秒发一次。
- 网络断开后，PONG 得不到 TCP 确认，系统再过约 18 秒断开连接。间隔 15 秒时，实测 33 秒得到 `Failed(Unavailable)`。
- 服务器还连着但不再回应时（进程卡死，或者中间的代理还在），心跳发现不了。需要时由应用定时发一条消息，等对方回复。

**鸿蒙**

- 没有用系统的 `@ohos.net.webSocket`：6.1 和更早的系统用它连接 `wss://` 时接受自签名证书，也不核对主机名，应用改不了。它还会在第一个 NUL 处截断收到的文字，关闭时丢掉没写完的消息，把 1015 以上的关闭码换成 1000。
- 系统的 `TLSSocket` 校验证书链，但不核对主机名。插件在握手之后、发送任何数据之前自己核对，不符时以 `Tls` 失败。用 IP 地址连接时，证书的备用名称里要有这个 IP。
- 同时最多进行两个 TLS 握手，其余的排队，排队的时间算在连接时限里。系统在共用的线程池里同步握手，不限制的话，几个没有反应的服务器就会卡住应用里其他的异步接口。
- 不经过系统设置的代理。

**浏览器**

- 设置了请求头或心跳的连接以 `Unsupported` 失败，不会悄悄忽略。登录凭据可以放在连上之后的第一条消息里；放进网址会留在服务器日志中。
- 浏览器不提供握手失败的原因，被拒绝、证书错误、连不上都是 `Unavailable`。
- `https` 页面里不能连 `ws://`，得到 `Unavailable`。
- 页面不能直接切断连接，`cancel()` 之后浏览器在后台完成关闭，应用不再收到事件。
- Safari 的 `buffered_bytes()` 只算还没交给网络进程的部分。

**明文 `ws://`**

- Android 默认禁止明文流量，`ws://` 得到 `Unavailable`。需要时由应用配置网络安全策略，或者在清单的 `<application>` 上加 `android:usesCleartextTraffic="true"`。
- iOS 的 App Transport Security 限制明文连接，需要时在 `Info.plist` 的 `NSAppTransportSecurity` 里按域名放行。
- 正式环境一律用 `wss://`。

框架不记录网址、请求头和消息内容。

### 为什么不用现成的包

评估过 mooncakes 上的三个包：

- `moonbitstack/moonfetch`（0.4.0）有完整的 WebSocket 客户端，但必须在 `moonbitlang/async` 的事件循环里运行。`async` 可以接入外部循环，方式是由它反过来调用应用的 `poll`；iOS、Android 和鸿蒙的主循环归系统所有，不能这样驱动。它的 TLS 用内置的 Mozilla 根证书，不认系统和企业安装的证书；也不支持 `wasm-gc`。
- `Hosi121/ws_session`（0.1.0）只是给 `async` 的 WebSocket 连接加上发送队列和心跳，自己不建立连接，只有文字消息。
- `moonbitstack/moonhttp` 的 `ws`、`upgrade`、`http1` 只做编解码，不做 I/O，用在 Linux 和鸿蒙上。版本是 0.16.1，它依赖的 `moonzip`、`moonbase` 和图片解码用的 `moonimage` 一致；到 0.18.0 为止，这三个包没有功能上的变化。

## 测试

`Client::mock(app, on_connect)` 不联网，每次连接把对方（`MockPeer`）交给 `on_connect`。校验、时限和事件的次序与真实客户端相同：

```moonbit
let client = @websocket.Client::mock(app, peer => {
  peer.accept(protocol="chat.v2")              // 或 peer.fail(Rejected(401))
  peer.on_message(message => {
    if message is Text(text) {
      peer.send_text("收到 " + text)
    }
  })
})
```

- `peer.close(code=4001, reason="重新登录")` 是服务器关闭，`peer.fail(Unavailable)` 是中途断线。
- `peer.received`、`peer.closed`、`peer.aborted` 是应用发来的消息、关闭时给的码和原因、是否取消。
- `peer.set_buffered(n)` 模拟发得太快、数据积压。
- 对方的动作在之后的 `App::poll_background`（界面测试里是 `t.pump()`）中交付。连接超时和重连间隔用 `App::set_clock` 换成假时钟来测。

也可以实现 `@websocket.Transport` 和 `@websocket.Link`，接入别的网络栈。

### 真实连接的自检

[tools/websocket_check](https://github.com/xlz-star/moonbow/tree/main/tools/websocket_check) 对本地的测试服务器逐项检查各端行为是否一致，包括错误的握手、不合法的帧、过大的消息、突然断开、证书错误，以及连续连接断开 200 次后的线程数和句柄数。

```bash
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 30 -subj /CN=localhost -addext subjectAltName=DNS:localhost
deno run --allow-net --allow-read tools/websocket_check/server.ts 8789 cert.pem key.pem &
moon run tools/websocket_check/cli --target native             # 本平台的实现
moon run tools/websocket_check/cli --target native -- --curl   # macOS 上测试 Linux 的实现
```

浏览器和手机用组件库展示页（`examples/kit_gallery`）的“WebSocket”一页，点“运行自检”。Android 先 `adb reverse` 8789、8790 两个端口，并在清单里允许明文流量；鸿蒙用 `hdc rport`。

在鸿蒙模拟器上，两种连法各有一处测不准：

- `hdc rport` 会替服务器先收下数据，看不到积压，“未发完的字节数”一项不通过。
- 直连本机（`ws://10.0.2.2:8789`）时，对方收得慢，模拟器的虚拟网卡会损坏连续发送的大量数据，系统自带的 HTTP 上传也一样。

**已验证的范围**：38 项检查在 macOS（NSURLSession 和 libcurl）、Windows 11（WinHTTP）、Linux（WSL 2 上的 Arch，libcurl 8.19）、iOS 模拟器、Android 16 模拟器、HarmonyOS 6.0.1 模拟器、Chrome 159 和 WebKit 27.2 上全部通过；“心跳：没有回应时断开”一项在 Windows 上不检查。Windows、Linux 和鸿蒙另外用 `wss://` 跑过同一组检查，并确认证书受信任但主机名不符时拒绝连接。iOS、Android 和鸿蒙没有在真机上运行过。
