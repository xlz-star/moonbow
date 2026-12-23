///|
test "只改折行宽度时复用塑形结果，只新增排版条目" {
  let text = TextSystem::new()
  assert_true(text.load_system_fonts() > 0)
  let style = TextStyle::new()
  let content = "排版缓存 layout cache 测试"
  let narrow = text.layout(content, style, wrap_width=60.0)
  let wide = text.layout(content, style, wrap_width=500.0)
  assert_true(narrow.line_count() > 1)
  assert_eq(wide.line_count(), 1)
  assert_eq(text.shapes.current.length(), 1)
  assert_eq(text.layouts.current.length(), 2)
}

///|
fn loaded_system_text() -> TextSystem raise {
  let text = TextSystem::new()
  assert_true(text.load_system_fonts() > 0)
  text
}

///|
test "系统字体可用于界面、等宽文本及中文" {
  let text = TextSystem::new()
  let loaded = text.load_system_fonts()
  match current_os {
    Apple => {
      assert_true(loaded > 0)
      let before = text.font_count()
      text.layout("Hello", TextStyle::new()) |> ignore
      assert_eq(text.font_count(), before)
      let mono = TextStyle::new(family=monospace)
      let narrow = text.layout("iiii", mono).width()
      let wide = text.layout("WWWW", mono).width()
      assert_true(narrow > 0 && (wide - narrow).abs() < 0.01)
      text.layout("中文", TextStyle::new()) |> ignore
      assert_true(text.has_glyph(han_probe))
      assert_eq(text.load_system_fonts(), 0)
    }
    // Segoe UI、Consolas、微软雅黑，各自的粗体，再加符号字体
    Win32 => assert_true(loaded >= 3)
    // 装了哪些字体取决于系统，至少有 fontconfig 的默认无衬线字体
    Linux => assert_true(loaded > 0)
    Android => {
      assert_true(text.has_glyph(0x41))
      assert_true(text.has_glyph(han_probe))
      assert_true(
        text.font_system.fonts().iter().any(font => font.is_monospace()),
      )
    }
    Ohos => {
      assert_true(text.has_glyph(0x41))
      assert_true(text.has_glyph(han_probe))
      let mono = TextStyle::new(family=monospace)
      let narrow = text.layout("iiii", mono).width()
      let wide = text.layout("WWWW", mono).width()
      assert_true(narrow > 0.0 && (wide - narrow).abs() < 0.01)
    }
    // SF（含粗体）、Menlo（含粗体）、苹方：至少这三份
    Ios => assert_true(loaded >= 3)
  }
}

///|
test "鸿蒙：可变字体的粗体不重复加载，斜体与常规体分开匹配" {
  guard current_os is Ohos else { return }
  let regular = FontQuery::new("sans-serif")
  guard ohos_fonts().lookup(regular) is Some(upright) else {
    fail("缺少系统界面字体")
  }
  assert_eq(upright.family, "HarmonyOS Sans")
  assert_true(upright.attributes.style() is Normal)
  guard ohos_fonts().lookup({ ..regular, weight: 700, }) is Some(bold) else {
    fail("缺少粗体")
  }
  if upright.attributes.has_weight_variation() {
    assert_true(physical_equal(upright.charmap.data, bold.charmap.data))
  }
  guard ohos_fonts().lookup({ ..regular, italic: true, }) is Some(italic) else {
    fail("缺少斜体")
  }
  assert_true(italic.attributes.style() is Italic)
}

///|
test "鸿蒙：中英混排后能继续为其他文字和旗帜补字形" {
  guard current_os is Ohos else { return }
  let text = loaded_system_text()
  text.layout(
    "Hello 中文 שלום \u{1F600} \u{1F1E8}\u{1F1F3}",
    TextStyle::new(),
  )
  |> ignore
  for code in [0x41, han_probe, 0x05E9, 0x1F600, 0x1F1E8, 0x1F1F3] {
    assert_true(text.has_glyph(code))
  }
}

