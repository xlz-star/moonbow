// 浏览器自带的 WebSocket。JS 部分在 web/runtime/websocket.js，用 `@web.run` 启动的应用自动
// 带上。
//
// 浏览器不能设置请求头、不能发 ping，也不提供握手失败的原因，见 docs/websocket.md。

///|
/// 登记事件入口，参数依次是连接编号、种类（见 `dispatch`）、数字和文字。
extern "wasm" fn js_register(
  entry : FuncRef[(Int32, Int32, Int32, String) -> Unit],
) = "moonbow" "websocket_register"

///|
/// `protocols` 用逗号分隔，没有时为空。
extern "wasm" fn js_open(id : Int32, url : String, protocols : String) = "moonbow" "websocket_open"

///|
extern "wasm" fn js_send_text(id : Int32, text : String) = "moonbow" "websocket_send_text"

///|
/// `packed` 是 `@jsbridge.pack_bytes` 打包的 `length` 个字节。
extern "wasm" fn js_send_bytes(id : Int32, packed : String, length : Int32) = "moonbow" "websocket_send_bytes"

///|
extern "wasm" fn js_buffered(id : Int32) -> Int32 = "moonbow" "websocket_buffered"

///|
extern "wasm" fn js_close(id : Int32, code : Int32, reason : String) = "moonbow" "websocket_close"

///|
extern "wasm" fn js_abort(id : Int32) = "moonbow" "websocket_abort"

///|
/// 还没结束的连接。JS 只能回调不带环境的函数，按编号找回接收端。
let live : Map[Int32, @websocket.Sink] = Map([])

///|
let next_id : Ref[Int32] = Ref(0)

///|
fn dispatch(id : Int32, kind : Int32, number : Int32, text : String) -> Unit {
  guard live.get(id) is Some(sink) else { return }
  match kind {
    0 => sink.opened(if text.is_empty() { None } else { Some(text) })
    1 => sink.text(text)
    2 => sink.binary(@jsbridge.unpack_bytes(text, number))
    3 => {
      live.remove(id)
      sink.closed(number, text)
    }
    _ => {
      live.remove(id)
      sink.failed(Unavailable)
    }
  }
}

///|
priv struct Link(Int32)

///|
impl @websocket.Link for Link with fn send_text(self, text) {
  js_send_text(self.0, text)
  true
}

///|
impl @websocket.Link for Link with fn send_bytes(self, data) {
  js_send_bytes(self.0, @jsbridge.pack_bytes(data), data.length())
  true
}

///|
impl @websocket.Link for Link with fn buffered(self) {
  js_buffered(self.0)
}

///|
impl @websocket.Link for Link with fn close(self, code, reason) {
  js_close(self.0, code, reason)
}

///|
impl @websocket.Link for Link with fn abort(self) {
  live.remove(self.0)
  js_abort(self.0)
}

///|
priv struct Transport {
  app : @ui.App
}

///|
impl @websocket.Transport for Transport with fn connect(self, handshake, sink) {
  if next_id.val == 0 {
    js_register((id, kind, number, text) => dispatch(id, kind, number, text))
  }
  next_id.val += 1
  let id = next_id.val
  if handshake.headers.is_empty() && handshake.ping_interval_ms == 0 {
    live.set(id, sink)
    js_open(id, handshake.url, handshake.protocols.join(","))
  } else {
    self.app.after(0.0, _ => sink.failed(Unsupported)) |> ignore
  }
  Link(id)
}

///|
impl @websocket.Transport for Transport with fn close(_) {
  ()
}

///|
/// 浏览器自带的 WebSocket。设置了请求头或心跳的连接以 `Unsupported` 失败。
pub fn client(app : @ui.App) -> @websocket.Client {
  @websocket.Client::new(app, Transport::{ app, })
}
