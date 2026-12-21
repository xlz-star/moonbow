///|
/// 0 是根绘制目标，1、2 是交替使用的滤镜纹理，3 起按嵌套深度复用透明图层。
/// 源为 -1 时只清空新层，目标为 -1 时将根纹理呈现到窗口。
pub struct BlurPass {
  source : Int32
  target : Int32
  width : Int32
  height : Int32
  // 首个 pass 为根纹理上的实际读取范围，后续 pass 在工作纹理中取样。
  region : @scene.Bounds
  priv limit_x : Float
  priv limit_y : Float
  priv dx : Float
  priv dy : Float
  priv sigma : Float
  priv shape : @scene.BackdropBlur?
  priv copy_opacity : Float
}

///|
/// 返回父层或写回滤镜结果时保留已有内容。
pub fn BlurPass::load(self : BlurPass) -> Bool {
  self.source >= 0 && (self.target == 0 || self.target >= 3)
}

///|
/// 原尺寸的纯复制可以由 GLES 局部 blit 代替。颜色矩阵仍须逐个纹素处理。
pub fn BlurPass::is_copy(self : BlurPass) -> Bool {
  self.source == 0 &&
  self.target == 1 &&
  self.sigma == 0.0 &&
  self.region.width == Float::from_int(self.width) &&
  self.region.height == Float::from_int(self.height) &&
  self.shape is Some({ color_matrix: None, .. })
}

///|
/// 背景恒定时双线性取样和高斯卷积均为恒等操作。只限制取样范围，
/// 保留原合成 pass 的轮廓、遮罩、玻璃高光及透明度。
pub fn BlurPass::uniform_sample(self : BlurPass) -> BlurPass {
  { ..self, source: 1, limit_x: 1.0, limit_y: 1.0, }
}

///|
pub struct BlurPlan {
  passes : Array[BlurPass]
  offsets : Array[Int32]
  mut width : Int32
  mut height : Int32
  mut layers : Int32
}

///|
pub fn BlurPlan::new() -> BlurPlan {
  { passes: [], offsets: [], width: 0, height: 0, layers: 0, }
}

///|
/// 每次缩小一半，用双线性过滤覆盖四个像素。将采样网格固定在屏幕坐标，
/// 防止滚动时因裁剪矩形移动而反复改变取样相位。
fn BlurPlan::add(
  self : BlurPlan,
  blur : @scene.BackdropBlur,
  screen : @scene.Bounds,
  layer : Int32,
) -> Unit {
  let t = blur.transform
  let visible = t
    .map_bounds(blur.bounds.intersect(blur.content_mask.bounds))
    .intersect(blur.clip.bounds)
    .intersect(screen)
  guard !visible.is_empty() else { return }
  let sigma = (blur.sigma * (t.a * t.d - t.b * t.c).abs().sqrt()).min(
    screen.width.max(screen.height) * 4.0,
  )
  guard sigma > 0.0 || blur.color_matrix is Some(_) || blur.glass is Some(_) else {
    return
  }
  let mut factor : Float = 1.0
  while sigma > factor * 4.0 {
    factor *= 2.0
  }
  // 裁剪只限写入，折射仍可读到裁剪外。按变换两行的长度取屏幕轴上的最大偏移。
  let reach = match blur.glass {
    Some(g) =>
      g.refraction * (t.a * t.a + t.c * t.c).max(t.b * t.b + t.d * t.d).sqrt()
    None => 0.0
  }
  let padded = visible.dilate(3.0 * sigma + factor + reach)
  let x = (padded.x / factor).floor().max(0.0) * factor
  let y = (padded.y / factor).floor().max(0.0) * factor
  let mut w = ((padded.right().min(screen.width) - x) / factor).ceil() * factor
  let mut h = ((padded.bottom().min(screen.height) - y) / factor).ceil() *
    factor
  let mut src = layer
  let mut limit_x = screen.width
  let mut limit_y = screen.height
  let mut scale : Float = 1.0
  // 缩小时的方框核及放大时的线性插值也引入方差，扣除后再做分离高斯卷积。
  let reduced = (sigma * sigma - (factor * factor - 1.0) * 0.25).max(0.0).sqrt() /
    factor
  let mut axis = 0
  // 大模糊把变换合入第一次 2×2 缩小；小模糊的线性采样前先逐像素变换。
  // 即使关闭模糊也要先复制局部背景，禁止同时读写同一附件。
  let mut copy = factor == 1.0 && (blur.color_matrix is Some(_) || sigma == 0.0)
  while copy || (sigma > 0.0 && axis < 2) {
    let region = @scene.Bounds::new(
      if src == layer {
        x
      } else {
        0.0
      },
      if src == layer {
        y
      } else {
        0.0
      },
      w,
      h,
    )
    let shrink = scale < factor
    if shrink {
      scale *= 2.0
      w *= 0.5
      h *= 0.5
    }
    let target = if src == 1 { 2 } else { 1 }
    self.width = self.width.max(w.to_int())
    self.height = self.height.max(h.to_int())
    self.passes.push({
      source: src,
      target,
      width: w.to_int(),
      height: h.to_int(),
      region,
      limit_x,
      limit_y,
      dx: if axis == 0 {
        1.0
      } else {
        0.0
      },
      dy: if axis == 1 {
        1.0
      } else {
        0.0
      },
      sigma: if shrink || copy {
        0.0
      } else {
        reduced
      },
      shape: Some(blur),
      copy_opacity: 0.0,
    })
    src = target
    limit_x = w
    limit_y = h
    if copy {
      copy = false
    } else if !shrink {
      axis += 1
    }
  }
  self.passes.push({
    source: src,
    target: layer,
    width: screen.width.to_int(),
    height: screen.height.to_int(),
    region: @scene.Bounds::new(x, y, 1.0 / factor, 1.0 / factor),
    limit_x,
    limit_y,
    dx: 0.0,
    dy: 0.0,
    sigma: 0.0,
    shape: Some(blur),
    copy_opacity: 0.0,
  })
}