///|
test "鸿蒙：天城文有合字，先加载过 Noto Sans 也一样" {
  guard current_os is Ohos else { return }
  let text = loaded_system_text()
  // 这个字母只有 Noto Sans 有
  text.layout("ƀ", TextStyle::new()) |> ignore
  // र् 变成 म 上面的 reph，四个字符排成三个字形
  assert_eq(
    text.layout("धर्म", TextStyle::new()).lines[0].glyphs.length(),
    3,
  )
}

///|
test "旗帜：先显示过单色符号，仍用彩色字体画" {
  // Linux 上装了哪些字体不一定，Windows 的 emoji 字体没有旗帜
  guard current_os is Apple ||
    current_os is Ios ||
    current_os is Android ||
    current_os is Ohos else {
    return
  }
  let text = loaded_system_text()
  text.layout("⚠ ☀ ↗", TextStyle::new()) |> ignore
  let glyphs = text.layout("\u{1F1E8}\u{1F1F3}", TextStyle::new()).lines[0].glyphs
  assert_eq(glyphs.length(), 1)
  let key = glyphs[0].physical((0.0, 0.0), 1.0).cache_key
  assert_false(text.font_system.fonts()[key.font_id].not_emoji())
}

///|
test "鸿蒙：同一 TTC 的不同族只加载一次，中文匹配保留实际族名" {
  guard current_os is Ohos else { return }
  // 不同设备提供的合集不同，选一个含多个族、非首面含汉字的实际文件。
  let catalog = ohos_fonts()
  for name in catalog.names {
    guard catalog.families.get(name) is Some([file]) else { continue }
    let path = file.path.to_lower()
    guard path.has_suffix(".ttc") || path.has_suffix(".otc") else { continue }
    let faces = file.faces()
    guard faces.length() > 1 && faces[0].family != name else { continue }
    let query = FontQuery::new(name, code=han_probe)
    guard catalog.match_family(name, query) is Some(_) else { continue }
    let text = TextSystem::new()
    assert_eq(text.load_source(Query(query)), Some(name))
    assert_true(text.has_glyph(han_probe))
    let first = FontQuery::new(faces[0].family)
    if catalog.lookup(first) is Some(font) && font.path == file.path {
      assert_eq(text.load_source(Query(first)), None)
      assert_eq(text.font_count(), faces.length())
    }
    return
  }
}

///|
test "Android：中文粗体回退也能生成可见字形" {
  guard current_os is Android else { return }
  let text = loaded_system_text()
  for weight in [400, 600, 700, 800] {
    let style = TextStyle::new(font_size=17.0, weight~)
    let glyph = text.layout("中", style).lines[0].glyphs[0]
    let key = glyph.physical((0.0, 0.0), 2.625).cache_key
    let (_, pixels, _, _) = text.scaler
      .rasterize(text.font_system, key)
      .unwrap()
    assert_true(pixels.iter().any(p => p > 0))
  }
}

///|
test "可变字体：同一字形的粗体轮廓比常规体覆盖更多像素" {
  guard current_os is Apple || current_os is Ios else { return }
  let text = loaded_system_text()
  let ink = (weight : Int32) => {
    let style = TextStyle::new(font_size=34.0, weight~)
    let glyph = text.layout("A", style).lines[0].glyphs[0]
    let key = glyph.physical((0.0, 0.0), 3.0).cache_key
    let (_, pixels, _, _) = text.scaler
      .rasterize(text.font_system, key)
      .unwrap()
    let mut total = 0
    for pixel in pixels {
      total += pixel.to_int()
    }
    total
  }
  let regular = ink(400)
  let bold = ink(800)
  assert_true(bold > regular * 5 / 4)
  assert_eq(ink(400), regular)
}

