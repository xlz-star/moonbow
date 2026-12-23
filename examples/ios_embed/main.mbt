///|
extern "C" fn register_webview() -> Unit = "moonbow_ios_register_webview"

///|
fn main {
  let app = @ui.App::new()
  // 框架不预先登记任何原生视图；WebView 工厂只属于这个示例（webview.c）。
  // 别的平台上没有这个 C 函数，按常量剪掉，`moon test` 才能在本机链接。
  if @host.IOS {
    register_webview()
  }
  @ios.run(app, background=@scene.rgb(0xF8FAFCU), (window, app) => {
    window.set_title("Moonbow 触控与原生视图")
    // kit 的对话框需要 Root 提供弹层层；Root 只包住应用的根视图
    window.set_root(
      app.new_entity(_ => @kit.Root::from_view(app.new_entity(Demo::new))),
    )
  })
}
