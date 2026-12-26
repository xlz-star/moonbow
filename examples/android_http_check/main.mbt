///|
/// `@http` 自检（Android）。先 `adb reverse tcp:8787 tcp:8787`，再用
/// tools/http_check/server.ts 起服务。
fn main {
  @android.run(@ui.App::new(), (window, app) => {
    @http_check.mount(window, app, () => @http_system.client(app), "android")
  })
}
