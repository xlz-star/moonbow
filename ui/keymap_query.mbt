// 按键绑定的解析和反查，菜单、提示气泡、快捷键提示用它显示快捷键（与 GPUI 的
// `Keymap::bindings_for_input`、`highest_precedence_binding_for_action`、`..._in`、
// `..._in_context` 相同）。
//
// 优先级：先按绑定的深度（`binding_depth`，绑定的上下文谓词生效的最深层数，没有上下文
// 的绑定算在最深处，压过所有有上下文的），同一深度再按来源（`KeyBindingSource`：用户 >
// 基础键位 > 框架自带），来源相同后登记的优先。GPUI 只按登记顺序排，靠“默认键位先
// 登记、用户键位后登记”得到同样的结果；这里把来源显式记在绑定上，登记顺序不影响来源
// 之间的强弱。
//
// 取消绑定有两种，都按按键序列和上下文谓词定位：
// - `no_action()`（GPUI 的 `NoAction`）：盖住同一个键上排在它后面的、来源不比它强的绑定
//   （上下文更浅的，或同一层先登记的）；排在它前面的照常触发，来源比它强的也照常触发
//   （基础键位里的 `NoAction` 不能禁掉用户自己的绑定）；
// - `unbind(action)`（GPUI 的 `Unbind`）：只取消这一个动作在这个键上的绑定，同一个键
//   上别的动作不受影响，来源的规则同上。
//
// 反查（`binding_for_action*`、`bindings_for_action`）只报告按这个键真会触发它的绑定，
// 被别的绑定、`NoAction` 或 `Unbind` 盖住的不报告。

///|
/// 绑定的来源，决定同一深度里谁盖过谁：来源强的绑定盖过来源弱的，不论登记顺序；
/// 来源相同时后登记的优先。对应 GPUI 的 `KeyBindingMetaIndex`（Zed 里依次是
/// Default、Base、Vim、User）。
#derive(Eq, Debug)
pub(all) enum KeyBindingSource {
  /// 框架自带的绑定（输入框的方向键、复制粘贴、组件的内置键位），最弱
  Framework
  /// 基础键位：应用提供的键位方案（比如 Vim、Emacs 预设），盖过框架自带的
  Base
  /// 应用代码或用户配置里的绑定，最强；`KeyBinding::new` 的默认来源
  User
}

///|
/// 来源的强弱，数大的强。
fn KeyBindingSource::rank(self : KeyBindingSource) -> Int32 {
  match self {
    Framework => 0
    Base => 1
    User => 2
  }
}

///|
let unbind_prefix : String = "gpui::Unbind:"

///|
/// 取消动作 `action` 在某个键上的绑定（GPUI 的 `Unbind`）：`KeyBinding::new(keys,
/// unbind(action), context?)` 登记之后，同一个键序列、上下文谓词覆盖得到的、来源不比
/// 它强的 `action` 绑定不再生效，同一个键上别的动作照常。它自己不分发任何动作。
pub fn unbind(action : Action) -> Action {
  { name: unbind_prefix + action.name, }
}

///|
/// 是不是 `unbind(..)` 构造的动作。
pub fn Action::is_unbind(self : Action) -> Bool {
  self.name.has_prefix(unbind_prefix)
}

///|
/// `unbind(action)` 要取消的动作；不是 `unbind(..)` 构造的时为 `None`。
pub fn Action::unbound_action(self : Action) -> Action? {
  if self.is_unbind() {
    Some({ name: self.name[unbind_prefix.length():].to_owned(), })
  } else {
    None
  }
}

///|
/// 绑定 `binding` 的按键序列和输入 `typed`（已按下的按键）的关系：序列比输入短或者
/// 前面几个按键对不上时为 `None`；对得上时 `Some(true)` 表示输入只是序列的前缀（还要
/// 继续按），`Some(false)` 表示输入就是整个序列（与 GPUI 的 `match_keystrokes` 相同）。
/// `by_position` 为真时，非拉丁布局的按键也按 `Keystroke::latin_position` 比。
fn KeyBinding::match_keystrokes(
  self : KeyBinding,
  typed : Array[Keystroke],
  by_position~ : Bool = false,
) -> Bool? {
  let total = 1 + self.follow_up.length()
  if total < typed.length() {
    return None
  }
  for i, event in typed {
    let target = if i == 0 { self.keystroke } else { self.follow_up[i - 1] }
    if !target.matches(event) &&
      !(by_position &&
      target.code is None &&
      event.latin_position() == Some(target.key) &&
      target.modifiers == event.modifiers) {
      return None
    }
  }
  Some(total > typed.length())
}

///|
/// 绑定的优先级键：来源强的在前，来源相同后登记的在前。
fn precedence_before(a : (Int32, Int32), b : (Int32, Int32)) -> Bool {
  a.0 > b.0 || (a.0 == b.0 && a.1 > b.1)
}

