///|
/// 测试用的视图：每次重画调用 `build`。
priv struct Fixture {
  build : (@ui.Window, @ui.Context[Fixture]) -> @ui.AnyElement
}

///|
impl @ui.Render for Fixture with fn render(self, window, cx) {
  (self.build)(window, cx)
}

///|
fn fixture(
  build : (@ui.Window, @ui.Context[Fixture]) -> @ui.AnyElement,
) -> (@ui.Context[Fixture]) -> Fixture {
  _ => { build, }
}

///|
/// `f` 抛出的错误；没抛出时是 `None`。
fn raised(f : () -> Unit raise) -> Error? {
  f() catch {
    e => return Some(e)
  }
  None
}

///|
fn describe(error : Error?) -> String {
  match error {
    None => "没有报错"
    Some(e) => e.to_string()
  }
}

///|
fn button(id : String, label : String, on_click : () -> Unit) -> @ui.Div {
  @ui.div()
  .id(id)
  .w(120.0)
  .h(48.0)
  .on_click((_, _, _) => on_click())
  .child(label)
}

///|
test "计数器：按编号点按钮、按文字找结果，按键绑定在焦点路径上生效" {
  @testing.run(setup=@showcase.setup_counter, t => {
    let counter = t.mount(@showcase.Counter::new)
    t.expect_one(@testing.by_text("0"))
    t.tap(@testing.by_id("increment"))
    t.tap(@testing.by_id("increment"))
    assert_eq(t.read(counter).count(), 2)
    t.expect_one(@testing.by_text("2"))
    t.tap(@testing.by_id("decrement"))
    t.press("= = =")
    assert_eq(t.read(counter).count(), 4)
    t.tap(@testing.by_text("清零"))
    assert_eq(t.read(counter).count(), 0)
  })
}

///|
test "检查树快照：省略没有编号、文字和交互的 Div" {
  @testing.run(width=400.0, height=300.0, t => {
    t.mount(@showcase.Counter::new) |> ignore
    inspect(
      t.dump(),
      content=(
        #|Div [0, 0, 400x300] 焦点
        #|  Div #count [168, 65, 64x90]
        #|    Text "0" [168, 65, 64x90]
        #|  Div #decrement [86, 171, 78x32] 可点
        #|    Text "减一 −" [97, 178, 56x18]
        #|  Div #reset [176, 171, 50x32] 可点
        #|    Text "清零" [187, 178, 28x18]
        #|  Div #increment [238, 171, 76x32] 可点
        #|    Text "加一 +" [248, 178, 56x18]
        #|  Text "按 + / − / R 改数；Tab 切换按钮，回车或空格触发" [14, 219, 372x17]
        #|
      ),
    )
  })
}

///|
test "找不到时列出界面上的元素；找到多个时列出全部" {
  @testing.run(t => {
    t.mount(
      fixture((_, _) => {
        @ui.div()
        .child(button("a", "确定", () => ()))
        .child(button("b", "确定", () => ()))
        .into_any()
      }),
    )
    |> ignore
    let missing = raised(() => t.tap(@testing.by_text("取消")))
    guard missing is Some(@testing.NotFound(finder~, near~)) else {
      fail("应当找不到：\{describe(missing)}")
    }
    assert_eq(finder, "文字 \"取消\"")
    assert_eq(near.length(), 4)
    let ambiguous = raised(() => t.tap(@testing.by_text("确定")))
    guard ambiguous is Some(@testing.Ambiguous(found~, ..)) else {
      fail("应当找到两个：\{describe(ambiguous)}")
    }
    assert_eq(found.length(), 2)
    // 限定在某个元素里面就只剩一个
    t.expect_one(@testing.by_text("确定").descendant(of=@testing.by_id("b")))
    t.expect_one(@testing.by_text("确定").last())
    t.expect_none(@testing.by_text("确定").at(2))
  })
}

