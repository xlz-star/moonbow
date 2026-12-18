///|
/// `@http` 自检（鸿蒙）。先 `hdc rport tcp:8787 tcp:8787`，再用
/// tools/http_check/server.ts 起服务。
fn main {
  let app = @ui.App::new()
  @ohos.run(app, (window, app) => {
    window.set_root(
      app.new_entity(cx => {
        @http_check.HttpCheckView::new(
          cx,
          () => @http_system.client(app),
          "http://127.0.0.1:8787",
          "ohos",
        )
      }),
    )
  })
}
