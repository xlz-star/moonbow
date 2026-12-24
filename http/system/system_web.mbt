///|
/// 本平台的系统 HTTP 客户端：浏览器的 fetch。原生平台见 `system_native.mbt`。
pub fn client(app : @ui.App) -> @http.Client {
  @browser.client(app)
}
