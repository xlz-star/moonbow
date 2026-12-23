// 浏览器后端：页面没有可枚举的系统字体。宿主（`@web`）用 `TextSystem::load_font_family`
// 提供随页面发布的字体；这些字体都没有的字素簇（中日韩文字、emoji 等）交给宿主登记的
// 提供者，用浏览器的系统字体量宽、光栅化（见 `TextSystem::set_glyph_provider`）。

///|
/// 提供者光栅化出的一个字素簇。位置单位是设备像素。
pub(all) struct GlyphImage {
  /// 位图左边缘相对笔位置的偏移
  left : Int32
  /// 位图顶边到基线的距离
  top : Int32
  width : Int32
  height : Int32
  /// 为真时 `pixels` 是非预乘 RGBA8（emoji 等彩色字形），否则是 8 位覆盖率
  color : Bool
  pixels : Bytes
}

///|
#derive(Eq, Hash)
priv struct ExternalKey {
  text : String
  weight : Int32
  italic : Bool
  /// 同一个汉字的写法随语言不同
  lang : String
}

///|
/// 浏览器后端的字体状态：已经问过提供者的字素簇。下标就是外部字形的编号。
priv struct FontLoader {
  ids : @hashmap.HashMap[ExternalKey, @cosmic.ExternalGlyph]
  glyphs : Array[ExternalKey]
  /// 现在按哪个地区挑汉字字形，见 `TextSystem::locale`
  mut lang : String
  mut rasterize : ((String, Int32, Bool, Float, String) -> GlyphImage?)?
  /// 图集里外部字形索引的拥有者
  owner : Ref[Unit]
}

///|
fn FontLoader::new() -> FontLoader {
  {
    ids: @hashmap.HashMap([]),
    glyphs: [],
    lang: "zh-CN",
    rasterize: None,
    owner: Ref(()),
  }
}

///|
/// 浏览器里没有 `trak` 字距表。
fn FontLoader::tracking(_self : FontLoader, _font_size : Float) -> Double? {
  None
}

///|
/// 浏览器里换地区没有字体要重新加载：之后的字素簇带着新语言问提供者。键里有语言，原来
/// 量过、画过的留着，切回去直接用。
fn TextSystem::reset_locale_fonts(self : TextSystem) -> Unit {
  self.loader.lang = self.font_system.locale()
}

///|
/// 字素簇的外部字形；第一次见到时问提供者量宽。编号超过 16 位的部分放进负的 `font_id`。
fn FontLoader::intern(
  self : FontLoader,
  key : ExternalKey,
  measure : (String, Int32, Bool, String) -> Double,
) -> @cosmic.ExternalGlyph {
  if self.ids.get(key) is Some(glyph) {
    return glyph
  }
  let index = self.glyphs.length()
  self.glyphs.push(key)
  let glyph : @cosmic.ExternalGlyph = {
    font_id: -1 - (index >> 16),
    glyph_id: index & 0xFFFF,
    advance: Float::from_double(
      measure(key.text, key.weight, key.italic, key.lang),
    ),
  }
  self.ids.set(key, glyph)
  glyph
}

///|
/// 登记系统字形提供者：已加载字体都没有的字素簇由它处理。要在第一次排版之前登记。
///
/// - `measure(cluster, weight, italic, lang)`：前进宽度（em）。每个组合只调用一次。
/// - `rasterize(cluster, weight, italic, size, lang)`：按设备像素字号 `size` 画出字素簇，
///   没有墨迹时返回 `None`。每个组合、每个字号只调用一次。
///
/// `lang` 是 `TextSystem::locale`（`zh-CN`、`zh-TW`、`zh-HK`、`ja`、`ko`），提供者按它挑
/// 汉字字形。
pub fn TextSystem::set_glyph_provider(
  self : TextSystem,
  measure : (String, Int32, Bool, String) -> Double,
  rasterize : (String, Int32, Bool, Float, String) -> GlyphImage?,
) -> Unit {
  let loader = self.loader
  loader.rasterize = Some(rasterize)
  self.font_system.set_external_glyphs((text, weight, italic) => {
    let lang = loader.lang
    Some(loader.intern({ text, weight, italic, lang, }, measure))
  })
}

///|
/// 浏览器里没有系统字体可以加载，返回 0。字体由宿主用 `TextSystem::load_font_family`
/// 提供。
pub fn TextSystem::load_system_fonts(_self : TextSystem) -> Int32 {
  0
}

///|
/// 浏览器里没有延迟加载的字体，见文件开头的说明。
fn TextSystem::load_deferred_fonts(
  _self : TextSystem,
  _text : String,
  _style : TextStyle,
  _runs : Array[TextRun],
) -> Unit {

}

///|
/// 外部字形在某个图集里的光栅化结果，按 (编号, 字号) 索引。
priv extenum @scene.AtlasCache += {
  External(@hashmap.HashMap[(Int32, UInt32), GlyphTile?])
}

///|
/// 外部字形（`font_id` 为负）由提供者画；其余由 moon_swash 光栅化，返回 `None`。
///
/// 提供者只按整像素画：各个子像素档位共用一张位图，过半的档位右移一个像素。
fn TextSystem::platform_tile(
  self : TextSystem,
  atlas : @scene.Atlas,
  key : @cosmic.CacheKey,
) -> GlyphTile?? {
  guard key.font_id < 0 else { return None }
  guard atlas.cache(self.loader.owner, () => External(@hashmap.HashMap([])))
    is External(cache) else {
    abort("字形索引类型不匹配")
  }
  let index = ((-1 - key.font_id) << 16) | key.glyph_id
  let slot = (index, key.font_size_bits)
  let tile = match cache.get(slot) {
    Some(tile) => tile
    None => {
      let tile = self.rasterize_external(
        atlas,
        self.loader.glyphs[index],
        Float::reinterpret_from_uint(key.font_size_bits),
      )
      cache.set(slot, tile)
      tile
    }
  }
  match key.x_bin {
    Two | Three => Some(tile.map(g => { ..g, left: g.left + 1, }))
    Zero | One => Some(tile)
  }
}

///|
fn TextSystem::rasterize_external(
  self : TextSystem,
  atlas : @scene.Atlas,
  key : ExternalKey,
  size : Float,
) -> GlyphTile? {
  guard self.loader.rasterize is Some(rasterize) else { return None }
  guard rasterize(key.text, key.weight, key.italic, size, key.lang)
    is Some(image) else {
    return None
  }
  let tile = if image.color {
    atlas.insert_color(image.width, image.height, image.pixels[:])
  } else {
    atlas.insert(image.width, image.height, image.pixels[:])
  }
  tile.map(tile => {
    tile,
    left: image.left,
    top: image.top,
    color: image.color,
  })
}
