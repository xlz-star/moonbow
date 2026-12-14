///|
/// 待办：M5 的验收示例（输入框 + 列表 + 按钮，支持拼音输入中文）。
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @showcase.bind_todo_keys(app)
  let options = @platform.WindowOptions::new(
    title="待办",
    width=@showcase.todo_width,
    height=@showcase.todo_height,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(app.new_entity(@showcase.Todo::new))
  })
}