///|
test "斜体在 `ital` 轴上的字体：斜体文字用斜的轮廓和斜体的步进，正体不受影响" {
  let text = TextSystem::new()
  text.load_font(ital_test_font)
  text.set_default_family("Moonbow Ital Test")
  // 返回步进和图块宽度
  let draw = (italic : Bool) => {
    let style = TextStyle::new(font_size=20.0, line_height=24.0, italic~)
    let glyph = text.layout("a", style).lines[0].glyphs[0]
    let key = glyph.physical((0.0, 0.0), 1.0).cache_key
    let (placement, _, _, _) = text.scaler
      .rasterize(text.font_system, key)
      .unwrap()
    (glyph.w, placement.width)
  }
  // 字体见 scripts/gen_ital_test_font.py：正体步进 600、宽 500，斜体步进 700、宽 800
  let (advance, width) = draw(false)
  assert_true((advance - 12.0).abs() < 0.01, msg="正体步进 \{advance}")
  assert_eq(width, 10U)
  let (advance, width) = draw(true)
  assert_true((advance - 14.0).abs() < 0.01, msg="斜体步进 \{advance}")
  assert_eq(width, 16U)
  assert_eq(draw(false).1, 10U)
}

///|
/// 装好系统字体和天城文、泰米尔文、希伯来文、阿拉伯文字体的文字系统。macOS 不自动加载前两种。
fn complex_script_text() -> TextSystem raise {
  let text = loaded_system_text()
  if current_os is Apple {
    for
      path in [
        "/System/Library/Fonts/Kohinoor.ttc", "/System/Library/Fonts/Supplemental/Tamil Sangam MN.ttc",
      ] {
      assert_true(text.load_font_file(path))
    }
  }
  text
}

///|
/// 从 `skip` 起的字形：(相对 `skip` 的起点, 字体, 字形)，按逻辑起点排好。
fn shaped_from(
  text : TextSystem,
  content : String,
  skip : Int32,
) -> Array[(Int32, Int32, Int32)] {
  let out = []
  for line in text.layout(content, TextStyle::new()).lines {
    for g in line.glyphs {
      if g.start >= skip {
        out.push((g.start - skip, g.font_id, g.glyph_id))
      }
    }
  }
  out.sort()
  out
}

///|
test "天城文、泰米尔文、阿拉伯文写在别的文字后面，字形和单独成段时一样" {
  let text = complex_script_text()
  for word in ["हिन्दी", "தமிழ் கொ", "مرحبا"] {
    let alone = shaped_from(text, word, 0)
    assert_false(alone.is_empty())
    for prefix in ["a ", "中", "1, ", "שלום "] {
      assert_eq(shaped_from(text, prefix + word, prefix.length()), alone)
    }
  }
}

///|
test "复杂文字前后的拉丁字母、汉字、假名位置照常往右排" {
  let text = complex_script_text()
  let layout = text.layout(
    "ab हिन्दी 你好かな 12",
    TextStyle::new(),
  )
  let mut previous = -1
  let mut x : Float = -1.0
  for g in layout.lines[0].glyphs {
    assert_true(g.start >= previous && g.x >= x)
    previous = g.start
    x = g.x
  }
}

///|
test "英文单词先在希伯来文段落里出现过，单独显示时仍从左往右" {
  let text = loaded_system_text()
  text.layout("שלום abc", TextStyle::new()) |> ignore
  let line = text.layout("abc", TextStyle::new()).lines[0]
  let starts = line.glyphs.map(g => g.start)
  assert_eq(starts, [0, 1, 2])
}

///|
test "从左到右的段落里，希伯来文中间一个词加粗，词的次序不变" {
  let text = loaded_system_text()
  let content = "ab אבג דהו זחט cd"
  let style = TextStyle::new()
  let order = (runs : Array[TextRun]) => {
    let glyphs = text.layout(content, style, runs~).lines[0].glyphs.to_owned()
    glyphs.sort_by((a, b) => a.x.compare(b.x))
    glyphs.map(g => g.start)
  }
  let runs : Array[TextRun] = [
    { len: 7, style, },
    { len: 3, style: { ..style, weight: 700, }, },
    { len: 7, style, },
  ]
  assert_eq(order(runs), order([]))
}

