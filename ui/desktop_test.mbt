///|
test "退出被拒绝时保留其他窗口，关闭只释放本窗口一次" {
  let app = @ui.App::new()
  let first = @ui.Window::new(app)
  let second = @ui.Window::new(app)
  let calls = Ref(0)
  first.on_closed(() => calls.val += 1)
  second.on_close_requested(() => !app.is_quit_request())
  assert_false(app.request_quit())
  assert_false(first.is_closing())
  assert_true(second.take_activation_request())
  assert_true(first.request_close())
  first.dispose()
  first.dispose()
  assert_eq(calls.val, 1)
  assert_true(app.active_window() is Some(w) && physical_equal(w, second))
  assert_true(second.request_close())
  second.dispose()
  assert_true(app.active_window() is None)
}

///|
struct Backdrop {
  color : Ref[@scene.Rgba]
}

///|
impl @ui.Render for Backdrop with fn render(self, window, _cx) {
  window.set_background(self.color.val)
  @ui.div().size_full().into_any()
}

///|
test "窗口底色：没设过是空的；在 render 里设，当帧就能读到，颜色不变时不会一直重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  assert_eq(window.background(), None)
  let color = Ref(@scene.rgb(0xFFFFFFU))
  window.set_root(app.new_entity(_ => Backdrop::{ color, }))
  let draw = () => window.render_root(400.0, 300.0, 1.0) |> ignore
  draw()
  assert_eq(window.background(), Some(@scene.rgb(0xFFFFFFU)))
  color.val = @scene.rgb(0x0A0A0AU)
  window.refresh()
  draw()
  assert_eq(window.background(), Some(@scene.rgb(0x0A0A0AU)))
  draw()
  assert_false(window.is_dirty())
  // 事件里改：要重画一帧才看得到
  window.set_background(@scene.rgb(0xF1F5F9U))
  assert_true(window.is_dirty())
}

///|
test "降低透明度：跟随系统并重绘；应用自己设过以后系统再变也不跟" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  window.set_root(
    app.new_entity(_ => Backdrop::{ color: Ref(@scene.rgb(0xFFFFFFU)), }),
  )
  let draw = () => window.render_root(400.0, 300.0, 1.0) |> ignore
  draw()
  // 第一帧在 render 里设了底色，会再请求一帧
  draw()
  assert_false(app.reduce_transparency())
  assert_false(window.is_dirty())
  app.set_system_reduce_transparency(true)
  assert_true(app.reduce_transparency())
  assert_true(window.is_dirty())
  draw()
  app.set_system_reduce_transparency(true)
  assert_false(window.is_dirty())
  app.set_reduce_transparency(false)
  app.set_system_reduce_transparency(true)
  assert_false(app.reduce_transparency())
}
