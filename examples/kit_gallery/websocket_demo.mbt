// WebSocket 一页：对 tools/websocket_check/server.ts 起的服务逐项自检，核对各端行为一致。
// 进入页面不联网，点按钮才开始。

///|
/// 自检的地址、进度和结果。
pub struct WebSocketDemo {
  address : @ui.Entity[@ui.TextInput]
  outcomes : Array[@websocket_check.Outcome]
  mut running : Bool
}

///|
pub fn WebSocketDemo::new(cx : @ui.Context[WebSocketDemo]) -> WebSocketDemo {
  {
    address: cx.new_entity(input => {
      let address = @ui.TextInput::new(input, placeholder="ws://…", style_fn=() => {
        @kit.input_style()
      })
      address.set_text("ws://127.0.0.1:8789", input)
      address.set_a11y_label(Some("服务地址"), input)
      address
    }),
    outcomes: [],
    running: false,
  }
}

///|
fn WebSocketDemo::start(
  self : WebSocketDemo,
  cx : @ui.Context[WebSocketDemo],
) -> Unit {
  let app = cx.app()
  let this = cx.weak_entity()
  let update = (f : (WebSocketDemo) -> Unit) => {
    if this.upgrade() is Some(this) {
      this.update(app, (demo, cx) => {
        f(demo)
        cx.notify()
      })
    }
  }
  self.running = true
  self.outcomes.clear()
  cx.notify()
  @websocket_check.run(
    app,
    () => @websocket_system.client(app),
    @websocket_check.Platform::current(),
    self.address.read(app).text(),
    outcome => {
      println(outcome)
      update(demo => demo.outcomes.push(outcome))
    },
    _ => update(demo => demo.running = false),
  )
}

///|
pub impl @ui.Render for WebSocketDemo with fn render(self, _window, cx) {
  let theme = @kit.Theme::global()
  let c = theme.colors
  let passed = self.outcomes.iter().filter(outcome => outcome.ok).count()
  let entity = cx.entity()
  let summary = if self.outcomes.is_empty() && !self.running {
    "还没有运行"
  } else {
    "\{if self.running { "运行中" } else { "完成" }}：\{passed} / \{self.outcomes.length()} 通过"
  }
  let results = @kit.v_flex().gap(6.0)
  for outcome in self.outcomes {
    results.child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(if outcome.ok { c.success } else { c.danger })
      .child("\{outcome}"),
    )
    |> ignore
  }
  @ui.div()
  .p(16.0)
  .child(
    section(
      "WebSocket 自检", "先运行 tools/websocket_check/server.ts。手机上要把本机的 8789、8790 端口转发过去。",
    )
    .child(@ui.div().text_size(@kit.rem(0.875)).child(@ui.view(self.address)))
    .child(
      @kit.h_flex()
      .gap(12.0)
      .items_center()
      .child(
        @kit.Button::new("websocket-check")
        .primary()
        .label("运行自检")
        .loading(self.running)
        .on_click((_, app) => entity.update(app, (demo, cx) => demo.start(cx))),
      )
      .child(summary),
    )
    .child(results),
  )
  .into_any()
}
