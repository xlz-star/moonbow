// 焦点变化事件（与 GPUI 的 `on_focus`、`on_blur`、`on_focus_in`、`on_focus_out`、
// `on_focus_lost` 相同）。
//
// 焦点路径是上一帧分发树里，从根到获得焦点的元素、途中带焦点句柄的节点的
// 句柄编号。每帧画完时（`end_interaction_frame`）和上一帧的路径比较，路径变了
// 就按订阅的顺序投递事件；分发鼠标松开之前也投递一次，这样同一帧里按下又松开时，
// 失去焦点的回调仍然先于点击。事件不会在 `focus()`、按键分发这些过程中途调用
// 监听者；监听者里再改焦点会请求重绘，下一帧接着投递。窗口不在前台时路径按空算，
// 窗口失去、重新得到前台时元素同样收到失焦、得焦事件。
//
// 元素（`Div::on_focus` 等）上的监听者记在键盘分发节点上，缓存视图重放时一起
// 重放；窗口上的订阅（`Window::on_focus` 等）跨帧保留。

///|
/// 焦点变化事件。编号是 `FocusHandle::id`；窗口不在前台时按没有焦点算。
#derive(Eq, Debug)
pub(all) struct FocusEvent {
  /// 变化前获得焦点的元素；之前没有焦点时为 `None`
  blurred : Int32?
  /// 变化后获得焦点的元素；没有焦点时为 `None`
  focused : Int32?
}

///|
priv enum FocusKind {
  /// 句柄本身得到焦点
  Focus
  /// 句柄本身失去焦点
  Blur
  /// 句柄或它里面的元素得到焦点
  FocusIn
  /// 焦点离开句柄和它里面的所有元素
  FocusOut
}

///|
/// 元素上登记的焦点监听者，挂在它的键盘分发节点上。
priv struct FocusNodeListener {
  kind : FocusKind
  handler : (FocusEvent, Window, App) -> Unit
}

///|
/// 窗口上的焦点订阅。
priv struct FocusSubscription {
  key : Int32
  kind : FocusKind
  /// 订阅的焦点句柄编号
  target : Int32
  handler : (FocusEvent, Window, App) -> Unit
}

///|
/// 窗口的焦点事件状态。
priv struct FocusEvents {
  /// 上一帧的焦点路径，从根到获得焦点的元素
  mut chain : Array[Int32]
  /// 上一帧窗口在前台
  mut active : Bool
  listeners : Array[FocusSubscription]
  lost_listeners : Array[(Int32, (Window, App) -> Unit)]
  /// 最近一次丢失焦点时，见 `Window::focus_lost_restore_target`
  mut lost_target : FocusHandle?
}

///|
fn FocusEvents::new() -> FocusEvents {
  {
    chain: [],
    active: true,
    listeners: [],
    lost_listeners: [],
    lost_target: None,
  }
}

///|
fn FocusKind::matches(
  self : FocusKind,
  target : Int32,
  before : Array[Int32],
  after : Array[Int32],
) -> Bool {
  match self {
    Focus => before.last() != Some(target) && after.last() == Some(target)
    Blur => before.last() == Some(target) && after.last() != Some(target)
    FocusIn => !before.contains(target) && after.contains(target)
    FocusOut => before.contains(target) && !after.contains(target)
  }
}

///|
/// 焦点路径：本帧分发树里，从根到获得焦点的元素、途中带焦点句柄的节点的
/// 句柄编号。没有焦点，或者获得焦点的元素不在树里时为空。
fn Window::focus_chain(self : Window) -> Array[Int32] {
  guard self.focused is Some(id) else { return [] }
  guard self.focus_node(id) is Some(start) else { return [] }
  let chain = []
  let mut node = start
  while node >= 0 {
    if self.dispatch_nodes[node].focus_id is Some(id) {
      chain.push(id)
    }
    node = self.dispatch_nodes[node].parent
  }
  chain.rev_in_place()
  chain
}

///|
/// `lost` 是丢失焦点前的焦点路径：从最近的祖先起，找到本帧仍在树里的那个句柄。
fn Window::rendered_ancestor(
  self : Window,
  lost : Array[Int32],
) -> FocusHandle? {
  let mut i = lost.length() - 2
  while i >= 0 {
    if self.focus_node(lost[i]) is Some(node) {
      return self.dispatch_nodes[node].focus
    }
    i -= 1
  }
  None
}

