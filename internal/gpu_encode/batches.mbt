///|
/// 矩形与同页精灵交替出现时，把后续矩形提前到精灵之前绘制。只跨过与
/// 矩形完全分离的精灵，两类实例各自的顺序不变。遇到变换、交叠或换页
/// 就停止。返回合并区间的右端（不含），不能合并时只消费起始矩形批。
fn gather_disjoint_batches(
  scene : @scene.Scene,
  batches : ArrayView[@scene.PrimitiveBatch],
  start : Int32,
) -> Int32 {
  guard start + 3 < batches.length() &&
    batches[start + 1].kind is MonochromeSprite(page) else {
    return start + 1
  }
  let sprites = scene.sprites()
  let quads = scene.quads()
  let first = sprites[batches[start + 1].start].bounds
  let mut left = first.x
  let mut top = first.y
  let mut right = first.right()
  let mut bottom = first.bottom()
  // 换行后仅保留前面所有行的下边界。后来的矩形若向上跨过它，停止合批。
  let mut previous_bottom : Float? = None
  let mut end = start + 1
  for i = start + 2; i + 1 < batches.length(); i = i + 2 {
    let next = batches[i]
    guard next.kind is Quad &&
      batches[i + 1].kind is MonochromeSprite(p) &&
      p == page else {
      break
    }
    // 每批只扫描一次。包围盒可能偏大，只会少合并几批。
    let previous = batches[i - 1]
    let head = sprites[previous.start].bounds
    if head.y >= bottom + 1.0 {
      previous_bottom = Some(bottom)
      left = head.x
      top = head.y
      right = head.right()
      bottom = head.bottom()
    }
    for j in previous.start..<(previous.start + previous.len) {
      let sprite = sprites[j]
      guard sprite.transform.is_identity() else { return end }
      let b = sprite.bounds
      left = left.min(b.x)
      top = top.min(b.y)
      right = right.max(b.right())
      bottom = bottom.max(b.bottom())
    }
    for j in next.start..<(next.start + next.len) {
      let quad = quads[j]
      guard quad.transform.is_identity() else { return end }
      let b = quad.bounds
      if previous_bottom is Some(y) && b.y < y + 1.0 {
        return end
      }
      // 留一个设备像素的间隔，避免边界取整改变混合结果。
      guard b.x >= right + 1.0 ||
        b.y >= bottom + 1.0 ||
        b.right() + 1.0 <= left ||
        b.bottom() + 1.0 <= top else {
        return end
      }
    }
    end = i + 2
  }
  end
}

///|
/// 同一套遮挡判断和批次顺序供 wgpu 与原生后端共用。
pub fn draw_batches(
  scene : @scene.Scene,
  draw : (@scene.PrimitiveKind, Int32, Int32) -> Unit,
) -> Unit {
  let batches = scene.batches()
  let mut i = 0
  let mut effect = 0
  while i < batches.length() {
    let batch = batches[i]
    i += 1
    if batch.kind is Quad {
      let end = gather_disjoint_batches(scene, batches, i - 1)
      if end > i {
        let last = batches[end - 2]
        draw(Quad, batch.start, last.start + last.len - batch.start)
        let first = batches[i]
        let last = batches[end - 1]
        draw(first.kind, first.start, last.start + last.len - first.start)
        i = end
        continue
      }
    }
    match batch.kind {
      BeginLayer | EndLayer(_) | BackdropBlur => {
        // 与 BlurPlan 的 offsets 共用顺序。图层边界不能与两侧的绘制合批。
        draw(batch.kind, effect, batch.len)
        effect += batch.len
      }
      _ => draw(batch.kind, batch.start, batch.len)
    }
  }
}
