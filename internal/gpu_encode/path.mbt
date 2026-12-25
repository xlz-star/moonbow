// 矢量路径的实例缓冲由等长的槽组成（`shaders.mbt` 的 `struct PathSlot`，8 个 vec4）：一条
// 路径先写图元头，后面是它的格子（`@scene.PathMesh`），格子里记着图元头离自己多远。
//
// 和 `gradient.mbt` 一样，绘制时整段槽一起交给 GPU，顶点着色器只画格子槽。一格和它的图元头
// 不能跨过 64 的倍数，格子多的路径每 64 个槽重复一次图元头。

///|
/// 一个槽的字节数。
pub const PATH_STRIDE : Int32 = 128

///|
/// 每条路径在槽里的位置：第 i 条从 `offsets[i]` 到 `offsets[i + 1]`（不含）。
pub struct PathSlots {
  priv offsets : Array[Int32]
}

///|
pub fn PathSlots::new() -> PathSlots {
  { offsets: [], }
}

///|
/// 从第 `start` 条起的 `count` 条路径占的槽：（起点，个数）。
pub fn PathSlots::range(
  self : PathSlots,
  start : Int32,
  count : Int32,
) -> (Int32, Int32) {
  let first = self.offsets[start]
  (first, self.offsets[start + count] - first)
}

///|
/// 写出全部路径，返回槽数。
pub fn PathSlots::encode(
  self : PathSlots,
  out : InstanceData,
  paths : ArrayView[@scene.PathPrimitive],
) -> Int32 {
  let offsets = self.offsets
  offsets.clear()
  out.pos = 0
  for path in paths {
    offsets.push(out.pos / @scene.PATH_SLOT_FLOATS)
    encode_path(out, path)
  }
  let count = out.pos / @scene.PATH_SLOT_FLOATS
  offsets.push(count)
  count
}

///|
/// 只写图元头，每条路径占 `path_header_slots` 个槽。画布渲染器用它，轮廓另外传。
pub fn encode_path_headers(
  out : InstanceData,
  paths : ArrayView[@scene.PathPrimitive],
) -> Int32 {
  out.pos = 0
  for path in paths {
    out.reserve(
      @scene.path_header_slots(path.background) * @scene.PATH_SLOT_FLOATS,
    )
    write_path_header(out, path)
  }
  out.pos / @scene.PATH_SLOT_FLOATS
}

///|
/// 腾出再写 `floats` 个数的空间，保留已经写好的。
fn InstanceData::reserve(self : InstanceData, floats : Int32) -> Unit {
  let required = self.pos + floats
  if required > self.data.length() {
    let data = FixedArray::make(required.max(self.data.length() * 2), 0.0F)
    self.data.blit_to(data, len=self.pos)
    self.data = data
  }
}

///|
fn encode_path(out : InstanceData, path : @scene.PathPrimitive) -> Unit {
  let mesh = path.mesh
  let size = @scene.PATH_SLOT_FLOATS
  let header = @scene.path_header_slots(path.background)
  // 看不见的格子不用交给 GPU
  let visible = path.content_mask.bounds
  let visible = if path.transform.is_identity() {
    visible.intersect(path.clip.bounds)
  } else {
    visible
  }
  let left = visible.x - path.x
  let top = visible.y - path.y
  let right = visible.right() - path.x
  let bottom = visible.bottom() - path.y
  // 斜着画时，合并的矩形和旁边的小格子接不严，要拆回小格子
  let split = !path.transform.is_axis_aligned()
  let mut head = -1
  let place = (slots : Int32) => {
    let pos = out.pos / size
    let used = pos % @scene.PATH_BLOCK_SLOTS
    let left = @scene.PATH_BLOCK_SLOTS - used
    if head < 0 ||
      head / @scene.PATH_BLOCK_SLOTS != pos / @scene.PATH_BLOCK_SLOTS ||
      slots > left {
      out.reserve((left + header + slots) * size)
      if header + slots > left {
        write_zeros(out, left * 8)
      }
      head = out.pos / size
      write_path_header(out, path)
    } else {
      out.reserve(slots * size)
    }
    Float::from_int(head - out.pos / size)
  }
  let data = mesh.slots
  for i in 0..<(mesh.offsets.length() - 1) {
    let at = mesh.offsets[i] * size
    let x = data[at]
    let y = data[at + 1]
    let w = data[at + 2]
    let h = data[at + 3]
    if x >= right || y >= bottom || x + w <= left || y + h <= top {
      continue
    }
    if split && (w > mesh.cell || h > mesh.cell) {
      for cy = y; cy < y + h; cy = cy + mesh.cell {
        for cx = x; cx < x + w; cx = cx + mesh.cell {
          let to_head = place(1)
          write_vec4(out, cx, cy, mesh.cell, mesh.cell)
          write_zeros(out, 6)
          write_vec4(out, to_head, 0.0, 1.0, 1.0)
        }
      }
      continue
    }
    let slots = mesh.offsets[i + 1] - mesh.offsets[i]
    let to_head = place(slots)
    data.blit_to(out.data, len=slots * size, src_offset=at, dst_offset=out.pos)
    out.data[out.pos + 28] = to_head
    out.pos += slots * size
  }
}

///|
/// 图元头，布局见 `shaders.mbt` 的 `struct PathSlot`。
fn write_path_header(out : InstanceData, path : @scene.PathPrimitive) -> Unit {
  let { mesh, transform, background, .. } = path
  let (color, kind) = match background {
    Solid(color) => (color, 0.0F)
    LinearGradient(..) | Gradient(_) => (@scene.transparent, 1.0F)
  }
  write_vec4(
    out,
    path.x,
    path.y,
    mesh.reach * 2.0,
    if mesh.even_odd {
      1.0
    } else {
      0.0
    },
  )
  write_mask(out, path.content_mask)
  write_vec4(out, transform.a, transform.b, transform.c, transform.d)
  write_vec4(out, transform.tx, transform.ty, kind, color.a)
  write_mask(out, path.clip)
  // 最后一格不是 1，着色器据此认出这不是格子槽
  write_vec4(out, color.r, color.g, color.b, 0.0)
  if background is Solid(_) {
    return
  }
  // 色标槽紧跟在后面
  write_gradient(out, background, path.gradient_bounds, 1)
  write_zeros(out, 5)
  write_stops(out, background)
}
