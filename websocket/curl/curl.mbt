// Linux：运行时加载系统的 libcurl 建立连接（TCP、TLS、代理），握手和帧由
// internal/ws_session 在主线程上处理。不在链接时依赖 libcurl，没有安装时连接都以
// `Unsupported` 失败。

///|
priv type RawConnection

///|
extern "C" fn native_available() -> Bool = "moonbow_ws_curl_available"

///|
#borrow(url)
extern "C" fn native_connect(url : Bytes) -> RawConnection = "moonbow_ws_curl_connect"

///|
#borrow(connection)
extern "C" fn native_stream(connection : RawConnection) -> @background.Stream = "moonbow_ws_curl_stream"

///|
#borrow(connection, frame)
extern "C" fn native_send(
  connection : RawConnection,
  frame : Bytes,
  payload : Int32,
  urgent : Bool,
) -> Unit = "moonbow_ws_curl_send"

///|
#borrow(connection)
extern "C" fn native_buffered(connection : RawConnection) -> Int32 = "moonbow_ws_curl_buffered"

///|
#borrow(connection)
extern "C" fn native_consumed(connection : RawConnection, len : Int32) -> Unit = "moonbow_ws_curl_consumed"

///|
#borrow(connection)
extern "C" fn native_end(connection : RawConnection) -> Unit = "moonbow_ws_curl_end"

///|
#borrow(connection)
extern "C" fn native_abort(connection : RawConnection) -> Unit = "moonbow_ws_curl_abort"

///|
/// 能用：在 Linux 上（macOS 上也可以，供测试用），并且装有 libcurl 7.45 或更新的版本。
pub fn available() -> Bool {
  native_available()
}

///|
priv struct Connection(RawConnection)

///|
impl @ws_session.Stream for Connection with fn send(
  self,
  frame,
  payload,
  urgent,
) {
  native_send(self.0, frame, payload, urgent)
}

///|
impl @ws_session.Stream for Connection with fn buffered(self) {
  native_buffered(self.0)
}

///|
impl @ws_session.Stream for Connection with fn end(self) {
  native_end(self.0)
}

///|
impl @ws_session.Stream for Connection with fn abort(self) {
  native_abort(self.0)
}

///|
priv struct Transport {
  app : @ui.App
}

///|
impl @websocket.Transport for Transport with fn connect(self, handshake, sink) {
  // libcurl 只负责连接，按 http(s) 给它网址
  let url = "http" + handshake.url[2:].to_owned()
  let connection = native_connect(@http.c_string(url))
  let link = @ws_session.Link::new(
    self.app,
    handshake,
    sink,
    Connection(connection),
  )
  self.app.listen(
    native_stream(connection),
    (bytes, _) => {
      if bytes[0] == 0 {
        link.connected()
        return
      }
      let chunk = bytes[1:]
      link.receive(chunk)
      native_consumed(connection, chunk.length())
    },
    on_finished=(code, _) => link.finished(code),
  )
  link
}

///|
impl @websocket.Transport for Transport with fn close(_) {
  ()
}

///|
/// libcurl 客户端。只在 Linux 上、并且装有 libcurl 时可用（见 `available`），否则连接都以
/// `Unsupported` 失败。默认 User-Agent 和 `http/curl` 相同。
pub fn client(app : @ui.App) -> @websocket.Client {
  @websocket.Client::new(
    app,
    Transport::{ app, },
    user_agent=@http_curl.app_info().user_agent(),
  )
}
