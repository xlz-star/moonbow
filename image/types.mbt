///|
/// 图片解不出来：格式不认识、文件读不了或损坏、尺寸太大。`reason` 是说明。
#derive(Debug)
pub(all) suberror ImageError {
  ImageError(reason~ : String)
}

///|
pub impl Show for ImageError with fn output(self, logger) {
  let ImageError(reason~) = self
  logger.write_string(reason)
}

///|
/// 纹理一边的最大尺寸。更大的图片丢掉 mip 链开头过大的几层，从第一个不超过
/// 它的层开始用（WebGPU 默认限制是 8192，留出余量）。
pub const MAX_TEXTURE_SIZE : Int32 = 4096

///|
/// 解码目标：图片要显示成多大（设备像素）。解码结果是原图逐级减半、仍不小于显示
/// 尺寸的最后一层，画出来和用原图一样清晰，内存却只和显示的面积成正比。
///
/// 图片保持宽高比：`cover` 为假时整张放进 `width` x `height`，为真时两边都不小于
/// 它，这时一边给 0 表示只按另一边算。
#derive(Eq, Debug)
pub(all) struct Target {
  width : Float
  height : Float
  cover : Bool
}

///|
/// `width` x `height` 的原图可以减半几次，仍够这个目标显示。
pub fn Target::level(self : Target, width : Int32, height : Int32) -> Int32 {
  let w = Float::from_int(width)
  let h = Float::from_int(height)
  let x = self.width / w
  let y = self.height / h
  let scale = if self.cover { x.max(y) } else { x.min(y) }
  let need_width = w * scale
  let need_height = h * scale
  let mut level = 0
  while @scene.mip_size(width, height, level) != (1, 1) {
    let (w, h) = @scene.mip_size(width, height, level + 1)
    // 布局取整会差零点几个像素，不为它多留一倍的尺寸
    if Float::from_int(w) + 0.5 < need_width ||
      Float::from_int(h) + 0.5 < need_height {
      break
    }
    level += 1
  }
  level
}
