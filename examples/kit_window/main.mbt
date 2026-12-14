///|
/// 在窗口里打开组件库展示页。主题先按系统外观选浅色或深色，之后用页面右上角
/// 的开关切换；标题栏中间的标签栏切换各组组件的演示页。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @kit.setup(app)
  let options = @platform.WindowOptions::new(
    title="Moonbow 组件库",
    width=@kit_gallery.width,
    height=860.0,
    background=@kit_gallery.background(),
  )
  @platform.run(app, options, (window, app) => {
    @kit.Theme::sync_system_appearance(window)
    @kit_gallery.kit_gallery_root(app, window) |> ignore
  })
}
