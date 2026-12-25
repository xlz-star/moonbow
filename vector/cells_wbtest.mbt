///|
/// 和着色器的 `area_right_of` 一样：像素左上角在 (`px`, `py`)，线段右边盖住的面积。
fn area_right_of(ax : Double, ay : Double, bx : Double, by : Double) -> Double {
  let y0 = ay.max(0.0).min(1.0)
  let y1 = by.max(0.0).min(1.0)
  guard y0 != y1 else { return 0.0 }
  // 切成细条，每条取中点
  let n = 64
  let mut sum = 0.0
  for i in 0..<n {
    let y = y0 + (y1 - y0) * (i.to_double() + 0.5) / n.to_double()
    let x = ax + (y - ay) * (bx - ax) / (by - ay)
    sum += (1.0 - x).max(0.0).min(1.0)
  }
  sum / n.to_double() * (y1 - y0)
}

///|
/// 像素 (`x`, `y`) 的覆盖率，0 到 255。没有格子盖住时是 0，盖住两次时失败。
fn coverage(mesh : @scene.PathMesh, x : Int32, y : Int32) -> Int32 raise {
  let px = x.to_double()
  let py = y.to_double()
  let mut found = -1
  for i in 0..<(mesh.offsets.length() - 1) {
    let at = mesh.offsets[i] * @scene.PATH_SLOT_FLOATS
    let v = (k : Int32) => mesh.slots[at + k].to_double()
    if px + 0.5 >= v(0) &&
      py + 0.5 >= v(1) &&
      px + 0.5 < v(0) + v(2) &&
      py + 0.5 < v(1) + v(3) {
      assert_eq(found, -1)
      found = at
    }
  }
  guard found >= 0 else { return 0 }
  let mut winding = mesh.slots[found + 30].to_double()
  let lines = mesh.slots[found + 29].to_int() % @scene.PATH_CUTS_UNIT
  let cuts = mesh.slots[found + 29].to_int() / @scene.PATH_CUTS_UNIT
  for i in 0..<(lines + cuts) {
    // 每个槽最后一个 vec4 是标记
    let at = found +
      (if i < 6 { i + 1 } else { 8 + (i - 6) / 7 * 8 + (i - 6) % 7 }) * 4
    if i >= lines {
      for k in [at, at + 2] {
        let below = (py + 1.0 - mesh.slots[k].to_double()).max(0.0).min(1.0)
        winding += below * mesh.slots[k + 1].to_double()
      }
      continue
    }
    winding += area_right_of(
      mesh.slots[at].to_double() - px,
      mesh.slots[at + 1].to_double() - py,
      mesh.slots[at + 2].to_double() - px,
      mesh.slots[at + 3].to_double() - py,
    )
  }
  let value = if mesh.even_odd {
    (winding - 2.0 * (0.5 * winding + 0.5).floor()).abs()
  } else {
    winding.abs().min(1.0)
  }
  (value * 255.0).round().to_int()
}

///|
/// 随机的折线图形，一半坐标正好在格子的边界上（格子边长 16，线段多取 1）。
fn random_shape(seed : UInt32) -> String {
  let mut state = seed * 2654435761U + 1U
  let next = (limit : Int32) => {
    state = state * 1664525U + 1013904223U
    ((state >> 16) % limit.reinterpret_as_uint()).reinterpret_as_int()
  }
  let coord = () => {
    let edge = next(6) * 16
    match next(6) {
      0 => edge.to_double()
      1 => edge.to_double() - 1.0
      2 => edge.to_double() + 1.0
      _ => next(800).to_double() / 10.0
    }
  }
  let out = StringBuilder()
  for i in 0..<(1 + next(2)) {
    for j in 0..<(3 + next(7)) {
      out.write_string(if j == 0 { "M" } else { "L" })
      out.write_string("\{coord()} \{coord()}")
    }
    if i == 0 {
      out.write_string("Z")
    }
  }
  out.to_string()
}

