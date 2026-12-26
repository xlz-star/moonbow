///|
/// 待办：输入框（支持拼音输入法）、按钮和虚拟列表。视图在 `examples/showcase`，手机共用。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="待办",
    width=@showcase.todo_width,
    height=@showcase.todo_height,
  )
  @platform.run(app, options, @showcase.mount_todo)
}
