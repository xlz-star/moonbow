///|
/// `@http` 自检（浏览器）。先用 tools/http_check/server.ts 起服务，页面和服务不同源，
/// 顺带检查跨域请求。
fn main {
  @web.run(@ui.App::new(), (window, app) => {
    @http_check.mount(window, app, () => @http_system.client(app), "web")
  })
}
