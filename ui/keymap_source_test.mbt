// 绑定来源优先级（Framework < Base < User）、`unbind(action)` 和 `NoAction` 的来源规则，
// 以及按动作反查对它们的尊重。语义对照 GPUI 的 `KeyBindingMetaIndex`、`Unbind`、
// `Keymap::bindings_for_input` 和 `bindings_for_action`。

///|
priv struct SrcRig {
  app : @ui.App
  window : @ui.Window
  /// Outer > Editor 里的焦点
  editor : @ui.FocusHandle
  /// 只在 Outer 里的焦点，不在 Editor 里
  plain : @ui.FocusHandle
  log : Array[String]
}

///|
fn src_action(name : String) -> @ui.Action {
  @ui.action("test::" + name)
}

///|
fn SrcRig::tree(self : SrcRig) -> @ui.Div {
  let log = self.log
  @ui.div()
  .size_full()
  .key_context("Outer")
  .on_action(src_action("A"), (_, _) => log.push("A"))
  .on_action(src_action("B"), (_, _) => log.push("B"))
  .on_action(src_action("C"), (_, _) => log.push("C"))
  .child(
    @ui.div()
    .size(100.0)
    .key_context("Editor")
    .track_focus(self.editor)
    .on_action(src_action("D"), (_, _) => log.push("D")),
  )
  .child(@ui.div().size(20.0).track_focus(self.plain))
}

///|
fn src_rig(register : (@ui.App) -> Unit) -> SrcRig {
  let app = @ui.App::new()
  register(app)
  let rig = {
    app,
    window: @ui.Window::new(app),
    editor: app.focus_handle(),
    plain: app.focus_handle(),
    log: [],
  }
  frame(rig.window, rig.tree())
  rig.editor.focus(rig.window)
  frame(rig.window, rig.tree())
  rig
}

///|
/// 按键后返回动作日志，并清空日志。
fn SrcRig::press(self : SrcRig, keys : String) -> Array[String] {
  self.log.clear()
  key(self.window, keys) |> ignore
  self.log.copy()
}

///|
fn src_keys(bindings : Array[@ui.KeyBinding]) -> Array[@ui.Keystroke] {
  bindings.map(b => b.keystroke)
}

///|
test "来源：用户盖过基础键位盖过框架自带，不论登记顺序" {
  let rig = src_rig(app => {
    app.bind_keys([@ui.KeyBinding::new("x", src_action("A"))], source=User)
    app.bind_keys([@ui.KeyBinding::new("x", src_action("B"))], source=Base)
    app.bind_keys([@ui.KeyBinding::new("x", src_action("C"))], source=Framework)
  })
  // 登记顺序是 User、Base、Framework，仍然是 User 胜
  assert_eq(rig.press("x"), ["A"])
  // 反查：被盖住的绑定不报告
  let app = rig.app
  assert_true(
    app.binding_for_action_in_context(src_action("A"), None) is Some(_),
  )
  assert_true(app.binding_for_action_in_context(src_action("B"), None) is None)
  assert_true(app.binding_for_action_in_context(src_action("C"), None) is None)
}

///|
test "来源：同一来源里后登记的优先，默认来源是 User" {
  let rig = src_rig(app => {
    app.bind_keys([
      @ui.KeyBinding::new("x", src_action("A")),
      @ui.KeyBinding::new("x", src_action("B")),
    ])
  })
  assert_eq(rig.press("x"), ["B"])
  assert_eq(
    @ui.KeyBinding::new("x", src_action("A")).source,
    @ui.KeyBindingSource::User,
  )
  assert_eq(
    @ui.KeyBinding::new("x", src_action("A"), source=Base).source,
    @ui.KeyBindingSource::Base,
  )
  assert_eq(
    @ui.KeyBinding::new("x", src_action("A")).with_source(Framework).source,
    @ui.KeyBindingSource::Framework,
  )
}

///|
test "来源：上下文深度仍然先于来源，框架自带的深层绑定盖过用户的浅层绑定" {
  // 焦点在 Editor（栈 [Outer, Editor]）：Editor 的绑定深度 2，Outer 的是 1
  let rig = src_rig(app => {
    app.bind_keys(
      [@ui.KeyBinding::new("x", src_action("B"), context="Outer")],
      source=User,
    )
    app.bind_keys(
      [@ui.KeyBinding::new("x", src_action("D"), context="Editor")],
      source=Framework,
    )
  })
  assert_eq(rig.press("x"), ["D"])
}

///|
test "来源：bind_keys 的 source 覆盖绑定自带的来源，不给时保持绑定自己的" {
  let rig = src_rig(app => {
    app.bind_keys([@ui.KeyBinding::new("x", src_action("A"))], source=Framework)
    app.bind_keys([@ui.KeyBinding::new("x", src_action("B"), source=Base)])
  })
  // B 自带 Base，盖过被登记成 Framework 的 A
  assert_eq(rig.press("x"), ["B"])
  assert_eq(rig.app.bindings_for_action(src_action("A")).map(b => b.source), [
    @ui.KeyBindingSource::Framework,
  ])
  assert_eq(rig.app.bindings_for_action(src_action("B")).map(b => b.source), [
    @ui.KeyBindingSource::Base,
  ])
}

