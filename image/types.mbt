///|
/// 图片解不出来：格式不认识、文件读不了或损坏、尺寸太大。`reason` 是说明。
#derive(Debug)
pub(all) suberror ImageError {
  ImageError(reason~ : String)
}

///|
/// 纹理一边的最大尺寸。更大的图片丢掉 mip 链开头过大的几层，从第一个不超过
/// 它的层开始用（WebGPU 默认限制是 8192，留出余量）。
pub const MAX_TEXTURE_SIZE : Int32 = 4096
