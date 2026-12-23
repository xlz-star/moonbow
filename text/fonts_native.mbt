///|
/// 系统字体的按需加载状态。回退字体、斜体字体、macOS 的等宽和中文字体都不在启动时
/// 加载，文本里第一次用到时才加载（见 `load_system_fonts`）。
priv struct FontLoader {
  /// 还没加载的回退字体，文本里第一次出现它覆盖的字符时才加载
  pending_fonts : Array[PendingFont]
  mut pending_mac_mono : Bool
  mut pending_mac_cjk : Bool
  /// 当前语言的中日韩字体还没加载：第一次出现中日韩文字时加载
  mut pending_locale_cjk : Bool
  /// 系统匹配器给当前语言挑的中日韩字体；缺不缺中日韩字形按它判断，还没挑时为 `None`
  mut locale_font : @cosmic.FontEntry?
  /// 加载过系统字体；换语言时才需要按新语言另找字体
  mut system_fonts : Bool
  /// Linux 的符号字体还没加载：第一次出现文字符号时加载
  mut pending_symbol_fonts : Bool
  /// Linux 上装了的符号字体，按优先顺序
  symbol_fonts : Array[SymbolFont]
  /// 默认字体的 `trak` 字距表，见 `tracking.mbt`
  mut tracking : Tracking?
  /// 斜体字体：第一次排斜体文字时才加载
  pending_italic : Array[FontSource]
  /// 已经加载的字体文件，同一个文件不重复加载；值是它的第一个字体的编号
  loaded_files : @hashmap.HashMap[String, Int32]
  /// 调用 `load_system_fonts` 后启用 Linux 和移动端的系统回退，记录查过的码点或字符段。
  mut fallback_probed : @hashmap.HashMap[Int32, Bool]?
  /// iOS 上需要由 CoreText 光栅化的字体（`hvgl` 轮廓或 `sbix` 位图）。
  coretext_fonts : @hashmap.HashMap[Int32, Bool]
  /// 带 COLR v1 彩色字形的字体，不带的记 `None`，见 `colr.mbt`。
  colr_fonts : @hashmap.HashMap[Int32, ColrFont?]
}

///|
fn FontLoader::new() -> FontLoader {
  {
    pending_fonts: [],
    pending_mac_mono: false,
    pending_mac_cjk: false,
    pending_locale_cjk: false,
    locale_font: None,
    system_fonts: false,
    pending_symbol_fonts: false,
    symbol_fonts: [],
    tracking: None,
    pending_italic: [],
    loaded_files: @hashmap.HashMap([]),
    fallback_probed: None,
    coretext_fonts: @hashmap.HashMap([]),
    colr_fonts: @hashmap.HashMap([]),
  }
}

///|
/// 默认字体在 `font_size` 下的字距（em）。
fn FontLoader::tracking(self : FontLoader, font_size : Float) -> Double? {
  self.tracking.map(t => t.em_at(font_size.to_double()))
}

///|
/// 向系统查询字体：Linux 问 fontconfig，Android 问 AFontMatcher，鸿蒙用系统字体描述符，iOS 问 CoreText。
priv struct FontQuery {
  /// 族名或 `sans-serif`、`monospace`、`emoji` 这样的通用族；空串不限
  family : String
  /// 语言标签，空串不限。fontconfig 用 `zh-cn`，移动端用 `zh-Hans`。
  lang : String
  /// CSS 字重，400 为常规，700 为粗体
  weight : Int32
  italic : Bool
  /// 按这个码点选择回退字体，0 表示只查询字体族和样式
  code : Int32
}

///|
fn FontQuery::new(
  family : String,
  lang~ : String = "",
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  code~ : Int32 = 0,
) -> FontQuery {
  { family, lang, weight, italic, code, }
}

///|
/// 一份字体文件在哪里。
priv enum FontSource {
  /// 候选路径，取第一个存在的
  Files(Array[String])
  /// 加载时才向系统查询，启动时不为用不到的字体付出查询的代价
  Query(FontQuery)
}

///|
/// 按需加载的回退字体：文本里出现 `covers` 认可、而已加载的文字字体里又没有字形的字符时
/// 才加载。要按彩色显示的字符（见 `is_color_emoji`）一出现就加载，不看文字字体有没有它们：
/// 系统的符号字体里有这些字符的单色字形，不这样做就画不出彩色 emoji。
priv struct PendingFont {
  source : FontSource
  /// 粗体在单独的文件里时跟着一起加载，不然粗体字只能画成常规体
  bold : FontSource?
  covers : (Int32) -> Bool
}

///|
/// 通常按 emoji 显示的字符（表情、符号、旗帜、肤色、ZWJ 序列等）。
fn is_emoji(code : Int32) -> Bool {
  (code >= 0x1F000 && code <= 0x1FAFF) ||
  (code >= 0x2600 && code <= 0x27BF) ||
  (code >= 0x2B00 && code <= 0x2BFF) ||
  (code >= 0x2300 && code <= 0x23FF) ||
  code == 0xFE0F
}

///|
/// 一定按彩色 emoji 显示的字符：默认按 emoji 呈现的那些（见
/// `@cosmic.is_emoji_presentation`），以及要求 emoji 呈现的 U+FE0F。“✓”“★”“⚠”这类默认按
/// 文字呈现的符号不在内，由文字和符号字体负责。
fn is_color_emoji(code : Int32) -> Bool {
  code == 0xFE0F || @cosmic.is_emoji_presentation(code)
}

///|
/// 中日韩文字、标点和全角符号：同一个码点的字形随地区不同，按界面语言挑字体。
fn is_cjk(code : Int32) -> Bool {
  (code >= 0x1100 && code <= 0x11FF) ||
  (code >= 0x2E80 && code <= 0x9FFF) ||
  (code >= 0xA960 && code <= 0xA97F) ||
  (code >= 0xAC00 && code <= 0xD7FF) ||
  (code >= 0xF900 && code <= 0xFAFF) ||
  (code >= 0xFE30 && code <= 0xFE4F) ||
  (code >= 0xFF00 && code <= 0xFFEF) ||
  (code >= 0x20000 && code <= 0x3FFFF)
}

///|
fn is_hebrew(code : Int32) -> Bool {
  (code >= 0x0590 && code <= 0x05FF) || (code >= 0xFB1D && code <= 0xFB4F)
}

