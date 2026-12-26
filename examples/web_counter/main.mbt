///|
/// 在浏览器里运行的计数器：和 `examples/counter` 是同一份视图，只有宿主不同。
fn main {
  @web.run(@ui.App::new(), @showcase.mount_counter)
}
