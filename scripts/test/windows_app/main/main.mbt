///|
fn main {
  @windows_plugin_echo.marker()
  let app = @ui.App::new()
  let options = @platform.WindowOptions::new(
    title="PluginTest",
    width=480.0,
    height=320.0,
  )
  @platform.run(app, options, @app.mount)
}
