// 渐变填充的路径：渐变相对路径几何的包围盒计算，规则和矩形上的渐变相同。期望值用
// `gradient_test.mbt` 里的模型算（容差见那里的说明）。

///|
fn rect_path(w : Float, h : Float) -> @vector.Path {
  @vector.Path::new()
  .move_to(0.0, 0.0)
  .line_to(w, 0.0)
  .line_to(w, h)
  .line_to(0.0, h)
  .close()
}

///|
/// 把 `path` 画在 (`x`, `y`)，返回渲染结果和路径图元。64x64、黑底。
fn render_path(
  path : @vector.Path,
  background : @scene.Background,
  x : Float,
  y : Float,
  backdrop~ : @scene.Rgba = @scene.rgb(0x000000U),
  opacity~ : Float = 1.0,
  content_mask~ : @scene.ContentMask = @scene.unmasked,
  transform~ : @scene.Transform = @scene.Transform::identity(),
  scale~ : Float = 1.0,
  style~ : @vector.PathStyle = @vector.PathStyle::fill(),
) -> (Bytes, @scene.PathPrimitive) raise {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let cache = @vector.VectorCache::new()
  scene.set_opacity(opacity)
  scene.set_transform(transform, @scene.unmasked)
  cache.paint_path(
    path,
    style,
    scene,
    atlas,
    x,
    y,
    scale,
    background,
    content_mask~,
  )
  let rgba = @gpu.render_offscreen(scene, atlas, backdrop, 64U, 64U)
  (rgba, scene.paths()[0])
}

///|
/// 核对像素 (`x`, `y`)：期望值是渐变相对路径包围盒算出来的。
fn check_path_points(
  rgba : Bytes,
  gradient : @scene.Background,
  bounds : @scene.Bounds,
  points : Array[(Int32, Int32)],
  backdrop~ : @scene.Rgba = @scene.rgb(0x000000U),
) -> Unit raise {
  for point in points {
    let (x, y) = point
    let actual = pixel(rgba, SIZE, x, y)
    let expected = expected_at(
      gradient,
      bounds.width.to_double(),
      bounds.height.to_double(),
      x.to_double() + 0.5 - bounds.x.to_double(),
      y.to_double() + 0.5 - bounds.y.to_double(),
      backdrop,
    )
    if !within(actual, expected) {
      let (r, g, b) = actual
      let (er, eg, eb) = expected
      fail(
        "(\{x}, \{y}) 实际 (\{r}, \{g}, \{b})，期望 (\{er}, \{eg}, \{eb})",
      )
    }
  }
}

///|
test "渐变路径：矩形路径两端是起点色和终点色，中间按位置插值，路径外是底色" {
  let gradient = red_to_blue(90.0, Srgb)
  let (rgba, path) = render_path(rect_path(40.0, 24.0), gradient, 12.0, 10.0)
  assert_eq(path.bounds(), @scene.Bounds::new(12.0, 10.0, 40.0, 24.0))
  // 左端像素接近纯红，右端接近纯蓝
  let (r0, _, b0) = pixel(rgba, SIZE, 12, 20)
  let (r1, _, b1) = pixel(rgba, SIZE, 51, 20)
  assert_true(r0 > 245 && b0 < 10 && r1 < 10 && b1 > 245)
  check_path_points(rgba, gradient, path.gradient_bounds, [
    (12, 20),
    (51, 20),
    (12, 10),
    (31, 22),
    (32, 22),
    (51, 33),
    (20, 15),
    (45, 30),
  ])
  // 路径外不画
  assert_true(within(pixel(rgba, SIZE, 5, 20), (0, 0, 0)))
  assert_true(within(pixel(rgba, SIZE, 56, 20), (0, 0, 0)))
  assert_true(within(pixel(rgba, SIZE, 30, 5), (0, 0, 0)))
  assert_true(within(pixel(rgba, SIZE, 30, 40), (0, 0, 0)))
}