///|
fn is_arabic(code : Int32) -> Bool {
  (code >= 0x0600 && code <= 0x06FF) ||
  (code >= 0x0750 && code <= 0x077F) ||
  (code >= 0x08A0 && code <= 0x08FF) ||
  (code >= 0xFB50 && code <= 0xFDFF) ||
  (code >= 0xFE70 && code <= 0xFEFF)
}

///|
fn is_hangul(code : Int32) -> Bool {
  (code >= 0x1100 && code <= 0x11FF) ||
  (code >= 0x3130 && code <= 0x318F) ||
  (code >= 0xA960 && code <= 0xA97F) ||
  (code >= 0xAC00 && code <= 0xD7FF) ||
  (code >= 0xFFA0 && code <= 0xFFDC)
}

///|
/// 平假名、片假名及扩展、半角片假名。假名标点（“、。「」・”等）不算。
fn is_kana(code : Int32) -> Bool {
  (code >= 0x3041 && code <= 0x309F) ||
  (code >= 0x30A1 && code <= 0x30FA) ||
  (code >= 0x30FC && code <= 0x30FF) ||
  (code >= 0x31F0 && code <= 0x31FF) ||
  (code >= 0xFF66 && code <= 0xFF9F) ||
  (code >= 0x1AFF0 && code <= 0x1B16F)
}

///|
fn is_thai(code : Int32) -> Bool {
  code >= 0x0E00 && code <= 0x0E7F
}

///|
/// 天城文、孟加拉文、泰米尔文、泰卢固文等印度系文字（U+0900–U+0DFF）。
fn is_indic(code : Int32) -> Bool {
  code >= 0x0900 && code <= 0x0DFF
}

///|
fn is_devanagari(code : Int32) -> Bool {
  code >= 0x0900 && code <= 0x097F
}

///|
fn is_regional_indicator(code : Int32) -> Bool {
  code >= 0x1F1E6 && code <= 0x1F1FF
}

///|
/// 文本里的这个字符需不需要找回退字体：控制字符、零宽字符、方向标记、变体选择符
/// 和私用区没有字形可找。
fn needs_fallback_font(code : Int32) -> Bool {
  match code {
    0..<=0x9F
    | 0x200B..<=0x200F
    | 0x2028..<=0x202E
    | 0x2060..<=0x206F
    | 0xE000..<=0xF8FF
    | 0xFE00..<=0xFE0F
    | 0xFEFF => false
    _ => true
  }
}

///|
/// 回退字体的查询单位：同一个单位里的字符只问一次回退字体。一般按 128 个码点
/// 划分，一个字体通常能覆盖整段文字；中日韩文字按 4096 个码点划分，不然汉字
/// 在没有中文字体的系统上每一段都要查一遍。符号逐个查：相邻的符号常常分在不同字体里，
/// 按段查的话，有没有某个字形取决于同一段里先出现了谁。
fn fallback_block(code : Int32) -> Int32 {
  if code >= 0x2000 && code <= 0x2BFF {
    0x200000 + code
  } else if code >= 0x2E80 && code < 0xD800 {
    -(code >> 12) - 1
  } else {
    code >> 7
  }
}

///|
/// 这个字体里有没有 `code` 的字形。
fn font_maps(font : @cosmic.FontEntry, code : Int32) -> Bool {
  font.charmap_proxy().materialize(font.font()).map(code.reinterpret_as_uint()) !=
  0
}

///|
/// 已加载的字体里有没有能画 `code` 的字形。默认按文字呈现的字符不算 emoji 字体里的：
/// 彩色字体有“⚠”“☀”的字形不代表不用再找文字字体，不然画成什么样取决于之前出现过什么。
fn TextSystem::has_glyph(self : TextSystem, code : Int32) -> Bool {
  if self.coverage.get(code) is Some(found) {
    return found
  }
  let color = is_color_emoji(code)
  let found = self.font_system
    .fonts()
    .iter()
    .any(font => (color || font.not_emoji()) && font_maps(font, code))
  self.coverage.set(code, found)
  found
}

///|
/// macOS 系统 UI 字体（拉丁文字）。
let mac_ui_font : String = "/System/Library/Fonts/SFNS.ttf"

///|
/// 等宽字体（`TextStyle` 的 `family` 为 `monospace` 时用）。
let mac_mono_font : String = "/System/Library/Fonts/SFNSMono.ttf"

///|
/// 斜体，第一次排斜体文字时才加载。
let mac_italic_fonts : Array[String] = [
  "/System/Library/Fonts/SFNSItalic.ttf", "/System/Library/Fonts/SFNSMonoItalic.ttf",
]

///|
/// 苹方随系统作为可下载资源安装，路径里带哈希，需要在这个目录下搜索。
let mac_asset_root : String = "/System/Library/AssetsV2"

///|
/// 日文字体（Hiragino Sans），常规体和粗体。
let mac_japanese_fonts : Array[String] = [
  "/System/Library/Fonts/ヒラギノ角ゴシック W4.ttc", "/System/Library/Fonts/ヒラギノ角ゴシック W7.ttc",
]

///|
let mac_korean_font : String = "/System/Library/Fonts/AppleSDGothicNeo.ttc"

///|
/// 找不到苹方时用的中文字体。
let mac_cjk_fallbacks : Array[String] = [
  "/System/Library/Fonts/Hiragino Sans GB.ttc", "/System/Library/Fonts/STHeiti Medium.ttc",
]

///|
/// 以 0 结尾的 UTF-8，给原生层用。
fn c_string(text : String) -> Bytes {
  let buffer = Buffer()
  buffer.write_bytesview(@utf8.encode(text))
  buffer.write_byte(b'\x00')
  buffer.to_bytes()
}

///|
#borrow(family, lang)
extern "C" fn find_font_ffi(
  family : Bytes,
  lang : Bytes,
  weight : Int32,
  italic : Int32,
  code : Int32,
) -> Bytes = "gpui_text_find_font"

///|
/// 向 CoreText 要字体数据（iOS）：读不了字体文件时，把这一个字体的各张表拼成一份
/// 字体数据。
#borrow(family, lang)
extern "C" fn font_data_ffi(
  family : Bytes,
  lang : Bytes,
  weight : Int32,
  italic : Int32,
  code : Int32,
) -> Bytes = "gpui_text_font_data"

