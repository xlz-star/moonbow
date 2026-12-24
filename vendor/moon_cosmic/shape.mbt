// Copyright 2025 International Digital Economy Academy
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

///|
/// Shaping primitives ported from `cosmic-text/src/shape.rs`.
pub(all) enum Shaping {
  Basic
  Advanced
}

///|
const SHAPE_WEIGHT_AXIS_TAG : UInt32 = 0x77676874U // "wght"

///|
pub struct ShapeGlyph {
  start : Int32
  end : Int32
  x_advance : Float
  y_advance : Float
  x_offset : Float
  y_offset : Float
  /// Normalized ascent in em units.
  ascent : Float
  /// Normalized descent in em units.
  descent : Float
  font_id : Int32
  font_weight : Int32
  glyph_id : Int32
  color_opt : Color?
  metadata : Int32
  cache_key_flags : CacheKeyFlags
  /// Moonbow 补丁：光学字号（pt），0 表示不设置 `opsz`
  optical_size : Float
  text_decoration : TextDecoration
  underline_metrics : DecorationMetrics
  strikethrough_metrics : DecorationMetrics
  /// BiDi embedding level (LTR if divisible by 2).
  level : Int32
  /// Optional Metrics override (font size / line height) for this glyph's span.
  metrics_opt : Metrics?
}

///|
pub fn ShapeGlyph::new(
  start : Int32,
  end : Int32,
  x_advance : Float,
  y_advance : Float,
  x_offset : Float,
  y_offset : Float,
  font_id : Int32,
  glyph_id : Int32,
  metadata : Int32,
) -> ShapeGlyph {
  {
    start,
    end,
    x_advance,
    y_advance,
    x_offset,
    y_offset,
    ascent: 0.0F,
    descent: 0.0F,
    font_id,
    font_weight: 400,
    glyph_id,
    color_opt: None,
    metadata,
    cache_key_flags: 0U,
    optical_size: 0.0,
    text_decoration: TextDecoration::new(),
    underline_metrics: DecorationMetrics::new(-0.125F, 1.0F / 14.0F),
    strikethrough_metrics: DecorationMetrics::new(0.3F, 1.0F / 14.0F),
    level: 0,
    metrics_opt: None,
  }
}

///|
pub fn ShapeGlyph::with_ascent_descent(
  self : ShapeGlyph,
  ascent : Float,
  descent : Float,
) -> ShapeGlyph {
  { ..self, ascent, descent, }
}

///|
pub struct ShapeLine {
  text : String
  rtl : Bool
  glyphs : Array[ShapeGlyph]
}

///|
pub fn ShapeLine::new(rtl : Bool, glyphs : Array[ShapeGlyph]) -> ShapeLine {
  { text: "", rtl, glyphs, }
}

///|
pub fn ShapeLine::empty() -> ShapeLine {
  { text: "", rtl: false, glyphs: [], }
}

///|
/// 制表符、可打印 ASCII 和基本区汉字的任意组合都不含 R / AL / AN 或
/// 显式控制符，段落和各字符的双向级别一定是 0。
fn text_is_bidi_ltr_trivial(text : String) -> Bool {
  for i in 0..<text.length() {
    let c = text.code_unit_at(i).to_int()
    if c != 9 && (c < 0x20 || c > 0x7E) && (c < 0x4E00 || c > 0x9FFF) {
      return false
    }
  }
  true
}

///|
fn is_tab(code : Int32) -> Bool {
  code == 9
}

///|
fn utf16_len_of_char(ch : Char) -> Int32 {
  // UTF-16: codepoints outside BMP take 2 code units.
  if ch.to_int() <= 0xFFFF {
    1
  } else {
    2
  }
}

///|
fn script_eq(a : @moon_swash.Script, b : @moon_swash.Script) -> Bool {
  a.to_opentype() == b.to_opentype()
}

///|
fn shape_script_needs_fallback_stage(script : @moon_swash.Script) -> Bool {
  match script {
    Common | Inherited | Latin | Unknown => false
    _ => true
  }
}

///|
fn shape_script_in_array(
  scripts : Array[@moon_swash.Script],
  script : @moon_swash.Script,
) -> Bool {
  for s in scripts {
    if script_eq(s, script) {
      return true
    }
  }
  false
}

///|
fn add_fallback_script(
  scripts : Array[@moon_swash.Script],
  script : @moon_swash.Script,
) -> Unit {
  if shape_script_needs_fallback_stage(script) &&
    !shape_script_in_array(scripts, script) {
    scripts.push(script)
  }
}

///|
/// Moonbow 补丁：回退时把字符当哪种文字挑字体。中日韩标点、全角字符和带圈符号的字形随地区
/// 不同，和汉字一样按界面语言挑；长音符、中点和浊点跟着假名走。它们大多归在通用文字里，
/// 不指明的话用哪个字体取决于加载顺序。
fn fallback_script(
  code : Int32,
  script : @moon_swash.Script,
) -> @moon_swash.Script {
  match code {
    0x3099..<=0x309C | 0x30A0 | 0x30FB..<=0x30FC | 0xFF70 | 0xFF9E..<=0xFF9F =>
      Katakana
    0x2FF0..<=0x303F
    | 0x3190..<=0x319F
    | 0x31C0..<=0x31EF
    | 0xFE10..<=0xFE1F
    | 0xFE30..<=0xFE6F
    | 0xFF00..<=0xFF65
    | 0xFFE0..<=0xFFEF => Han
    // 这一段里也有假名和谚文，它们照自己的文字走
    0x3200..<=0x33FF if script is Common => Han
    _ => script
  }
}

///|
fn shape_primary_script_seed(
  script : @moon_swash.Script,
) -> (@moon_swash.Script, Bool) {
  match script {
    Common | Inherited | Unknown => (Latin, true)
    _ => (script, false)
  }
}

///|
fn shape_levels_require_new_run(prev_level : Int32, new_level : Int32) -> Bool {
  prev_level != new_level
}

