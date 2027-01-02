///|
pub fn mount(window : @ui.Window, app : @ui.App) -> Unit {
  let root = app.new_entity(_ => Counter::{ count: 0 })
  window.set_root(root)
}

///|
priv struct Counter {
  count : Int32
}

///|
impl @ui.Render for Counter with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .flex_col()
  .items_center()
  .justify_center()
  .bg(@scene.rgb(0xFFFFFFU))
  .child("PluginTest")
  .child(self.count.to_string())
  .into_any()
}