///|
/// 查询找到的字体。
priv struct FoundFont {
  /// 字体文件的路径（iOS 上字体没有文件时是 `coretext:` 加字体名）
  path : String
  /// 非空表示这份字体读不了文件（iOS 的应用沙盒不让读），内容是字体的指纹，要改用
  /// `FontQuery::table_data` 取字体数据，指纹用来识别同一个字体；读得了文件时为空
  face : String
  /// 匹配到的字体族名；Android 上是 `#` 加它在合集里的序号（见 `FoundFont::family_in`）
  family : String
  /// 鸿蒙会在查询时检查 cmap，直接沿用命中字体的映射和实际族名。
  ohos : OhosFace?
}

///|
/// 解析原生层给的查询结果：`路径\n指纹\n字体面`（见 `system_fonts.c` 的 `make_found`）。
fn FoundFont::parse(text : String) -> FoundFont {
  let parts = text.split("\n").map(part => part.to_owned()).to_array()
  {
    path: parts[0],
    face: parts.get(1).unwrap_or(""),
    family: parts.get(2).unwrap_or(""),
    ohos: None,
  }
}

///|
/// 匹配到的字体的编号，它的文件没加载时为 `None`。合集文件整个加载进 `system`，Android 给
/// 序号、fontconfig 给族名，按它从里面认出匹配到的那个。
fn FoundFont::id_in(self : FoundFont, system : TextSystem) -> Int32? {
  let fonts = system.font_system.fonts()
  guard system.loader.loaded_files.get(self.path) is Some(base) &&
    base < fonts.length() else {
    return None
  }
  if self.family.has_prefix("#") {
    let mut index = 0
    for c in self.family[1:] {
      index = index * 10 + (c.to_int() - '0'.to_int())
    }
    return if base + index < fonts.length() { Some(base + index) } else { None }
  }
  let mut id = base
  while id < fonts.length() && (id == base || fonts[id].source_index > 0) {
    if fonts[id].family_name() == self.family {
      return Some(id)
    }
    id += 1
  }
  Some(base)
}

///|
/// 匹配到的字体的族名。
fn FoundFont::family_in(self : FoundFont, system : TextSystem) -> String? {
  if self.family.is_empty() {
    return None
  }
  if self.family.has_prefix("#") {
    return self
      .id_in(system)
      .map(id => system.font_system.fonts()[id].family_name())
  }
  // iOS 的系统界面字体在 CoreText 里叫 `.AppleSystemUIFont`，字体文件里没有这个族名。拿它
  // 当默认字体族会选不到字体，英文就落到回退列表里的等宽字体上
  if system.font_system.select_family(Name(self.family)) is Some(_) {
    Some(self.family)
  } else {
    None
  }
}

///|
/// 向系统查询字体；找不到、不是能加载的字体格式时为 `None`。
fn FontQuery::lookup(self : FontQuery) -> FoundFont? {
  if current_os is Ohos {
    return ohos_fonts()
      .lookup(self)
      .map(font => {
        path: font.path,
        face: "",
        family: font.family,
        ohos: Some(font),
      })
  }
  let found = find_font_ffi(
    c_string(self.family),
    c_string(self.lang),
    self.weight,
    if self.italic {
      1
    } else {
      0
    },
    self.code,
  )
  if found.length() == 0 {
    return None
  }
  Some(FoundFont::parse(@utf8.decode_lossy(found)))
}

///|
/// 向 CoreText 要这个查询对应的字体数据，失败为 `None`。
fn FontQuery::table_data(self : FontQuery) -> Bytes? {
  let data = font_data_ffi(
    c_string(self.family),
    c_string(self.lang),
    self.weight,
    if self.italic {
      1
    } else {
      0
    },
    self.code,
  )
  if data.length() == 0 {
    None
  } else {
    Some(data)
  }
}

///|
fn FontSource::resolve(self : FontSource) -> String? {
  match self {
    Files(paths) => {
      for path in paths {
        if @fs.path_exists(path) {
          return Some(path)
        }
      }
      None
    }
    Query(query) =>
      match query.lookup() {
        Some(found) => Some(found.path)
        None => None
      }
  }
}

///|
/// macOS 的回退字体，都在文本里第一次用到时才加载。彩色 emoji 字体（sbix
/// 位图）约 190 MB；韩文、希伯来文和阿拉伯文 SF 和苹方都不包含，没有它们会画成方块。
/// “✓”“★”“☀”这类默认按文字呈现的符号，SF 和苹方没有时用 Apple Symbols、Zapf Dingbats，
/// 排在 emoji 字体前面，不会因为它们加载 emoji 字体。
let mac_pending_fonts : Array[PendingFont] = [
  {
    source: Files(["/System/Library/Fonts/Apple Symbols.ttf"]),
    bold: None,
    covers: code => is_symbol(code) && !is_color_emoji(code),
  },
  {
    source: Files(["/System/Library/Fonts/ZapfDingbats.ttf"]),
    bold: None,
    covers: code => is_dingbat(code) && !is_color_emoji(code),
  },
  {
    source: Files(["/System/Library/Fonts/Apple Color Emoji.ttc"]),
    bold: None,
    covers: is_emoji,
  },
  {
    source: Files(["/System/Library/Fonts/AppleSDGothicNeo.ttc"]),
    bold: None,
    covers: is_hangul,
  },
  {
    source: Files(["/System/Library/Fonts/SFHebrew.ttf"]),
    bold: None,
    covers: is_hebrew,
  },
  {
    source: Files(["/System/Library/Fonts/SFArabic.ttf"]),
    bold: None,
    covers: is_arabic,
  },
]

///|
/// 箭头、杂项技术符号、几何图形、杂项符号等。
fn is_symbol(code : Int32) -> Bool {
  code >= 0x2100 && code <= 0x2BFF
}

///|
/// Linux 上用来画文字符号的字体族，和 `@font_fallback.common_fallback_family_names` 里的次序
/// 相同。
let linux_symbol_families : Array[String] = [
  "DejaVu Sans", "FreeSans", "DejaVu Sans Mono", "FreeMono", "Noto Sans Symbols",
  "Noto Sans Symbols 2",
]

