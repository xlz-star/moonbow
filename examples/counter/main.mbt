///|
/// 计数器：M4 的验收示例。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @showcase.bind_counter_keys(app)
  let options = @platform.WindowOptions::new(
    title="计数器",
    width=@showcase.counter_width,
    height=@showcase.counter_height,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(app.new_entity(@showcase.Counter::new))
  })
}
