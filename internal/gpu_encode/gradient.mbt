// 多色标、径向和扫描渐变的图元。色标个数不定，放不进定长的实例，所以这两类图元的
// 实例缓冲由等长的槽组成（`shaders.mbt` 的 `struct GradientSlot`，16 个 vec4）：一个图元
// 占一个图元槽，它的色标放在前面的色标槽里，一槽 8 个。相邻图元用同一份色标时（一行
// 字的每个字形）共用色标槽，图元槽里记着色标槽离自己多远。
//
// 绘制时整段槽一起交给 GPU，顶点着色器把不是图元的槽折叠成一个点，不产生片元。
// OpenGL ES 没有 SSBO，每次只绑得到 64 个槽，一个图元和它的色标不能跨过 64 的倍数，放不下
// 时用空槽补齐。

///|
/// 一个槽的字节数。
pub const GRADIENT_STRIDE : Int32 = 256

///|
/// GLES 一次绑定的槽数，和 `tools/metal_shaders` 的 `INSTANCES` 一致。
const SLOTS_PER_BLOCK : Int32 = 64

///|
const STOPS_PER_SLOT : Int32 = 8

///|
/// 一类渐变图元在槽里的位置：第 i 个图元的槽从 `offsets[i]` 到 `offsets[i + 1]`（不含），
/// 图元槽是最后一个，前面是补齐的空槽和色标槽；和前一个图元共用色标时只有图元槽。
pub struct GradientSlots {
  priv offsets : Array[Int32]
}

///|
/// 总共占多少个槽。
pub fn GradientSlots::count(self : GradientSlots) -> Int32 {
  self.offsets.last().unwrap_or(0)
}

///|
/// 从第 `start` 个起的 `count` 个图元占的槽：（起点，个数）。
pub fn GradientSlots::range(
  self : GradientSlots,
  start : Int32,
  count : Int32,
) -> (Int32, Int32) {
  let first = self.offsets[start]
  (first, self.offsets[start + count] - first)
}

///|
pub struct GradientPlan {
  quads : GradientSlots
  sprites : GradientSlots
}

///|
pub fn GradientPlan::new() -> GradientPlan {
  { quads: { offsets: [], }, sprites: { offsets: [], }, }
}

///|
/// 排好本帧两类图元的槽。没有这两类图元时只清空，不做别的。
pub fn GradientPlan::prepare(self : GradientPlan, scene : @scene.Scene) -> Unit {
  let quads = scene.gradient_quads()
  self.quads.arrange(quads.length(), i => quads[i].quad.background)
  let sprites = scene.gradient_sprites()
  self.sprites.arrange(sprites.length(), i => sprites[i].background)
}

///|
fn GradientSlots::arrange(
  self : GradientSlots,
  count : Int32,
  background : (Int32) -> @scene.Background,
) -> Unit {
  let offsets = self.offsets
  offsets.clear()
  if count == 0 {
    return
  }
  offsets.push(0)
  let mut pos = 0
  let mut block = -1
  for i in 0..<count {
    let fill = background(i)
    if i > 0 &&
      pos / SLOTS_PER_BLOCK == block &&
      same_stops(background(i - 1), fill) {
      pos += 1
    } else {
      let need = stop_slots(fill) + 1
      let left = SLOTS_PER_BLOCK - pos % SLOTS_PER_BLOCK
      if need > left {
        pos += left
      }
      block = pos / SLOTS_PER_BLOCK
      pos += need
    }
    offsets.push(pos)
  }
}

///|
fn stop_slots(background : @scene.Background) -> Int32 {
  match background {
    Gradient(g) => (g.stops.length() + STOPS_PER_SLOT - 1) / STOPS_PER_SLOT
    _ => 1
  }
}

///|
/// 两个背景的色标槽内容相同。
fn same_stops(a : @scene.Background, b : @scene.Background) -> Bool {
  match (a, b) {
    (Gradient(a), Gradient(b)) =>
      a.color_space == b.color_space &&
      (physical_equal(a.stops, b.stops) || a.stops == b.stops)
    (Gradient(_), _) | (_, Gradient(_)) => false
    _ => a == b
  }
}