///|
test "被弹层挡住时点不到，报出挡住它的元素" {
  @testing.run(t => {
    let clicks = Ref(0)
    let covered = Ref(true)
    t.mount(
      fixture((_, _) => {
        let root = @ui.div()
          .size_full()
          .child(button("save", "保存", () => clicks.val += 1))
        if covered.val {
          root.child(
            @ui.div()
            .id("veil")
            .absolute()
            .top(0.0)
            .left(0.0)
            .w(400.0)
            .h(400.0)
            .occlude(),
          )
          |> ignore
        }
        root.into_any()
      }),
    )
    |> ignore
    let blocked = raised(() => t.tap(@testing.by_id("save")))
    guard blocked is Some(@testing.WouldNotHit(blocked_by~, ..)) else {
      fail("应当被挡住：\{describe(blocked)}")
    }
    assert_true(blocked_by.has_prefix("Div #veil"))
    assert_eq(clicks.val, 0)
    covered.val = false
    t.window().refresh()
    t.pump()
    t.tap(@testing.by_id("save"))
    assert_eq(clicks.val, 1)
  })
}

///|
test "pump_and_settle：动画到点停下；一直在动时到时限报错" {
  @testing.run(t => {
    let until = Ref(500.0)
    let frames = Ref(0)
    t.mount(
      fixture((window, _) => {
        frames.val += 1
        if window.app().now() < until.val {
          window.request_animation_frame()
        }
        @ui.div().into_any()
      }),
    )
    |> ignore
    t.pump_and_settle()
    assert_true(t.now() >= 500.0 && t.now() < 520.0)
    assert_eq(frames.val, 32)
    until.val = 1.0e9
    t.window().refresh()
    let result = raised(() => t.pump_and_settle(timeout=1000.0))
    guard result is Some(@testing.Unsettled(pending~)) else {
      fail("应当停不下来：\{describe(result)}")
    }
    assert_true(pending.contains("再画一帧"))
    t.allow_pending()
  })
}

///|
test "测试结束时还有定时器：报错，说明还剩什么" {
  let result = raised(() => {
    @testing.run(t => {
      t.mount(
        fixture((_, cx) => {
          cx.app().after(1000.0, _ => ()) |> ignore
          @ui.div().into_any()
        }),
      )
      |> ignore
    })
  })
  guard result is Some(@testing.PendingAtEnd(pending~)) else {
    fail("应当报出遗留的定时器：\{describe(result)}")
  }
  assert_eq(pending, "1 个定时器，最早的在 1000 毫秒后")
}

///|
/// 一直请求下一帧、画了几帧记在 `frames` 里的视图；时钟到 `until` 时停下。
fn animating(
  frames : Ref[Int32],
  until : Double,
) -> (@ui.Context[Fixture]) -> Fixture {
  fixture((window, _) => {
    frames.val += 1
    if window.app().now() < until {
      window.request_animation_frame()
    }
    @ui.div().id("anim").size_full().into_any()
  })
}

///|
test "多个窗口：各有自己的界面、大小和输入，共用应用和时钟；新开的窗口是活动窗口" {
  @testing.run(width=400.0, height=300.0, t => {
    let clicks_a = Ref(0)
    let clicks_b = Ref(0)
    t.mount_element(() => button("a", "甲", () => clicks_a.val += 1).into_any())
    let second = t.open_window(width=200.0, height=100.0)
    second.mount_element(() => {
      @ui.div()
      .id("root-b")
      .size_full()
      .child(button("b", "乙", () => clicks_b.val += 1))
      .into_any()
    })
    assert_true(physical_equal(second.app(), t.app()))
    assert_eq(second.one(@testing.by_id("root-b")).node.bounds.width, 200.0)
    // 各窗口只找得到自己的元素，点击只落到自己的窗口
    assert_false(t.exists(@testing.by_id("b")))
    assert_false(second.exists(@testing.by_id("a")))
    t.tap(@testing.by_id("a"))
    second.tap(@testing.by_id("b"))
    second.tap(@testing.by_id("b"))
    assert_eq((clicks_a.val, clicks_b.val), (1, 2))
    // 活动窗口：新开的拿到焦点，activate 换回来
    assert_true(second.window().is_active())
    assert_false(t.window().is_active())
    t.activate()
    assert_true(t.window().is_active())
    assert_false(second.window().is_active())
    // 时钟共用：从哪个窗口推进都一样，另一个窗口的动画也跟着走
    let frames = Ref(0)
    second.mount(animating(frames, 300.0)) |> ignore
    t.pump_and_settle()
    assert_true(second.now() >= 300.0 && second.now() < 320.0)
    assert_true(frames.val > 10)
  })
}

