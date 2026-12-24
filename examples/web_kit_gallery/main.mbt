///|
/// 在浏览器里运行的组件库展示页：和 `examples/kit_gallery` 是同一份视图。
fn main {
  if @worker.serve(@kit_gallery.register_workers) {
    return
  }
  let app = @ui.App::new()
  @kit.setup(app)
  @web.run(app, background=@kit_gallery.background(), (window, app) => {
    window.set_title("Moonbow 组件库")
    @kit.Theme::follow_system(window) |> ignore
    @kit_gallery.kit_gallery_root(app, window) |> ignore
  })
}
