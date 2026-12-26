///|
/// `@http` 自检（iOS 模拟器，与本机共用网络）。先用 tools/http_check/server.ts
/// 起服务。
fn main {
  @ios.run(@ui.App::new(), (window, app) => {
    @http_check.mount(window, app, () => @http_system.client(app), "ios")
  })
}