///|
fn BlurPlan::transfer(
  self : BlurPlan,
  screen : @scene.Bounds,
  source : Int32,
  target : Int32,
  opacity : Float,
) -> Unit {
  self.passes.push({
    source,
    target,
    width: screen.width.to_int(),
    height: screen.height.to_int(),
    region: screen,
    limit_x: screen.width,
    limit_y: screen.height,
    dx: 0.0,
    dy: 0.0,
    sigma: 0.0,
    shape: None,
    copy_opacity: opacity,
  })
}

///|
fn layer_target(depth : Int32) -> Int32 {
  if depth == 0 {
    0
  } else {
    depth + 2
  }
}

///|
/// offsets 按绘制顺序索引背景滤镜和图层边界，保持连续多层进入或退出时的顺序。
pub fn BlurPlan::prepare(
  self : BlurPlan,
  scene : @scene.Scene,
  width : UInt32,
  height : UInt32,
) -> Unit {
  self.passes.clear()
  self.offsets.clear()
  self.width = 0
  self.height = 0
  self.layers = 0
  let blurs = scene.backdrops()
  if blurs.is_empty() && !scene.has_layers() {
    return
  }
  let screen = @scene.Bounds::new(
    0.0,
    0.0,
    Float::from_uint(width),
    Float::from_uint(height),
  )
  self.offsets.push(0)
  if scene.has_layers() {
    let mut depth = 0
    for batch in scene.batches() {
      match batch.kind {
        BeginLayer =>
          for _ in 0..<batch.len {
            depth += 1
            self.layers = self.layers.max(depth)
            self.transfer(screen, -1, layer_target(depth), 0.0)
            self.offsets.push(self.passes.length())
          }
        EndLayer(opacity) =>
          for _ in 0..<batch.len {
            self.transfer(
              screen,
              layer_target(depth),
              layer_target(depth - 1),
              opacity,
            )
            depth -= 1
            self.offsets.push(self.passes.length())
          }
        BackdropBlur =>
          for i in batch.start..<(batch.start + batch.len) {
            self.add(blurs[i], screen, layer_target(depth))
            self.offsets.push(self.passes.length())
          }
        _ => ()
      }
    }
  } else {
    for blur in blurs {
      self.add(blur, screen, 0)
      self.offsets.push(self.passes.length())
    }
  }
  // 仅有透明组时，直接合成到窗口，不额外复制根纹理。
  if self.width > 0 {
    self.transfer(screen, 0, -1, 1.0)
  }
}

///|
pub const BACKDROP_STRIDE : Int32 = 256

///|
fn write_matrix_row(
  out : InstanceData,
  row : (Float, Float, Float, Float, Float),
) -> Unit {
  write_vec4(out, row.0, row.1, row.2, row.3)
}

///|
pub fn encode_backdrops(
  out : InstanceData,
  passes : ArrayView[BlurPass],
) -> Unit {
  for pass in passes {
    guard pass.shape is Some(blur) else {
      // 清层不绘制。整层合成与逐像素呈现只读取 params。
      out.pos += 8
      write_vec4(out, 0.0, -1.0, pass.copy_opacity, 0.0)
      out.pos += BACKDROP_STRIDE / 4 - 12
      continue
    }
    let matrix = if pass.source == 0 || pass.source >= 3 {
      blur.color_matrix
    } else {
      None
    }
    let glass = if pass.load() { blur.glass } else { None }
    write_bounds(out, pass.region)
    write_vec4(out, pass.limit_x, pass.limit_y, pass.dx, pass.dy)
    write_vec4(
      out,
      pass.sigma,
      if pass.load() {
        blur.opacity
      } else {
        -1.0
      },
      0.0,
      if glass is Some(_) {
        -1.0
      } else if matrix is None {
        0.0
      } else if pass.region.width > Float::from_int(pass.width) {
        2.0
      } else {
        1.0
      },
    )
    write_bounds(out, blur.bounds)
    write_shape(out, blur.corner_radii, blur.corner_shape)
    write_mask(out, blur.content_mask)
    write_placement(out, blur.transform, blur.clip)
    if matrix is Some(m) {
      write_matrix_row(out, m.r)
      write_matrix_row(out, m.g)
      write_matrix_row(out, m.b)
      write_matrix_row(out, m.a)
      write_vec4(
        out,
        m.r.4 / 255.0,
        m.g.4 / 255.0,
        m.b.4 / 255.0,
        m.a.4 / 255.0,
      )
    } else if glass is Some(g) {
      // 合成和源颜色变换分属不同 pass。复用三个矩阵槽，GLES 每块仍为 16 KiB。
      write_vec4(out, g.refraction, g.depth, g.highlight, 0.0)
      write_vec4(out, g.light_x, g.light_y, 0.0, 0.0)
      write_color(out, g.tint)
      out.pos += 8
    } else {
      // params.w 为 0 时不读取矩阵槽位。
      out.pos += 20
    }
  }
}
