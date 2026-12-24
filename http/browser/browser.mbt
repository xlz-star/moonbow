// 浏览器的 fetch。JS 部分在 web/runtime/http.js，用 `@web.run` 启动的应用自动带上。
//
// 浏览器不许网页设置某些请求头、看不到 Set-Cookie 和重定向响应，也不说明连接失败的原因，
// 见 README 的“HTTP 请求”。

///|
/// 登记事件入口，参数依次是请求编号、种类（见 `dispatch`）、数字和文字。
extern "wasm" fn js_register(
  entry : FuncRef[(Int32, Int32, Int32, String) -> Unit],
) = "moonbow" "http_register"

///|
/// `headers` 是依次排列的 `名字\0值\0`；`packed` 是 `@jsbridge.pack_bytes` 打包的
/// `length` 个字节，没有正文时 `length` 是 -1。
extern "wasm" fn js_start(
  id : Int32,
  url : String,
  verb : String,
  headers : String,
  packed : String,
  length : Int32,
  follow_redirects : Bool,
  credentials : Int32,
) = "moonbow" "http_start"

///|
extern "wasm" fn js_abort(id : Int32) = "moonbow" "http_abort"

///|
/// 还没结束的请求。JS 只能回调不带环境的函数，按编号找回接收端。
let live : Map[Int32, @http.Sink] = Map([])

///|
let next_id : Ref[Int32] = Ref(0)

///|
fn dispatch(id : Int32, kind : Int32, number : Int32, text : String) -> Unit {
  guard live.get(id) is Some(sink) else { return }
  match kind {
    0 => sink.head(number, parse_headers(text))
    1 => sink.chunk(@jsbridge.unpack_bytes(text, number)[:])
    2 => {
      live.remove(id)
      sink.finish(Ok(()))
    }
    _ => {
      live.remove(id)
      sink.finish(Err(Unavailable))
    }
  }
}

///|
fn parse_headers(block : String) -> Array[(String, String)] {
  let parts = block.split("\u0000").to_array()
  let headers = []
  for i = 0; i + 1 < parts.length(); i = i + 2 {
    headers.push((parts[i].to_owned(), parts[i + 1].to_owned()))
  }
  headers
}

///|
/// 浏览器自己保存的 Cookie 和 HTTP 登录信息要不要随请求发送，同 fetch 的 `credentials`。
pub(all) enum Credentials {
  /// 不发送，也不保存响应里的 Cookie
  Omit
  /// 只对页面自己的源发送，登录状态放在 Cookie 里的网站用它
  SameOrigin
  /// 跨域也发送，服务器要用 `Access-Control-Allow-Credentials` 允许
  Include
}

///|
priv struct Transport {
  credentials : Credentials
}

///|
impl @http.Transport for Transport with fn start(self, request, sink) {
  if next_id.val == 0 {
    js_register((id, kind, number, text) => dispatch(id, kind, number, text))
  }
  next_id.val += 1
  let id = next_id.val
  live.set(id, sink)
  let headers = StringBuilder()
  for entry in request.headers {
    // 由浏览器决定，网页不能设置
    if entry.0 != "Accept-Encoding" {
      headers.write_string("\{entry.0}\u0000\{entry.1}\u0000")
    }
  }
  js_start(
    id,
    request.url,
    request.verb,
    headers.to_string(),
    @jsbridge.pack_bytes(request.body[:]),
    if request.sends_body() {
      request.body.length()
    } else {
      -1
    },
    request.follow_redirects,
    match self.credentials {
      Omit => 0
      SameOrigin => 1
      Include => 2
    },
  )
  () => {
    if live.contains(id) {
      live.remove(id)
      js_abort(id)
    }
  }
}

///|
impl @http.Transport for Transport with fn close(_) {
  ()
}

///|
/// 用浏览器的 fetch 收发的客户端。和其他平台一样默认不带 Cookie，要用浏览器保存的登录
/// 状态时改 `credentials`。
pub fn client(app : @ui.App, credentials~ : Credentials = Omit) -> @http.Client {
  @http.Client::new(app, Transport::{ credentials, })
}
