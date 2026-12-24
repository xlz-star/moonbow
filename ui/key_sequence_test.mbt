// 多键序列绑定（`cmd-k cmd-s`）：挂起、序列走完、走不通时按原样重放（包括重放给
// 文本输入框）、超时、挂起状态的查询。语义对照 GPUI 的 `dispatch_key_event` /
// `replay_pending_input` 和 `Keymap::bindings_for_input`。

///|
priv struct KsRig {
  app : @ui.App
  window : @ui.Window
  now : Ref[Double]
  handle : @ui.FocusHandle
  save : @ui.Action
  open_keymap : @ui.Action
  other : @ui.Action
  log : Array[String]
}

///|
fn ks_name(keystroke : @ui.Keystroke) -> String {
  let m = keystroke.modifiers
  (if m.platform { "cmd-" } else { "" }) +
  (if m.control { "ctrl-" } else { "" }) +
  keystroke.key
}

///|
fn ks_rig(bindings : Array[@ui.KeyBinding]) -> KsRig {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  app.bind_keys(bindings)
  let rig = {
    app,
    window: @ui.Window::new(app),
    now,
    handle: app.focus_handle(),
    save: @ui.action("test::Save"),
    open_keymap: @ui.action("test::OpenKeymap"),
    other: @ui.action("test::Other"),
    log: [],
  }
  frame(rig.window, rig.tree())
  rig.handle.focus(rig.window)
  frame(rig.window, rig.tree())
  rig
}

///|
fn KsRig::tree(self : KsRig) -> @ui.Div {
  @ui.div()
  .size_full()
  .key_context("Editor")
  .track_focus(self.handle)
  .on_action(self.save, (_, _) => self.log.push("save"))
  .on_action(self.open_keymap, (_, _) => self.log.push("open_keymap"))
  .on_action(self.other, (_, _) => self.log.push("other"))
  .on_key_down((e, _, _) => self.log.push("key:" + ks_name(e.keystroke)))
}

///|
/// 过去 `ms` 毫秒，到点的定时器随之触发。
fn KsRig::advance(self : KsRig, ms : Double) -> Unit {
  self.now.val = self.now.val + ms
  self.app.poll_background() |> ignore
}

///|
/// 按键并返回有没有被吃掉；序列重放产生的动作和监听者调用都记在 `log` 里。
fn KsRig::press(self : KsRig, keys : String) -> Bool {
  key(self.window, keys)
}

///|
fn KsRig::pending(self : KsRig) -> Array[String] {
  self.window.pending_keystrokes().map(ks_name)
}

///|
/// 打出字符：和平台层转来的按键一样带 `key_char`。
fn ks_type(window : @ui.Window, text : String) -> Bool {
  window.dispatch_key_down({
    keystroke: {
      modifiers: @ui.Modifiers::none(),
      key: text,
      key_char: Some(text),
      code: None,
    },
    is_held: false,
  })
}

///|
test "序列：按下前缀挂起并吃掉按键，序列走完才触发动作" {
  let rig = ks_rig([
    @ui.KeyBinding::new("cmd-k cmd-s", @ui.action("test::Save")),
  ])
  assert_true(rig.press("cmd-k"))
  // 前缀期间动作没有触发，也没有交给 on_key_down
  assert_eq(rig.log, [])
  assert_eq(rig.pending(), ["cmd-k"])
  assert_true(rig.window.has_pending_keystrokes())
  assert_true(rig.press("cmd-s"))
  assert_eq(rig.log, ["save"])
  assert_eq(rig.pending(), [])
  assert_false(rig.window.has_pending_keystrokes())
  // 走完一次后又可以重新开始
  rig.press("cmd-k") |> ignore
  rig.press("cmd-s") |> ignore
  assert_eq(rig.log, ["save", "save"])
}

///|
test "序列：三个键的序列逐个前进，挂起的内容按顺序可查" {
  let rig = ks_rig([
    @ui.KeyBinding::new("ctrl-x ctrl-s a", @ui.action("test::Save")),
  ])
  rig.press("ctrl-x") |> ignore
  assert_eq(rig.pending(), ["ctrl-x"])
  rig.press("ctrl-s") |> ignore
  assert_eq(rig.pending(), ["ctrl-x", "ctrl-s"])
  rig.press("a") |> ignore
  assert_eq(rig.pending(), [])
  assert_eq(rig.log, ["save"])
}