///|
test "渐变路径：圆形路径按覆盖率画，渐变相对圆的包围盒，Oklab 和 45 度也一致" {
  let gradient = red_to_blue(45.0, Oklab)
  let circle = @vector.Path::new().circle(16.0, 16.0, 14.0)
  let (rgba, path) = render_path(circle, gradient, 16.0, 16.0)
  check_path_points(rgba, gradient, path.gradient_bounds, [
    (32, 32),
    (22, 32),
    (42, 32),
    (32, 22),
    (32, 42),
    (24, 40),
    (40, 24),
  ])
  // 包围盒的角在圆外：没有画
  assert_true(
    within(
      pixel(
        rgba,
        SIZE,
        path.bounds().x.to_int() + 1,
        path.bounds().y.to_int() + 1,
      ),
      (0, 0, 0),
    ),
  )
  let right = (path.bounds().x + path.bounds().width).to_int() - 2
  let bottom = (path.bounds().y + path.bounds().height).to_int() - 2
  assert_true(within(pixel(rgba, SIZE, right, bottom), (0, 0, 0)))
}

///|
test "渐变路径：场景不透明度乘到两个色标，和底色混合" {
  let backdrop = @scene.rgb(0x204060U)
  let gradient = red_to_blue(90.0, Srgb)
  let (rgba, path) = render_path(
    rect_path(40.0, 24.0),
    gradient,
    12.0,
    10.0,
    backdrop~,
    opacity=0.5,
  )
  check_path_points(
    rgba,
    gradient.opacity(0.5),
    path.gradient_bounds,
    [(12, 20), (31, 22), (51, 20), (40, 12)],
    backdrop~,
  )
  // 确实半透明：左端不是纯红
  let (r, _, _) = pixel(rgba, SIZE, 12, 20)
  assert_true(r < 200)
}

///|
test "渐变路径：内容遮罩外不画，遮罩内的渐变仍相对整条路径的包围盒" {
  let gradient = red_to_blue(90.0, Srgb)
  let backdrop = @scene.rgb(0x102030U)
  let mask = @scene.ContentMask::new(@scene.Bounds::new(0.0, 0.0, 32.0, 64.0))
  let (rgba, path) = render_path(
    rect_path(40.0, 24.0),
    gradient,
    12.0,
    10.0,
    backdrop~,
    content_mask=mask,
  )
  check_path_points(
    rgba,
    gradient,
    path.gradient_bounds,
    [(12, 12), (20, 20), (31, 30)],
    backdrop~,
  )
  assert_true(within(pixel(rgba, SIZE, 33, 20), (0x10, 0x20, 0x30)))
  assert_true(within(pixel(rgba, SIZE, 50, 20), (0x10, 0x20, 0x30)))
  // 圆角遮罩裁掉路径的角
  let rounded = @scene.ContentMask::new(
    @scene.Bounds::new(12.0, 10.0, 40.0, 24.0),
    corner_radii=@scene.Corners::all(10.0),
  )
  let (rgba, _) = render_path(
    rect_path(40.0, 24.0),
    gradient,
    12.0,
    10.0,
    backdrop~,
    content_mask=rounded,
  )
  assert_true(within(pixel(rgba, SIZE, 12, 10), (0x10, 0x20, 0x30)))
  assert_true(within(pixel(rgba, SIZE, 51, 33), (0x10, 0x20, 0x30)))
  check_path_points(
    rgba,
    gradient,
    path.gradient_bounds,
    [(32, 22), (20, 22)],
    backdrop~,
  )
}

///|
test "渐变路径：跟着元素的变换，渐变在局部坐标里相对包围盒，放大后拉伸" {
  let gradient = red_to_blue(90.0, Srgb)
  let (rgba, path) = render_path(
    rect_path(20.0, 12.0),
    gradient,
    6.0,
    5.0,
    transform=@scene.Transform::scale(2.0, 2.0),
  )
  assert_eq(path.bounds(), @scene.Bounds::new(6.0, 5.0, 20.0, 12.0))
  // 窗口像素 (x, y) 的中心对应局部 ((x + 0.5) / 2, (y + 0.5) / 2)
  for point in [(14, 12), (30, 20), (46, 30), (24, 26)] {
    let (x, y) = point
    let local_x = (x.to_double() + 0.5) / 2.0 - 6.0
    let local_y = (y.to_double() + 0.5) / 2.0 - 5.0
    let expected = expected_at(
      gradient,
      20.0,
      12.0,
      local_x,
      local_y,
      @scene.rgb(0),
    )
    assert_true(within(pixel(rgba, SIZE, x, y), expected))
  }
  assert_true(within(pixel(rgba, SIZE, 5, 5), (0, 0, 0)))
}

