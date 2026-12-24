// Android：经由 JNI 调用 OkHttp 4.12（相当于 Flutter 的 `ok_http`）。不缓存，不
// 保存 Cookie；同一个客户端的请求复用连接。scripts/android.sh 打包独立 APK 时自动
// 带上 OkHttp；用 Gradle 集成的应用要自己声明依赖（见 README）。

///|
priv type RawSession

///|
priv type RawRequest

///|
extern "C" fn session_new() -> RawSession = "moonbow_okhttp_session_new"

///|
#borrow(session)
extern "C" fn session_close(session : RawSession) -> Unit = "moonbow_okhttp_session_close"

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
) -> RawRequest = "moonbow_okhttp_start"

///|
#borrow(request)
extern "C" fn native_stream(request : RawRequest) -> @background.Stream = "moonbow_okhttp_stream"

///|
#borrow(request)
extern "C" fn native_cancel(request : RawRequest) -> Unit = "moonbow_okhttp_cancel"

///|
extern "C" fn native_info() -> Bytes = "moonbow_okhttp_info"

///|
extern "C" fn native_available() -> Bool = "moonbow_okhttp_available"

///|
/// 能用 OkHttp 发请求：在 Android 上，libmoonbow.so 由宿主 Activity 加载，并且应用
/// 里有 OkHttp 4.12（没被 R8 裁掉）。
pub fn available() -> Bool {
  @host.ANDROID && @jni.ready() && native_available()
}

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
/// OkHttp 客户端。只在 Android 上、并且应用里有 OkHttp 4.12 时可用，否则请求都
/// 得到 `Unavailable`。默认 User-Agent 由 `app_info` 拼成。
pub fn client(app : @ui.App) -> @http.Client {
  @http.Client::new(
    app,
    Transport::{ app, session: session_new(), },
    user_agent=app_info().user_agent(),
  )
}
