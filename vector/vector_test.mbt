///|
/// 图块内 (`x`, `y`) 处的覆盖率。
fn coverage(
  atlas : @scene.Atlas,
  tile : @scene.AtlasTile,
  x : Int32,
  y : Int32,
) -> Int32 {
  let size = atlas.page_size()
  atlas.page_pixels(tile.page)[(tile.y + y) * size + tile.x + x].to_int()
}

///|
fn square() -> @vector.Path {
  @vector.Path::new()
  .move_to(0.0, 0.0)
  .line_to(10.0, 0.0)
  .line_to(10.0, 10.0)
  .line_to(0.0, 10.0)
  .close()
}

///|
test "填充路径：按缩放系数放大，原点可以是小数" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  cache.paint_path(
    square(),
    @vector.PathStyle::fill(),
    scene,
    atlas,
    10.25,
    20.0,
    2.0,
    Solid(@scene.rgb(0xFF0000U)),
  )
  let path = scene.paths()[0]
  assert_eq(path.bounds(), @scene.Bounds::new(10.25, 20.0, 20.0, 20.0))
  assert_eq(path.background, Solid(@scene.rgb(0xFF0000U)))
}

///|
test "内容相同的路径只分格一次，重新构建、换位置和颜色也命中缓存" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let paint = (x : Float, scale : Float, background : @scene.Background) => {
    cache.paint_path(
      square(),
      @vector.PathStyle::fill(),
      scene,
      atlas,
      x,
      0.0,
      scale,
      background,
    )
  }
  paint(0.0, 2.0, Solid(@scene.rgb(0)))
  paint(100.3, 2.0, Solid(@scene.rgb(0xFF0000U)))
  paint(0.0, 2.0, red_blue())
  paint(0.0, 1.5, Solid(@scene.rgb(0)))
  let paths = scene.paths()
  assert_eq(paths.length(), 4)
  assert_eq(paths[1].mesh, paths[0].mesh)
  assert_eq(paths[2].mesh, paths[0].mesh)
  assert_true(paths[3].mesh != paths[0].mesh)
  // 连着画的路径合成一批，不占图集
  assert_eq(scene.batches().length(), 1)
  assert_eq(atlas.page_count(), 0)
}

///|
test "描边宽度随缩放放大，平端点不超出端点" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let line = @vector.Path::new().move_to(0.0, 5.0).line_to(10.0, 5.0)
  cache.paint_path(
    line,
    @vector.PathStyle::stroke(2.0, cap=Butt),
    scene,
    atlas,
    0.0,
    0.0,
    2.0,
    Solid(@scene.rgb(0)),
  )
  assert_eq(scene.paths()[0].bounds(), @scene.Bounds::new(0.0, 8.0, 20.0, 4.0))
}

///|
test "SVG 按目标尺寸渲染，取 alpha 作遮罩；透明或解析失败时什么也不画" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let half =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    #|<rect x="0" y="0" width="12" height="24" fill="#3366ff"/></svg>
  cache.paint_svg(
    half,
    scene,
    atlas,
    @scene.Bounds::new(4.0, 6.0, 48.0, 48.0),
    @scene.rgb(0x00FF00U),
  )
  let sprite = scene.sprites()[0]
  assert_eq(sprite.bounds, @scene.Bounds::new(4.0, 6.0, 48.0, 48.0))
  assert_eq(sprite.color, @scene.rgb(0x00FF00U))
  // 左半边是矩形，右半边透明
  assert_eq(coverage(atlas, sprite.tile, 10, 24), 255)
  assert_eq(coverage(atlas, sprite.tile, 40, 24), 0)
  let empty =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"></svg>
  cache.paint_svg(
    empty,
    scene,
    atlas,
    @scene.Bounds::new(0.0, 0.0, 24.0, 24.0),
    @scene.rgb(0),
  )
  cache.paint_svg(
    "not svg",
    scene,
    atlas,
    @scene.Bounds::new(0.0, 0.0, 24.0, 24.0),
    @scene.rgb(0),
  )
  assert_eq(scene.sprites().length(), 1)
}

///|
fn red_blue() -> @scene.Background {
  @scene.linear_gradient(
    90.0,
    @scene.linear_color_stop(@scene.rgb(0xFF0000U), 0.0),
    @scene.linear_color_stop(@scene.rgb(0x0000FFU), 1.0),
  )
}

