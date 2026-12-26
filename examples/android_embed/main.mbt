///|
fn main {
  @android.run(@ui.App::new(), (window, app) => {
    @kit.setup(app)
    @kit.Theme::follow_system(window) |> ignore
    window.set_title("Moonbow 触控与原生视图")
    window.set_root(app.new_entity(Demo::new))
  })
}
