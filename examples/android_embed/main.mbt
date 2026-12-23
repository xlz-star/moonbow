///|
fn main {
  let app = @ui.App::new()
  @android.run(app, background=@scene.rgb(0xF8FAFCU), (window, app) => {
    window.set_title("Moonbow 触控与原生视图")
    window.set_root(app.new_entity(Demo::new))
  })
}
