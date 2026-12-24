// 多键序列绑定（`KeyBinding::new("cmd-k cmd-s", action)`），移植自 GPUI 的
// `Window::dispatch_key_event` / `replay_pending_input` 和 `Keymap::bindings_for_input`
// （解析部分在 `keymap_query.mbt` 的 `resolve_input`）。
//
// 每次按键，窗口把“已挂起的按键 + 这次的按键”交给 `resolve_input`：
// - 还有更长的绑定以它为前缀（`pending`）：进入（或继续）挂起，这次按键被吃掉，后面的
//   处理（`on_key_down`、文本输入）都不会看到它。挂起的按键用 `Window::pending_keystrokes`
//   查询，变化时调用 `Window::observe_pending_input` 登记的回调，窗口也会重绘；
// - 整体匹配到绑定：分发动作，挂起清空；
// - 都不是：序列走不通。挂起的按键按原样重放（先试它们自己匹配的最长绑定，没有就当作普通
//   按键交给 `on_key_down` 监听者，最后插入文本输入框），剩下的按键重新匹配，这一次按键
//   最终要么开始新的挂起，要么照常处理。
//
// 超时：挂起的序列等了 `App::pending_input_timeout`（默认 1 秒）还没有后续按键，就把挂起
// 的按键重放出来（自己整体能匹配的绑定先触发，字符打进输入框，其余当普通按键）；序列每
// 前进一步重新计时。哪些挂起要计时由 `App::set_pending_input_timeout_policy` 决定，见
// `PendingInputTimeout`：默认 `Always`，每次挂起都计时（GPUI 早期的行为）；`WhenNeeded`
// 是 GPUI 现在的行为，只在序列自己也是完整绑定（`g` 和 `g g` 同时绑定）、或者挂起的是
// 能打进文本输入框的字符时才计时，`cmd-k` 这类没有文字含义、也没有单独绑定的前缀会一直
// 等下一个按键，和 VS Code 的和弦键一样。
//
// 焦点变了（`Window::focus` / `Window::blur`）挂起的序列直接丢弃，不重放。

///|
/// 挂起的按键序列等待后续按键的默认时间（毫秒），GPUI 的 `PENDING_INPUT_TIMEOUT`。
let default_pending_input_timeout : Double = 1000.0

///|
/// 哪些挂起的按键序列要在超时后重放，见 `App::set_pending_input_timeout_policy`。
#derive(Eq, Debug)
pub(all) enum PendingInputTimeout {
  /// 每次挂起都计时（默认）：超过 `App::pending_input_timeout` 没有后续按键，挂起的按键
  /// 就重放；序列前进一步重新计时。GPUI 早期的行为
  Always
  /// 只在需要时计时：挂起的序列自己也是完整绑定（超时后触发短绑定），或者挂起的是能
  /// 打进文本输入框的字符（超时后字符进输入框）；一旦需要，序列前进时也需要。其余的
  /// 前缀（`cmd-k` 之类）一直等下一个按键。GPUI 现在的行为，VS Code 的和弦键也是这样
  WhenNeeded
}

///|
/// 正在等后续按键的序列。
priv struct PendingInput {
  keystrokes : Array[Keystroke]
  /// 挂起时的焦点；焦点变了就丢弃
  focus : Int32?
  /// 是否要在超时后重放（`WhenNeeded` 下一旦需要，序列前进时仍然需要）
  needs_timeout : Bool
  /// 超时重放的定时器
  timer : Timer?
  /// 这一次挂起的编号：定时器到点时据此确认它等的还是不是现在这个挂起
  id : Int32
}

///|
/// 窗口上和按键序列有关的状态。
priv struct KeySequenceState {
  mut pending : PendingInput?
  /// 挂起状态变化的观察者（订阅编号, 回调）
  observers : Array[(Int32, (Window, App) -> Unit)]
}

///|
fn KeySequenceState::new() -> KeySequenceState {
  { pending: None, observers: [], }
}

///|
/// 要重放的一组按键：`bindings` 是它们整体匹配的绑定（可以没有），先试它们的动作，
/// 没人处理就把 `keystrokes` 逐个当普通按键重放。
priv struct Replay {
  keystrokes : Array[Keystroke]
  bindings : Array[KeyBinding]
}

