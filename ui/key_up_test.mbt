// 松键、按住重复、失焦补发、键位匹配和键盘布局。

///|
/// 平台层转来的按键：键名、物理键位、修饰键。
fn stroke(
  key : String,
  code : String,
  modifiers~ : @ui.Modifiers = @ui.Modifiers::none(),
  key_char? : String,
) -> @ui.Keystroke {
  { modifiers, key, key_char, code: Some(code), }
}

///|
let cmd : @ui.Modifiers = { ..@ui.Modifiers::none(), platform: true, }

///|
let cmd_shift : @ui.Modifiers = { ..cmd, shift: true, }

///|
/// 外层、内层两个能获得焦点的元素，按键的四种监听都记进 `log`。
fn key_tree(
  log : Array[String],
  outer : @ui.FocusHandle,
  inner : @ui.FocusHandle,
) -> @ui.AnyElement {
  let listen = (el : @ui.Div, name : String) => {
    el
    .capture_key_down((e, _, _) => log.push("\{name} 捕获 \{e.keystroke.key}"))
    .on_key_down((e, _, _) => {
      log.push(
        "\{name} 按下 \{e.keystroke.key}\{if e.is_held { " 重复" } else { "" }}",
      )
    })
    .capture_key_up((e, _, _) => {
      log.push("\{name} 捕获松开 \{e.keystroke.key}")
    })
    .on_key_up((e, _, _) => log.push("\{name} 松开 \{e.keystroke.key}"))
  }
  listen(@ui.div().size(100.0).track_focus(outer), "外")
  .child(listen(@ui.div().size(50.0).track_focus(inner), "内"))
  .into_any()
}

///|
test "按下和松开都先从外向内捕获，再从内向外冒泡；没按下过的键没有松开" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (outer, inner) = (app.focus_handle(), app.focus_handle())
  let log = []
  window.focus(inner.id())
  window.draw(key_tree(log, outer, inner), 100.0, 100.0, 1.0)
  let a = stroke("a", "KeyA")
  assert_false(window.dispatch_key_up({ keystroke: a, }))
  assert_eq(log, [])
  window.dispatch_key_down({ keystroke: a, is_held: false, }) |> ignore
  assert_eq(log, [
    "外 捕获 a", "内 捕获 a", "内 按下 a", "外 按下 a",
  ])
  log.clear()
  assert_false(window.dispatch_key_up({ keystroke: a, }))
  assert_eq(log, [
    "外 捕获松开 a", "内 捕获松开 a", "内 松开 a", "外 松开 a",
  ])
  log.clear()
  // 松开只送一次
  window.dispatch_key_up({ keystroke: a, }) |> ignore
  assert_eq(log, [])
}

///|
test "按住产生重复按下，松开一次；漏掉松开又重新按下时先补发" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let handle = app.focus_handle()
  let log = []
  let tree = () => {
    @ui.div()
    .size(100.0)
    .track_focus(handle)
    .on_key_down((e, _, _) => {
      log.push(if e.is_held { "重复" } else { "按下" })
    })
    .on_key_up((e, _, _) => log.push("松开 \{e.keystroke.key}"))
    .into_any()
  }
  window.focus(handle.id())
  window.draw(tree(), 100.0, 100.0, 1.0)
  let a = stroke("a", "KeyA")
  window.dispatch_key_down({ keystroke: a, is_held: false, }) |> ignore
  window.dispatch_key_down({ keystroke: a, is_held: true, }) |> ignore
  window.dispatch_key_down({ keystroke: a, is_held: true, }) |> ignore
  // 按住期间按了 Shift、换了布局，键名变了，仍是同一个键；松开报告按下时的键名
  window.dispatch_key_up({ keystroke: stroke("ф", "KeyA"), }) |> ignore
  assert_eq(log, ["按下", "重复", "重复", "松开 a"])
  log.clear()
  window.dispatch_key_down({ keystroke: a, is_held: false, }) |> ignore
  window.dispatch_key_down({ keystroke: a, is_held: false, }) |> ignore
  assert_eq(log, ["按下", "松开 a", "按下"])
}

///|
test "窗口失去焦点时补发所有按着的键的松开，之后系统再送的松开不重复" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let handle = app.focus_handle()
  let log = []
  let save = @ui.action("save")
  app.bind_keys([@ui.KeyBinding::new("cmd-s", save)])
  window.focus(handle.id())
  window.draw(
    @ui.div()
    .size(100.0)
    .track_focus(handle)
    .on_action(save, (_, _) => log.push("保存"))
    .on_key_up((e, window, _) => {
      log.push("松开 \{e.keystroke.key} \{window.is_active()}")
    })
    .into_any(),
    100.0,
    100.0,
    1.0,
  )
  let space = stroke("space", "Space")
  // 按下被绑定处理掉的键，松开照样送到
  let s = stroke("s", "KeyS", modifiers=cmd)
  window.dispatch_key_down({ keystroke: space, is_held: false, }) |> ignore
  window.dispatch_key_down({ keystroke: s, is_held: false, }) |> ignore
  window.set_active(false)
  assert_eq(log, ["保存", "松开 s true", "松开 space true"])
  log.clear()
  window.dispatch_key_up({ keystroke: space, }) |> ignore
  window.set_active(true)
  window.set_active(false)
  assert_eq(log, [])
}

