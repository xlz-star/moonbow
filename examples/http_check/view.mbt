///|
/// 移动端和浏览器的自检界面：启动后运行所有检查，逐项显示结果。
pub struct HttpCheckView {
  outcomes : Array[Outcome]
  scroll : @ui.ScrollHandle
  mut finished : Bool
}

///|
/// 在窗口里打开自检，`platform` 是报告里的平台名。
pub fn mount(
  window : @ui.Window,
  app : @ui.App,
  make_client : () -> @http.Client,
  platform : String,
) -> Unit {
  @kit.Theme::follow_system(window) |> ignore
  window.set_title("HTTP 自检")
  window.set_root(
    app.new_entity(cx => {
      HttpCheckView::new(cx, make_client, "http://127.0.0.1:8787", platform)
    }),
  )
}

///|
pub fn HttpCheckView::new(
  cx : @ui.Context[HttpCheckView],
  make_client : () -> @http.Client,
  base : String,
  platform : String,
) -> HttpCheckView {
  cx.spawn((this, app) => {
    run(app, make_client, base, platform, outcome => {
      this.update(app, (view, cx) => {
        view.outcomes.push(outcome)
        cx.notify()
      })
    })
    |> ignore
    this.update(app, (view, cx) => {
      view.finished = true
      cx.notify()
    })
  })
  |> ignore
  { outcomes: [], scroll: @ui.ScrollHandle::new(), finished: false, }
}

///|
pub impl @ui.Render for HttpCheckView with fn render(self, window, _cx) {
  let c = @kit.Theme::global().colors
  window.set_background(c.background)
  let total = self.outcomes.length()
  let status = if self.finished { "完成" } else { "运行中" }
  let list = @kit.v_flex()
    .gap(6.0)
    .p(16.0)
    .child(
      @ui.div()
      .text_size(18.0)
      .font_weight(700)
      .child("\{status}：\{passed(self.outcomes)}/\{total} 通过"),
    )
  for o in self.outcomes {
    list.child(
      @ui.div()
      .text_size(12.0)
      .text_color(if o.ok { c.success } else { c.danger })
      .child(
        "\{if o.ok { "通过" } else { "失败" }} \{o.name}：\{o.detail}",
      ),
    )
    |> ignore
  }
  @ui.div()
  .size_full()
  .bg(c.background)
  .text_color(c.foreground)
  .overflow_y_scroll(self.scroll)
  .child(list)
  .into_any()
}