///|
test "来源：输入框自带的键位是 Framework 来源，应用的同键绑定盖过它" {
  let app = @ui.App::new()
  let defaults = app.bindings_for_action(@ui.input_word_left)
  assert_true(defaults.length() > 0)
  for binding in defaults {
    assert_eq(binding.source, @ui.KeyBindingSource::Framework)
  }
}

///|
test "来源：按动作反查按来源排序，用户的键位排在前面，被取消的不出现" {
  let app = @ui.App::new()
  let a = src_action("A")
  app.bind_keys([@ui.KeyBinding::new("ctrl-1", a)], source=Framework)
  app.bind_keys([@ui.KeyBinding::new("ctrl-2", a)], source=User)
  app.bind_keys([@ui.KeyBinding::new("ctrl-3", a)], source=Base)
  app.bind_keys([@ui.KeyBinding::new("ctrl-4", a)], source=User)
  assert_eq(src_keys(app.bindings_for_action(a)), [
    @ui.Keystroke::parse("ctrl-4"),
    @ui.Keystroke::parse("ctrl-2"),
    @ui.Keystroke::parse("ctrl-3"),
    @ui.Keystroke::parse("ctrl-1"),
  ])
  // 显示快捷键用最优先的那个
  assert_eq(
    app.binding_for_action_in_context(a, None).map(b => b.keystroke),
    Some(@ui.Keystroke::parse("ctrl-4")),
  )
  // 取消最优先的两个之后，退回到来源强的 Base
  app.bind_keys([
    @ui.KeyBinding::new("ctrl-4", @ui.unbind(a)),
    @ui.KeyBinding::new("ctrl-2", @ui.unbind(a)),
  ])
  assert_eq(src_keys(app.bindings_for_action(a)), [
    @ui.Keystroke::parse("ctrl-3"),
    @ui.Keystroke::parse("ctrl-1"),
  ])
  assert_eq(
    app.binding_for_action_in_context(a, None).map(b => b.keystroke),
    Some(@ui.Keystroke::parse("ctrl-3")),
  )
}

///|
test "Unbind：只取消这个键上的这个动作，别的动作和别的键不受影响" {
  let rig = src_rig(app => {
    app.bind_keys([
      @ui.KeyBinding::new("x", src_action("A"), context="Outer"),
      @ui.KeyBinding::new("x", src_action("B"), context="Outer"),
      @ui.KeyBinding::new("y", src_action("A")),
      @ui.KeyBinding::new("x", @ui.unbind(src_action("B")), context="Outer"),
    ])
  })
  // 最优先的 B 被取消，露出下面的 A
  assert_eq(rig.press("x"), ["A"])
  assert_eq(rig.press("y"), ["A"])
  let app = rig.app
  assert_eq(app.bindings_for_action(src_action("B")), [])
  assert_eq(app.bindings_for_action(src_action("A")).length(), 2)
  assert_true(
    app.binding_for_action_in_context(src_action("B"), Some("Outer")) is None,
  )
}

///|
test "Unbind：它自己不触发动作，取消后这个键什么也不分发" {
  let rig = src_rig(app => {
    app.bind_keys([
      @ui.KeyBinding::new("x", src_action("A")),
      @ui.KeyBinding::new("x", @ui.unbind(src_action("A"))),
    ])
  })
  assert_false(key(rig.window, "x"))
  assert_eq(rig.log, [])
  assert_true(@ui.unbind(src_action("A")).is_unbind())
  assert_eq(@ui.unbind(src_action("A")).unbound_action(), Some(src_action("A")))
  assert_false(src_action("A").is_unbind())
  assert_eq(src_action("A").unbound_action(), None)
}

///|
test "Unbind：要比被取消的绑定优先才有效，登记在它前面的取消不了后登记的" {
  let rig = src_rig(app => {
    app.bind_keys([
      @ui.KeyBinding::new("x", @ui.unbind(src_action("A"))),
      @ui.KeyBinding::new("x", src_action("A")),
    ])
  })
  assert_eq(rig.press("x"), ["A"])
  assert_eq(rig.app.bindings_for_action(src_action("A")).length(), 1)
}

///|
test "Unbind：来源弱的取消不了来源强的绑定，来源强的能取消后登记的弱绑定" {
  // Base 的 Unbind 管不到 User 的 A
  let weak = src_rig(app => {
    app.bind_keys([@ui.KeyBinding::new("x", src_action("A"))], source=User)
    app.bind_keys(
      [@ui.KeyBinding::new("x", @ui.unbind(src_action("A")))],
      source=Base,
    )
  })
  assert_eq(weak.press("x"), ["A"])
  assert_eq(weak.app.bindings_for_action(src_action("A")).length(), 1)
  // User 的 Unbind 先登记，后登记的 Framework 的 A 仍然被它取消
  let strong = src_rig(app => {
    app.bind_keys(
      [@ui.KeyBinding::new("x", @ui.unbind(src_action("A")))],
      source=User,
    )
    app.bind_keys([@ui.KeyBinding::new("x", src_action("A"))], source=Framework)
  })
  assert_eq(strong.press("x"), [])
  assert_eq(strong.app.bindings_for_action(src_action("A")), [])
}

