// 每个图元实例末尾都跟着变换（2 个 vec4）和变换后的裁剪（2 个 vec4），见
// `write_placement`。

///|
/// 单个 Quad 实例在 storage buffer 中的字节数：13 个 vec4<f32>。
pub const QUAD_STRIDE : Int32 = 208

///|
/// 单个 Shadow 实例在 storage buffer 中的字节数：10 个 vec4<f32>。
pub const SHADOW_STRIDE : Int32 = 160

///|
/// 单个精灵实例在 storage buffer 中的字节数：9 个 vec4<f32>。
pub const SPRITE_STRIDE : Int32 = 144

///|
/// 单个路径精灵实例在 storage buffer 中的字节数：12 个 vec4<f32>。
pub const PATH_SPRITE_STRIDE : Int32 = 192

///|
/// 单个彩色精灵实例在 storage buffer 中的字节数：9 个 vec4<f32>。
pub const POLY_SPRITE_STRIDE : Int32 = 144

///|
/// 单个图片实例在 storage buffer 中的字节数：8 个 vec4<f32>。
pub const IMAGE_STRIDE : Int32 = 128

///|
/// WGSL 的实例数据由连续的 vec4<f32> 组成。在原生小端平台上直接填浮点数组，
/// 每类图元只在开始时检查一次容量，上传时借用已经写好的部分。
pub struct InstanceData {
  mut data : FixedArray[Float]
  mut pos : Int32
}

///|
/// 创建可容纳 `capacity` 个浮点数的暂存区。
pub fn InstanceData::new(capacity : Int32) -> InstanceData {
  { data: FixedArray::make(capacity, 0.0), pos: 0, }
}

///|
/// 为 `count` 个每个 `stride` 字节的实例腾出空间并把写入位置归零。
pub fn InstanceData::reset(
  self : InstanceData,
  count : Int32,
  stride : Int32,
) -> Unit {
  let required = count * (stride / 4)
  if required > self.data.length() {
    self.data = FixedArray::make(required.max(self.data.length() * 2), 0.0)
  }
  self.pos = 0
}

///|
pub fn write_vec4(
  out : InstanceData,
  x : Float,
  y : Float,
  z : Float,
  w : Float,
) -> Unit {
  let p = out.pos
  let data = out.data
  data[p] = x
  data[p + 1] = y
  data[p + 2] = z
  data[p + 3] = w
  out.pos = p + 4
}

///|
fn write_bounds(out : InstanceData, b : @scene.Bounds) -> Unit {
  write_vec4(out, b.x, b.y, b.width, b.height)
}

///|
fn write_color(out : InstanceData, c : @scene.Rgba) -> Unit {
  write_vec4(out, c.r, c.g, c.b, c.a)
}

///|
fn write_mask(out : InstanceData, m : @scene.ContentMask) -> Unit {
  write_bounds(out, m.bounds)
  let c = m.corner_radii
  let bits = m.continuous_corners
  if bits == 0 {
    write_corners(out, c)
  } else {
    write_vec4(
      out,
      if (bits & 1) != 0 {
        -c.top_left
      } else {
        c.top_left
      },
      if (bits & 2) != 0 {
        -c.top_right
      } else {
        c.top_right
      },
      if (bits & 4) != 0 {
        -c.bottom_right
      } else {
        c.bottom_right
      },
      if (bits & 8) != 0 {
        -c.bottom_left
      } else {
        c.bottom_left
      },
    )
  }
}

///|
fn write_corners(out : InstanceData, c : @scene.Corners) -> Unit {
  write_vec4(out, c.top_left, c.top_right, c.bottom_right, c.bottom_left)
}

///|
/// 只在实例缓冲中用半径的符号表示形状，普通矩形和精灵无需增加步长。
fn write_shape(
  out : InstanceData,
  c : @scene.Corners,
  shape : @scene.CornerShape,
) -> Unit {
  if shape is Continuous {
    write_vec4(out, -c.top_left, -c.top_right, -c.bottom_right, -c.bottom_left)
  } else {
    write_corners(out, c)
  }
}

///|
/// 着色器里每个实例末尾的 `transform`、`translation`、`clip`、`clip_radii`。
fn write_placement(
  out : InstanceData,
  transform : @scene.Transform,
  clip : @scene.ContentMask,
) -> Unit {
  write_vec4(out, transform.a, transform.b, transform.c, transform.d)
  write_vec4(out, transform.tx, transform.ty, 0.0, 0.0)
  write_mask(out, clip)
}