///|
/// Linux 上装了的一个符号字体族，常规体已经加载。
priv struct SymbolFont {
  family : String
  regular : Int32
  /// 粗体的编号，第一次用到时才查；没有粗体时和常规体相同
  mut bold : Int32?
}

///|
/// 把装了的符号字体一次加载齐，之后每个符号按这个顺序取第一个有它的（见
/// `TextSystem::assign_symbol_font`）。
fn TextSystem::load_linux_symbol_fonts(self : TextSystem) -> Unit {
  self.loader.pending_symbol_fonts = false
  for name in linux_symbol_families {
    let query = FontQuery::new(name)
    // fontconfig 总会给一个替代字体，族名对得上才是装了这一个
    if query.lookup() is Some(found) && found.family == name {
      self.load_found_font(query, found) |> ignore
      if found.id_in(self) is Some(regular) {
        self.loader.symbol_fonts.push({ family: name, regular, bold: None, })
      }
    }
  }
}

///|
/// 查询字体，没加载过就加载，返回它的编号。
fn TextSystem::find_font(self : TextSystem, query : FontQuery) -> Int32? {
  guard query.lookup() is Some(found) else { return None }
  self.load_found_font(query, found) |> ignore
  found.id_in(self)
}

///|
/// 定下文字符号 `code` 用哪个字体（常规体和粗体），与之前加载过什么无关：Linux 先看装了的
/// 符号字体，都没有它时问 fontconfig；Android 直接问系统。查询带上界面语言，单独出现的符号和
/// 夹在汉字里的才会用同一套字体，也才有粗体。
fn TextSystem::assign_symbol_font(self : TextSystem, code : Int32) -> Unit {
  let usable = id => {
    let font = self.font_system.fonts()[id]
    font.not_emoji() && font_maps(font, code)
  }
  for font in self.loader.symbol_fonts {
    if usable(font.regular) {
      let bold = match font.bold {
        Some(id) => id
        None => {
          let id = self
            .find_font(FontQuery::new(font.family, weight=700))
            .unwrap_or(font.regular)
          font.bold = Some(id)
          id
        }
      }
      self.font_system.set_char_font(
        code,
        font.regular,
        if usable(bold) {
          bold
        } else {
          font.regular
        },
      )
      return
    }
  }
  let query = FontQuery::new("sans-serif", lang=self.matcher_lang(), code~)
  guard self.find_font(query) is Some(regular) && usable(regular) else {
    return
  }
  let bold = match self.find_font({ ..query, weight: 700, }) {
    Some(id) if usable(id) => id
    _ => regular
  }
  self.font_system.set_char_font(code, regular, bold)
}

///|
fn is_dingbat(code : Int32) -> Bool {
  code >= 0x2700 && code <= 0x27BF
}

///|
/// 在 `AssetsV2/com_apple_MobileAsset_Font*/<哈希>.asset/AssetData/` 下找苹方。
fn find_pingfang() -> String? {
  let roots = @fs.read_dir(mac_asset_root) catch { _ => return None }
  for root in roots {
    if !root.has_prefix("com_apple_MobileAsset_Font") {
      continue
    }
    let root_path = mac_asset_root + "/" + root
    let assets = @fs.read_dir(root_path) catch { _ => continue }
    for asset in assets {
      let path = root_path + "/" + asset + "/AssetData/PingFang.ttc"
      if @fs.path_exists(path) {
        return Some(path)
      }
    }
  }
  None
}

///|
/// Windows 上同一族字体的各个字体文件名（在字体目录下），空串表示这一族没有
/// 这个样式。Windows 的字体不是可变字体，粗体、斜体各是一个文件。
priv struct WindowsFamily {
  regular : String
  bold : String
  italic : String
  bold_italic : String
}

///|
fn WindowsFamily::new(
  regular : String,
  bold~ : String = "",
  italic~ : String = "",
  bold_italic~ : String = "",
) -> WindowsFamily {
  { regular, bold, italic, bold_italic, }
}

///|
/// Windows 的系统 UI 字体（拉丁文字、希腊文、西里尔文、希伯来文、阿拉伯文）：
/// Segoe UI，缺失时用 Arial。第一个找得到常规体的族生效。
let windows_ui_families : Array[WindowsFamily] = [
  WindowsFamily::new(
    "segoeui.ttf",
    bold="segoeuib.ttf",
    italic="segoeuii.ttf",
    bold_italic="segoeuiz.ttf",
  ),
  WindowsFamily::new(
    "arial.ttf",
    bold="arialbd.ttf",
    italic="ariali.ttf",
    bold_italic="arialbi.ttf",
  ),
]

///|
/// 等宽字体（`TextStyle` 的 `family` 为 `monospace` 时用）：Consolas，缺失时依次
/// 用 Courier New、Lucida Console。
let windows_mono_families : Array[WindowsFamily] = [
  WindowsFamily::new(
    "consola.ttf",
    bold="consolab.ttf",
    italic="consolai.ttf",
    bold_italic="consolaz.ttf",
  ),
  WindowsFamily::new(
    "cour.ttf",
    bold="courbd.ttf",
    italic="couri.ttf",
    bold_italic="courbi.ttf",
  ),
  WindowsFamily::new("lucon.ttf"),
]

///|
/// 中文字体：微软雅黑，缺失时依次用等线、宋体、黑体、微软正黑体，再不行用
/// 日文、韩文字体（汉字至少画得出来）。
let windows_cjk_families : Array[WindowsFamily] = [
  WindowsFamily::new("msyh.ttc", bold="msyhbd.ttc"),
  WindowsFamily::new("msyh.ttf", bold="msyhbd.ttf"),
  WindowsFamily::new("Deng.ttf", bold="Dengb.ttf"),
  WindowsFamily::new("simsun.ttc"),
  WindowsFamily::new("simhei.ttf"),
  WindowsFamily::new("msjh.ttc", bold="msjhbd.ttc"),
  WindowsFamily::new("YuGothR.ttc", bold="YuGothB.ttc"),
  WindowsFamily::new("meiryo.ttc", bold="meiryob.ttc"),
  WindowsFamily::new("malgun.ttf", bold="malgunbd.ttf"),
]

///|
extern "C" fn windows_font_dir_ffi(user : Int32) -> Bytes = "gpui_text_windows_font_dir"

