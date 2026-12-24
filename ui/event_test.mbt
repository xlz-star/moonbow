///|
fn frame(window : @ui.Window, root : @ui.Div) -> Unit {
  window.draw(root.into_any(), 400.0, 300.0, 1.0)
}

///|
fn pt(x : Float, y : Float) -> @ui.Point {
  { x, y, }
}

///|
fn press_at(window : @ui.Window, x : Float, y : Float) -> Unit {
  window.dispatch_mouse_event(
    Down({ button: Left, position: pt(x, y), modifiers: @ui.Modifiers::none(), }),
  )
}

///|
fn release_at(window : @ui.Window, x : Float, y : Float) -> Unit {
  window.dispatch_mouse_event(
    Up({ button: Left, position: pt(x, y), modifiers: @ui.Modifiers::none(), }),
  )
}

///|
fn move_to(window : @ui.Window, x : Float, y : Float) -> Unit {
  window.dispatch_mouse_event(
    Move({ position: pt(x, y), modifiers: @ui.Modifiers::none(), }),
  )
}

///|
fn wheel_at(window : @ui.Window, x : Float, y : Float, delta_y : Float) -> Unit {
  window.dispatch_mouse_event(
    ScrollWheel({
      position: pt(x, y),
      delta_x: 0.0,
      delta_y,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: Moved,
    }),
  )
}

///|
fn key(window : @ui.Window, keys : String) -> Bool {
  window.dispatch_key_down({
    keystroke: @ui.Keystroke::parse(keys),
    is_held: false,
  })
}

///|
/// 100x100 的按钮放在 (0, 0)。
fn button(id : String, log : Array[String]) -> @ui.Div {
  @ui.div().id(id).size(100.0).on_click((_, _, _) => log.push("click " + id))
}

///|
test "点击：同一元素上按下再松开才算一次；按下后移出再松开不算" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(window, @ui.div().child(button("a", log)))
  press_at(window, 10.0, 10.0)
  release_at(window, 20.0, 20.0)
  assert_eq(log, ["click a"])
  press_at(window, 10.0, 10.0)
  release_at(window, 200.0, 200.0)
  press_at(window, 200.0, 200.0)
  release_at(window, 10.0, 10.0)
  assert_eq(log, ["click a"])
}

///|
test "点击跨帧：按下后窗口重绘，松开时按元素编号仍能对上" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(window, @ui.div().child(button("a", log)))
  press_at(window, 10.0, 10.0)
  // 重绘出一棵新树：命中区域编号会变，元素编号不变
  frame(window, @ui.div().child(@ui.div().h(0.0)).child(button("a", log)))
  release_at(window, 10.0, 10.0)
  assert_eq(log, ["click a"])
}

///|
test "冒泡：先内层后外层；内层停止传递后外层收不到" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  let tree = (stop : Bool) => {
    @ui.div()
    .size(200.0)
    .on_mouse_down(Left, (_, _, _) => log.push("outer"))
    .child(
      @ui.div()
      .size(50.0)
      .on_mouse_down(Left, (_, window, _) => {
        log.push("inner")
        if stop {
          window.stop_propagation()
        }
      }),
    )
  }
  frame(window, tree(false))
  press_at(window, 10.0, 10.0)
  assert_eq(log, ["inner", "outer"])
  log.clear()
  // 只在外层上
  press_at(window, 100.0, 100.0)
  assert_eq(log, ["outer"])
  log.clear()
  frame(window, tree(true))
  press_at(window, 10.0, 10.0)
  assert_eq(log, ["inner"])
}

///|
test "occlude：上层元素挡住下层，下层不算悬停也收不到事件" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(
    window,
    @ui.div()
    .size(200.0)
    .child(
      @ui.div().size(100.0).on_mouse_down(Left, (_, _, _) => log.push("below")),
    )
    .child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .size(100.0)
      .occlude()
      .on_mouse_down(Left, (_, _, _) => log.push("above")),
    ),
  )
  press_at(window, 10.0, 10.0)
  assert_eq(log, ["above"])
}