///|
/// 一次按键匹配后，这次按键本身的去向。
priv enum KeyMatch {
  /// 序列还没走完：继续挂起 `keystrokes`；`has_binding` 为真表示它自己也是完整绑定
  Pending(keystrokes~ : Array[Keystroke], has_binding~ : Bool)
  /// 整体匹配到这些绑定，优先的在前
  Bound(Array[KeyBinding])
  /// 单个按键，没有任何绑定：照常处理
  Unmatched
}

///|
/// 一次按键匹配的结果：先要重放的（挂起着、序列走不通的）按键，和这次按键的去向。
priv struct KeyStep {
  replays : Array[Replay]
  matched : KeyMatch
}

///|
/// 挂起的按键序列最多等多久（毫秒），见文件开头的说明。
pub fn App::pending_input_timeout(self : App) -> Double {
  self.pending_input_timeout
}

///|
/// 设置挂起的按键序列的超时时间（毫秒），默认 1000，只影响之后的挂起；不是正数时中止。
/// 哪些挂起会计时见 `App::set_pending_input_timeout_policy`。
pub fn App::set_pending_input_timeout(self : App, timeout : Double) -> Unit {
  guard timeout > 0.0 else {
    abort("挂起序列的超时时间必须是正数：\{timeout}")
  }
  self.pending_input_timeout = timeout
}

///|
/// 哪些挂起的按键序列会在超时后重放，默认 `Always`。
pub fn App::pending_input_timeout_policy(self : App) -> PendingInputTimeout {
  self.pending_input_policy
}

///|
/// 设置哪些挂起的按键序列会在超时后重放，只影响之后的挂起，见 `PendingInputTimeout`。
pub fn App::set_pending_input_timeout_policy(
  self : App,
  policy : PendingInputTimeout,
) -> Unit {
  self.pending_input_policy = policy
}

///|
/// 窗口里已经按下、还在等后续按键的序列（`cmd-k cmd-s` 按下 `cmd-k` 之后是
/// `[cmd-k]`），按先后顺序；没有挂起时为空。状态栏用它显示“(cmd-k) 等待下一个按键……”。
pub fn Window::pending_keystrokes(self : Window) -> Array[Keystroke] {
  match self.key_sequence.pending {
    Some(pending) => pending.keystrokes.copy()
    None => []
  }
}

///|
/// 是否有挂起的按键序列。
pub fn Window::has_pending_keystrokes(self : Window) -> Bool {
  self.key_sequence.pending is Some(_)
}

///|
/// 放弃挂起的按键序列，不重放（GPUI 的 `Window::clear_pending_keystrokes`）。焦点变化
/// 时窗口自己会调用。
pub fn Window::clear_pending_keystrokes(self : Window) -> Unit {
  self.set_pending(None)
}

///|
/// 登记挂起状态变化的观察者：开始挂起、序列前进、重放、取消、放弃时调用（回调里用
/// `Window::pending_keystrokes` 读取现在的状态）。状态栏的视图在回调里通知自己重绘。
pub fn Window::observe_pending_input(
  self : Window,
  f : (Window, App) -> Unit,
) -> Subscription {
  let key = self.app.next_id()
  self.key_sequence.observers.push((key, f))
  {
    cancel: Some(() => {
      self.key_sequence.observers.retain(entry => entry.0 != key)
    }),
  }
}

///|
/// 有挂起的序列时，接着按哪些键会触发绑定：以挂起的按键为前缀、在当前焦点位置生效、
/// 真会触发的绑定，优先的在前（GPUI 的 `possible_next_bindings_for_input`）。没有挂起时
/// 为空。可以用来显示“接下来可以按”的提示。
pub fn Window::possible_next_bindings(self : Window) -> Array[KeyBinding] {
  guard self.key_sequence.pending is Some(pending) else { return [] }
  let stack = self.context_stack(self.focus_path())
  let score_of = binding => binding_depth(binding, stack)
  let candidates : Array[(Int32, Int32, Int32, KeyBinding)] = []
  for i, binding in self.app.bindings {
    if binding.action.is_no_action() || binding.action.is_unbind() {
      continue
    }
    if binding.match_keystrokes(pending.keystrokes) is Some(true) {
      let depth = score_of(binding)
      if depth >= 0 && is_dispatched(self.app.bindings, binding, score_of) {
        candidates.push((depth, binding.source.rank(), i, binding))
      }
    }
  }
  candidates.sort_by((a, b) => {
    if a.0 != b.0 {
      b.0.compare(a.0)
    } else if a.1 != b.1 {
      b.1.compare(a.1)
    } else {
      b.2.compare(a.2)
    }
  })
  candidates.map(entry => entry.3)
}

