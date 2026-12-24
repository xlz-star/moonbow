// 回退字体的选择：文字呈现的符号用不用 emoji 字体、汉字按哪个语言挑字体。字体全部在这里
// 生成（方块字形，只有字符映射和名字不同），结果与本机装了什么字体无关。

///|
let test_units_per_em = 1000

///|
let test_ascent = 800

///|
let test_descent = 200

///|
priv struct FontWriter {
  buf : Buffer
}

///|
fn FontWriter::u8(self : FontWriter, v : Int32) -> Unit {
  self.buf.write_byte((v & 0xFF).to_byte())
}

///|
fn FontWriter::u16(self : FontWriter, v : Int32) -> Unit {
  self.u8(v >> 8)
  self.u8(v)
}

///|
fn FontWriter::u32(self : FontWriter, v : Int32) -> Unit {
  self.u16(v >> 16)
  self.u16(v)
}

///|
fn table(build : (FontWriter) -> Unit) -> Bytes {
  let w = { buf: Buffer(), }
  build(w)
  w.buf.to_bytes()
}

///|
/// 方块字形：一条四个点的轮廓，全部在曲线上。
fn box_glyph() -> Bytes {
  table(w => {
    w.u16(1)
    w.u16(0)
    w.u16(-test_descent)
    w.u16(test_units_per_em)
    w.u16(test_ascent)
    w.u16(3)
    w.u16(0)
    for _ in 0..<4 {
      w.u8(0x01)
    }
    for dx in [0, 0, test_units_per_em, 0] {
      w.u16(dx)
    }
    for
      dy in [
        -test_descent,
        test_ascent + test_descent,
        0,
        -(test_ascent + test_descent),
      ] {
      w.u16(dy)
    }
    w.u16(0)
  })
}

///|
fn utf16be(s : String) -> Bytes {
  table(w => {
    for i in 0..<s.length() {
      w.u16(s.code_unit_at(i).to_int())
    }
  })
}

///|
/// `alias` 是字体的另一个族名（WWS 族名），不是首选的那个。
fn name_table(family : String, postscript : String, alias? : String) -> Bytes {
  let names = [(1, family), (2, "Regular"), (4, family), (6, postscript)]
  if alias is Some(name) {
    names.push((21, name))
  }
  let strings = names.map(entry => utf16be(entry.1))
  table(w => {
    w.u16(0)
    w.u16(names.length())
    w.u16(6 + 12 * names.length())
    let mut offset = 0
    for i, entry in names {
      w.u16(3)
      w.u16(1)
      w.u16(0x409)
      w.u16(entry.0)
      w.u16(strings[i].length())
      w.u16(offset)
      offset += strings[i].length()
    }
    for s in strings {
      w.buf.write_bytesview(s)
    }
  })
}

///|
/// 字符映射（格式 12，支持补充平面）：`codes`（升序）都映射到方块字形 1。
fn cmap_table(codes : Array[Int32]) -> Bytes {
  table(w => {
    w.u16(0)
    w.u16(1)
    w.u16(3)
    w.u16(10)
    w.u32(12)
    w.u16(12)
    w.u16(0)
    w.u32(16 + 12 * codes.length())
    w.u32(0)
    w.u32(codes.length())
    for code in codes {
      w.u32(code)
      w.u32(code)
      w.u32(1)
    }
  })
}

///|
fn checksum(data : Bytes) -> Int32 {
  let mut sum = 0U
  let mut i = 0
  while i < data.length() {
    let mut word = 0U
    for k in 0..<4 {
      word = word << 8
      if i + k < data.length() {
        word = word | data[i + k].to_uint()
      }
    }
    sum = sum + word
    i += 4
  }
  sum.reinterpret_as_int()
}

