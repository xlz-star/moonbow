///|
/// 按 `on_drag`、`drag_out` 拖动的 40x40 方块，右边 60 像素处是接收同一种载荷的区域。
fn drag_root(
  kind : @ui.DragType[String],
  log : Array[String],
  content : () -> @ui.DragOut?,
  immediately~ : Bool = false,
) -> @ui.AnyElement {
  @ui.div()
  .size(200.0)
  .child(
    @ui.div()
    .id("source")
    .size(40.0)
    .on_drag(kind, "载荷", (_, _, _, app) => @ui.Empty::view(app))
    .drag_out(
      kind,
      (value, _, _) => {
        log.push("取内容 \{value}")
        content()
      },
      on_event=(event, _, _) => {
        log.push(
          match event {
            Copied => "复制"
            Moved => "移动"
            Cancelled => "取消"
            Returned => "放回"
            Unsupported => "不支持"
            FileFailed(name~, message~) => "失败 \{name} \{message}"
          },
        )
      },
      immediately~,
    ),
  )
  .child(
    @ui.div()
    .id("target")
    .absolute()
    .left(60.0)
    .top(0.0)
    .size(40.0)
    .on_drop(kind, (value, _, _) => log.push("放下 \{value}")),
  )
  .into_any()
}

///|
/// 从方块中间按下，拖到窗口外面。
fn pull_out(t : @testing.Tester) -> @testing.TestGesture {
  let gesture = t.start_gesture({ x: 20.0, y: 20.0, })
  gesture.move_to({ x: 30.0, y: 30.0, })
  gesture.move_to({ x: -5.0, y: 30.0, })
  gesture
}

///|
test "对话框开着时定时器照走、窗口照常重画，选完后在更新里回调一次" {
  @testing.run(t => {
    let log = []
    let ticks = Ref(0)
    t.mount_element(() => @ui.div().size(100.0).child("\{ticks.val}").into_any())
    let prompt = t
      .window()
      .prompt_files(
        OpenFolders,
        (selection, _, _) => {
          log.push(selection)
          // 在一次更新里：这时登记的回调要等它结束
          t.app().after_update(() => ticks.val += 100)
          assert_eq(ticks.val, 3) catch {
            _ => log.push(Unavailable)
          }
        },
        title="打开项目",
        filters=[@ui.FileFilter::new("图片", ["png", "jpg"])],
        directory="/tmp",
      )
    assert_true(prompt.is_open())
    let fake = t.file_prompts()[0]
    assert_true(fake.request.dialog is OpenFolders)
    assert_eq(fake.request.title, "打开项目")
    assert_eq(fake.request.directory, "/tmp")
    assert_eq(fake.request.filters, [
      { name: "图片", extensions: ["png", "jpg"], },
    ])
    for _ in 0..<3 {
      let frames = t.window().frame_count()
      t
      .app()
      .after(10.0, _ => {
        ticks.val += 1
        t.window().refresh()
      })
      |> ignore
      t.pump(ms=20.0)
      assert_true(t.window().frame_count() > frames)
    }
    t.expect_one(@testing.by_text("3"))
    assert_eq(log, [])
    fake.answer(Selected(["/tmp/a", "/tmp/b"]))
    fake.answer(Cancelled)
    assert_eq(log, [Selected(["/tmp/a", "/tmp/b"])])
    assert_eq(ticks.val, 103)
    assert_false(prompt.is_open())
    assert_eq(t.file_prompts().length(), 0)
  })
}

///|
test "对话框开着时关闭窗口：对话框跟着关掉，结果是取消，只回调一次" {
  @testing.run(t => {
    let log = []
    let second = t.open_window()
    second
    .window()
    .prompt_files(SaveFile("a.txt"), (selection, _, _) => log.push(selection))
    |> ignore
    let fake = t.file_prompts()[0]
    second.window().request_close() |> ignore
    second.close_window()
    assert_eq(log, [Cancelled])
    assert_false(fake.is_open())
    // 关掉之后系统才报告的结果作废
    fake.answer(Selected(["/tmp/a.txt"]))
    assert_eq(log, [Cancelled])
    // 应用自己取消
    let prompt = t
      .window()
      .prompt_files(OpenFile, (selection, _, _) => log.push(selection))
    prompt.cancel()
    prompt.cancel()
    assert_eq(log, [Cancelled, Cancelled])
    assert_eq(t.file_prompts().length(), 0)
  })
}

