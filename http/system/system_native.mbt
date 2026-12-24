// 按平台选系统网络栈（相当于 Flutter 应用里按 `Platform` 选 `CupertinoClient`、
// `OkHttpClient` 或 `IOClient`）。

///|
/// 本平台的系统 HTTP 客户端：macOS、iOS 用 NSURLSession，Android 用 OkHttp，
/// 鸿蒙用 Remote Communication Kit，Windows 用 WinHTTP，Linux 用 libcurl。浏览器见
/// `system_web.mbt`。
/// 默认 User-Agent 是 `<应用名>/<版本> (<系统> <版本>)`。
pub fn client(app : @ui.App) -> @http.Client {
  if @host.MACOS || @host.IOS {
    @cupertino.client(app)
  } else if @host.ANDROID {
    @okhttp.client(app)
  } else if @host.OHOS {
    @rcp.client(app)
  } else if @host.WINDOWS {
    @winhttp.client(app)
  } else {
    @curl.client(app)
  }
}