///|
/// 一小块地方里来回走很多次，线段多到放不进实例缓冲。
fn dense() -> @vector.Path {
  let path = @vector.Path::new().move_to(0.0, 0.0)
  for i in 1..<600 {
    let x = Float::from_int(i * 7 % 13)
    let y = Float::from_int(i * 5 % 11)
    path.line_to(x, y) |> ignore
  }
  path
}

///|
test "线段太密的路径画成遮罩：纯色是单色精灵，渐变是路径精灵，位置和图块一致" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let paint = (background : @scene.Background) => {
    cache.paint_path(
      dense(),
      @vector.PathStyle::fill(),
      scene,
      atlas,
      10.0,
      20.0,
      2.0,
      background,
    )
  }
  paint(Solid(@scene.rgb(0xFF0000U)))
  paint(red_blue())
  assert_eq(scene.paths().length(), 0)
  assert_eq(scene.sprites().length(), 1)
  assert_eq(scene.path_sprites().length(), 1)
  let solid = scene.sprites()[0]
  let gradient = scene.path_sprites()[0]
  assert_eq(gradient.bounds, solid.bounds)
  assert_eq(gradient.tile, solid.tile)
  assert_eq(gradient.background, red_blue())
  assert_eq(
    gradient.gradient_bounds,
    @scene.Bounds::new(10.0, 20.0, 24.0, 20.0),
  )
  // 渐变和纯色共用图块，只光栅化一次
  assert_eq(atlas.page_version(0), 1)
}

///|
fn near_bounds(
  a : @scene.Bounds,
  x : Float,
  y : Float,
  w : Float,
  h : Float,
) -> Bool {
  (a.x - x).abs() < 0.001 &&
  (a.y - y).abs() < 0.001 &&
  (a.width - w).abs() < 0.001 &&
  (a.height - h).abs() < 0.001
}

///|
test "几何包围盒：直线段取端点，曲线取真正的极值而不是控制点，多条子路径取并集" {
  let fill = @vector.PathStyle::fill()
  assert_eq(
    square().geometry_bounds(fill),
    Some(@scene.Bounds::new(0.0, 0.0, 10.0, 10.0)),
  )
  // 二次曲线最深处是控制点高度的一半
  let arc = @vector.Path::new().move_to(0.0, 0.0).quad_to(10.0, 10.0, 20.0, 0.0)
  assert_true(
    near_bounds(arc.geometry_bounds(fill).unwrap(), 0.0, 0.0, 20.0, 5.0),
  )
  // 三次曲线：控制点 (0, 10)、(10, 10)，终点 (10, 0)，y 的极值在 t = 0.5，值 7.5
  let cubic = @vector.Path::new()
    .move_to(0.0, 0.0)
    .cubic_to(0.0, 10.0, 10.0, 10.0, 10.0, 0.0)
  assert_true(
    near_bounds(cubic.geometry_bounds(fill).unwrap(), 0.0, 0.0, 10.0, 7.5),
  )
  // 圆：外接正方形
  let circle = @vector.Path::new().circle(16.0, 16.0, 14.0)
  assert_true(
    near_bounds(circle.geometry_bounds(fill).unwrap(), 2.0, 2.0, 28.0, 28.0),
  )
  // 两条子路径
  let two = @vector.Path::new()
    .move_to(-5.0, 3.0)
    .line_to(0.0, 3.0)
    .line_to(0.0, 8.0)
    .close()
    .move_to(20.0, -4.0)
    .line_to(30.0, -4.0)
    .line_to(30.0, 0.0)
    .close()
  assert_eq(
    two.geometry_bounds(fill),
    Some(@scene.Bounds::new(-5.0, -4.0, 35.0, 12.0)),
  )
  // 没有线段的路径没有包围盒
  assert_true(@vector.Path::new().geometry_bounds(fill) is None)
  assert_true(
    @vector.Path::new().move_to(3.0, 4.0).geometry_bounds(fill) is None,
  )
}

///|
test "几何包围盒：描边的是描边轮廓，平头、方头、圆头的端点和线宽都算在内" {
  let line = @vector.Path::new().move_to(0.0, 0.0).line_to(10.0, 0.0)
  let stroke = (cap : @vector.LineCap) => {
    line.geometry_bounds(@vector.PathStyle::stroke(4.0, cap~)).unwrap()
  }
  assert_true(near_bounds(stroke(Butt), 0.0, -2.0, 10.0, 4.0))
  assert_true(near_bounds(stroke(Square), -2.0, -2.0, 14.0, 4.0))
  assert_true(near_bounds(stroke(Round), -2.0, -2.0, 14.0, 4.0))
}

