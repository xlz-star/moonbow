// 跨帧保存的元素状态：动画播放进度、数值过渡、弹簧等，按键记在窗口里。
// 本帧用到的记进 `next_element_states`，帧末替换 `element_states`：某一帧
// 没用到的状态就此丢弃。沿用的缓存视图里的状态在重放时接着保留，见
// `Window::replay_phase`。

///|
priv enum ElementState {
  AnimationSlot(AnimationState)
  TransitionSlot(ValueTransition)
  SpringSlot(SpringTransition)
  KeyframesSlot(KeyframesState)
  PresenceSlot(PresenceState)
  SequenceSlot(SequenceState)
  RevealSlot(RevealState)
  /// `Div::transition` 的背景、边框和文字颜色
  StyleSlot(StyleMotion)
  /// `animate_size` 的尺寸
  SizeSlot(SizeMotion)
  /// `animated_list` 的各项
  ListSlot(ListMotion)
  /// `Window::use_focus_handle` 的焦点句柄
  FocusSlot(FocusHandle)
  /// 值存在调用方的 `KeyedState` 里，这里只记着它还活着，见 `Window::use_keyed_state`
  ExternalSlot
}

///|
/// 当前元素路径下 `id` 的 `kind` 类状态的键。
fn Window::state_key(self : Window, id : String, kind : String) -> String {
  if self.element_ids.is_empty() {
    "\{id}#\{kind}"
  } else {
    "\{self.global_element_id()}/\{id}#\{kind}"
  }
}

///|
/// 按键取本帧的元素状态：本帧第一次用到时沿用上一帧的，都没有时为 `None`。
fn Window::element_state(self : Window, key : String) -> ElementState? {
  match self.next_element_states.get(key) {
    Some(state) => Some(state)
    None =>
      match self.element_states.get(key) {
        Some(state) => {
          self.next_element_states.set(key, state)
          self.caches.states.push(key)
          Some(state)
        }
        None => None
      }
  }
}

///|
/// 设置本帧的元素状态。
fn Window::set_element_state(
  self : Window,
  key : String,
  state : ElementState,
) -> Unit {
  if !self.next_element_states.contains(key) {
    self.caches.states.push(key)
  }
  self.next_element_states.set(key, state)
}

///|
/// 按 `id` 跨帧保存的焦点句柄（与 GPUI 在 `use_keyed_state` 里放焦点句柄相同）：
/// 组件不必让调用方传句柄进来。某一帧没用到就丢弃，再出现时是新的句柄。
pub fn Window::use_focus_handle(self : Window, id : String) -> FocusHandle {
  let key = self.state_key(id, "focus")
  match self.element_state(key) {
    Some(FocusSlot(handle)) => handle
    _ => {
      let handle = self.app.focus_handle()
      self.set_element_state(key, FocusSlot(handle))
      handle
    }
  }
}

///|
/// 一类按 id 跨帧保存的状态，值的类型由调用方决定（MoonBit 没有 `Any`，窗口
/// 存不了任意类型）。通常在包里放一个全局的：
///
/// ```
/// let drag_states : @ui.KeyedState[DragState] = @ui.KeyedState::new()
/// let state = window.use_keyed_state(drag_states, self.id, () => DragState::new())
/// ```
///
/// 生命周期和 `Window::transition` 等的状态相同：按元素编号路径记，某一帧没用到
/// 就丢弃，沿用的缓存视图里的接着保留。
pub struct KeyedState[T] {
  priv id : Int32
  priv values : @hashmap.HashMap[String, T]
  /// 上次清理时窗口画到第几帧，按窗口编号
  priv pruned : @hashmap.HashMap[Int32, Int32]
}

///|
let keyed_state_ids : Ref[Int32] = Ref(0)

///|
pub fn[T] KeyedState::new() -> KeyedState[T] {
  keyed_state_ids.val += 1
  {
    id: keyed_state_ids.val,
    values: @hashmap.HashMap([]),
    pruned: @hashmap.HashMap([]),
  }
}

///|
/// 取当前元素路径下 `id` 的状态，没有时用 `init` 创建。值一般是可变对象，
/// 改它的字段就是改状态；要整个换掉用 `Window::set_keyed_state`。
pub fn[T] Window::use_keyed_state(
  self : Window,
  store : KeyedState[T],
  id : String,
  init : () -> T,
) -> T {
  self.prune_keyed_state(store)
  let key = self.keyed_state_key(store, id)
  if self.element_state(key) is Some(ExternalSlot) &&
    store.values.get(key) is Some(value) {
    return value
  }
  let value = init()
  self.set_element_state(key, ExternalSlot)
  store.values.set(key, value)
  value
}

///|
/// 换掉当前元素路径下 `id` 的状态。
pub fn[T] Window::set_keyed_state(
  self : Window,
  store : KeyedState[T],
  id : String,
  value : T,
) -> Unit {
  self.prune_keyed_state(store)
  let key = self.keyed_state_key(store, id)
  self.set_element_state(key, ExternalSlot)
  store.values.set(key, value)
}

///|
fn[T] Window::keyed_state_key(
  self : Window,
  store : KeyedState[T],
  id : String,
) -> String {
  "w\{self.id}:" + self.state_key(id, "keyed\{store.id}")
}

///|
/// 每帧第一次用到时，丢掉这个窗口里上一帧已经没有的状态。
fn[T] Window::prune_keyed_state(self : Window, store : KeyedState[T]) -> Unit {
  if store.pruned.get(self.id) == Some(self.frame_count) {
    return
  }
  let prefix = "w\{self.id}:"
  if !store.pruned.contains(self.id) {
    let id = self.id
    self.on_closed(() => {
      store.pruned.remove(id)
      let keys = []
      for key, _ in store.values {
        if key.has_prefix(prefix) {
          keys.push(key)
        }
      }
      for key in keys {
        store.values.remove(key)
      }
    })
  }
  store.pruned.set(self.id, self.frame_count)
  let dead = []
  for key, _ in store.values {
    if key.has_prefix(prefix) &&
      !self.element_states.contains(key) &&
      !self.next_element_states.contains(key) {
      dead.push(key)
    }
  }
  for key in dead {
    store.values.remove(key)
  }
}
