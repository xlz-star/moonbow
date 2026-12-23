///|
fn pixel(
  rgba : Bytes,
  width : Int32,
  x : Int32,
  y : Int32,
) -> (Int32, Int32, Int32) {
  let i = (y * width + x) * 4
  (rgba[i].to_int(), rgba[i + 1].to_int(), rgba[i + 2].to_int())
}

///|
fn near(
  actual : (Int32, Int32, Int32),
  expected : (Int32, Int32, Int32),
) -> Bool {
  let (r, g, b) = actual
  let (er, eg, eb) = expected
  (r - er).abs() <= 1 && (g - eg).abs() <= 1 && (b - eb).abs() <= 1
}

///|
test "离屏渲染：颜色按 sRGB 原值输出，内容遮罩外不绘制，半透明在 sRGB 空间混合" {
  let scene = @scene.Scene::new()
  // 不透明橙色方块，右半边被遮罩裁掉
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(2.0, 2.0, 12.0, 12.0),
      background=Solid(@scene.rgb(0xFF8000U)),
      content_mask=@scene.ContentMask::new(
        @scene.Bounds::new(0.0, 0.0, 8.0, 32.0),
      ),
    ),
  )
  // 50% 白色叠在黑色上
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(16.0, 16.0, 16.0, 16.0),
      background=Solid(@scene.rgb(0x000000U)),
    ),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(16.0, 16.0, 16.0, 16.0),
      background=Solid(@scene.rgb(0xFFFFFFU).opacity(0.5)),
    ),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    @scene.Atlas::new(),
    @scene.rgb(0x102030U),
    32U,
    32U,
  )
  assert_eq(rgba.length(), 32 * 32 * 4)
  assert_true(near(pixel(rgba, 32, 0, 0), (0x10, 0x20, 0x30)))
  assert_true(near(pixel(rgba, 32, 5, 5), (0xFF, 0x80, 0x00)))
  assert_true(near(pixel(rgba, 32, 11, 5), (0x10, 0x20, 0x30)))
  assert_true(near(pixel(rgba, 32, 24, 24), (128, 128, 128)))
}

///|
test "背景模糊从裁剪外取样，变换后只写到圆角内，保留前景和透明度" {
  let scene = @scene.Scene::new()
  let white = @scene.rgb(0xffffffU)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 32.0, 64.0),
      background=Solid(white),
    ),
  )
  let bounds = @scene.Bounds::new(0.0, 0.0, 32.0, 48.0)
  scene.set_transform(
    @scene.Transform::translate(32.0, 8.0),
    @scene.ContentMask::new(@scene.Bounds::new(0.0, 0.0, 64.0, 46.0)),
  )
  scene.insert_backdrop_blur(bounds, 0.0)
  scene.insert_backdrop_blur(bounds, -1.0)
  scene.set_opacity(0.5)
  scene.insert_backdrop_blur(
    bounds,
    4.0,
    corner_radii=@scene.Corners::all(12.0),
    content_mask=@scene.ContentMask::new(
      @scene.Bounds::new(0.0, 0.0, 4.0, 48.0),
    ),
  )
  assert_eq(scene.backdrops().length(), 1)
  scene.set_opacity(1.0)
  scene.set_transform(@scene.Transform::identity(), @scene.unmasked)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(32.0, 24.0, 1.0, 1.0),
      background=Solid(@scene.rgb(0xff0000U)),
    ),
  )
  let pixels = @gpu.render_offscreen(
    scene,
    @scene.Atlas::new(),
    @scene.rgb(0U),
    64U,
    64U,
  )
  assert_eq(pixel(pixels, 64, 31, 32), (255, 255, 255))
  assert_true(near(pixel(pixels, 64, 32, 32), (57, 57, 57)))
  assert_eq(pixel(pixels, 64, 32, 8), (0, 0, 0))
  assert_eq(pixel(pixels, 64, 36, 32), (0, 0, 0))
  assert_eq(pixel(pixels, 64, 32, 46), (0, 0, 0))
  assert_eq(pixel(pixels, 64, 32, 24), (255, 0, 0))
}