///|
fn srgb_to_linear(c : Float) -> Float {
  let c = c.max(0.0)
  if c <= 0.04045 {
    c / 12.92
  } else {
    @math.powf((c + 0.055) / 1.055, 2.4)
  }
}

///|
/// 换到插值空间，和 `shaders.mbt` 的 `to_gradient_space` 相同。这里每个色标只换一次，
/// 着色器直接插值。
fn write_stop_color(
  out : InstanceData,
  c : @scene.Rgba,
  space : @scene.ColorSpace,
) -> Unit {
  if space is Srgb {
    write_color(out, c)
    return
  }
  let r = srgb_to_linear(c.r)
  let g = srgb_to_linear(c.g)
  let b = srgb_to_linear(c.b)
  let root = (x : Float) => @math.powf(x, 1.0 / 3.0)
  let l = root(0.4122214708F * r + 0.5363325363F * g + 0.0514459929F * b)
  let m = root(0.2119034982F * r + 0.6806995451F * g + 0.1073969566F * b)
  let s = root(0.0883024619F * r + 0.2817188376F * g + 0.6299787005F * b)
  write_vec4(
    out,
    0.2104542553F * l + 0.7936177850F * m - 0.0040720468F * s,
    1.9779984951F * l - 2.4285922050F * m + 0.4505937099F * s,
    0.0259040371F * l + 0.7827717662F * m - 0.8086757660F * s,
    c.a,
  )
}

///|
/// 色标占 2 个 vec4：颜色，(位置, 和前一个色标间距的倒数, 0, 0)。
fn write_stop(
  out : InstanceData,
  stop : @scene.LinearColorStop,
  previous : Float,
  space : @scene.ColorSpace,
) -> Unit {
  write_stop_color(out, stop.color, space)
  let span = stop.percentage - previous
  write_vec4(
    out,
    stop.percentage,
    if span > 0.0 {
      1.0F / span
    } else {
      0.0
    },
    0.0,
    0.0,
  )
}

///|
fn write_zeros(out : InstanceData, vectors : Int32) -> Unit {
  for _ in 0..<vectors {
    write_vec4(out, 0.0, 0.0, 0.0, 0.0)
  }
}

///|
/// 写满 `stop_slots` 个槽。
fn write_stops(out : InstanceData, background : @scene.Background) -> Unit {
  let count = match background {
    Solid(color) => {
      write_stop(out, @scene.linear_color_stop(color, 0.0), 0.0, Srgb)
      1
    }
    LinearGradient(from~, to~, color_space~, ..) => {
      write_stop(out, from, from.percentage, color_space)
      write_stop(out, to, from.percentage, color_space)
      2
    }
    Gradient(g) => {
      let mut previous = g.stops[0].percentage
      for stop in g.stops {
        write_stop(out, stop, previous, g.color_space)
        previous = stop.percentage
      }
      g.stops.length()
    }
  }
  write_zeros(out, (stop_slots(background) * STOPS_PER_SLOT - count) * 2)
}

///|
/// 三个 vec4，着色器据此算渐变线上的位置 t：
///
/// - (中心 x, 中心 y, a, b)：线性时 t = (p - 中心)·(a, b) + 0.5；径向时 t = |(p - 中心)*(a, b)|
/// - (形状：1 线性、2 径向、3 扫描, 插值空间：1 sRGB、2 Oklab, 不透明度, 扫描的起始方向（圈）)
/// - (色标槽相对本槽的位置, 色标个数, 0, 0)
fn write_gradient(
  out : InstanceData,
  background : @scene.Background,
  bounds : @scene.Bounds,
  stops_at : Int32,
) -> Unit {
  let (shape, space, opacity, count) = match background {
    Solid(_) => (@scene.GradientShape::Linear(angle=0.0), @scene.Srgb, 1.0F, 1)
    LinearGradient(angle~, color_space~, ..) =>
      (Linear(angle~), color_space, 1.0F, 2)
    Gradient(g) => (g.shape, g.color_space, g.opacity, g.stops.length())
  }
  let { width: w, height: h, .. } = bounds
  let mut center_x : Float = 0.5
  let mut center_y : Float = 0.5
  let mut a : Float = 0.0
  let mut b : Float = 0.0
  let mut turn : Float = 0.0
  let kind : Float = match shape {
    Linear(angle~) => {
      let (x, y) = gradient_direction(angle, w, h)
      a = x
      b = y
      1.0
    }
    Radial(center_x=x, center_y=y, radius~) => {
      center_x = x
      center_y = y
      let (rx, ry) = match radius {
        Circle(r) => {
          let r = r * w.min(h)
          (r, r)
        }
        Ellipse(rx, ry) => (rx * w, ry * h)
      }
      // 半径为 0 时中心以外全是最后一个色标的颜色
      a = 1.0F / rx.max(1.0e-6)
      b = 1.0F / ry.max(1.0e-6)
      2.0
    }
    Sweep(center_x=x, center_y=y, angle~) => {
      center_x = x
      center_y = y
      turn = angle / 360.0
      3.0
    }
  }
  write_vec4(out, bounds.x + center_x * w, bounds.y + center_y * h, a, b)
  write_vec4(
    out,
    kind,
    match space {
      Srgb => 1.0
      Oklab => 2.0
    },
    opacity,
    turn,
  )
  write_vec4(out, Float::from_int(stops_at), Float::from_int(count), 0.0, 0.0)
}

