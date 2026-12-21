///|
test "滑块移动和消失不改变玻璃背景，底色、遮挡和滤镜变化必须重画" {
  let scene = @scene.Scene::new()
  let red = @scene.rgb(0xff0000U)
  let blue = @scene.rgb(0x0000ffU)
  let cache = BackdropCache::new(red)
  let glass = @scene.Bounds::new(0.0, 0.0, 80.0, 40.0)
  fn frame(color : @scene.Rgba, sigma : Float, x : Float) {
    scene.clear()
    scene.insert_quad(@scene.Quad::new(glass, background=Solid(color)))
    scene.insert_backdrop_blur(glass, sigma)
    if x >= 0.0 {
      let thumb = @scene.Bounds::new(x, 2.0, 28.0, 28.0)
      scene.insert_quad(@scene.Quad::new(glass, background=Solid(red)))
      scene.insert_shadow(@scene.Shadow::new(thumb, blue, blur_radius=2.0))
      scene.insert_quad(@scene.Quad::new(thumb, background=Solid(blue)))
    }
  }

  frame(blue, 30.0, 1.5)
  assert_false(cache.update(scene, red))
  frame(blue, 30.0, 21.5)
  assert_true(cache.update(scene, red))
  frame(blue, 30.0, -1.0)
  assert_true(cache.update(scene, red))
  frame(red, 30.0, 1.5)
  assert_false(cache.update(scene, red))
  frame(red, 12.0, 1.5)
  assert_false(cache.update(scene, red))
  assert_false(cache.update(scene, blue))
  assert_true(cache.update(scene, blue))
}

///|
test "相同图元换序、透明组内的变化和第二块玻璃下的内容都会使缓存失效" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffffffU)
  let cache = BackdropCache::new(bg)
  let bounds = @scene.Bounds::new(0.0, 0.0, 16.0, 16.0)
  let quad = @scene.Quad::new(bounds, background=Solid(bg))
  let shadow = @scene.Shadow::new(bounds, @scene.rgb(0U), blur_radius=1.0)
  fn frame(above : Bool, opacity : Float, color : @scene.Rgba) {
    scene.clear()
    if !above {
      scene.insert_shadow(shadow)
    }
    scene.insert_quad(quad)
    if above {
      scene.insert_shadow(shadow)
    }
    scene.insert_backdrop_blur(bounds, 1.0)
    scene.with_group_opacity(opacity, () => {
      scene.insert_quad(@scene.Quad::new(bounds, background=Solid(color)))
      scene.insert_backdrop_blur(bounds, 2.0)
    })
  }

  frame(false, 0.5, bg)
  assert_false(cache.update(scene, bg))
  frame(true, 0.5, bg)
  assert_false(cache.update(scene, bg))
  frame(true, 0.25, bg)
  assert_false(cache.update(scene, bg))
  frame(true, 0.25, @scene.rgb(0U))
  assert_false(cache.update(scene, bg))
  scene.insert_quad(quad)
  assert_true(cache.update(scene, bg))
}

///|
test "仅完整覆盖根层的首个不透明矩形可以替代清屏" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0x2277ccU)
  let bounds = @scene.Bounds::new(0.0, 0.0, 80.0, 40.0)
  let base = @scene.Quad::new(bounds, background=Solid(bg))
  let clipped = @scene.ContentMask::new(
    @scene.Bounds::new(0.0, 0.25, 80.0, 40.0),
  )
  let round = @scene.Corners::all(8.0)
  scene.insert_quad(base)
  scene.insert_quad({ ..base, background: Solid(@scene.rgb(0xffffffU)), })
  assert_eq(root_fill(scene, 80U, 40U), Some(bg))
  assert_eq(root_fill(scene, 81U, 40U), None)
  for
    quad in [
      { ..base, background: Solid(bg.opacity(0.5)), },
      { ..base, content_mask: clipped, },
      { ..base, corner_radii: round, },
      { ..base, border_widths: @scene.Edges::all(1.0), },
      {
        ..base,
        content_mask: @scene.ContentMask::new(bounds, corner_radii=round),
      },
    ] {
    scene.clear()
    scene.insert_quad(quad)
    assert_eq(root_fill(scene, 80U, 40U), None)
  }
  scene.clear()
  scene.set_transform(@scene.Transform::identity(), clipped)
  scene.insert_quad(base)
  assert_eq(root_fill(scene, 80U, 40U), None)
  scene.clear()
  scene.set_transform(@scene.Transform::translate(1.0, 0.0), @scene.unmasked)
  scene.insert_quad(base)
  assert_eq(root_fill(scene, 80U, 40U), None)
  scene.clear()
  scene.with_group_opacity(0.5, () => scene.insert_quad(base))
  assert_eq(root_fill(scene, 80U, 40U), None)
}