///|
test "没有系统对话框时异步交付不可用，不在返回之前回调" {
  @testing.run(t => {
    t.app().set_file_picker((_, _) => Unavailable)
    let log = []
    t.window().prompt_files(OpenFile, (selection, _, _) => log.push(selection))
    |> ignore
    assert_eq(log, [])
    t.pump()
    assert_eq(log, [Unavailable])
  })
}

///|
test "拖出窗口边缘转成系统拖放，取消后应用内的拖动也结束" {
  @testing.run(t => {
    let kind : @ui.DragType[String] = @ui.DragType::new()
    let log = []
    t.mount_element(() => {
      drag_root(kind, log, () => {
        Some(@ui.DragOut::new(files=["/tmp/a.txt"], text="a", allow_move=true))
      })
    })
    let gesture = t.start_gesture({ x: 20.0, y: 20.0, })
    gesture.move_to({ x: 30.0, y: 30.0, })
    // 还在窗口里：是应用内的拖动
    assert_true(t.app().has_active_drag())
    assert_true(t.drag_out() is None)
    assert_eq(log, [])
    gesture.move_to({ x: 30.0, y: -1.0, })
    guard t.drag_out() is Some(drag) else { fail("没有转成系统拖放") }
    assert_false(t.app().has_active_drag())
    assert_eq(drag.request.item.files, ["/tmp/a.txt"])
    assert_eq(drag.request.item.text, Some("a"))
    assert_true(drag.request.allow_move)
    drag.drop(Cancelled)
    drag.drop(Copied)
    assert_eq(log, ["取内容 载荷", "取消"])
    assert_eq(kind.value(), None)
    gesture.up()
    assert_eq(log, ["取内容 载荷", "取消"])
  })
}

///|
test "拖回窗口里恢复应用内的拖动，放下时载荷还在；再出去放下报告移动" {
  @testing.run(t => {
    let kind : @ui.DragType[String] = @ui.DragType::new()
    let log = []
    t.mount_element(() => {
      drag_root(kind, log, () => Some(@ui.DragOut::new(text="a")))
    })
    pull_out(t) |> ignore
    guard t.drag_out() is Some(drag) else { fail("没有转成系统拖放") }
    drag.move_over(t, { x: 80.0, y: 20.0, })
    assert_true(t.app().has_active_drag())
    drag.leave()
    assert_false(t.app().has_active_drag())
    assert_eq(kind.value(), Some("载荷"))
    drag.move_over(t, { x: 80.0, y: 20.0, })
    drag.drop(Copied)
    assert_eq(log, ["取内容 载荷", "放下 载荷", "放回"])
    assert_eq(kind.value(), None)
    assert_false(t.app().has_active_drag())
    // 重新拖一次，放到别的应用
    log.clear()
    pull_out(t) |> ignore
    t.drag_out().unwrap().drop(Moved)
    assert_eq(log, ["取内容 载荷", "移动"])
  })
}

///|
test "放下时才生成文件：每个只生成一次，失败时报告原因，不影响其他文件" {
  @testing.run(t => {
    let kind : @ui.DragType[String] = @ui.DragType::new()
    let log = []
    t.mount_element(() => {
      drag_root(kind, log, () => {
        Some(
          @ui.DragOut::new(promises=[
            @ui.FilePromise::new("好.txt", () => {
              log.push("生成")
              b"abc"
            }),
            @ui.FilePromise::new("坏.txt", () => fail("磁盘满了")),
          ]),
        )
      })
    })
    pull_out(t) |> ignore
    guard t.drag_out() is Some(drag) else { fail("没有转成系统拖放") }
    assert_eq(drag.request.promises, ["好.txt", "坏.txt"])
    assert_eq(log, ["取内容 载荷"])
    assert_eq(drag.take_file(0), Some(b"abc"))
    assert_eq(drag.take_file(0), None)
    drag.drop(Copied)
    // 接收方可以在拖动结束之后才来取
    assert_eq(drag.take_file(1), None)
    assert_eq(drag.take_file(2), None)
    assert_eq(log.length(), 4)
    assert_eq(log[1], "生成")
    assert_eq(log[2], "复制")
    assert_true(
      log[3].has_prefix("失败 坏.txt") && log[3].contains("磁盘满了"),
    )
  })
}

