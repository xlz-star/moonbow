///|
struct Model {
  mut value : Int32
  changed : @ui.EventEmitter[Int32]
}

///|
fn model(app : @ui.App) -> @ui.Entity[Model] {
  app.new_entity(_ => { value: 0, changed: @ui.EventEmitter::new(), })
}

///|
test "观察者在最外层更新结束后才被调用，看到的是更新完成后的状态" {
  let app = @ui.App::new()
  let m = model(app)
  let seen = []
  app.observe(m, (m, app) => seen.push(m.read(app).value)) |> ignore
  m.update(app, (state, cx) => {
    state.value = 1
    cx.notify()
    // 通知已排队，但还没投递
    assert_eq(seen, []) catch {
      _ => abort("观察者被提前调用")
    }
    state.value = 2
    cx.notify()
  })
  // 同一实体在一次更新里的多次通知合并成一次
  assert_eq(seen, [2])
}

///|
test "嵌套在其他实体更新里的通知，等最外层更新结束才投递" {
  let app = @ui.App::new()
  let a = model(app)
  let b = model(app)
  let log = []
  app.observe(b, (_, _) => log.push("observer")) |> ignore
  a.update(app, (_, _) => {
    b.update(app, (state, cx) => {
      state.value = 5
      cx.notify()
    })
    log.push("a 更新结束前")
  })
  assert_eq(log, ["a 更新结束前", "observer"])
}

///|
struct Watcher {
  seen : Array[Int32]
}

///|
test "构造期间收到子实体的通知时，父实体已可更新" {
  let app = @ui.App::new()
  let parent = app.new_entity(cx => {
    let child = cx.new_entity(_ => {
      value: 0,
      changed: @ui.EventEmitter::new(),
    })
    cx.observe(child, (state : Watcher, source, cx) => {
      state.seen.push(source.read(cx.app()).value)
    })
    |> ignore
    child.update(cx.app(), (state, child_cx) => {
      state.value = 42
      child_cx.notify()
    })
    Watcher::{ seen: [], }
  })
  assert_eq(parent.read(app).seen, [42])
}

///|
test "Context::observe：被观察实体变化后在观察者自己的更新里回调；观察者释放后不再回调" {
  let app = @ui.App::new()
  let m = model(app)
  let watcher = app.new_entity(cx => {
    cx.observe(m, (this : Watcher, m, cx) => {
      this.seen.push(m.read(cx.app()).value)
    })
    |> ignore
    { seen: [], }
  })
  m.update(app, (state, cx) => {
    state.value = 3
    cx.notify()
  })
  assert_eq(watcher.read(app).seen, [3])
  let weak = watcher.downgrade()
  app.release(watcher)
  assert_true(weak.upgrade() is None)
  m.update(app, (state, cx) => {
    state.value = 4
    cx.notify()
  })
}

///|
test "Context::on_release：释放后收到最后的状态，只调用一次；撤销的不调用" {
  let app = @ui.App::new()
  let seen : Array[Int32] = []
  let entity = app.new_entity(cx => {
    cx.on_release((state : Ref[Int32], _) => seen.push(state.val)) |> ignore
    cx.on_release((_, _) => seen.push(-1)).unsubscribe()
    Ref(1)
  })
  entity.update(app, (state, _) => state.val = 7)
  assert_eq(seen, [])
  app.release(entity)
  app.release(entity)
  assert_eq(seen, [7])
}

///|
test "Context::observe_release：在自己的更新里释放别的实体，更新结束后回调；观察者释放后不再回调" {
  let app = @ui.App::new()
  let child : @ui.Entity[Ref[Int32]] = app.new_entity(_ => Ref(3))
  let other : @ui.Entity[Ref[Int32]] = app.new_entity(_ => Ref(4))
  let parent = app.new_entity(cx => {
    for entity in [child, other] {
      cx.observe_release(entity, (this : Watcher, last, _) => {
        this.seen.push(last.val)
      })
      |> ignore
    }
    { seen: [], }
  })
  let state = parent.read(app)
  let during = parent.update(app, (this, cx) => {
    cx.app().release(child)
    this.seen.length()
  })
  assert_eq(during, 0)
  assert_eq(state.seen, [3])
  app.release(parent)
  app.release(other)
  assert_eq(state.seen, [3])
}

///|
test "事件：订阅者在更新结束后收到事件，取消订阅后收不到" {
  let app = @ui.App::new()
  let m = model(app)
  let received = []
  let subscription = m.read(app).changed.subscribe((event, _) => {
    received.push(event)
  })
  m.update(app, (state, cx) => {
    cx.emit(state.changed, 10)
    assert_eq(received, []) catch {
      _ => abort("事件被提前投递")
    }
  })
  assert_eq(received, [10])
  subscription.unsubscribe()
  m.update(app, (state, cx) => cx.emit(state.changed, 11))
  assert_eq(received, [10])
}

///|
test "事件订阅者在回调里更新其他实体并通知，后续效果在同一轮里处理完" {
  let app = @ui.App::new()
  let source = model(app)
  let target = model(app)
  let notified = []
  app.observe(target, (t, app) => notified.push(t.read(app).value)) |> ignore
  source.read(app).changed.subscribe((event, app) => {
    target.update(app, (state, cx) => {
      state.value = event * 2
      cx.notify()
    })
  })
  |> ignore
  source.update(app, (state, cx) => cx.emit(state.changed, 21))
  assert_eq(notified, [42])
}

