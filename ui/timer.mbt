// 定时器：到点后在主线程的一次更新中调用回调。和后台任务、消息流一起由
// `App::poll_background` 交付；窗口程序里平台层按 `App::next_timer_at` 设置事件
// 循环的唤醒时间，离屏渲染和测试里循环调用 `poll_background`。

///|
/// 定时器的句柄，用来取消。
pub struct Timer {
  priv app : App
  priv id : Int32
}

///|
priv struct PendingTimer {
  id : Int32
  /// 到点的时间（毫秒，`App::now` 的时间基）
  at : Double
  callback : (App) -> Unit
}

///|
/// `delay` 毫秒后在主线程的一次更新中调用 `callback`。
pub fn App::after(
  self : App,
  delay : Double,
  callback : (App) -> Unit,
) -> Timer {
  let id = self.next_id()
  self.timers.set(id, { id, at: self.now() + delay, callback, })
  { app: self, id, }
}

///|
/// 同 `App::after`，回调在本实体的更新中调用；实体已经释放时不调用。
pub fn[T] Context::after(
  self : Context[T],
  delay : Double,
  callback : (T, Context[T]) -> Unit,
) -> Timer {
  let this = self.weak_entity()
  self.app.after(delay, app => {
    if this.upgrade() is Some(this) {
      this.update(app, (state, cx) => callback(state, cx))
    }
  })
}

///|
/// 取消定时器；已经调用过的不受影响。
pub fn Timer::cancel(self : Timer) -> Unit {
  self.app.timers.remove(self.id)
}

///|
/// 还没到点（或到点了还没交付）。
pub fn Timer::is_pending(self : Timer) -> Bool {
  self.app.timers.contains(self.id)
}

///|
/// 最早的定时器到点的时间；没有定时器时是 `None`。有 `App::spawn` 的任务等着执行时
/// 是现在，平台层据此马上再跑一轮。
pub fn App::next_timer_at(self : App) -> Double? {
  if self.has_task_work() {
    return Some(self.now())
  }
  let mut next : Double? = None
  for _, timer in self.timers {
    if !(next is Some(at) && at <= timer.at) {
      next = Some(timer.at)
    }
  }
  next
}

///|
/// 按时间顺序调用到点的定时器，返回调用了几个。回调里新建的定时器留到下一次，
/// 免得零延迟的定时器反复触发；回调里取消的定时器不再调用。
fn App::fire_timers(self : App) -> Int32 {
  guard !self.timers.is_empty() else { return 0 }
  let now = self.now()
  let due = []
  for _, timer in self.timers {
    if timer.at <= now {
      due.push(timer)
    }
  }
  // 时间相同的按登记的顺序
  due.sort_by((a, b) => {
    let order = a.at.compare(b.at)
    if order == 0 {
      a.id.compare(b.id)
    } else {
      order
    }
  })
  let mut fired = 0
  for timer in due {
    if self.timers.contains(timer.id) {
      self.timers.remove(timer.id)
      fired += 1
      self.update(() => (timer.callback)(self))
    }
  }
  fired
}
