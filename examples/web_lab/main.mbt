///|
/// Web 宿主的验收页：文本框（输入法、退格、选区、复制粘贴）、密码框、可长按选中的静态文字
/// （其中一段用文字光标，软键盘不能因此把它当成输入框）、捏合和旋转区（多指走
/// `Window::dispatch_pointer`）、文件放下区。每个区域把收到的事件写成文字，浏览器
/// 自动化测试按文字判断宿主有没有把事件送进框架。
struct Lab {
  input : @ui.Entity[@ui.TextInput]
  password : @ui.Entity[@ui.TextInput]
  mut pinch : String
  mut rotate : String
  mut taps : Int32
  mut dropped : String
}

///|
fn Lab::new(cx : @ui.Context[Lab]) -> Lab {
  {
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="在这里输入")
    }),
    password: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="至少 8 位", keyboard_type=Password)
    }),
    pinch: "捏合：—",
    rotate: "旋转：—",
    taps: 0,
    dropped: "放下：—",
  }
}

///|
fn zone(id : String, color : UInt32) -> @ui.Div {
  @ui.div()
  .id(id)
  .w(360.0)
  .h(96.0)
  .flex_col()
  .items_center()
  .justify_center()
  .rounded(12.0)
  .border(2.0)
  .border_color(@scene.rgb(0xCBD5E1U))
  .bg(@scene.rgb(color))
  .text_size(16.0)
  .text_color(@scene.rgb(0x0F172AU))
}

///|
pub impl @ui.Render for Lab with fn render(self, _window, cx) {
  @ui.div()
  .size_full()
  .flex_col()
  .items_center()
  .gap(14.0)
  .pt(20.0)
  .bg(@scene.rgb(0xF8FAFCU))
  .text_color(@scene.rgb(0x0F172AU))
  .child(@ui.div().text_size(20.0).font_weight(700).child("Moonbow Web 验收"))
  .child(@ui.div().w(360.0).child(self.input))
  .child(
    @ui.div()
    .id("password")
    .w(360.0)
    .a11y_field()
    .a11y_label("密码")
    .a11y_required()
    .child(self.password),
  )
  .child(
    @ui.div()
    .w(360.0)
    .flex_row()
    .justify_between()
    .child(@ui.text("长按可以选中的说明").selectable())
    .child(
      @ui.div()
      .cursor(Text)
      .child(@ui.text("文字光标的只读内容").selectable()),
    ),
  )
  .child(
    zone("pinch", 0xE0F2FEU)
    .on_pinch(
      cx.listener((this, e : @ui.PinchEvent, _, cx) => {
        match e {
          Begin(..) => this.pinch = "捏合：开始"
          Update(scale~, ..) =>
            this.pinch = "捏合：\{(scale * 100.0).round() / 100.0}"
          End(scale~, ..) =>
            this.pinch = "捏合：结束 \{(scale * 100.0).round() / 100.0}"
          Cancel => this.pinch = "捏合：取消"
        }
        cx.notify()
      }),
    )
    .on_rotate(
      cx.listener((this, e : @ui.RotateEvent, _, cx) => {
        match e {
          Begin(..) => this.rotate = "旋转：开始"
          Update(angle~, ..) =>
            this.rotate = "旋转：\{(angle * 100.0).round() / 100.0}"
          End(angle~, ..) =>
            this.rotate = "旋转：结束 \{(angle * 100.0).round() / 100.0}"
          Cancel => this.rotate = "旋转：取消"
        }
        cx.notify()
      }),
    )
    .on_two_finger_tap(
      cx.listener((this, p : @ui.Point, _, cx) => {
        this.taps += 1
        this.pinch = "双指轻点 \{this.taps}（\{p.x.round()}，\{p.y.round()}）"
        cx.notify()
      }),
    )
    .child(@ui.div().child(self.pinch))
    .child(@ui.div().child(self.rotate)),
  )
  .child(
    zone("drop", 0xFEF9C3U)
    .drag_over(@ui.external_paths, (s, _, _, _) => s.bg(@scene.rgb(0xBBF7D0U)))
    .on_drop(
      @ui.external_paths,
      cx.listener((this, e : @ui.ExternalPaths, _, cx) => {
        this.dropped = "放下 \{e.paths.length()} 个：" +
          e.paths.map(@web.dropped_file_name).join("、")
        cx.notify()
      }),
    )
    .child(@ui.div().child(self.dropped)),
  )
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  @web.run(app, (window, app) => {
    window.set_title("Moonbow Web 验收")
    window.set_root(app.new_entity(Lab::new))
  })
}