///|
fn square_font(
  family : String,
  codes : Array[Int32],
  postscript~ : String = "SquareTest-Regular",
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  alias? : String,
) -> Bytes {
  let glyph = box_glyph()
  let glyph_len = (glyph.length() + 3) / 4 * 4
  let glyf = table(w => {
    for _ in 0..<2 {
      w.buf.write_bytesview(glyph)
      for _ in glyph.length()..<glyph_len {
        w.u8(0)
      }
    }
  })
  let loca = table(w => {
    for offset in [0, glyph_len, 2 * glyph_len, 2 * glyph_len] {
      w.u32(offset)
    }
  })
  let head = table(w => {
    w.u32(0x00010000)
    w.u32(0x00010000)
    w.u32(0)
    w.u32(0x5F0F3CF5)
    w.u16(0x000B)
    w.u16(test_units_per_em)
    for _ in 0..<4 {
      w.u32(0)
    }
    w.u16(0)
    w.u16(-test_descent)
    w.u16(test_units_per_em)
    w.u16(test_ascent)
    w.u16(0)
    w.u16(8)
    w.u16(2)
    w.u16(1)
    w.u16(0)
  })
  let hhea = table(w => {
    w.u32(0x00010000)
    w.u16(test_ascent)
    w.u16(-test_descent)
    w.u16(0)
    w.u16(test_units_per_em)
    w.u16(0)
    w.u16(0)
    w.u16(test_units_per_em)
    w.u16(1)
    w.u16(0)
    w.u16(0)
    for _ in 0..<4 {
      w.u16(0)
    }
    w.u16(0)
    w.u16(3)
  })
  let hmtx = table(w => {
    for _ in 0..<3 {
      w.u16(test_units_per_em)
      w.u16(0)
    }
  })
  let maxp = table(w => {
    w.u32(0x00010000)
    w.u16(3)
    w.u16(4)
    w.u16(1)
    w.u16(0)
    w.u16(0)
    w.u16(2)
    for _ in 0..<9 {
      w.u16(0)
    }
  })
  let os2 = table(w => {
    w.u16(4)
    w.u16(test_units_per_em)
    w.u16(weight)
    w.u16(5)
    w.u16(0)
    for v in [650, 600, 0, 75, 650, 600, 0, 350, 50, 250, 0] {
      w.u16(v)
    }
    for _ in 0..<10 {
      w.u8(0)
    }
    w.u32(1)
    w.u32(0)
    w.u32(0)
    w.u32(0)
    for c in "MBTS" {
      w.u8(c.to_int())
    }
    w.u16(if italic { 0x01 } else { 0x40 })
    w.u16(0x20)
    w.u16(0x7E)
    w.u16(test_ascent)
    w.u16(-test_descent)
    w.u16(0)
    w.u16(test_ascent)
    w.u16(test_descent)
    w.u32(1)
    w.u32(0)
    w.u16(test_ascent)
    w.u16(test_ascent)
    w.u16(0)
    w.u16(0x20)
    w.u16(0)
  })
  let post = table(w => {
    w.u32(0x00030000)
    w.u32(0)
    w.u16(-100)
    w.u16(50)
    w.u32(1)
    for _ in 0..<4 {
      w.u32(0)
    }
  })
  // 表目录按标签排序
  let tables = [
    ("OS/2", os2),
    ("cmap", cmap_table(codes)),
    ("glyf", glyf),
    ("head", head),
    ("hhea", hhea),
    ("hmtx", hmtx),
    ("loca", loca),
    ("maxp", maxp),
    ("name", name_table(family, postscript, alias?)),
    ("post", post),
  ]
  table(w => {
    w.u32(0x00010000)
    w.u16(tables.length())
    w.u16(128)
    w.u16(3)
    w.u16(tables.length() * 16 - 128)
    let mut offset = 12 + 16 * tables.length()
    for entry in tables {
      let (tag, data) = entry
      for c in tag {
        w.u8(c.to_int())
      }
      w.u32(checksum(data))
      w.u32(offset)
      w.u32(data.length())
      offset += (data.length() + 3) / 4 * 4
    }
    for entry in tables {
      let data = entry.1
      w.buf.write_bytesview(data)
      for _ in data.length()..<((data.length() + 3) / 4 * 4) {
        w.u8(0)
      }
    }
  })
}

///|
/// 只装给定合成字体的文字系统：(族名, PostScript 名, 有字形的码点)，按数组顺序加载，
/// 默认字体是第一个。按 Linux 的回退字体列表挑字体。
fn square_text(fonts : Array[(String, String, Array[Int32])]) -> TextSystem {
  let text = TextSystem::new()
  for font in fonts {
    let (family, postscript, codes) = font
    text.load_font(square_font(family, codes, postscript~))
  }
  text.set_default_family(fonts[0].0)
  text.font_system = text.font_system.set_fallback_profile(Unix)
  text
}

