///|
/// 在鸿蒙上打开组件库展示页。主题跟随系统深浅色，kit 组件的文字和布局方向跟随系统语言。
/// 画布外的条带由宿主按 `Window::set_background` 的颜色换，画廊在渲染时按主题设置它。
fn main {
  if @worker.serve(@kit_gallery.register_workers) {
    return
  }
  let app = @ui.App::new()
  @kit.setup(app)
  @ohos.run(app, background=@kit_gallery.background(), (window, app) => {
    @kit.Theme::follow_system(window) |> ignore
    @kit_gallery.kit_gallery_root(app, window) |> ignore
  })
}
