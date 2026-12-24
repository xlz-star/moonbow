///|
fn card(x : Float) -> @scene.Bounds {
  @scene.Bounds::new(x, 0.0, 10.0, 10.0)
}

///|
test "同类图元连续插入合并为一批，交替插入按绘制顺序拆批" {
  let scene = @scene.Scene::new()
  scene.insert_shadow(@scene.Shadow::new(card(0.0), @scene.rgb(0)))
  scene.insert_quad(@scene.Quad::new(card(0.0)))
  scene.insert_quad(@scene.Quad::new(card(20.0)))
  scene.insert_shadow(@scene.Shadow::new(card(40.0), @scene.rgb(0)))
  scene.insert_shadow(@scene.Shadow::new(card(60.0), @scene.rgb(0)))
  scene.insert_quad(@scene.Quad::new(card(40.0)))
  assert_eq(scene.batches().to_owned(), [
    { kind: Shadow, start: 0, len: 1, },
    { kind: Quad, start: 0, len: 2, },
    { kind: Shadow, start: 1, len: 2, },
    { kind: Quad, start: 2, len: 1, },
  ])
  assert_eq(scene.quads().length(), 3)
  assert_eq(scene.shadows().length(), 3)
}

///|
test "空场景没有批次，clear 后重新从下标 0 开始" {
  let scene = @scene.Scene::new()
  assert_eq(scene.batches().length(), 0)
  scene.insert_quad(@scene.Quad::new(card(0.0)))
  scene.clear()
  assert_eq(scene.batches().length(), 0)
  scene.insert_quad(@scene.Quad::new(card(0.0)))
  assert_eq(scene.batches().to_owned(), [{ kind: Quad, start: 0, len: 1, }])
}

///|
test "被内容遮罩完全裁掉或尺寸为 0 的图元不进入场景" {
  let scene = @scene.Scene::new()
  let mask = @scene.ContentMask::new(
    @scene.Bounds::new(100.0, 100.0, 50.0, 50.0),
  )
  scene.insert_quad(@scene.Quad::new(card(0.0), content_mask=mask))
  scene.insert_quad(@scene.Quad::new(@scene.Bounds::new(0.0, 0.0, 0.0, 10.0)))
  // 阴影本体在遮罩外，但模糊范围（3 sigma = 120，右下角到 130）伸进了遮罩，需要保留
  scene.insert_shadow(
    @scene.Shadow::new(
      card(0.0),
      @scene.rgb(0),
      blur_radius=40.0,
      content_mask=mask,
    ),
  )
  // 模糊范围也够不到遮罩，丢弃
  scene.insert_shadow(
    @scene.Shadow::new(
      card(0.0),
      @scene.rgb(0),
      blur_radius=1.0,
      content_mask=mask,
    ),
  )
  assert_eq(scene.batches().to_owned(), [{ kind: Shadow, start: 0, len: 1, }])
}

///|
test "十六进制颜色解析" {
  assert_eq(@scene.rgb(0xFF8000U), { r: 1.0, g: 128.0 / 255.0, b: 0.0, a: 1.0, })
  assert_eq(@scene.rgba(0x00000080U).a, 128.0 / 255.0)
}

///|
test "矩形相交：部分重叠和不相交" {
  let a = @scene.Bounds::new(0.0, 0.0, 10.0, 10.0)
  assert_eq(a.intersect(@scene.Bounds::new(5.0, 5.0, 10.0, 10.0)), {
    x: 5.0,
    y: 5.0,
    width: 5.0,
    height: 5.0,
  })
  assert_true(a.intersect(@scene.Bounds::new(20.0, 0.0, 5.0, 5.0)).is_empty())
}

///|
test "内容遮罩相交：只有和交集的角重合的圆角才保留" {
  let card = @scene.ContentMask::new(
    @scene.Bounds::new(0.0, 0.0, 100.0, 100.0),
    corner_radii=@scene.Corners::all(12.0),
  )
  // 卡片里靠左上的直角区域：左上角与卡片重合，沿用卡片圆角；其余三个角在卡片内部
  let inner = @scene.ContentMask::new(@scene.Bounds::new(0.0, 0.0, 60.0, 40.0))
  assert_eq(card.intersect(inner).corner_radii, {
    top_left: 12.0,
    top_right: 0.0,
    bottom_right: 0.0,
    bottom_left: 0.0,
  })
  // 交换顺序结果相同；两个都重合时取较大的半径
  assert_eq(inner.intersect(card), card.intersect(inner))
  let smaller = @scene.ContentMask::new(
    @scene.Bounds::new(0.0, 0.0, 100.0, 100.0),
    corner_radii=@scene.Corners::all(4.0),
  )
  assert_eq(card.intersect(smaller).corner_radii, @scene.Corners::all(12.0))
  assert_eq(@scene.unmasked.intersect(card), card)
}