///|
test "透明玻璃在圆角内折射裁剪外条纹，零模糊保留清晰前景" {
  let scene = @scene.Scene::new()
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(25, 0, 5, 64),
      background=Solid(@scene.rgb(0xff0000U)),
    ),
  )
  let glass : @scene.LiquidGlass = {
    refraction: 10,
    depth: 16,
    highlight: 0,
    light_x: 0,
    light_y: 0,
    tint: @scene.transparent,
  }
  scene.insert_backdrop_blur(
    @scene.Bounds::new(16, 12, 64, 40),
    0,
    corner_radii=@scene.Corners::all(20),
    glass~,
    content_mask=@scene.ContentMask::new(@scene.Bounds::new(16, 12, 4, 40)),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(17, 32, 1, 1),
      background=Solid(@scene.rgb(0x00ff00U)),
    ),
  )
  let pixels = @gpu.render_offscreen(
    scene,
    @scene.Atlas::new(),
    @scene.rgb(0U),
    96U,
    64U,
  )
  // 采样中心距圆心 sqrt(19.5² + 0.5²)，抗锯齿覆盖约 99.36%。
  assert_true(near(pixel(pixels, 96, 16, 32), (253, 0, 0)))
  assert_eq(pixel(pixels, 96, 18, 32), (255, 0, 0))
  assert_eq(pixel(pixels, 96, 17, 32), (0, 255, 0))
  assert_eq(pixel(pixels, 96, 16, 12), (0, 0, 0))
  assert_eq(pixel(pixels, 96, 20, 32), (0, 0, 0))
}

///|
test "背景高斯模糊在三倍屏的 18 和 22 逻辑像素处符合阶跃响应" {
  for sigma in [54, 66] {
    let scene = @scene.Scene::new()
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(0.0, 0.0, 256.0, 128.0),
        background=Solid(@scene.rgb(0xffffffU)),
      ),
    )
    scene.insert_backdrop_blur(
      @scene.Bounds::new(0.0, 0.0, 512.0, 128.0),
      Float::from_int(sigma),
    )
    let pixels = @gpu.render_offscreen(
      scene,
      @scene.Atlas::new(),
      @scene.rgb(0U),
      512U,
      128U,
    )
    for
      (x, expected) in [
        (0, 255),
        (255 - sigma, 215),
        (256, 127),
        (256 + sigma, 40),
        (256 + 2 * sigma, 6),
        (511, 0),
      ] {
      let actual = pixel(pixels, 512, x, 64).0
      assert_true(
        (actual - expected).abs() <= 4,
        msg="sigma=\{sigma} x=\{x} actual=\{actual}",
      )
    }
  }
}

///|
test "先变换非预乘颜色并截断，再缩小和卷积；零 sigma 仍应用矩阵" {
  let light : @scene.ColorMatrix = {
    r: (1.74, -0.40, -0.17, 0.0, 0.0),
    g: (-0.26, 1.60, -0.17, 0.0, 0.0),
    b: (-0.26, -0.40, 1.83, 0.0, 0.0),
    a: (0.0, 0.0, 0.0, 1.0, 0.0),
  }
  let dark : @scene.ColorMatrix = {
    r: (1.39, -0.56, -0.11, 0.0, 0.30),
    g: (-0.32, 1.14, -0.11, 0.0, 0.30),
    b: (-0.32, -0.56, 1.59, 0.0, 0.30),
    a: (0.0, 0.0, 0.0, 1.0, 0.0),
  }
  let atlas = @scene.Atlas::new(page_size=16)
  let scene = @scene.Scene::new()
  let bounds = @scene.Bounds::new(0.0, 0.0, 257.0, 65.0)
  let base = @scene.rgb(0x648296U)
  scene.insert_backdrop_blur(
    @scene.Bounds::new(0.0, 0.0, 80.0, 65.0),
    0.0,
    color_matrix=light,
  )
  scene.insert_backdrop_blur(
    @scene.Bounds::new(80.0, 0.0, 80.0, 65.0),
    0.0,
    color_matrix=dark,
  )
  let shifted : @scene.ColorMatrix = {
    r: (0.0, 0.0, 0.0, 0.0, 255.0),
    g: (0.0, 0.0, 0.0, 0.0, 10.0),
    b: (0.0, 0.0, 0.0, 0.0, 0.0),
    a: (0.0, 0.0, 0.0, 0.5, 0.0),
  }
  scene.insert_backdrop_blur(
    @scene.Bounds::new(160.0, 0.0, 80.0, 65.0),
    0.0,
    color_matrix=shifted,
  )
  let colors = @gpu.render_offscreen(scene, atlas, base, 257U, 65U)
  assert_true(near(pixel(colors, 257, 79, 31), (97, 157, 197)))
  assert_true(near(pixel(colors, 257, 80, 31), (50, 100, 134)))
  assert_true(near(pixel(colors, 257, 180, 31), (178, 70, 75)))
  assert_eq(pixel(colors, 257, 240, 31), (100, 130, 150))
  // 红蓝条纹经矩阵逐一截断后平均为 128。若先做线性采样，会得到约 200。
  for sigma in [3.0F, 30.0F] {
    scene.clear()
    for i in 0..<129 {
      scene.insert_quad(
        @scene.Quad::new(
          @scene.Bounds::new(Float::from_int(i * 2), 0.0, 1.0, 65.0),
          background=Solid(@scene.rgb(0xff0000U)),
        ),
      )
    }
    scene.insert_backdrop_blur(bounds, sigma, color_matrix=light)
    let pixels = @gpu.render_offscreen(
      scene,
      atlas,
      @scene.rgb(0x0000ffU),
      257U,
      65U,
    )
    let (r, g, b) = pixel(pixels, 257, 128, 32)
    assert_true(
      (r - 128).abs() <= 2 && g == 0 && (b - 128).abs() <= 2,
      msg="sigma=\{sigma}: \{r},\{g},\{b}",
    )
  }
}