///|
/// 用 `script_test_font` 排一行，逐个字形的 (字形, 左边, 上移)，100 像素字号，不看前 `skip` 个
/// 字符。字形编号和规则见 scripts/gen_script_test_font.py，预期值在那里用 HarfBuzz 核对过。
fn script_font_glyphs(
  content : String,
  skip~ : Int32 = 0,
  letter_spacing? : Float,
) -> Array[(Int32, Int32, Int32)] {
  let text = TextSystem::new()
  text.load_font(script_test_font)
  text.set_default_family("Moonbow Script Test")
  let style = TextStyle::new(
    font_size=100.0,
    line_height=120.0,
    letter_spacing?,
  )
  let out = []
  for g in text.layout(content, style).lines[0].glyphs {
    if g.start >= skip {
      out.push(
        (
          g.glyph_id,
          (g.x + g.x_offset * 100.0).round().to_int(),
          (g.y_offset * 100.0).round().to_int(),
        ),
      )
    }
  }
  out
}

///|
test "泰文：每个音节的声调都换成小号，元音不会叠到前一个音节的声调上" {
  // ko=1 ii=12 ek.small=15
  assert_eq(script_font_glyphs("กี่กี่"), [
    (1, 0, 0),
    (12, 30, 0),
    (15, 30, 30),
    (1, 60, 0),
    (12, 90, 0),
    (15, 90, 30),
  ])
}

///|
test "泰文的 SARA AM 拆开，小圈排在声调下面" {
  // ko=1 ring=13 ek.small=15 aa=2
  assert_eq(script_font_glyphs("ก่ำ"), [
    (1, 0, 0),
    (13, 30, 0),
    (15, 30, 30),
    (2, 60, 0),
  ])
}

///|
test "老挝文用字体里 `lao ` 标签下的规则" {
  assert_eq(script_font_glyphs("ກ"), [(5, 0, 0)])
}

///|
test "天城文的 reph 排到音节末尾、鼻化符之前，不丢字也不重复" {
  // dha=8 ma=7 daa=9 reph=17 bindu=18
  let ids = (content : String) => script_font_glyphs(content).map(g => g.0)
  assert_eq(ids("धर्म"), [8, 7, 17])
  assert_eq(ids("र्मा"), [7, 9, 17])
  assert_eq(ids("र्मं"), [7, 17, 18])
}

///|
test "字体里的空锚点：标记留在原处" {
  // ma=7 bindu=18
  assert_eq(script_font_glyphs("मं"), [(7, 0, 0), (18, 60, 0)])
}

///|
test "希伯来文的元音符号：单独成段和嵌在英文里，加不加字距，相对字母的位置都一样" {
  // alef=10 patah=19
  let mark_from_base = (glyphs : Array[(Int32, Int32, Int32)]) => {
    let find = (id : Int32) => glyphs.iter().find_first(g => g.0 == id).unwrap()
    find(19).1 - find(10).1
  }
  for letter_spacing in [0.0F, 10.0F, -5.0F] {
    assert_eq(mark_from_base(script_font_glyphs("אַ", letter_spacing~)), 30)
    assert_eq(
      mark_from_base(script_font_glyphs("a אַ", skip=2, letter_spacing~)),
      30,
    )
  }
}

///|
test "字距每个音节只加一次，元音和声调留在基字上面" {
  // ko=1 ii=12 ek.small=15
  assert_eq(script_font_glyphs("กี่กี่", letter_spacing=10.0), [
    (1, 0, 0),
    (12, 30, 0),
    (15, 30, 30),
    (1, 70, 0),
    (12, 100, 0),
    (15, 100, 30),
  ])
}

///|
test "小字号按 opsz 和 trak 排版：宽度与 CoreText 一致" {
  guard current_os is Apple else { return }
  let text = loaded_system_text()
  let sentence = "The quick brown fox jumps over the lazy dog"
  // CoreText（CTLineGetTypographicBounds）对同一句话、同一字体的实测宽度
  for
    case in [
      (12.0F, 252.36F),
      (13.0F, 270.12F),
      (17.0F, 338.95F),
      (28.0F, 530.46F),
    ] {
    let (size, expected) = case
    let style = TextStyle::new(font_size=size, line_height=size * 1.2F)
    let width = text.layout(sentence, style).width()
    assert_true(
      (width - expected).abs() < 0.5F,
      msg="\{size}px: \{width} vs \{expected}",
    )
  }
}