///|
/// 换掉挂起状态：取消旧的定时器；序列有变化时窗口重绘，并通知观察者。
fn Window::set_pending(self : Window, pending : PendingInput?) -> Unit {
  let old = self.key_sequence.pending
  if old is Some(old) && old.timer is Some(timer) {
    timer.cancel()
  }
  self.key_sequence.pending = pending
  let before = match old {
    Some(old) => old.keystrokes
    None => []
  }
  let after = match pending {
    Some(pending) => pending.keystrokes
    None => []
  }
  if before != after {
    self.refresh()
    for entry in self.key_sequence.observers.copy() {
      (entry.1)(self, self.app)
    }
  }
}

///|
/// 在焦点路径 `path` 的上下文栈下解析按键序列 `input`。
fn Window::resolve_keys(
  self : Window,
  input : Array[Keystroke],
  path : Array[Int32],
) -> Resolution {
  let stack = self.context_stack(path)
  resolve_input(self.app.bindings, input, binding => {
    binding_depth(binding, stack)
  })
}

///|
/// 把解析不下去的按键序列拆开重放：取最长的、自己整体能匹配绑定的前缀，没有就取
/// 第一个按键；返回这一组和剩下的按键。`input` 不能为空。
fn Window::peel_replay(
  self : Window,
  input : Array[Keystroke],
  path : Array[Int32],
) -> (Replay, Array[Keystroke]) {
  for size = input.length(); size >= 1; size = size - 1 {
    let prefix = input[:size].to_owned()
    let resolved = self.resolve_keys(prefix, path).bindings
    if !resolved.is_empty() {
      return (
        { keystrokes: prefix, bindings: resolved, },
        input[size:].to_owned(),
      )
    }
  }
  ({ keystrokes: [input[0]], bindings: [], }, input[1:].to_owned())
}

///|
/// 把挂起的按键 `pending` 加上这次的按键 `keystroke` 去匹配（GPUI 的
/// `DispatchTree::dispatch_key`）：序列走不通就逐段拆出来重放，直到剩下的是挂起的
/// 前缀、完整匹配或者单个没有绑定的按键。
fn Window::match_key_sequence(
  self : Window,
  pending : Array[Keystroke],
  keystroke : Keystroke,
  path : Array[Int32],
) -> KeyStep {
  let replays = []
  let mut input = [..pending, keystroke]
  while true {
    let resolution = self.resolve_keys(input, path)
    if resolution.pending {
      return {
        replays,
        matched: Pending(
          keystrokes=input,
          has_binding=!resolution.bindings.is_empty(),
        ),
      }
    }
    if !resolution.bindings.is_empty() {
      return { replays, matched: Bound(resolution.bindings), }
    }
    if input.length() == 1 {
      return { replays, matched: Unmatched, }
    }
    let (replay, rest) = self.peel_replay(input, path)
    replays.push(replay)
    input = rest
  }
  abort("unreachable")
}

///|
/// 超时或者要强制结束挂起时，把按键序列 `input` 全部拆成重放（GPUI 的 `flush_dispatch`）。
fn Window::flush_key_sequence(
  self : Window,
  input : Array[Keystroke],
  path : Array[Int32],
) -> Array[Replay] {
  let replays = []
  let mut rest = input
  while !rest.is_empty() {
    let (replay, remaining) = self.peel_replay(rest, path)
    replays.push(replay)
    rest = remaining
  }
  replays
}

///|
/// 重放按键（GPUI 的 `replay_pending_input`）：每一组先试它整体匹配的绑定的动作，没人
/// 处理就把按键逐个当普通按键交给焦点路径上的 `on_key_down` 监听者，再没人处理且是
/// 可打印字符就插入获得焦点的文本输入框。Tab、Escape 这类默认行为不重放。
fn Window::replay_keystrokes(self : Window, replays : Array[Replay]) -> Unit {
  for replay in replays {
    let path = self.focus_path()
    let mut handled = false
    for binding in replay.bindings {
      if self.dispatch_action_on_path(binding.action, path) {
        handled = true
        break
      }
    }
    if handled {
      continue
    }
    for keystroke in replay.keystrokes {
      let event = { keystroke, is_held: false, }
      let path = self.focus_path()
      self.run_key_down_listeners(event, path)
      if self.propagate {
        self.insert_key_text(keystroke) |> ignore
      }
    }
  }
}

