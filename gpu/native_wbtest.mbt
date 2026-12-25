///|
test "原生渲染与 wgpu 一致：多批次、图集同版换页、图片移除和零尺寸恢复" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(32U, 16U)
  defer renderer.release()
  let bg = @scene.rgb(0x102030U)
  let scene = @scene.Scene::new()
  let red = @scene.rgb(0xff0000U)
  let blue = @scene.rgb(0x0000ffU)
  let check = (atlas : @scene.Atlas, width : UInt32) => {
    renderer.draw(scene, atlas, bg)
    let actual = renderer.read_pixels()
    let expected = render_offscreen(scene, atlas, bg, width, 16U)
    assert_eq(actual.length(), expected.length())
    for i in 0..<expected.length() {
      assert_true((actual[i].to_int() - expected[i].to_int()).abs() <= 1)
    }
  }
  for coverage in [b'\xFF', b'\x60'] {
    let atlas = @scene.Atlas::new(page_size=16)
    scene.clear()
    let tile = atlas.insert(4, 4, Bytes::make(16, coverage)[:]).unwrap()
    let color = atlas.insert_color(1, 1, b"\x00\xFF\x00\x90"[:]).unwrap()
    let image = atlas.insert_image({
      width: 2,
      height: 1,
      levels: [b"\xFF\x00\x00\xFF\x00\x00\xFF\xFF", b"\x80\x00\x80\xFF"],
    })
    let bounds = @scene.Bounds::new(1.0, 1.0, 12.0, 12.0)
    scene.insert_shadow(@scene.Shadow::new(bounds, blue, blur_radius=1.0))
    scene.insert_quad(
      @scene.Quad::new(bounds, background=Solid(red.opacity(0.5))),
    )
    scene.insert_sprite(
      @scene.MonochromeSprite::new(
        @scene.Bounds::new(2.0, 2.0, 4.0, 4.0),
        blue,
        tile,
      ),
    )
    scene.insert_polychrome_sprite(
      @scene.PolychromeSprite::new(
        @scene.Bounds::new(5.0, 5.0, 1.0, 1.0),
        color,
      ),
    )
    scene.insert_path_sprite(
      @scene.PathSprite::new(
        @scene.Bounds::new(8.0, 8.0, 4.0, 4.0),
        bounds,
        @scene.linear_gradient(
          90.0,
          @scene.linear_color_stop(blue, 0.0),
          @scene.linear_color_stop(red, 1.0),
        ),
        tile,
      ),
    )
    scene.insert_image(
      @scene.ImageSprite::new(@scene.Bounds::new(14.0, 1.0, 8.0, 8.0), image),
    )
    renderer.resize(32U, 16U)
    check(atlas, 32U)
    for _ in 0..<4 {
      renderer.draw(scene, atlas, bg)
    }
    atlas.remove_image(image)
    let later = atlas.insert(4, 4, Bytes::make(16, b'\xA0')[:]).unwrap()
    scene.insert_sprite(
      @scene.MonochromeSprite::new(
        @scene.Bounds::new(14.0, 1.0, 4.0, 4.0),
        red,
        later,
      ),
    )
    renderer.resize(0U, 0U)
    renderer.draw(scene, atlas, bg)
    renderer.resize(24U, 16U)
    check(atlas, 24U)
  }
}

///|
test "原生渲染跨批次使用正确的起始实例，下一帧从零重新绘制" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(8U, 4U)
  defer renderer.release()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=16)
  let tile = atlas.insert(1, 1, b"\xFF"[:]).unwrap()
  let bg = @scene.rgb(0x000000U)
  let left = @scene.Bounds::new(0.0, 0.0, 4.0, 4.0)
  let right = @scene.Bounds::new(4.0, 0.0, 4.0, 4.0)
  scene.insert_quad(
    @scene.Quad::new(left, background=Solid(@scene.rgb(0xff0000U))),
  )
  scene.insert_sprite(
    @scene.MonochromeSprite::new(
      @scene.Bounds::new(1.0, 1.0, 1.0, 1.0),
      bg,
      tile,
    ),
  )
  scene.insert_quad(
    @scene.Quad::new(right, background=Solid(@scene.rgb(0x00ff00U))),
  )
  renderer.draw(scene, atlas, bg)
  let first = renderer.read_pixels()
  assert_eq(first[0:4], b"\xFF\x00\x00\xFF"[:])
  assert_eq(first[16:20], b"\x00\xFF\x00\xFF"[:])
  scene.clear()
  scene.insert_quad(
    @scene.Quad::new(left, background=Solid(@scene.rgb(0x0000ffU))),
  )
  renderer.draw(scene, atlas, bg)
  let next = renderer.read_pixels()
  assert_eq(next[0:4], b"\x00\x00\xFF\xFF"[:])
  assert_eq(next[16:20], b"\x00\x00\x00\xFF"[:])
}

