///|
/// 在浏览器里运行的计数器：和 `examples/counter` 是同一份视图，只有宿主不同。
fn main {
  let app = @ui.App::new()
  @showcase.bind_counter_keys(app)
  @web.run(app, (window, app) => {
    window.set_title("计数器")
    window.set_root(app.new_entity(@showcase.Counter::new))
  })
}