///|
/// 一次按键序列解析的结果。
priv struct Resolution {
  /// 输入完整匹配、真会触发的绑定：按优先级从高到低
  bindings : Array[KeyBinding]
  /// 还有更长的绑定以输入为前缀、值得继续等后面的按键
  pending : Bool
}

///|
/// `unbinder`（`unbind(..)` 动作的绑定）是否取消了 `binding`：同一个按键序列、动作
/// 是它要取消的那个，且来源不比它弱。
fn unbinds(unbinder : KeyBinding, binding : KeyBinding) -> Bool {
  unbinder.source.rank() >= binding.source.rank() &&
  unbinder.keystrokes() == binding.keystrokes() &&
  unbinder.action.unbound_action() == Some(binding.action)
}

///|
/// 已按下的按键 `input` 在 `score_of`（每个绑定的深度，负数表示不生效）下的解析
/// （与 GPUI 的 `Keymap::bindings_for_input` 相同）：
/// - `bindings`：整个输入就是完整序列的绑定里会触发的，按深度、来源、登记顺序从高到低排；
///   遇到 `no_action()` 就盖住排在它后面的、来源不比它强的绑定，遇到 `unbind(..)` 就取消
///   排在它后面的对应绑定，它们自己都不出现在结果里；
/// - `pending`：还有更长的、生效的绑定以 `input` 为前缀。比 `bindings` 里第一个绑定
///   优先级低的前缀不算（后登记的短绑定盖过先登记的长序列）；`no_action()` 或 `unbind(..)`
///   取消了的序列也不算。
///
/// 没有绑定按实际字符对得上时，非拉丁布局的按键再按它在美式键盘上的位置试一次，见
/// `Keystroke::latin_position`。
fn resolve_input(
  bindings : Array[KeyBinding],
  input : Array[Keystroke],
  score_of : (KeyBinding) -> Int32,
) -> Resolution {
  let matched : Array[(Int32, Int32, Int32, KeyBinding)] = []
  let partial : Array[(Int32, Int32, KeyBinding)] = []
  let collect = (by_position : Bool) => {
    for i, binding in bindings {
      guard binding.match_keystrokes(input, by_position~) is Some(is_partial) else {
        continue
      }
      let depth = score_of(binding)
      if depth < 0 {
        continue
      }
      if is_partial {
        partial.push((binding.source.rank(), i, binding))
      } else {
        matched.push((depth, binding.source.rank(), i, binding))
      }
    }
  }
  collect(false)
  if matched.is_empty() &&
    partial.is_empty() &&
    input.iter().any(stroke => stroke.latin_position() is Some(_)) {
    collect(true)
  }
  matched.sort_by((a, b) => {
    if a.0 != b.0 {
      b.0.compare(a.0)
    } else if a.1 != b.1 {
      b.1.compare(a.1)
    } else {
      b.2.compare(a.2)
    }
  })
  let resolved = []
  let unbinders : Array[KeyBinding] = []
  let mut no_action_rank = -1
  let mut first : (Int32, Int32)? = None
  for entry in matched {
    let (_, rank, index, binding) = entry
    if binding.action.is_no_action() {
      no_action_rank = no_action_rank.max(rank)
      continue
    }
    if rank <= no_action_rank {
      continue
    }
    if binding.action.is_unbind() {
      unbinders.push(binding)
      continue
    }
    if unbinders.iter().any(unbinder => unbinds(unbinder, binding)) {
      continue
    }
    resolved.push(binding)
    if first is None {
      first = Some((rank, index))
    }
  }
  partial.sort_by((a, b) => {
    if a.0 != b.0 {
      a.0.compare(b.0)
    } else {
      a.1.compare(b.1)
    }
  })
  let pending : Array[KeyBinding] = []
  for entry in partial {
    let (rank, index, binding) = entry
    if first is Some(first) && precedence_before(first, (rank, index)) {
      continue
    }
    if binding.action.is_no_action() {
      pending.retain(p => p.keystrokes() != binding.keystrokes())
    } else if binding.action.is_unbind() {
      pending.retain(p => !unbinds(binding, p))
    } else {
      pending.push(binding)
    }
  }
  { bindings: resolved, pending: !pending.is_empty(), }
}

///|
/// 按 `binding` 的整个按键序列，真会触发它吗：在 `score_of` 的优先级下，这个序列的
/// 第一个绑定就是 `binding` 的动作（没有被别的绑定、`NoAction` 或 `Unbind` 盖住）。
fn is_dispatched(
  bindings : Array[KeyBinding],
  binding : KeyBinding,
  score_of : (KeyBinding) -> Int32,
) -> Bool {
  let resolved = resolve_input(bindings, binding.keystrokes(), score_of).bindings
  resolved.length() > 0 && resolved[0].action == binding.action
}