///|
fn write_tile(out : InstanceData, t : @scene.AtlasTile) -> Unit {
  write_vec4(
    out,
    Float::from_int(t.x),
    Float::from_int(t.y),
    Float::from_int(t.width),
    Float::from_int(t.height),
  )
}

///|
/// 背景占 3 个 vec4：起点色（纯色就是它自己）、终点色、(角度, 起点色标位置,
/// 终点色标位置, 种类)。种类 0 是纯色，1 是在 sRGB 里插值的渐变，2 是在 Oklab
/// 里插值的渐变。颜色都是 sRGB 编码值，换颜色空间的事交给着色器。
fn write_background(out : InstanceData, background : @scene.Background) -> Unit {
  match background {
    Solid(color) => {
      write_color(out, color)
      write_color(out, @scene.transparent)
      write_vec4(out, 0.0, 0.0, 0.0, 0.0)
    }
    LinearGradient(angle~, from~, to~, color_space~) => {
      write_color(out, from.color)
      write_color(out, to.color)
      let kind : Float = match color_space {
        Srgb => 1.0
        Oklab => 2.0
      }
      write_vec4(out, angle, from.percentage, to.percentage, kind)
    }
    Gradient(_) =>
      abort("Scene::insert_quad 把这类渐变分到了 gradient_quads")
  }
}

///|
/// 按 `shaders.mbt` 中 `struct Quad` 的布局写入。
pub fn encode_quads(out : InstanceData, quads : ArrayView[@scene.Quad]) -> Unit {
  for quad in quads {
    write_bounds(out, quad.bounds)
    write_mask(out, quad.content_mask)
    write_background(out, quad.background)
    write_color(out, quad.border_color)
    write_shape(out, quad.corner_radii, quad.corner_shape)
    let w = quad.border_widths
    write_vec4(out, w.top, w.right, w.bottom, w.left)
    write_placement(out, quad.transform, quad.clip)
  }
}

///|
/// 按 `shaders.mbt` 中 `struct Shadow` 的布局写入。
pub fn encode_shadows(
  out : InstanceData,
  shadows : ArrayView[@scene.Shadow],
) -> Unit {
  for shadow in shadows {
    write_bounds(out, shadow.bounds)
    write_shape(out, shadow.corner_radii, shadow.corner_shape)
    write_mask(out, shadow.content_mask)
    write_color(out, shadow.color)
    write_vec4(out, shadow.blur_radius, 0.0, 0.0, 0.0)
    write_placement(out, shadow.transform, shadow.clip)
  }
}

///|
/// 按 `shaders.mbt` 中 `struct Sprite` 的布局写入。
pub fn encode_sprites(
  out : InstanceData,
  sprites : ArrayView[@scene.MonochromeSprite],
) -> Unit {
  for sprite in sprites {
    write_bounds(out, sprite.bounds)
    write_mask(out, sprite.content_mask)
    write_color(out, sprite.color)
    write_tile(out, sprite.tile)
    write_placement(out, sprite.transform, sprite.clip)
  }
}

///|
/// 按 `shaders.mbt` 中 `struct PathSprite` 的布局写入。
pub fn encode_path_sprites(
  out : InstanceData,
  sprites : ArrayView[@scene.PathSprite],
) -> Unit {
  for sprite in sprites {
    write_bounds(out, sprite.bounds)
    write_mask(out, sprite.content_mask)
    write_background(out, sprite.background)
    write_bounds(out, sprite.gradient_bounds)
    write_tile(out, sprite.tile)
    write_placement(out, sprite.transform, sprite.clip)
  }
}

///|
/// 按 `shaders.mbt` 中 `struct PolySprite` 的布局写入。
pub fn encode_poly_sprites(
  out : InstanceData,
  sprites : ArrayView[@scene.PolychromeSprite],
) -> Unit {
  for sprite in sprites {
    write_bounds(out, sprite.bounds)
    write_mask(out, sprite.content_mask)
    write_tile(out, sprite.tile)
    write_vec4(out, sprite.opacity, 0.0, 0.0, 0.0)
    write_placement(out, sprite.transform, sprite.clip)
  }
}

///|
/// 按 `shaders.mbt` 中 `struct ImageSprite` 的布局写入。
pub fn encode_images(
  out : InstanceData,
  images : ArrayView[@scene.ImageSprite],
) -> Unit {
  for image in images {
    write_bounds(out, image.bounds)
    write_mask(out, image.content_mask)
    write_vec4(out, image.opacity, 0.0, 0.0, 0.0)
    write_placement(out, image.transform, image.clip)
  }
}