///|
/// `content` 的第一个字形用的是哪个字体族。
fn family_of(
  text : TextSystem,
  content : String,
  weight~ : Int32 = 400,
) -> String raise {
  let layout = text.layout(content, TextStyle::new(weight~))
  guard layout.lines.get(0) is Some(line) &&
    line.glyphs.get(0) is Some(glyph) &&
    text.font_system.get_font_entry(glyph.font_id) is Some(entry) else {
    fail("没有字形：\{content}")
  }
  entry.family_name()
}

///|
let square_latin : (String, String, Array[Int32]) = (
  "Square Latin",
  "SquareLatin",
  [0x20, 0x61],
)

///|
/// “☀”“⚠”“⚡”都有的彩色字体。
let square_emoji : (String, String, Array[Int32]) = (
  "Noto Color Emoji",
  "NotoColorEmoji",
  [0x2600, 0x26A0, 0x26A1],
)

///|
/// 只有“⚠”“⚡”的文字符号字体。
let square_symbols : (String, String, Array[Int32]) = (
  "Square Symbols",
  "SquareSymbols",
  [0x26A0, 0x26A1],
)

///|
test "默认按文字呈现的符号用文字字体，与字体的加载顺序无关" {
  for
    fonts in [
      [square_latin, square_emoji, square_symbols],
      [square_latin, square_symbols, square_emoji],
    ] {
    let text = square_text(fonts)
    assert_eq(family_of(text, "⚠"), "Square Symbols")
    assert_eq(family_of(text, "⚠\u{FE0F}"), "Noto Color Emoji")
    // 默认按 emoji 呈现的字符：文字字体有也用彩色的，U+FE0E 要求文字样式
    assert_eq(family_of(text, "⚡"), "Noto Color Emoji")
    assert_eq(family_of(text, "⚡\u{FE0E}"), "Square Symbols")
    // 没有任何文字字体带的符号才用 emoji 字体
    assert_eq(family_of(text, "☀"), "Noto Color Emoji")
  }
}

///|
test "只有 emoji 字体带的文字符号不算已有字形，还会去找文字字体" {
  let text = square_text([square_latin, square_emoji])
  assert_false(text.has_glyph(0x26A0))
  assert_true(text.has_glyph(0x26A1))
}

///|
test "汉字和全角标点按界面语言挑字体，换语言后缓存的排版失效" {
  // “直”和“。”。日文字体最先加载：不按语言挑的话会落到它上面
  let han = [0x3002, 0x76F4]
  let fonts = [square_latin]
  for region in ["JP", "KR", "SC", "TC", "HK"] {
    fonts.push(("Noto Sans CJK \{region}", "NotoSansCJK\{region}", han))
  }
  let text = square_text(fonts)
  for
    entry in [
      ("zh-Hans-CN", "SC"),
      ("ja-JP", "JP"),
      ("zh-Hant-TW", "TC"),
      ("zh-Hant-HK", "HK"),
      ("ko-KR", "KR"),
      ("en-US", "SC"),
    ] {
    let (tag, region) = entry
    text.set_locale(tag)
    assert_eq(family_of(text, "直"), "Noto Sans CJK \{region}")
    assert_eq(family_of(text, "。"), "Noto Sans CJK \{region}")
    // 这些字体没有粗体，仍按语言挑
    assert_eq(family_of(text, "直", weight=700), "Noto Sans CJK \{region}")
  }
  // 默认字体本身就是某个地区的中日韩字体时，换成当前语言的那一个
  text.set_default_family("Noto Sans CJK SC")
  text.set_locale("ja")
  assert_eq(family_of(text, "直"), "Noto Sans CJK JP")
}

///|
test "语言标签归到汉字地区" {
  let text = TextSystem::new()
  for
    entry in [
      ("zh", "zh-CN"),
      ("zh-Hant", "zh-TW"),
      ("zh-TW", "zh-TW"),
      ("zh-Hans-HK", "zh-CN"),
      ("zh-Hant-MO", "zh-HK"),
      ("yue", "zh-HK"),
      ("ja-JP", "ja"),
      ("ko", "ko"),
      ("ar-EG", "zh-CN"),
    ] {
    text.set_locale(entry.0)
    assert_eq(text.locale(), entry.1)
  }
}