///|
/// Windows 的字体目录：系统目录，然后是当前用户安装字体的目录。
fn windows_font_dirs() -> Array[String] {
  let dirs = []
  for user in 0..<2 {
    let bytes = windows_font_dir_ffi(user)
    if bytes.length() > 0 {
      dirs.push(@utf8.decode_lossy(bytes))
    }
  }
  dirs
}

///|
/// 在各个字体目录下找 `names` 里的文件：按文件名的顺序，同名的先找系统目录。
fn windows_source(dirs : Array[String], names : Array[String]) -> FontSource {
  let paths = []
  for name in names {
    for dir in dirs {
      paths.push(dir + "\\" + name)
    }
  }
  Files(paths)
}

///|
/// Windows 的回退字体，文本里第一次用到时才加载。Segoe UI 已经有拉丁、希腊、
/// 西里尔、希伯来和阿拉伯文字，其余文字和彩色 emoji 要靠这些字体。
fn windows_pending_fonts(dirs : Array[String]) -> Array[PendingFont] {
  [
    {
      source: windows_source(dirs, ["seguiemj.ttf"]),
      bold: None,
      covers: is_emoji,
    },
    {
      source: windows_source(dirs, ["malgun.ttf"]),
      bold: Some(windows_source(dirs, ["malgunbd.ttf"])),
      covers: is_hangul,
    },
    {
      source: windows_source(dirs, ["LeelawUI.ttf", "leelawad.ttf"]),
      bold: Some(windows_source(dirs, ["LeelaUIb.ttf", "leelawdb.ttf"])),
      covers: is_thai,
    },
    {
      // 新版 Windows 的 Nirmala.ttc 里已经有粗体
      source: windows_source(dirs, ["Nirmala.ttf", "Nirmala.ttc"]),
      bold: Some(windows_source(dirs, ["NirmalaB.ttf"])),
      covers: is_indic,
    },
  ]
}

///|
#borrow(path)
extern "C" fn map_file_ffi(path : Bytes) -> Bytes = "gpui_text_map_file"

///|
/// 读字体文件：优先只读映射进内存（见 `map_file.c`），映射失败时整份读进来。
fn read_font_file(path : String) -> Bytes? {
  let mapped = map_file_ffi(c_string(path))
  if mapped.length() > 0 {
    return Some(mapped)
  }
  Some(@fs.read_file_to_bytes(path)) catch {
    _ => None
  }
}

///|
/// 加载一份字体文件。同一个文件只加载一次，已经加载过时返回 `false`。
fn TextSystem::load_font_file(self : TextSystem, path : String) -> Bool {
  if self.loader.loaded_files.get(path) is Some(_) {
    return false
  }
  guard read_font_file(path) is Some(data) else { return false }
  self.loader.loaded_files.set(path, self.font_count())
  self.load_font(data)
  true
}

///|
/// 加载查询找到的字体。能读文件就整个文件加载（TTC 里的各个字体一起进来）；读不了
/// 文件（iOS 的应用沙盒不让读系统字体目录）时，改让 CoreText 把这一个字体的各张表
/// 拼成字体数据，同一个字体（常规体、粗体是同一份可变字体）按指纹只加载一次。
fn TextSystem::load_found_font(
  self : TextSystem,
  query : FontQuery,
  found : FoundFont,
) -> Bool {
  if self.loader.loaded_files.get(found.path) is Some(_) {
    return false
  }
  if found.ohos is Some(font) {
    self.loader.loaded_files.set(found.path, self.font_count())
    self.load_font(font.charmap.data)
    return true
  }
  if found.face.is_empty() {
    return self.load_font_file(found.path)
  }
  let key = found.path + "#" + found.face
  if self.loader.loaded_files.get(key) is Some(_) {
    return false
  }
  guard query.table_data() is Some(data) else { return false }
  self.loader.loaded_files.set(key, self.font_count())
  self.load_font(data)
  true
}

///|
/// 加载 `source` 指的字体。成功时返回匹配的族名（系统没给时取文件里第一个族名）；
/// 没找到、已经加载过或者读不出字体时返回 `None`。
fn TextSystem::load_source(self : TextSystem, source : FontSource) -> String? {
  let before = self.font_count()
  let mut matched = None
  let loaded = match source {
    Files(_) => source.resolve() is Some(path) && self.load_font_file(path)
    Query(query) => {
      guard query.lookup() is Some(found) else { return None }
      matched = Some(found)
      self.load_found_font(query, found)
    }
  }
  guard loaded && self.font_count() > before else { return None }
  if matched is Some(found) && found.family_in(self) is Some(family) {
    return Some(family)
  }
  Some(self.font_system.fonts()[before].family_name())
}

///|
/// 加载系统字体，返回成功加载的文件数。
///
/// - macOS：先加载 SF。首次需要等宽、中文或缺失的符号时加载 SF Mono、苹方等字体。
/// - Windows：Segoe UI（拉丁文字）、Consolas（等宽）、微软雅黑（中文）和 Segoe
///   UI Symbol（符号），各自的粗体一并加载。
/// - Linux：fontconfig 里的 `sans-serif`（拉丁文字）、`monospace`（等宽）和中文
///   字体，各自的粗体一并加载；默认字体已经有汉字时不再另加中文字体。
/// - Android：AFontMatcher 按族名和样式匹配系统无衬线、等宽字体，用简体中文的
///   语言标签匹配汉字。可变字体的各个字重共用一份文件。
/// - 鸿蒙：从系统字体描述符中选择 HarmonyOS Sans、等宽字体和简体中文字体。
///   按文件加载可变字体与 TTC，码点覆盖以排版器实际读取的字符映射为准。
/// - iOS：CoreText 给出的系统 UI 字体（SF）、等宽字体（Menlo）和中文字体（苹方），
///   不猜路径，系统说在哪就读哪；应用沙盒读不了文件时，改让 CoreText 交出字体的
///   各张表。系统 UI 字体是可变字体，常规体和粗体是同一份。苹方的轮廓是 Apple
///   的 `hvgl`，moon_skrifa 画不了，字形改由 CoreText 光栅化，见 `coretext_tile`。
///
/// 加到 UI 字体时把它设为默认字体。斜体和 emoji 等回退字体只记下来源，第一次
/// 用到时再加载（不计入返回值）：macOS 还有希伯来文和阿拉伯文，Windows 还有
/// 韩文、泰文和印度系文字。遇到已加载字体没有的字符时，Linux 和移动端
/// 向系统查询回退字体。能读取的字体文件优先采用内存映射。
pub fn TextSystem::load_system_fonts(self : TextSystem) -> Int32 {
  self.loader.system_fonts = true
  self.loader.pending_locale_cjk = true
  match current_os {
    Apple => self.load_mac_fonts()
    Ios | Android | Ohos | Linux => self.load_query_fonts()
    Win32 => self.load_windows_fonts()
  }
}

