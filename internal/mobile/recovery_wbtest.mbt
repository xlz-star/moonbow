///|
/// 用离屏渲染器代替窗口的宿主，`broken` 为真时创建失败。
priv struct Rig {
  mut now : Double
  mut broken : Bool
  errors : Array[String]
  app : @ui.App
  window : @ui.Window
  input : @ui.Entity[@ui.TextInput]
}

///|
fn rig() -> (Rig, Host) {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx))
  let rig : Rig = { now: 0.0, broken: false, errors: [], app, window, input, }
  app.set_clock(() => rig.now)
  window.set_root(input)
  window.set_active(true)
  input.read(app).focus_handle().focus(window)
  let host = Host::new(
    window,
    (_, _) => (),
    @scene.rgb(0xFFFFFFU),
    message => rig.errors.push(message),
    (_, width, height) => {
      if rig.broken {
        fail("没有可用的图形设备")
      }
      @native_gpu.Renderer::offscreen(width, height)
    },
  )
  (rig, host)
}

///|
fn Host::draw_for_test(self : Host) -> Unit raise {
  assert_true(self.draw(0UL, 200U, 60U, 1.0, false))
}

///|
/// 按宿主的节奏画 `times` 次：等到该重试的时候再画。
fn Rig::retry(self : Rig, host : Host, times : Int32) -> Unit raise {
  for _ in 0..<times {
    self.now += host.next_delay().max(0.0)
    host.draw_for_test()
  }
}

///|
test "渲染出错一次：同一帧里重建，字形重新上传，画面和从头画的一样" {
  guard @host.MACOS else { return }
  let (rig, host) = rig()
  rig.window.dispatch_ime_commit("恢复 ok")
  host.draw_for_test()
  rig.window.dispatch_ime_commit("恢复 ok")
  host.draw_for_test()
  let lost : Unit? = host.renderer.attempt(_ => fail("EGL_CONTEXT_LOST"))
  assert_eq(lost, None)
  assert_eq(host.next_delay(), 0.0)
  host.draw_for_test()
  let pixels = host.renderer
    .attempt(renderer => renderer.read_pixels())
    .unwrap()
  let fresh = @native_gpu.Renderer::offscreen(200U, 60U)
  defer fresh.release()
  fresh.draw(rig.window.scene(), rig.window.atlas(), @scene.rgb(0xFFFFFFU))
  assert_eq(pixels, fresh.read_pixels())
  // 真的画出了字，不是一片底色
  assert_true(pixels.iter().any(byte => byte != b'\xFF'))
  assert_eq(rig.errors, [])
  host.renderer.release()
}

///|
test "连续失败时照常处理输入，按间隔重试，只报一次错，恢复后焦点和文字都在" {
  guard @host.MACOS else { return }
  let (rig, host) = rig()
  let updates = Ref(0)
  let subscription = rig.window.observe_accessibility(_ => updates.val += 1)
  host.draw_for_test()
  rig.window.dispatch_ime_commit("a")
  host.draw_for_test()
  rig.broken = true
  let _ : Unit? = host.renderer.attempt(_ => fail("设备丢失"))
  host.draw_for_test()
  assert_eq(rig.errors.length(), 1)
  assert_true(rig.errors[0].contains("没有可用的图形设备"))
  // 光标在闪、窗口是脏的，都不会让宿主提前醒来
  rig.window.refresh()
  assert_eq(host.next_delay(), 250.0)
  // 应用的定时器照常
  let fired = Ref(false)
  rig.app.after(100.0, _ => fired.val = true) |> ignore
  assert_eq(host.next_delay(), 100.0)
  rig.now = 100.0
  rig.app.poll_background() |> ignore
  assert_true(fired.val)
  // 等待期间打字：文字、焦点、输入处理器和读屏树都跟上，但不去重建
  let seen = updates.val
  rig.window.dispatch_ime_commit("b")
  host.draw_for_test()
  assert_eq(rig.input.read(rig.app).text(), "ab")
  assert_true(rig.window.accepts_text_input())
  assert_true(updates.val > seen)
  assert_eq(host.next_delay(), 150.0)
  for wait in [1000.0, 4000.0, 4000.0] {
    rig.now += host.next_delay()
    host.draw_for_test()
    assert_eq(host.next_delay(), wait)
  }
  assert_eq(rig.errors.length(), 1)
  rig.broken = false
  rig.now += host.next_delay()
  host.draw_for_test()
  assert_true(host.renderer.is_ready())
  assert_eq(host.renderer.retry_in(), None)
  assert_eq(rig.input.read(rig.app).text(), "ab")
  assert_true(rig.input.read(rig.app).focus_handle().is_focused(rig.window))
  assert_eq(host.presented_frame, rig.window.frame_count())
  subscription.unsubscribe()
  host.renderer.release()
}