///|
/// `content` 逐个字形用的字体（PostScript 名）。
fn fonts_of(
  text : TextSystem,
  content : String,
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  family~ : String = "",
) -> Array[String] {
  let out = []
  let style = TextStyle::new(weight~, italic~, family~)
  for line in text.layout(content, style).lines {
    for glyph in line.glyphs {
      if text.font_system.get_font_entry(glyph.font_id) is Some(entry) {
        out.push(entry.postscript_name())
      }
    }
  }
  out
}

///|
test "同一段文字符号用哪个系统字体，与之前排过什么无关，粗体也一样" {
  let symbols = "⚠ ☀ ↗ ✔ ❤ ©"
  let fresh = () => {
    let text = TextSystem::new()
    text.load_system_fonts() |> ignore
    text
  }
  for weight in [400, 700] {
    let expected = fonts_of(fresh(), symbols, weight~)
    // 键帽、彩色字符、别的符号、汉字各自会触发回退字体加载
    for
      before in [
        "😀 1️⃣ ✅ 🇨🇳", "✔", "你好 ①", "한국어 かな",
      ] {
      for before_weight in [400, 700] {
        let used = fresh()
        used.layout(before, TextStyle::new(weight=before_weight)) |> ignore
        assert_eq(
          fonts_of(used, symbols, weight~),
          expected,
          msg="先显示 \{before}（\{before_weight}），再显示 \{weight}",
        )
      }
    }
  }
}

///|
test "系统给单个符号指定的字体：优先于加载更早的字体，只管指定给它的符号" {
  let codes = [0x2600, 0x26A0]
  let text = square_text([
    square_latin,
    ("Early", "Early", codes),
    ("Warning", "Warning", codes),
    ("Warning Bold", "WarningBold", codes),
  ])
  assert_eq(fonts_of(text, "☀⚠"), ["Early", "Early"])
  let text = square_text([
    square_latin,
    ("Early", "Early", codes),
    ("Warning", "Warning", codes),
    ("Warning Bold", "WarningBold", codes),
  ])
  text.font_system.set_char_font(0x26A0, 2, 3)
  assert_eq(fonts_of(text, "☀⚠"), ["Early", "Warning"])
  assert_eq(fonts_of(text, "a⚠ ☀⚠"), [
    "SquareLatin", "Warning", "SquareLatin", "Early", "Warning",
  ])
  assert_eq(fonts_of(text, "☀⚠", weight=700), ["Early", "WarningBold"])
}

///|
test "等宽字体没有粗体：粗体文字仍用它，不落到别的字体上" {
  let text = square_text([square_latin])
  let codes = [0x69, 0x6D, 0x76F4]
  text.load_font(square_font("Square Mono", codes, postscript="SquareMono"))
  text.load_font(square_font("Sys SC", codes, postscript="SysSC", weight=700))
  text.font_system = text.font_system.set_fallback_profile(Unix)
  text.set_monospace_family("Square Mono")
  for _ in 0..<2 {
    assert_eq(fonts_of(text, "im", weight=700, family=monospace), [
      "SquareMono", "SquareMono",
    ])
    // 显示过中日韩文字以后也一样
    text.use_locale_family("Sys SC")
    text.finish_frame()
    text.finish_frame()
  }
}

///|
test "韩文、假名用哪个系统字体，与之前用过什么语言无关，粗体也一样" {
  for entry in [("ko", "한글"), ("ja", "かな")] {
    let (locale, content) = entry
    let fresh = TextSystem::new()
    fresh.load_system_fonts() |> ignore
    let switched = TextSystem::new()
    switched.load_system_fonts() |> ignore
    switched.set_locale(locale)
    switched.layout(content, TextStyle::new()) |> ignore
    switched.set_locale("zh-CN")
    for weight in [400, 700] {
      assert_eq(
        (locale, weight, fonts_of(switched, content, weight~)),
        (locale, weight, fonts_of(fresh, content, weight~)),
      )
    }
  }
}