///|
test "阴影遮挡必须同时位于不透明填充、局部遮罩、窗口剪裁内部" {
  let bounds = @scene.Bounds::new(-8.0, -4.0, 320.0, 160.0)
  let shadow = @scene.Shadow::new(bounds, @scene.rgb(0U), blur_radius=6.0)
  let white = @scene.rgb(0xffffffU)
  let base = @scene.Quad::new(
    bounds,
    background=Solid(white),
    corner_radii=@scene.Corners::all(30.0),
    corner_shape=Continuous,
  )
  let mask = @scene.ContentMask::new(
    @scene.Bounds::new(0.25, 4.5, 270.0, 150.0),
    corner_radii=@scene.Corners::all(24.0),
    corner_shape=Continuous,
  )
  let clip = @scene.ContentMask::new(
    @scene.Bounds::new(-6.0, 0.0, 290.0, 125.75),
    corner_radii=@scene.Corners::all(12.0),
  )
  assert_eq(shadow_cover(shadow, base, 280U, 150U), Some((8, 12, 280, 140)))
  assert_eq(
    shadow_cover(shadow, { ..base, content_mask: mask, clip, }, 280U, 150U),
    Some((14, 18, 257, 118)),
  )
  let shift = @scene.Transform::translate(1.0, 0.0)
  for
    quad in [
      { ..base, background: Solid(white.opacity(0.8)), },
      { ..base, border_widths: @scene.Edges::all(3.0), },
      { ..base, transform: shift, },
      { ..base, bounds: @scene.Bounds::new(200.0, 300.0, 200.0, 160.0), },
    ] {
    assert_eq(shadow_cover(shadow, quad, 280U, 150U), None)
  }
  assert_eq(
    shadow_cover({ ..shadow, transform: shift, }, base, 280U, 150U),
    None,
  )
}

///|
test "分段滑块重画覆盖新旧位置，独立底栏保留，增删图表线段不遗留像素" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffffffU)
  let cache = BackdropCache::new(bg)
  let plan = @encode.BlurPlan::new()
  fn frame(x : Float, points : Int32) {
    scene.clear()
    scene.insert_backdrop_blur(@scene.Bounds::new(5, 10, 290, 44), 3)
    for j in 0..<points {
      scene.set_transform(
        @scene.Transform::rotate(0.5).then(
          @scene.Transform::translate(20 + Float::from_int(j) * 8, 110),
        ),
        @scene.unmasked,
      )
      scene.insert_quad(
        @scene.Quad::new(
          @scene.Bounds::new(0, 0, 8, 2),
          background=Solid(@scene.rgb(0U)),
        ),
      )
    }
    scene.set_transform(@scene.Transform::identity(), @scene.unmasked)
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(x, 14, 60, 36),
        background=Solid(@scene.rgb(0x123456U)),
      ),
    )
    scene.insert_backdrop_blur(@scene.Bounds::new(5, 400, 290, 56), 8)
    cache.update(scene, bg) |> ignore
    plan.prepare(scene, 300U, 500U)
    cache.prepare(plan, false) |> ignore
  }
  frame(8, 6)
  frame(112, 6)
  assert_true(cache.damage.contains(9, 20) && cache.damage.contains(171, 20))
  assert_false(cache.damage.contains(20, 110))
  assert_false(cache.damage.contains(100, 420))
  frame(112, 29)
  assert_true(cache.damage.contains(250, 112))
  frame(112, 6)
  assert_true(cache.damage.contains(250, 112))
  assert_false(cache.damage.contains(100, 420))
}

///|
test "相邻清屏色玻璃可共用一像素，叠在其上的透明玻璃和颜色矩阵仍读取真实背景" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffeeeeU)
  let cache = BackdropCache::new(bg)
  let plan = @encode.BlurPlan::new()
  let glass : @scene.LiquidGlass = {
    refraction: 10,
    depth: 14,
    highlight: 0.7,
    light_x: 0.35,
    light_y: 0,
    tint: bg.opacity(0.3),
  }
  for y in [5.0F, 120.0F, 235.0F] {
    scene.insert_backdrop_blur(@scene.Bounds::new(0, y, 150, 50), 0, glass~)
  }
  scene.insert_backdrop_blur(@scene.Bounds::new(10, 242, 66, 34), 0, glass~)
  scene.insert_backdrop_blur(@scene.Bounds::new(5, 375, 50, 40), 0, color_matrix={
    r: (0, 1, 0, 0, 0),
    g: (1, 0, 0, 0, 0),
    b: (0, 0, 1, 0, 0),
    a: (0, 0, 0, 1, 0),
  })
  cache.update(scene, bg) |> ignore
  plan.prepare(scene, 200U, 450U)
  cache.prepare(plan, false) |> ignore
  assert_eq(cache.copy_batch(plan, 0, 5), 3)
  assert_true(
    cache.samples[3].copy is Some(rect) && rect.width > 66 && rect.height > 34,
  )
  assert_eq(cache.samples[4].copy, None)
}