///|
test "分格后的覆盖率和光栅化器一致，线段擦过格子的角和边时也是" {
  let builder = CellBuilder::new()
  for seed in 0U..<120U {
    let data = random_shape(seed)
    let rule : FillRule = if seed % 2U == 0U { NonZero } else { EvenOdd }
    let mask : FixedArray[Int32] = FixedArray::make(100 * 100, 0)
    let (pixels, place) = @zeno.Mask(data)
      .style(zeno_style(Fill(rule)))
      .render()
    let width = place.width.reinterpret_as_int()
    for i, value in pixels {
      let x = i % width + place.left
      let y = i / width + place.top
      if x >= 0 && y >= 0 {
        mask[y * 100 + x] = value.to_int()
      }
    }
    let mesh = builder
      .build(data, Fill(rule), 1.0, { curve: 0, grid: 0, })
      .unwrap()
    for y in 0..<82 {
      for x in 0..<82 {
        let actual = coverage(mesh, x, y)
        if (actual - mask[y * 100 + x]).abs() > 4 {
          fail(
            "\{data} 在 (\{x}, \{y}) 处是 \{actual}，应为 \{mask[y * 100 + x]}",
          )
        }
      }
    }
  }
}

///|
test "整格都在路径里的格子合并成大矩形，不占线段" {
  let mesh = CellBuilder::new()
    .build("M0 0H320V320H0Z", Fill(NonZero), 1.0, { curve: 0, grid: 0, })
    .unwrap()
  let solid = []
  for i in 0..<(mesh.offsets.length() - 1) {
    let at = mesh.offsets[i] * @scene.PATH_SLOT_FLOATS
    if mesh.slots[at + 29] == 0.0 {
      solid.push(
        (
          mesh.slots[at],
          mesh.slots[at + 1],
          mesh.slots[at + 2],
          mesh.slots[at + 3],
        ),
      )
    }
  }
  // 贴着边的一圈格子有线段，中间 18 x 18 格合成一个
  assert_eq(solid, [(16.0, 16.0, 288.0, 288.0)])
}

///|
test "很大的路径放大格子，格子总数有上限；坐标不是数时不画" {
  let builder = CellBuilder::new()
  let detail : Detail = { curve: 0, grid: 0, }
  let mesh = builder
    .build("M0 0L900000 0L0 900000Z", Fill(NonZero), 1.0, detail)
    .unwrap()
  assert_true(mesh.offsets.length().to_double() <= MAX_CELLS)
  assert_true(mesh.cell > 16.0)
  assert_true(
    builder.build("M0 0L1e30 0L0 10Z", Fill(NonZero), 1.0, detail) is None,
  )
  // 只有一个点，没有面积
  assert_true(builder.build("M5 5", Fill(NonZero), 1.0, detail) is None)
}

///|
test "精细程度按 2 的幂次分档，放大过程中大多数帧不用重新分格" {
  let at = (s : Float) => Detail::of(@scene.Transform::scale(s, s))
  assert_true(at(1.0) == { curve: 0, grid: 0, })
  // 按压时略微缩小：不用重新分格
  assert_true(at(0.96) == at(1.0))
  assert_true(at(2.1) == at(3.9))
  assert_true(at(3.9) == { curve: 2, grid: -1, })
  assert_true(at(0.1) == { curve: 0, grid: 3, })
  // 旋转不改变大小
  assert_eq(Detail::of(@scene.Transform::rotate(1.0)).grid, 0)
}

///|
test "不再显示的路径会从缓存里清掉，正在显示的留着" {
  let cache = VectorCache::new()
  let atlas = @scene.Atlas::new()
  let scene = @scene.Scene::new()
  let paint = (data : String) => {
    cache.paint_path(
      Path::from_svg(data),
      Fill(NonZero),
      scene,
      atlas,
      0.0,
      0.0,
      1.0,
      Solid(@scene.rgb(0)),
    )
  }
  let still = "M0 0H50V50H0Z"
  let mut most = 0
  for i in 0..<400 {
    scene.clear()
    paint(still)
    // 每帧一条新的长折线
    let data = StringBuilder()
    data.write_string("M0 \{i}")
    for x in 1..<200 {
      data.write_string("L\{x * 8} \{x * 37 % 300}")
    }
    paint(data.to_string())
    atlas.finish_frame()
    most = most.max(cache.path_floats)
  }
  assert_true(most < PATH_FLOATS_FLOOR + 200000)
  assert_true(cache.paths.keys().any(key => key.data == still))
}