///|
test "假名跟着语言挑字体，与切过哪些语言无关" {
  let cases : Array[(@cosmic.FallbackProfile, String, String)] = [
    (Windows, "Yu Gothic", "Microsoft YaHei UI"),
    (Unix, "Noto Sans CJK JP", "Noto Sans CJK SC"),
    (MacOS, "Hiragino Sans", "PingFang SC"),
  ]
  for entry in cases {
    let (profile, japanese, chinese) = entry
    // 日文字体排在中文字体前面：只靠加载顺序挑的话，简体中文下也会选到它
    let text = square_text([
      square_latin,
      (japanese, "SquareJapanese", [0x304B, 0x30AB]),
      (chinese, "SquareChinese", [0x304B, 0x30AB]),
    ])
    text.font_system = text.font_system.set_fallback_profile(profile)
    for locale in ["zh-CN", "ja", "zh-CN"] {
      text.set_locale(locale)
      let expected = if locale == "ja" { japanese } else { chinese }
      for kana in ["か", "カ"] {
        assert_eq((locale, family_of(text, kana)), (locale, expected))
      }
    }
  }
}

///|
test "键帽里的 U+FE0F 不占字形：字体映射了它，也不能隔开数字和 U+20E3" {
  let text = square_text([("Square Keys", "SquareKeys", [0x31, 0xFE0F, 0x20E3])])
  assert_eq(fonts_of(text, "1\u{FE0F}\u{20E3}").length(), 2)
}

///|
test "苹果回退表里的中文字体没有假名时用 Hiragino Sans，切过日文也不变" {
  // iOS 的苹方只有汉字。无关字体带假名而且先加载：只靠加载顺序挑的话会选到它
  let text = square_text([
    square_latin,
    ("Square Symbols", "SquareSymbols", [0x304B, 0x30AB]),
    ("Hiragino Sans", "SquareJapanese", [0x304B, 0x30AB]),
    ("PingFang SC", "SquareChinese", [0x76F4]),
  ])
  text.font_system = text.font_system.set_fallback_profile(MacOS)
  for locale in ["zh-CN", "ja", "zh-CN"] {
    text.set_locale(locale)
    for kana in ["か", "カ"] {
      assert_eq((locale, family_of(text, kana)), (locale, "Hiragino Sans"))
    }
  }
}

///|
/// 简体中文下、系统匹配器挑了 `Sys SC` 的文字系统；Noto 合集还没加载。
fn system_cjk_text(codes : Array[Int32]) -> TextSystem {
  let text = square_text([square_latin, ("Sys SC", "SysSC", codes)])
  text.use_locale_family("Sys SC")
  text
}

///|
/// 之后才加载一份合成字体（如同中日韩合集）。
fn load_later(text : TextSystem, family : String, codes : Array[Int32]) -> Unit {
  text.load_font(square_font(family, codes, postscript=family))
  text.font_system = text.font_system.set_fallback_profile(Unix)
}

///|
test "中日韩合集后来才加载：汉字、假名、标点仍用系统给当前语言挑的字体" {
  // 合成字体的码点要从小到大
  let codes = [0x3002, 0x304B, 0x30AB, 0x76F4]
  let text = system_cjk_text(codes)
  load_later(text, "Noto Sans CJK SC", codes)
  for content in ["直", "か", "カ", "。"] {
    assert_eq((content, family_of(text, content)), (content, "Sys SC"))
  }
}

///|
test "指定的字体缺英文字母：显示过中日韩文字后仍用界面字体，不用中文字体" {
  let text = square_text([
    square_latin,
    ("Square Icons", "SquareIcons", [0x2714]),
    ("Sys SC", "SysSC", [0x61, 0x76F4]),
  ])
  for _ in 0..<2 {
    assert_eq(fonts_of(text, "a", family="Square Icons"), ["SquareLatin"])
    text.use_locale_family("Sys SC")
    text.finish_frame()
    text.finish_frame()
  }
}

///|
test "系统匹配器给的族名字体里没有：不拿它当族名" {
  let text = square_text([square_latin])
  text.load_font(
    square_font("系统简体", [0x76F4], postscript="SysSC", alias="Sys SC"),
  )
  let family_in = name => FoundFont::parse("/f.ttf\n\n" + name).family_in(text)
  assert_eq(family_in(".AppleSystemUIFont"), None)
  assert_eq(family_in("Square Latin"), Some("Square Latin"))
  assert_eq(family_in("Sys SC"), Some("Sys SC"))
}

///|
test "苹果系统上指定的字体缺英文字母：用系统界面字体，不用先加载的等宽字体" {
  for ui in [".SF NS", ".SF UI"] {
    let text = square_text([
      ("Square Icons", "SquareIcons", [0x2714]),
      ("Menlo", "Menlo-Regular", [0x61]),
      (ui, "SFUI", [0x61]),
    ])
    text.font_system = text.font_system.set_fallback_profile(MacOS)
    assert_eq((ui, fonts_of(text, "a")), (ui, ["SFUI"]))
  }
}