///|
/// Moonbow 补丁：可以和其他文字一起塑形的文字。它们不重排、不合字，也不靠本文种的规则摆放
/// 标记，跟着片段里第一种文字的规则走，结果不变。
fn shape_script_can_share_run(script : @moon_swash.Script) -> Bool {
  match script {
    Latin
    | Greek
    | Cyrillic
    | Han
    | Hiragana
    | Katakana
    | Bopomofo
    | Hangul
    | Common
    | Inherited
    | Unknown => true
    _ => false
  }
}

///|
/// Moonbow 补丁：文种变了要不要切开。塑形规则按整个片段的文种取，天城文、泰米尔文跟在拉丁
/// 字母后面而不切开的话，不会重排也不会合字。通用字符（空格、数字、标点）和组合标记
/// 跟着前面的文字走。
fn shape_scripts_require_new_run(
  current : @moon_swash.Script,
  next : @moon_swash.Script,
) -> Bool {
  !(next is (Common | Inherited | Unknown)) &&
  !(shape_script_can_share_run(current) && shape_script_can_share_run(next)) &&
  !script_eq(current, next)
}

///|
/// Moonbow 补丁：一次塑形的片段：方向、样式相同，文种可以共用一套规则。
priv struct ShapeRun {
  script : @moon_swash.Script
  /// 片段里出现过的文种，按它们挑回退字体
  scripts : Array[@moon_swash.Script]
  level : Int32
  rtl : Bool
  tokens : Array[@moon_swash.Token]
}

///|
/// Moonbow 补丁：和行方向相反的片段，`reorder_run_glyphs_for_bidi` 会把里面的词倒过来。同一
/// 级别的内容因为样式或文种切成几段时，段的次序也要倒过来，结果才和不切开时一样。
fn reorder_same_level_runs(runs : Array[ShapeRun], line_rtl : Bool) -> Unit {
  let mut start = 0
  while start < runs.length() {
    let mut end = start + 1
    while end < runs.length() && runs[end].level == runs[start].level {
      end += 1
    }
    if runs[start].rtl != line_rtl {
      let mut i = start
      let mut j = end - 1
      while i < j {
        runs.swap(i, j)
        i += 1
        j -= 1
      }
    }
    start = end
  }
}

///|
fn attrs_for_position(
  attrs_list : AttrsList,
  pos : Int32,
  text_len : Int32,
) -> Attrs {
  if text_len <= 0 {
    attrs_list.defaults()
  } else {
    let i = if pos < 0 {
      0
    } else if pos >= text_len {
      text_len - 1
    } else {
      pos
    }
    attrs_list.get_span(i)
  }
}

///|
/// Moonbow 补丁：影响塑形的属性（去掉颜色和 metadata）。属性不同的相邻文字
/// 要分开塑形，否则字体和字重都按片段第一个字的属性定（cosmic-text 同样在
/// 属性变化处切开）。
fn shape_attrs_key(attrs : Attrs) -> Attrs {
  { ..attrs, color_opt: None, metadata: 0, }
}

///|
fn clamp_text_index(v : Int32, text_len : Int32) -> Int32 {
  if v < 0 {
    0
  } else if v > text_len {
    text_len
  } else {
    v
  }
}

///|
fn slice_text_utf16(text : String, start : Int32, end : Int32) -> String {
  let text_len = text.length()
  let s = clamp_text_index(start, text_len)
  let e = clamp_text_index(end, text_len)
  let to = if e < s { s } else { e }
  if s == 0 && to == text_len {
    // 整段文本：字符串不可变，直接用，不必复制
    return text
  }
  let sb = StringBuilder(capacity=(to - s) * 2)
  sb.write_view(text[:].clamped_view(start=s, end=to))
  sb.to_string()
}

///|
fn attrs_list_for_utf16_range(
  attrs_list : AttrsList,
  start : Int32,
  end : Int32,
  text_len : Int32,
) -> AttrsList {
  let s = clamp_text_index(start, text_len)
  let e0 = clamp_text_index(end, text_len)
  let e = if e0 < s { s } else { e0 }
  let (_, right) = attrs_list.split_off(s)
  let (mid, _) = right.split_off(e - s)
  mid
}

///|
fn reverse_glyphs(glyphs : Array[ShapeGlyph]) -> Unit {
  if glyphs.length() < 2 {
    return
  }
  let mut i = 0
  let mut j = glyphs.length() - 1
  while i < j {
    let a = glyphs[i]
    let b = glyphs[j]
    glyphs.set(i, b)
    glyphs.set(j, a)
    i = i + 1
    j = j - 1
  }
}

///|
fn absf(v : Float) -> Float {
  if v < 0.0F {
    0.0F - v
  } else {
    v
  }
}

///|
fn is_space_like_char(ch : Char) -> Bool {
  if ch == '\t' {
    return true
  }
  let cat = @moon_swash.CharInfo::from_char(ch).category()
  cat is SpaceSeparator || cat is LineSeparator || cat is ParagraphSeparator
}

///|
fn glyph_is_blank(text : String, glyph : ShapeGlyph) -> Bool {
  let start = clamp_text_index(glyph.start, text.length())
  let end0 = clamp_text_index(glyph.end, text.length())
  let end = if end0 < start { start } else { end0 }
  if end <= start {
    return false
  }
  let run = slice_text_utf16(text, start, end)
  let mut has_char = false
  for ch in run {
    has_char = true
    if !is_space_like_char(ch) {
      return false
    }
  }
  has_char
}