///|
test "连续角按尺寸比弯曲，子树、边框与背景滤镜使用同一轮廓" {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=16)
  let black = @scene.rgb(0U)
  let white = @scene.rgb(0xffffffU)
  let corners = @scene.Corners::all(60.0)
  let bounds = @scene.Bounds::new(0.0, 0.0, 400.0, 160.0)
  let draw = () => @gpu.render_offscreen(scene, atlas, black, 400U, 160U)
  scene.insert_quad(
    @scene.Quad::new(bounds, background=Solid(white), corner_radii=corners),
  )
  let round = draw()
  scene.clear()
  scene.insert_quad(
    @scene.Quad::new(
      bounds,
      background=Solid(white),
      corner_radii=corners,
      corner_shape=Continuous,
    ),
  )
  let curve = draw()
  // (59.5, 0.5) 位于抗锯齿带内，圆弧距离约 -0.498，连续角距离约 0.430。
  assert_true(near(pixel(round, 400, 59, 0), (254, 254, 254)))
  assert_true(near(pixel(curve, 400, 59, 0), (18, 18, 18)))
  assert_eq(pixel(curve, 400, 59, 3), (255, 255, 255))
  assert_eq(pixel(curve, 400, 16, 16), (0, 0, 0))
  assert_eq(pixel(curve, 400, 18, 18), (255, 255, 255))
  scene.clear()
  let mask = @scene.ContentMask::new(
    bounds,
    corner_radii=corners,
    corner_shape=Continuous,
  )
  scene.insert_quad(
    @scene.Quad::new(bounds, background=Solid(white), content_mask=mask),
  )
  let clipped = draw()
  scene.clear()
  let invert : @scene.ColorMatrix = {
    r: (-1.0, 0.0, 0.0, 0.0, 255.0),
    g: (0.0, -1.0, 0.0, 0.0, 255.0),
    b: (0.0, 0.0, -1.0, 0.0, 255.0),
    a: (0.0, 0.0, 0.0, 1.0, 0.0),
  }
  scene.insert_backdrop_blur(
    bounds,
    30.0,
    corner_radii=corners,
    corner_shape=Continuous,
    color_matrix=invert,
  )
  let backdrop = draw()
  for i in 0..<curve.length() {
    assert_true((clipped[i].to_int() - curve[i].to_int()).abs() <= 1)
    assert_true((backdrop[i].to_int() - curve[i].to_int()).abs() <= 1)
  }
  scene.clear()
  scene.insert_quad(
    @scene.Quad::new(
      bounds,
      border_color=white,
      border_widths=@scene.Edges::all(4.0),
      corner_radii=corners,
      corner_shape=Continuous,
    ),
  )
  let border = draw()
  assert_true(near(pixel(border, 400, 59, 0), (18, 18, 18)))
  assert_true(near(pixel(border, 400, 59, 4), (222, 222, 222)))
  assert_eq(pixel(border, 400, 59, 8), (0, 0, 0))
}