///|
test "渐变路径：渐变包围盒是几何的精确包围盒，按浮点原点和缩放换算" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  cache.paint_path(
    square(),
    @vector.PathStyle::stroke(1.0, join=Miter),
    scene,
    atlas,
    10.25,
    20.75,
    2.0,
    red_blue(),
  )
  assert_eq(
    scene.paths()[0].gradient_bounds,
    @scene.Bounds::new(9.25, 19.75, 22.0, 22.0),
  )
}

///|
/// 把精灵拼回一整张遮罩，返回 (`x`, `y`) 处的覆盖率；没有精灵盖到时是 0，盖到两次时失败。
fn covered(
  atlas : @scene.Atlas,
  tiles : Array[(@scene.Bounds, @scene.AtlasTile)],
  x : Int32,
  y : Int32,
) -> Int32 raise {
  let mut value : Int32? = None
  for entry in tiles {
    let (b, tile) = entry
    let dx = x - b.x.to_int()
    let dy = y - b.y.to_int()
    if dx >= 0 && dy >= 0 && dx < tile.width && dy < tile.height {
      assert_true(value is None)
      value = Some(coverage(atlas, tile, dx, dy))
    }
  }
  value.unwrap_or(0)
}

///|
/// 在 (3, 5) 处画 `width` x `height` 的 SVG。
fn paint_svg(
  source : String,
  width : Float,
  height : Float,
  page_size : Int32,
) -> (@scene.Atlas, Array[(@scene.Bounds, @scene.AtlasTile)]) {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size~)
  @vector.VectorCache::new().paint_svg(
    source,
    scene,
    atlas,
    @scene.Bounds::new(3.0, 5.0, width, height),
    @scene.rgb(0),
  )
  (atlas, scene.sprites().iter().map(s => (s.bounds, s.tile)).to_array())
}

///|
test "放不进一页的图形切成小块画出来，拼起来和整张遮罩一致" {
  let triangle =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 150 90">
    #|<path d="M0 0H150L0 90Z"/></svg>
  let (whole_atlas, whole) = paint_svg(triangle, 150.0, 90.0, 256)
  assert_eq(whole.length(), 1)
  let (atlas, tiles) = paint_svg(triangle, 150.0, 90.0, 64)
  // 右下一半是空的，不占图集
  assert_true(tiles.length() > 1 && tiles.length() < 12 * 7)
  for y in 0..<100 {
    for x in 0..<160 {
      assert_eq(covered(atlas, tiles, x, y), covered(whole_atlas, whole, x, y))
    }
  }
}

///|
test "切开的块四周带着相邻的内容，缩放时取到的不是空隙" {
  let bar =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 20">
    #|<rect width="100" height="20"/></svg>
  let (atlas, tiles) = paint_svg(bar, 100.0, 20.0, 64)
  let first = tiles[0].1
  let second = tiles[1].1
  assert_eq(coverage(atlas, first, first.width, 0), 255)
  assert_eq(coverage(atlas, second, -1, 0), 255)
  // 图形自己的边缘外面仍是 0
  assert_eq(coverage(atlas, first, 0, -1), 0)
  assert_eq(coverage(atlas, first, -1, 0), 0)
}

///|
test "每帧都变的大 SVG 不会让图集一直变大，停下来以后照常命中缓存" {
  let cache = @vector.VectorCache::new()
  let atlas = @scene.Atlas::new(page_size=256)
  let scene = @scene.Scene::new()
  let bar =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1" preserveAspectRatio="none">
    #|<rect width="1" height="1"/></svg>
  // 宽超过 128，不算图标，放在可回收的页里
  let paint = (width : Int32) => {
    scene.clear()
    cache.paint_svg(
      bar,
      scene,
      atlas,
      @scene.Bounds::new(0.0, 0.0, Float::from_int(width), 30.0),
      @scene.rgb(0),
    )
    atlas.use_scene(scene)
    atlas.finish_frame()
  }
  for i in 0..<600 {
    paint(130 + i % 70)
    let tile = scene.sprites()[0].tile
    assert_eq(tile.width, 130 + i % 70)
    assert_eq(coverage(atlas, tile, tile.width / 2, 15), 255)
  }
  assert_true(atlas.page_count() <= 5)
  paint(240)
  let page = scene.sprites()[0].tile.page
  let version = atlas.page_version(page)
  for _ in 0..<5 {
    paint(240)
  }
  assert_eq(atlas.page_version(page), version)
}