///|
test "序列走不通：挂起的按键按原样重放给 on_key_down，当前按键照常处理" {
  let rig = ks_rig([
    @ui.KeyBinding::new("cmd-k cmd-s", @ui.action("test::Save")),
  ])
  rig.press("cmd-k") |> ignore
  // 不匹配的 x：先重放 cmd-k，再处理 x；没有绑定的 x 交给 on_key_down
  assert_false(rig.press("x"))
  assert_eq(rig.log, ["key:cmd-k", "key:x"])
  assert_eq(rig.pending(), [])
}

///|
test "序列走不通：当前按键自己可以是单键绑定，也可以开始新的序列" {
  let rig = ks_rig([
    @ui.KeyBinding::new("a b", @ui.action("test::Save")),
    @ui.KeyBinding::new("c d", @ui.action("test::OpenKeymap")),
    @ui.KeyBinding::new("x", @ui.action("test::Other")),
  ])
  rig.press("a") |> ignore
  // c 打断 a b：重放 a，c 开始新的序列
  assert_true(rig.press("c"))
  assert_eq(rig.log, ["key:a"])
  assert_eq(rig.pending(), ["c"])
  rig.press("d") |> ignore
  assert_eq(rig.log, ["key:a", "open_keymap"])
  // x 是单键绑定：打断序列后重放 a，x 触发自己的动作
  rig.log.clear()
  rig.press("a") |> ignore
  assert_true(rig.press("x"))
  assert_eq(rig.log, ["key:a", "other"])
  assert_eq(rig.pending(), [])
}

///|
test "序列：前缀自己也是绑定时，不匹配的按键先触发短绑定再处理当前按键（GPUI 同名用例）" {
  let rig = ks_rig([
    @ui.KeyBinding::new("ctrl-b", @ui.action("test::Save")),
    @ui.KeyBinding::new("ctrl-b h", @ui.action("test::OpenKeymap")),
    @ui.KeyBinding::new("x", @ui.action("test::Other")),
  ])
  assert_true(rig.press("ctrl-b"))
  // ctrl-b 是完整绑定但还有更长的：挂起，不立即触发
  assert_eq(rig.log, [])
  assert_eq(rig.pending(), ["ctrl-b"])
  assert_true(rig.press("x"))
  assert_eq(rig.log, ["save", "other"])
  assert_eq(rig.pending(), [])
  // 没有后续按键时超时触发短绑定
  rig.log.clear()
  rig.press("ctrl-b") |> ignore
  rig.advance(999.0)
  assert_eq(rig.log, [])
  assert_eq(rig.pending(), ["ctrl-b"])
  rig.advance(1.0)
  assert_eq(rig.log, ["save"])
  assert_eq(rig.pending(), [])
  // 超时之前走完长序列：只触发长的
  rig.log.clear()
  rig.press("ctrl-b") |> ignore
  rig.advance(500.0)
  rig.press("h") |> ignore
  assert_eq(rig.log, ["open_keymap"])
  rig.advance(5000.0)
  assert_eq(rig.log, ["open_keymap"])
}

///|
test "序列：默认每次挂起都计时，超时后挂起的按键按原样重放，之后不会接上旧的前缀" {
  let rig = ks_rig([
    @ui.KeyBinding::new("cmd-k cmd-s", @ui.action("test::Save")),
  ])
  assert_eq(
    rig.app.pending_input_timeout_policy(),
    @ui.PendingInputTimeout::Always,
  )
  rig.press("cmd-k") |> ignore
  rig.advance(999.0)
  assert_eq(rig.pending(), ["cmd-k"])
  assert_eq(rig.log, [])
  rig.advance(1.0)
  assert_eq(rig.pending(), [])
  assert_eq(rig.log, ["key:cmd-k"])
  // 超时之后的 cmd-s 只是普通按键
  assert_false(rig.press("cmd-s"))
  assert_eq(rig.log, ["key:cmd-k", "key:cmd-s"])
}

