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
test "填充路径：按缩放系数放大，落在原点处，内部完全覆盖" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  cache.paint_path(
    square(),
    @vector.PathStyle::fill(),
    scene,
    atlas,
    10.0,
    20.0,
    2.0,
    Solid(@scene.rgb(0xFF0000U)),
  )
  let sprite = scene.sprites()[0]
  assert_eq(sprite.bounds, @scene.Bounds::new(10.0, 20.0, 20.0, 20.0))
  assert_eq(sprite.color, @scene.rgb(0xFF0000U))
  assert_eq(coverage(atlas, sprite.tile, 10, 10), 255)
}

///|
test "内容相同的路径只光栅化一次，重新构建也命中缓存" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let paint = (x : Float) => {
    cache.paint_path(
      square(),
      @vector.PathStyle::fill(),
      scene,
      atlas,
      x,
      0.0,
      2.0,
      Solid(@scene.rgb(0)),
    )
  }
  paint(0.0)
  let version = atlas.page_version(0)
  // 平移整数个像素、或者小数部分落在同一档：复用同一个图块
  paint(100.0)
  paint(0.95)
  assert_eq(atlas.page_version(0), version)
  let sprites = scene.sprites()
  assert_eq(sprites.length(), 3)
  assert_eq(sprites[1].tile, sprites[0].tile)
  assert_eq(sprites[1].bounds.x, 100.0)
  assert_eq(sprites[2].bounds.x, 1.0)
  // 小数部分落在另一档：重新光栅化
  paint(0.5)
  assert_true(atlas.page_version(0) != version)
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
  let sprite = scene.sprites()[0]
  assert_eq(sprite.bounds, @scene.Bounds::new(0.0, 8.0, 20.0, 4.0))
}