///|
fn normalize_rtl_mark_clusters(
  glyphs : Array[ShapeGlyph],
  run_rtl : Bool,
  line_rtl : Bool,
) -> Unit {
  if !run_rtl || glyphs.length() < 2 {
    return
  }
  let mut i = 0
  while i < glyphs.length() {
    let start = glyphs[i].start
    let end = glyphs[i].end
    let mut j = i + 1
    while j < glyphs.length() &&
          glyphs[j].start == start &&
          glyphs[j].end == end {
      j = j + 1
    }
    if j - i > 1 {
      let mut base_adv = 0.0F
      let bases : Array[ShapeGlyph] = []
      let marks : Array[ShapeGlyph] = []
      for k in i..<j {
        let g = glyphs[k]
        if absf(g.x_advance) <= 0.000001F {
          marks.push(g)
        } else {
          bases.push(g)
          if g.x_advance > base_adv {
            base_adv = g.x_advance
          }
        }
      }
      if base_adv != 0.0F && marks.length() > 0 {
        // swash mark offsets in RTL clusters are relative to cluster end;
        // normalize to cluster start semantics used by reference shaping.
        // Moonbow 补丁：从左到右的行里基字先放，标记的起点已经在簇末尾，不用再加
        if line_rtl {
          for m in 0..<marks.length() {
            let g = marks[m]
            marks.set(m, { ..g, x_offset: g.x_offset + base_adv, })
          }
        }
        // Keep deterministic mark order for same-range cluster: larger x_offset first.
        let mut a = 0
        while a < marks.length() {
          let mut b = a + 1
          while b < marks.length() {
            if marks[b].x_offset > marks[a].x_offset {
              let ga = marks[a]
              let gb = marks[b]
              marks.set(a, gb)
              marks.set(b, ga)
            }
            b = b + 1
          }
          a = a + 1
        }
        let mut p = i
        for g in bases {
          glyphs.set(p, g)
          p = p + 1
        }
        for g in marks {
          glyphs.set(p, g)
          p = p + 1
        }
      }
    }
    i = j
  }
}

///|
priv struct RunGlyphChunk {
  blank : Bool
  glyphs : Array[ShapeGlyph]
}

///|
fn reorder_run_glyphs_for_bidi(
  text : String,
  run_glyphs : Array[ShapeGlyph],
  line_rtl : Bool,
  run_rtl : Bool,
) -> Array[ShapeGlyph] {
  // 行和片段都从左到右：不反转字形、不换词序，也没有 RTL 标记簇要整理
  if run_glyphs.length() < 2 || (!line_rtl && !run_rtl) {
    return run_glyphs
  }

  let chunks : Array[RunGlyphChunk] = []
  for glyph in run_glyphs {
    let blank = glyph_is_blank(text, glyph)
    if !blank && chunks.length() > 0 && !chunks[chunks.length() - 1].blank {
      chunks[chunks.length() - 1].glyphs.push(glyph)
    } else {
      chunks.push({ blank, glyphs: [glyph], })
    }
  }

  // Swash emits RTL clusters in logical order while reference HarfBuzz stream
  // is visual. Adjust per-word glyph direction first, then apply word-order flip.
  let need_reverse_word_glyphs = if run_rtl { !line_rtl } else { line_rtl }
  if need_reverse_word_glyphs {
    for i in 0..<chunks.length() {
      reverse_glyphs(chunks[i].glyphs)
    }
  }
  if line_rtl != run_rtl {
    let mut i = 0
    let mut j = chunks.length() - 1
    while i < j {
      let a = chunks[i]
      let b = chunks[j]
      chunks.set(i, b)
      chunks.set(j, a)
      i = i + 1
      j = j - 1
    }
  }

  let out : Array[ShapeGlyph] = []
  for chunk in chunks {
    for glyph in chunk.glyphs {
      out.push(glyph)
    }
  }
  normalize_rtl_mark_clusters(out, run_rtl, line_rtl)
  out
}

///|
fn missing_contains(missing : Array[Int32], start : Int32) -> Bool {
  for m in missing {
    if m == start {
      return true
    }
  }
  false
}

///|
fn remove_missing_range(
  missing : Array[Int32],
  start : Int32,
  end : Int32,
) -> Unit {
  let keep : Array[Int32] = []
  for m in missing {
    if m < start || m >= end {
      keep.push(m)
    }
  }
  missing.clear()
  for m in keep {
    missing.push(m)
  }
}

///|
fn replace_cluster_glyphs(
  run_glyphs : Array[ShapeGlyph],
  start : Int32,
  end : Int32,
  replacement : Array[ShapeGlyph],
) -> Array[ShapeGlyph] {
  let out : Array[ShapeGlyph] = []
  let mut inserted = false
  for g in run_glyphs {
    let in_range = g.start >= start && g.end <= end
    if in_range && !inserted {
      for rg in replacement {
        out.push(rg)
      }
      inserted = true
    }
    if !in_range {
      out.push(g)
    }
  }
  if !inserted {
    for rg in replacement {
      out.push(rg)
    }
  }
  out
}

///|
fn merge_fallback_glyphs(
  run_glyphs : Array[ShapeGlyph],
  missing : Array[Int32],
  fallback_glyphs : Array[ShapeGlyph],
  fallback_missing : Array[Int32],
) -> Array[ShapeGlyph] {
  // 两次塑形的簇逐一对应且互不重叠时，一个缺字只替换一个字形。先核对
  // 全段再原地替换，避免长段中文回退时每替换一个字就重建整段数组。
  if run_glyphs.length() == fallback_glyphs.length() {
    let mut previous_end = 0
    let mut aligned = true
    for i, g in run_glyphs {
      let f = fallback_glyphs[i]
      if g.start < previous_end ||
        g.end <= g.start ||
        g.start != f.start ||
        g.end != f.end {
        aligned = false
        break
      }
      previous_end = g.end
    }
    if aligned {
      missing.clear()
      for i, g in run_glyphs {
        if g.glyph_id == 0 {
          let f = fallback_glyphs[i]
          if f.glyph_id == 0 {
            missing.push(g.start)
          } else {
            run_glyphs[i] = f
          }
        }
      }
      return run_glyphs
    }
  }
  let mut merged = run_glyphs
  let mut fb_i = 0
  while fb_i < fallback_glyphs.length() {
    let start = fallback_glyphs[fb_i].start
    let end = fallback_glyphs[fb_i].end
    if !missing_contains(missing, start) ||
      missing_contains(fallback_missing, start) {
      fb_i = fb_i + 1
      continue
    }

    let replacement : Array[ShapeGlyph] = []
    while fb_i < fallback_glyphs.length() {
      let g = fallback_glyphs[fb_i]
      if g.start >= start && g.end <= end {
        replacement.push(g)
        fb_i = fb_i + 1
      } else {
        break
      }
    }

    remove_missing_range(missing, start, end)
    merged = replace_cluster_glyphs(merged, start, end, replacement)
  }
  merged
}

