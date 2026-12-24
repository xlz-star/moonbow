// macOS、iOS 的系统网络栈（NSURLSessionWebSocketTask）。会话不保存 Cookie 和凭据，和
// `http/cupertino` 的设置相同。

///|
priv type RawSession

///|
priv type RawConnection

///|
extern "C" fn session_new() -> RawSession = "moonbow_ws_cupertino_session_new"

///|
#borrow(session)
extern "C" fn session_close(session : RawSession) -> Unit = "moonbow_ws_cupertino_session_close"

///|
#borrow(session, url, headers)
extern "C" fn native_connect(
  session : RawSession,
  url : Bytes,
  headers : Bytes,
  max_message_bytes : Int32,
  ping_interval_ms : Int32,
) -> RawConnection = "moonbow_ws_cupertino_connect"

///|
#borrow(connection)
extern "C" fn native_stream(connection : RawConnection) -> @background.Stream = "moonbow_ws_cupertino_stream"

///|
#borrow(connection, data)
extern "C" fn native_send(
  connection : RawConnection,
  data : Bytes,
  is_text : Bool,
) -> Unit = "moonbow_ws_cupertino_send"

///|
#borrow(connection)
extern "C" fn native_buffered(connection : RawConnection) -> Int32 = "moonbow_ws_cupertino_buffered"

///|
#borrow(connection, reason)
extern "C" fn native_close(
  connection : RawConnection,
  code : Int32,
  reason : Bytes,
) -> Unit = "moonbow_ws_cupertino_close"

///|
#borrow(connection)
extern "C" fn native_abort(connection : RawConnection) -> Unit = "moonbow_ws_cupertino_abort"

///|
priv struct Transport {
  app : @ui.App
  session : RawSession
}

///|
priv struct Link(RawConnection)

///|
impl @websocket.Transport for Transport with fn connect(self, handshake, sink) {
  let connection = native_connect(
    self.session,
    @http.c_string(handshake.url),
    handshake.header_block(),
    handshake.max_message_bytes,
    handshake.ping_interval_ms,
  )
  sink.listen(self.app, native_stream(connection))
  Link(connection)
}

///|
impl @websocket.Transport for Transport with fn close(self) {
  session_close(self.session)
}

///|
impl @websocket.Link for Link with fn send_text(self, text) {
  native_send(self.0, @utf8.encode(text), true)
  true
}

///|
impl @websocket.Link for Link with fn send_bytes(self, data) {
  native_send(self.0, data, false)
  true
}

///|
impl @websocket.Link for Link with fn buffered(self) {
  native_buffered(self.0)
}

///|
impl @websocket.Link for Link with fn close(self, code, reason) {
  native_close(self.0, code, @utf8.encode(reason))
}

///|
impl @websocket.Link for Link with fn abort(self) {
  native_abort(self.0)
}

///|
/// NSURLSession 客户端。只在 macOS 和 iOS 上可用，其他平台上的连接都以 `Unsupported`
/// 失败。默认 User-Agent 和 `http/cupertino` 相同。
pub fn client(app : @ui.App) -> @websocket.Client {
  @websocket.Client::new(
    app,
    Transport::{ app, session: session_new(), },
    user_agent=@http_cupertino.app_info().user_agent(),
  )
}