///|
test "多个窗口：别的窗口还在动画时测试结束报错并指出是哪个窗口；关掉的窗口不再检查" {
  let result = raised(() => {
    @testing.run(t => {
      t.mount_element(() => @ui.div().into_any())
      t.open_window().mount(animating(Ref(0), 1.0e9)) |> ignore
    })
  })
  guard result is Some(@testing.PendingAtEnd(pending~)) else {
    fail("应当报出第二个窗口的帧请求：\{describe(result)}")
  }
  assert_eq(
    pending, "第 2 个窗口请求在 0 毫秒后再画一帧（动画还在进行）",
  )
  // 关掉一直在动的窗口：释放它（关闭回调跟着调用），活动窗口回到剩下的那个
  let closed = Ref(false)
  @testing.run(t => {
    let second = t.open_window()
    second.mount(animating(Ref(0), 1.0e9)) |> ignore
    second.window().on_closed(() => closed.val = true)
    second.close_window()
    assert_true(t.window().is_active())
    t.pump(ms=100.0)
  })
  assert_true(closed.val)
}

///|
test "多个种子：失败时报出种子" {
  let seen = []
  let result = raised(() => {
    @testing.run(iterations=3, t => {
      seen.push(t.seed())
      if t.seed() == 2UL {
        fail("第三轮失败")
      }
    })
  })
  assert_eq(seen, [0UL, 1UL, 2UL])
  guard result is Some(@testing.SeedFailed(seed~, message~)) else {
    fail("应当报出种子：\{describe(result)}")
  }
  assert_eq(seed, 2UL)
  assert_true(message.contains("第三轮失败"))
}

///|
test "待办：输入框自动获得焦点，输入法提交、回车添加，点勾选框切换" {
  @testing.run(setup=@showcase.setup_todo, t => {
    let todo = t.mount(cx => @showcase.Todo::new(cx))
    t.type_text("买菜")
    t.press("enter")
    t.enter_text(@testing.by_kind(Input), "写周报")
    t.press("enter")
    assert_eq(t.read(todo).items(), [("买菜", false), ("写周报", false)])
    t.tap(@testing.by_id("check").descendant(of=@testing.by_id("todo-1")))
    assert_eq(t.read(todo).items(), [("买菜", false), ("写周报", true)])
    t.expect_one(@testing.by_text("1 项未完成 · 共 2 项"))
    t.pump_and_settle()
  })
}

///|
test "模拟输入法：拼音组字、选词提交、删字都走原生编辑器的协议" {
  @testing.run(input=Touch, width=360.0, height=640.0, t => {
    let todo = t.mount(cx => @showcase.Todo::new(cx, touch=true))
    let ime = t.text_input()
    assert_false(ime.is_active())
    t.tap(@testing.by_kind(Input))
    assert_true(ime.is_active())
    ime.clear_log()
    ime.compose("ni")
    ime.compose("ni hao")
    ime.commit("你好")
    ime.delete_surrounding(1, 0)
    ime.commit("们")
    let input = t.read(todo).input()
    assert_eq(t.read(input).text(), "你们")
    assert_eq(ime.text(), "你们")
    assert_eq(ime.selection(), (2, 2))
    // 框架把每次变化都同步回原生编辑器；组字中框架不重启输入
    assert_eq(ime.log().map(s => (s.text, s.start, s.end, s.reset)), [
      ("ni", 2, 2, false),
      ("ni hao", 6, 6, false),
      ("你好", 2, 2, false),
      ("你", 1, 1, false),
      ("你们", 2, 2, false),
    ])
    // 失焦后关闭编辑器、收起键盘
    t.window().blur()
    t.pump()
    assert_false(ime.is_active())
    assert_eq(ime.log()[ime.log().length() - 1].focus, -1)
  })
}

///|
test "手势：按住拖动，中途失败时 defer 松开" {
  @testing.run(t => {
    let events = []
    t.mount(
      fixture((_, _) => {
        @ui.div()
        .id("pad")
        .w(300.0)
        .h(300.0)
        .on_mouse_down(Left, (e, _, _) => {
          events.push("down \{e.position.x.to_int()},\{e.position.y.to_int()}")
        })
        .on_mouse_up(Left, (e, _, _) => {
          events.push("up \{e.position.x.to_int()},\{e.position.y.to_int()}")
        })
        .into_any()
      }),
    )
    |> ignore
    t.drag(@testing.by_id("pad"), 40.0, -20.0)
    assert_eq(events, ["down 150,150", "up 190,130"])
    let gesture = t.start_gesture({ x: 10.0, y: 10.0, })
    gesture.move_by(5.0, 5.0)
    gesture.cancel()
    gesture.cancel()
    assert_eq(events, ["down 150,150", "up 190,130", "down 10,10", "up 15,15"])
  })
}

