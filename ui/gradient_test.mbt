///|
fn gradient_of(
  from : UInt32,
  to : UInt32,
  angle~ : Float = 90.0,
) -> @scene.Background {
  @scene.linear_gradient(
    angle,
    @scene.linear_color_stop(@scene.rgb(from), 0.0),
    @scene.linear_color_stop(@scene.rgb(to), 1.0),
  )
}

///|
test "渐变背景：bg 收渐变，画出来的矩形带着渐变，不透明度乘到色标上" {
  let window = @ui.Window::new(@ui.App::new())
  let gradient = gradient_of(0xFF0000U, 0x0000FFU).color_space(Oklab)
  frame(window, @ui.div().size(100.0).bg(gradient))
  assert_eq(window.scene().quads().length(), 1)
  assert_eq(window.scene().quads()[0].background, gradient)
  frame(window, @ui.div().size(100.0).opacity(0.5).bg(gradient))
  assert_eq(window.scene().quads()[0].background, gradient.opacity(0.5))
  // 纯色照旧
  frame(window, @ui.div().size(100.0).bg(@scene.rgb(0x123456U)))
  assert_eq(window.scene().quads()[0].background, Solid(@scene.rgb(0x123456U)))
}

///|
test "渐变背景：悬停、按下的样式可以换成渐变，也可以把渐变换回纯色" {
  let window = @ui.Window::new(@ui.App::new())
  let base = gradient_of(0x111111U, 0x333333U)
  let hover = gradient_of(0xFF0000U, 0x00FF00U, angle=45.0)
  let active = gradient_of(0x0000FFU, 0xFFFF00U, angle=0.0)
  let solid = @scene.rgb(0x445566U)
  let tree = () => {
    @ui.div()
    .child(
      @ui.div()
      .size(100.0)
      .bg(base)
      .hover(s => s.bg(hover))
      .active(s => s.bg(active)),
    )
    .child(@ui.div().size(100.0).bg(base).hover(s => s.bg(solid)))
  }
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, base)
  move_to(window, 10.0, 10.0)
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, hover)
  press_at(window, 10.0, 10.0)
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, active)
  release_at(window, 10.0, 10.0)
  // 渐变换成纯色
  move_to(window, 10.0, 150.0)
  frame(window, tree())
  assert_eq(window.scene().quads()[0].background, base)
  assert_eq(window.scene().quads()[1].background, Solid(solid))
}

///|
test "渐变背景：焦点、组悬停、文件拖过的样式都接受渐变" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let base = @scene.rgb(0x111111U)
  let focused = gradient_of(0x00FF00U, 0x0000FFU)
  let group = gradient_of(0xFF00FFU, 0x00FFFFU, angle=180.0)
  let over = gradient_of(0xFFFFFFU, 0x000000U, angle=270.0)
  let handle = app.focus_handle()
  let tree = () => {
    @ui.div()
    .group("g")
    .size(100.0)
    .child(
      @ui.div()
      .id("focusable")
      .size(10.0)
      .bg(base)
      .track_focus(handle)
      .focus(s => s.bg(focused))
      .group_hover("g", s => s.bg(group))
      .drag_over(@ui.external_paths, (s, _, _, _) => s.bg(over)),
    )
  }
  let background = () => window.scene().quads()[0].background
  frame(window, tree())
  assert_eq(background(), Solid(base))
  window.focus(handle.id())
  frame(window, tree())
  assert_eq(background(), focused)
  // 组悬停压过焦点；鼠标在组里、元素外
  move_to(window, 80.0, 80.0)
  frame(window, tree())
  assert_eq(background(), group)
  // 文件拖到元素上：drag_over 压过组悬停
  drop_enter(window, 5.0, 5.0)
  frame(window, tree())
  assert_eq(background(), over)
}

///|
fn path_probe(background : @scene.Background) -> @ui.Canvas {
  @ui.canvas((bounds, window) => {
    let path = @vector.Path::new()
      .move_to(0.0, 0.0)
      .line_to(20.0, 0.0)
      .line_to(20.0, 10.0)
      .line_to(0.0, 10.0)
      .close()
    window.paint_path(path, bounds.x, bounds.y, background)
  }).size(20.0)
}

///|
test "渐变路径：paint_path 收渐变，也收纯色" {
  let window = @ui.Window::new(@ui.App::new())
  let gradient = gradient_of(0xFF0000U, 0x0000FFU).color_space(Oklab)
  frame(window, @ui.div().p(10.0).child(path_probe(gradient)))
  assert_eq(window.scene().paths().length(), 1)
  let path = window.scene().paths()[0]
  assert_eq(path.background, gradient)
  assert_eq(path.bounds(), @scene.Bounds::new(10.0, 10.0, 20.0, 10.0))
  assert_eq(path.gradient_bounds, path.bounds())
  frame(
    window,
    @ui.div().p(10.0).child(path_probe(Solid(@scene.rgb(0x123456U)))),
  )
  assert_eq(window.scene().paths().length(), 1)
  assert_eq(window.scene().paths()[0].background, Solid(@scene.rgb(0x123456U)))
  // 纯色的 Rgba 照旧能直接传
  frame(
    window,
    @ui.div()
    .p(10.0)
    .child(
      @ui.canvas((bounds, window) => {
        let path = @vector.Path::new().circle(5.0, 5.0, 4.0)
        window.paint_path(path, bounds.x, bounds.y, @scene.rgb(0xFF0000U))
      }).size(20.0),
    ),
  )
  assert_eq(window.scene().paths()[0].background, Solid(@scene.rgb(0xFF0000U)))
}

///|
test "渐变路径：元素不透明度乘到渐变的色标上，缩放系数换成设备像素" {
  let window = @ui.Window::new(@ui.App::new())
  let gradient = gradient_of(0xFF0000U, 0x0000FFU)
  window.draw(
    @ui.div().p(10.0).opacity(0.5).child(path_probe(gradient)).into_any(),
    200.0,
    100.0,
    2.0,
  )
  let path = window.scene().paths()[0]
  assert_eq(path.background, gradient.opacity(0.5))
  // 逻辑像素 (10, 10) 起 20 x 10，放大 2 倍
  assert_eq(path.bounds(), @scene.Bounds::new(20.0, 20.0, 40.0, 20.0))
  assert_eq(path.gradient_bounds, @scene.Bounds::new(20.0, 20.0, 40.0, 20.0))
}

///|
test "渐变路径：缓存视图沿用上一帧录下的路径，不再重新 render" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let gradient = gradient_of(0x22C55EU, 0x3B82F6U)
  let (cached, renders) = panel(app, (_, _) => {
    @ui.div().size_full().child(path_probe(gradient))
  })
  let (root, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  assert_eq(window.scene().paths().length(), 1)
  let first = window.scene().paths()[0]
  root.notify(app)
  render(window)
  assert_eq(renders.val, 1)
  assert_eq(window.scene().paths().length(), 1)
  assert_eq(window.scene().paths()[0], first)
  assert_eq(first.background, gradient)
}