///|
test "序列：默认每走一步重新计时，最后一步之后才开始等超时" {
  let rig = ks_rig([
    @ui.KeyBinding::new("ctrl-b h j", @ui.action("test::OpenKeymap")),
  ])
  rig.press("ctrl-b") |> ignore
  rig.advance(900.0)
  rig.press("h") |> ignore
  // 从 h 起重新计 1 秒：距第一个键 1800 ms，仍然挂着
  rig.advance(900.0)
  assert_eq(rig.pending(), ["ctrl-b", "h"])
  assert_eq(rig.log, [])
  rig.advance(100.0)
  assert_eq(rig.pending(), [])
  // 没有任何绑定可触发：两个按键按顺序原样重放
  assert_eq(rig.log, ["key:ctrl-b", "key:h"])
}

///|
test "序列：WhenNeeded 下没有单独绑定、也打不出文字的前缀不会超时，一直等下一个键" {
  let rig = ks_rig([
    @ui.KeyBinding::new("cmd-k cmd-s", @ui.action("test::Save")),
  ])
  rig.app.set_pending_input_timeout_policy(WhenNeeded)
  rig.press("cmd-k") |> ignore
  rig.advance(60000.0)
  assert_eq(rig.pending(), ["cmd-k"])
  assert_eq(rig.log, [])
  assert_true(rig.press("cmd-s"))
  assert_eq(rig.log, ["save"])
}

///|
test "序列：WhenNeeded 下超时从序列需要计时的那一刻起算，重放的是挂起时最长匹配的绑定" {
  let rig = ks_rig([
    @ui.KeyBinding::new("ctrl-b h", @ui.action("test::Save")),
    @ui.KeyBinding::new("ctrl-b h j", @ui.action("test::OpenKeymap")),
  ])
  rig.app.set_pending_input_timeout_policy(WhenNeeded)
  rig.press("ctrl-b") |> ignore
  // ctrl-b 本身不是绑定也打不出文字：不计时
  rig.advance(5000.0)
  assert_eq(rig.pending(), ["ctrl-b"])
  // h 之后 `ctrl-b h` 自己是完整绑定，从这时开始计时
  rig.press("h") |> ignore
  rig.advance(900.0)
  assert_eq(rig.log, [])
  rig.advance(100.0)
  assert_eq(rig.log, ["save"])
  assert_eq(rig.pending(), [])
  // 序列又前进一步，计时重新开始
  rig.log.clear()
  rig.press("ctrl-b") |> ignore
  rig.press("h") |> ignore
  rig.advance(800.0)
  rig.press("j") |> ignore
  assert_eq(rig.log, ["open_keymap"])
}

///|
test "序列：超时时间可以设置，已经挂起的不受影响" {
  let rig = ks_rig([
    @ui.KeyBinding::new("g", @ui.action("test::Save")),
    @ui.KeyBinding::new("g g", @ui.action("test::OpenKeymap")),
  ])
  assert_eq(rig.app.pending_input_timeout(), 1000.0)
  rig.app.set_pending_input_timeout(300.0)
  rig.press("g") |> ignore
  rig.advance(299.0)
  assert_eq(rig.log, [])
  rig.advance(1.0)
  assert_eq(rig.log, ["save"])
  rig.press("g") |> ignore
  rig.press("g") |> ignore
  assert_eq(rig.log, ["save", "open_keymap"])
}

///|
test "序列：后登记的单键绑定盖过先登记的长序列，不挂起" {
  let rig = ks_rig([
    @ui.KeyBinding::new("ctrl-k ctrl-s", @ui.action("test::Save")),
    @ui.KeyBinding::new("ctrl-k", @ui.action("test::Other")),
  ])
  assert_true(rig.press("ctrl-k"))
  assert_eq(rig.log, ["other"])
  assert_eq(rig.pending(), [])
  // 顺序反过来：长序列后登记，前缀挂起
  let reversed = ks_rig([
    @ui.KeyBinding::new("ctrl-k", @ui.action("test::Other")),
    @ui.KeyBinding::new("ctrl-k ctrl-s", @ui.action("test::Save")),
  ])
  reversed.press("ctrl-k") |> ignore
  assert_eq(reversed.log, [])
  assert_eq(reversed.pending(), ["ctrl-k"])
}