///|
test "裁剪：父元素 overflow_hidden 时，子元素在裁剪区域外的部分收不到点击" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(
    window,
    @ui.div()
    .w(100.0)
    .h(50.0)
    .overflow_hidden()
    .child(
      @ui.div()
      .id("tall")
      .w(100.0)
      .h(200.0)
      .flex_none()
      .on_click((_, _, _) => log.push("click")),
    ),
  )
  press_at(window, 10.0, 100.0)
  release_at(window, 10.0, 100.0)
  assert_eq(log, [])
  press_at(window, 10.0, 10.0)
  release_at(window, 10.0, 10.0)
  assert_eq(log, ["click"])
}

///|
test "悬停：鼠标进入元素后重绘出悬停样式；在同一元素内移动不触发重绘" {
  let window = @ui.Window::new(@ui.App::new())
  let base = @scene.rgb(0x111111U)
  let hover = @scene.rgb(0x222222U)
  let tree = () => {
    @ui.div().child(@ui.div().size(100.0).bg(base).hover(s => s.bg(hover)))
  }
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, Solid(base))
  assert_false(window.is_dirty())
  move_to(window, 10.0, 10.0)
  assert_true(window.is_dirty())
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, Solid(hover))
  move_to(window, 20.0, 20.0)
  assert_false(window.is_dirty())
  window.mouse_exited()
  assert_true(window.is_dirty())
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, Solid(base))
}

///|
test "滚轮：最内层还能滚动的容器消费事件，滚到底后交给外层" {
  let window = @ui.Window::new(@ui.App::new())
  let outer = @ui.ScrollHandle::new()
  let inner = @ui.ScrollHandle::new()
  let list = (handle : @ui.ScrollHandle, items : Int32, child : @ui.Div?) => {
    let d = @ui.div().h(100.0).flex_col().overflow_y_scroll(handle)
    if child is Some(c) {
      d.child(c) |> ignore
    }
    for _ in 0..<items {
      d.child(@ui.div().h(50.0).flex_none()) |> ignore
    }
    d
  }
  let tree = () => {
    @ui.div()
    .w(100.0)
    .child(list(outer, 4, Some(list(inner, 3, None).flex_none())))
  }
  frame(window, tree())
  assert_eq(inner.max_offset(), 50.0)
  assert_eq(outer.max_offset(), 200.0)
  // 向下滚 30：内层先滚
  wheel_at(window, 10.0, 10.0, -30.0)
  assert_eq(inner.offset(), 30.0)
  assert_eq(outer.offset(), 0.0)
  // 内层只剩 20 可滚，滚到底；再滚就交给外层
  wheel_at(window, 10.0, 10.0, -30.0)
  assert_eq(inner.offset(), 50.0)
  wheel_at(window, 10.0, 10.0, -30.0)
  assert_eq(outer.offset(), 30.0)
  assert_true(window.is_dirty())
}

///|
test "焦点：按下时最内层可获得焦点的元素获得焦点；Tab / Shift-Tab 按绘制顺序循环" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let outer = app.focus_handle()
  let a = app.focus_handle().tab_stop(true)
  let b = app.focus_handle().tab_stop(true)
  let c = app.focus_handle()
  let tree = () => {
    @ui.div()
    .size(300.0)
    .track_focus(outer)
    .flex_row()
    .child(@ui.div().size(50.0).track_focus(a))
    .child(@ui.div().size(50.0).track_focus(b))
    // 不是 Tab 停靠点
    .child(@ui.div().size(50.0).track_focus(c))
  }
  frame(window, tree())
  press_at(window, 60.0, 10.0)
  assert_true(b.is_focused(window))
  press_at(window, 200.0, 200.0)
  assert_true(outer.is_focused(window))
  frame(window, tree())
  assert_true(key(window, "tab"))
  assert_true(a.is_focused(window))
  key(window, "tab") |> ignore
  assert_true(b.is_focused(window))
  key(window, "tab") |> ignore
  assert_true(a.is_focused(window))
  key(window, "shift-tab") |> ignore
  assert_true(b.is_focused(window))
}

