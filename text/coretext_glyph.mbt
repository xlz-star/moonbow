///|
/// iOS 的苹方使用 `hvgl` 轮廓，Apple Color Emoji 的 `sbix` 位图使用 `emjc` 编码。
/// 两种格式都需要 CoreText 光栅化。
fn TextSystem::needs_coretext(self : TextSystem, font_id : Int32) -> Bool {
  guard current_os is Ios else { return false }
  if self.loader.coretext_fonts.get(font_id) is Some(needed) {
    return needed
  }
  let needed = match self.font_system.get_font_entry(font_id) {
    Some(entry) =>
      entry.font().table_offset(0x6876676CU) != 0U ||
      entry.font().table_offset(0x73626978U) != 0U
    None => false
  }
  self.loader.coretext_fonts.set(font_id, needed)
  needed
}

///|
/// 用 CoreText 绘制一个字形。返回 16 字节的头（四个小端 Int32：左边距、顶边到
/// 基线的距离、宽、高）加 8 位覆盖率或 RGBA8 位图，失败时为空。
/// `size` 是设备像素的字号，`weight` 设可变字体的 `wght` 轴，`x_bin` 是水平子像素
/// 位置（四分之一像素的个数），`italic` 为 1 时按 14 度倾斜（模拟斜体）。
#borrow(data)
extern "C" fn rasterize_glyph_ffi(
  data : Bytes,
  index : Int32,
  glyph : Int32,
  size : Float,
  weight : Int32,
  x_bin : Int32,
  italic : Int32,
) -> Bytes = "gpui_text_rasterize_glyph"

///|
fn read_i32_le(data : Bytes, at : Int32) -> Int32 {
  data[at].to_int() |
  (data[at + 1].to_int() << 8) |
  (data[at + 2].to_int() << 16) |
  (data[at + 3].to_int() << 24)
}

///|
fn TextSystem::coretext_tile(
  self : TextSystem,
  atlas : @scene.Atlas,
  key : @cosmic.CacheKey,
) -> GlyphTile? {
  guard self.font_system.get_font_entry(key.font_id) is Some(entry) else {
    return None
  }
  let bin = match key.x_bin() {
    Zero => 0
    One => 1
    Two => 2
    Three => 3
  }
  let image = rasterize_glyph_ffi(
    entry.source_data(),
    entry.source_index(),
    key.glyph_id,
    Float::reinterpret_from_uint(key.font_size_bits),
    key.font_weight,
    bin,
    if key.has_fake_italic() {
      1
    } else {
      0
    },
  )
  guard image.length() > 16 else { return None }
  let width = read_i32_le(image, 8)
  let height = read_i32_le(image, 12)
  let pixels = image[16:]
  let color = pixels.length() == width * height * 4
  let tile = if color {
    atlas.insert_color(width, height, pixels)
  } else {
    atlas.insert(width, height, pixels)
  }
  tile.map(tile => {
    tile,
    left: read_i32_le(image, 0),
    top: read_i32_le(image, 4),
    color,
  })
}

///|
/// 不走 moon_swash 的字形：iOS 上由 CoreText 光栅化的字体，和 COLR v1 彩色字形。返回
/// `None` 表示交给 moon_swash，`Some(tile)` 是这里的结果（`tile` 为 `None` 表示光栅化失败）。
fn TextSystem::platform_tile(
  self : TextSystem,
  atlas : @scene.Atlas,
  key : @cosmic.CacheKey,
) -> GlyphTile?? {
  if self.needs_coretext(key.font_id) {
    Some(self.coretext_tile(atlas, key))
  } else {
    self.colr_tile(atlas, key)
  }
}
