///|
/// 本平台的系统 WebSocket 客户端：浏览器自带的 WebSocket。原生平台见
/// `system_native.mbt`。
pub fn client(app : @ui.App) -> @websocket.Client {
  @browser.client(app)
}
