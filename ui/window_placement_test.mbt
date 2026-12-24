// 保存和恢复窗口区域：显示器拔掉、换分辨率、负坐标的副屏、不同缩放之间、可用区域比窗口小。

///|
fn wp_display(
  id : String,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  unit~ : Float = 1.0,
  bar~ : Float = 0.0,
  primary~ : Bool = false,
) -> @ui.DisplayInfo {
  {
    id,
    name: id,
    bounds: @scene.Bounds::new(x, y, width, height),
    work_area: @scene.Bounds::new(x, y + bar, width, height - bar),
    scale: unit,
    unit,
    primary,
  }
}

///|
/// 内容区 400x300、标题栏 30 的窗口，保存时在 `on` 上，外框左上角是 (`x`, `y`)。
fn wp_saved(
  on : @ui.DisplayInfo,
  x : Float,
  y : Float,
  width~ : Float = 400.0,
  height~ : Float = 300.0,
  state~ : @ui.WindowState = Normal,
) -> @ui.WindowPlacement {
  {
    position: Some({ x, y, }),
    width,
    height,
    frame_width: 0.0,
    frame_height: 30.0 * on.unit,
    state,
    display: Some({ id: on.id, bounds: on.bounds, unit: on.unit, }),
  }
}

///|
/// 外框整个在可用区域里。
fn wp_inside(p : @ui.WindowPlacement, on : @ui.DisplayInfo) -> Bool {
  guard p.position is Some(at) else { return false }
  let area = on.work_area
  let eps : Float = 0.01
  at.x >= area.x - eps &&
  at.y >= area.y - eps &&
  at.x + p.width * on.unit + p.frame_width <= area.right() + eps &&
  at.y + p.height * on.unit + p.frame_height <= area.bottom() + eps
}

///|
let wp_main : @ui.DisplayInfo = wp_display(
  "main",
  0.0,
  0.0,
  1440.0,
  900.0,
  bar=25.0,
  primary=true,
)

///|
/// 主显示器左边、偏上的副屏，坐标是负的。
let wp_left : @ui.DisplayInfo = wp_display(
  "left", -1920.0, -200.0, 1920.0, 1080.0,
)

///|
test "显示器没变：原样返回，包括拖出去一部分的窗口" {
  let saved = wp_saved(wp_main, 1200.0, 700.0, state=Maximized)
  assert_eq(saved.fit_to([wp_main]), saved)
  let on_left = wp_saved(wp_left, -1800.0, -150.0)
  assert_eq(on_left.fit_to([wp_main, wp_left]), on_left)
  // 横跨两台显示器
  let across = wp_saved(wp_left, -200.0, 100.0)
  assert_eq(across.fit_to([wp_main, wp_left]), across)
}

///|
test "副屏拔掉：落到主显示器的同一相对位置" {
  let saved = wp_saved(wp_left, -1720.0, -100.0)
  let fitted = saved.fit_to([wp_main])
  // 离原显示器左上角 (200, 100)
  assert_eq(fitted.position, Some({ x: 200.0, y: 100.0, }))
  assert_eq((fitted.width, fitted.height), (400.0, 300.0))
  assert_eq(fitted.display.map(d => d.id), Some("main"))
  // 相对位置在主显示器外面时收进来
  let corner = wp_saved(wp_left, -450.0, 500.0).fit_to([wp_main])
  assert_true(wp_inside(corner, wp_main))
  // 最大化的状态保留
  assert_eq(
    wp_saved(wp_left, -1720.0, -100.0, state=Maximized).fit_to([wp_main]).state,
    Maximized,
  )
}

///|
test "跨在两台上、其中一台拔掉：留在还在的那一台" {
  // 窗口大半在主显示器上，保存时记的是副屏
  let saved = wp_saved(wp_left, -100.0, 200.0)
  let fitted = saved.fit_to([wp_main])
  assert_eq(fitted.position, Some({ x: 0.0, y: 200.0, }))
}

///|
test "分辨率变小：收进可用区域，放不下就缩小，标题栏总是可见" {
  let small = wp_display("main", 0.0, 0.0, 800.0, 600.0, bar=25.0, primary=true)
  let moved = wp_saved(wp_main, 900.0, 550.0).fit_to([small])
  assert_eq((moved.width, moved.height), (400.0, 300.0))
  assert_true(wp_inside(moved, small))
  let large = wp_saved(wp_main, 100.0, 60.0, width=1200.0, height=800.0).fit_to([
      small,
    ],
  )
  assert_eq((large.width, large.height), (800.0, 545.0))
  assert_eq(large.position, Some({ x: 0.0, y: 25.0, }))
}

///|
test "整个在屏幕外、标题栏被菜单栏盖住：拉回来" {
  for
    at in [
      (3000.0F, 200.0F),
      (-900.0F, 200.0F),
      (200.0F, 2000.0F),
      (200.0F, -500.0F),
      // 只露出一点点标题栏，拖不动
      (1400.0F, 200.0F),
      (200.0F, 0.0F),
    ] {
    let fitted = wp_saved(wp_main, at.0, at.1).fit_to([wp_main])
    assert_true(wp_inside(fitted, wp_main))
    assert_eq((fitted.width, fitted.height), (400.0, 300.0))
  }
}

///|
test "显示器挪了位置：窗口跟着它" {
  let moved = wp_display("left", 1440.0, 0.0, 1920.0, 1080.0)
  let fitted = wp_saved(wp_left, -1820.0, -100.0).fit_to([wp_main, moved])
  assert_eq(fitted.position, Some({ x: 1540.0, y: 100.0, }))
}