///|
fn red_quad(x : Float) -> @scene.Quad {
  @scene.Quad::new(
    @scene.Bounds::new(x, 0.0, 4.0, 4.0),
    background=Solid(@scene.rgb(0xFF0000U)),
  )
}

///|
test "录制和重放：按原顺序插回，并进同类批次，不再乘当前的不透明度" {
  let scene = @scene.Scene::new()
  scene.insert_quad(red_quad(0.0))
  let mark = scene.mark()
  // 第一个录下的矩形并进了录制前的那一批
  scene.set_opacity(0.5)
  scene.insert_quad(red_quad(10.0))
  scene.insert_shadow(
    @scene.Shadow::new(@scene.Bounds::new(0.0, 0.0, 4.0, 4.0), @scene.rgb(0)),
  )
  scene.insert_quad(red_quad(20.0))
  let recording = scene.record_since(mark)
  let replayed = @scene.Scene::new()
  replayed.set_opacity(0.5)
  replayed.insert_quad(red_quad(30.0))
  replayed.replay(recording)
  assert_eq(replayed.quads().length(), 3)
  assert_eq(replayed.quads()[1], scene.quads()[1])
  assert_eq(replayed.quads()[2], scene.quads()[2])
  assert_eq(
    replayed.quads()[1].background,
    Solid(@scene.rgb(0xFF0000U).opacity(0.5)),
  )
  assert_eq(replayed.shadows()[0], scene.shadows()[0])
  let kinds = replayed
    .batches()
    .iter()
    .map(b => (b.kind, b.start, b.len))
    .to_array()
  assert_eq(kinds, [
    (@scene.PrimitiveKind::Quad, 0, 2),
    (@scene.PrimitiveKind::Shadow, 0, 1),
    (@scene.PrimitiveKind::Quad, 2, 1),
  ])
}

///|
test "录制和重放：录制前没有图元、录制期间什么也没插入" {
  let scene = @scene.Scene::new()
  let empty = scene.record_since(scene.mark())
  scene.insert_quad(red_quad(0.0))
  let recording = scene.record_since(@scene.Scene::new().mark())
  let replayed = @scene.Scene::new()
  replayed.replay(empty)
  assert_eq(replayed.batches().length(), 0)
  replayed.replay(recording)
  assert_eq(replayed.quads().length(), 1)
  assert_eq(replayed.batches()[0].len, 1)
}

///|
test "圆角大于短边一半时按短边一半算：给 9999 得到胶囊或正圆，阴影和遮罩同样处理" {
  let scene = @scene.Scene::new()
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 40.0, 10.0),
      corner_radii=@scene.Corners::all(9999.0),
    ),
  )
  assert_eq(scene.quads()[0].corner_radii, @scene.Corners::all(5.0))
  scene.insert_shadow(
    @scene.Shadow::new(
      @scene.Bounds::new(0.0, 0.0, 10.0, 30.0),
      @scene.rgb(0),
      corner_radii={
        top_left: 2.0,
        top_right: 100.0,
        bottom_right: 5.0,
        bottom_left: 0.0,
      },
    ),
  )
  assert_eq(scene.shadows()[0].corner_radii, {
    top_left: 2.0,
    top_right: 5.0,
    bottom_right: 5.0,
    bottom_left: 0.0,
  })
  let mask = @scene.ContentMask::new(
    @scene.Bounds::new(0.0, 0.0, 20.0, 20.0),
    corner_radii=@scene.Corners::all(50.0),
  )
  assert_eq(mask.corner_radii, @scene.Corners::all(10.0))
}

///|
fn sample_gradient() -> @scene.Background {
  @scene.linear_gradient(
    135.0,
    @scene.linear_color_stop(@scene.rgb(0xFF0000U).opacity(0.8), 0.1),
    @scene.linear_color_stop(@scene.rgb(0x0000FFU), 0.9),
  ).color_space(Oklab)
}