///|
test "渐变路径与纯色路径、矩形按插入顺序叠放" {
  let gradient = red_to_blue(90.0, Srgb)
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let cache = @vector.VectorCache::new()
  let fill = @vector.PathStyle::fill()
  // 先纯色绿，再渐变，再纯色白：后画的盖在前面
  cache.paint_path(
    rect_path(30.0, 30.0),
    fill,
    scene,
    atlas,
    4.0,
    4.0,
    1.0,
    Solid(@scene.rgb(0x00FF00U)),
  )
  cache.paint_path(
    rect_path(30.0, 30.0),
    fill,
    scene,
    atlas,
    20.0,
    20.0,
    1.0,
    gradient,
  )
  cache.paint_path(
    rect_path(10.0, 10.0),
    fill,
    scene,
    atlas,
    26.0,
    26.0,
    1.0,
    Solid(@scene.rgb(0xFFFFFFU)),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(48.0, 48.0, 8.0, 8.0),
      background=Solid(@scene.rgb(0xFFFF00U)),
    ),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0x000000U),
    64U,
    64U,
  )
  // 只有绿
  assert_true(within(pixel(rgba, SIZE, 8, 8), (0, 255, 0)))
  // 渐变盖住绿
  let path = scene.paths()[1]
  check_path_points(rgba, gradient, path.gradient_bounds, [
    (22, 22),
    (40, 25),
    (30, 48),
  ])
  // 白盖住渐变
  assert_true(within(pixel(rgba, SIZE, 30, 30), (255, 255, 255)))
  // 矩形最后画
  assert_true(within(pixel(rgba, SIZE, 50, 50), (255, 255, 0)))
  assert_eq(scene.batches().length(), 2)
}

///|
/// 按精确的几何包围盒 `geometry`（设备像素）算出像素 (`x`, `y`) 的期望值，再乘上
/// 覆盖率 `coverage`（黑底）。
fn expected_covered(
  gradient : @scene.Background,
  geometry : @scene.Bounds,
  x : Int32,
  y : Int32,
  coverage : Double,
) -> (Int32, Int32, Int32) {
  let (r, g, b) = expected_at(
    gradient,
    geometry.width.to_double(),
    geometry.height.to_double(),
    x.to_double() + 0.5 - geometry.x.to_double(),
    y.to_double() + 0.5 - geometry.y.to_double(),
    @scene.rgb(0),
  )
  (
    (r.to_double() * coverage).round().to_int(),
    (g.to_double() * coverage).round().to_int(),
    (b.to_double() * coverage).round().to_int(),
  )
}

///|
test "渐变路径：几何从小数位置 10.25 开始，0% 和 100% 落在几何的边上" {
  let gradient = red_to_blue(90.0, Srgb)
  // 几何 x 从 10.25 到 18.25：像素 10 覆盖 75%，11 到 17 全覆盖，18 覆盖 25%
  let (rgba, path) = render_path(rect_path(8.0, 6.0), gradient, 10.25, 20.75)
  assert_eq(path.gradient_bounds, @scene.Bounds::new(10.25, 20.75, 8.0, 6.0))
  let geometry = path.gradient_bounds
  // 全覆盖的列：t = (x + 0.5 - 10.25) / 8
  for x in [11, 13, 14, 17] {
    let actual = pixel(rgba, SIZE, x, 23)
    let expected = expected_covered(gradient, geometry, x, 23, 1.0)
    assert_true(within(actual, expected))
  }
  // 边上的半覆盖像素：左边 75%，t 在 0 附近；右边 25%，中心已过 100%，是纯蓝的 25%
  assert_true(
    within(
      pixel(rgba, SIZE, 10, 23),
      expected_covered(gradient, geometry, 10, 23, 0.75),
    ),
  )
  assert_true(within(pixel(rgba, SIZE, 18, 23), (0, 0, 64)))
  // 几何之外不画
  assert_true(within(pixel(rgba, SIZE, 9, 23), (0, 0, 0)))
  assert_true(within(pixel(rgba, SIZE, 19, 23), (0, 0, 0)))
}

