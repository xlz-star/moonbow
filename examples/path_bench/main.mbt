///|
/// 画矢量路径的 CPU 开销，从构造路径到写好实例数据：形状每帧都变（动态图表、手写），和形状
/// 不变只重画。逻辑尺寸乘 2 倍缩放。
///
/// 用法：`moon run examples/path_bench --target native --release`
fn main {
  let shapes : Array[(String, (Int32) -> @vector.Path, @vector.PathStyle)] = [
    ("折线 200 点", i => wave(200, 800.0, 240.0, i), stroke(2.0)),
    (
      "面积 200 点",
      i => {
        wave(200, 800.0, 240.0, i)
        .line_to(800.0, 240.0)
        .line_to(0.0, 240.0)
        .close()
      },
      @vector.PathStyle::fill(),
    ),
    ("饼图扇形", i => slice(120.0, i), @vector.PathStyle::fill()),
    ("手写 1000 点", i => scribble(1000, i), stroke(3.0)),
    ("小勾", i => check(i), stroke(2.0)),
  ]
  for shape in shapes {
    let (name, build, style) = shape
    let moving = measure(style, build)
    let still = measure(style, _ => build(0))
    println("\{name}：每帧都变 \{us(moving)}，不变 \{us(still)}")
  }
}

///|
fn stroke(width : Float) -> @vector.PathStyle {
  @vector.PathStyle::stroke(width)
}

///|
/// 每帧画一次的平均耗时（微秒），含构造路径。
fn measure(
  style : @vector.PathStyle,
  build : (Int32) -> @vector.Path,
) -> Double {
  let atlas = @scene.Atlas::new()
  let scene = @scene.Scene::new()
  let cache = @vector.VectorCache::new()
  let slots = @encode.PathSlots::new()
  let staging = @encode.InstanceData::new(4)
  let frame = (i : Int32) => {
    scene.clear()
    cache.paint_path(
      build(i),
      style,
      scene,
      atlas,
      10.0,
      10.0,
      2.0,
      Solid(@scene.rgb(0x3366FFU)),
    )
    slots.encode(staging, scene.paths()) |> ignore
    atlas.finish_frame()
  }
  for i in 0..<10 {
    frame(i)
  }
  let frames = 60
  let start = @bench.monotonic_clock_start()
  for i in 0..<frames {
    frame(i + 10)
  }
  @bench.monotonic_clock_end(start) / frames.to_double()
}

///|
fn wave(n : Int32, width : Float, height : Float, i : Int32) -> @vector.Path {
  let path = @vector.Path::new()
  let at = (k : Int32) => {
    let x = k.to_double() / (n - 1).to_double()
    let y = 0.5 +
      0.3 * @math.sin(x * 20.0 + i.to_double() * 0.1) +
      0.15 * @math.sin(x * 77.0 + i.to_double() * 0.3)
    (Float::from_double(x) * width, Float::from_double(y) * height)
  }
  for k in 0..<n {
    let (x, y) = at(k)
    (if k == 0 { path.move_to(x, y) } else { path.line_to(x, y) }) |> ignore
  }
  path
}

///|
fn slice(r : Float, i : Int32) -> @vector.Path {
  let angle = 1.0 + (i % 40).to_double() * 0.05
  let x = Float::from_double(@math.cos(angle)) * r + r
  let y = Float::from_double(@math.sin(angle)) * r + r
  @vector.Path::new()
  .move_to(r, r)
  .line_to(r * 2.0, r)
  .arc_to(r, r, 0.0, angle > 3.14159, true, x, y)
  .close()
}

///|
fn scribble(n : Int32, i : Int32) -> @vector.Path {
  let path = @vector.Path::new().move_to(500.0, 350.0)
  for k in 1..<(n / 2) {
    let at = (k : Double) => {
      let t = k * 0.13
      (
        Float::from_double(
          500.0 + 460.0 * @math.sin(t * 1.3 + i.to_double() * 0.01),
        ),
        Float::from_double(350.0 + 320.0 * @math.cos(t * 1.7)),
      )
    }
    let (cx, cy) = at(k.to_double() * 2.0 - 1.0)
    let (x, y) = at(k.to_double() * 2.0)
    path.quad_to(cx, cy, x, y) |> ignore
  }
  path
}

///|
fn check(i : Int32) -> @vector.Path {
  let d = Float::from_int(i % 50) * 0.02
  @vector.Path::new()
  .move_to(4.0, 11.0 + d)
  .line_to(9.0, 16.0)
  .line_to(17.0, 5.0)
}

///|
fn us(value : Double) -> String {
  "\{(value * 10.0).round() / 10.0} us"
}