///|
/// 换语言后（`TextSystem::set_locale`）下一次出现中日韩文字时按新语言找字体。
fn TextSystem::reset_locale_fonts(self : TextSystem) -> Unit {
  self.loader.pending_locale_cjk = self.loader.system_fonts
  self.loader.locale_font = None
  if self.loader.fallback_probed is Some(probed) {
    probed.clear()
  }
}

///|
/// 记下系统匹配器给当前语言挑的中日韩字体 `family`：回退时排在内置族名前面，缺不缺
/// 中日韩字形也按它判断。匹配器给的不一定是字体的首选族名：iOS 苹方的首选族名是本地化的
/// `.蘋方 UI-簡`，匹配器给的是 `.PingFang UI SC`。fontconfig 没有按语言的偏好规则时，对每种
/// 语言都返回 Noto CJK 合集里的第一面（日文），所以还要换成当前语言那一面。
fn TextSystem::use_locale_family(self : TextSystem, family : String) -> Unit {
  let family = match self.localized_family(Name(family)) {
    Name(name) => name
    _ => family
  }
  self.font_system.set_locale(self.font_system.locale(), han_family=family)
  self.loader.locale_font = match self.font_system.select_family(Name(family)) {
    Some(id) => self.font_system.get_font_entry(id)
    None => None
  }
}

///|
/// 当前语言的中日韩字体里有没有 `code` 的字形；还没挑出这份字体时算有。
fn TextSystem::has_locale_glyph(self : TextSystem, code : Int32) -> Bool {
  guard self.loader.locale_font is Some(font) else { return true }
  font_maps(font, code)
}

///|
/// 系统匹配器认的语言标签。
fn TextSystem::matcher_lang(self : TextSystem) -> String {
  let locale = self.font_system.locale()
  if current_os is Linux {
    return locale.to_lower()
  }
  match locale {
    "zh-CN" => "zh-Hans"
    "zh-TW" => "zh-Hant"
    "zh-HK" => "zh-Hant-HK"
    _ => locale
  }
}

///|
/// 只有当前语言的字体里一定有的一个字符：假名、谚文、汉字。
fn TextSystem::cjk_sample(self : TextSystem) -> Int32 {
  match self.font_system.locale() {
    "ja" => 0x3042
    "ko" => 0xD55C
    _ => han_probe
  }
}

///|
/// 加载当前语言的中日韩字体：macOS 按固定路径，Windows 从字体目录，其他系统问匹配器。
/// 已经加载过的不再加载；匹配到的族名告诉 moon_cosmic，发行版或厂商换了字体时也选得中。
fn TextSystem::load_locale_cjk(self : TextSystem) -> Unit {
  self.loader.pending_locale_cjk = false
  let locale = self.font_system.locale()
  match current_os {
    Apple =>
      if locale == "ja" {
        for path in mac_japanese_fonts {
          self.load_font_file(path) |> ignore
        }
      } else {
        if locale == "ko" {
          self.load_font_file(mac_korean_font) |> ignore
        }
        // 韩文里 Apple SD Gothic Neo 没收的汉字用苹方
        if self.loader.pending_mac_cjk {
          self.load_mac_cjk()
        }
      }
    Win32 => {
      let families = match locale {
        "ja" => ["YuGothR.ttc", "meiryo.ttc"]
        "ko" => ["malgun.ttf"]
        "zh-TW" | "zh-HK" => ["msjh.ttc"]
        _ => ["msyh.ttc", "msyh.ttf"]
      }
      self.load_windows_locale_family(windows_font_dirs(), families)
    }
    Ios | Android | Ohos | Linux => {
      let query = FontQuery::new(
        "sans-serif",
        lang=self.matcher_lang(),
        code=self.cjk_sample(),
      )
      guard query.lookup() is Some(found) else { return }
      self.load_found_font(query, found) |> ignore
      if found.family_in(self) is Some(family) {
        self.use_locale_family(family)
      }
      self.load_source(Query({ ..query, weight: 700, })) |> ignore
    }
  }
}

///|
fn TextSystem::load_mac_fonts(self : TextSystem) -> Int32 {
  let mut loaded = 0
  if self.loader.loaded_files.contains(mac_ui_font) {
    return 0
  }
  if read_font_file(mac_ui_font) is Some(data) {
    self.loader.loaded_files.set(mac_ui_font, self.font_count())
    self.load_font(data)
    loaded += 1
    self.default_family = Name(".SF NS")
    self.loader.tracking = Tracking::parse(data)
  }
  self.loader.pending_mac_mono = true
  self.loader.pending_mac_cjk = true
  for font in mac_pending_fonts {
    if font.source.resolve() is Some(_) {
      self.loader.pending_fonts.push(font)
    }
  }
  for path in mac_italic_fonts {
    if @fs.path_exists(path) {
      self.loader.pending_italic.push(Files([path]))
    }
  }
  loaded
}

///|
fn TextSystem::load_mac_cjk(self : TextSystem) -> Unit {
  self.loader.pending_mac_cjk = false
  if find_pingfang() is Some(path) && self.load_font_file(path) {
    return
  }
  for path in mac_cjk_fallbacks {
    if self.load_font_file(path) {
      break
    }
  }
}