///|
test "滚动到看得见：列表滚到第 40 行再点它" {
  for input in [@testing.InputMode::Mouse, Touch] {
    @testing.run(input~, width=300.0, height=300.0, t => {
      let tapped = Ref(-1)
      let scroll = @ui.ScrollHandle::new()
      t.mount(
        fixture((_, _) => {
          let list = @ui.div()
            .id("list")
            .w(300.0)
            .h(300.0)
            .flex_col()
            .overflow_y_scroll(scroll)
          for i in 0..<60 {
            list.child(
              @ui.div()
              .id("row-\{i}")
              .h(48.0)
              .flex_none()
              .on_click((_, _, _) => tapped.val = i)
              .child("第 \{i} 行"),
            )
            |> ignore
          }
          list.into_any()
        }),
      )
      |> ignore
      let row = @testing.by_id("row-40")
      t.scroll_until_visible(row, @testing.by_id("list"), step=100.0)
      t.tap(row)
      assert_eq(tapped.val, 40)
      t.pump_and_settle()
    })
  }
}

///|
test "无障碍：点击区域太小、文字对比度不够都列出来" {
  @testing.run(t => {
    t.mount(
      fixture((_, _) => {
        @ui.div()
        .bg(@scene.rgb(0xFFFFFFU))
        .child(button("ok", "OK", () => ()).text_color(@scene.rgb(0x111111U)))
        .child(
          @ui.div()
          .id("tiny")
          .w(20.0)
          .h(20.0)
          .on_click((_, _, _) => ())
          .text_color(@scene.rgb(0xCCCCCCU))
          .child("x"),
        )
        .into_any()
      }),
    )
    |> ignore
    let small = raised(() => t.expect_guideline(@testing.tap_target()))
    guard small is Some(@testing.GuidelineFailed(violations~, ..)) else {
      fail("应当报出点击区域太小：\{describe(small)}")
    }
    assert_eq(violations, ["Div #tiny [0, 48, 20x20]：只有 20x20"])
    let faint = raised(() => t.expect_guideline(@testing.text_contrast()))
    guard faint is Some(@testing.GuidelineFailed(violations~, ..)) else {
      fail("应当报出对比度不够：\{describe(faint)}")
    }
    assert_eq(violations, ["Text \"x\" [0, 48, 20x20]：对比度 1.61"])
    assert_true(
      @testing.contrast_ratio(@scene.rgb(0x000000U), @scene.rgb(0xFFFFFFU)) >
      20.9,
    )
  })
}

///|
test "变体：浅色和深色、鼠标和触屏下各跑一次" {
  let results = @testing.variants(
    appearance=[Light, Dark],
    input=[Mouse, Touch],
    setup=@showcase.setup_counter,
    t => {
      let counter = t.mount(@showcase.Counter::new)
      t.tap(@testing.by_id("increment"))
      t.read(counter).count()
    },
  )
  assert_eq(results.map(r => ("\{r.0}", r.1)), [
    ("浅色/从左到右/鼠标", 1),
    ("浅色/从左到右/触屏", 1),
    ("深色/从左到右/鼠标", 1),
    ("深色/从左到右/触屏", 1),
  ])
}

///|
test "假平台：剪贴板、通知、文件选择都有记录" {
  @testing.run(t => {
    let picked = Ref(@ui.FileSelection::Unavailable)
    t.mount(
      fixture((_, cx) => {
        @ui.div()
        .child(
          button("copy", "复制", () => {
            cx.app().write_clipboard("hello")
            cx.app().show_notification("已复制", "hello")
          }),
        )
        .child(
          button("open", "打开", () => {
            picked.val = cx.app().choose_files(OpenFile)
          }),
        )
        .into_any()
      }),
    )
    |> ignore
    t.tap(@testing.by_id("copy"))
    assert_eq(t.clipboard(), Some("hello"))
    assert_eq(t.notifications(), [("已复制", "hello")])
    t.set_file_picker_result(Selected(["/tmp/a.txt"]))
    t.tap(@testing.by_id("open"))
    assert_true(picked.val is Selected(["/tmp/a.txt"]))
  })
}

