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
