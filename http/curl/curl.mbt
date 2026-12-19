// Linux：运行时加载系统的 libcurl，不在链接时依赖它；没有安装时请求都得到
// `Unavailable`。不缓存，不保存 Cookie；同一个客户端的请求共用连接、DNS 和 TLS
// 会话缓存。

///|
priv type RawSession

///|
priv type RawRequest

///|
extern "C" fn session_new() -> RawSession = "moonbow_curl_session_new"

///|
#borrow(session)
extern "C" fn session_close(session : RawSession) -> Unit = "moonbow_curl_session_close"

///|
#borrow(session, url, verb, headers, body)
extern "C" fn native_start(
  session : RawSession,
  url : Bytes,
  verb : Bytes,
  headers : Bytes,
  body : Bytes,
  timeout_ms : Int32,
  max_bytes : Int32,
  follow_redirects : Bool,
) -> RawRequest = "moonbow_curl_start"

///|
#borrow(request)
extern "C" fn native_stream(request : RawRequest) -> @background.Stream = "moonbow_curl_stream"

///|
#borrow(request)
extern "C" fn native_cancel(request : RawRequest) -> Unit = "moonbow_curl_cancel"

///|
extern "C" fn native_info() -> Bytes = "moonbow_curl_info"

///|
priv struct Transport {
  app : @ui.App
  session : RawSession
}

///|
impl @http.Transport for Transport with fn start(self, outgoing, sink) {
  let request = native_start(
    self.session,
    @http.c_string(outgoing.url),
    @http.c_string(outgoing.verb),
    outgoing.header_block(),
    outgoing.body,
    outgoing.timeout_ms,
    outgoing.max_bytes,
    outgoing.follow_redirects,
  )
  sink.listen(self.app, native_stream(request))
  () => native_cancel(request)
}

///|
impl @http.Transport for Transport with fn close(self) {
  session_close(self.session)
}

///|
/// 本平台的应用和系统信息。
pub fn app_info() -> @http.AppInfo {
  @http.AppInfo::decode(native_info())
}

///|
/// libcurl 客户端。只在 Linux 上、并且装有 libcurl 时可用，否则请求都得到
/// `Unavailable`。默认 User-Agent 由 `app_info` 拼成（可执行文件名，没有版本）。
pub fn client(app : @ui.App) -> @http.Client {
  @http.Client::new(
    app,
    Transport::{ app, session: session_new(), },
    user_agent=app_info().user_agent(),
  )
}
