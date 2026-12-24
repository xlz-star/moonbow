// 工作端和宿主之间的接口：原生端是 `worker.c` 的线程和进程，浏览器里是 Web Worker
// （`web/runtime/worker.js`）。给应用用的接口在 `@worker`。

///|
/// 工作端发回的消息种类，和 `worker.c`、`web/runtime/worker.js` 一致。
pub(all) enum ReplyKind {
  /// 已经执行到 `@worker.serve`
  Ready
  Progress
  Done
  /// 处理函数抛出错误，内容是说明
  Failed
  /// 没有登记这个名字
  Unknown
  /// 开始之前就取消了，没有执行
  Dropped
}

///|
fn ReplyKind::code(self : ReplyKind) -> Int32 {
  match self {
    Ready => 0
    Progress => 1
    Done => 2
    Failed => 3
    Unknown => 4
    Dropped => 5
  }
}

///|
pub fn ReplyKind::from_code(code : Int32) -> ReplyKind {
  match code {
    0 => Ready
    1 => Progress
    2 => Done
    3 => Failed
    4 => Unknown
    5 => Dropped
    _ => abort("工作端发来了未知的消息：\{code}")
  }
}

///|
/// 各平台的 `run` 开头调用：在工作端里返回 `true` 并打印原因，这时不能启动界面。走到这里
/// 说明应用的 main 在启动界面之前没有调用 `@worker.serve`。
pub fn refuse_ui() -> Bool {
  guard is_worker() else { return false }
  println(
    "Moonbow: 工作端不能启动界面。main 的第一句要调用 @worker.serve，见 docs/worker.md",
  )
  true
}