///|
test "通道替身：结果在下一轮事件里交付，取消订阅会通知替身，测试结束后自动移除" {
  let reply : Ref[String] = Ref("")
  let events : Array[String] = []
  let stopped = Ref(false)
  @testing.run(t => {
    @channel.mock_method("demo/echo", (action, value) => {
      match value {
        @channel.String(text) => Ok(@channel.String("\{action} \{text}"))
        _ => Err({ code: "invalid_message", message: "", })
      }
    })
    @channel.mock_stream("demo/ticks", (_, emit, _) => {
      emit(Ok(@channel.Int(1L)))
      emit(Ok(@channel.Int(2L)))
      () => stopped.val = true
    })
    @channel.MethodChannel("demo/echo").invoke("say", arguments=String("hi"), result => {
      reply.val = match result {
        Ok(@channel.String(text)) => text
        _ => "?"
      }
    })
    |> ignore
    let ticks = @channel.EventChannel("demo/ticks").listen(event => {
      if event is Ok(@channel.Int(n)) {
        events.push(n.to_string())
      }
    })
    assert_eq(reply.val, "")
    t.pump()
    assert_eq(reply.val, "say hi")
    assert_eq(events, ["1", "2"])
    ticks.cancel()
    assert_true(stopped.val)
  })
  // 测试结束后替身已移除，桌面上没有原生宿主。
  @channel.MethodChannel("demo/echo").invoke("say", result => {
    reply.val = match result {
      Err(error) => error.code
      _ => "?"
    }
  })
  |> ignore
  assert_eq(reply.val, "unavailable")
}

///|
test "测试体中途退出会取消未交付的通道请求并停止事件源" {
  let stopped = Ref(0)
  let tasks : Array[@channel.ChannelTask] = []
  let error = raised(() => {
    @testing.run(t => {
      @channel.mock_stream("demo/source", (_, _, _) => () => stopped.val += 1)
      @channel.mock_message("demo/message", value => Ok(value))
      tasks.push(@channel.EventChannel("demo/source").listen(_ => ()))
      tasks.push(@channel.MessageChannel("demo/message").send(Null, _ => ()))
      t.expect_one(@testing.by_id("missing"))
    })
  })
  assert_true(error is Some(_))
  assert_eq(stopped.val, 1)
  assert_true(
    tasks is [stream, message] && !stream.is_pending() && !message.is_pending(),
  )
  let code = Ref("")
  @channel.MessageChannel("demo/message").send(Null, result => {
    if result is Err(e) {
      code.val = e.code
    }
  })
  |> ignore
  assert_eq(code.val, "unavailable")
}

