///|
/// 缓存视图的内容：记下 `render` 次数，内容由 `build` 按当前色号生成。
struct Panel {
  renders : Ref[Int32]
  mut shade : UInt32
  build : (UInt32, @ui.Window) -> @ui.Div
}

///|
impl @ui.Render for Panel with fn render(self, window, _cx) {
  self.renders.val += 1
  (self.build)(self.shade, window).into_any()
}

///|
fn panel(
  app : @ui.App,
  build : (UInt32, @ui.Window) -> @ui.Div,
) -> (@ui.Entity[Panel], Ref[Int32]) {
  let renders = Ref(0)
  (app.new_entity(_ => { renders, shade: 1, build, }), renders)
}

///|
/// 根视图：记下 `render` 次数。
struct Host {
  renders : Ref[Int32]
  build : () -> @ui.Div
}

///|
impl @ui.Render for Host with fn render(self, _window, _cx) {
  self.renders.val += 1
  (self.build)().into_any()
}

///|
fn host(
  app : @ui.App,
  window : @ui.Window,
  build : () -> @ui.Div,
) -> (@ui.Entity[Host], Ref[Int32]) {
  let renders = Ref(0)
  let root = app.new_entity(_ => { renders, build, })
  window.set_root(root)
  (root, renders)
}

///|
fn render(window : @ui.Window) -> Unit {
  window.render_root(400.0, 300.0, 1.0) |> ignore
}

///|
fn box100() -> @ui.Style {
  @ui.div().w(100.0).h(100.0).style()
}

///|
fn swatch(shade : UInt32, _window : @ui.Window) -> @ui.Div {
  @ui.div().size_full().bg(color(shade))
}

///|
test "缓存视图：没有变化时不再 render，图元和点击照常" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = []
  let (cached, renders) = panel(app, (shade, _) => {
    @ui.div()
    .id("panel")
    .size_full()
    .bg(color(shade))
    .on_click((_, _, _) => clicks.push(shade))
  })
  let (root, root_renders) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  root.notify(app)
  render(window)
  assert_eq(root_renders.val, 2)
  assert_eq(renders.val, 1)
  assert_eq(
    bounds_of(window, color(1)),
    @scene.Bounds::new(0.0, 0.0, 100.0, 100.0),
  )
  // 监听者和命中区域是重放的，点击照样送到
  press_at(window, 50.0, 50.0)
  release_at(window, 50.0, 50.0)
  assert_eq(clicks, [1])
}

///|
test "缓存视图：自己 notify、或里面的视图 notify 时重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (inner, inner_renders) = panel(app, (shade, _) => {
    @ui.div().size(10.0).bg(color(shade + 10))
  })
  let (cached, renders) = panel(app, (shade, _) => {
    @ui.div().size_full().bg(color(shade)).child(@ui.view(inner))
  })
  host(app, window, () => @ui.div().child(@ui.cached_view(cached, box100())))
  |> ignore
  render(window)
  cached.update(app, (p, cx) => {
    p.shade = 2
    cx.notify()
  })
  render(window)
  assert_eq(renders.val, 2)
  assert_eq(bounds_of(window, color(2)).width, 100.0)
  inner.update(app, (p, cx) => {
    p.shade = 3
    cx.notify()
  })
  render(window)
  assert_eq(renders.val, 3)
  assert_eq(inner_renders.val, 3)
  assert_eq(bounds_of(window, color(13)).width, 10.0)
}

///|
test "缓存视图：整窗刷新、改窗口尺寸、位置变了时重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (cached, renders) = panel(app, swatch)
  let offset : Ref[Float] = Ref(0.0)
  let (root, _) = host(app, window, () => {
    @ui.div().pt(offset.val).child(@ui.cached_view(cached, box100()))
  })
  render(window)
  window.refresh()
  render(window)
  assert_eq(renders.val, 2)
  window.render_root(500.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 3)
  offset.val = 20.0
  root.notify(app)
  window.render_root(500.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 4)
  assert_eq(bounds_of(window, color(1)).y, 20.0)
}

