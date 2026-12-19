// macOS、iOS 的系统网络栈 NSURLSession（相当于 Flutter 的 `cupertino_http`）。
// 临时会话，不缓存，不保存 Cookie 和凭据；同一个客户端的请求复用连接。

///|
priv type RawSession

///|
priv type RawRequest

///|
extern "C" fn session_new() -> RawSession = "moonbow_cupertino_session_new"

///|
#borrow(session)
extern "C" fn session_close(session : RawSession) -> Unit = "moonbow_cupertino_session_close"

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
) -> RawRequest = "moonbow_cupertino_start"

///|
#borrow(request)
extern "C" fn native_stream(request : RawRequest) -> @background.Stream = "moonbow_cupertino_stream"

///|
#borrow(request)
extern "C" fn native_cancel(request : RawRequest) -> Unit = "moonbow_cupertino_cancel"

///|
extern "C" fn native_info() -> Bytes = "moonbow_cupertino_info"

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
/// NSURLSession 客户端。只在 macOS 和 iOS 上可用，其他平台上的请求都得到
/// `Unavailable`。默认 User-Agent 由 `app_info` 拼成。
pub fn client(app : @ui.App) -> @http.Client {
  @http.Client::new(
    app,
    Transport::{ app, session: session_new(), },
    user_agent=app_info().user_agent(),
  )
}