///|
/// 每帧画完时对照上一帧的焦点路径，投递焦点事件：先是丢失焦点，再是句柄上的
/// 事件（窗口上的订阅按订阅顺序，然后是元素上的监听者按树里的顺序）。
fn Window::dispatch_focus_events(self : Window) -> Unit {
  let state = self.focus_events
  let previous = state.chain
  let previous_active = state.active
  let current = self.focus_chain()
  let active = self.active
  state.chain = current
  state.active = active
  state.lost_target = None
  // 获得焦点的元素不再出现在树里（或者取消了焦点）：路径从有变成空
  if !previous.is_empty() && current.is_empty() {
    state.lost_target = self.rendered_ancestor(previous)
    for entry in state.lost_listeners.copy() {
      if state.lost_listeners.any(other => other.0 == entry.0) {
        (entry.1)(self, self.app)
      }
    }
  }
  let before = if previous_active { previous } else { [] }
  let after = if active { current } else { [] }
  if before == after {
    return
  }
  let event : FocusEvent = { blurred: before.last(), focused: after.last(), }
  // 先挑出要调用的，监听者里再订阅、取消订阅都不影响本轮
  let calls : Array[(Int32?, (FocusEvent, Window, App) -> Unit)] = []
  for subscription in state.listeners {
    if subscription.kind.matches(subscription.target, before, after) {
      calls.push((Some(subscription.key), subscription.handler))
    }
  }
  for node in self.dispatch_nodes {
    if node.focus_id is Some(target) {
      for listener in node.focus_listeners {
        if listener.kind.matches(target, before, after) {
          calls.push((None, listener.handler))
        }
      }
    }
  }
  for call in calls {
    let (key, handler) = call
    if key is Some(key) && !state.listeners.any(other => other.key == key) {
      continue
    }
    handler(event, self, self.app)
  }
}

