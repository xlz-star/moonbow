///|
/// 0 是本帧的颜色纹理，1、2 交替读写，-1 是最终呈现目标。
/// 采样和写入始终分属不同纹理。工作纹理只使用左上角的 width × height。
pub struct BlurPass {
  source : Int32
  target : Int32
  width : Int32
  height : Int32
  priv region : @scene.Bounds
  priv limit_x : Float
  priv limit_y : Float
  priv dx : Float
  priv dy : Float
  priv sigma : Float
  priv shape : @scene.BackdropBlur
}

///|
pub struct BlurPlan {
  passes : Array[BlurPass]
  offsets : Array[Int32]
  mut width : Int32
  mut height : Int32
}

///|
pub fn BlurPlan::new() -> BlurPlan {
  { passes: [], offsets: [], width: 0, height: 0, }
}

///|
/// 每次缩小一半，用双线性过滤覆盖四个像素。将采样网格固定在屏幕坐标，
/// 防止滚动时因裁剪矩形移动而反复改变取样相位。
fn BlurPlan::add(
  self : BlurPlan,
  blur : @scene.BackdropBlur,
  screen : @scene.Bounds,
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
  guard sigma > 0.0 || blur.color_matrix is Some(_) else { return }
  let mut factor : Float = 1.0
  while sigma > factor * 4.0 {
    factor *= 2.0
  }
  let padded = visible.dilate(3.0 * sigma + factor)
  let x = (padded.x / factor).floor().max(0.0) * factor
  let y = (padded.y / factor).floor().max(0.0) * factor
  let mut w = ((padded.right().min(screen.width) - x) / factor).ceil() * factor
  let mut h = ((padded.bottom().min(screen.height) - y) / factor).ceil() *
    factor
  let mut src = 0
  let mut limit_x = screen.width
  let mut limit_y = screen.height
  let mut scale : Float = 1.0
  // 缩小时的方框核及放大时的线性插值也引入方差，扣除后再做分离高斯卷积。
  let reduced = (sigma * sigma - (factor * factor - 1.0) * 0.25).max(0.0).sqrt() /
    factor
  let mut axis = 0
  // 大模糊把变换合入第一次 2×2 缩小；小模糊的线性采样前先逐像素变换。
  let mut color_only = factor == 1.0 && blur.color_matrix is Some(_)
  while color_only || (sigma > 0.0 && axis < 2) {
    let region = @scene.Bounds::new(
      if src == 0 {
        x
      } else {
        0.0
      },
      if src == 0 {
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
      sigma: if shrink || color_only {
        0.0
      } else {
        reduced
      },
      shape: blur,
    })
    src = target
    limit_x = w
    limit_y = h
    if color_only {
      color_only = false
    } else if !shrink {
      axis += 1
    }
  }
  self.passes.push({
    source: src,
    target: 0,
    width: screen.width.to_int(),
    height: screen.height.to_int(),
    region: @scene.Bounds::new(x, y, 1.0 / factor, 1.0 / factor),
    limit_x,
    limit_y,
    dx: 0.0,
    dy: 0.0,
    sigma: 0.0,
    shape: blur,
  })
}

///|
/// 每个图元占 offsets[i] 到 offsets[i+1] 之前的若干遍。最后一遍将整帧呈现到窗口。
pub fn BlurPlan::prepare(
  self : BlurPlan,
  blurs : ArrayView[@scene.BackdropBlur],
  width : UInt32,
  height : UInt32,
) -> Unit {
  self.passes.clear()
  self.offsets.clear()
  self.width = 0
  self.height = 0
  if blurs.is_empty() {
    return
  }
  let screen = @scene.Bounds::new(
    0.0,
    0.0,
    Float::from_uint(width),
    Float::from_uint(height),
  )
  self.offsets.push(0)
  for blur in blurs {
    self.add(blur, screen)
    self.offsets.push(self.passes.length())
  }
  if !self.passes.is_empty() {
    self.passes.push({
      source: 0,
      target: -1,
      width: width.reinterpret_as_int(),
      height: height.reinterpret_as_int(),
      region: screen,
      limit_x: screen.width,
      limit_y: screen.height,
      dx: 0.0,
      dy: 0.0,
      sigma: 0.0,
      shape: blurs[0],
    })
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
    let blur = pass.shape
    let matrix = if pass.source == 0 && pass.target > 0 {
      blur.color_matrix
    } else {
      None
    }
    write_bounds(out, pass.region)
    write_vec4(out, pass.limit_x, pass.limit_y, pass.dx, pass.dy)
    write_vec4(
      out,
      pass.sigma,
      if pass.target == 0 {
        blur.opacity
      } else {
        -1.0
      },
      if pass.target < 0 {
        1.0
      } else {
        0.0
      },
      if matrix is None {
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
    } else {
      // params.w 为 0 时不读取矩阵槽位。
      out.pos += 20
    }
  }
}