///|
test "重放同一块玻璃时取当前帧，跨过第 64 个实例并在窗口缩放后恢复直绘" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(129U, 65U)
  defer renderer.release()
  let atlas = @scene.Atlas::new()
  let scene = @scene.Scene::new()
  let bounds = @scene.Bounds::new(0.0, 0.0, 129.0, 65.0)
  let mark = scene.mark()
  for _ in 0..<9 {
    scene.insert_backdrop_blur(bounds, 66.0)
  }
  let glass = scene.record_since(mark)
  for w in [129U, 103U, 129U] {
    renderer.resize(w, 65U)
    let bg = @scene.rgb(0U)
    scene.clear()
    let fill = if w == 129U {
      @scene.rgb(0xff0000U)
    } else {
      @scene.rgb(0x0000ffU)
    }
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(0.0, 0.0, 64.0, 65.0),
        background=Solid(fill),
      ),
    )
    scene.replay(glass)
    renderer.draw(scene, atlas, bg)
    let actual = renderer.read_pixels()
    let expected = render_offscreen(scene, atlas, bg, w, 65U)
    assert_eq(actual.length(), expected.length())
    let i = (32 * w.reinterpret_as_int() + 80) * 4
    let ch = if w == 129U { 0 } else { 2 }
    assert_true(actual[i + ch] > 30 && actual[i + ch] < 235)
    assert_eq(actual[i + 2 - ch], b'\x00')
    for j in 0..<actual.length() {
      assert_true((actual[j].to_int() - expected[j].to_int()).abs() <= 3)
    }
    scene.clear()
    renderer.draw(scene, atlas, bg)
    assert_eq(renderer.read_pixels()[i + ch], b'\x00')
  }
}

///|
test "非二次幂尺寸下开启背景模糊不改变区域外的单像素细节" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(960U, 65U)
  defer renderer.release()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=16)
  let bg = @scene.rgb(0xffffffU)
  for i in 0..<32 {
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(768.0 + Float::from_int(i) * 2.0, 3.0, 1.0, 53.0),
        background=Solid(@scene.rgb(0U)),
      ),
    )
  }
  renderer.draw(scene, atlas, bg)
  let plain = renderer.read_pixels()
  scene.insert_backdrop_blur(@scene.Bounds::new(0.0, 0.0, 780.0, 65.0), 3.0)
  renderer.draw(scene, atlas, bg)
  let glass = renderer.read_pixels()
  let inside = (32 * 960 + 774) * 4
  assert_true(glass[inside] > 80 && glass[inside] < 180)
  for y in 0..<65 {
    let start = (y * 960 + 780) * 4
    let end = (y + 1) * 960 * 4
    assert_eq(glass[start:end], plain[start:end])
  }
}

///|
test "原生和 wgpu 的连续角、阴影、交替矩阵及普通模糊跨批次一致" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(257U, 129U)
  defer renderer.release()
  let atlas = @scene.Atlas::new(page_size=16)
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0x648296U)
  let bounds = @scene.Bounds::new(12.0, 12.0, 232.0, 96.0)
  let corners = @scene.Corners::all(30.0)
  let matrix : @scene.ColorMatrix = {
    r: (1.39, -0.56, -0.11, 0.0, 0.30),
    g: (-0.32, 1.14, -0.11, 0.0, 0.30),
    b: (-0.32, -0.56, 1.59, 0.0, 0.30),
    a: (0.0, 0.0, 0.0, 1.0, 0.0),
  }
  scene.insert_shadow(
    @scene.Shadow::new(
      bounds,
      @scene.rgb(0U),
      corner_shape=Continuous,
      corner_radii=corners,
      blur_radius=4.0,
    ),
  )
  scene.insert_quad(
    @scene.Quad::new(
      bounds,
      background=Solid(bg),
      corner_shape=Continuous,
      corner_radii=corners,
    ),
  )
  let mark = scene.mark()
  scene.insert_backdrop_blur(
    bounds,
    30.0,
    corner_radii=corners,
    corner_shape=Continuous,
    color_matrix=matrix,
  )
  let effect = scene.record_since(mark)
  for i in 0..<2 {
    if i == 1 {
      scene.clear()
      scene.replay(effect)
      scene.insert_backdrop_blur(bounds, 3.0)
    }
    renderer.draw(scene, atlas, bg)
    let actual = renderer.read_pixels()
    let expected = render_offscreen(scene, atlas, bg, 257U, 129U)
    for j in 0..<actual.length() {
      if (actual[j].to_int() - expected[j].to_int()).abs() > 3 {
        fail("frame=\{i} channel=\{j} native=\{actual[j]} wgpu=\{expected[j]}")
      }
    }
    if i == 1 {
      assert_eq(actual[0:4], b"\x64\x82\x96\xff"[:])
      assert_true((actual[(64 * 257 + 128) * 4].to_int() - 50).abs() <= 1)
    } else {
      assert_true(actual[(110 * 257 + 128) * 4].to_int() < 90)
    }
  }
}