///|
test "软键盘的按键按下后马上松开" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (outer, inner) = (app.focus_handle(), app.focus_handle())
  let log = []
  window.focus(outer.id())
  window.draw(key_tree(log, outer, inner), 100.0, 100.0, 1.0)
  window.dispatch_soft_key("backspace", @ui.Modifiers::none()) |> ignore
  assert_eq(log, [
    "外 捕获 backspace", "外 按下 backspace", "外 捕获松开 backspace",
    "外 松开 backspace",
  ])
}

///|
test "方括号里是物理键位：只认位置，不认字符" {
  let binding = @ui.Keystroke::parse("cmd-[KeyZ]")
  assert_eq(binding.code, Some("KeyZ"))
  assert_eq(binding.key, "z")
  // 德语键盘上美式 Z 的位置是 y
  assert_true(binding.matches(stroke("y", "KeyZ", modifiers=cmd)))
  assert_false(binding.matches(stroke("z", "KeyY", modifiers=cmd)))
  assert_false(binding.matches(stroke("y", "KeyZ", modifiers=cmd_shift)))
  // 不知道键位的按键按键名比
  assert_true(binding.matches(@ui.Keystroke::parse("cmd-z")))
  // `[` 本身照旧是一个键
  assert_eq(@ui.Keystroke::parse("cmd-[").key, "[")
  assert_eq(@ui.Keystroke::parse("cmd-[").code, None)
}

///|
test "按字符写的绑定跟着布局走，和物理键位的绑定可以同时用" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let log = []
  let (undo, position, comment) = (
    @ui.action("undo"),
    @ui.action("position"),
    @ui.action("comment"),
  )
  app.bind_keys([
    @ui.KeyBinding::new("cmd-z", undo),
    @ui.KeyBinding::new("cmd-[KeyW]", position),
    @ui.KeyBinding::new("cmd-/", comment),
  ])
  let handle = app.focus_handle()
  window.focus(handle.id())
  window.draw(
    @ui.div()
    .size(100.0)
    .track_focus(handle)
    .on_action(undo, (_, _) => log.push("undo"))
    .on_action(position, (_, _) => log.push("position"))
    .on_action(comment, (_, _) => log.push("comment"))
    .into_any(),
    100.0,
    100.0,
    1.0,
  )
  let press = (keystroke : @ui.Keystroke) => {
    window.dispatch_key_down({ keystroke, is_held: false, }) |> ignore
    window.dispatch_key_up({ keystroke, }) |> ignore
  }
  // 法语键盘：美式 W 的位置打出 z，美式 Z 的位置打出 w
  press(stroke("w", "KeyZ", modifiers=cmd))
  assert_eq(log, [])
  press(stroke("z", "KeyW", modifiers=cmd))
  assert_eq(log, ["position"])
  log.clear()
  // 德语键盘：`/` 是 Shift+7
  press(stroke("7", "Digit7", modifiers=cmd_shift, key_char="/"))
  assert_eq(log, ["comment"])
}

///|
test "打不出拉丁字母的布局：带修饰键时按美式键盘的位置匹配，直接写该字符的绑定优先" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let log = []
  let actions = ["undo", "redo", "plain", "exact", "colon"].map(@ui.action)
  app.bind_keys([
    @ui.KeyBinding::new("cmd-z", actions[0]),
    @ui.KeyBinding::new("cmd-shift-z", actions[1]),
    @ui.KeyBinding::new("g", actions[2]),
    @ui.KeyBinding::new("cmd-;", actions[4]),
  ])
  let handle = app.focus_handle()
  window.focus(handle.id())
  let mut root = @ui.div().size(100.0).track_focus(handle)
  for action in actions {
    root = root.on_action(action, (_, _) => log.push(action.name))
  }
  window.draw(root.into_any(), 100.0, 100.0, 1.0)
  let press = (keystroke : @ui.Keystroke) => {
    window.dispatch_key_down({ keystroke, is_held: false, }) |> ignore
    window.dispatch_key_up({ keystroke, }) |> ignore
  }
  press(stroke("я", "KeyZ", modifiers=cmd))
  press(stroke("я", "KeyZ", modifiers=cmd_shift))
  // macOS 按着 Cmd 时俄语布局给出拉丁字母，不能忽略 Shift
  press(stroke("я", "KeyZ", modifiers=cmd_shift, key_char="z"))
  assert_eq(log, ["undo", "redo", "redo"])
  log.clear()
  // 没按修饰键是在打字；德语的 ö 不是字母键的位置，不当作分号
  press(stroke("п", "KeyG", key_char="п"))
  press(stroke("ö", "Semicolon", modifiers=cmd))
  assert_eq(log, [])
  app.bind_keys([@ui.KeyBinding::new("cmd-я", actions[3])])
  press(stroke("я", "KeyZ", modifiers=cmd))
  assert_eq(log, ["exact"])
}

///|
test "键盘布局变化时通知，相同的布局不重复通知" {
  let app = @ui.App::new()
  let log = []
  assert_eq(app.keyboard_layout(), None)
  let subscription = app.observe_keyboard_layout((layout, _) => {
    log.push(layout.map(l => l.name).unwrap_or("无"))
  })
  app.set_keyboard_layout(Some({ id: "us", name: "U.S.", }))
  app.set_keyboard_layout(Some({ id: "us", name: "U.S.", }))
  app.set_keyboard_layout(Some({ id: "de", name: "German", }))
  assert_eq(app.keyboard_layout(), Some({ id: "de", name: "German", }))
  subscription.unsubscribe()
  app.set_keyboard_layout(None)
  assert_eq(log, ["U.S.", "German"])
}