///|
test "小数圆角边缘保留部分覆盖，直线为单像素，阴影直边按高斯衰减" {
  let scene = @scene.Scene::new()
  let white = @scene.rgb(0xffffffU)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(4.75, 4.75, 20.5, 20.5),
      background=Solid(white),
      corner_radii=@scene.Corners::all(5.0),
    ),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 30.25, 32.0, 1.0),
      background=Solid(white),
    ),
  )
  scene.insert_shadow(
    @scene.Shadow::new(
      @scene.Bounds::new(48.5, 12.5, 48.0, 48.0),
      white,
      blur_radius=4.0,
    ),
  )
  let pixels = @gpu.render_offscreen(
    scene,
    @scene.Atlas::new(),
    @scene.rgb(0U),
    112U,
    76U,
  )
  for x in [4, 25] {
    assert_true(near(pixel(pixels, 112, x, 15), (64, 64, 64)))
  }
  assert_eq(pixel(pixels, 112, 15, 30), (255, 255, 255))
  assert_eq(pixel(pixels, 112, 15, 31), (0, 0, 0))
  for (offset, expected) in [(0, 127), (4, 40), (8, 6)] {
    assert_true((pixel(pixels, 112, 72, 12 - offset).0 - expected).abs() <= 1)
    assert_true((pixel(pixels, 112, 48 - offset, 36).0 - expected).abs() <= 1)
  }
}

///|
/// 区域内与背景色不同的像素数。
fn ink(
  rgba : Bytes,
  width : Int32,
  x0 : Int32,
  x1 : Int32,
  y0 : Int32,
  y1 : Int32,
  background : (Int32, Int32, Int32),
) -> Int32 {
  let mut n = 0
  for y in y0..<y1 {
    for x in x0..<x1 {
      if !near(pixel(rgba, width, x, y), background) {
        n += 1
      }
    }
  }
  n
}

///|
test "离屏渲染文字：字形从图集取样绘制，内容遮罩外的字形不出现" {
  let text = @text.TextSystem::new()
  assert_true(text.load_system_fonts() > 0)
  let atlas = @scene.Atlas::new(page_size=256)
  let scene = @scene.Scene::new()
  let layout = text.layout(
    "Hello 你好 Hello 你好",
    @text.TextStyle::new(font_size=16.0),
  )
  // 左半边可见，右半边被遮罩裁掉
  text.paint(
    layout,
    scene,
    atlas,
    4.0,
    4.0,
    2.0,
    @scene.rgb(0x000000U),
    content_mask=@scene.ContentMask::new(
      @scene.Bounds::new(0.0, 0.0, 128.0, 64.0),
    ),
  )
  assert_true(atlas.page_count() == 1)
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0xFFFFFFU),
    256U,
    64U,
  )
  let white = (255, 255, 255)
  assert_true(ink(rgba, 256, 0, 128, 0, 64, white) > 100)
  assert_eq(ink(rgba, 256, 128, 256, 0, 64, white), 0)
}

///|
test "离屏渲染：圆角内容遮罩裁掉角上的像素，圆弧处按覆盖率抗锯齿" {
  let scene = @scene.Scene::new()
  let mask = @scene.ContentMask::new(
    @scene.Bounds::new(0.0, 0.0, 32.0, 32.0),
    corner_radii=@scene.Corners::all(12.0),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 32.0, 32.0),
      background=Solid(@scene.rgb(0xFF0000U)),
      content_mask=mask,
    ),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    @scene.Atlas::new(),
    @scene.rgb(0x000000U),
    32U,
    32U,
  )
  // 四个角在圆角外，保持背景色
  for corner in [(0, 0), (31, 0), (0, 31), (31, 31)] {
    assert_true(near(pixel(rgba, 32, corner.0, corner.1), (0, 0, 0)))
  }
  // 圆角内和边的中点被绘制
  assert_true(near(pixel(rgba, 32, 16, 16), (0xFF, 0, 0)))
  assert_true(near(pixel(rgba, 32, 0, 16), (0xFF, 0, 0)))
  assert_true(near(pixel(rgba, 32, 16, 0), (0xFF, 0, 0)))
  // 圆弧上的像素按覆盖率混合
  let (r, _, _) = pixel(rgba, 32, 3, 3)
  assert_true(r > 0 && r < 0xFF)
}