///|
test "51×31 开关整体半透明，28 像素白色滑块遮住灰色和绿色轨道" {
  let scene = @scene.Scene::new()
  let white = @scene.rgb(0xffffffU)
  let atlas = @scene.Atlas::new(page_size=16)
  for i, track in [@scene.rgba(0x78788052U), @scene.rgb(0x34c759U)] {
    let x = if i == 0 { 0.0F } else { 60.0F }
    let thumb = @scene.Bounds::new(
      if i == 0 {
        1.5
      } else {
        81.5
      },
      1.5,
      28.0,
      28.0,
    )
    let radii = @scene.Corners::all(14.0)
    scene.with_group_opacity(0.5, () => {
      scene.insert_quad(
        @scene.Quad::new(
          @scene.Bounds::new(x, 0.0, 51.0, 31.0),
          background=Solid(track),
          corner_radii=@scene.Corners::all(15.5),
        ),
      )
      scene.insert_shadow(
        @scene.Shadow::new(
          thumb,
          @scene.rgba(0x00000040U),
          corner_radii=radii,
          blur_radius=2.0,
        ),
      )
      scene.insert_quad(
        @scene.Quad::new(thumb, background=Solid(white), corner_radii=radii),
      )
    })
  }
  let check = (pixels : Bytes) => {
    for
      (x, expected) in [
        (15, [255, 255, 255]),
        (40, [233, 233, 235]),
        (70, [154, 227, 172]),
        (95, [255, 255, 255]),
      ] {
      let offset = (15 * 111 + x) * 4
      for c, value in expected {
        assert_true((pixels[offset + c].to_int() - value).abs() <= 1)
      }
      assert_eq(pixels[offset + 3], b'\xFF')
    }
  }
  check(render_offscreen(scene, atlas, white, 111U, 31U))
  if @host.MACOS || @host.WINDOWS {
    let renderer = @native_gpu.Renderer::offscreen(111U, 31U)
    defer renderer.release()
    renderer.draw(scene, atlas, white)
    check(renderer.read_pixels())
  }
}

///|
test "同透明度图层嵌套重放，组内背景变换和模糊只读取当前层" {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=16)
  let blue = @scene.rgb(0x0000ffU)
  let red = @scene.rgb(0xff0000U)
  let bounds = @scene.Bounds::new(2.0, 2.0, 28.0, 28.0)
  let mark = scene.mark()
  scene.with_group_opacity(0.5, () => {
    scene.with_group_opacity(0.5, () => {
      scene.insert_quad(@scene.Quad::new(bounds, background=Solid(red)))
      scene.insert_backdrop_blur(bounds, 1.0, color_matrix={
        r: (0.0, 1.0, 0.0, 0.0, 0.0),
        g: (1.0, 0.0, 0.0, 0.0, 0.0),
        b: (0.0, 0.0, 1.0, 0.0, 0.0),
        a: (0.0, 0.0, 0.0, 1.0, 0.0),
      })
    })
  })
  let group = scene.record_since(mark)
  scene.clear()
  scene.replay(group)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(4.0, 4.0, 4.0, 4.0),
      background=Solid(red),
    ),
  )
  let pixels = render_offscreen(scene, atlas, blue, 32U, 32U)
  let center = (16 * 32 + 16) * 4
  assert_eq(pixels[center], b'\x00')
  assert_true((pixels[center + 1].to_int() - 64).abs() <= 1)
  assert_true((pixels[center + 2].to_int() - 191).abs() <= 1)
  let front = (6 * 32 + 6) * 4
  assert_eq(pixels[front:front + 4], b"\xFF\x00\x00\xFF"[:])
  assert_eq(pixels[0:4], b"\x00\x00\xFF\xFF"[:])
  if @host.MACOS || @host.WINDOWS {
    let renderer = @native_gpu.Renderer::offscreen(32U, 32U)
    defer renderer.release()
    renderer.draw(scene, atlas, blue)
    let native = renderer.read_pixels()
    for i in 0..<pixels.length() {
      assert_true((native[i].to_int() - pixels[i].to_int()).abs() <= 2)
    }
  }
}

