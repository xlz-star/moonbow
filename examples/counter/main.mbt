///|
/// 计数器：鼠标、按键绑定和 Tab 切换焦点。视图在 `examples/showcase`，手机和网页共用。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="计数器",
    width=@showcase.counter_width,
    height=@showcase.counter_height,
  )
  @platform.run(app, options, @showcase.mount_counter)
}