///|
test "带圈符号、全角货币符号、长音符，以及没有韩文字体时的谚文，用当前语言的字体" {
  let codes = [0x30FC, 0x3231, 0xD55C, 0xFFE5]
  let text = square_text([
    square_latin,
    ("Square Other", "SquareOther", codes),
    ("Sys SC", "SysSC", codes),
  ])
  text.use_locale_family("Sys SC")
  for content in ["ー", "㈱", "한", "￥"] {
    assert_eq((content, family_of(text, content)), (content, "Sys SC"))
  }
}

///|
test "匹配器给的族名不是字体的首选族名：照样按它判断缺不缺字形" {
  let text = square_text([square_latin, ("Sys KR", "SysKR", [0x304B])])
  text.load_font(
    square_font("系统简体", [0x76F4], postscript="SysSC", alias="Sys SC"),
  )
  text.font_system = text.font_system.set_fallback_profile(Unix)
  text.use_locale_family("Sys SC")
  assert_eq(family_of(text, "直"), "系统简体")
  // 假名只在先加载的韩文字体里：不能直接用它，要按日语去查
  let probed : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  text.load_fallback_fonts("直か", 0, probed)
  assert_eq(probed.length(), 1)
}

///|
test "匹配器对每种语言都给合集里的日文那一面：换成当前语言那一面" {
  let faces = [
    ("zh-CN", "SC"),
    ("ja", "JP"),
    ("ko", "KR"),
    ("zh-TW", "TC"),
    ("zh-HK", "HK"),
    ("zh-CN", "SC"),
  ]
  let text = square_text(
    [
      square_latin,
      ..["JP", "KR", "SC", "TC", "HK"].map(region => {
        ("Noto Sans CJK \{region}", "NotoSansCJK\{region}", [0x304B, 0x76F4])
      }),
    ],
  )
  for face in faces {
    let (locale, region) = face
    text.set_locale(locale)
    text.use_locale_family("Noto Sans CJK JP")
    for content in ["直", "か"] {
      assert_eq(
        (locale, family_of(text, content)),
        (locale, "Noto Sans CJK \{region}"),
      )
    }
  }
}

///|
test "切到日文、繁体再切回简体中文：汉字和假名用回原来的字体" {
  for other in [("ja", "Noto Sans CJK JP"), ("zh-TW", "Sys TC")] {
    let (locale, family) = other
    let codes = [0x304B, 0x76F4]
    let text = system_cjk_text(codes)
    text.set_locale(locale)
    load_later(text, "Noto Sans CJK SC", codes)
    load_later(text, family, codes)
    text.use_locale_family(family)
    assert_eq(family_of(text, "直"), family)
    text.set_locale("zh-CN")
    text.use_locale_family("Sys SC")
    assert_eq((locale, family_of(text, "直")), (locale, "Sys SC"))
    assert_eq((locale, family_of(text, "か")), (locale, "Sys SC"))
  }
}

///|
test "当前语言字体缺的汉字：别的语言的字体里有也向系统查询，落点固定" {
  // “⺀”“體”只在繁体字体里：切过繁体和没切过都要查，不能直接用它
  let text = system_cjk_text([0x76F4])
  load_later(text, "Sys TC", [0x2E80, 0x304B, 0x3400, 0x76F4, 0x9AD4])
  let probed : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  let probes = content => {
    text.load_fallback_fonts(content, 0, probed)
    probed.length()
  }
  assert_eq(probes("直"), 0)
  assert_eq(probes("\u{2E80}"), 1)
  // 哪个字体都没有的字（未分配码点）和它在同一个查询段里，仍然要查
  assert_eq(probes("\u{2FE0}"), 2)
  // 同一段里先查过别的字，假名仍按日语单独查
  assert_eq(probes("\u{3400}"), 3)
  assert_eq(probes("か"), 4)
  // 查询加载了合集之后，固定用当前语言那一面
  assert_eq(probes("體"), 5)
  load_later(text, "Noto Sans CJK SC", [0x9AD4])
  assert_eq(family_of(text, "體體"), "Noto Sans CJK SC")
}