///|
test "外侧条纹变化经连续重叠滤镜传递，不能读取上一帧留在根附件上的前景" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffffffU)
  let cache = BackdropCache::new(bg)
  let plan = @encode.BlurPlan::new()
  for color in [@scene.rgb(0xff0000U), @scene.rgb(0x00ff00U)] {
    scene.clear()
    scene.insert_quad(
      @scene.Quad::new(@scene.Bounds::new(6, 20, 5, 8), background=Solid(color)),
    )
    for x in [16.0F, 55.0F, 94.0F, 260.0F] {
      scene.insert_backdrop_blur(@scene.Bounds::new(x, 15, 36, 30), 4, glass={
        refraction: 4,
        depth: 6,
        highlight: 0.5,
        light_x: 1,
        light_y: 0,
        tint: bg.opacity(0.2),
      })
    }
    cache.update(scene, bg) |> ignore
    plan.prepare(scene, 300U, 100U)
    cache.prepare(plan, false) |> ignore
  }
  assert_true(cache.damage.contains(142, 32))
  assert_false(cache.damage.contains(280, 32))
  assert_true(plan.offsets[3] > plan.offsets[2])
  assert_eq(plan.offsets[4], plan.offsets[3])
}

///|
test "条纹移出玻璃后重画扩散的模糊，纯色背景上的前景再移动只清局部" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffffffU)
  let cache = BackdropCache::new(bg)
  let plan = @encode.BlurPlan::new()
  fn frame(x : Float, thumb : Float) {
    scene.clear()
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(x, 20, 4, 30),
        background=Solid(@scene.rgb(0U)),
      ),
    )
    scene.insert_backdrop_blur(@scene.Bounds::new(30, 10, 180, 50), 6)
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(thumb, 20, 10, 20),
        background=Solid(@scene.rgb(0xff0000U)),
      ),
    )
    scene.insert_backdrop_blur(@scene.Bounds::new(0, 160, 300, 40), 3)
    cache.update(scene, bg) |> ignore
    plan.prepare(scene, 300U, 200U)
    cache.prepare(plan, false) |> ignore
  }
  frame(80, 150)
  frame(260, 150)
  assert_true(cache.damage.contains(72, 32))
  assert_false(cache.damage.contains(50, 180))
  frame(260, 164)
  assert_false(cache.damage.contains(72, 32))
  assert_true(
    cache.samples[0].copy is Some(r) && cache.damage.contains(r.x, r.y),
  )
}

///|
test "统计数字进位和图集换页只重画变化字形，日志文字在底栏下才触发底栏重采样" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffffffU)
  let cache = BackdropCache::new(bg)
  let plan = @encode.BlurPlan::new()
  fn glyph(x : Float, y : Float, tile : Int32, page : Int32) {
    scene.insert_sprite(
      @scene.MonochromeSprite::new(
        @scene.Bounds::new(x, y, 10, 16),
        @scene.rgb(0U),
        { page, x: tile * 12, y: 0, width: 10, height: 16, },
      ),
    )
  }
  fn frame(digits : Array[Int32], page : Int32, row : Int32) {
    scene.clear()
    scene.insert_backdrop_blur(@scene.Bounds::new(0, 10, 300, 30), 4)
    glyph(12, 75, 1, 0)
    for i, d in digits {
      glyph(100 + Float::from_int(i) * 12, 75, d, page)
    }
    glyph(180, 75, 0, 0)
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(0, 120, 300, 160),
        background=Solid(bg),
      ),
    )
    glyph(12, 360, 7, 0)
    glyph(20, 426, row, 0)
    scene.insert_backdrop_blur(@scene.Bounds::new(0, 420, 300, 56), 5)
    cache.update(scene, bg) |> ignore
    plan.prepare(scene, 300U, 500U)
    cache.prepare(plan, false) |> ignore
  }
  frame([2], 0, 1)
  for
    (digits, page, x) in [
      ([3, 4], 0, 116.0F),
      ([3, 5], 0, 116.0F),
      ([2], 1, 116.0F),
      ([2], 0, 104.0F),
    ] {
    frame(digits, page, 1)
    assert_true(cache.damage.contains(x, 80))
    assert_false(cache.damage.contains(32, 180))
    assert_false(cache.damage.contains(12, 360))
    assert_eq(plan.offsets[2], 0)
  }
  frame([2], 0, 2)
  assert_false(cache.damage.contains(32, 180))
  assert_true(cache.damage.contains(280, 460))
  assert_eq(plan.offsets[1], 0)
  assert_true(plan.offsets[2] > 0)
}

///|
test "相同半透明图元连续增删时不漏掉重复混合，也不重画独立底栏" {
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0xffffffU)
  let cache = BackdropCache::new(bg)
  let plan = @encode.BlurPlan::new()
  let quad = @scene.Quad::new(
    @scene.Bounds::new(13, 20, 8, 10),
    background=Solid(@scene.rgba(0xff000080U)),
  )
  for count in [1, 2, 1] {
    scene.clear()
    for _ in 0..<count {
      scene.insert_quad(quad)
    }
    scene.insert_backdrop_blur(@scene.Bounds::new(5, 100, 240, 40), 3)
    cache.update(scene, bg) |> ignore
    plan.prepare(scene, 250U, 160U)
    cache.prepare(plan, false) |> ignore
    assert_true(cache.damage.contains(16, 25))
    if count == 2 {
      assert_false(cache.damage.contains(12, 115))
    }
  }
}
