// 多色标、径向和扫描渐变的像素测试。期望值和 `gradient_test.mbt` 一样由独立写的双精度
// 模型算出，容差见那里的说明。

///|
/// 框内 (`px`, `py`) 处在渐变线上的位置。
fn shape_t(
  shape : @scene.GradientShape,
  w : Double,
  h : Double,
  px : Double,
  py : Double,
) -> Double {
  match shape {
    Linear(angle~) => {
      let radians = (angle.to_double() - 90.0) * @math.PI / 180.0
      let mut dx = @math.cos(radians)
      let mut dy = @math.sin(radians)
      if w > h {
        dy = dy * h / w
      } else {
        dx = dx * w / h
      }
      let extent = if dx.abs() > dy.abs() { w } else { h }
      ((px - w / 2.0) * dx + (py - h / 2.0) * dy) /
      (dx * dx + dy * dy).sqrt() /
      extent +
      0.5
    }
    Radial(center_x~, center_y~, radius~) => {
      let (rx, ry) = match radius {
        Circle(r) => (r.to_double() * w.min(h), r.to_double() * w.min(h))
        Ellipse(rx, ry) => (rx.to_double() * w, ry.to_double() * h)
      }
      let x = (px - center_x.to_double() * w) / rx
      let y = (py - center_y.to_double() * h) / ry
      (x * x + y * y).sqrt()
    }
    Sweep(center_x~, center_y~, angle~) => {
      let turn = @math.atan2(
          px - center_x.to_double() * w,
          center_y.to_double() * h - py,
        ) /
        (2.0 * @math.PI) -
        angle.to_double() / 360.0
      turn - turn.floor()
    }
  }
}

///|
fn model_pixel(
  background : @scene.Background,
  w : Double,
  h : Double,
  px : Double,
  py : Double,
) -> (Int32, Int32, Int32) {
  guard background is Gradient(g) else { abort("需要多色标渐变") }
  let t = shape_t(g.shape, w, h, px, py)
  let stops = g.stops
  let mut i = 0
  while i < stops.length() && stops[i].percentage.to_double() <= t {
    i += 1
  }
  let from = stops[(i - 1).max(0)]
  let to = stops[i.min(stops.length() - 1)]
  let span = (to.percentage - from.percentage).to_double()
  let k = if span > 0.0 {
    (t - from.percentage.to_double()) / span
  } else {
    0.0
  }
  let (r, g, b, a) = mix_stops(from.color, to.color, g.color_space, k)
  (to_byte(r * a), to_byte(g * a), to_byte(b * a))
}

///|
let seven : Array[@scene.LinearColorStop] = [
  @scene.linear_color_stop(@scene.rgb(0xE40303U), 0.0),
  @scene.linear_color_stop(@scene.rgb(0xFF8C00U), 0.2),
  @scene.linear_color_stop(@scene.rgb(0xFFED00U), 0.4),
  @scene.linear_color_stop(@scene.rgb(0x008026U), 0.55),
  @scene.linear_color_stop(@scene.rgb(0x24408EU), 0.7),
  @scene.linear_color_stop(@scene.rgb(0x732982U), 0.85),
  @scene.linear_color_stop(@scene.rgb(0xFFFFFFU), 1.0),
]

///|
/// 画在黑底的 `w` x `h` 框里，隔几个像素和模型比一次。`skip` 跳过硬边附近的像素。
fn check_model(
  background : @scene.Background,
  w : Int32,
  h : Int32,
  skip~ : (Double, Double) -> Bool = (_, _) => false,
) -> Bytes raise {
  let scene = @scene.Scene::new()
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, Float::from_int(w), Float::from_int(h)),
      background~,
    ),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    @scene.Atlas::new(),
    @scene.rgb(0x000000U),
    w.reinterpret_as_uint(),
    h.reinterpret_as_uint(),
  )
  for y = 1; y < h; y = y + 5 {
    for x = 2; x < w; x = x + 5 {
      let px = x.to_double() + 0.5
      let py = y.to_double() + 0.5
      if skip(px, py) {
        continue
      }
      let expected = model_pixel(
        background,
        w.to_double(),
        h.to_double(),
        px,
        py,
      )
      let actual = pixel(rgba, w, x, y)
      if !within(actual, expected) {
        fail("(\{x}, \{y}) 实际 \{actual}，期望 \{expected}")
      }
    }
  }
  rgba
}

///|
test "多色标线性渐变：各个角度、两种颜色空间、非正方形的框都和模型一致" {
  for space in [@scene.ColorSpace::Srgb, Oklab] {
    for angle in ([0.0, 90.0, 135.0, 250.0] : Array[Float]) {
      check_model(
        @scene.linear_gradient_stops(angle, seven).color_space(space),
        80,
        48,
      )
      |> ignore
    }
  }
}

///|
test "径向渐变：圆和椭圆、偏心和半径都和模型一致，半径以外是最后一个色标的颜色" {
  let stops = seven[:5]
  check_model(@scene.radial_gradient(stops), 80, 48) |> ignore
  check_model(
    @scene.radial_gradient(
      stops,
      center_x=0.25,
      center_y=0.75,
      radius=Circle(0.8),
    ),
    80,
    48,
  )
  |> ignore
  let rgba = check_model(
    @scene.radial_gradient(
      stops,
      center_x=0.2,
      center_y=0.5,
      radius=Ellipse(0.1, 0.4),
    ).color_space(Oklab),
    80,
    48,
  )
  // 半径以外
  assert_true(within(pixel(rgba, 80, 70, 4), (0x24, 0x40, 0x8E)))
}