///|
test "离屏渲染：彩色精灵按非预乘 RGBA 原样混合，受内容遮罩限制" {
  let atlas = @scene.Atlas::new(page_size=64)
  // 2x1 图块：左边纯红不透明，右边 50% 透明的绿
  let tile = atlas
    .insert_color(2, 1, b"\xFF\x00\x00\xFF\x00\xFF\x00\x80"[:])
    .unwrap()
  let scene = @scene.Scene::new()
  scene.insert_polychrome_sprite(
    @scene.PolychromeSprite::new(@scene.Bounds::new(4.0, 4.0, 2.0, 1.0), tile),
  )
  // 同一图块再画一次，但遮罩只露出左边一个像素
  scene.insert_polychrome_sprite(
    @scene.PolychromeSprite::new(
      @scene.Bounds::new(4.0, 8.0, 2.0, 1.0),
      tile,
      content_mask=@scene.ContentMask::new(
        @scene.Bounds::new(0.0, 0.0, 5.0, 16.0),
      ),
    ),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0x000000U),
    16U,
    16U,
  )
  assert_true(near(pixel(rgba, 16, 4, 4), (0xFF, 0, 0)))
  assert_true(near(pixel(rgba, 16, 5, 4), (0, 0x80, 0)))
  assert_true(near(pixel(rgba, 16, 4, 8), (0xFF, 0, 0)))
  assert_true(near(pixel(rgba, 16, 5, 8), (0, 0, 0)))
}

///|
/// 由非预乘 RGBA8 像素构造图片数据（第 0 层预乘，mip 链按 2x2 平均生成）。
fn image_data(
  width : Int32,
  height : Int32,
  pixel : (Int32, Int32) -> (Int32, Int32, Int32, Int32),
) -> @scene.ImageData {
  let bytes = Bytes::makei(width * height * 4, i => {
    let (r, g, b, a) = pixel(i / 4 % width, i / 4 / width)
    [r, g, b, a][i % 4].to_byte()
  })
  @image.from_rgba(width, height, bytes) catch {
    _ => abort("构造图片失败")
  }
}

///|
test "图片：按 bounds 缩放采样，半透明边缘按预乘插值，不会出现暗边" {
  let atlas = @scene.Atlas::new()
  // 左半不透明红，右半全透明（颜色是黑，非预乘时会把边缘拉暗）
  let id = atlas.insert_image(
    image_data(2, 1, (x, _) => {
      if x == 0 {
        (255, 0, 0, 255)
      } else {
        (0, 0, 0, 0)
      }
    }),
  )
  let scene = @scene.Scene::new()
  scene.insert_image(
    @scene.ImageSprite::new(@scene.Bounds::new(0.0, 0.0, 32.0, 16.0), id),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0xFFFFFFU),
    32U,
    16U,
  )
  assert_true(near(pixel(rgba, 32, 2, 8), (255, 0, 0)))
  assert_true(near(pixel(rgba, 32, 30, 8), (255, 255, 255)))
  // 中间是红色按一半不透明度叠在白底上：红通道保持 255，绿蓝约一半
  let (r, g, b) = pixel(rgba, 32, 16, 8)
  assert_true(r >= 250, msg="红通道 \{r}：边缘被拉暗")
  assert_true(g > 60 && g < 200 && (g - b).abs() <= 2, msg="\{g} \{b}")
}

///|
test "图片：大幅缩小时按 mipmap 采样，细条纹平均成灰色" {
  let atlas = @scene.Atlas::new()
  // 64x64，2 px 宽的黑白竖条纹
  let id = atlas.insert_image(
    image_data(64, 64, (x, _) => {
      if x / 2 % 2 == 0 {
        (0, 0, 0, 255)
      } else {
        (255, 255, 255, 255)
      }
    }),
  )
  let scene = @scene.Scene::new()
  scene.insert_image(
    @scene.ImageSprite::new(@scene.Bounds::new(0.0, 0.0, 5.0, 5.0), id),
  )
  let rgba = @gpu.render_offscreen(scene, atlas, @scene.rgb(0xFF0000U), 5U, 5U)
  for y in 0..<5 {
    for x in 0..<5 {
      let (r, g, b) = pixel(rgba, 5, x, y)
      assert_true(
        (r - 128).abs() <= 16 && (g - r).abs() <= 2 && (b - r).abs() <= 2,
        msg="(\{x}, \{y}) = \{r} \{g} \{b}",
      )
    }
  }
}