///|
/// 一个带输入框的可滚动页面：输入框在内容里，滚动时光标跟着移动。
priv struct ScrollForm {
  scroll : @ui.ScrollHandle
  input : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for ScrollForm with fn render(self, _window, _cx) {
  @ui.div()
  .id("page")
  .w(300.0)
  .h(200.0)
  .flex_col()
  .overflow_y_scroll(self.scroll)
  .child(@ui.div().h(100.0).flex_none())
  .child(@ui.div().id("row").h(40.0).flex_none().child(self.input))
  .child(@ui.div().h(600.0).flex_none())
  .into_any()
}

///|
test "模拟输入法记录光标框：取最近一次同步的光标框，滚动只移动光标时也记一条，每条记录都带光标框" {
  @testing.run(input=Touch, width=300.0, height=200.0, t => {
    let form = t.mount(cx => ScrollForm::{
      scroll: @ui.ScrollHandle::new(),
      input: cx.new_entity(cx => @ui.TextInput::new(cx)),
    })
    let ime = t.text_input()
    assert_true(ime.caret_bounds() is None)
    t.tap(@testing.by_kind(Input))
    ime.commit("abc")
    let before = ime.caret_bounds().unwrap()
    // 光标就在输入框那一行里（逻辑坐标，和检查树同一个坐标系）
    let row = t.one(@testing.by_id("row")).node.bounds
    assert_true(
      before.y >= row.y && before.y + before.height <= row.y + row.height,
    )
    // 和框架给输入法摆候选框用的光标矩形一致
    assert_eq(Some(before), t.window().ime_cursor_bounds())
    let entries = ime.log().length()
    assert_eq(ime.log()[entries - 1].caret, before)
    // 内容滚动：文字、选区都没变，只有光标框移动
    t.read(form).scroll.scroll_by(30.0)
    t.redraw()
    let after = ime.caret_bounds().unwrap()
    assert_true(after.y != before.y)
    assert_eq(after.x, before.x)
    assert_eq(Some(after), t.window().ime_cursor_bounds())
    assert_eq(ime.log().length(), entries + 1)
    let last = ime.log()[entries]
    assert_eq(last.caret, after)
    assert_eq((last.text, last.start, last.end), ("abc", 3, 3))
    assert_false(last.changed)
    // 没有变化的帧不重复记
    t.redraw()
    assert_eq(ime.log().length(), entries + 1)
    // 失焦后编辑器关闭，没有光标框
    t.window().blur()
    t.pump()
    assert_true(ime.caret_bounds() is None)
    // 触屏轻点输入框后光标手柄的动画播完
    t.pump_and_settle()
  })
}

///|
test "点击区域按合并后的区域算：整行可点时里面的小图标不单独报，盖不住的和行太小的照报" {
  @testing.run(t => {
    let noop = (_ : @ui.ClickEvent, _ : @ui.Window, _ : @ui.App) => ()
    t.mount(
      fixture((_, _) => {
        @ui.div()
        .flex_col()
        .child(
          // 整行可点（300x56），里面有 20x20 的可点小图标，还有一个伸到行外面的
          @ui.div()
          .id("row")
          .w(300.0)
          .h(56.0)
          .on_click(noop)
          .child(@ui.div().id("icon").w(20.0).h(20.0).on_click(noop))
          .child(
            @ui.div()
            .id("outside")
            .absolute()
            .left(310.0)
            .top(0.0)
            .w(20.0)
            .h(20.0)
            .on_click(noop),
          ),
        )
        .child(
          // 行自己只有 30 高，达不了标：行和里面的小点都要报
          @ui.div()
          .id("thin")
          .w(300.0)
          .h(30.0)
          .on_click(noop)
          .child(@ui.div().id("dot").w(10.0).h(10.0).on_click(noop)),
        )
        .into_any()
      }),
    )
    |> ignore
    let merged = raised(() => t.expect_guideline(@testing.tap_target()))
    guard merged is Some(@testing.GuidelineFailed(violations~, ..)) else {
      fail("应当报出点击区域太小：\{describe(merged)}")
    }
    assert_eq(violations, [
      "Div #outside [310, 0, 20x20]：只有 20x20", "Div #thin [0, 56, 300x30]：只有 300x30",
      "Div #dot [0, 56, 10x10]：只有 10x10",
    ])
    // 逐个检查时，行里的小图标也要报
    let strict = raised(() => {
      t.expect_guideline(@testing.tap_target(merge_ancestors=false))
    })
    guard strict is Some(@testing.GuidelineFailed(violations~, ..)) else {
      fail("逐个检查应当报出小图标：\{describe(strict)}")
    }
    assert_eq(violations.length(), 4)
    assert_true(violations[0].contains("#icon"))
  })
}

///|
test "点击区域：整行可点、里面是输入框时，输入框不再单独报" {
  @testing.run(width=300.0, height=200.0, t => {
    let edits = Ref(0)
    let field = t.app().new_entity(cx => @ui.TextInput::new(cx))
    t.mount(
      fixture((_, _) => {
        @ui.div()
        .id("row")
        .w(300.0)
        .h(56.0)
        .flex_row()
        .items_center()
        .on_click((_, _, _) => edits.val += 1)
        .child(@ui.div().w(120.0).child(field))
        .into_any()
      }),
    )
    |> ignore
    let input = t.one(@testing.by_kind(Input)).node
    // 输入框自己小于 44（一行文字高），但整行达标
    assert_true(input.clickable && input.bounds.height < 44.0)
    t.expect_guideline(@testing.tap_target())
    let strict = raised(() => {
      t.expect_guideline(@testing.tap_target(merge_ancestors=false))
    })
    assert_true(strict is Some(@testing.GuidelineFailed(..)))
  })
}