///|
test "渐变路径：纵向也一样，几何 y 从 20.75 开始，180 度自上向下" {
  let gradient = red_to_blue(180.0, Srgb)
  let (rgba, path) = render_path(rect_path(8.0, 6.0), gradient, 10.25, 20.75)
  let geometry = path.gradient_bounds
  // 行 21 到 25 全覆盖，t = (y + 0.5 - 20.75) / 6
  for y in [21, 22, 23, 25] {
    let expected = expected_covered(gradient, geometry, 14, y, 1.0)
    assert_true(within(pixel(rgba, SIZE, 14, y), expected))
  }
  // 上边行 20 覆盖 25%：中心 t < 0，是纯红的 25%；下边行 26 覆盖 75%
  assert_true(within(pixel(rgba, SIZE, 14, 20), (64, 0, 0)))
  assert_true(
    within(
      pixel(rgba, SIZE, 14, 26),
      expected_covered(gradient, geometry, 14, 26, 0.75),
    ),
  )
}

///|
test "渐变路径：放大 2 倍、位置是小数的设备像素，几何包围盒按缩放和精确位置换算" {
  let gradient = red_to_blue(90.0, Oklab)
  // 局部 4 x 3，放大 2 倍是设备像素 8 x 6，原点 (10.25, 20.75)
  let (rgba, path) = render_path(
    rect_path(4.0, 3.0),
    gradient,
    10.25,
    20.75,
    scale=2.0,
  )
  assert_eq(path.gradient_bounds, @scene.Bounds::new(10.25, 20.75, 8.0, 6.0))
  for x in [11, 13, 15, 17] {
    let expected = expected_covered(gradient, path.gradient_bounds, x, 23, 1.0)
    assert_true(within(pixel(rgba, SIZE, x, 23), expected))
  }
}

///|
test "渐变路径：描边路径的包围盒含描边宽度，渐变相对描边轮廓" {
  let gradient = red_to_blue(90.0, Srgb)
  let line = @vector.Path::new().move_to(0.0, 0.0).line_to(10.0, 0.0)
  let (rgba, path) = render_path(
    line,
    gradient,
    10.5,
    20.5,
    style=@vector.PathStyle::stroke(4.0, cap=Butt),
  )
  // 平头端点：横向 10.5 到 20.5，纵向 18.5 到 22.5
  assert_eq(path.gradient_bounds, @scene.Bounds::new(10.5, 18.5, 10.0, 4.0))
  for x in [11, 13, 15, 19] {
    let expected = expected_covered(gradient, path.gradient_bounds, x, 20, 1.0)
    assert_true(within(pixel(rgba, SIZE, x, 20), expected))
  }
  // 圆端点各向外延伸半个线宽：整体 (8.5, 18.5) 到 (22.5, 22.5)
  let (_, round_path) = render_path(
    line,
    gradient,
    10.5,
    20.5,
    style=@vector.PathStyle::stroke(4.0, cap=Round),
  )
  assert_eq(
    round_path.gradient_bounds,
    @scene.Bounds::new(8.5, 18.5, 14.0, 4.0),
  )
}

///|
test "渐变路径：曲线按真正的极值取包围盒，不是控制点：二次曲线的顶点在控制点一半高处" {
  let gradient = red_to_blue(180.0, Srgb)
  // 弧线 (0, 0) 经控制点 (10, 10) 到 (20, 0)，最深处 y = 5；闭合后是弧线和弦围成的区域
  let arc = @vector.Path::new()
    .move_to(0.0, 0.0)
    .quad_to(10.0, 10.0, 20.0, 0.0)
    .close()
  let (rgba, path) = render_path(arc, gradient, 10.0, 20.0)
  assert_eq(path.gradient_bounds, @scene.Bounds::new(10.0, 20.0, 20.0, 5.0))
  // 中间一列从上到下 t = (y + 0.5 - 20) / 5，行 21 到 23 全在弧内（行 24 被弧顶切掉一点）
  for y in [21, 22, 23] {
    let expected = expected_covered(gradient, path.gradient_bounds, 20, y, 1.0)
    assert_true(within(pixel(rgba, SIZE, 20, y), expected))
  }
}
