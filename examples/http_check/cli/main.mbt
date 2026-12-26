///|
extern "C" fn sleep_ms(ms : Int32) -> Unit = "moonbow_example_sleep_ms"

///|
/// 桌面上运行 `@http` 自检，不开窗口。
///
/// 用法：`moon run examples/http_check/cli --target native -- [服务地址] [平台名]`，
/// 服务地址默认 `http://127.0.0.1:8787`（见 tools/http_check/server.ts）。
fn main {
  let args = @env.args()
  let base = args.get(1).unwrap_or("http://127.0.0.1:8787")
  let platform = args.get(2).unwrap_or("desktop")
  let app = @ui.App::new()
  let task = app.spawn(app => {
    @http_check.run(app, () => @http_system.client(app), base, platform, o => {
      println("\{if o.ok { "PASS" } else { "FAIL" }} \{o.name}：\{o.detail}")
    })
  })
  // 没有窗口的事件循环：交付结果、触发定时器
  let finished = Ref(None)
  app.spawn(_ => finished.val = Some(task.wait())) |> ignore
  while finished.val is None {
    app.poll_background() |> ignore
    sleep_ms(5)
  }
  guard finished.val is Some(outcomes) else { return }
  let passed = @http_check.passed(outcomes)
  println("\{passed}/\{outcomes.length()} 通过")
  if passed < outcomes.length() {
    @env.exit(1)
  }
}