///|
test "平台不支持往外拖：报告一次，应用内的拖动继续" {
  @testing.run(t => {
    t.refuse_drag_out()
    let kind : @ui.DragType[String] = @ui.DragType::new()
    let log = []
    t.mount_element(() => {
      drag_root(kind, log, () => Some(@ui.DragOut::new(text="a")))
    })
    let gesture = pull_out(t)
    gesture.move_to({ x: -9.0, y: 30.0, })
    assert_true(t.app().has_active_drag())
    gesture.move_to({ x: 80.0, y: 20.0, })
    gesture.up()
    assert_eq(log, ["取内容 载荷", "不支持", "放下 载荷"])
  })
}

///|
test "immediately 时一开始拖动就交给系统；拖动中关掉窗口按取消结束" {
  @testing.run(t => {
    let kind : @ui.DragType[String] = @ui.DragType::new()
    let log = []
    let second = t.open_window()
    second.mount_element(() => {
      drag_root(
        kind,
        log,
        () => Some(@ui.DragOut::new(text="a")),
        immediately=true,
      )
    })
    let gesture = second.start_gesture({ x: 20.0, y: 20.0, })
    gesture.move_to({ x: 30.0, y: 30.0, })
    guard t.drag_out() is Some(drag) else { fail("没有转成系统拖放") }
    second.close_window()
    assert_eq(log, ["取内容 载荷", "取消"])
    drag.drop(Copied)
    assert_eq(log, ["取内容 载荷", "取消"])
    assert_eq(kind.value(), None)
  })
}

///|
test "假剪贴板：别的应用复制的几种格式、不支持的平台、写入失败" {
  @testing.run(t => {
    let app = t.app()
    t.set_clipboard_item(
      @ui.ClipboardItem::new(text="a", html="<i>a</i>", files=["/tmp/a"]),
    )
    assert_eq(app.clipboard_formats(), [Text, Html, Files])
    assert_eq(app.read_clipboard_html(), Some("<i>a</i>"))
    let results = []
    let on_done = (result, _) => results.push(result)
    t.set_clipboard_error(Some("没有权限"))
    app.write_clipboard_item(@ui.ClipboardItem::new(text="b"), on_done~)
    t.set_clipboard_error(None)
    t.set_clipboard_support(format => format is Text)
    app.write_clipboard_item(
      @ui.ClipboardItem::new(text="b", image=Png(b"png")),
      on_done~,
    )
    assert_eq(results, [Failed("没有权限"), Partial([Image])])
    assert_eq(t.clipboard(), Some("b"))
    assert_true(t.clipboard_item().image is None)
  })
}

///|
test "按住、重复、松开，切到别的窗口时补发松开" {
  @testing.run(t => {
    let log = []
    let handle = t.app().focus_handle()
    t.mount_element(() => {
      @ui.div()
      .size(100.0)
      .track_focus(handle)
      .on_key_down((e, _, _) => {
        log.push(if e.is_held { "重复" } else { "按下" })
      })
      .on_key_up((_, _, _) => log.push("松开"))
      .into_any()
    })
    t.window().focus(handle.id())
    t.pump()
    t.key_down("space", repeats=2) |> ignore
    assert_eq(log, ["按下", "重复", "重复"])
    t.key_up("space") |> ignore
    assert_eq(log, ["按下", "重复", "重复", "松开"])
    log.clear()
    t.key_down("space") |> ignore
    t.open_window() |> ignore
    assert_eq(log, ["按下", "松开"])
    log.clear()
    t.activate()
    t.press("a b")
    assert_eq(log, ["按下", "松开", "按下", "松开"])
  })
}

///|
test "系统还没开始拖放就松手了：按取消算，不恢复应用内的拖动" {
  @testing.run(t => {
    let kind : @ui.DragType[String] = @ui.DragType::new()
    let log = []
    t.mount_element(() => {
      drag_root(kind, log, () => Some(@ui.DragOut::new(text="a")))
    })
    let gesture = pull_out(t)
    guard t.drag_out() is Some(drag) else { fail("没有转成系统拖放") }
    gesture.up()
    drag.drop(Refused)
    assert_eq(log, ["取内容 载荷", "取消"])
    assert_false(t.app().has_active_drag())
    assert_eq(kind.value(), None)
  })
}