///|
/// Moonbow 补丁：缺字里系统指定了字体的字符（见 `FontSystem::set_char_font`）用指定的字体。
/// 一个字体只补指定给它的字符，别的缺字留给各自的字体。
fn apply_char_fonts(
  font_system : FontSystem,
  text : String,
  weight : Weight,
  run_glyphs : Array[ShapeGlyph],
  missing : Array[Int32],
  shape_with : (Int32) -> (Array[ShapeGlyph], Array[Int32]),
) -> Array[ShapeGlyph] {
  let targets : Array[(Int32, Int32)] = []
  for start in missing {
    if text.get_char(start) is Some(ch) &&
      font_system.char_font(ch.to_int(), weight) is Some(id) {
      targets.push((start, id))
    }
  }
  let mut merged = run_glyphs
  let tried : Array[Int32] = []
  for target in targets {
    let id = target.1
    if tried.contains(id) {
      continue
    }
    tried.push(id)
    let (glyphs, glyphs_missing) = shape_with(id)
    for i, g in glyphs {
      if g.glyph_id != 0 && !targets.contains((g.start, id)) {
        glyphs[i] = { ..g, glyph_id: 0, }
        if !missing_contains(glyphs_missing, g.start) {
          glyphs_missing.push(g.start)
        }
      }
    }
    merged = merge_fallback_glyphs(merged, missing, glyphs, glyphs_missing)
  }
  merged
}