///|
test "按键描述解析：修饰键、符号键和 `-` 本身" {
  let k = @ui.Keystroke::parse("cmd-shift-a")
  assert_eq(k.key, "a")
  assert_true(k.modifiers.platform && k.modifiers.shift && !k.modifiers.control)
  assert_eq(@ui.Keystroke::parse("ctrl--").key, "-")
  assert_eq(@ui.Keystroke::parse("-").key, "-")
  assert_eq(@ui.Keystroke::parse("enter").modifiers, @ui.Modifiers::none())
}

///|
test "按键匹配：键名加修饰键，或按输入的字符匹配（此时忽略 Shift）" {
  let shift : @ui.Modifiers = { ..@ui.Modifiers::none(), shift: true, }
  let plus : @ui.Keystroke = {
    modifiers: shift,
    key: "=",
    key_char: Some("+"),
    code: None,
  }
  assert_true(@ui.Keystroke::parse("+").matches(plus))
  assert_true(@ui.Keystroke::parse("shift-=").matches(plus))
  assert_false(@ui.Keystroke::parse("=").matches(plus))
  let cmd_plus = { ..plus, modifiers: { ..shift, platform: true, }, }
  assert_false(@ui.Keystroke::parse("+").matches(cmd_plus))
  assert_true(@ui.Keystroke::parse("cmd-+").matches(cmd_plus))
}

///|
/// `width` x `height` 的不透明白色 PNG。
fn white_png(width : Int32, height : Int32) -> Bytes {
  let image = @moonimage.Image::of(
    width,
    height,
    Rgba8,
    Bytes::make(width * height * 4, b'\xFF'),
  ) catch {
    _ => abort("构造图片失败")
  }
  @moonimage.encode(image, Png) catch {
    _ => abort("编码失败")
  }
}

///|
/// 解码任务交回后，取出图片的宽度。
fn decoded_width(job : @background.Job) -> Int32 {
  (@image.take(job) catch { _ => abort("解码失败") }).width
}

///|
fn decode(width : Int32) -> @background.Job {
  @image.decode_job(white_png(width, 1)[:])
}

///|
test "spawn_background：任务交回后在主线程的一次更新中调用回调，取消的任务不回调" {
  let app = @ui.App::new()
  let log : Array[Int32] = []
  let kept = app.spawn_background(decode(3), (job, _) => {
    log.push(decoded_width(job))
  })
  let dropped = app.spawn_background(decode(5), (job, _) => {
    log.push(decoded_width(job))
  })
  dropped.cancel()
  assert_true(kept.is_pending())
  assert_false(dropped.is_pending())
  app.wait_background()
  assert_eq(log, [3])
  assert_false(kept.is_pending())
}

///|
test "Context::spawn_background：回调在实体的更新中运行并能通知观察者，实体释放后丢弃结果" {
  let app = @ui.App::new()
  let live = app.new_entity(cx => {
    cx.spawn_background(decode(4), (state : Ref[Int32], job, cx) => {
      state.val = decoded_width(job)
      cx.notify()
    })
    |> ignore
    Ref(0)
  })
  let notified = Ref(0)
  app.observe(live, (_, _) => notified.val += 1) |> ignore
  let dead = app.new_entity(cx => {
    cx.spawn_background(decode(6), (state : Ref[Int32], job, _) => {
      state.val = decoded_width(job)
    })
    |> ignore
    Ref(0)
  })
  let dead_state = dead.read(app)
  app.release(dead)
  app.wait_background()
  assert_eq(live.read(app).val, 4)
  assert_eq(notified.val, 1)
  assert_eq(dead_state.val, 0)
}

///|
test "poll_background 不等待，任务完成后才交付；回调里提交的任务 wait_background 也会等" {
  let app = @ui.App::new()
  assert_eq(app.poll_background(), 0)
  let log : Array[Int32] = []
  app.spawn_background(decode(1), (job, app) => {
    log.push(decoded_width(job))
    app.spawn_background(decode(2), (job, _) => log.push(decoded_width(job)))
    |> ignore
  })
  |> ignore
  while app.poll_background() == 0 {

  }
  // 第二个任务可能已经在同一次 poll 里交付
  assert_eq(log[0], 1)
  app.wait_background()
  assert_eq(log, [1, 2])
  assert_eq(app.poll_background(), 0)
}

///|
test "after：到点后由 poll_background 按时间顺序调用，取消的不调用，回调里新建的留到下一次" {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  let log : Array[String] = []
  app.after(100.0, _ => log.push("a")) |> ignore
  let cancelled = app.after(50.0, _ => log.push("b"))
  app.after(80.0, app => {
    log.push("c")
    app.after(0.0, _ => log.push("d")) |> ignore
  })
  |> ignore
  cancelled.cancel()
  assert_eq(app.next_timer_at(), Some(80.0))
  now.val = 79.0
  assert_eq(app.poll_background(), 0)
  now.val = 100.0
  assert_eq(app.poll_background(), 2)
  assert_eq(log, ["c", "a"])
  assert_eq(app.poll_background(), 1)
  assert_eq(log, ["c", "a", "d"])
  assert_eq(app.next_timer_at(), None)
}
