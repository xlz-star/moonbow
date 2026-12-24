// 应用级的生命周期。窗口有没有键盘焦点看 `Window::is_active`；这里是整个应用在不在前台、会不会
// 马上被系统回收。各平台的对应关系见 `docs/lifecycle.md`。

///|
/// 应用的状态，见 `App::lifecycle`。
#derive(Eq, Debug)
pub(all) enum Lifecycle {
  /// 在前台，用户可以操作
  Active
  /// 看得见但不能操作：来电、系统弹窗、应用切换器，或者桌面上焦点在别的应用
  Inactive
  /// 看不见。移动端随时可能被系统直接结束，之后不再有通知
  Background
  /// 正常退出，马上结束
  Terminating
}

///|
fn Lifecycle::rank(self : Lifecycle) -> Int32 {
  match self {
    Active => 0
    Inactive => 1
    Background => 2
    Terminating => 3
  }
}

///|
/// 从这个状态往不同的 `target` 走一步。相邻状态按 `Active`、`Inactive`、`Background`、`Terminating` 排成一条线。
fn Lifecycle::toward(self : Lifecycle, target : Lifecycle) -> Lifecycle {
  let step = if target.rank() > self.rank() { 1 } else { -1 }
  match self.rank() + step {
    0 => Active
    1 => Inactive
    2 => Background
    _ => Terminating
  }
}

///|
priv struct LifecycleState {
  mut current : Lifecycle
  /// 已经排上队的最后一个状态
  mut queued : Lifecycle
  /// 不用 `Array`：它删除元素后仍留着引用，回调引用了应用自己时会成环
  observers : Map[Int32, (Lifecycle, App) -> Unit]
}

///|
/// 平台交来的应用级事件：生命周期、链接、恢复的状态。
priv struct HostState {
  lifecycle : LifecycleState
  links : LinkState
  restoration : Restoration
}

///|
fn HostState::new() -> HostState {
  {
    lifecycle: { current: Inactive, queued: Inactive, observers: Map([]), },
    links: LinkState::new(),
    restoration: Restoration::new(),
  }
}

///|
/// 应用现在的状态。启动后、还没到前台之前是 `Inactive`。
pub fn App::lifecycle(self : App) -> Lifecycle {
  self.host.lifecycle.current
}

///|
/// 状态改变时调用 `f`。每个状态通知一次，不重复，也不跳过中间的：从 `Active` 到
/// `Background` 先收到 `Inactive`，反过来也一样。
///
/// 移动端进入 `Background` 以后不再有帧和定时器，进程随时可能被结束，要保存的东西在回调里同步
/// 写完。
pub fn App::observe_lifecycle(
  self : App,
  f : (Lifecycle, App) -> Unit,
) -> Subscription {
  let key = self.next_id()
  let observers = self.host.lifecycle.observers
  observers[key] = f
  { cancel: Some(() => observers.remove(key)), }
}

///|
/// 同 `App::observe_lifecycle`，在本实体的更新中调用；实体释放时自动取消。
pub fn[T] Context::observe_lifecycle(
  self : Context[T],
  f : (T, Lifecycle, Context[T]) -> Unit,
) -> Subscription {
  let this = self.weak_entity()
  self.own(
    self.app.observe_lifecycle((state, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (value, cx) => f(value, state, cx))
      }
    }),
  )
}

///|
/// 平台层报告应用的状态，重复报告没有代价。正在更新实体时，等更新结束再通知。
pub fn App::set_lifecycle(self : App, state : Lifecycle) -> Unit {
  let life = self.host.lifecycle
  guard life.queued != state else { return }
  self.update(() => {
    while life.queued != state {
      let next = life.queued.toward(state)
      life.queued = next
      self.after_update(() => self.enter_lifecycle(next))
    }
  })
}

///|
fn App::enter_lifecycle(self : App, state : Lifecycle) -> Unit {
  let life = self.host.lifecycle
  life.current = state
  // 回调里可能增删观察者：新加的下一次才通知，删掉的不再调用
  for key in life.observers.keys().collect() {
    if life.observers.get(key) is Some(f) {
      f(state, self)
    }
  }
}