///|
test "缓存视图：里面请求的定时重绘没到时沿用并重新请求，到时重画" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let (cached, renders) = panel(app, (shade, window) => {
    window.request_frame_at(500.0)
    swatch(shade, window)
  })
  let (root, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  now.val = 100.0
  root.notify(app)
  render(window)
  assert_eq(renders.val, 1)
  assert_eq(window.next_frame_at(), Some(500.0))
  now.val = 600.0
  assert_true(window.advance_time())
  render(window)
  assert_eq(renders.val, 2)
}

///|
test "缓存视图：动画播放时每帧重画，播完后沿用缓存，状态不会丢" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let (cached, renders) = panel(app, (_, _) => {
    @ui.div()
    .size_full()
    .child(
      @ui.div().h(10.0).bg(color(1))
      |> @ui.with_animation(
        @ui.Animation::new(200.0),
        (d, t) => d.w(t * 100.0 + 10.0),
        id="grow",
      ),
    )
  })
  let (root, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  now.val = 100.0
  assert_true(window.advance_time())
  render(window)
  assert_eq(renders.val, 2)
  assert_eq(bounds_of(window, color(1)).width, 60.0)
  now.val = 300.0
  assert_true(window.advance_time())
  render(window)
  assert_eq(renders.val, 3)
  assert_eq(window.next_frame_at(), None)
  now.val = 400.0
  root.notify(app)
  render(window)
  assert_eq(renders.val, 3)
  // 沿用期间动画状态也要保留：重画时停在终点，不会从头播放
  now.val = 500.0
  cached.notify(app)
  render(window)
  assert_eq(renders.val, 4)
  assert_eq(bounds_of(window, color(1)).width, 110.0)
}

///|
test "缓存视图：沿用时 Tab 停靠点、焦点路径和动作照常" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let act = @ui.action("test::cached")
  app.bind_keys([@ui.KeyBinding::new("x", act, context="Panel")])
  let log = []
  let a = app.focus_handle().tab_stop(true)
  let b = app.focus_handle().tab_stop(true)
  let (cached, renders) = panel(app, (_, _) => {
    @ui.div()
    .size_full()
    .flex_row()
    .key_context("Panel")
    .on_action(act, (_, _) => log.push("act"))
    .child(@ui.div().size(40.0).track_focus(a))
    .child(@ui.div().size(40.0).track_focus(b))
  })
  let (root, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  root.notify(app)
  render(window)
  assert_eq(renders.val, 1)
  assert_true(key(window, "tab"))
  assert_true(a.is_focused(window))
  key(window, "tab") |> ignore
  assert_true(b.is_focused(window))
  assert_true(key(window, "x"))
  assert_eq(log, ["act"])
}

///|
test "缓存视图：外层的不透明度变了时重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (cached, renders) = panel(app, swatch)
  let alpha : Ref[Float] = Ref(1.0)
  let (root, _) = host(app, window, () => {
    @ui.div().opacity(alpha.val).child(@ui.cached_view(cached, box100()))
  })
  render(window)
  alpha.val = 0.5
  root.notify(app)
  render(window)
  assert_eq(renders.val, 2)
  assert_eq(quad_of(window, color(1).opacity(0.5)).bounds.width, 100.0)
}

///|
test "透明组内的缓存视图能隐藏再恢复，完全透明仍接收点击" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = []
  let (cached, _) = panel(app, (shade, _) => {
    @ui.div()
    .id("switch")
    .size_full()
    .group_opacity(0.5)
    .bg(color(shade))
    .on_click((_, _, _) => clicks.push(shade))
  })
  let alpha : Ref[Float] = Ref(1.0)
  let (root, _) = host(app, window, () => {
    @ui.div().group_opacity(alpha.val).child(@ui.cached_view(cached, box100()))
  })
  render(window)
  for value in [0.5F, 0.0F, 0.5F, 1.0F] {
    alpha.val = value
    root.notify(app)
    render(window)
    let scene = window.scene()
    if value == 0.0 {
      assert_true(scene.batches().is_empty())
      press_at(window, 50.0, 50.0)
      release_at(window, 50.0, 50.0)
      assert_eq(clicks, [1])
    } else {
      assert_eq(quad_of(window, color(1)).bounds.width, 100.0)
      let batches = scene.batches()
      let depth = if value == 1.0 { 1 } else { 2 }
      assert_eq(batches[0].kind, BeginLayer)
      assert_eq(batches[0].len, depth)
      assert_eq(batches[2].kind, EndLayer(0.5))
      assert_eq(batches[2].len, depth)
    }
  }
}