///|
test "序列：绑定的上下文不满足时不挂起" {
  let rig = ks_rig([
    @ui.KeyBinding::new(
      "cmd-k cmd-s",
      @ui.action("test::Save"),
      context="Other",
    ),
  ])
  assert_false(rig.press("cmd-k"))
  assert_eq(rig.log, ["key:cmd-k"])
  assert_eq(rig.pending(), [])
}

///|
test "序列：挂起状态可以观察，序列前进、走完、走不通时都通知，还能列出可以接着按的键" {
  let rig = ks_rig([
    @ui.KeyBinding::new("cmd-k cmd-s", @ui.action("test::Save")),
    @ui.KeyBinding::new("cmd-k cmd-o", @ui.action("test::OpenKeymap")),
    @ui.KeyBinding::new("cmd-k cmd-u", @ui.action("test::Other")),
    @ui.KeyBinding::new("cmd-k cmd-u", @ui.unbind(@ui.action("test::Other"))),
    @ui.KeyBinding::new("cmd-j cmd-s", @ui.action("test::Other")),
  ])
  let seen = []
  let subscription = rig.window.observe_pending_input((window, _) => {
    seen.push(window.pending_keystrokes().map(ks_name))
  })
  assert_eq(rig.window.possible_next_bindings(), [])
  rig.press("cmd-k") |> ignore
  assert_eq(seen, [["cmd-k"]])
  // 接着能按 cmd-s 和 cmd-o；被 Unbind 取消的 cmd-u 不列出，别的前缀的也不列出
  let next = rig.window
    .possible_next_bindings()
    .map(b => b.follow_up.map(ks_name))
  assert_eq(next, [["cmd-o"], ["cmd-s"]])
  rig.press("cmd-s") |> ignore
  assert_eq(seen, [["cmd-k"], []])
  rig.press("cmd-k") |> ignore
  rig.press("x") |> ignore
  assert_eq(seen, [["cmd-k"], [], ["cmd-k"], []])
  subscription.unsubscribe()
  rig.press("cmd-k") |> ignore
  assert_eq(seen.length(), 4)
  assert_eq(rig.pending(), ["cmd-k"])
}

///|
test "序列：挂起状态变化让窗口重绘，状态栏能读到最新的挂起按键" {
  let rig = ks_rig([
    @ui.KeyBinding::new("cmd-k cmd-s", @ui.action("test::Save")),
  ])
  frame(rig.window, rig.tree())
  assert_false(rig.window.is_dirty())
  rig.press("cmd-k") |> ignore
  assert_true(rig.window.is_dirty())
  frame(rig.window, rig.tree())
  assert_false(rig.window.is_dirty())
  rig.window.clear_pending_keystrokes()
  assert_true(rig.window.is_dirty())
  assert_eq(rig.pending(), [])
}

///|
test "序列：焦点变了挂起的序列直接丢弃，不重放，也不会在超时后重放" {
  let rig = ks_rig([
    @ui.KeyBinding::new("g", @ui.action("test::Save")),
    @ui.KeyBinding::new("g g", @ui.action("test::OpenKeymap")),
  ])
  rig.press("g") |> ignore
  assert_eq(rig.pending(), ["g"])
  rig.window.blur()
  assert_eq(rig.pending(), [])
  rig.advance(5000.0)
  assert_eq(rig.log, [])
}

///|
test "序列：按序列反查绑定，得到完整的按键序列" {
  let rig = ks_rig([
    @ui.KeyBinding::new(
      "cmd-k cmd-s",
      @ui.action("test::Save"),
      context="Editor",
    ),
  ])
  let binding = rig.app.binding_for_action_in_context(
    @ui.action("test::Save"),
    Some("Editor"),
  )
  guard binding is Some(binding) else { abort("没有找到绑定") }
  assert_true(binding.is_sequence())
  assert_eq(binding.keystrokes().map(ks_name), ["cmd-k", "cmd-s"])
  assert_eq(
    rig.window
    .binding_for_action(@ui.action("test::Save"))
    .map(b => b.keystrokes().map(ks_name)),
    Some(["cmd-k", "cmd-s"]),
  )
  // 上下文不满足时反查不到
  assert_true(
    rig.app.binding_for_action_in_context(
      @ui.action("test::Save"),
      Some("Other"),
    )
    is None,
  )
}