///|
/// 在 `dirs` 里找第一个有常规体的字体族，加载它的常规体和粗体，斜体记入待加载。
/// 返回加载的文件数和常规体的族名；一个族都找不到时是 `(0, None)`。
fn TextSystem::load_windows_family(
  self : TextSystem,
  dirs : Array[String],
  families : Array[WindowsFamily],
) -> (Int32, String?) {
  for family in families {
    let regular = windows_source(dirs, [family.regular])
    guard self.load_source(regular) is Some(name) else { continue }
    let mut loaded = 1
    if !family.bold.is_empty() &&
      self.load_source(windows_source(dirs, [family.bold])) is Some(_) {
      loaded += 1
    }
    for italic in [family.italic, family.bold_italic] {
      if italic.is_empty() {
        continue
      }
      let source = windows_source(dirs, [italic])
      if source.resolve() is Some(_) {
        self.loader.pending_italic.push(source)
      }
    }
    return (loaded, Some(name))
  }
  (0, None)
}

///|
/// 按当前语言找中日韩字体：`names` 里第一个存在的那一族，加载它的常规体和粗体（启动时
/// 加载过的不再加载）。
fn TextSystem::load_windows_locale_family(
  self : TextSystem,
  dirs : Array[String],
  names : Array[String],
) -> Unit {
  for name in names {
    for family in windows_cjk_families {
      guard family.regular == name else { continue }
      let regular = windows_source(dirs, [family.regular])
      guard regular.resolve() is Some(_) else { continue }
      self.load_source(regular) |> ignore
      if !family.bold.is_empty() {
        self.load_source(windows_source(dirs, [family.bold])) |> ignore
      }
      return
    }
  }
}

///|
fn TextSystem::load_windows_fonts(self : TextSystem) -> Int32 {
  let dirs = windows_font_dirs()
  let (ui_loaded, ui) = self.load_windows_family(dirs, windows_ui_families)
  let (mono_loaded, _) = self.load_windows_family(dirs, windows_mono_families)
  let (cjk_loaded, _) = self.load_windows_family(dirs, windows_cjk_families)
  let mut loaded = ui_loaded + mono_loaded + cjk_loaded
  if ui is Some(name) {
    self.default_family = Name(name)
  }
  // 符号字体（✓ ★ ⚠ 等）：Segoe UI 和微软雅黑没有这些字符
  if self.load_source(windows_source(dirs, ["seguisym.ttf"])) is Some(_) {
    loaded += 1
  }
  for font in windows_pending_fonts(dirs) {
    if font.source.resolve() is Some(_) {
      self.loader.pending_fonts.push(font)
    }
  }
  loaded
}

///|
/// 汉字“中”：默认字体里有它，就不必再加中文字体。
let han_probe : Int32 = 0x4E2D

///|
/// 向系统查询并加载字体：UI 字体、等宽字体各自的常规体和粗体，默认字体没有
/// 汉字时再按当前语言加中日韩字体。iOS 的系统 UI 字体
/// 带 `trak` 表（UIKit 和 CoreText 按字号加字距），照 macOS 的做法读出来交给塑形。
fn TextSystem::load_query_fonts(self : TextSystem) -> Int32 {
  self.loader.fallback_probed = Some(@hashmap.HashMap([]))
  self.loader.pending_symbol_fonts = current_os is Linux
  let mut loaded = 0
  let sans = FontQuery::new("sans-serif")
  let before = self.font_count()
  if self.load_source(Query(sans)) is Some(family) {
    loaded += 1
    self.default_family = Name(family)
    if current_os is Ios {
      self.loader.tracking = Tracking::parse(
        self.font_system.fonts()[before].source_data(),
      )
    }
  }
  if self.load_source(Query({ ..sans, weight: 700, })) is Some(_) {
    loaded += 1
  }
  let mono = FontQuery::new("monospace")
  if self.load_source(Query(mono)) is Some(family) {
    // 按匹配器给的族名选等宽字体：鸿蒙和不少 Linux 发行版的 Noto Sans Mono 没有设置
    // post.isFixedPitch，只靠字体自己的标记会退回比例字体。
    self.mono_family = Name(family)
    loaded += 1
  }
  if self.load_source(Query({ ..mono, weight: 700, })) is Some(_) {
    loaded += 1
  }
  if !self.has_glyph(han_probe) {
    let cjk = FontQuery::new(
      "sans-serif",
      lang=self.matcher_lang(),
      code=han_probe,
    )
    if self.load_source(Query(cjk)) is Some(_) {
      loaded += 1
    }
    if self.load_source(Query({ ..cjk, weight: 700, })) is Some(_) {
      loaded += 1
    }
  }
  self.loader.pending_italic.push(Query({ ..sans, italic: true, }))
  self.loader.pending_italic.push(Query({ ..sans, italic: true, weight: 700, }))
  self.loader.pending_italic.push(Query({ ..mono, italic: true, }))
  if current_os is Ohos {
    self.loader.pending_italic.push(
      Query({ ..mono, italic: true, weight: 700, }),
    )
  }
  // 鸿蒙和 Android 的旗帜在单独的彩色字体里，单色符号字体又有区域指示符的字形（虚线框里
  // 的字母），要单独查，不能等 `load_fallback_fonts` 发现缺字形。
  let separate_flags = current_os is Ohos || current_os is Android
  if separate_flags {
    self.loader.pending_fonts.push({
      source: Query(FontQuery::new("emoji", code=0x1F1E6)),
      bold: None,
      covers: is_regional_indicator,
    })
  }
  self.loader.pending_fonts.push({
    source: Query(FontQuery::new("emoji", code=0x1F600)),
    bold: None,
    covers: code => {
      is_color_emoji(code) && !(separate_flags && is_regional_indicator(code))
    },
  })
  loaded
}