///|
fn shape_clamp_double(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// 塑形用的变体坐标：字重，以及（Moonbow 补丁）设置了光学字号时的 `opsz`、斜体文字的
/// `ital`。字体的轴范围加载时已经查好，见 `FontEntry`。
fn shape_variation_settings_for_font(
  entry : FontEntry,
  attrs : Attrs,
) -> Array[@moon_swash.VariationSetting] {
  let settings : Array[@moon_swash.VariationSetting] = []
  if entry.wght_axis is Some((lo, hi)) {
    let w = attrs.weight_value().value().to_double()
    settings.push(Setting(SHAPE_WEIGHT_AXIS_TAG, shape_clamp_double(w, lo, hi)))
  }
  let optical_size = attrs.optical_size_value().to_double()
  if optical_size > 0.0 && entry.opsz_axis is Some((lo, hi)) {
    settings.push(
      Setting(OPTICAL_SIZE_AXIS_TAG, shape_clamp_double(optical_size, lo, hi)),
    )
  }
  if uses_italic_axis(entry, attrs) && entry.ital_axis is Some((lo, hi)) {
    settings.push(Setting(ITALIC_AXIS_TAG, shape_clamp_double(1.0, lo, hi)))
  }
  settings
}

///|
const OPTICAL_SIZE_AXIS_TAG : UInt32 = 0x6F70737AU // "opsz"

///|
const ITALIC_AXIS_TAG : UInt32 = 0x6974616CU // "ital"

///|
/// Moonbow 补丁：斜体文字，而且字体把斜体放在 `ital` 轴上。Android 的 Roboto 正体和斜体是
/// 同一份文件，不设这个轴就画成正体。
fn uses_italic_axis(entry : FontEntry, attrs : Attrs) -> Bool {
  entry.ital_axis is Some(_) && attrs.style_value() is Italic
}

///|
fn attrs_letter_spacing(attrs : Attrs) -> Float {
  // 直接读字段，不经 `letter_spacing_opt()`（它每次都会新建 `Some`）
  match attrs.letter_spacing_opt {
    None => 0.0F
    Some(ls) => ls.value()
  }
}

///|
fn shape_run_missing_tokens(
  run_tokens : Array[@moon_swash.Token],
) -> Array[Int32] {
  let missing : Array[Int32] = []
  for t in run_tokens {
    let s = t.offset().reinterpret_as_int()
    if !missing_contains(missing, s) {
      missing.push(s)
    }
  }
  missing
}

///|
fn shape_run_with_font(
  font_system : FontSystem,
  attrs_list : AttrsList,
  run_attrs : Attrs,
  has_spans : Bool,
  levels : Array[Int32],
  text_len : Int32,
  line_rtl : Bool,
  run_rtl : Bool,
  script : @moon_swash.Script,
  run_tokens : Array[@moon_swash.Token],
  font_id : Int32,
) -> (Array[ShapeGlyph], Array[Int32]) {
  let entry = match font_system.get_font_entry(font_id) {
    None => return ([], shape_run_missing_tokens(run_tokens))
    Some(v) => v
  }
  let font_ascent = entry.shape_metrics.ascent
  let font_descent = entry.shape_metrics.descent
  let underline_metrics = entry.shape_metrics.underline
  let strikethrough_metrics = entry.shape_metrics.strikethrough
  let font = entry.font
  let feature_settings = attrs_feature_settings(run_attrs)
  let variation_settings = shape_variation_settings_for_font(entry, run_attrs)
  let italic_flag = if uses_italic_axis(entry, run_attrs) {
    CACHE_KEY_FLAG_ITALIC_AXIS
  } else {
    0U
  }
  let shaper = font_system.shape_context
    .builder(font)
    .script(script)
    .direction(if run_rtl { RightToLeft } else { LeftToRight })
    .size(1.0)
    .features(feature_settings.iter())
    .variations(variation_settings.iter())
    .build()

  let parser = @moon_swash.Parser(script, run_tokens.iter())
  let cluster = @moon_swash.CharCluster()
  // 映射函数建一次，不要每个簇建一个闭包
  let map_glyph = fn(ch : Char) {
    entry.map_char(ch.to_int().reinterpret_as_uint())
  }
  while parser.next(cluster) {
    cluster.map(map_glyph) |> ignore
    shaper.add_cluster(cluster)
  }

  let out : Array[ShapeGlyph] = Array(capacity=run_tokens.length())
  let missing : Array[Int32] = []
  // 单字形的簇不用起点/终点数组，共用一个空数组，不会被写入
  let no_positions : Array[Int32] = []
  shaper.shape_with(fn(gc) {
    let source = gc.source()
    let source_start = source_start_index(source)
    let source_end = source_end_index(source)
    let shaped = gc.glyphs()
    let shaped_count = shaped.length()
    if shaped_count != 0 {
      // 只有一个字形的簇（最常见）不必建起点/终点数组：起点和终点由簇的
      // 范围直接得出，和下面通用路径的结果相同。
      let single = shaped_count == 1
      let starts : Array[Int32] = if single {
        no_positions
      } else {
        let starts_fallback = build_cluster_starts(
          source,
          gc.components(),
          shaped_count,
          run_rtl,
        )
        let starts : Array[Int32] = []
        // Reference alignment:
        // use per-glyph source marker first (analogous to HarfBuzz cluster index),
        // and fall back to component-based starts only when marker is out of range.
        for i in 0..<shaped_count {
          let data_start = shaped[i].data().reinterpret_as_int()
          if data_start >= source_start && data_start <= source_end {
            let fallback_start = starts_fallback[i]
            if data_start < fallback_start {
              starts.push(data_start)
            } else {
              starts.push(fallback_start)
            }
          } else {
            starts.push(starts_fallback[i])
          }
        }
        starts
      }
      let ends : Array[Int32] = if single {
        no_positions
      } else {
        build_cluster_ends(starts, source_end, run_rtl)
      }
      let single_start = if single {
        let components = gc.components()
        let fallback_start = if components.length() == 0 {
          source_start
        } else {
          source_start_index(
            components[if run_rtl { components.length() - 1 } else { 0 }],
          )
        }
        let data_start = shaped[0].data().reinterpret_as_int()
        if data_start >= source_start &&
          data_start <= source_end &&
          data_start < fallback_start {
          data_start
        } else {
          fallback_start
        }
      } else {
        0
      }
      for i in 0..<shaped_count {
        let g = shaped[i]
        let start0 = if single { single_start } else { starts[i] }
        let end0 = if single { source_end } else { ends[i] }
        // 与 `clamp_range_to_source` 相同
        let start = if start0 < source_start {
          source_start
        } else if start0 > source_end {
          source_end
        } else {
          start0
        }
        let end = if end0 < start {
          start
        } else if end0 > source_end {
          source_end
        } else {
          end0
        }
        let attrs = if has_spans {
          attrs_for_position(attrs_list, start, text_len)
        } else {
          run_attrs
        }
        let lev = if start >= 0 && start < levels.length() {
          levels[start]
        } else if line_rtl {
          1
        } else {
          0
        }
        if g.id().to_int() == 0 {
          missing.push(start)
        }
        let letter_spacing = attrs_letter_spacing(attrs)
        let advance = Float::from_double(g.advance())
        let x_offset = Float::from_double(g.x())
        // Moonbow 补丁：附在基字上的标记不加字距，并抵消基字那份字距把它推开的距离。标记的
        // 宽度保持 0，`normalize_rtl_mark_clusters` 才认得出它
        let attached = i > 0 && advance == 0.0F
        out.push({
          start,
          end,
          x_advance: if attached {
            0.0F
          } else {
            advance + letter_spacing
          },
          y_advance: 0.0F,
          x_offset: if attached {
            x_offset - letter_spacing
          } else {
            x_offset
          },
          y_offset: Float::from_double(g.y()),
          ascent: font_ascent,
          descent: font_descent,
          font_id,
          font_weight: attrs.weight_value().value(),
          glyph_id: g.id().to_int(),
          color_opt: attrs.color_opt_value(),
          metadata: attrs.metadata(),
          cache_key_flags: attrs.cache_key_flags_value() | italic_flag,
          optical_size: attrs.optical_size_value(),
          text_decoration: attrs.text_decoration_value(),
          underline_metrics,
          strikethrough_metrics,
          level: lev,
          metrics_opt: attrs.metrics_opt(),
        })
      }
    }
  })
  (out, missing)
}

///|
/// Build a shaped line from text and attributes list.
pub fn ShapeLine::build(
  _self : ShapeLine,
  text : String,
  attrs_list : AttrsList,
  shaping : Shaping,
  tab_width : Int32,
) -> ShapeLine {
  let (rtl, levels) = if text_is_bidi_ltr_trivial(text) {
    (false, Array::make(text.length(), 0))
  } else {
    let bidi_info = if shaping is Advanced {
      BidiInfo::new(text)
    } else {
      BidiInfo::new_with_para_level(text, Some(0))
    }
    (bidi_info.rtl(), bidi_info.adjusted_levels())
  }
  let glyphs : Array[ShapeGlyph] = []
  let len = text.length()
  for i in 0..<len {
    let code = text.code_unit_at(i).to_int()
    let base_advance = if is_tab(code) {
      Float::from_double(tab_width.to_double())
    } else {
      1.0F
    }
    let attrs = attrs_list.get_span(i)
    let advance = base_advance + attrs_letter_spacing(attrs)
    glyphs.push({
      start: i,
      end: i + 1,
      x_advance: advance,
      y_advance: 0.0F,
      x_offset: 0.0F,
      y_offset: 0.0F,
      ascent: 0.0F,
      descent: 0.0F,
      font_id: 0,
      font_weight: attrs.weight_value().value(),
      glyph_id: code,
      color_opt: attrs.color_opt_value(),
      metadata: attrs.metadata(),
      cache_key_flags: attrs.cache_key_flags_value(),
      optical_size: attrs.optical_size_value(),
      text_decoration: attrs.text_decoration_value(),
      underline_metrics: DecorationMetrics::new(-0.125F, 1.0F / 14.0F),
      strikethrough_metrics: DecorationMetrics::new(0.3F, 1.0F / 14.0F),
      level: if levels.get(i) is Some(v) {
        v
      } else {
        0
      },
      metrics_opt: attrs.metrics_opt(),
    })
  }
  { text, rtl, glyphs, }
}

///|
/// Build a shaped line using a FontSystem (best-effort).
///
/// Advanced mode follows upstream `shape_run/shape_fallback` flow on top of
/// `moon_swash`: BiDi runs, per-run script/fallback selection, cluster-aware
/// glyph ranges, and run-cache reuse.
pub fn ShapeLine::build_with_font_system(
  _self : ShapeLine,
  font_system : FontSystem,
  text : String,
  attrs_list : AttrsList,
  shaping : Shaping,
  tab_width : Int32,
) -> ShapeLine {
  if shaping is Basic {
    return ShapeLine::build(
      ShapeLine::empty(),
      text,
      attrs_list,
      shaping,
      tab_width,
    )
  }
  let default_font_id_opt = font_system.resolve(attrs_list.defaults())
  let default_font_id = match default_font_id_opt {
    None =>
      return ShapeLine::build(
        ShapeLine::empty(),
        text,
        attrs_list,
        shaping,
        tab_width,
      )
    Some(id) => id
  }
  if font_system.get_font(default_font_id) is None {
    return ShapeLine::build(
      ShapeLine::empty(),
      text,
      attrs_list,
      shaping,
      tab_width,
    )
  }

  // Use swash's shaping engine for clusters/ligatures/marks. We intentionally use
  // size=1.0 so the returned advances/offsets are in "em" units (like upstream),
  // which are later multiplied by `font_size` during layout.
  let trivial_ltr = text_is_bidi_ltr_trivial(text)
  let (rtl, levels) = if trivial_ltr {
    (false, [])
  } else {
    let bidi_info = BidiInfo::new(text)
    (bidi_info.rtl(), bidi_info.adjusted_levels())
  }
  let runs : Array[ShapeRun] = []
  let mut off = 0U
  let mut cur_primary_script = @moon_swash.Script::Latin
  let mut cur_primary_pending = true
  let mut cur_level = if rtl { 1 } else { 0 }
  let mut cur_rtl = rtl
  let mut cur_scripts : Array[@moon_swash.Script] = []
  let mut cur_tokens : Array[@moon_swash.Token] = Array(
    capacity=if trivial_ltr { text.length() } else { 0 },
  )
  let has_spans = attrs_list.spans_iter().length() > 0
  let mut cur_attrs = attrs_list.defaults()
  let mut has_tab = false
  for ch0 in text {
    let ch = if ch0 == '\t' {
      has_tab = true
      ' '
    } else {
      ch0
    }
    let info = @moon_swash.CharInfo::from_char(ch)
    let script0 = info.properties().script()
    let len_u = utf16_len_of_char(ch0).reinterpret_as_uint()
    let i = off.reinterpret_as_int()
    let attrs_i = if has_spans {
      shape_attrs_key(attrs_for_position(attrs_list, i, text.length()))
    } else {
      cur_attrs
    }
    let level_i = if trivial_ltr {
      0
    } else if levels.get(i) is Some(v) {
      v
    } else if rtl {
      1
    } else {
      0
    }
    let run_rtl = level_i % 2 != 0
    let tok = @moon_swash.Token::Token(ch, off, len_u, info, off)
    let new_run = cur_tokens.length() == 0 ||
      shape_levels_require_new_run(cur_level, level_i) ||
      (has_spans && attrs_i != cur_attrs) ||
      (
        !cur_primary_pending &&
        shape_scripts_require_new_run(cur_primary_script, script0)
      )
    // 只在片段开头解析主脚本的初始状态。
    if new_run {
      if cur_tokens.length() != 0 {
        runs.push({
          script: cur_primary_script,
          scripts: cur_scripts,
          level: cur_level,
          rtl: cur_rtl,
          tokens: cur_tokens,
        })
        cur_tokens = []
        cur_scripts = []
      }
      let primary = shape_primary_script_seed(script0)
      cur_primary_script = primary.0
      cur_primary_pending = primary.1
      cur_level = level_i
      cur_rtl = run_rtl
      cur_attrs = attrs_i
    } else if cur_primary_pending &&
      !(script0 is Common || script0 is Inherited || script0 is Unknown) {
      cur_primary_script = script0
      cur_primary_pending = false
    }
    add_fallback_script(cur_scripts, fallback_script(ch.to_int(), script0))
    cur_tokens.push(tok)
    off = off + len_u
  }
  let glyphs : Array[ShapeGlyph] = Array(capacity=cur_tokens.length())
  if cur_tokens.length() != 0 {
    runs.push({
      script: cur_primary_script,
      scripts: cur_scripts,
      level: cur_level,
      rtl: cur_rtl,
      tokens: cur_tokens,
    })
  }
  if runs.length() > 1 {
    reorder_same_level_runs(runs, rtl)
  }
  for run in runs {
    let run_scripts = run.scripts
    let run_rtl = run.rtl
    let run_tokens = run.tokens
    let run_start = if run_tokens.length() == 0 {
      0
    } else {
      run_tokens[0].offset().reinterpret_as_int()
    }
    let run_end = if run_tokens.length() == 0 {
      run_start
    } else {
      let last = run_tokens[run_tokens.length() - 1]
      (last.offset() + last.len()).reinterpret_as_int()
    }
    // 没有分段样式时，片段的样式表只剩默认样式，和整个样式表等价，不必再切一遍
    let cache_key = ShapeRunKey::new(
      slice_text_utf16(text, run_start, run_end),
      if has_spans {
        attrs_list_for_utf16_range(
          attrs_list,
          run_start,
          run_end,
          text.length(),
        )
      } else {
        attrs_list
      },
      level=run.level,
      line_rtl=rtl,
    )
    if font_system.shape_run_cache.get(cache_key) is Some(cache_glyphs) {
      // 字形不可变：片段从文本开头起时，缓存里的字形原样共用
      if run_start == 0 {
        glyphs.append(cache_glyphs[:])
      } else {
        for g in cache_glyphs {
          glyphs.push({
            ..g,
            start: g.start + run_start,
            end: g.end + run_start,
          })
        }
      }
      continue
    }

    let run_attrs = attrs_for_position(attrs_list, run_start, text.length())
    // 没有样式分段时，resolve 已给出第一候选。等宽字体还要按覆盖率排序。
    // 只有首选字体不匹配或实际遇到缺字时才构造后续的回退列表。
    let family = run_attrs.family_value()
    let direct = !has_spans &&
      !(family is Monospace) &&
      is_default_candidate(
        font_system,
        font_system.fonts[default_font_id],
        family,
        run_attrs.weight_value(),
      )
    let mut fallback : FontFallbackIterState? = None
    let run_font_id = if direct {
      default_font_id
    } else {
      let codepoints = if family is Monospace {
        run_tokens.map(t => t.ch().to_int().reinterpret_as_uint())
      } else {
        []
      }
      let iter = font_fallback_iter_init(
        font_system, run_attrs, run_scripts, codepoints,
      )
      fallback = Some(iter)
      font_fallback_next(font_system, iter).unwrap_or(default_font_id)
    }
    let shape_with = font_id => {
      shape_run_with_font(
        font_system,
        attrs_list,
        run_attrs,
        has_spans,
        levels,
        text.length(),
        rtl,
        run_rtl,
        run.script,
        run_tokens,
        font_id,
      )
    }
    let (default_glyphs, default_missing) = shape_with(run_font_id)
    let mut run_glyphs = default_glyphs
    let missing = default_missing
    if missing.length() > 0 {
      let fallback_iter = match fallback {
        Some(iter) => iter
        None => {
          let iter = font_fallback_iter_init(
            font_system,
            run_attrs,
            run_scripts,
            [],
          )
          // 第一候选已经塑形，下一次从后续候选开始。
          font_fallback_next(font_system, iter) |> ignore
          fallback = Some(iter)
          iter
        }
      }
      let mut char_fonts_tried = font_system.char_fonts.is_empty()
      while true {
        let next = font_fallback_next(font_system, fallback_iter)
        if !char_fonts_tried && fallback_iter.scripts_done {
          char_fonts_tried = true
          run_glyphs = apply_char_fonts(
            font_system,
            text,
            run_attrs.weight_value(),
            run_glyphs,
            missing,
            shape_with,
          )
          if missing.length() == 0 {
            break
          }
        }
        let alt_font_id = match next {
          None => break
          Some(id) => if id == run_font_id { continue } else { id }
        }
        let (fb_glyphs, fb_missing) = shape_with(alt_font_id)
        run_glyphs = merge_fallback_glyphs(
          run_glyphs, missing, fb_glyphs, fb_missing,
        )
        if missing.length() == 0 {
          break
        }
      }
    }
    if fallback is Some(iter) &&
      font_fallback_check_missing(font_system, iter, cache_key.text)
      is Some(info) {
      font_fallback_emit_missing_warning(font_system, info)
    }
    // Moonbow 补丁：要按彩色显示的字素簇换成 emoji 字体的字形
    if may_want_emoji(cache_key.text) {
      run_glyphs = prefer_emoji_glyphs(
        font_system,
        cache_key.text[:],
        run_start,
        run_glyphs,
        font_id => shape_with(font_id).0,
      )
    }
    // Moonbow 补丁：回退链里都没有的字素簇问宿主
    if font_system.external_glyphs is Some(provider) {
      run_glyphs = apply_external_glyphs(
        font_system,
        provider,
        cache_key.text,
        run_start,
        run_glyphs,
        attrs_list,
        run_attrs,
        has_spans,
        text.length(),
        run_font_id,
      )
    }
    run_glyphs = reorder_run_glyphs_for_bidi(text, run_glyphs, rtl, run_rtl)
    // 片段从行首开始时索引已经相对片段，直接缓存它。整行另存，后面
    // 调整制表符宽度时不会写到缓存里。
    if run_start == 0 {
      font_system.shape_run_cache.insert(cache_key, run_glyphs)
      glyphs.append(run_glyphs[:])
    } else {
      let relative = Array(capacity=run_glyphs.length())
      for g in run_glyphs {
        glyphs.push(g)
        relative.push({
          ..g,
          start: g.start - run_start,
          end: g.end - run_start,
        })
      }
      font_system.shape_run_cache.insert(cache_key, relative)
    }
  }

  // If shaping produces no glyphs, fall back to the simple shaper to keep layout stable.
  if glyphs.length() == 0 {
    return ShapeLine::build(
      ShapeLine::empty(),
      text,
      attrs_list,
      shaping,
      tab_width,
    )
  }

  if !has_tab {
    return { text, rtl, glyphs, }
  }
  // Apply tab stops using each tab glyph's own advance as the tab unit.
  let mut x = 0.0
  for i in 0..<glyphs.length() {
    let g0 = glyphs[i]
    let is_tab_glyph = g0.end - g0.start == 1 &&
      g0.start >= 0 &&
      g0.start < text.length() &&
      is_tab(text.code_unit_at(g0.start).to_int())
    if is_tab_glyph {
      let step = g0.x_advance.to_double() * tab_width.to_double()
      if step != 0.0 {
        let next = ((x / step).floor() + 1.0) * step
        let adv = next - x
        let g1 = ShapeGlyph::{ ..g0, x_advance: Float::from_double(adv), }
        glyphs.set(i, g1)
        x = next
      } else {
        x = x + g0.x_advance.to_double()
      }
    } else {
      x = x + g0.x_advance.to_double()
    }
  }
  { text, rtl, glyphs, }
}

///|
pub fn ShapeGlyph::width(self : ShapeGlyph, font_size : Float) -> Float {
  let glyph_font_size = match self.metrics_opt {
    None => font_size
    Some(m) => m.font_size
  }
  glyph_font_size * self.x_advance
}

///|
pub fn ShapeLine::width(self : ShapeLine, font_size : Float) -> Float {
  let mut width = 0.0F
  for glyph in self.glyphs {
    width = width + glyph.width(font_size)
  }
  width
}

///|
fn shape_line_source_text(line : ShapeLine) -> String {
  if line.text.length() > 0 {
    return line.text
  }
  let mut max_end = 0
  for g in line.glyphs {
    if g.end > max_end {
      max_end = g.end
    }
  }
  let sb = StringBuilder(capacity=max_end)
  for _ in 0..<max_end {
    sb.write_char(' ')
  }
  sb.to_string()
}

///|
fn shape_hint_layout_line(line : LayoutLine) -> LayoutLine {
  if line.glyphs.length() == 0 {
    return line
  }
  let glyphs : Array[LayoutGlyph] = []
  let mut x = roundf(line.glyphs[0].x)
  let start_x = x
  for g in line.glyphs {
    let w = roundf(g.w)
    glyphs.push({ ..g, x, w, })
    x = x + w
  }
  { ..line, w: x - start_x, glyphs, }
}

///|
fn shape_max_layout_width(lines : Array[LayoutLine]) -> Float? {
  if lines.length() == 0 {
    return None
  }
  let mut max_w = lines[0].w
  for line in lines {
    if line.w > max_w {
      max_w = line.w
    }
  }
  Some(max_w)
}

///|
fn shape_postprocess_layout(
  text : String,
  lines0 : Array[LayoutLine],
  rtl : Bool,
  align_opt : Align?,
  width_opt : Float?,
  hinting : Hinting,
) -> Array[LayoutLine] {
  let mut lines = lines0
  let default_align = if rtl { Align::Right } else { Left }
  let align = if align_opt is Some(a) { a } else { default_align }
  let line_width_opt = if width_opt is Some(width) {
    Some(width)
  } else {
    shape_max_layout_width(lines)
  }
  if line_width_opt is Some(width) {
    lines = apply_align_with_rtl(text, lines, width, align, rtl)
  }
  if hinting is Enabled {
    let hinted : Array[LayoutLine] = []
    for line in lines {
      hinted.push(shape_hint_layout_line(line))
    }
    lines = hinted
  }
  lines
}

///|
pub fn ShapeLine::layout(
  self : ShapeLine,
  font_size : Float,
  width_opt : Float?,
  wrap : Wrap,
  ellipsize : Ellipsize,
  align : Align?,
  match_mono_width : Float?,
  hinting : Hinting,
) -> Array[LayoutLine] {
  let cell_w = if match_mono_width is Some(w) { w } else { font_size }
  let text = shape_line_source_text(self)
  let lines0 = layout_from_shape(text, self, font_size, cell_w, width_opt, wrap)
  let lines = apply_ellipsize(lines0, ellipsize, wrap, width_opt, font_size)
  shape_postprocess_layout(text, lines, self.rtl, align, width_opt, hinting)
}

///|
pub fn ShapeLine::layout_to_buffer(
  self : ShapeLine,
  font_size : Float,
  width_opt : Float?,
  wrap : Wrap,
  ellipsize : Ellipsize,
  align : Align?,
  layout_lines : Array[LayoutLine],
  match_mono_width : Float?,
  hinting : Hinting,
) -> Unit {
  layout_lines.clear()
  for
    line in self.layout(
      font_size, width_opt, wrap, ellipsize, align, match_mono_width, hinting,
    ) {
    layout_lines.push(line)
  }
}

///|
fn source_start_index(source : @moon_swash.SourceRange) -> Int32 {
  source.start().reinterpret_as_int()
}

///|
fn source_end_index(source : @moon_swash.SourceRange) -> Int32 {
  source.end().reinterpret_as_int()
}

///|
fn build_cluster_starts(
  source : @moon_swash.SourceRange,
  components : ArrayView[@moon_swash.SourceRange],
  glyph_count : Int32,
  rtl : Bool,
) -> Array[Int32] {
  let starts : Array[Int32] = []
  if glyph_count <= 0 {
    return starts
  }
  if components.length() == 0 {
    let source_start = source_start_index(source)
    for _ in 0..<glyph_count {
      starts.push(source_start)
    }
    return starts
  }

  let component_starts : Array[Int32] = []
  for comp in components {
    component_starts.push(source_start_index(comp))
  }
  let m = component_starts.length()
  for i in 0..<glyph_count {
    let bucket = if glyph_count <= m {
      i * m / glyph_count
    } else if i < m {
      i
    } else {
      m - 1
    }
    let k = if rtl { m - 1 - bucket } else { bucket }
    starts.push(component_starts[k])
  }
  starts
}

///|
fn build_cluster_ends(
  starts : Array[Int32],
  source_end : Int32,
  rtl : Bool,
) -> Array[Int32] {
  let n = starts.length()
  let ends : Array[Int32] = []
  for _ in 0..<n {
    ends.push(source_end)
  }
  if n < 2 {
    return ends
  }
  if rtl {
    for i in 1..<n {
      let next_start = starts[i - 1]
      let next_end = ends[i - 1]
      if starts[i] == next_start {
        ends.set(i, next_end)
      } else {
        ends.set(i, next_start)
      }
    }
  } else {
    let mut i = n - 1
    while i > 0 {
      let next_start = starts[i]
      let next_end = ends[i]
      if starts[i - 1] == next_start {
        ends.set(i - 1, next_end)
      } else {
        ends.set(i - 1, next_start)
      }
      i = i - 1
    }
  }
  ends
}

///|
fn clamp_feature_value(value : UInt32) -> UInt16 {
  if value > 0xFFFFU {
    0xFFFF
  } else {
    value.to_uint16()
  }
}

///|
fn attrs_feature_settings(attrs : Attrs) -> Array[@moon_swash.FeatureSetting] {
  let settings : Array[@moon_swash.FeatureSetting] = []
  for feature in attrs.font_features_value().features() {
    settings.push(
      Setting(feature.tag().as_tag(), clamp_feature_value(feature.value())),
    )
  }
  settings
}