///|
test "macOS：希伯来文字体在第一次遇到希伯来文时才加载" {
  // SF 没有希伯来文；Segoe UI 和 Linux 常见的默认字体有，不必另加
  guard current_os is Apple else { return }
  let text = loaded_system_text()
  let before = text.font_count()
  text.layout("abc", TextStyle::new()) |> ignore
  assert_eq(text.font_count(), before)
  text.layout("שלום עולם", TextStyle::new()) |> ignore
  assert_true(text.font_count() > before)
}

///|
test "emoji 字体：“✓”“★”“⚠”有现成字形时不加载" {
  // Linux 上字形有没有取决于装了哪些字体
  guard !(current_os is Linux) else { return }
  let text = loaded_system_text()
  let base = text.font_count()
  text.layout("✓ 读代码\n★ 改代码 ⚠ 注意", TextStyle::new())
  |> ignore
  if current_os is Android || current_os is Ohos || current_os is Apple {
    // 可按需补入中文或单色符号字体，检查是否误载了表情字体。
    assert_true(text.font_system.fonts().iter().all(font => font.not_emoji()))
  } else {
    assert_eq(text.font_count(), base)
  }
}

///|
test "带 U+FE0F 的符号用彩色字形，文字字体里有单色字形也一样；不带的和单独的数字不变" {
  // Linux 上装了哪些字体不一定
  guard !(current_os is Linux) else { return }
  let text = loaded_system_text()
  let style = TextStyle::new(font_size=20.0, line_height=24.0)
  let draw = (content : String) => {
    let scene = @scene.Scene::new()
    let atlas = @scene.Atlas::new()
    let black = @scene.rgb(0x000000U)
    text.paint(text.layout(content, style), scene, atlas, 0.0, 0.0, 1.0, black)
    (scene.sprites().length(), scene.polychrome_sprites().length())
  }
  // 先把“⚠”的单色字形加载进来
  assert_eq(draw("⚠"), (1, 0))
  for symbol in ["⚠", "☀", "✔", "ℹ", "©", "↗", "❤"] {
    assert_eq((symbol, draw(symbol + "\u{FE0F}")), (symbol, (0, 1)))
  }
  // 同一段里只换带 U+FE0F 的，文字和偏移不受影响
  assert_eq(draw("a⚠\u{FE0F}b⚠c"), (4, 1))
  assert_eq(draw("1\u{FE0F}"), (1, 0))
  let layout = text.layout("a⚠\u{FE0F}b", style)
  assert_eq(layout.index_for_position(1000.0, 5.0), 4)
}

///|
test "键帽 emoji 只占一个 emoji 的宽度，后面的文字紧跟着" {
  // 只有 Apple Color Emoji 用 morx 把 U+FE0F 标成已删除的字形
  guard current_os is Apple else { return }
  let text = loaded_system_text()
  let style = TextStyle::new(font_size=20.0, line_height=24.0)
  let width = (content : String) => text.layout(content, style).width()
  let one = width("❤\u{FE0F}")
  for key in ["1", "#", "*"] {
    assert_eq((key, width(key + "\u{FE0F}\u{20E3}")), (key, one))
  }
  assert_eq(width("1\u{FE0F}\u{20E3}2\u{FE0F}\u{20E3}"), one * 2.0)
}