///|
test "玻璃移动光源使缓存失效，原生和 wgpu 高光及颜色一致" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(128U, 64U)
  defer renderer.release()
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  let bg = @scene.rgb(0U)
  for left in [true, false] {
    scene.clear()
    let glass : @scene.LiquidGlass = {
      refraction: 8,
      depth: 14,
      highlight: 1,
      light_x: if left {
        0.2
      } else {
        0.8
      },
      light_y: 0,
      tint: @scene.rgba(0xff000040U),
    }
    scene.insert_backdrop_blur(
      @scene.Bounds::new(8, 8, 112, 48),
      6,
      glass~,
      corner_radii=@scene.Corners::all(16),
    )
    renderer.draw(scene, atlas, bg)
    let pixels = renderer.read_pixels()
    let expected = render_offscreen(scene, atlas, bg, 128U, 64U)
    let l = pixels[(128 * 8 + 30) * 4 + 1].to_int()
    let r = pixels[(128 * 8 + 97) * 4 + 1].to_int()
    assert_true(if left { l > r + 70 } else { r > l + 70 })
    let mid = (128 * 32 + 64) * 4
    assert_true(pixels[mid].to_int() - pixels[mid + 1].to_int() > 50)
    for i in 0..<pixels.length() {
      assert_true((pixels[i].to_int() - expected[i].to_int()).abs() <= 3)
    }
  }
}

///|
test "原生和 wgpu 的单边边框、半像素边缘一致" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(64U, 32U)
  defer renderer.release()
  let bg = @scene.rgb(0xffffffU)
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  for i, radius in ([0.0, 6.0] : Array[Float]) {
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(Float::from_int(i) * 30.0 + 4.5, 4.5, 20.0, 20.0),
        border_color=@scene.rgb(0x808080U),
        border_widths={ top: 1.5, right: 0.0, bottom: 0.0, left: 1.0, },
        corner_radii=@scene.Corners::all(radius),
      ),
    )
  }
  renderer.draw(scene, atlas, bg)
  let actual = renderer.read_pixels()
  let expected = render_offscreen(scene, atlas, bg, 64U, 32U)
  assert_eq(actual.length(), expected.length())
  for i in 0..<expected.length() {
    assert_true((actual[i].to_int() - expected[i].to_int()).abs() <= 1)
  }
}

///|
test "出错后重建的渲染器从 CPU 图集重新上传字形、彩色字形和图片" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let atlas = @scene.Atlas::new(page_size=16)
  let scene = @scene.Scene::new()
  let blue = @scene.rgb(0x0000ffU)
  let background = @scene.rgb(0xffffffU)
  scene.insert_sprite(
    @scene.MonochromeSprite::new(
      @scene.Bounds::new(0.0, 0.0, 4.0, 4.0),
      blue,
      atlas.insert(4, 4, Bytes::make(16, b'\xFF')[:]).unwrap(),
    ),
  )
  scene.insert_polychrome_sprite(
    @scene.PolychromeSprite::new(
      @scene.Bounds::new(5.0, 0.0, 1.0, 1.0),
      atlas.insert_color(1, 1, b"\x00\xFF\x00\xFF"[:]).unwrap(),
    ),
  )
  let image = atlas.insert_image({
    width: 1,
    height: 1,
    levels: [b"\xFF\x00\x00\xFF"],
  })
  scene.insert_image(
    @scene.ImageSprite::new(@scene.Bounds::new(8.0, 0.0, 4.0, 4.0), image),
  )
  let slot = @recovery.Slot::new(
    clock=() => 0.0,
    release=(renderer : @native_gpu.Renderer) => renderer.release(),
    on_error=message => abort(message),
  )
  let frame = (failing : Bool) => {
    slot.acquire(() => @native_gpu.Renderer::offscreen(16U, 4U)) &&
    slot.present((renderer, recovering) => {
      draw_native(renderer, scene, atlas, background)
      check_native(renderer, recovering)
      if failing {
        raise SurfacePresentFailed(0x887A0005U)
      }
    })
  }
  let pixels = () => slot.attempt(renderer => renderer.read_pixels()).unwrap()
  assert_true(frame(false))
  let before = pixels()
  assert_eq(before[0:4], b"\x00\x00\xFF\xFF"[:])
  assert_eq(before[20:24], b"\x00\xFF\x00\xFF"[:])
  assert_eq(before[36:40], b"\xFF\x00\x00\xFF"[:])
  assert_false(frame(true))
  assert_false(slot.is_ready())
  assert_true(frame(false))
  assert_eq(pixels(), before)
  slot.release()
}

