// 渲染出错后的恢复：各端宿主共用的重试节奏和渲染器持有者。这里不碰时钟、窗口和图形接口，
// 时间由调用方传入（毫秒，和 `App::now` 同一时间基）。

///|
/// 连续失败时的重试节奏：第一次失败后立即重建，再失败等 250 毫秒，然后 1 秒，之后每 4 秒
/// 一次；成功呈现一帧就从头算起。
pub struct Backoff {
  priv mut failures : Int32
  /// 最近一次失败的时间，和从那时起要等多久
  priv mut failed_at : Double
  priv mut delay : Double
}

///|
pub fn Backoff::new() -> Backoff {
  { failures: 0, failed_at: 0.0, delay: 0.0, }
}

///|
/// 记一次失败，返回这时该不该把错误报给应用：每轮连续失败只在“立即重建也失败”时报一次。
pub fn Backoff::fail(self : Backoff, now : Double) -> Bool {
  self.delay = match self.failures {
    0 => 0.0
    1 => 250.0
    2 => 1000.0
    _ => 4000.0
  }
  self.failed_at = now
  self.failures += 1
  self.failures == 2
}

///|
/// 成功呈现了一帧，或窗口已经换掉、之前的失败不再算数。
pub fn Backoff::reset(self : Backoff) -> Unit {
  self.failures = 0
}

///|
/// 有失败还没恢复。
pub fn Backoff::is_failing(self : Backoff) -> Bool {
  self.failures > 0
}

///|
/// 离下一次重建还有多少毫秒，0 表示现在就可以绘制。系统时间被往回调时不再等：macOS 的
/// 事件循环用的是墙上时间，照着旧的时刻等可能等上几个小时。
pub fn Backoff::remaining(self : Backoff, now : Double) -> Double {
  if self.failures == 0 {
    return 0.0
  }
  let elapsed = now - self.failed_at
  if elapsed < 0.0 {
    0.0
  } else {
    (self.delay - elapsed).max(0.0)
  }
}
