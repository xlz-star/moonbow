// 矢量路径经过着色器画出来的像素。分格本身在 `vector` 包里测，这里看着色器、图元头和实例
// 缓冲的分块。

///|
/// 白色画在黑底上。返回每个像素的亮度。
fn render_white(
  data : String,
  style : @vector.PathStyle,
  width : Int32,
  height : Int32,
  x~ : Float = 0.0,
  y~ : Float = 0.0,
  transform~ : @scene.Transform = @scene.Transform::identity(),
) -> ((Int32, Int32) -> Int32) raise {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  scene.set_transform(transform, @scene.unmasked)
  @vector.VectorCache::new().paint_path(
    @vector.Path::from_svg(data),
    style,
    scene,
    atlas,
    x,
    y,
    1.0,
    Solid(@scene.rgb(0xFFFFFFU)),
  )
  // 确实走着色器，没有退回遮罩
  assert_eq(scene.paths().length(), 1)
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0x000000U),
    width.reinterpret_as_uint(),
    height.reinterpret_as_uint(),
  )
  (x, y) => rgba[(y * width + x) * 4].to_int()
}

///|
fn close_to(actual : Int32, expected : Int32) -> Bool {
  (actual - expected).abs() <= 2
}

///|
test "路径：边上的像素按盖住的面积画，原点可以是任意小数" {
  let at = render_white("M0 0H40V30H0Z", Fill(NonZero), 64, 64, x=8.3, y=15.9)
  // x 从 8.3 到 48.3，y 从 15.9 到 45.9
  assert_true(close_to(at(20, 30), 255))
  assert_true(close_to(at(8, 30), 179))
  assert_true(close_to(at(48, 30), 77))
  assert_true(close_to(at(20, 15), 26))
  assert_true(close_to(at(20, 45), 230))
  assert_true(close_to(at(8, 15), 18))
  assert_eq(at(7, 30), 0)
  assert_eq(at(49, 30), 0)
}

///|
test "路径：非零规则填满自相交的中间，奇偶规则留空" {
  let star = "M50 5L79 95L3 39L97 39L21 95Z"
  let full = render_white(star, Fill(NonZero), 100, 100)
  let hollow = render_white(star, Fill(EvenOdd), 100, 100)
  assert_eq(full(50, 55), 255)
  assert_eq(hollow(50, 55), 0)
  for at in [full, hollow] {
    assert_eq(at(50, 25), 255)
    assert_eq(at(10, 80), 0)
  }
}

///|
test "路径：放大后边缘仍只有一个像素的过渡，不会变糊" {
  let at = render_white(
    "M1 1H7V7H1Z",
    Fill(NonZero),
    96,
    96,
    transform=@scene.Transform::scale(12.0, 12.0),
  )
  // 12 到 84
  assert_eq((at(11, 40), at(12, 40), at(83, 40), at(84, 40)), (0, 255, 255, 0))
  assert_eq((at(40, 11), at(40, 12), at(40, 83), at(40, 84)), (0, 255, 255, 0))
}

///|
test "路径：横跨很多格的大图形，平移、缩放、旋转后格子之间没有细缝" {
  for
    entry in [
      (@scene.Transform::identity(), 10, 1500),
      (@scene.Transform::scale(0.83, 0.83), 14, 1240),
      (@scene.Transform::scale(0.21, 0.21), 14, 310),
      (@scene.Transform::rotate(0.05), 10, 1200),
    ] {
    let (transform, from, to) = entry
    let at = render_white(
      "M0 0H1500V400H0Z",
      Fill(NonZero),
      1600,
      64,
      transform~,
    )
    for y in 30..<64 {
      for x in (from + 6)..<to {
        // 旋转后左上角有一块在图形外面
        if transform.b != 0.0 &&
          Float::from_int(x) * 0.0501 + 2.0 > Float::from_int(y) {
          continue
        }
        if at(x, y) != 255 {
          fail("缩放 \{transform.a} 时 (\{x}, \{y}) 是 \{at(x, y)}")
        }
      }
    }
  }
}

///|
test "路径：一格里有很多线段时，超出一个槽的也算进去" {
  // 16 见方里 20 条横杠，每条高 0.4，间隔 0.4
  let data = StringBuilder()
  for i in 0..<20 {
    let y = i.to_double() * 0.8
    data.write_string("M0 \{y}H16V\{y + 0.4}H0Z")
  }
  let at = render_white(data.to_string(), Fill(NonZero), 16, 16)
  for y in 0..<16 {
    // 每个像素盖住的高度
    let mut cover = 0.0
    for i in 0..<20 {
      let top = i.to_double() * 0.8
      cover += ((top + 0.4).min(y.to_double() + 1.0) - top.max(y.to_double())).max(
        0.0,
      )
    }
    assert_true(close_to(at(8, y), (cover * 255.0).round().to_int()))
  }
}

///|
test "路径：格子多到要重复图元头时，多色标的渐变和裁剪处处一致" {
  let stops = [
    @scene.linear_color_stop(@scene.rgb(0xFF0000U), 0.0),
    @scene.linear_color_stop(@scene.rgb(0x00FF00U), 0.3),
    @scene.linear_color_stop(@scene.rgb(0x0000FFU), 0.35),
    @scene.linear_color_stop(@scene.rgb(0xFFFF00U), 0.6),
    @scene.linear_color_stop(@scene.rgb(0xFF00FFU), 1.0),
  ]
  let gradient = @scene.radial_gradient(stops)
  let bounds = @scene.Bounds::new(0.0, 0.0, 640.0, 320.0)
  let mask = @scene.ContentMask::new(
    @scene.Bounds::new(20.0, 10.0, 600.0, 300.0),
    corner_radii=@scene.Corners::all(40.0),
  )
  let atlas = @scene.Atlas::new()
  // 参照：同样的渐变和遮罩画成矩形
  let expected = @scene.Scene::new()
  expected.insert_quad(
    @scene.Quad::new(bounds, background=gradient, content_mask=mask),
  )
  // 折线盖满整个矩形：很多竖条拼起来，每格都有线段
  let data = StringBuilder()
  for i in 0..<80 {
    data.write_string("M\{i * 8} 0H\{i * 8 + 8}V320H\{i * 8}Z")
  }
  let scene = @scene.Scene::new()
  @vector.VectorCache::new().paint_path(
    @vector.Path::from_svg(data.to_string()),
    Fill(NonZero),
    scene,
    atlas,
    0.0,
    0.0,
    1.0,
    gradient,
    content_mask=mask,
  )
  assert_true(scene.paths()[0].mesh.offsets.length() > 700)
  let black = @scene.rgb(0x000000U)
  let a = @gpu.render_offscreen(scene, atlas, black, 640U, 320U)
  let b = @gpu.render_offscreen(expected, atlas, black, 640U, 320U)
  for i in 0..<a.length() {
    if (a[i].to_int() - b[i].to_int()).abs() > 2 {
      fail("(\{i / 4 % 640}, \{i / 2560}) 路径 \{a[i]}，矩形 \{b[i]}")
    }
  }
}