///|
test "谚文：简体中文下用内置的韩文族，韩语下用系统给韩语挑的字体" {
  let text = square_text([
    square_latin,
    ("Sys SC", "SysSC", [0xD55C]),
    ("Sys KR", "SysKR", [0xD55C]),
    ("Noto Sans CJK KR", "NotoKR", [0xD55C]),
  ])
  let probes = () => {
    let probed : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
    text.load_fallback_fonts("한한", 0, probed)
    probed.length()
  }
  text.use_locale_family("Sys SC")
  assert_eq(family_of(text, "한"), "Noto Sans CJK KR")
  // 中文字体自带谚文也要查一次，不然韩文字体要等用过韩语才加载
  assert_eq(probes(), 1)
  text.set_locale("ko")
  text.use_locale_family("Sys KR")
  assert_eq(family_of(text, "한"), "Sys KR")
  assert_eq(probes(), 0)
}

///|
test "苹方界面版汉字偏窄：PingFang 有这个字重时用 PingFang，没有时仍用界面版" {
  // 合成字体没有可变轴，PingFang 只有常规体，相当于它够不到 700
  for entry in [("zh-CN", "SC"), ("zh-TW", "TC"), ("zh-HK", "HK")] {
    let (locale, region) = entry
    let text = square_text([
      square_latin,
      (".PingFang UI \{region}", "UI\{region}", [0x76F4]),
      ("PingFang \{region}", "Plain\{region}", [0x76F4]),
    ])
    text.font_system = text.font_system.set_fallback_profile(MacOS)
    text.set_locale(locale)
    text.use_locale_family(".PingFang UI \{region}")
    assert_eq(family_of(text, "直"), "PingFang \{region}")
    assert_eq(family_of(text, "直", weight=700), ".PingFang UI \{region}")
  }
}

///|
test "应用声明的字体族：各文件按自己的字重和斜体选，自带的名字仍然可用" {
  let text = square_text([square_latin])
  // 排过一次的文字在注册后要换成声明的字体
  assert_eq(fonts_of(text, "a", family="Brand"), ["SquareLatin"])
  for
    face in [
      ("Acme Sans", "AcmeRegular", 400, false),
      ("Acme Sans Black", "AcmeBold", 700, false),
      ("Acme Sans", "AcmeItalic", 400, true),
      ("Acme Sans Black", "AcmeBoldItalic", 700, true),
    ] {
    let (own, postscript, weight, italic) = face
    let data = square_font(own, [0x61], postscript~, weight~, italic~)
    assert_eq(text.load_font_family(data, family="Brand"), Some(own))
  }
  assert_eq(fonts_of(text, "a", family="Brand"), ["AcmeRegular"])
  assert_eq(fonts_of(text, "a", family="Brand", weight=700), ["AcmeBold"])
  assert_eq(fonts_of(text, "a", family="Brand", italic=true), ["AcmeItalic"])
  assert_eq(fonts_of(text, "a", family="Brand", weight=700, italic=true), [
    "AcmeBoldItalic",
  ])
  assert_eq(fonts_of(text, "a", family="Acme Sans Black", weight=700), [
    "AcmeBold",
  ])
  // 没指定字体族的文字不受影响，声明的字体没有的字符照常回退
  assert_eq(fonts_of(text, "a"), ["SquareLatin"])
  assert_eq(fonts_of(text, " ", family="Brand"), ["SquareLatin"])
}

///|
test "应用声明的字体和系统字体重名：不论谁先加载、有没有更合适的字重，都用声明的" {
  let system = square_font("Brand", [0x61], postscript="SystemBold", weight=700)
  let own = square_font("Acme Sans", [0x61], postscript="Acme")
  for system_first in [true, false] {
    let text = square_text([square_latin])
    if system_first {
      text.load_font(system)
    }
    text.load_font_family(own, family="Brand") |> ignore
    if !system_first {
      text.load_font(system)
    }
    for weight in [400, 700] {
      assert_eq(
        (system_first, weight, fonts_of(text, "a", family="Brand", weight~)),
        (system_first, weight, ["Acme"]),
      )
    }
  }
  // 不给 family 时只按自带的名字匹配
  let text = square_text([square_latin])
  text.load_font_family(system) |> ignore
  assert_eq(fonts_of(text, "a", family="Brand", weight=700), ["SystemBold"])
}
