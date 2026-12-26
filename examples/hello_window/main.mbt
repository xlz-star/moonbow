///|
/// 演示画面：滚轮可滚动活动列表，侧栏可以点，跟随系统的浅色、深色外观。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="Moonbow",
    width=@showcase.width,
    height=@showcase.height,
  )
  @platform.run(app, options, @showcase.mount_showcase)
}