///|
fn Window::add_focus_subscription(
  self : Window,
  kind : FocusKind,
  handle : FocusHandle,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Subscription {
  let key = self.app.next_id()
  let listeners = self.focus_events.listeners
  listeners.push({ key, kind, target: handle.id, handler, })
  { cancel: Some(() => listeners.retain(other => other.key != key)), }
}

///|
/// 订阅：`handle` 所在的元素得到焦点（焦点就在它自己身上，不含它里面的元素）。
/// 事件在焦点变化之后的那一帧画完时投递，或者在此之前的鼠标松开分发之前投递，
/// 按订阅的顺序；监听者里改焦点会请求重绘。窗口不在前台时按没有焦点算。
pub fn Window::on_focus(
  self : Window,
  handle : FocusHandle,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Subscription {
  self.add_focus_subscription(Focus, handle, handler)
}

///|
/// 订阅：`handle` 所在的元素失去焦点（焦点本来在它自己身上，现在不在了；
/// 移到它里面的元素上也算）。时机同 `on_focus`。
pub fn Window::on_blur(
  self : Window,
  handle : FocusHandle,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Subscription {
  self.add_focus_subscription(Blur, handle, handler)
}

///|
/// 订阅：焦点移进 `handle` 所在的元素，或者它里面的元素（原来在它们外面）。
/// 在它们里面移动不触发。时机同 `on_focus`。
pub fn Window::on_focus_in(
  self : Window,
  handle : FocusHandle,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Subscription {
  self.add_focus_subscription(FocusIn, handle, handler)
}

///|
/// 订阅：焦点离开 `handle` 所在的元素和它里面的所有元素。事件里的 `blurred`
/// 是离开前获得焦点的那个元素。时机同 `on_focus`。
pub fn Window::on_focus_out(
  self : Window,
  handle : FocusHandle,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Subscription {
  self.add_focus_subscription(FocusOut, handle, handler)
}

///|
/// 订阅：丢失焦点——上一帧有获得焦点的元素，这一帧它不在树里了（被移除了），
/// 或者调用了 `Window::blur`。回调里可以用 `Window::focus_lost_restore_target`
/// 取回一个还在树里的祖先，把焦点交给它。时机同 `on_focus`，先于这一帧的
/// 其它焦点事件。
pub fn Window::on_focus_lost(
  self : Window,
  handler : (Window, App) -> Unit,
) -> Subscription {
  let key = self.app.next_id()
  let listeners = self.focus_events.lost_listeners
  listeners.push((key, handler))
  { cancel: Some(() => listeners.retain(other => other.0 != key)), }
}

///|
/// 最近一次丢失焦点时，丢失焦点的元素在上一帧里的祖先中、离它最近的那个这一帧
/// 仍在树里的焦点句柄；一个也没有时为 `None`。在 `on_focus_lost` 的回调里调用，
/// 下一帧画完时清除。
pub fn Window::focus_lost_restore_target(self : Window) -> FocusHandle? {
  self.focus_events.lost_target
}

///|
/// `other` 所在的元素是不是这个句柄所在的元素本身，或者它里面的元素（按上一帧
/// 的分发树）。
pub fn FocusHandle::contains(
  self : FocusHandle,
  other : FocusHandle,
  window : Window,
) -> Bool {
  match (window.focus_node(self.id), window.focus_node(other.id)) {
    (Some(outer), Some(inner)) => window.node_within(inner, outer)
    _ => false
  }
}

///|
/// 元素得到焦点（焦点就在它自己身上）时调用，需要先用 `track_focus` 给元素
/// 一个焦点句柄。时机和顺序见 `Window::on_focus`，窗口上的订阅先于元素上的。
pub fn Div::on_focus(
  self : Div,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.focus_listeners = list_with(ia.focus_listeners, { kind: Focus, handler, })
  self
}

///|
/// 元素失去焦点时调用，见 `Window::on_blur`。需要先用 `track_focus`。
pub fn Div::on_blur(
  self : Div,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.focus_listeners = list_with(ia.focus_listeners, { kind: Blur, handler, })
  self
}

///|
/// 焦点移进元素或它里面的元素时调用，见 `Window::on_focus_in`。需要先用
/// `track_focus`。
pub fn Div::on_focus_in(
  self : Div,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.focus_listeners = list_with(ia.focus_listeners, { kind: FocusIn, handler, })
  self
}

///|
/// 焦点离开元素和它里面的所有元素时调用，见 `Window::on_focus_out`。需要先用
/// `track_focus`。
pub fn Div::on_focus_out(
  self : Div,
  handler : (FocusEvent, Window, App) -> Unit,
) -> Div {
  let ia = self.ia()
  ia.focus_listeners = list_with(ia.focus_listeners, {
    kind: FocusOut,
    handler,
  })
  self
}

///|
/// 本实体订阅 `handle` 得到焦点，在本实体的更新中调用 `f`。订阅在实体释放时自动
/// 取消，见 `Window::on_focus`。
pub fn[T] Context::on_focus(
  self : Context[T],
  handle : FocusHandle,
  window : Window,
  f : (T, Window, Context[T]) -> Unit,
) -> Subscription {
  self.own(window.on_focus(handle, self.focus_listener(f)))
}

///|
/// 本实体订阅 `handle` 失去焦点，见 `Window::on_blur`。
pub fn[T] Context::on_blur(
  self : Context[T],
  handle : FocusHandle,
  window : Window,
  f : (T, Window, Context[T]) -> Unit,
) -> Subscription {
  self.own(window.on_blur(handle, self.focus_listener(f)))
}

///|
/// 本实体订阅焦点移进 `handle` 或它里面的元素，见 `Window::on_focus_in`。
pub fn[T] Context::on_focus_in(
  self : Context[T],
  handle : FocusHandle,
  window : Window,
  f : (T, Window, Context[T]) -> Unit,
) -> Subscription {
  self.own(window.on_focus_in(handle, self.focus_listener(f)))
}

///|
/// 本实体订阅焦点离开 `handle` 和它里面的所有元素，见 `Window::on_focus_out`。
pub fn[T] Context::on_focus_out(
  self : Context[T],
  handle : FocusHandle,
  window : Window,
  f : (T, FocusEvent, Window, Context[T]) -> Unit,
) -> Subscription {
  let this = self.weak_entity()
  self.own(
    window.on_focus_out(handle, (event, window, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => f(state, event, window, cx))
      }
    }),
  )
}

///|
/// 本实体订阅丢失焦点，见 `Window::on_focus_lost`。
pub fn[T] Context::on_focus_lost(
  self : Context[T],
  window : Window,
  f : (T, Window, Context[T]) -> Unit,
) -> Subscription {
  let this = self.weak_entity()
  self.own(
    window.on_focus_lost((window, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => f(state, window, cx))
      }
    }),
  )
}

///|
/// 把实体里的处理函数包成窗口上的焦点监听者：实体已经释放就什么也不做。
fn[T] Context::focus_listener(
  self : Context[T],
  f : (T, Window, Context[T]) -> Unit,
) -> (FocusEvent, Window, App) -> Unit {
  let this = self.weak_entity()
  (_, window, app) => {
    if this.upgrade() is Some(this) {
      this.update(app, (state, cx) => f(state, window, cx))
    }
  }
}
