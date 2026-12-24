///|
/// 把逐行紧密排列的 RGBA8 像素（非预乘）编码成 PNG。尺寸和字节数对不上时出错。
pub fn encode_png(
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> Bytes raise ImageError {
  let image = @raster.Image::of(width, height, Rgba8, pixels) catch {
    e =>
      raise ImageError(
        reason="\{width}x\{height} 的 RGBA 像素（\{pixels.length()} 字节）编不成 PNG：\{e}",
      )
  }
  @png.encode(image)
}
