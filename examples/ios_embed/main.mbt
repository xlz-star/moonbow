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
  @ios.run(app, (window, app) => {
    @kit.setup(app)
    @kit.Theme::follow_system(window) |> ignore
    window.set_title("Moonbow 触控与原生视图")
    // 对话框画在根层上
    let demo = app.new_entity(Demo::new)
    window.set_root(app.new_entity(_ => @kit.Root::from_view(demo)))
  })
}