///|
/// Linux 和移动端：文本里有已加载的字体都没有字形的字符，或者当前语言的字体没有字形的
/// 中日韩字符时，向系统查询回退字体。后一种不能因为别的语言的字体里有就不查，不然画成
/// 什么样取决于之前切过什么语言。假名按日语查、谚文按韩语查，其他汉字和标点按当前语言查。
/// 其他语言下谚文用内置的韩文族，中文字体自带谚文也要查一次，好让韩文字体先加载。
/// 鸿蒙在本地查询缓存的字符映射，同一段里的不同码点可由不同字体负责；其他系统
/// 每个查询单位（见 `fallback_block`）只调用一次系统匹配器。Linux、Android 和鸿蒙的文字符号
/// 另外逐个定下字体，见 `assign_symbol_font`。鸿蒙的天城文在别的字体里有字形也要查一次，
/// 见 `OhosFonts::lookup`。`start` 之前都是 ASCII。
fn TextSystem::load_fallback_fonts(
  self : TextSystem,
  text : String,
  start : Int32,
  probed : @hashmap.HashMap[Int32, Bool],
) -> Unit {
  for c in text[start:].iter() {
    let code = c.to_int()
    if !needs_fallback_font(code) {
      continue
    }
    // 符号每个都定下字体。已经有字形也要定：那个字形可能来自之前别的文字加载的字体
    if (current_os is Linux || current_os is Android || current_os is Ohos) &&
      is_symbol(code) &&
      !is_color_emoji(code) {
      let key = 0x1000000 + code
      if !probed.contains(key) {
        probed.set(key, true)
        self.assign_symbol_font(code)
      }
      continue
    }
    let loaded = self.has_glyph(code)
    let kana = is_kana(code)
    let hangul = is_hangul(code)
    let devanagari = current_os is Ohos && is_devanagari(code)
    if loaded &&
      !(hangul && self.font_system.locale() != "ko") &&
      !devanagari &&
      !((is_cjk(code) || kana) && !self.has_locale_glyph(code)) {
      continue
    }
    // 查询语言不同的、只是当前语言字体缺字的，各记各的：同一段里先查过别的字，
    // 不能挡住它们
    let space = if kana {
      0x800000
    } else if hangul {
      0xC00000
    } else if loaded {
      0x400000
    } else {
      0
    }
    // 谚文、天城文已经有字形时只为加载专门的字体，鸿蒙上也不用逐字查
    let per_code = current_os is Ohos && !((hangul || devanagari) && loaded)
    let key = space + (if per_code { code } else { fallback_block(code) })
    if probed.contains(key) {
      continue
    }
    probed.set(key, true)
    let family = if current_os is Ohos && is_color_emoji(code) {
      "emoji"
    } else {
      "sans-serif"
    }
    let lang = if kana {
      "ja"
    } else if hangul {
      "ko"
    } else if is_cjk(code) {
      self.matcher_lang()
    } else {
      ""
    }
    let query = FontQuery::new(family, lang~, code~)
    if self.load_source(Query(query)) is Some(_) &&
      (current_os is Linux || current_os is Android || current_os is Ohos) {
      // 部分系统把同一文字的常规体和粗体分成两个文件。这里不查粗体的话，粗体要等切到那种
      // 语言才加载，同一段粗体字前后会不一样。
      self.load_source(Query({ ..query, weight: 700, })) |> ignore
    }
  }
}

///|
/// 文本用到的字体里有还没加载的（macOS 的等宽和中文字体、按需查询的回退字体、
/// 斜体字体）时，在塑形前加载。
fn TextSystem::load_deferred_fonts(
  self : TextSystem,
  text : String,
  style : TextStyle,
  runs : Array[TextRun],
) -> Unit {
  if self.loader.pending_mac_mono &&
    (
      style.family == monospace ||
      style.family == ".SF NS Mono" ||
      runs
      .iter()
      .any(r => r.style.family == monospace || r.style.family == ".SF NS Mono")
    ) {
    self.loader.pending_mac_mono = false
    self.load_font_file(mac_mono_font) |> ignore
  }
  if self.loader.pending_mac_cjk &&
    (
      style.family.has_prefix("PingFang") ||
      runs.iter().any(r => r.style.family.has_prefix("PingFang"))
    ) {
    self.load_mac_cjk()
  }
  self.load_pending_fonts(text)
  if !self.loader.pending_italic.is_empty() &&
    (style.italic || runs.iter().any(run => run.style.italic)) {
    for source in self.loader.pending_italic {
      self.load_source(source) |> ignore
    }
    self.loader.pending_italic.clear()
  }
}

///|
/// 加载 `text` 用得到、还没加载的回退字体：当前语言的中日韩字体在第一次出现中日韩文字时
/// 加载；`pending_fonts` 里的要字符在它的范围里，而且按彩色显示（见 `is_color_emoji`，
/// 包括 U+FE0F）或者已加载的文字字体都没有这个字形。其他按需查询的字体见
/// `load_fallback_fonts`。
fn TextSystem::load_pending_fonts(self : TextSystem, text : String) -> Unit {
  if !self.loader.pending_mac_cjk &&
    !self.loader.pending_locale_cjk &&
    !self.loader.pending_symbol_fonts &&
    self.loader.pending_fonts.is_empty() &&
    self.loader.fallback_probed is None {
    return
  }
  // 系统延迟加载的字体均不覆盖 ASCII，避免按候选字体反复遍历普通标签。
  let mut start = 0
  while start < text.length() && text.code_unit_at(start) < 0x80 {
    start += 1
  }
  if start == text.length() {
    return
  }
  if self.loader.pending_locale_cjk &&
    text[start:].iter().any(c => is_cjk(c.to_int())) {
    self.load_locale_cjk()
  }
  if self.loader.pending_symbol_fonts &&
    text[start:]
    .iter()
    .any(c => {
      let code = c.to_int()
      is_symbol(code) && !is_color_emoji(code)
    }) {
    self.load_linux_symbol_fonts()
  }
  // 在彩色表情字体之前查找苹方，以保留普通符号的单色字形。
  if self.loader.pending_mac_cjk &&
    text[start:]
    .iter()
    .any(c => {
      let code = c.to_int()
      needs_fallback_font(code) &&
      !is_color_emoji(code) &&
      !is_hebrew(code) &&
      !is_arabic(code) &&
      !is_hangul(code) &&
      !self.has_glyph(code)
    }) {
    self.load_mac_cjk()
  }
  let mut i = 0
  while i < self.loader.pending_fonts.length() {
    let font = self.loader.pending_fonts[i]
    let needed = text[start:]
      .iter()
      .any(c => {
        let code = c.to_int()
        (font.covers)(code) && (is_color_emoji(code) || !self.has_glyph(code))
      })
    if needed {
      self.loader.pending_fonts.remove(i) |> ignore
      self.load_source(font.source) |> ignore
      if font.bold is Some(bold) {
        self.load_source(bold) |> ignore
      }
    } else {
      i += 1
    }
  }
  if self.loader.fallback_probed is Some(probed) {
    self.load_fallback_fonts(text, start, probed)
  }
}
