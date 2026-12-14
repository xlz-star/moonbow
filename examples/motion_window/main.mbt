///|
/// 在窗口里打开动画演示。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="Moonbow 动画",
    width=@motion.width,
    height=@motion.height,
    background=@motion.background,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(app.new_entity(@motion.MotionDemo::new))
  })
}