///|
/// 绑到 `action` 的、真会被触发的绑定里最该显示的一个：来源最强的，同来源后登记的
/// 优先（用户的绑定盖过框架自带的，与 GPUI 的 `highest_precedence_binding_for_action`
/// 相同）。
fn best_binding(
  bindings : Array[KeyBinding],
  action : Action,
  score_of : (KeyBinding) -> Int32,
) -> KeyBinding? {
  let candidates : Array[(Int32, Int32, KeyBinding)] = []
  for i, binding in bindings {
    if binding.action == action {
      candidates.push((binding.source.rank(), i, binding))
    }
  }
  candidates.sort_by((a, b) => {
    if a.0 != b.0 {
      b.0.compare(a.0)
    } else {
      b.1.compare(a.1)
    }
  })
  for entry in candidates {
    let binding = entry.2
    if score_of(binding) >= 0 && is_dispatched(bindings, binding, score_of) {
      return Some(binding)
    }
  }
  None
}

///|
/// 沿 `path` 生效的 `action` 绑定里优先级最高的一个。
fn Window::best_binding_on_path(
  self : Window,
  action : Action,
  path : Array[Int32],
) -> KeyBinding? {
  let stack = self.context_stack(path)
  best_binding(self.app.bindings, action, binding => {
    binding_depth(binding, stack)
  })
}

///|
/// 焦点在当前位置时，按哪个键会触发 `action`：生效、没有被盖住的绑定里优先级
/// 最高的一个。按的是上一次画出来的元素树，所以在渲染、预绘制、绘制期间也能用。
pub fn Window::binding_for_action(
  self : Window,
  action : Action,
) -> KeyBinding? {
  self.best_binding_on_path(action, self.focus_path())
}

///|
/// 假设焦点在 `handle` 上时，按哪个键会触发 `action`。菜单项按菜单打开前的
/// 焦点位置显示快捷键时用它；`handle` 不在上一次画出来的元素树里时只看不带
/// 上下文的绑定。
pub fn Window::binding_for_action_in(
  self : Window,
  action : Action,
  handle : FocusHandle,
) -> KeyBinding? {
  self.best_binding_on_path(action, self.dispatch_path_from(Some(handle.id())))
}

///|
/// 在按键上下文 `context` 里按哪个键会触发 `action`，不看元素树：上下文栈只有
/// `context` 这一层（`KeyContext::parse` 的写法，比如 `"Editor mode=full"`），
/// `None` 时是空栈（只有不带上下文的绑定生效）。被盖住的绑定不报告，规则同
/// `binding_for_action`。`context` 写法不合法时中止。
pub fn App::binding_for_action_in_context(
  self : App,
  action : Action,
  context : String?,
) -> KeyBinding? {
  let stack = match context {
    Some(source) =>
      [
        KeyContext::parse(source) catch {
          InvalidSyntax(message) =>
            abort("invalid key context \"\{source}\": \{message}")
        },
      ]
    None => []
  }
  best_binding(self.bindings, action, binding => binding_depth(binding, stack))
}

///|
/// 绑定到 `action` 的全部按键绑定，优先的在前（来源强的在前，同来源后登记的在前）。
/// 不看上下文，只排除被取消的：优先级比它高的 `NoAction` 绑定或者针对这个动作的
/// `Unbind` 绑定，按键序列相同，且没有上下文，或者上下文谓词包含这个绑定的谓词
/// （`KeyBindingContextPredicate::is_superset`：取消 `Editor` 同时取消
/// `Editor && mode == full`，反过来不行）。
pub fn App::bindings_for_action(
  self : App,
  action : Action,
) -> Array[KeyBinding] {
  let found : Array[(Int32, Int32, KeyBinding)] = []
  for i, binding in self.bindings {
    if binding.action != action {
      continue
    }
    let precedence = (binding.source.rank(), i)
    let mut disabled = false
    for j, other in self.bindings {
      if !precedence_before((other.source.rank(), j), precedence) {
        continue
      }
      if (
          other.action.is_no_action() ||
          other.action.unbound_action() == Some(action)
        ) &&
        other.keystrokes() == binding.keystrokes() &&
        disabled_binding_matches_context(other, binding) {
        disabled = true
        break
      }
    }
    if !disabled {
      found.push((precedence.0, precedence.1, binding))
    }
  }
  found.sort_by((a, b) => {
    if a.0 != b.0 {
      b.0.compare(a.0)
    } else {
      b.1.compare(a.1)
    }
  })
  found.map(entry => entry.2)
}

///|
/// 禁用绑定 `disabled` 管不管得到 `binding`（GPUI 的
/// `disabled_binding_matches_context`）：没有上下文的禁用绑定管所有绑定，有上下文
/// 的只管上下文谓词被它包含的绑定。
fn disabled_binding_matches_context(
  disabled : KeyBinding,
  binding : KeyBinding,
) -> Bool {
  match (disabled.context_predicate, binding.context_predicate) {
    (None, _) => true
    (Some(_), None) => false
    (Some(disabled_predicate), Some(predicate)) =>
      disabled_predicate.is_superset(predicate)
  }
}
