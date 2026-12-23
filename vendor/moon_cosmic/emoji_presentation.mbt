// Moonbow 补丁：按呈现方式挑字体。上游按回退顺序用第一个有字形的字体，文字字体或符号
// 字体里有“⚠”“☀”的单色字形时，“⚠️”“☀️”就成了黑白的；反过来 emoji 字体排在回退链前面
// 时，默认按文字呈现的符号又会画成彩色。这里的做法是回退链里 emoji 字体一律排最后（见
// `font_fallback_next`），要按彩色显示的字素簇塑形后换成 emoji 字体的字形。

///|
/// 默认按彩色 emoji 呈现（Unicode 的 `Emoji_Presentation`）的码点：补充平面里的表情、
/// 符号、旗帜和肤色（U+1F000–U+1FAFF），以及基本平面里的 ✅ ⭐ ❌ ⚡ 等。“✓”“★”“⚠”
/// 这类默认按文字呈现的符号不在内。
pub fn is_emoji_presentation(code : Int32) -> Bool {
  if code >= 0x1F000 {
    return code <= 0x1FAFF
  }
  match code {
    0x231A..<=0x231B
    | 0x23E9..<=0x23EC
    | 0x23F0
    | 0x23F3
    | 0x25FD..<=0x25FE
    | 0x2614..<=0x2615
    | 0x2648..<=0x2653
    | 0x267F
    | 0x2693
    | 0x26A1
    | 0x26AA..<=0x26AB
    | 0x26BD..<=0x26BE
    | 0x26C4..<=0x26C5
    | 0x26CE
    | 0x26D4
    | 0x26EA
    | 0x26F2..<=0x26F3
    | 0x26F5
    | 0x26FA
    | 0x26FD
    | 0x2705
    | 0x270A..<=0x270B
    | 0x2728
    | 0x274C
    | 0x274E
    | 0x2753..<=0x2755
    | 0x2757
    | 0x2795..<=0x2797
    | 0x27B0
    | 0x27BF
    | 0x2B1B..<=0x2B1C
    | 0x2B50
    | 0x2B55 => true
    _ => false
  }
}

///|
/// 这段文字里有没有可能要换成 emoji 字形的字符。
fn may_want_emoji(text : String) -> Bool {
  for c in text {
    let code = c.to_int()
    if code >= 0x231A && (code == 0xFE0F || is_emoji_presentation(code)) {
      return true
    }
  }
  false
}

///|
/// 这个字素簇要求按 emoji 显示：含默认按 emoji 呈现的字符，或者带 U+FE0F（数字、# 和 *
/// 只有带键帽 U+20E3 才算，“1”后面单独跟 U+FE0F 仍是文字）。带 U+FE0E 的按文字显示。
fn wants_emoji(cluster : StringView) -> Bool {
  let mut presentation = false
  let mut selector = false
  for c in cluster {
    match c.to_int() {
      0xFE0E => return false
      0xFE0F => selector = true
      code => presentation = presentation || is_emoji_presentation(code)
    }
  }
  presentation ||
  (
    selector &&
    (
      cluster.code_unit_at(0).to_int() >= 0x80 ||
      cluster.contains_char('\u{20E3}')
    )
  )
}

///|
/// 片段 `text[run_start:run_start + run_length]` 里要求按 emoji 显示、却由其他字体画的
/// 字素簇，换成 emoji 字体的字形；emoji 字体都没有的保持原样。`shape` 用给定的字体把整个
/// 片段重新塑形。
fn prefer_emoji_glyphs(
  font_system : FontSystem,
  text : StringView,
  run_start : Int32,
  glyphs : Array[ShapeGlyph],
  shape : (Int32) -> Array[ShapeGlyph],
) -> Array[ShapeGlyph] {
  let is_text_font = (id : Int32) => {
    !(font_system.get_font_entry(id) is Some(entry) && !entry.not_emoji)
  }
  let mut wanted : Array[(Int32, Int32)] = []
  let mut start = run_start
  for cluster in @segmentation.graphemes(text).iter() {
    let end = start + cluster.length()
    if wants_emoji(cluster) &&
      glyphs
      .iter()
      .any(g => g.start >= start && g.end <= end && is_text_font(g.font_id)) {
      wanted.push((start, end))
    }
    start = end
  }
  let mut out = glyphs
  for id in 0..<font_system.fonts.length() {
    if wanted.is_empty() {
      break
    }
    if is_text_font(id) {
      continue
    }
    let shaped = shape(id)
    let rest = []
    for range in wanted {
      let (start, end) = range
      let replacement = shaped.filter(g => g.start >= start && g.end <= end)
      if replacement.is_empty() || replacement.iter().any(g => g.glyph_id == 0) {
        rest.push(range)
      } else {
        out = replace_cluster_glyphs(out, start, end, replacement)
      }
    }
    wanted = rest
  }
  out
}
