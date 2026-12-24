///|
test "显示器列表：第一台是主显示器，缩放默认等于 1，看不懂的条目跳过" {
  let json =
    #|[{"id":"a","name":"内建","bounds":[0,0,1440,900],"work":[0,25,1440,875],"scale":2},
    #|{"id":"\\\\?\\DISPLAY#1","name":"","bounds":[-2880,-100,2880,1800],"work":[-2880,-100,2880,1740],"scale":1.5,"unit":1.5},
    #|{"id":"c","name":"坏的","bounds":[0,0],"work":[0,0,1,1],"scale":1}]
  let displays = parse_displays(@utf8.encode(json))
  assert_eq(displays.length(), 2)
  assert_eq(displays[0], @ui.DisplayInfo::{
    id: "a",
    name: "内建",
    bounds: @scene.Bounds::new(0.0, 0.0, 1440.0, 900.0),
    work_area: @scene.Bounds::new(0.0, 25.0, 1440.0, 875.0),
    scale: 2.0,
    unit: 1.0,
    primary: true,
  })
  assert_eq(displays[1].id, "\\\\?\\DISPLAY#1")
  assert_eq((displays[1].unit, displays[1].primary), (1.5, false))
  assert_eq(displays[1].bounds.x, -2880.0)
  assert_eq(parse_displays(b""), [])
}

///|
test "SDL 的能力：Wayland 没有位置和置顶" {
  assert_eq(sdl_window_features(4 | 16), [
    MultipleWindows,
    Resize,
    State,
    Transparent,
    PopupWindows,
  ])
  assert_true(sdl_window_features(1 | 2).contains(Position))
}

///|
test "SDL 的窗口选项按种类合成" {
  let app = @ui.App::new()
  let parent = @ui.Window::new(app)
  let options = (kind : @ui.WindowKind, resizable : Bool) => {
    app.open_window((_, _) => (), kind~, parent~, resizable~)
    sdl_open_options(app.next_window_request().unwrap())
  }
  assert_eq(options(Normal, true), 2)
  assert_eq(options(Floating(focusable=true), false), 4 | 16)
  assert_eq(options(Floating(focusable=false), true), 2 | 4 | 16 | 32)
  assert_eq(options(Modal, false), 64)
  // 弹层窗口不能缩放
  let anchor = @ui.PopupAnchor::new(@scene.Bounds::new(0.0, 0.0, 1.0, 1.0))
  assert_eq(options(Popup(anchor), true), 128)
}

///|
test "X11 最大化、还原的中间状态：普通但占满可用区域" {
  let displays = parse_displays(
    b"[{\"id\":\"a\",\"name\":\"\",\"bounds\":[0,0,1920,1080],\"work\":[0,30,1920,1050],\"scale\":1}]",
  )
  let geometry = (width : Float, height : Float, state : @ui.WindowState) => @ui.WindowGeometry::{
    position: Some({ x: 0.0, y: 30.0, }),
    frame: { left: 0.0, top: 30.0, right: 0.0, bottom: 0.0, },
    width,
    height,
    unit: 1.0,
    state,
    display: Some("a"),
  }
  assert_true(looks_transitional(geometry(1920.0, 1020.0, Normal), displays))
  assert_false(
    looks_transitional(geometry(1920.0, 1020.0, Maximized), displays),
  )
  // 左半屏
  assert_false(looks_transitional(geometry(960.0, 1020.0, Normal), displays))
}
