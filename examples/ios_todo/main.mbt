///|
fn main {
  let app = @ui.App::new()
  @showcase.bind_todo_keys(app)
  @ios.run(app, background=@scene.rgb(0xF8FAFCU), (window, app) => {
    window.set_root(app.new_entity(cx => @showcase.Todo::touch(cx)))
  })
}
