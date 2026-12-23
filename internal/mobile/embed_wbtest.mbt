///|
/// 登记假宿主的出口，用完恢复。
fn with_fake_host(f : (Array[String]) -> Unit raise) -> Unit raise {
  let log : Array[String] = []
  sinks.platform_views = Some(json => log.push("views \{json}"))
  sinks.show_edit_menu = Some((token, x, y, w, h, mask) => {
    log.push(
      "menu \{token} \{x.to_int()} \{y.to_int()} \{w.to_int()} \{h.to_int()} \{mask}",
    )
  })
  sinks.hide_edit_menu = Some(() => log.push("hide"))
  sinks.magnifier = Some((visible, fx, fy, _, _, _, _, _) => {
    log.push("magnifier \{visible} \{fx.to_int()} \{fy.to_int()}")
  })
  sinks.menu_shown = false
  sinks.magnifier_shown = false
  f(log)
  sinks.platform_views = None
  sinks.show_edit_menu = None
  sinks.hide_edit_menu = None
  sinks.magnifier = None
  sinks.menu_shown = false
  sinks.magnifier_shown = false
}

///|
test "窗口底色出口：第一次和颜色变了才通知，一样的不重复" {
  let log : Array[@scene.Rgba] = []
  set_background_sink(color => log.push(color))
  let light = @scene.rgb(0xFFFFFFU)
  let dark = @scene.rgb(0x0A0A0AU)
  for color in [light, light, dark, dark, light] {
    flush_background(color)
  }
  assert_eq(log, [light, dark, light])
  sinks.background = None
  sinks.shown_background = None
}

///|
test "原生视图出口：创建、更新、销毁各发一次 JSON；没有变化不发" {
  with_fake_host(log => {
    let window = @ui.Window::new(@ui.App::new())
    let draw = (params : Json, present : Bool) => {
      let root = @ui.div().id("page").size_full()
      if present {
        root.child(@ui.platform_view("map", "m1", params~).w(100.0).h(80.0))
        |> ignore
      }
      window.draw(root.into_any(), 300.0, 200.0, 1.0)
      flush_platform_views(window)
    }
    draw({ "zoom": 1 }, true)
    draw({ "zoom": 1 }, true)
    draw({ "zoom": 2 }, true)
    draw({ "zoom": 2 }, false)
    assert_eq(log.length(), 3)
    assert_true(log[0].contains("\"create\":[{\"id\":\"m1\",\"kind\":\"map\""))
    assert_true(log[0].contains("\"channel\":\"moonbow/platform_view/map/m1\""))
    assert_true(log[0].contains("\"frame\":[0,0,100,80]"))
    assert_true(
      log[1].contains("\"params\":[{\"id\":\"m1\",\"params\":{\"zoom\":2}}]"),
    )
    assert_true(log[1].contains("\"layout\":[]"))
    assert_true(log[2].contains("\"destroy\":[\"m1\"]"))
  })
}

///|
test "原生视图入口：事件交给元素，命中测试返回编号，reset 后重新创建" {
  with_fake_host(log => {
    let window = @ui.Window::new(@ui.App::new())
    let events : Array[@ui.PlatformViewEvent] = []
    window.draw(
      @ui.div()
      .id("page")
      .size_full()
      .child(
        @ui.platform_view("web", "w", on_event=(e, _, _) => events.push(e))
        .w(100.0)
        .h(80.0),
      )
      .into_any(),
      300.0,
      200.0,
      1.0,
    )
    flush_platform_views(window)
    dispatch_platform_view_event(window, "w", 0, "")
    dispatch_platform_view_event(window, "w", 1, "no factory")
    assert_eq(events, [Created, Failed("no factory")])
    assert_eq(window.platform_view_at({ x: 10.0, y: 10.0, }), Some("w"))
    assert_eq(window.platform_view_at({ x: 250.0, y: 150.0, }), None)
    window.reset_platform_views()
    flush_platform_views(window)
    assert_eq(log.length(), 2)
    assert_true(log[1].contains("\"create\":[{\"id\":\"w\""))
  })
}

///|
test "编辑菜单出口：长按显示系统菜单，拖手柄时关闭并给放大镜，动作按令牌执行" {
  with_fake_host(log => {
    let app = @ui.App::new()
    guard app.text_system().load_system_fonts() > 0 else {
      abort("没有系统字体")
    }
    let clipboard : Ref[String?] = Ref(None)
    app.set_clipboard(() => clipboard.val, text => clipboard.val = Some(text))
    let window = @ui.Window::new(app)
    window.set_system_edit_menu(true)
    window.draw(
      @ui.div()
      .id("page")
      .w(300.0)
      .p(10.0)
      .child(@ui.text("hello selectable world").selectable(id="t"))
      .into_any(),
      300.0,
      200.0,
      1.0,
    )
    dispatch_touch(window, 8, { x: 20.0, y: 20.0, })
    window.draw(
      @ui.div()
      .id("page")
      .w(300.0)
      .p(10.0)
      .child(@ui.text("hello selectable world").selectable(id="t"))
      .into_any(),
      300.0,
      200.0,
      1.0,
    )
    flush_selection(window)
    // 可选文本只读：复制（位 1）和全选（位 4）可用
    assert_eq(log.length(), 1)
    assert_true(log[0].has_prefix("menu "))
    assert_true(log[0].has_suffix(" 18"))
    flush_selection(window)
    assert_eq(log.length(), 1)
    // 令牌不对的动作被忽略；令牌对的执行
    let token = window.edit_menu_token()
    assert_false(dispatch_edit_menu_action(window, token + 1, 1))
    assert_eq(clipboard.val, None)
    assert_true(dispatch_edit_menu_action(window, token, 1))
    assert_true(clipboard.val is Some(_))
    // 不存在的动作编号
    assert_false(dispatch_edit_menu_action(window, token, 99))
    // 拖动手柄：菜单关闭，放大镜出现
    let end = window.selection_handles()[1]
    dispatch_pointer(window, 0, 1, end.knob.x, end.knob.y, 0.0, false) |> ignore
    dispatch_pointer(window, 1, 1, end.knob.x + 30.0, end.knob.y, 16.0, false)
    |> ignore
    flush_selection(window)
    assert_true(log.any(l => l.has_prefix("magnifier true")))
    assert_true(log.any(l => l == "hide"))
    dispatch_pointer(window, 2, 1, end.knob.x + 30.0, end.knob.y, 32.0, false)
    |> ignore
    flush_selection(window)
    assert_true(log.any(l => l.has_prefix("magnifier false")))
  })
}