///|
test "缓存视图：上层盖住了重放的悬停区域时，所在的视图下一帧重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (cached, renders) = panel(app, (shade, _) => {
    @ui.div().size_full().bg(color(shade)).hover(s => s.bg(color(9)))
  })
  let overlay = Ref(false)
  let (root, _) = host(app, window, () => {
    let root = @ui.div().size_full().child(@ui.cached_view(cached, box100()))
    if overlay.val {
      root.child(@ui.div().absolute().top(0.0).left(0.0).size(100.0).occlude())
    } else {
      root
    }
  })
  render(window)
  move_to(window, 50.0, 50.0)
  render(window)
  assert_eq(quad_of(window, color(9)).bounds.width, 100.0)
  overlay.val = true
  root.notify(app)
  render(window)
  assert_true(window.is_dirty())
  let before = renders.val
  render(window)
  assert_eq(renders.val, before + 1)
  assert_eq(quad_of(window, color(1)).bounds.width, 100.0)
}

///|
test "缓存视图嵌套：外层重画时里面的照样沿用，外层沿用时带上里面的输出" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (inner, inner_renders) = panel(app, (shade, _) => {
    @ui.div().size_full().bg(color(shade + 20))
  })
  let (outer, outer_renders) = panel(app, (shade, _) => {
    @ui.div()
    .size_full()
    .bg(color(shade))
    .child(@ui.cached_view(inner, @ui.div().w(30.0).h(30.0).style()))
  })
  let (root, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(outer, box100()))
  })
  render(window)
  outer.notify(app)
  render(window)
  assert_eq((outer_renders.val, inner_renders.val), (2, 1))
  root.notify(app)
  render(window)
  assert_eq((outer_renders.val, inner_renders.val), (2, 1))
  assert_eq(bounds_of(window, color(21)).width, 30.0)
  // 外层沿用过一帧，里面的录制也留下来了：外层再重画时里面照样沿用
  outer.notify(app)
  render(window)
  assert_eq((outer_renders.val, inner_renders.val), (3, 1))
  inner.notify(app)
  render(window)
  assert_eq((outer_renders.val, inner_renders.val), (4, 2))
}

///|
test "缓存视图：悬停、按下、滚动只让所在的视图重画，旁边的缓存视图沿用" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let scroll = @ui.ScrollHandle::new()
  let (a, a_renders) = panel(app, (shade, _) => {
    @ui.div()
    .id("a")
    .size_full()
    .bg(color(shade))
    .hover(s => s.bg(color(9)))
    .active(s => s.bg(color(8)))
    .on_click((_, _, _) => ())
  })
  let (b, b_renders) = panel(app, (_, _) => {
    @ui.div()
    .size_full()
    .flex_col()
    .overflow_y_scroll(scroll)
    .child(@ui.div().h(300.0).flex_none().bg(color(5)))
  })
  host(app, window, () => {
    @ui.div()
    .flex_row()
    .child(@ui.cached_view(a, box100()))
    .child(@ui.cached_view(b, box100()))
  })
  |> ignore
  render(window)
  // 悬停：只有 a 重画；在 a 里移动、悬停没变时不重绘
  move_to(window, 50.0, 50.0)
  render(window)
  assert_eq((a_renders.val, b_renders.val), (2, 1))
  assert_eq(quad_of(window, color(9)).bounds.width, 100.0)
  move_to(window, 60.0, 50.0)
  assert_false(window.is_dirty())
  // 按下、松开：只有 a 重画
  press_at(window, 60.0, 50.0)
  render(window)
  assert_eq((a_renders.val, b_renders.val), (3, 1))
  assert_eq(quad_of(window, color(8)).bounds.width, 100.0)
  release_at(window, 60.0, 50.0)
  render(window)
  assert_eq((a_renders.val, b_renders.val), (4, 1))
  // 移到 b 上：离开 a、进入 b，两个都重画
  move_to(window, 150.0, 50.0)
  render(window)
  assert_eq((a_renders.val, b_renders.val), (5, 2))
  // 在 b 里滚动：只有 b 重画
  wheel_at(window, 150.0, 50.0, -40.0)
  render(window)
  assert_eq((a_renders.val, b_renders.val), (5, 3))
  assert_eq(bounds_of(window, color(5)).y, -40.0)
}
