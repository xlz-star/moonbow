// 鸿蒙：HMS 的 Remote Communication Kit（rcp）C 接口。不缓存，不保存 Cookie；
// 同一个客户端的请求复用连接。应用要声明 ohos.permission.INTERNET。

///|
priv type RawSession

///|
priv type RawRequest

///|
extern "C" fn session_new() -> RawSession = "moonbow_rcp_session_new"

///|
#borrow(session)
extern "C" fn session_close(session : RawSession) -> Unit = "moonbow_rcp_session_close"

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
) -> RawRequest = "moonbow_rcp_start"

///|
#borrow(request)
extern "C" fn native_stream(request : RawRequest) -> @background.Stream = "moonbow_rcp_stream"

///|
#borrow(request)
extern "C" fn native_cancel(request : RawRequest) -> Unit = "moonbow_rcp_cancel"

///|
extern "C" fn native_info() -> Bytes = "moonbow_rcp_info"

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
/// rcp 客户端。只在鸿蒙上可用，其他平台上的请求都得到 `Unavailable`。默认
/// User-Agent 由 `app_info` 拼成（包名，C 接口取不到版本号）。
pub fn client(app : @ui.App) -> @http.Client {
  @http.Client::new(
    app,
    Transport::{ app, session: session_new(), },
    user_agent=app_info().user_agent(),
  )
}