///|
/// 渐变线的方向除以跨度，投影方式同着色器的 `gradient_color`，见 `@scene.Background`。
fn gradient_direction(angle : Float, w : Float, h : Float) -> (Float, Float) {
  let radians = (angle % 360.0 - 90.0) * 3.1415926F / 180.0
  let mut x = @math.cosf(radians)
  let mut y = @math.sinf(radians)
  if w > h {
    y = y * h / w
  } else {
    x = x * w / h
  }
  let extent = if x.abs() > y.abs() { w } else { h }
  let span = (x * x + y * y).sqrt() * extent
  if span > 0.0 {
    (x / span, y / span)
  } else {
    (0.0, 0.0)
  }
}

///|
/// 逐个写图元：`write_head` 写图元槽开头的 6 个 vec4，后面依次是渐变、位置和标记。
fn GradientSlots::encode(
  self : GradientSlots,
  out : InstanceData,
  background : (Int32) -> (@scene.Background, @scene.Bounds),
  write_head : (Int32) -> Unit,
  place : (Int32) -> (@scene.Transform, @scene.ContentMask),
) -> Unit {
  let offsets = self.offsets
  let mut stops_at = 0
  for i in 0..<(offsets.length() - 1) {
    let start = offsets[i]
    let head = offsets[i + 1] - 1
    let (fill, bounds) = background(i)
    if start < head {
      stops_at = head - stop_slots(fill)
      write_zeros(out, (stops_at - start) * 16)
      write_stops(out, fill)
    }
    write_head(i)
    write_gradient(out, fill, bounds, stops_at - head)
    let (transform, clip) = place(i)
    write_placement(out, transform, clip)
    write_zeros(out, 2)
    // 色标槽和空槽的这一格是 0，着色器据此认出图元槽
    write_vec4(out, 0.0, 0.0, 0.0, 1.0)
  }
}

///|
pub fn encode_gradient_quads(
  out : InstanceData,
  slots : GradientSlots,
  quads : ArrayView[@scene.GradientQuad],
) -> Unit {
  slots.encode(
    out,
    i => (quads[i].quad.background, quads[i].gradient_bounds),
    i => {
      let quad = quads[i].quad
      write_bounds(out, quad.bounds)
      write_mask(out, quad.content_mask)
      write_color(out, quad.border_color)
      write_shape(out, quad.corner_radii, quad.corner_shape)
      let w = quad.border_widths
      write_vec4(out, w.top, w.right, w.bottom, w.left)
    },
    i => (quads[i].quad.transform, quads[i].quad.clip),
  )
}

///|
pub fn encode_gradient_sprites(
  out : InstanceData,
  slots : GradientSlots,
  sprites : ArrayView[@scene.PathSprite],
) -> Unit {
  slots.encode(
    out,
    i => (sprites[i].background, sprites[i].gradient_bounds),
    i => {
      let sprite = sprites[i]
      write_bounds(out, sprite.bounds)
      write_mask(out, sprite.content_mask)
      write_tile(out, sprite.tile)
      write_zeros(out, 2)
    },
    i => (sprites[i].transform, sprites[i].clip),
  )
}
