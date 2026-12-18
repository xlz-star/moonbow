///|
/// `@http` 自检（iOS 模拟器，与本机共用网络）。先用 tools/http_check/server.ts
/// 起服务。
fn main {
  let app = @ui.App::new()
  @ios.run(app, (window, app) => {
    window.set_root(
      app.new_entity(cx => {
        @http_check.HttpCheckView::new(
          cx,
          () => @http_system.client(app),
          "http://127.0.0.1:8787",
          "ios",
        )
      }),
    )
  })
}
