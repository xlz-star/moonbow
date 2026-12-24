///|
/// 用替身代替后台的工作端（`@worker.Pool`）：处理函数在 `pump`、`run_until_parked` 时执行，顺序和
/// 时间都可以重现，不启动线程和进程。`setup` 就是应用交给 `@worker.serve` 的函数。
///
/// 每个请求按假时钟隔 `latency` 毫秒完成。要检查等待期间的界面，给一个大于 0 的值，再用 `pump(ms~)`
/// 推进。在界面第一次发出请求之前调用。
pub fn Tester::serve_workers(
  self : Tester,
  setup : (@worker.Registry) -> Unit,
  latency~ : Double = 0.0,
) -> Unit {
  self.env.workers = Some(@worker.simulate(self.app, setup, latency~))
}

///|
/// 让正在使用的工作端崩溃：没有完成的请求以 `WorkerError::Crashed` 结束，工作端里的状态丢失，
/// 之后的请求启动新的。
pub fn Tester::crash_workers(self : Tester) -> Unit {
  if self.env.workers is Some(workers) {
    workers.crash()
  }
}
