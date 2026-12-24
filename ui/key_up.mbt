// 松开按键（与 GPUI 的 `on_key_up`、`capture_key_up` 相同）。
//
// 窗口记着已经送到的按下（`Window::held_keys`），松开按它配对：
// - 只有按下送到过的键才有松开。输入法组字时用掉的按键不产生按下，也就没有松开；组字之前就
//   按着的键，松开照常送到；
// - 按下被按键绑定、多键序列或监听者处理掉也算送到，松开照样分发；
// - 松开交给松开那一刻的焦点路径，和网页相同：按住时焦点移走，由新的焦点元素收到；
// - 窗口失去键盘焦点时系统不再送松开，`Window::set_active(false)` 替所有按着的键补发；
// - 系统漏掉松开、同一个键又重新按下时，先补发上一次的松开。

///|
/// 松开按键。`keystroke` 的键名、键位和字符与按下时相同，修饰键是松开时的状态。
#derive(Eq, Debug)
pub(all) struct KeyUpEvent {
  keystroke : Keystroke
}

///|
/// 除 `Div::on_key_down` 之外的按键监听者，多数元素没有。
priv struct KeyListeners {
  capture_down : Array[(KeyDownEvent, Window, App) -> Unit]
  up : Array[(KeyUpEvent, Window, App) -> Unit]
  capture_up : Array[(KeyUpEvent, Window, App) -> Unit]
}

///|
fn Div::key_listeners(self : Div) -> KeyListeners {
  let ia = self.ia()
  match ia.keys {
    Some(keys) => keys
    None => {
      let keys : KeyListeners = { capture_down: [], up: [], capture_up: [], }
      ia.keys = Some(keys)
      keys
    }
  }
}

///|
/// 焦点位于本元素内时，在捕获阶段（从外向内，先于所有 `on_key_down`）处理按下。
/// `window.stop_propagation()` 之后里面的元素收不到。和 `on_key_down` 一样，被按键绑定
/// 处理掉的按键不会送到。
pub fn Div::capture_key_down(
  self : Div,
  handler : (KeyDownEvent, Window, App) -> Unit,
) -> Div {
  self.key_listeners().capture_down.push(handler)
  self
}

///|
/// 焦点位于本元素内时松开按键，从内向外冒泡，`window.stop_propagation()` 停止。按下被按键
/// 绑定处理掉的键，松开也会送到。窗口失去键盘焦点时，还按着的键在这时收到松开。
pub fn Div::on_key_up(
  self : Div,
  handler : (KeyUpEvent, Window, App) -> Unit,
) -> Div {
  self.key_listeners().up.push(handler)
  self
}

///|
/// 焦点位于本元素内时，在捕获阶段（从外向内，先于所有 `on_key_up`）处理松开。
/// `window.stop_propagation()` 之后里面的元素收不到。
pub fn Div::capture_key_up(
  self : Div,
  handler : (KeyUpEvent, Window, App) -> Unit,
) -> Div {
  self.key_listeners().capture_up.push(handler)
  self
}

///|
/// 是不是同一个键：都知道物理键位时比键位（按住期间换了 Shift 或布局，键名会变），否则比键名。
fn Keystroke::same_key(self : Keystroke, other : Keystroke) -> Bool {
  match (self.code, other.code) {
    (Some(a), Some(b)) => a == b
    _ => self.key == other.key
  }
}

///|
/// 记下送到的按下。已经按着的键又来一次不是重复的按下，说明漏了松开，先补上。
fn Window::hold_key(self : Window, event : KeyDownEvent) -> Unit {
  let stroke = event.keystroke
  if self.held_keys.search_by(held => held.same_key(stroke)) is Some(i) {
    if event.is_held {
      return
    }
    let held = self.held_keys.remove(i)
    self.run_key_up_listeners({
      keystroke: { ..held, modifiers: stroke.modifiers, },
    })
    |> ignore
  }
  self.held_keys.push(stroke)
}

///|
/// 分发松开，宿主在收到系统的松开时调用。这个键没有送到过按下时什么也不做。返回有没有监听者
/// 用 `Window::stop_propagation` 处理掉它。
pub fn Window::dispatch_key_up(self : Window, event : KeyUpEvent) -> Bool {
  guard self.held_keys.search_by(held => held.same_key(event.keystroke))
    is Some(i) else {
    return false
  }
  let held = self.held_keys.remove(i)
  self.app.update(() => {
    self.run_key_up_listeners({
      keystroke: { ..held, modifiers: event.keystroke.modifiers, },
    })
  })
}

///|
/// 替所有还按着的键补发松开，后按下的先松开。窗口失去键盘焦点时框架自己调用；宿主知道系统
/// 不会再送松开时也调用它（浏览器在 macOS 上按着 Cmd 时不送其他键的松开）。
pub fn Window::release_keys(self : Window) -> Unit {
  guard !self.held_keys.is_empty() else { return }
  self.app.update(() => {
    while self.held_keys.pop() is Some(held) {
      self.run_key_up_listeners({
        keystroke: { ..held, modifiers: self.modifiers, },
      })
      |> ignore
    }
  })
}

///|
/// 在当前焦点路径上先捕获再冒泡，返回有没有人处理掉。
fn Window::run_key_up_listeners(self : Window, event : KeyUpEvent) -> Bool {
  let path = self.focus_path()
  self.propagate = true
  for i = path.length() - 1; i >= 0; i = i - 1 {
    if self.dispatch_nodes[path[i]].keys is Some(keys) {
      for listener in keys.capture_up {
        listener(event, self, self.app)
        if !self.propagate {
          return true
        }
      }
    }
  }
  for node in path {
    if self.dispatch_nodes[node].keys is Some(keys) {
      for listener in keys.up {
        listener(event, self, self.app)
        if !self.propagate {
          return true
        }
      }
    }
  }
  false
}
