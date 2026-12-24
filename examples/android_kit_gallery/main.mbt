///|
/// 在 Android 上打开组件库展示页。主题跟随系统深浅色，kit 组件的文字跟随系统语言，布局方向
/// 跟随语言方向（验收系统外观、语言切换时用）。画布外的条带（状态栏、导航栏、键盘后面）由
/// 宿主按 `Window::set_background` 的颜色换，画廊在渲染时按主题设置它。
fn main {
  if @worker.serve(@kit_gallery.register_workers) {
    return
  }
  let app = @ui.App::new()
  @kit.setup(app)
  @android.run(app, background=@kit_gallery.background(), (window, app) => {
    @kit.Theme::follow_system(window) |> ignore
    @kit_gallery.kit_gallery_root(app, window) |> ignore
  })
}