///|
test "Unbind：带上下文的取消只在上下文生效的地方起作用" {
  let rig = src_rig(app => {
    app.bind_keys([@ui.KeyBinding::new("x", src_action("A"))], source=Framework)
    app.bind_keys([
      @ui.KeyBinding::new("x", @ui.unbind(src_action("A")), context="Editor"),
    ])
  })
  // 焦点在 Editor：栈 [Outer, Editor]，Editor 的 Unbind 深度 2，和没有上下文的 A 同深，来源强先到
  assert_eq(rig.press("x"), [])
  // 焦点在 Outer 里、不在 Editor：Unbind 不生效，A 照常
  rig.plain.focus(rig.window)
  frame(rig.window, rig.tree())
  assert_eq(rig.press("x"), ["A"])
  // 不看元素树的反查：Editor 上下文里被取消，没有上下文时（只有全局绑定）也还在
  let app = rig.app
  assert_true(
    app.binding_for_action_in_context(src_action("A"), Some("Editor")) is None,
  )
  assert_true(
    app.binding_for_action_in_context(src_action("A"), None) is Some(_),
  )
}

///|
test "Unbind：多键序列按整个序列取消，不影响同前缀的别的序列" {
  let rig = src_rig(app => {
    app.bind_keys([
      @ui.KeyBinding::new("ctrl-k ctrl-a", src_action("A")),
      @ui.KeyBinding::new("ctrl-k ctrl-b", src_action("B")),
      @ui.KeyBinding::new("ctrl-k ctrl-a", @ui.unbind(src_action("A"))),
    ])
  })
  rig.press("ctrl-k") |> ignore
  assert_eq(rig.window.pending_keystrokes().length(), 1)
  // ctrl-k ctrl-a 被取消：不触发，序列走不通，ctrl-a 按原样处理
  assert_eq(rig.press("ctrl-a"), [])
  assert_false(rig.window.has_pending_keystrokes())
  // ctrl-k ctrl-b 照常
  rig.press("ctrl-k") |> ignore
  assert_eq(rig.press("ctrl-b"), ["B"])
  assert_eq(rig.app.bindings_for_action(src_action("A")), [])
}

///|
test "Unbind：序列的所有后续都被取消后，前缀不再挂起" {
  let rig = src_rig(app => {
    app.bind_keys([
      @ui.KeyBinding::new("ctrl-k ctrl-a", src_action("A")),
      @ui.KeyBinding::new("ctrl-k ctrl-a", @ui.unbind(src_action("A"))),
    ])
  })
  assert_false(key(rig.window, "ctrl-k"))
  assert_false(rig.window.has_pending_keystrokes())
}

///|
test "NoAction：来源弱的 NoAction 盖不住来源更强、深度更浅的绑定，同来源的照旧盖住" {
  // 焦点在 Editor（栈 [Outer, Editor]）：Editor 的 NoAction 深度 2，Outer 的 A 深度 1
  let strong = src_rig(app => {
    app.bind_keys(
      [@ui.KeyBinding::new("x", src_action("A"), context="Outer")],
      source=User,
    )
    app.bind_keys(
      [@ui.KeyBinding::new("x", @ui.no_action(), context="Editor")],
      source=Base,
    )
  })
  assert_eq(strong.press("x"), ["A"])
  assert_true(
    strong.app.binding_for_action_in_context(src_action("A"), Some("Outer"))
    is Some(_),
  )
  // 同来源（都是 User）：NoAction 在前，盖住 A
  let same = src_rig(app => {
    app.bind_keys([@ui.KeyBinding::new("x", src_action("A"), context="Outer")])
    app.bind_keys([@ui.KeyBinding::new("x", @ui.no_action(), context="Editor")])
  })
  assert_eq(same.press("x"), [])
  // 来源强的 NoAction 盖住来源弱的绑定
  let weak = src_rig(app => {
    app.bind_keys(
      [@ui.KeyBinding::new("x", src_action("A"), context="Outer")],
      source=Framework,
    )
    app.bind_keys(
      [@ui.KeyBinding::new("x", @ui.no_action(), context="Editor")],
      source=User,
    )
  })
  assert_eq(weak.press("x"), [])
}

///|
test "NoAction：按动作反查按来源和登记顺序判断谁盖住谁" {
  let app = @ui.App::new()
  let a = src_action("A")
  app.bind_keys([@ui.KeyBinding::new("ctrl-1", a)], source=User)
  // 来源弱的 NoAction 即使后登记也盖不住 User 的绑定
  app.bind_keys([@ui.KeyBinding::new("ctrl-1", @ui.no_action())], source=Base)
  assert_eq(src_keys(app.bindings_for_action(a)), [
    @ui.Keystroke::parse("ctrl-1"),
  ])
  // 来源相同、后登记的 NoAction 盖住
  app.bind_keys([@ui.KeyBinding::new("ctrl-1", @ui.no_action())], source=User)
  assert_eq(app.bindings_for_action(a), [])
}