///|
test "从来没有画出过画面时通知宿主一次，恢复后通知关闭；画出过之后再连续失败不通知" {
  guard @host.MACOS else { return }
  let (rig, host) = rig()
  let notices = []
  sinks.render_unavailable = Some(visible => notices.push(visible))
  rig.broken = true
  // 第一次失败后还要立即重建一次，这时不算画不出来
  rig.retry(host, 1)
  assert_eq(notices, [])
  rig.retry(host, 1)
  assert_eq(notices, [true])
  assert_eq(rig.errors.length(), 1)
  rig.retry(host, 4)
  assert_eq(notices, [true])
  rig.broken = false
  rig.retry(host, 1)
  assert_true(host.renderer.is_ready())
  assert_eq(notices, [true, false])
  // 画出过之后：照常报错和重试，但不再打扰用户
  rig.broken = true
  let _ : Unit? = host.renderer.attempt(_ => fail("设备丢失"))
  rig.retry(host, 5)
  assert_eq(rig.errors.length(), 2)
  rig.broken = false
  rig.retry(host, 1)
  assert_true(host.renderer.is_ready())
  assert_eq(notices, [true, false])
  sinks.render_unavailable = None
  host.renderer.release()
}

///|
test "一开始就能画出来时，不通知宿主" {
  guard @host.MACOS else { return }
  let (rig, host) = rig()
  let notices = []
  sinks.render_unavailable = Some(visible => notices.push(visible))
  rig.retry(host, 1)
  // 只失败一次、立即重建就好了，也不通知
  let _ : Unit? = host.renderer.attempt(_ => fail("设备丢失"))
  rig.retry(host, 1)
  assert_true(host.renderer.is_ready())
  assert_eq(notices, [])
  sinks.render_unavailable = None
  host.renderer.release()
}

///|
test "提示随窗口一起关闭；换了窗口仍画不出来时再通知一次" {
  guard @host.MACOS else { return }
  let (rig, host) = rig()
  let notices = []
  sinks.render_unavailable = Some(visible => notices.push(visible))
  running.val = Some(host)
  rig.broken = true
  rig.retry(host, 2)
  assert_eq(notices, [true])
  event(2, 0.0, 0.0, 0.0, 0.0) |> ignore
  assert_eq(notices, [true])
  rig.retry(host, 2)
  assert_eq(notices, [true, true])
  rig.broken = false
  rig.retry(host, 1)
  assert_eq(notices, [true, true, false])
  running.val = None
  sinks.render_unavailable = None
  host.renderer.release()
}

///|
test "系统文字大小交给应用；应用自己设过之后不再跟随" {
  let (rig, host) = rig()
  running.val = Some(host)
  set_system_text_scale(1.3)
  assert_eq(rig.app.text_scale(), 1.3)
  rig.app.set_text_scale(1.0)
  set_system_text_scale(2.0)
  assert_eq(rig.app.text_scale(), 1.0)
  running.val = None
}