///|
test "缩放不同的显示器之间：逻辑尺寸不变，桌面坐标按新的缩放算" {
  // Windows：桌面坐标是物理像素，1.5 倍的副屏拔掉，剩下 1 倍的主显示器
  let hidpi = wp_display("side", 1920.0, 0.0, 2880.0, 1800.0, unit=1.5)
  let main = wp_display("main", 0.0, 0.0, 1920.0, 1080.0, primary=true)
  let fitted = wp_saved(hidpi, 2220.0, 300.0).fit_to([main])
  assert_eq((fitted.width, fitted.height), (400.0, 300.0))
  assert_eq(fitted.position, Some({ x: 200.0, y: 200.0, }))
  assert_eq(fitted.frame_height, 30.0)
  // 同一台显示器从 1.5 倍改成 2 倍
  let zoomed = wp_display("side", 1920.0, 0.0, 2880.0, 1800.0, unit=2.0)
  let fitted = wp_saved(hidpi, 3900.0, 1200.0).fit_to([main, zoomed])
  assert_eq((fitted.width, fitted.height), (400.0, 300.0))
  assert_eq(fitted.frame_height, 60.0)
  assert_true(wp_inside(fitted, zoomed))
}

///|
test "没有显示器信息、没有位置" {
  let saved = wp_saved(wp_main, 100.0, 100.0)
  assert_eq(saved.fit_to([]).position, None)
  // Wayland 只保存了大小
  let sized = { ..saved, position: None, width: 3000.0, }.fit_to([wp_main])
  assert_eq(sized.position, None)
  assert_eq(sized.width, 1440.0)
}

///|
test "编码后能读回来，坏的内容当作没有保存过" {
  let saved = wp_saved(wp_left, -1720.5, -100.25, state=Fullscreen)
  assert_eq(@ui.WindowPlacement::decode(saved.encode()), Some(saved))
  let bare = { ..saved, position: None, display: None, state: Normal, }
  assert_eq(@ui.WindowPlacement::decode(bare.encode()), Some(bare))
  for
    text in [
      "", "{", "[]", "null", "{\"width\":400}", "{\"width\":0,\"height\":300}", "{\"width\":\"400\",\"height\":300}",
    ] {
    assert_eq(@ui.WindowPlacement::decode(text), None)
  }
}

///|
fn wp_geometry(
  on : @ui.DisplayInfo,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  state : @ui.WindowState,
) -> @ui.WindowGeometry {
  {
    position: Some({ x, y, }),
    frame: { left: 0.0, top: 30.0, right: 0.0, bottom: 0.0, },
    width,
    height,
    unit: on.unit,
    state,
    display: Some(on.id),
  }
}

///|
test "最大化、最小化期间保存的是还原后的区域" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  assert_eq(window.placement(), None)
  app.set_displays([wp_main, wp_left])
  let seen = []
  let sub = window.observe_geometry((g, _, _) => seen.push(g.state))
  window.set_geometry(wp_geometry(wp_main, 100.0, 80.0, 400.0, 300.0, Normal))
  window.set_geometry(wp_geometry(wp_main, 0.0, 25.0, 1440.0, 845.0, Maximized))
  guard window.placement() is Some(p) else { fail("没有区域") }
  assert_eq(p, wp_saved(wp_main, 100.0, 80.0, state=Maximized))
  // 最大化之后最小化：下次还是最大化，不会一启动就在程序坞里
  window.set_geometry(wp_geometry(wp_main, 0.0, 25.0, 1440.0, 845.0, Minimized))
  assert_eq(window.placement().map(p => p.state), Some(Maximized))
  assert_eq(window.state(), Minimized)
  // 最大化时挪到副屏：下次在副屏上打开
  window.set_geometry(
    wp_geometry(wp_left, -1920.0, -200.0, 1920.0, 1050.0, Maximized),
  )
  guard window.placement() is Some(p) else { fail("没有区域") }
  assert_eq(p.display.map(d => d.id), Some("left"))
  assert_eq(p.position, Some({ x: -1820.0, y: -120.0, }))
  assert_eq(window.display().map(d => d.id), Some("left"))
  assert_eq(seen, [Normal, Maximized, Minimized, Maximized])
  // 没有变化不通知，取消后也不通知
  window.set_geometry(
    wp_geometry(wp_left, -1920.0, -200.0, 1920.0, 1050.0, Maximized),
  )
  sub.unsubscribe()
  window.set_geometry(wp_geometry(wp_main, 100.0, 80.0, 400.0, 300.0, Normal))
  assert_eq(seen.length(), 4)
}

///|
test "贴边：占满一个方向才算" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  assert_eq(window.tiled_edges(), None)
  app.set_displays([wp_main])
  // 左半屏：外框 720 x 875
  window.set_geometry(wp_geometry(wp_main, 0.0, 25.0, 720.0, 845.0, Normal))
  assert_eq(
    window.tiled_edges(),
    Some({ top: true, right: false, bottom: true, left: true, }),
  )
  // 恰好停在左上角的普通窗口
  window.set_geometry(wp_geometry(wp_main, 0.0, 25.0, 400.0, 300.0, Normal))
  assert_eq(
    window.tiled_edges(),
    Some({ top: false, right: false, bottom: false, left: false, }),
  )
}

///|
test "显示器变化才通知" {
  let app = @ui.App::new()
  let seen = []
  let sub = app.observe_displays(app => seen.push(app.displays().map(d => d.id)))
  // 启动时给的第一份不算变化
  app.set_displays([wp_main, wp_left])
  app.set_displays([wp_main, wp_left])
  assert_eq(seen, [])
  app.set_displays([wp_main])
  assert_eq(seen, [["main"]])
  assert_eq(app.primary_display().map(d => d.id), Some("main"))
  sub.unsubscribe()
  app.set_displays([wp_main, wp_left])
  assert_eq(seen.length(), 1)
}
