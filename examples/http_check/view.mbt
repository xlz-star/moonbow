///|
/// 移动端的自检界面：启动后运行所有检查，逐项显示结果。
pub struct HttpCheckView {
  outcomes : Array[Outcome]
  scroll : @ui.ScrollHandle
  mut finished : Bool
}

///|
pub fn HttpCheckView::new(
  cx : @ui.Context[HttpCheckView],
  make_client : () -> @http.Client,
  base : String,
  platform : String,
) -> HttpCheckView {
  let this = cx.weak_entity()
  let notify = (f : (HttpCheckView) -> Unit) => {
    if this.upgrade() is Some(entity) {
      entity.update(cx.app(), (view, cx) => {
        f(view)
        cx.notify()
      })
    }
  }
  // 实体建好之后再开始，回调里才能更新它
  cx
  .app()
  .after(0.0, app => {
    run(
      app,
      make_client,
      base,
      platform,
      outcome => notify(view => view.outcomes.push(outcome)),
      _ => notify(view => view.finished = true),
    )
  })
  |> ignore
  { outcomes: [], scroll: @ui.ScrollHandle::new(), finished: false, }
}

///|
pub impl @ui.Render for HttpCheckView with fn render(self, _window, _cx) {
  let passed = self.outcomes.iter().filter(o => o.ok).count()
  let status = if self.finished {
    "完成：\{passed}/\{self.outcomes.length()} 通过"
  } else {
    "运行中：\{passed}/\{self.outcomes.length()} 通过"
  }
  let list = @ui.div()
    .flex_col()
    .gap(6.0)
    .p(16.0)
    .pt(56.0)
    .child(@ui.div().text_size(18.0).font_weight(700).child(status))
  for o in self.outcomes {
    list.child(
      @ui.div()
      .text_size(12.0)
      .text_color(
        if o.ok {
          @scene.rgb(0x15803DU)
        } else {
          @scene.rgb(0xB91C1CU)
        },
      )
      .child(
        "\{if o.ok { "通过" } else { "失败" }} \{o.name}：\{o.detail}",
      ),
    )
    |> ignore
  }
  @ui.div()
  .size_full()
  .bg(@scene.rgb(0xFFFFFFU))
  .text_color(@scene.rgb(0x0F172AU))
  .overflow_y_scroll(self.scroll)
  .child(list)
  .into_any()
}
