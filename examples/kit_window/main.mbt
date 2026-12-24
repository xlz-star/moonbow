///|
/// 在窗口里打开组件库展示页。主题跟随系统外观，运行中切换也会变；页面右上角的开关可以
/// 临时换成另一种，到下次系统外观变化为止。标题栏中间的标签栏切换各组组件的演示页。窗口的
/// 位置、大小和最大化状态存进 `prefs`，下次启动回到原处。
fn main {
  if @worker.serve(@kit_gallery.register_workers) {
    return
  }
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @kit.setup(app)
  @paths.set_app_id("com.moonbow.kit-window")
  let prefs = @prefs.open(app) catch {
    error => {
      println("设置打不开，这次不保存窗口位置：\{error}")
      @prefs.memory()
    }
  }
  let placement = match prefs.get_string("window") {
    Some(text) => @ui.WindowPlacement::decode(text)
    None => None
  }
  let options = @platform.WindowOptions::new(
    title="Moonbow 组件库",
    width=@kit_gallery.width,
    height=860.0,
    background=@kit_gallery.background(),
    placement?,
  )
  @platform.run(app, options, (window, app) => {
    @kit.Theme::follow_system(window) |> ignore
    @kit_gallery.kit_gallery_root(app, window) |> ignore
    window.observe_geometry((_, window, _) => {
      if window.placement() is Some(placement) {
        prefs.set_string("window", placement.encode())
      }
    })
    |> ignore
  })
}
