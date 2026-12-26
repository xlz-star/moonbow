///|
/// 计数器窗口的逻辑尺寸。
pub let counter_width : Float = 420.0

///|
pub let counter_height : Float = 300.0

///|
let increment : @ui.Action = @ui.action("counter::increment")

///|
let decrement : @ui.Action = @ui.action("counter::decrement")

///|
let reset : @ui.Action = @ui.action("counter::reset")

///|
/// 计数器的按键：焦点在计数器内时 `+` / `=` / 上箭头加一，`-` / 下箭头减一，`r` 清零。
/// 按钮的回车和空格由 `@kit.setup` 登记。
pub fn setup_counter(app : @ui.App) -> Unit {
  @kit.setup(app)
  app.bind_keys([
    @ui.KeyBinding::new("=", increment, context="Counter"),
    @ui.KeyBinding::new("+", increment, context="Counter"),
    @ui.KeyBinding::new("up", increment, context="Counter"),
    @ui.KeyBinding::new("-", decrement, context="Counter"),
    @ui.KeyBinding::new("down", decrement, context="Counter"),
    @ui.KeyBinding::new("r", reset, context="Counter"),
  ])
}

///|
/// 在窗口里打开计数器。各平台的入口都只调用它，要做的初始化写在这里。
pub fn mount_counter(window : @ui.Window, app : @ui.App) -> Unit {
  setup_counter(app)
  @kit.Theme::follow_system(window) |> ignore
  window.set_title("计数器")
  window.set_root(app.new_entity(Counter::new))
}

///|
/// 计数器视图：三个按钮，支持鼠标点击、按键绑定和 Tab 切换焦点。
pub struct Counter {
  mut count : Int32
  focus : @ui.FocusHandle
}

///|
pub fn Counter::new(cx : @ui.Context[Counter]) -> Counter {
  { count: 0, focus: cx.focus_handle(), }
}

///|
pub fn Counter::count(self : Counter) -> Int32 {
  self.count
}

///|
fn Counter::set(
  self : Counter,
  count : Int32,
  cx : @ui.Context[Counter],
) -> Unit {
  self.count = count
  cx.notify()
}

///|
pub impl @ui.Render for Counter with fn render(self, window, cx) {
  let colors = @kit.Theme::global().colors
  window.set_background(colors.background)
  // 没有元素获得焦点时按键只到根节点，计数器的按键绑定不生效；先把焦点给自己
  if window.focused_id() is None {
    self.focus.focus(window)
  }
  let add = cx.handler((this, _, cx) => this.set(this.count + 1, cx))
  let subtract = cx.handler((this, _, cx) => this.set(this.count - 1, cx))
  let clear = cx.handler((this, _, cx) => this.set(0, cx))
  @kit.v_flex()
  .size_full()
  .items_center()
  .justify_center()
  .gap(16.0)
  .bg(colors.background)
  .text_color(colors.foreground)
  .track_focus(self.focus)
  .key_context("Counter")
  .on_action(increment, add)
  .on_action(decrement, subtract)
  .on_action(reset, clear)
  .child(
    @ui.div()
    .id("count")
    .a11y_live(Polite)
    .text_size(64.0)
    .font_weight(700)
    .text_color(if self.count < 0 { colors.danger } else { colors.foreground })
    .child("\{self.count}"),
  )
  .child(
    @kit.h_flex()
    .gap(12.0)
    .child(
      @kit.Button::new("decrement")
      .label("减一 −")
      .outline()
      .on_click(subtract),
    )
    .child(@kit.Button::new("reset").label("清零").outline().on_click(clear))
    .child(
      @kit.Button::new("increment").label("加一 +").primary().on_click(add),
    ),
  )
  .child(
    @ui.div()
    .text_size(@kit.rem(0.75))
    .text_color(colors.muted_foreground)
    .child("按 + / − / R 改数；Tab 切换按钮，回车或空格触发"),
  )
  .into_any()
}
