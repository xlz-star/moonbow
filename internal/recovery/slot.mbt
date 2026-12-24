///|
/// 一个窗口的渲染器。创建、绘制、改尺寸任何一步出错都释放它，再按 `Backoff` 的节奏重建；窗口和
/// 应用状态不受影响。新渲染器没有任何纹理，第一次绘制时从 CPU 图集重新上传全部字形和图片。
pub struct Slot[R] {
  priv mut current : R?
  priv backoff : Backoff
  priv clock : () -> Double
  priv release : (R) -> Unit
  priv on_error : (String) -> Unit
}

///|
/// `clock` 的单位是毫秒，和 `App::now` 同一时间基；`on_error` 每轮连续失败只调用一次，在立即
/// 重建也失败之后。
pub fn[R] Slot::new(
  current? : R,
  clock~ : () -> Double,
  release~ : (R) -> Unit,
  on_error~ : (String) -> Unit,
) -> Slot[R] {
  { current, backoff: Backoff::new(), clock, release, on_error, }
}

///|
fn[R] Slot::fail(self : Slot[R], err : Error) -> Unit {
  self.release()
  if self.backoff.fail((self.clock)()) {
    (self.on_error)(err.to_string())
  }
}

///|
/// 现在有没有渲染器。
pub fn[R] Slot::is_ready(self : Slot[R]) -> Bool {
  self.current is Some(_)
}

///|
/// 没有渲染器、又没到重建的时候，就用 `create` 建一个。返回现在有没有渲染器：等待重建期间和
/// 创建失败时是 false。
pub fn[R] Slot::acquire(self : Slot[R], create : () -> R raise) -> Bool {
  if self.current is Some(_) {
    return true
  }
  if self.backoff.remaining((self.clock)()) > 0.0 {
    return false
  }
  self.current = Some(create()) catch {
    err => {
      self.fail(err)
      None
    }
  }
  self.current is Some(_)
}

///|
/// 用现有的渲染器做一步（改尺寸、查询上一帧的结果）。没有渲染器，或者出错、渲染器已经释放时
/// 返回 `None`。
pub fn[R, T] Slot::attempt(self : Slot[R], action : (R) -> T raise) -> T? {
  guard self.current is Some(renderer) else { return None }
  Some(action(renderer)) catch {
    err => {
      self.fail(err)
      None
    }
  }
}

///|
/// 呈现一帧，返回有没有成功；成功后失败次数清零。`draw` 的第二个参数为真时是出错之后的第一帧：
/// 要等 GPU 执行完并确认没有出错再返回，否则提交之后才报告的错误会让重试间隔一直从头算起。
pub fn[R] Slot::present(self : Slot[R], draw : (R, Bool) -> Unit raise) -> Bool {
  let recovering = self.backoff.is_failing()
  guard self.attempt(renderer => draw(renderer, recovering)) is Some(_) else {
    return false
  }
  self.backoff.reset()
  true
}

///|
/// 离下一次重建还有多少毫秒，0 表示现在就该重建；不需要重建时是 `None`。
pub fn[R] Slot::retry_in(self : Slot[R]) -> Double? {
  if self.current is None && self.backoff.is_failing() {
    Some(self.backoff.remaining((self.clock)()))
  } else {
    None
  }
}

///|
/// 出错之后正在等待下一次重建。这时没有画面可以更新，宿主不为动画重画，只响应输入、定时器和关闭。
pub fn[R] Slot::is_waiting(self : Slot[R]) -> Bool {
  self.retry_in() is Some(ms) && ms > 0.0
}

///|
/// 主动释放渲染器（退到后台、关闭窗口），不算失败。
pub fn[R] Slot::release(self : Slot[R]) -> Unit {
  if self.current is Some(renderer) {
    self.current = None
    (self.release)(renderer)
  }
}

///|
/// 宿主换了窗口，之前的失败不再算数：下一帧立即重建。
pub fn[R] Slot::reset(self : Slot[R]) -> Unit {
  self.backoff.reset()
}