///|
test "渐变：不透明度乘到两个色标的 alpha，角度、色标位置和颜色空间不变" {
  let scene = @scene.Scene::new()
  scene.set_opacity(0.5)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 10.0, 10.0),
      background=sample_gradient(),
    ),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 10.0, 10.0),
      background=Solid(@scene.rgb(0x00FF00U)),
    ),
  )
  assert_eq(
    scene.quads()[0].background,
    @scene.linear_gradient(
      135.0,
      @scene.linear_color_stop(@scene.rgb(0xFF0000U).opacity(0.4), 0.1),
      @scene.linear_color_stop(@scene.rgb(0x0000FFU).opacity(0.5), 0.9),
    ).color_space(Oklab),
  )
  assert_eq(
    scene.quads()[1].background,
    Solid(@scene.rgb(0x00FF00U).opacity(0.5)),
  )
}

///|
test "渐变：录制重放原样保留，已乘过的不透明度不再重复乘" {
  let scene = @scene.Scene::new()
  let mark = scene.mark()
  scene.set_opacity(0.5)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 10.0, 10.0),
      background=sample_gradient(),
    ),
  )
  let recording = scene.record_since(mark)
  let replayed = @scene.Scene::new()
  replayed.set_opacity(0.5)
  replayed.replay(recording)
  assert_eq(replayed.quads()[0], scene.quads()[0])
  assert_eq(replayed.quads()[0].background, sample_gradient().opacity(0.5))
}

///|
test "渐变：与纯色一样受内容遮罩裁掉，完全被裁掉的不插入" {
  let scene = @scene.Scene::new()
  let mask = @scene.ContentMask::new(@scene.Bounds::new(100.0, 100.0, 5.0, 5.0))
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 10.0, 10.0),
      background=sample_gradient(),
      content_mask=mask,
    ),
  )
  assert_eq(scene.quads().length(), 0)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(98.0, 98.0, 10.0, 10.0),
      background=sample_gradient(),
      content_mask=mask,
    ),
  )
  assert_eq(scene.quads().length(), 1)
  assert_eq(scene.quads()[0].content_mask, mask)
}

///|
test "背景：color_space 对纯色无效，opacity 乘所有颜色，is_transparent 要求所有颜色透明" {
  let solid : @scene.Background = Solid(@scene.rgb(0x112233U))
  assert_eq(solid.color_space(Oklab), solid)
  assert_eq(solid.opacity(0.5), Solid(@scene.rgb(0x112233U).opacity(0.5)))
  assert_false(solid.is_transparent())
  assert_true(@scene.Background::Solid(@scene.transparent).is_transparent())
  assert_true(
    @scene.Background::Solid(@scene.rgb(0x112233U).opacity(0.0)).is_transparent(),
  )
  let gradient = sample_gradient()
  assert_false(gradient.is_transparent())
  assert_false(
    @scene.linear_gradient(
      0.0,
      @scene.linear_color_stop(@scene.transparent, 0.0),
      @scene.linear_color_stop(@scene.rgb(1), 1.0),
    ).is_transparent(),
  )
  assert_true(gradient.opacity(0.0).is_transparent())
  assert_eq(
    @scene.linear_gradient(
      0.0,
      @scene.linear_color_stop(@scene.rgb(0), 0.0),
      @scene.linear_color_stop(@scene.rgb(1), 1.0),
    ),
    @scene.LinearGradient(
      angle=0.0,
      from=@scene.linear_color_stop(@scene.rgb(0), 0.0),
      to=@scene.linear_color_stop(@scene.rgb(1), 1.0),
      color_space=Srgb,
    ),
  )
}

///|
fn path_sprite(x : Float, page : Int32) -> @scene.PathSprite {
  @scene.PathSprite::new(
    @scene.Bounds::new(x, 0.0, 4.0, 4.0),
    @scene.Bounds::new(x + 0.25, 0.5, 3.5, 3.0),
    sample_gradient(),
    { page, x: 0, y: 0, width: 4, height: 4, },
  )
}