///|
test "图片：受内容遮罩裁剪；引用已移除的图片时跳过，不影响其它图元" {
  let atlas = @scene.Atlas::new()
  let id = atlas.insert_image(image_data(1, 1, (_, _) => (0, 0, 255, 255)))
  let removed = atlas.insert_image(image_data(1, 1, (_, _) => (0, 255, 0, 255)))
  atlas.remove_image(removed)
  let scene = @scene.Scene::new()
  scene.insert_image(
    @scene.ImageSprite::new(
      @scene.Bounds::new(0.0, 0.0, 16.0, 16.0),
      id,
      content_mask=@scene.ContentMask::new(
        @scene.Bounds::new(0.0, 0.0, 8.0, 16.0),
      ),
    ),
  )
  scene.insert_image(
    @scene.ImageSprite::new(@scene.Bounds::new(16.0, 0.0, 16.0, 16.0), removed),
  )
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(24.0, 0.0, 8.0, 16.0),
      background=Solid(@scene.rgb(0xFF8000U)),
    ),
  )
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0xFFFFFFU),
    32U,
    16U,
  )
  assert_true(near(pixel(rgba, 32, 4, 8), (0, 0, 255)))
  assert_true(near(pixel(rgba, 32, 12, 8), (255, 255, 255)))
  assert_true(near(pixel(rgba, 32, 20, 8), (255, 255, 255)))
  assert_true(near(pixel(rgba, 32, 28, 8), (0xFF, 0x80, 0x00)))
}

///|
test "离屏渲染：场景不透明度乘在矩形、彩色精灵和图片上，和图元自身的相乘" {
  let atlas = @scene.Atlas::new(page_size=64)
  let tile = atlas.insert_color(1, 1, b"\xFF\x00\x00\xFF"[:]).unwrap()
  let id = atlas.insert_image(image_data(1, 1, (_, _) => (255, 0, 0, 255)))
  let scene = @scene.Scene::new()
  scene.set_opacity(0.5)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 0.0, 4.0, 4.0),
      background=Solid(@scene.rgb(0xFF0000U)),
    ),
  )
  scene.insert_polychrome_sprite(
    @scene.PolychromeSprite::new(@scene.Bounds::new(4.0, 0.0, 1.0, 1.0), tile),
  )
  scene.insert_image(
    @scene.ImageSprite::new(@scene.Bounds::new(8.0, 0.0, 4.0, 4.0), id),
  )
  scene.insert_image(
    @scene.ImageSprite::new(
      @scene.Bounds::new(12.0, 0.0, 4.0, 4.0),
      id,
      opacity=0.5,
    ),
  )
  // 不透明度为 0 时图元直接丢弃
  scene.set_opacity(0.0)
  scene.insert_quad(
    @scene.Quad::new(
      @scene.Bounds::new(0.0, 8.0, 4.0, 4.0),
      background=Solid(@scene.rgb(0x0000FFU)),
    ),
  )
  assert_eq(scene.quads().length(), 1)
  let rgba = @gpu.render_offscreen(
    scene,
    atlas,
    @scene.rgb(0xFFFFFFU),
    16U,
    16U,
  )
  // 红色按一半不透明度叠在白底上（sRGB 空间混合）
  assert_true(near(pixel(rgba, 16, 1, 1), (255, 128, 128)))
  assert_true(near(pixel(rgba, 16, 4, 0), (255, 128, 128)))
  assert_true(near(pixel(rgba, 16, 9, 1), (255, 128, 128)))
  assert_true(near(pixel(rgba, 16, 13, 1), (255, 191, 191)))
  assert_true(near(pixel(rgba, 16, 1, 9), (255, 255, 255)))
}

