// 预乘 alpha 和 mip 链。与 `native.c` 的 `gpui_image_premultiply`、
// `gpui_image_downsample`、`gpui_image_build` 逐字节一致：浏览器给出的是非预乘 RGBA8，
// 这里转成渲染器需要的预乘像素并生成整条 mip 链。

///|
/// 非预乘转预乘：颜色乘以 alpha，四舍五入。原地修改 `pixels`。
fn premultiply(pixels : FixedArray[Byte], count : Int32) -> Unit {
  for i in 0..<count {
    let p = i * 4
    let a = pixels[p + 3].to_int()
    if a != 255 {
      pixels[p] = ((pixels[p].to_int() * a + 127) / 255).to_byte()
      pixels[p + 1] = ((pixels[p + 1].to_int() * a + 127) / 255).to_byte()
      pixels[p + 2] = ((pixels[p + 2].to_int() * a + 127) / 255).to_byte()
    }
  }
}

///|
/// 宽高各减半（向下取整，至少 1），每个目标像素取 2x2 源像素的平均（在预乘
/// 空间里平均，透明像素不会把颜色拉暗）。只剩一列或一行时沿另一个方向减半。
fn downsample(
  src : FixedArray[Byte],
  width : Int32,
  height : Int32,
) -> (FixedArray[Byte], Int32, Int32) {
  let w = (width / 2).max(1)
  let h = (height / 2).max(1)
  let dx = if width > 1 { 1 } else { 0 }
  let dy = if height > 1 { 1 } else { 0 }
  let out : FixedArray[Byte] = FixedArray::make(w * h * 4, b'\x00')
  for y in 0..<h {
    let row0 = y * (dy + 1) * width * 4
    let row1 = row0 + dy * width * 4
    for x in 0..<w {
      let a = x * (dx + 1) * 4
      let b = a + dx * 4
      for c in 0..<4 {
        let sum = src[row0 + a + c].to_int() +
          src[row0 + b + c].to_int() +
          src[row1 + a + c].to_int() +
          src[row1 + b + c].to_int()
        out[(y * w + x) * 4 + c] = ((sum + 2) / 4).to_byte()
      }
    }
  }
  (out, w, h)
}

///|
/// 由非预乘的 `width` x `height` RGBA8 像素生成预乘的 mip 链：先按 `target` 减半，
/// 一边仍超过 `max_size` 时继续，从第一个不超限的层开始，再一直减半到 1x1。
fn build_levels(
  pixels : Bytes,
  width : Int32,
  height : Int32,
  max_size : Int32,
  target? : Target,
) -> @scene.ImageData {
  let mut level = FixedArray::makei(pixels.length(), i => pixels[i])
  premultiply(level, width * height)
  let mut w = width
  let mut h = height
  let mut skip = match target {
    Some(target) => target.level(width, height)
    None => 0
  }
  while skip > 0 || w > max_size || h > max_size {
    let (next, nw, nh) = downsample(level, w, h)
    level = next
    w = nw
    h = nh
    skip -= 1
  }
  let levels = [Bytes::from_array(level)]
  let base_width = w
  let base_height = h
  while w > 1 || h > 1 {
    let (next, nw, nh) = downsample(level, w, h)
    level = next
    w = nw
    h = nh
    levels.push(Bytes::from_array(level))
  }
  { width: base_width, height: base_height, levels, }
}
