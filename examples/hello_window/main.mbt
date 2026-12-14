///|
/// 在窗口里显示演示视图：滚轮可滚动活动列表，按钮和侧栏有悬停样式。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="Moonbow",
    width=@showcase.width,
    height=@showcase.height,
    background=@showcase.background,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(app.new_entity(_ => @showcase.Showcase::new(app)))
  })
}