///|
test "路径精灵：背景乘上场景不透明度，批次按图集页分，不和单色精灵合批" {
  let scene = @scene.Scene::new()
  scene.insert_path_sprite(path_sprite(0.0, 0))
  scene.insert_path_sprite(path_sprite(10.0, 0))
  scene.insert_path_sprite(path_sprite(20.0, 1))
  scene.insert_sprite(
    @scene.MonochromeSprite::new(
      @scene.Bounds::new(0.0, 0.0, 4.0, 4.0),
      @scene.rgb(0),
      { page: 0, x: 0, y: 0, width: 4, height: 4, },
    ),
  )
  let kinds = scene
    .batches()
    .iter()
    .map(b => (b.kind, b.start, b.len))
    .to_array()
  assert_eq(kinds, [
    (@scene.PrimitiveKind::PathSprite(0), 0, 2),
    (@scene.PrimitiveKind::PathSprite(1), 2, 1),
    (@scene.PrimitiveKind::MonochromeSprite(0), 0, 1),
  ])
  scene.clear()
  assert_eq(scene.path_sprites().length(), 0)
  scene.set_opacity(0.5)
  scene.insert_path_sprite(path_sprite(0.0, 0))
  assert_eq(scene.path_sprites()[0].background, sample_gradient().opacity(0.5))
}

///|
test "路径精灵：被遮罩完全裁掉的丢弃，录制重放原样保留并保持和其它图元的顺序" {
  let scene = @scene.Scene::new()
  let mask = @scene.ContentMask::new(@scene.Bounds::new(100.0, 100.0, 5.0, 5.0))
  scene.insert_path_sprite({ ..path_sprite(0.0, 0), content_mask: mask, })
  assert_eq(scene.path_sprites().length(), 0)
  let mark = scene.mark()
  scene.set_opacity(0.5)
  scene.insert_path_sprite(path_sprite(0.0, 0))
  scene.insert_quad(red_quad(10.0))
  scene.insert_path_sprite(path_sprite(20.0, 0))
  let recording = scene.record_since(mark)
  let replayed = @scene.Scene::new()
  replayed.insert_path_sprite(path_sprite(30.0, 0))
  replayed.replay(recording)
  assert_eq(replayed.path_sprites().length(), 3)
  assert_eq(replayed.path_sprites()[1], scene.path_sprites()[0])
  assert_eq(replayed.path_sprites()[2], scene.path_sprites()[1])
  assert_eq(
    replayed.path_sprites()[1].background,
    sample_gradient().opacity(0.5),
  )
  let kinds = replayed
    .batches()
    .iter()
    .map(b => (b.kind, b.start, b.len))
    .to_array()
  assert_eq(kinds, [
    (@scene.PrimitiveKind::PathSprite(0), 0, 2),
    (@scene.PrimitiveKind::Quad, 0, 1),
    (@scene.PrimitiveKind::PathSprite(0), 2, 1),
  ])
}

///|
test "搬到另一个场景：多色渐变的矩形和路径连同渐变的框一起平移，原场景恢复原样" {
  let fill = @scene.linear_gradient_stops(90.0, [
    @scene.linear_color_stop(@scene.rgb(0xFF0000U), 0.0),
    @scene.linear_color_stop(@scene.rgb(0x00FF00U), 0.5),
    @scene.linear_color_stop(@scene.rgb(0x0000FFU), 1.0),
  ])
  let quad = @scene.Quad::new(
    @scene.Bounds::new(30.0, 40.0, 10.0, 10.0),
    background=fill,
  )
  let sprite = { ..path_sprite(30.0, 0), background: fill, }
  let window = @scene.Scene::new()
  window.insert_quad(quad)
  let mark = window.mark()
  window.insert_quad(quad)
  window.insert_path_sprite(sprite)
  let popup = @scene.Scene::new()
  window.move_since(mark, popup, -10.0, -20.0)
  assert_eq(window.gradient_quads().length(), 1)
  assert_eq(window.gradient_quads()[0].quad.bounds, quad.bounds)
  assert_eq(window.gradient_sprites().length(), 0)
  let moved = (b : @scene.Bounds) => {
    @scene.Bounds::new(b.x - 10.0, b.y - 20.0, b.width, b.height)
  }
  assert_eq(popup.gradient_quads()[0].quad.bounds, moved(quad.bounds))
  assert_eq(popup.gradient_quads()[0].gradient_bounds, moved(quad.bounds))
  assert_eq(popup.gradient_sprites()[0].bounds, moved(sprite.bounds))
  assert_eq(
    popup.gradient_sprites()[0].gradient_bounds,
    moved(sprite.gradient_bounds),
  )
}
