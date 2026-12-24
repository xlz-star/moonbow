///|
/// `@http` 自检（浏览器）。先用 tools/http_check/server.ts 起服务，页面和服务不同源，
/// 顺带检查跨域请求。
fn main {
  let app = @ui.App::new()
  @web.run(app, (window, app) => {
    window.set_title("HTTP 自检")
    window.set_root(
      app.new_entity(cx => {
        @http_check.HttpCheckView::new(
          cx,
          () => @http_system.client(app),
          "http://127.0.0.1:8787",
          "web",
        )
      }),
    )
  })
}