///|
test "序列：Keystroke::parse_sequence 按空白拆开，单个按键是长度 1 的序列" {
  assert_eq(@ui.Keystroke::parse_sequence("cmd-k  cmd-s").map(ks_name), [
    "cmd-k", "cmd-s",
  ])
  assert_eq(@ui.Keystroke::parse_sequence("a").length(), 1)
  let binding = @ui.KeyBinding::new("g g", @ui.action("test::Save"))
  assert_eq(binding.keystroke, @ui.Keystroke::parse("g"))
  assert_eq(binding.follow_up, [@ui.Keystroke::parse("g")])
  assert_false(@ui.KeyBinding::new("g", @ui.action("test::Save")).is_sequence())
}

// ---- 文本输入框 ----

///|
priv struct KsForm {
  input : @ui.Entity[@ui.TextInput]
  seq : @ui.Action
  log : Array[String]
}

///|
impl @ui.Render for KsForm with fn render(self, _window, _cx) {
  @ui.div()
  .w(300.0)
  .on_action(self.seq, (_, _) => self.log.push("seq"))
  .child(self.input)
  .into_any()
}

///|
fn ks_input_window(
  bindings : Array[@ui.KeyBinding],
) -> (
  @ui.App,
  @ui.Window,
  @ui.Entity[@ui.TextInput],
  Ref[Double],
  Array[String],
) {
  let app = fonts()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  app.bind_keys(bindings)
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  let log = []
  window.set_root(
    app.new_entity(_ => KsForm::{ input, seq: @ui.action("test::Seq"), log, }),
  )
  window.render_root(400.0, 300.0, 1.0) |> ignore
  input.read(app).focus_handle().focus(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  (app, window, input, now, log)
}

///|
test "序列：走不通时挂起的字符按原样打进文本输入框，顺序不变" {
  let (app, window, input, _, log) = ks_input_window([
    @ui.KeyBinding::new("j k", @ui.action("test::Seq"), context="TextInput"),
  ])
  // j 是序列前缀：被吃掉，输入框里还没有字
  assert_true(ks_type(window, "j"))
  assert_eq(input.read(app).text(), "")
  assert_eq(window.pending_keystrokes().map(ks_name), ["j"])
  // a 打断：j 先进输入框，a 再进
  assert_true(ks_type(window, "a"))
  assert_eq(input.read(app).text(), "ja")
  assert_eq(window.pending_keystrokes(), [])
  assert_eq(log, [])
  // 序列走完：触发动作，字符不进输入框
  ks_type(window, "j") |> ignore
  ks_type(window, "k") |> ignore
  assert_eq(log, ["seq"])
  assert_eq(input.read(app).text(), "ja")
}

///|
test "序列：能打出文字的前缀超时后按原样打进文本输入框" {
  let (app, window, input, now, log) = ks_input_window([
    @ui.KeyBinding::new("j k", @ui.action("test::Seq"), context="TextInput"),
  ])
  ks_type(window, "j") |> ignore
  now.val = 999.0
  app.poll_background() |> ignore
  assert_eq(input.read(app).text(), "")
  assert_eq(window.pending_keystrokes().map(ks_name), ["j"])
  now.val = 1000.0
  app.poll_background() |> ignore
  assert_eq(input.read(app).text(), "j")
  assert_eq(window.pending_keystrokes(), [])
  assert_eq(log, [])
  // 超时之后再按 k 只是普通字符，不会接上已经重放过的 j
  ks_type(window, "k") |> ignore
  assert_eq(input.read(app).text(), "jk")
  assert_eq(log, [])
}

///|
test "序列：重放时 Ctrl、Cmd 组合键不会当成文字打进输入框" {
  let (app, window, input, _, _) = ks_input_window([
    @ui.KeyBinding::new(
      "cmd-k cmd-s",
      @ui.action("test::Seq"),
      context="TextInput",
    ),
  ])
  window.dispatch_key_down({
    keystroke: {
      modifiers: { ..@ui.Modifiers::none(), platform: true, },
      key: "k",
      key_char: Some("k"),
      code: None,
    },
    is_held: false,
  })
  |> ignore
  assert_eq(window.pending_keystrokes().map(ks_name), ["cmd-k"])
  ks_type(window, "x") |> ignore
  assert_eq(input.read(app).text(), "x")
}