///|
test "圆：圆心覆盖、外接正方形的角不覆盖" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  cache.paint_path(
    @vector.Path::new().circle(10.0, 10.0, 10.0),
    @vector.PathStyle::fill(),
    scene,
    atlas,
    0.0,
    0.0,
    1.0,
    Solid(@scene.rgb(0)),
  )
  let tile = scene.sprites()[0].tile
  assert_eq(tile.width, 20)
  assert_eq(coverage(atlas, tile, 10, 10), 255)
  assert_eq(coverage(atlas, tile, 0, 0), 0)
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
test "渐变填充的路径画成路径精灵，位置、图块和纯色路径一致，不进单色精灵" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let paint = (background : @scene.Background) => {
    cache.paint_path(
      square(),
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
  assert_eq(scene.sprites().length(), 1)
  assert_eq(scene.path_sprites().length(), 1)
  let solid = scene.sprites()[0]
  let gradient = scene.path_sprites()[0]
  assert_eq(gradient.bounds, solid.bounds)
  assert_eq(gradient.tile, solid.tile)
  assert_eq(gradient.background, red_blue())
  // 同一条路径只光栅化一次：渐变和纯色共用图块
  assert_eq(atlas.page_version(0), 1)
  let kinds = scene.batches().iter().map(b => b.kind).to_array()
  assert_eq(kinds, [
    @scene.PrimitiveKind::MonochromeSprite(0),
    @scene.PrimitiveKind::PathSprite(0),
  ])
}

///|
test "渐变描边的路径：包围盒含描边宽度，渐变相对它计算" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let line = @vector.Path::new().move_to(0.0, 5.0).line_to(40.0, 5.0)
  cache.paint_path(
    line,
    @vector.PathStyle::stroke(4.0),
    scene,
    atlas,
    0.0,
    0.0,
    1.0,
    red_blue(),
  )
  let sprite = scene.path_sprites()[0]
  assert_true(sprite.bounds.height >= 4.0)
  assert_true(sprite.bounds.width >= 40.0)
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
test "渐变路径：渐变包围盒是几何的精确包围盒，按浮点原点和缩放换算，图块盒另算" {
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  cache.paint_path(
    square(),
    @vector.PathStyle::fill(),
    scene,
    atlas,
    10.25,
    20.75,
    2.0,
    red_blue(),
  )
  let sprite = scene.path_sprites()[0]
  assert_eq(
    sprite.gradient_bounds,
    @scene.Bounds::new(10.25, 20.75, 20.0, 20.0),
  )
  // 图块是整像素盒，包住几何
  assert_true(sprite.bounds.x <= 10.25 && sprite.bounds.y <= 20.75)
  assert_true(sprite.bounds.x + sprite.bounds.width >= 30.25)
  assert_true(sprite.bounds.y + sprite.bounds.height >= 40.75)
  assert_true(sprite.bounds != sprite.gradient_bounds)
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
test "放不进一页的路径切成小块画出来，拼起来和整张遮罩一致" {
  let path = @vector.Path::new()
    .move_to(0.0, 0.0)
    .line_to(150.0, 0.0)
    .line_to(0.0, 90.0)
    .close()
  let paint = (page_size : Int32, background : @scene.Background) => {
    let scene = @scene.Scene::new()
    let atlas = @scene.Atlas::new(page_size~)
    @vector.VectorCache::new().paint_path(
      path,
      @vector.PathStyle::fill(),
      scene,
      atlas,
      3.0,
      5.0,
      1.0,
      background,
    )
    (scene, atlas)
  }
  let (whole_scene, whole_atlas) = paint(256, Solid(@scene.rgb(0)))
  let whole = whole_scene
    .sprites()
    .iter()
    .map(s => (s.bounds, s.tile))
    .to_array()
  assert_eq(whole.length(), 1)
  let (scene, atlas) = paint(64, Solid(@scene.rgb(0)))
  let tiles = scene.sprites().iter().map(s => (s.bounds, s.tile)).to_array()
  // 右下一半是空的，不占图集
  assert_true(tiles.length() > 1 && tiles.length() < 12 * 7)
  for y in 0..<100 {
    for x in 0..<160 {
      assert_eq(covered(atlas, tiles, x, y), covered(whole_atlas, whole, x, y))
    }
  }
  // 渐变相对整条路径计算，不是相对每一块
  let (scene, _) = paint(64, red_blue())
  assert_eq(scene.path_sprites().length(), tiles.length())
  for sprite in scene.path_sprites() {
    assert_eq(sprite.gradient_bounds, @scene.Bounds::new(3.0, 5.0, 150.0, 90.0))
  }
}

///|
test "切开的块四周带着相邻的内容，缩放时取到的不是空隙" {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=64)
  @vector.VectorCache::new().paint_path(
    @vector.Path::from_svg("M0 0H100V20H0Z"),
    @vector.PathStyle::fill(),
    scene,
    atlas,
    0.0,
    0.0,
    1.0,
    Solid(@scene.rgb(0)),
  )
  let first = scene.sprites()[0].tile
  let second = scene.sprites()[1].tile
  assert_eq(coverage(atlas, first, first.width, 0), 255)
  assert_eq(coverage(atlas, second, -1, 0), 255)
  // 图形自己的边缘外面仍是 0
  assert_eq(coverage(atlas, first, 0, -1), 0)
  assert_eq(coverage(atlas, first, -1, 0), 0)
}

///|
test "放不进一页的 SVG 同样切块" {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=64)
  let half =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    #|<rect x="0" y="0" width="12" height="24" fill="#3366ff"/></svg>
  @vector.VectorCache::new().paint_svg(
    half,
    scene,
    atlas,
    @scene.Bounds::new(4.0, 6.0, 100.0, 100.0),
    @scene.rgb(0),
  )
  let tiles = scene.sprites().iter().map(s => (s.bounds, s.tile)).to_array()
  assert_eq(covered(atlas, tiles, 4 + 25, 6 + 50), 255)
  assert_eq(covered(atlas, tiles, 4 + 75, 6 + 50), 0)
}

///|
test "每帧都变的路径不会让图集一直变大，停下来以后照常命中缓存" {
  let cache = @vector.VectorCache::new()
  let atlas = @scene.Atlas::new(page_size=64)
  let scene = @scene.Scene::new()
  let paint = (width : Int32) => {
    scene.clear()
    cache.paint_path(
      @vector.Path::from_svg("M0 0H\{width}V30H0Z"),
      @vector.PathStyle::fill(),
      scene,
      atlas,
      0.0,
      0.0,
      1.0,
      red_blue(),
    )
    atlas.use_scene(scene)
    atlas.finish_frame()
  }
  for i in 0..<600 {
    paint(20 + i % 30)
    let tile = scene.path_sprites()[0].tile
    assert_eq(tile.width, 20 + i % 30)
    assert_eq(coverage(atlas, tile, tile.width - 1, 29), 255)
  }
  assert_true(atlas.page_count() <= 5)
  paint(40)
  let page = scene.path_sprites()[0].tile.page
  let version = atlas.page_version(page)
  for _ in 0..<5 {
    paint(40)
  }
  assert_eq(atlas.page_version(page), version)
}
