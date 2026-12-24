///|
fn rainbow(count : Int32, alpha : Float) -> Array[@scene.LinearColorStop] {
  Array::makei(count, i => {
    let k = Float::from_int(i) / Float::from_int(count - 1)
    @scene.linear_color_stop(
      {
        r: 0.5 + 0.5 * @math.cosf(k * 9.0),
        g: 0.5 + 0.5 * @math.cosf(k * 7.0 + 2.0),
        b: 0.5 + 0.5 * @math.cosf(k * 5.0 + 4.0),
        a: 1.0 - (1.0 - alpha) * k,
      },
      k,
    )
  })
}

///|
/// 三种形状、两种颜色空间、共用和不共用色标、跨过 64 个槽、和普通图元交替，带圆角、
/// 边框、变换、遮罩、半透明和图层。
fn gradient_scene(atlas : @scene.Atlas) -> @scene.Scene {
  let scene = @scene.Scene::new()
  let shared = rainbow(5, 0.6)
  let tile = atlas
    .insert(
      16,
      16,
      Bytes::makei(256, i => {
        let x = i % 16 - 8
        let y = i / 16 - 8
        (255 - (x * x + y * y) * 3).clamp(min=0, max=255).to_byte()
      })[:],
    )
    .unwrap()
  for i in 0..<120 {
    let x = Float::from_int(i % 15) * 17.0
    let y = Float::from_int(i / 15) * 17.0
    let bounds = @scene.Bounds::new(x + 0.5, y + 0.25, 15.0, 14.0)
    let stops = if i % 7 == 3 { rainbow(3 + i % 23, 1.0) } else { shared }
    let shape : @scene.Background = match i % 4 {
      0 => @scene.linear_gradient_stops(Float::from_int(i * 13), stops)
      1 => @scene.radial_gradient(stops, center_x=0.3)
      2 => @scene.radial_gradient(stops, radius=Circle(0.7))
      _ => @scene.sweep_gradient(stops, angle=Float::from_int(i * 7))
    }
    let background = if i % 5 == 0 { shape.color_space(Oklab) } else { shape }
    if i % 9 == 8 {
      scene.set_transform(
        @scene.Transform::translate(-x - 8.0, -y - 8.0)
        .then(@scene.Transform::rotate(0.4))
        .then(@scene.Transform::translate(x + 8.0, y + 8.0)),
        @scene.unmasked,
      )
    }
    scene.set_opacity(if i % 11 == 10 { 0.5 } else { 1.0 })
    if i % 3 == 2 {
      scene.insert_path_sprite(
        @scene.PathSprite::new(
          @scene.Bounds::new(x, y, 16.0, 16.0),
          bounds,
          background,
          tile,
        ),
      )
    } else {
      scene.insert_quad(
        @scene.Quad::new(
          bounds,
          background~,
          corner_radii=@scene.Corners::all(Float::from_int(i % 6)),
          corner_shape=if i % 2 == 0 { Continuous } else { Circular },
          border_widths=@scene.Edges::all(Float::from_int(i % 3)),
          border_color=@scene.rgba(0x203040A0U),
          content_mask=@scene.ContentMask::new(
            @scene.Bounds::new(x + 1.0, y, 14.0, 16.0),
            corner_radii=@scene.Corners::all(3.0),
          ),
        ),
      )
    }
    scene.set_transform(@scene.Transform::identity(), @scene.unmasked)
    if i % 10 == 9 {
      scene.insert_quad(
        @scene.Quad::new(
          @scene.Bounds::new(x + 4.0, y + 4.0, 6.0, 6.0),
          background=Solid(@scene.rgb(0xFFFFFFU)),
        ),
      )
    }
  }
  scene.set_opacity(1.0)
  scene.with_group_opacity(0.5, () => {
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(20.0, 20.0, 180.0, 60.0),
        background=@scene.radial_gradient(shared),
      ),
    )
  })
  scene
}

///|
test "原生和 wgpu 画的多色标、径向和扫描渐变每通道相差不超过 2" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(256U, 137U)
  defer renderer.release()
  let atlas = @scene.Atlas::new(page_size=64)
  let scene = gradient_scene(atlas)
  // 槽数超过一块，至少有一处补齐
  let plan = @encode.GradientPlan::new()
  plan.prepare(scene)
  assert_true(plan.quads.count() > 64)
  let bg = @scene.rgb(0x101418U)
  renderer.draw(scene, atlas, bg)
  let actual = renderer.read_pixels()
  let expected = render_offscreen(scene, atlas, bg, 256U, 137U)
  assert_eq(actual.length(), expected.length())
  let mut worst = 0
  for i in 0..<expected.length() {
    worst = worst.max((actual[i].to_int() - expected[i].to_int()).abs())
  }
  assert_true(worst <= 2)
}
