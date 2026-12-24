///|
/// 本平台的系统 WebSocket 客户端：macOS、iOS 用 NSURLSession，Android 用 OkHttp，鸿蒙用
/// Network Kit，Windows 用 WinHTTP，Linux 用 libcurl，浏览器用自带的 WebSocket。各平台的
/// 差别见 docs/websocket.md。
pub fn client(app : @ui.App) -> @websocket.Client {
  if @host.MACOS || @host.IOS {
    @cupertino.client(app)
  } else if @host.ANDROID {
    @okhttp.client(app)
  } else if @host.OHOS {
    @netstack.client(app)
  } else if @host.WINDOWS {
    @winhttp.client(app)
  } else {
    @curl.client(app)
  }
}