///|
/// 按键打出的可打印字符交给获得焦点的文本输入框；Ctrl、Cmd 组合键不输入文字。
/// 返回是否插入了文字。
fn Window::insert_key_text(self : Window, keystroke : Keystroke) -> Bool {
  let m = keystroke.modifiers
  if !m.control &&
    !m.platform &&
    keystroke.key_char is Some(text) &&
    is_printable(text) &&
    self.active_input_handler() is Some(handler) {
    (handler.replace_text)(None, text)
    return true
  }
  false
}

///|
/// 这次挂起要不要在超时后重放：序列自己也是完整绑定，或者挂起的最后一个按键能打出
/// 文字、而且有文本输入框等着（超时后字符要进输入框）。
fn Window::pending_needs_timeout(
  self : Window,
  keystroke : Keystroke,
  has_binding : Bool,
) -> Bool {
  if has_binding {
    return true
  }
  let m = keystroke.modifiers
  !m.control &&
  !m.platform &&
  keystroke.key_char is Some(text) &&
  is_printable(text) &&
  self.accepts_text_input()
}

///|
/// 处理一次按键的序列匹配：丢弃焦点已变的挂起、拆出要重放的按键并重放、更新挂起状态
/// 和超时定时器。返回这次按键的去向，由 `dispatch_key_down` 接着处理。
fn Window::advance_key_sequence(
  self : Window,
  keystroke : Keystroke,
  path : Array[Int32],
) -> KeyMatch {
  let mut pending = self.key_sequence.pending
  if pending is Some(current) && current.focus != self.focused {
    self.set_pending(None)
    pending = None
  }
  let (previous, needed) = match pending {
    Some(current) => (current.keystrokes, current.needs_timeout)
    None => ([], false)
  }
  let step = self.match_key_sequence(previous, keystroke, path)
  match step.matched {
    Pending(keystrokes~, has_binding~) => {
      let needs_timeout = match self.app.pending_input_policy {
        Always => true
        WhenNeeded =>
          needed || self.pending_needs_timeout(keystroke, has_binding)
      }
      let id = self.app.next_id()
      let timer = if needs_timeout {
        Some(
          self.app.after(self.app.pending_input_timeout, _ => {
            self.pending_timeout_fired(id)
          }),
        )
      } else {
        None
      }
      self.set_pending(
        Some({ keystrokes, focus: self.focused, needs_timeout, timer, id, }),
      )
    }
    _ => self.set_pending(None)
  }
  self.replay_keystrokes(step.replays)
  step.matched
}

///|
/// 超时：把还挂着的按键重放出来。已经被取代、被放弃或者焦点变了的不处理。
fn Window::pending_timeout_fired(self : Window, id : Int32) -> Unit {
  guard !self.disposed else { return }
  guard self.key_sequence.pending is Some(pending) && pending.id == id else {
    return
  }
  self.set_pending(None)
  if pending.focus != self.focused {
    return
  }
  let replays = self.flush_key_sequence(pending.keystrokes, self.focus_path())
  self.replay_keystrokes(replays)
}

///|
/// 先从外向内调用焦点路径 `path` 上的 `capture_key_down` 监听者，再从焦点元素向外调用
/// `on_key_down` 监听者，有人调用 `Window::stop_propagation` 就停；结束后 `propagate` 为假
/// 表示有人处理了。
fn Window::run_key_down_listeners(
  self : Window,
  event : KeyDownEvent,
  path : Array[Int32],
) -> Unit {
  self.propagate = true
  for i = path.length() - 1; i >= 0; i = i - 1 {
    if self.dispatch_nodes[path[i]].keys is Some(keys) {
      for listener in keys.capture_down {
        listener(event, self, self.app)
        if !self.propagate {
          return
        }
      }
    }
  }
  for node in path {
    for listener in self.dispatch_nodes[node].key_down {
      if !self.propagate {
        break
      }
      listener(event, self, self.app)
    }
    if !self.propagate {
      break
    }
  }
}
