///|
extern "C" fn sleep_ms(ms : Int32) -> Unit = "moonbow_websocket_check_sleep_ms"

///|
extern "C" fn threads() -> Int32 = "moonbow_websocket_check_threads"

///|
extern "C" fn handles() -> Int32 = "moonbow_websocket_check_handles"

///|
/// 桌面上运行 `@websocket` 自检，不开窗口。
///
/// 用法：`moon run tools/websocket_check/cli --target native -- [--curl] [服务地址] [名字]`，
/// 服务地址默认 `ws://127.0.0.1:8789`（见 tools/websocket_check/server.ts），给了名字时只跑
/// 名字里含有它的检查。`--curl` 改用 Linux 的 libcurl 实现，在 macOS 上测试它。
fn main {
  let args = @env.args()[1:].to_owned()
  let curl = args.get(0) is Some("--curl")
  if curl {
    args.remove(0) |> ignore
  }
  let app = @ui.App::new()
  let finished = Ref(None)
  let platform = @websocket_check.Platform::current(resources=() => {
    (threads(), handles())
  })
  @websocket_check.run(
    app,
    () => {
      if curl {
        @websocket_curl.client(app)
      } else {
        @websocket_system.client(app)
      }
    },
    platform,
    args.get(0).unwrap_or("ws://127.0.0.1:8789"),
    outcome => println(outcome),
    outcomes => finished.val = Some(outcomes),
    only=args.get(1).unwrap_or(""),
  )
  // 没有窗口的事件循环：交付结果、触发定时器
  while finished.val is None {
    app.poll_background() |> ignore
    sleep_ms(2)
  }
  guard finished.val is Some(outcomes) else { return }
  let failed = outcomes.iter().filter(o => !o.ok).count()
  println("\{outcomes.length() - failed}/\{outcomes.length()} 通过")
  if failed > 0 {
    @env.exit(1)
  }
}