///|
#cfg(not(platform="windows"))
test "wgpu 设备丢失后，创建命令编码器会留下记录" {
  let instance = @wgpu.Instance::create()
  let adapter = instance.request_adapter_sync()
  let device = adapter.request_device_sync(instance)
  device.take_lost_reason() |> ignore
  device.create_command_encoder().release()
  assert_eq(device.take_lost_reason(), 0U)
  device.destroy()
  device.take_lost_reason() |> ignore
  device.create_command_encoder().release()
  assert_true(device.take_lost_reason() != 0U)
  device.release()
  adapter.release()
  instance.release()
}

///|
/// 在 (`x`, `y`) 起的 160 见方里画一条自相交的长折线，格子多到要重复图元头。
fn insert_scribble(
  scene : @scene.Scene,
  cache : @vector.VectorCache,
  atlas : @scene.Atlas,
  style : @vector.PathStyle,
  x : Float,
  y : Float,
  background : @scene.Background,
) -> Unit {
  let path = @vector.Path::new().move_to(80.0, 80.0)
  for i in 1..<60 {
    let px = Float::from_int(i * 67 % 160)
    let py = Float::from_int(i * 41 % 155)
    path.quad_to(py, px, px, py) |> ignore
  }
  cache.paint_path(path, style, scene, atlas, x, y, 1.0, background)
}

///|
test "原生和 wgpu 的矢量路径一致：描边、奇偶规则、渐变、旋转，和其他图元交替" {
  guard @host.MACOS || @host.WINDOWS else { return }
  let renderer = @native_gpu.Renderer::offscreen(480U, 320U)
  defer renderer.release()
  let atlas = @scene.Atlas::new(page_size=16)
  let cache = @vector.VectorCache::new()
  let scene = @scene.Scene::new()
  let bg = @scene.rgb(0x203040U)
  let red = @scene.linear_color_stop(@scene.rgb(0xFF2020U), 0.0)
  let blue = @scene.linear_color_stop(@scene.rgb(0x2040FFU), 1.0)
  let scribble = (style, x, y, background) => {
    insert_scribble(scene, cache, atlas, style, x, y, background)
  }
  for _ in 0..<2 {
    scene.clear()
    scribble(@vector.PathStyle::stroke(2.5), 0.25, 0.0, Solid(red.color))
    scribble(
      Fill(EvenOdd),
      160.5,
      0.75,
      @scene.linear_gradient(30.0, red, blue),
    )
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(150.0, 60.0, 30.0, 30.0),
        background=Solid(blue.color.opacity(0.5)),
      ),
    )
    scene.set_transform(
      @scene.Transform::rotate(0.4).then(
        @scene.Transform::translate(330.0, 120.0),
      ),
      @scene.unmasked,
    )
    scribble(
      Fill(NonZero),
      0.0,
      0.0,
      @scene.radial_gradient([
        red,
        @scene.linear_color_stop(@scene.rgb(0x20FF40U), 0.5),
        blue,
      ]),
    )
    assert_eq(scene.paths().length(), 3)
    renderer.draw(scene, atlas, bg)
    let actual = renderer.read_pixels()
    let expected = render_offscreen(scene, atlas, bg, 480U, 320U)
    assert_eq(actual.length(), expected.length())
    for i in 0..<actual.length() {
      if (actual[i].to_int() - expected[i].to_int()).abs() > 3 {
        fail(
          "(\{i / 4 % 480}, \{i / 1920}) 原生 \{actual[i]}，wgpu \{expected[i]}",
        )
      }
    }
  }
}