///|
test "离屏渲染：交替出现的背景和字形保留跨批遮挡和变换后的遮挡" {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new(page_size=32)
  let tile = atlas.insert(4, 4, Bytes::make(16, b'\xFF')).unwrap()
  let cell = (x : Float, y : Float) => {
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(x, y, 10.0, 10.0),
        background=Solid(@scene.rgb(0x0000FFU)),
      ),
    )
    scene.insert_sprite(
      @scene.MonochromeSprite::new(
        @scene.Bounds::new(x + 2.0, y + 2.0, 4.0, 4.0),
        @scene.rgb(0xFF0000U),
        tile,
      ),
    )
  }
  cell(0.0, 0.0)
  cell(12.0, 0.0)
  // 第三个矩形盖住第一批的一部分，不能只检查紧邻的第二批。
  cell(4.0, 0.0)
  scene.set_transform(@scene.Transform::translate(-12.0, 0.0), @scene.unmasked)
  cell(28.0, 0.0)
  let rgba = @gpu.render_offscreen(scene, atlas, @scene.rgb(0U), 32U, 12U)
  scene.set_transform(@scene.Transform::identity(), @scene.unmasked)
  // 多行合批后再回到第一行，背景仍应遮住前一行的字形。
  scene.clear()
  cell(0.0, 0.0)
  cell(12.0, 0.0)
  cell(0.0, 12.0)
  cell(12.0, 12.0)
  cell(4.0, 0.0)
  let rows = @gpu.render_offscreen(scene, atlas, @scene.rgb(0U), 24U, 24U)
  assert_true(near(pixel(rows, 24, 5, 3), (0, 0, 255)))
  assert_true(near(pixel(rows, 24, 7, 3), (255, 0, 0)))
  assert_true(near(pixel(rows, 24, 15, 15), (255, 0, 0)))
  assert_true(near(pixel(rgba, 32, 3, 3), (255, 0, 0)))
  assert_true(near(pixel(rgba, 32, 5, 3), (0, 0, 255)))
  assert_true(near(pixel(rgba, 32, 7, 3), (255, 0, 0)))
  assert_true(near(pixel(rgba, 32, 15, 3), (255, 0, 0)))
  assert_true(near(pixel(rgba, 32, 17, 3), (0, 0, 255)))
  assert_true(near(pixel(rgba, 32, 19, 3), (255, 0, 0)))
}

///|
test "边框：宽度为 0 的边不画线，透明底上的抗锯齿边缘不发黑" {
  let white = (255, 255, 255)
  let gray = @scene.rgb(0x808080U)
  let render = (quad : @scene.Quad) => {
    let scene = @scene.Scene::new()
    scene.insert_quad(quad)
    @gpu.render_offscreen(
      scene,
      @scene.Atlas::new(),
      @scene.rgb(0xffffffU),
      32U,
      32U,
    )
  }
  // 四边都落在半个像素上，只有上边有边框
  for shape in ([Circular, Continuous] : Array[@scene.CornerShape]) {
    for radius in ([0.0, 6.0] : Array[Float]) {
      let pixels = render(
        @scene.Quad::new(
          @scene.Bounds::new(4.5, 4.5, 20.0, 20.0),
          border_color=gray,
          border_widths={ ..@scene.Edges::all(0.0), top: 1.5, },
          corner_radii=@scene.Corners::all(radius),
          corner_shape=shape,
        ),
      )
      assert_true(near(pixel(pixels, 32, 14, 4), (192, 192, 192)))
      assert_true(near(pixel(pixels, 32, 14, 5), (128, 128, 128)))
      // 上边和它两端的圆角以下没有任何墨迹
      assert_eq(ink(pixels, 32, 0, 32, 14, 32, white), 0)
    }
  }
  // 1.5 像素宽：第二个像素覆盖一半，是边框色和底色的中间值
  let pixels = render(
    @scene.Quad::new(
      @scene.Bounds::new(4.0, 4.0, 20.0, 20.0),
      border_color=gray,
      border_widths=@scene.Edges::all(1.5),
    ),
  )
  for i, expected in [255, 128, 192, 255] {
    let want = (expected, expected, expected)
    assert_true(near(pixel(pixels, 32, 14, 3 + i), want))
    assert_true(near(pixel(pixels, 32, 3 + i, 14), want))
  }
}
