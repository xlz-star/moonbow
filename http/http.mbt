// HTTP 客户端，设计和 Dart 的 `package:http` 相同：`Client` 统一校验请求、补
// 默认 User-Agent、限制正文大小和总时长，具体的收发交给可替换的 `Transport`。
//
// - `http/system`：按平台选一个系统实现，大多数应用用它
// - `http/cupertino`（macOS、iOS 的 NSURLSession）、`http/okhttp`（Android 的
//   OkHttp）、`http/rcp`（鸿蒙的 Remote Communication Kit）、`http/winhttp`
//   （Windows）、`http/curl`（Linux 运行时加载的 libcurl）、`http/browser`（浏览器的
//   fetch）
// - `Client::mock`：测试用，不联网
//
// 框架不缓存、不保存 Cookie 和凭据，也不记录 URL、请求头或正文。

///|
/// 一次请求。用 `Request::new` 构造，省略的字段取默认值。
pub(all) struct Request {
  /// 只接受 `http://` 和 `https://`，不能带用户信息（`user@host`）；`#` 之后的
  /// 片段不发送。只能含可见 ASCII，其他字符要先做百分号编码。
  url : String
  /// 请求方法：GET、POST、PUT、PATCH、DELETE、HEAD 之一（区分大小写）
  verb : String
  /// 按顺序发送，同名头可以出现多次。不能设置由传输层负责的头（见 README）。
  headers : Array[(String, String)]
  /// GET、HEAD 不能带正文；POST、PUT、PATCH 正文为空时发送 0 字节正文
  body : Bytes
  /// 整个请求（连接、发送、接收全部正文）的时限，毫秒
  timeout_ms : Int32
  /// 响应正文的上限，字节。超出时立即中止，结果是 `TooLarge`
  max_bytes : Int32
  /// 是否跟随重定向。不跟随时直接返回 3xx 响应本身
  follow_redirects : Bool
}

///|
/// 默认时限：12 秒。
pub const DEFAULT_TIMEOUT_MS : Int32 = 12000

///|
/// 默认正文上限：16 MiB。
pub const DEFAULT_MAX_BYTES : Int32 = 16777216

///|
pub fn Request::new(
  url : String,
  verb~ : String = "GET",
  headers~ : Array[(String, String)] = [],
  body~ : Bytes = b"",
  timeout_ms~ : Int32 = DEFAULT_TIMEOUT_MS,
  max_bytes~ : Int32 = DEFAULT_MAX_BYTES,
  follow_redirects~ : Bool = false,
) -> Request {
  { url, verb, headers, body, timeout_ms, max_bytes, follow_redirects, }
}

///|
/// 响应。非 2xx 也是响应，不是错误。
#derive(Eq, Debug)
pub(all) struct Response {
  status : Int32
  /// 按收到的顺序保留，同名头（例如多条 `Set-Cookie`）逐条列出。名字的大小写
  /// 随平台而定，用 `Response::header` 按不区分大小写查找。
  headers : Array[(String, String)]
  body : Bytes
}

///|
/// 第一个名为 `name` 的头（不区分大小写）。
pub fn Response::header(self : Response, name : String) -> String? {
  let name = @http_syntax.ascii_lower(name)
  for entry in self.headers {
    if @http_syntax.ascii_lower(entry.0) == name {
      return Some(entry.1)
    }
  }
  None
}

///|
/// 所有名为 `name` 的头（不区分大小写），按顺序。
pub fn Response::header_values(self : Response, name : String) -> Array[String] {
  let name = @http_syntax.ascii_lower(name)
  self.headers
  .filter(entry => @http_syntax.ascii_lower(entry.0) == name)
  .map(entry => entry.1)
}

///|
/// 请求失败。`Client::send` 放在结果里，`Client::fetch` 作为错误抛出。
#derive(Eq, Debug)
pub(all) suberror HttpError {
  /// 请求不合法，没有发出（URL、方法、请求头或参数不符合要求）
  InvalidRequest
  /// 超过 `timeout_ms`
  Timeout
  /// 域名解析、连接失败或连接中断；平台网络栈不可用时（例如 Linux 上没有
  /// libcurl）也是它
  Unavailable
  /// 证书校验或 TLS 握手失败
  Tls
  /// 响应正文超过 `max_bytes`
  TooLarge
  /// 被系统取消，或客户端已经关闭。调用 `HttpTask::cancel` 之后不会再收到
  /// 任何结果
  Canceled
}