///|
test "按键绑定：上下文越靠近焦点越优先；上下文不在焦点路径上的绑定不生效" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let outer_action = @ui.action("test::outer")
  let inner_action = @ui.action("test::inner")
  let other_action = @ui.action("test::other")
  app.bind_keys([
    @ui.KeyBinding::new("x", outer_action, context="Outer"),
    @ui.KeyBinding::new("x", inner_action, context="Inner"),
    @ui.KeyBinding::new("y", outer_action, context="Outer"),
    @ui.KeyBinding::new("z", other_action, context="Elsewhere"),
  ])
  let log = []
  let focus = app.focus_handle()
  frame(
    window,
    @ui.div()
    .key_context("Outer")
    .on_action(outer_action, (_, _) => log.push("outer"))
    .on_action(other_action, (_, _) => log.push("other"))
    .child(
      @ui.div()
      .key_context("Inner")
      .track_focus(focus)
      .on_action(inner_action, (_, _) => log.push("inner")),
    ),
  )
  focus.focus(window)
  assert_true(key(window, "x"))
  // `y` 只绑在 Outer：从焦点向外冒泡到外层处理
  assert_true(key(window, "y"))
  assert_false(key(window, "z"))
  assert_eq(log, ["inner", "outer"])
}

///|
test "capture_action：从外向内先于 on_action 调用，停止传递后焦点元素收不到" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let paste = @ui.action("test::paste")
  app.bind_keys([@ui.KeyBinding::new("cmd-v", paste)])
  let log = []
  let mut intercept = false
  let focus = app.focus_handle()
  frame(
    window,
    @ui.div()
    .capture_action(paste, (window, _) => {
      log.push("outer capture")
      if intercept {
        window.stop_propagation()
      }
    })
    .on_action(paste, (_, _) => log.push("outer"))
    .child(
      @ui.div()
      .capture_action(paste, (_, _) => log.push("inner capture"))
      .track_focus(focus)
      .on_action(paste, (_, _) => log.push("inner")),
    ),
  )
  focus.focus(window)
  assert_true(key(window, "cmd-v"))
  assert_eq(log, ["outer capture", "inner capture", "inner"])
  log.clear()
  intercept = true
  assert_true(key(window, "cmd-v"))
  assert_eq(log, ["outer capture"])
}

///|
test "on_key_down：从焦点元素向外冒泡，停止传递后外层收不到" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let log = []
  let focus = app.focus_handle()
  frame(
    window,
    @ui.div()
    .on_key_down((e, _, _) => log.push("outer " + e.keystroke.key))
    .child(
      @ui.div()
      .track_focus(focus)
      .on_key_down((e, window, _) => {
        log.push("inner " + e.keystroke.key)
        if e.keystroke.key == "escape" {
          window.stop_propagation()
        }
      }),
    ),
  )
  focus.focus(window)
  assert_false(key(window, "a"))
  assert_true(key(window, "escape"))
  assert_eq(log, ["inner a", "outer a", "inner escape"])
}

///|
test "Escape 先交给绑定和焦点监听，只有未消费的单次按键走顶层返回" {
  let app = @ui.App::new()
  let w = @ui.Window::new(app)
  let focus = app.focus_handle()
  let cancel = @ui.action("search::cancel")
  app.bind_keys([@ui.KeyBinding::new("escape", cancel)])
  let log = []
  let mode = Ref(0)
  frame(
    w,
    @ui.div()
    .track_focus(focus)
    .on_action(cancel, (w, _) => {
      if mode.val == 0 {
        log.push("action")
      } else {
        w.propagate()
      }
    })
    .on_key_down((_, w, _) => {
      if mode.val == 1 {
        log.push("key")
        w.stop_propagation()
      }
      if mode.val == 2 {
        w.prevent_default()
      }
    }),
  )
  assert_false(key(w, "escape"))
  w.on_back("route", (_, _, _) => {
    log.push("route")
    true
  })
  w.on_back("panel", (e, _, _) => {
    if e is Invoked {
      log.push("panel")
      true
    } else {
      false
    }
  })
  focus.focus(w)
  assert_true(key(w, "escape"))
  mode.val = 1
  assert_true(key(w, "escape"))
  mode.val = 2
  assert_false(key(w, "escape"))
  w.blur()
  assert_false(key(w, "shift-escape"))
  assert_false(
    w.dispatch_key_down({
      keystroke: @ui.Keystroke::parse("escape"),
      is_held: true,
    }),
  )
  assert_true(key(w, "escape"))
  assert_eq(log, ["action", "key", "panel"])
}