///|
test "扫描渐变：从起始角度顺时针转一圈，接缝两边是首尾两个色标的颜色" {
  check_model(@scene.sweep_gradient(seven), 64, 64, skip=(x, y) => {
    y < 33.0 && (x - 32.0).abs() < 1.0
  })
  |> ignore
  // 高是奇数时正中一行像素和中心同高，那一行的方向不能反
  check_model(@scene.sweep_gradient(seven), 64, 63, skip=(x, y) => {
    y < 33.0 && (x - 32.0).abs() < 1.0
  })
  |> ignore
  check_model(
    @scene.sweep_gradient(seven, center_x=0.3, center_y=0.6, angle=100.0).color_space(
      Oklab,
    ),
    80,
    48,
    skip=(x, y) => {
      let t = shape_t(
        Sweep(center_x=0.3, center_y=0.6, angle=100.0),
        80.0,
        48.0,
        x,
        y,
      )
      t < 0.02 || t > 0.98
    },
  )
  |> ignore
  // 0 度朝上、顺时针：四等分硬边依次是右上、右下、左下、左上
  let quarter = (color : UInt32, from : Float) => {
    [
      @scene.linear_color_stop(@scene.rgb(color), from),
      @scene.linear_color_stop(@scene.rgb(color), from + 0.25),
    ]
  }
  let quarters = [
    ..quarter(0xFF0000U, 0.0),
    ..quarter(0x00FF00U, 0.25),
    ..quarter(0x0000FFU, 0.5),
    ..quarter(0xFFFFFFU, 0.75),
  ]
  let rgba = check_model(@scene.sweep_gradient(quarters), 64, 64, skip=(x, y) => {
    (x - 32.0).abs() < 1.5 || (y - 32.0).abs() < 1.5
  })
  assert_true(within(pixel(rgba, SIZE, 48, 16), (255, 0, 0)))
  assert_true(within(pixel(rgba, SIZE, 48, 48), (0, 255, 0)))
  assert_true(within(pixel(rgba, SIZE, 16, 48), (0, 0, 255)))
  assert_true(within(pixel(rgba, SIZE, 16, 16), (255, 255, 255)))
}

///|
test "色标超过一个槽、位置不从 0 到 1、有硬边时逐段取色正确" {
  let many = Array::makei(41, i => {
    @scene.linear_color_stop(
      if i % 2 == 0 {
        @scene.rgb(0xF02010U)
      } else {
        @scene.rgb(0x1030F0U)
      },
      0.1 + Float::from_int(i) * 0.02,
    )
  })
  check_model(@scene.linear_gradient_stops(90.0, many), 160, 8) |> ignore
  let hard = [
    @scene.linear_color_stop(@scene.rgb(0xFF0000U), 0.25),
    @scene.linear_color_stop(@scene.rgb(0x00FF00U), 0.5),
    @scene.linear_color_stop(@scene.rgb(0x0000FFU), 0.5),
    @scene.linear_color_stop(@scene.rgb(0xFFFFFFU), 0.75),
  ]
  let rgba = check_model(@scene.linear_gradient_stops(90.0, hard), 160, 8)
  assert_true(within(pixel(rgba, 160, 79, 4), (4, 251, 0)))
  assert_true(within(pixel(rgba, 160, 80, 4), (2, 2, 255)))
  assert_true(within(pixel(rgba, 160, 5, 4), (255, 0, 0)))
}

///|
test "同样的两个色标走两条管线，画出来的差别不超过一个量化级" {
  let stops = [
    @scene.linear_color_stop(@scene.rgb(0x3366CCU), 0.1),
    @scene.linear_color_stop(@scene.rgb(0xFFCC00U).opacity(0.4), 0.9),
  ]
  for space in [@scene.ColorSpace::Srgb, Oklab] {
    let plain = @scene.linear_gradient_stops(60.0, stops).color_space(space)
    assert_true(plain is LinearGradient(_))
    let render = (insert : (@scene.Scene, @scene.Quad) -> Unit) => {
      let scene = @scene.Scene::new()
      insert(
        scene,
        @scene.Quad::new(
          @scene.Bounds::new(4.0, 6.0, 50.0, 30.0),
          background=plain,
          corner_radii=@scene.Corners::all(9.0),
          border_widths=@scene.Edges::all(2.0),
          border_color=@scene.rgb(0x102030U),
        ),
      )
      @gpu.render_offscreen(
        scene,
        @scene.Atlas::new(),
        @scene.rgb(0xFFFFFFU),
        64U,
        48U,
      )
    }
    let expected = render((scene, quad) => scene.insert_quad(quad))
    let actual = render((scene, quad) => {
      scene.insert_gradient_quad(quad, quad.bounds)
    })
    for i in 0..<expected.length() {
      assert_true((actual[i].to_int() - expected[i].to_int()).abs() <= 1)
    }
  }
}