///|
pub impl Show for HttpError with fn output(self, logger) {
  logger.write_string(
    match self {
      InvalidRequest => "地址或请求头不合法"
      Timeout => "请求超时"
      Unavailable => "连接不上服务器"
      Tls => "证书校验或 TLS 握手失败"
      TooLarge => "响应超过大小上限"
      Canceled => "请求已取消，或 HTTP 客户端已经关闭"
    },
  )
}

///|
/// 发出的一次请求。
struct HttpTask {
  /// 结果已经交付或者已经取消
  mut done : Bool
  /// 停止计时、中止传输
  mut abort : () -> Unit
}

///|
/// 取消请求：中止平台上进行中的传输，之后不再调用回调。已经交付的不受影响。
pub fn HttpTask::cancel(self : HttpTask) -> Unit {
  if !self.done {
    self.done = true
    (self.abort)()
    self.abort = () => ()
  }
}

///|
/// 还没有交付结果，也没有取消。
pub fn HttpTask::is_pending(self : HttpTask) -> Bool {
  !self.done
}

///|
/// HTTP 客户端。持有平台的连接池，一般整个应用共用一个，不再使用时调用
/// `Client::close`。
struct Client {
  app : @ui.App
  transport : &Transport
  user_agent : String
  mut closed : Bool
  /// 进行中的请求，关闭时逐个以 `Canceled` 结束
  live : Map[Int32, (Result[Response, HttpError]) -> Unit]
  mut next_id : Int32
}

///|
/// 用 `transport` 收发的客户端。`user_agent` 非空时，请求里没有 User-Agent 就
/// 补上它（见 `AppInfo::user_agent`）。
pub fn Client::new(
  app : @ui.App,
  transport : &Transport,
  user_agent~ : String = "",
) -> Client {
  { app, transport, user_agent, closed: false, live: {}, next_id: 0, }
}

///|
/// 发送请求。结果总是在主线程的一次更新中交给 `on_result`，不会在 `send` 里
/// 直接回调；请求不合法时不发出，结果是 `InvalidRequest`。取消之后不再回调。
pub fn Client::send(
  self : Client,
  request : Request,
  on_result : (Result[Response, HttpError]) -> Unit,
) -> HttpTask {
  let app = self.app
  let task : HttpTask = { done: false, abort: () => (), }
  self.next_id += 1
  let id = self.next_id
  let finish = (result : Result[Response, HttpError]) => {
    guard !task.done else { return }
    task.done = true
    (task.abort)()
    task.abort = () => ()
    self.live.remove(id)
    app.update(() => on_result(result))
  }
  let prepared = if self.closed {
    None
  } else {
    prepare(request, self.user_agent)
  }
  guard prepared is Some(outgoing) else {
    let error : HttpError = if self.closed { Canceled } else { InvalidRequest }
    let timer = app.after(0.0, _ => finish(Err(error)))
    task.abort = () => timer.cancel()
    return task
  }
  // 结束时（包括超时、正文过大）由 `finish` 停止计时、中止传输
  let sink = Sink::new(outgoing.max_bytes, finish)
  let stop = self.transport.start(outgoing, sink)
  let timer = app.after(outgoing.timeout_ms.to_double(), _ => {
    finish(Err(Timeout))
  })
  task.abort = () => {
    timer.cancel()
    stop()
  }
  self.live.set(id, finish)
  task
}

///|
/// 同 `Client::send`，在 `@ui.App::spawn` 的任务里等响应。非 2xx 也是响应，不是错误；
/// 请求失败时抛出 `HttpError`。任务取消时中止请求。
pub async fn Client::fetch(
  self : Client,
  request : Request,
) -> Response raise HttpError {
  self.app
  .wait_callback(done => {
    let task = self.send(request, done)
    () => task.cancel()
  })
  .unwrap_or_error()
}

///|
/// 关闭客户端：进行中的请求以 `Canceled` 结束，释放连接池。之后发送的请求
/// 直接得到 `Canceled`。
pub fn Client::close(self : Client) -> Unit {
  guard !self.closed else { return }
  self.closed = true
  let pending = self.live.values().collect()
  self.live.clear()
  for finish in pending {
    finish(Err(Canceled))
  }
  self.transport.close()
}