///|
struct Label {
  mut text : String
}

///|
impl @ui.Render for Label with fn render(self, _window, _cx) {
  @ui.div().child(self.text).into_any()
}

///|
test "只有渲染过的视图通知后窗口才变脏；不脏且尺寸不变时跳过重绘" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let label = app.new_entity(_ => { text: "a", })
  let unrelated = app.new_entity(_ => { text: "b", })
  let invalidations = []
  window.on_invalidate(() => invalidations.push(1))
  window.set_root(label)
  assert_true(window.render_root(400.0, 300.0, 1.0))
  assert_false(window.is_dirty())
  assert_false(window.render_root(400.0, 300.0, 1.0))
  unrelated.notify(app)
  assert_false(window.is_dirty())
  label.update(app, (state, cx) => {
    state.text = "c"
    cx.notify()
  })
  assert_true(window.is_dirty())
  // 尺寸变了也要重绘
  assert_true(window.render_root(400.0, 300.0, 1.0))
  assert_true(window.render_root(500.0, 300.0, 1.0))
  assert_eq(invalidations.length(), 1)
}

///|
test "按键匹配：Shift 打出的符号按字符匹配，字母必须连 Shift 一起精确匹配" {
  // 平台层转来的按键带 key_char：Cmd-Z 是 key "z"、key_char "z"
  let event = (key : String, ch : String, shift : Bool) => @ui.Keystroke::{
    modifiers: { ..@ui.Modifiers::none(), platform: true, shift, },
    key,
    key_char: Some(ch),
    code: None,
  }
  let cmd_z = event("z", "z", false)
  assert_true(@ui.Keystroke::parse("cmd-z").matches(cmd_z))
  assert_true(!@ui.Keystroke::parse("cmd-shift-z").matches(cmd_z))
  let cmd_shift_z = event("z", "Z", true)
  assert_true(@ui.Keystroke::parse("cmd-shift-z").matches(cmd_shift_z))
  assert_true(!@ui.Keystroke::parse("cmd-z").matches(cmd_shift_z))
  // `=` 键加 Shift 打出 `+`：绑定写 `+` 即可
  let plus = @ui.Keystroke::{
    modifiers: { ..@ui.Modifiers::none(), shift: true, },
    key: "=",
    key_char: Some("+"),
    code: None,
  }
  assert_true(@ui.Keystroke::parse("+").matches(plus))
}

///|
test "按住时目标被替换或失焦只取消一次，覆盖层挡住下层触摸" {
  let w = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.TouchEvent] = []
  let button = () => {
    @ui.div().size_full().id("old").on_touch((e, _, _) => events.push(e))
  }
  let p = pt(20, 20)
  frame(
    w,
    @ui.div()
    .size_full()
    .child(button())
    .child(@ui.div().absolute().top(0).left(0).size_full().occlude()),
  )
  assert_false(w.dispatch_touch(Down(p)))
  frame(w, button())
  assert_true(w.dispatch_touch(Down(p)))
  frame(w, @ui.div().size_full())
  assert_false(w.dispatch_touch(Up(p)))
  frame(w, button())
  assert_true(w.dispatch_touch(Down(p)))
  w.set_active(false)
  w.set_active(true)
  assert_false(w.dispatch_touch(Up(p)))
  assert_eq(events, [Down(p), Cancel, Down(p), Cancel])
}