///|
test "前面没有字符的变体选择符不画缺字方框，后面的文字照常显示" {
  let text = loaded_system_text()
  let draw = (content : String) => {
    let scene = @scene.Scene::new()
    let atlas = @scene.Atlas::new()
    let black = @scene.rgb(0x000000U)
    let layout = text.layout(content, TextStyle::new())
    text.paint(layout, scene, atlas, 0.0, 0.0, 1.0, black)
    scene.sprites().length() + scene.polychrome_sprites().length()
  }
  for selector in ["\u{FE0F}", "\u{FE0E}"] {
    assert_eq((selector, draw(selector)), (selector, 0))
    assert_eq((selector, draw(selector + "a")), (selector, 1))
  }
}

///|
test "彩色 emoji 字符：表情、旗帜和默认按 emoji 呈现的符号算，默认按文字呈现的符号不算" {
  assert_true(is_color_emoji(0x1F44D)) // 👍
  assert_true(is_color_emoji(0x1F1E8)) // 旗帜用的区域指示符
  assert_true(is_color_emoji(0x2705)) // ✅
  assert_true(is_color_emoji(0x2B50)) // ⭐
  assert_true(is_color_emoji(0xFE0F)) // 要求 emoji 呈现
  assert_false(is_color_emoji(0x2713)) // ✓
  assert_false(is_color_emoji(0x2605)) // ★
  assert_false(is_color_emoji(0x26A0)) // ⚠
  assert_false(is_color_emoji(0x2764)) // ❤ 没有 U+FE0F 时按文字呈现
  assert_false(is_color_emoji(0x4E2D))
}

///|
test "回退字体的查询单位：各种文字各查各的，中日韩文字按大段合并" {
  assert_true(fallback_block(0x05D0) != fallback_block(0x0627)) // 希伯来文、阿拉伯文
  assert_true(fallback_block(0x05D0) != fallback_block(0x0416)) // 希伯来文、西里尔文
  assert_eq(fallback_block(0x05D0), fallback_block(0x05EA))
  assert_eq(fallback_block(0x4E00), fallback_block(0x4FFF))
  // 中日韩文字的单位编号取负，不会和 128 码点一段的单位混在一起
  assert_true(fallback_block(0x4E2D) < 0)
  assert_true(fallback_block(0x05D0) > 0)
}

///|
test "回退字体：控制字符、零宽字符、变体选择符和私用区不找回退字体" {
  assert_false(needs_fallback_font(0x85))
  assert_false(needs_fallback_font(0x200D))
  assert_false(needs_fallback_font(0xFE0F))
  assert_false(needs_fallback_font(0xE000))
  assert_true(needs_fallback_font(0x05D0))
  assert_true(needs_fallback_font(0x4E2D))
  assert_true(needs_fallback_font(0x1F600))
}

///|
test "Windows 字体候选路径：按文件名的优先顺序，同名的先找系统目录" {
  let source = windows_source(["C:\\Windows\\Fonts", "C:\\Users\\a\\Fonts"], [
    "msyh.ttc", "simsun.ttc",
  ])
  guard source is Files(paths) else { abort("应该是候选文件") }
  assert_eq(paths, [
    "C:\\Windows\\Fonts\\msyh.ttc", "C:\\Users\\a\\Fonts\\msyh.ttc", "C:\\Windows\\Fonts\\simsun.ttc",
    "C:\\Users\\a\\Fonts\\simsun.ttc",
  ])
}

///|
test "查询结果：只有路径，或者路径加换行和指纹（读不了文件时）" {
  let readable = FoundFont::parse("/System/Library/Fonts/Core/SFUI.ttf")
  assert_eq(readable.path, "/System/Library/Fonts/Core/SFUI.ttf")
  assert_eq(readable.face, "")
  let sandboxed = FoundFont::parse(
    "/System/Library/Fonts/CoreUI/Menlo.ttc\nc084d52c47701c8d",
  )
  assert_eq(sandboxed.path, "/System/Library/Fonts/CoreUI/Menlo.ttc")
  assert_eq(sandboxed.face, "c084d52c47701c8d")
  let unnamed = FoundFont::parse("coretext:.SFUI-Regular\n0011223344556677")
  assert_eq(unnamed.path, "coretext:.SFUI-Regular")
  assert_eq(unnamed.face, "0011223344556677")
}
