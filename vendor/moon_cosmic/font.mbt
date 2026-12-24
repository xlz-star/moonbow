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
/// Minimal font system wrapper for the MoonBit cosmic-text port.
///
/// Upstream `cosmic-text` uses `fontdb` for font discovery. In this MoonBit port
/// we start with an in-memory font list backed by `moon_swash`.
pub struct FontEntry {
  id : Int32
  family_name : String
  postscript_name : String
  source_data : Bytes
  source_index : Int32
  font : @moon_swash.FontRef
  /// 光栅化用的字体引用：光栅化走上游 `moon_swash/scale`，它认上游的
  /// `FontRef`；塑形走 `vendor/moon_swash` 的补丁版。同一份字体数据，同一下标。
  scale_font : @orig_swash.FontRef?
  charmap_proxy : @moon_swash.CharmapProxy
  attributes : @moon_swash.Attributes
  is_monospace : Bool
  not_emoji : Bool
  /// Moonbow 补丁：塑形每一段都要用的字体信息，加载时算一次。
  priv shape_metrics : FontShapeMetrics
  priv charmap : @moon_swash.Charmap
  /// `wght`、`opsz`、`ital` 轴的 (最小值, 最大值)；字体没有这个轴时为 `None`
  priv wght_axis : (Double, Double)?
  priv opsz_axis : (Double, Double)?
  priv ital_axis : (Double, Double)?
  /// 码点 0..=255 对应的字形（-1 表示还没查过），按需填写
  priv latin_glyphs : FixedArray[Int32]
  /// 回退匹配时才解码本地化的字体族名。
  priv mut family_aliases : Array[String]?
  /// Moonbow 补丁：应用声明的字体族名，见 `FontSystem::load_font_data`
  priv declared_family : String?
}

///|
/// 塑形结果里每个字形都带的字体度量（em 单位）。
priv struct FontShapeMetrics {
  ascent : Float
  descent : Float
  underline : DecorationMetrics
  strikethrough : DecorationMetrics
}

///|
fn font_shape_metrics(metrics : @moon_swash.Metrics) -> FontShapeMetrics {
  let upem = metrics.units_per_em.to_int()
  if upem <= 0 {
    {
      ascent: 0.0F,
      descent: 0.0F,
      underline: DecorationMetrics::new(-0.125F, 1.0F / 14.0F),
      strikethrough: DecorationMetrics::new(0.3F, 1.0F / 14.0F),
    }
  } else {
    let upem_d = upem.to_double()
    let scale = 1.0 / upem_d
    let stroke = if metrics.stroke_size == 0.0 {
      1.0 / 14.0
    } else {
      metrics.stroke_size / upem_d
    }
    {
      ascent: Float::from_double(metrics.ascent * scale),
      descent: Float::from_double(metrics.descent * scale),
      underline: DecorationMetrics::new(
        Float::from_double(metrics.underline_offset / upem_d),
        Float::from_double(stroke),
      ),
      strikethrough: DecorationMetrics::new(
        Float::from_double(metrics.strikeout_offset / upem_d),
        Float::from_double(stroke),
      ),
    }
  }
}

///|
fn font_axis_range(
  font : @moon_swash.FontRef,
  tag : UInt32,
) -> (Double, Double)? {
  match font.variations().find_by_tag(tag) {
    Some(axis) => Some((axis.min_value(), axis.max_value()))
    None => None
  }
}

///|
/// 码点 `code` 在字体里的字形；码点小于 256 的结果缓存起来。
fn FontEntry::map_char(self : FontEntry, code : UInt32) -> UInt16 {
  if code < 256U {
    let i = code.reinterpret_as_int()
    let cached = self.latin_glyphs[i]
    if cached >= 0 {
      return cached.to_uint16()
    }
    let glyph = self.charmap.map(code)
    self.latin_glyphs[i] = glyph.to_int()
    return glyph
  }
  self.charmap.map(code)
}

///|
pub fn FontEntry::id(self : FontEntry) -> Int32 {
  self.id
}

///|
pub fn FontEntry::family_name(self : FontEntry) -> String {
  self.family_name
}

///|
pub fn FontEntry::postscript_name(self : FontEntry) -> String {
  self.postscript_name
}

///|
pub fn FontEntry::source_data(self : FontEntry) -> Bytes {
  self.source_data
}

///|
pub fn FontEntry::source_index(self : FontEntry) -> Int32 {
  self.source_index
}

///|
pub fn FontEntry::font(self : FontEntry) -> @moon_swash.FontRef {
  self.font
}

///|
pub fn FontEntry::charmap_proxy(self : FontEntry) -> @moon_swash.CharmapProxy {
  self.charmap_proxy
}

///|
pub fn FontEntry::attributes(self : FontEntry) -> @moon_swash.Attributes {
  self.attributes
}

///|
pub fn FontEntry::is_monospace(self : FontEntry) -> Bool {
  self.is_monospace
}

///|
pub fn FontEntry::not_emoji(self : FontEntry) -> Bool {
  self.not_emoji
}

///|
pub struct FontSystem {
  /// 汉字按哪个地区的字形选回退字体，见 `FontSystem::set_locale`
  mut locale : String
  /// Moonbow 补丁：系统匹配器为 `locale` 给出的中日韩字体族，空串表示没有
  priv mut han_family : String
  /// Moonbow 补丁：系统给单个字符挑的字体，见 `FontSystem::set_char_font`
  priv char_fonts : @hashmap.HashMap[Int32, (Int32, Int32)]
  /// Moonbow 补丁：应用声明过的字体族名，按这些名字只选声明的字体
  priv declared_families : @hashmap.HashMap[String, Unit]
  fonts : Array[FontEntry]
  priv mut fallback_profile_opt : FallbackProfile?
  /// Moonbow 补丁：已加载字体都画不出的字素簇由宿主提供字形，见 `external_glyphs.mbt`
  priv mut external_glyphs : ((String, Int32, Bool) -> ExternalGlyph?)?
  priv fallback_warning_handler_opt : ((String) -> Unit)?
  font_matches_cache : @hashmap.HashMap[FontMatchAttrs, Array[Int32]]
  codepoint_support_cache : @hashmap.HashMap[
    Int32,
    FontCachedCodepointSupportInfo,
  ]
  shape_context : @shape.ShapeContext
  shape_run_cache : ShapeRunCache
}

///|
pub(all) enum FallbackProfile {
  Unix
  MacOS
  Windows
  Other
}

///|
pub impl Eq for FallbackProfile with fn equal(self, other) {
  match (self, other) {
    (Unix, Unix) => true
    (MacOS, MacOS) => true
    (Windows, Windows) => true
    (Other, Other) => true
    _ => false
  }
}

///|
pub(all) enum FallbackMissingKind {
  Exhausted
  PresetFallback
  ScriptFallback
}

///|
priv struct FontFallbackMissingInfo {
  kind : FallbackMissingKind
  scripts : Array[@moon_swash.Script]
  locale : String
  word : String
  used : String?
}

///|
const FONT_MATCHES_CACHE_SIZE_LIMIT : Int32 = 256

///|
const CODEPOINT_SUPPORTED_PER_FONT_LIMIT : Int32 = 512

///|
const CODEPOINT_NOT_SUPPORTED_PER_FONT_LIMIT : Int32 = 1024

///|
pub fn FontSystem::new() -> FontSystem {
  FontSystem::new_with_locale("en-US")
}

///|
pub fn FontSystem::new_with_locale(locale : String) -> FontSystem {
  {
    locale,
    han_family: "",
    char_fonts: Default::default(),
    declared_families: Default::default(),
    fonts: [],
    fallback_profile_opt: None,
    external_glyphs: None,
    fallback_warning_handler_opt: None,
    font_matches_cache: Default::default(),
    codepoint_support_cache: Default::default(),
    shape_context: ShapeContext(),
    shape_run_cache: ShapeRunCache::new(),
  }
}

///|
pub fn FontSystem::locale(self : FontSystem) -> String {
  self.locale
}

///|
/// Moonbow 补丁：换界面语言。`locale` 是 `ja`、`ko`、`zh-HK`、`zh-TW` 之一，其他值按
/// 简体中文；`han_family` 是系统匹配器给这个语言挑出的字体族（空串表示没有），排在内置
/// 的按语言字体族之后、其他回退字体之前。已缓存的塑形片段一起丢掉。
pub fn FontSystem::set_locale(
  self : FontSystem,
  locale : String,
  han_family~ : String = "",
) -> Unit {
  if self.locale == locale && self.han_family == han_family {
    return
  }
  // 换语言后系统给的字体会不同，由宿主重新指定
  if self.locale != locale {
    self.char_fonts.clear()
  }
  self.locale = locale
  self.han_family = han_family
  self.shape_run_cache.clear()
}

///|
/// Moonbow 补丁：系统给字符 `code` 挑的字体（常规体和粗体在 `fonts` 里的编号，没有粗体时
/// 两个相同）。当前字体和按文种挑的字体都没有这个字符时先用它，再轮到通用的回退列表：后者
/// 用哪个字体取决于已经加载了什么。要在第一次塑形这个字符之前指定。
pub fn FontSystem::set_char_font(
  self : FontSystem,
  code : Int32,
  regular : Int32,
  bold : Int32,
) -> Unit {
  self.char_fonts.set(code, (regular, bold))
}

///|
fn FontSystem::char_font(
  self : FontSystem,
  code : Int32,
  weight : Weight,
) -> Int32? {
  match self.char_fonts.get(code) {
    Some((regular, bold)) =>
      Some(if weight.value >= 600 { bold } else { regular })
    None => None
  }
}

///|
pub fn FontSystem::fonts(self : FontSystem) -> Array[FontEntry] {
  self.fonts
}

///|
/// 族名固定取英文：回退列表按英文族名找字体，不能随界面语言变。
fn font_family_name(font : @moon_swash.FontRef) -> String {
  let strings = font.localized_strings()
  match strings.find_by_id(Family, Some("en-US")) {
    Some(s) => s.to_string()
    None =>
      match strings.find_by_id(Family, None) {
        Some(s) => s.to_string()
        None => ""
      }
  }
}

///|
fn font_postscript_name(font : @moon_swash.FontRef) -> String {
  let strings = font.localized_strings()
  match strings.find_by_id(PostScript, None) {
    Some(s) => s.to_string()
    None => ""
  }
}

///|
fn string_contains_ascii(haystack : String, needle : String) -> Bool {
  let hlen = haystack.length()
  let nlen = needle.length()
  if nlen == 0 {
    return true
  }
  if nlen > hlen {
    return false
  }
  for i in 0..<(hlen - nlen + 1) {
    let mut ok = true
    for j in 0..<nlen {
      if haystack.code_unit_at(i + j) != needle.code_unit_at(j) {
        ok = false
        break
      }
    }
    if ok {
      return true
    }
  }
  false
}

///|
fn is_family_name_id(id : @moon_swash.StringId) -> Bool {
  match id {
    Family | TypographicFamily | WwsFamily => true
    _ => false
  }
}

///|
fn entry_has_family_name(entry : FontEntry, family_name : String) -> Bool {
  if entry.family_name == family_name {
    return true
  }
  if entry.family_aliases is Some(names) {
    return names.contains(family_name)
  }
  let names = []
  for s in entry.font.localized_strings().iter() {
    if is_family_name_id(s.id()) {
      let name = s.to_string()
      if name != entry.family_name && !names.contains(name) {
        names.push(name)
      }
    }
  }
  entry.family_aliases = Some(names)
  names.contains(family_name)
}

///|
fn entry_in_forbidden_fallback(
  entry : FontEntry,
  forbidden_families : Array[String],
) -> Bool {
  for family_name in forbidden_families {
    if entry_has_family_name(entry, family_name) {
      return true
    }
  }
  false
}

///|
/// Load font data (TTF/OTF/TTC bytes) into the system.
///
/// If the bytes do not parse as a font/collection, this is a no-op.
///
/// Moonbow 补丁：给出 `family` 时，这份数据里的字体也按这个名字匹配，自带的族名仍然可用。
/// 其他字体的族名和它相同时，按这个名字只选声明的字体；回退列表不看声明的名字。
pub fn FontSystem::load_font_data(
  self : FontSystem,
  data : Bytes,
  family? : String,
) -> FontSystem {
  let scale_ref = @orig_swash.FontDataRef::from_data(data)
  match @moon_swash.FontDataRef::from_data(data) {
    None => self
    Some(data_ref) => {
      let fonts = self.fonts
      let mut source_index = 0
      for f in data_ref.fonts() {
        let id = fonts.length()
        let family_name = font_family_name(f)
        let postscript_name = font_postscript_name(f)
        let not_emoji = !string_contains_ascii(postscript_name, "Emoji")
        let metrics = f.metrics([])
        let charmap_proxy = @moon_swash.CharmapProxy::from_font(f)
        fonts.push({
          id,
          family_name,
          postscript_name,
          source_data: data,
          source_index,
          font: f,
          scale_font: match scale_ref {
            Some(r) => r.get(source_index)
            None => None
          },
          charmap_proxy,
          attributes: f.attributes(),
          is_monospace: metrics.is_monospace && not_emoji,
          not_emoji,
          shape_metrics: font_shape_metrics(metrics),
          charmap: charmap_proxy.materialize(f),
          wght_axis: font_axis_range(f, SHAPE_WEIGHT_AXIS_TAG),
          opsz_axis: font_axis_range(f, OPTICAL_SIZE_AXIS_TAG),
          ital_axis: font_axis_range(f, ITALIC_AXIS_TAG),
          latin_glyphs: FixedArray::make(256, -1),
          family_aliases: None,
          declared_family: family,
        })
        source_index = source_index + 1
      }
      if family is Some(name) {
        self.declared_families.set(name, ())
      }
      // New fonts change candidate ordering; clear match cache.
      self.font_matches_cache.clear()
      self.shape_run_cache.clear()
      self.fallback_profile_opt = None
      { ..self, fonts, }
    }
  }
}

///|
/// Find a font ID that matches the family selector (best-effort).
pub fn FontSystem::select_family(self : FontSystem, family : Family) -> Int32? {
  select_family_with_weight(self, family, Weight::normal())
}

///|
fn abs_int(v : Int32) -> Int32 {
  if v < 0 {
    0 - v
  } else {
    v
  }
}

///|
struct FontCachedCodepointSupportInfo {
  supported : Array[UInt32]
  not_supported : Array[UInt32]
  mut charmap_opt : @moon_swash.Charmap?
}

///|
fn FontCachedCodepointSupportInfo::new() -> FontCachedCodepointSupportInfo {
  { supported: [], not_supported: [], charmap_opt: None, }
}

///|
pub struct FontMatchAttrs {
  family : Family
  weight : Weight
  stretch : @moon_swash.Stretch
  style : @moon_swash.Style
}

///|
pub impl Eq for FontMatchAttrs with fn equal(self, other) {
  self.family == other.family &&
  self.weight == other.weight &&
  self.stretch == other.stretch &&
  self.style == other.style
}

///|
pub impl Hash for FontMatchAttrs with fn hash_combine(self, hasher) {
  self.family.hash_combine(hasher)
  self.weight.hash_combine(hasher)
  hasher.combine_int(self.stretch.raw().to_int())
  hasher.combine_int(font_style_key(self.style))
}

///|
/// 按名字选字体。应用声明过的名字只认声明的字体，和系统字体重名时也是如此。
fn name_matches(fs : FontSystem, entry : FontEntry, name : String) -> Bool {
  if fs.declared_families.contains(name) {
    entry.declared_family is Some(declared) && declared == name
  } else {
    entry_has_family_name(entry, name)
  }
}

///|
fn family_matches(fs : FontSystem, entry : FontEntry, family : Family) -> Bool {
  match family {
    Name(name) => name_matches(fs, entry, name)
    Monospace | UiMonospace => entry.is_monospace
    Emoji => !entry.not_emoji
    _ => true
  }
}

///|
fn explicit_family_matches(
  fs : FontSystem,
  entry : FontEntry,
  family : Family,
) -> Bool {
  match family {
    Name(name) => name_matches(fs, entry, name)
    Monospace | UiMonospace => entry.is_monospace
    Emoji => !entry.not_emoji
    _ => false
  }
}

///|
fn fallback_profile_to_sub(
  profile : FallbackProfile,
) -> @font_fallback.FallbackProfile {
  match profile {
    Unix => Unix
    MacOS => MacOS
    Windows => Windows
    Other => Other
  }
}

///|
fn fallback_profile_from_sub(
  profile : @font_fallback.FallbackProfile,
) -> FallbackProfile {
  match profile {
    Unix => Unix
    MacOS => MacOS
    Windows => Windows
    Other => Other
  }
}

///|
fn default_fallback_profile(_fs : FontSystem) -> FallbackProfile {
  // Use explicit platform default profile. Runtime font list heuristics are
  // intentionally avoided to keep behavior deterministic.
  fallback_profile_from_sub(@font_fallback.platform_default_fallback_profile())
}

///|
fn fallback_profile(fs : FontSystem) -> FallbackProfile {
  match fs.fallback_profile_opt {
    Some(profile) => profile
    None => {
      let profile = default_fallback_profile(fs)
      fs.fallback_profile_opt = Some(profile)
      profile
    }
  }
}

///|
pub fn FontSystem::set_fallback_profile(
  self : FontSystem,
  profile : FallbackProfile,
) -> FontSystem {
  if self.fallback_profile_opt is Some(current) && current == profile {
    self
  } else {
    { ..self, fallback_profile_opt: Some(profile), }
  }
}

///|
pub fn FontSystem::clear_fallback_profile(self : FontSystem) -> FontSystem {
  { ..self, fallback_profile_opt: None, }
}

///|
pub fn FontSystem::set_fallback_warning_handler(
  self : FontSystem,
  handler : (String) -> Unit,
) -> FontSystem {
  { ..self, fallback_warning_handler_opt: Some(handler), }
}

///|
pub fn FontSystem::clear_fallback_warning_handler(
  self : FontSystem,
) -> FontSystem {
  { ..self, fallback_warning_handler_opt: None, }
}

///|
fn forbidden_fallback_family_names(profile : FallbackProfile) -> Array[String] {
  @font_fallback.forbidden_fallback_family_names(
    fallback_profile_to_sub(profile),
  )
}

///|
fn is_default_candidate(
  fs : FontSystem,
  entry : FontEntry,
  family : Family,
  weight : Weight,
) -> Bool {
  explicit_family_matches(fs, entry, family) &&
  (
    entry_weight_diff(entry, weight) == 0 ||
    entry_variable_weight_match(entry, weight)
  )
}

///|
/// Moonbow 补丁：指定的字体族里没有这个字重时，取字重最接近的那个（`ids` 按字重远近排过
/// 序）。上游此时直接去找回退字体：Android 的等宽字体只有常规体，粗体等宽文字就会落到
/// 比例字体上，落到哪个还取决于加载过什么。
fn split_default_stage_candidates(
  fs : FontSystem,
  family : Family,
  req_weight : Weight,
  ids : Array[Int32],
) -> Array[Int32] {
  let mut closest : Int32? = None
  for id in ids {
    if id < 0 || id >= fs.fonts.length() {
      continue
    }
    let entry = fs.fonts[id]
    if is_default_candidate(fs, entry, family, req_weight) {
      return [id]
    }
    if closest is None && explicit_family_matches(fs, entry, family) {
      closest = Some(id)
    }
  }
  match closest {
    Some(id) => [id]
    None => []
  }
}

///|
fn first_named_fallback_candidate(
  fs : FontSystem,
  req_weight : Weight,
  ids : Array[Int32],
  family_name : String,
) -> Int32? {
  for id in ids {
    if id < 0 || id >= fs.fonts.length() {
      continue
    }
    let entry = fs.fonts[id]
    if (
        entry_weight_diff(entry, req_weight) == 0 ||
        entry_variable_weight_match(entry, req_weight)
      ) &&
      entry_has_family_name(entry, family_name) {
      return Some(id)
    }
  }
  None
}

///|
/// Moonbow 补丁：按文字、语言指定的字体族，字重对不上时取它最接近的那个（`ids` 按字重
/// 远近排过序）。苹方最粗只有 600，只认同字重的话，粗体汉字会落到别的已加载字体上，
/// 字形随加载了什么而变。
fn closest_named_fallback_candidate(
  fs : FontSystem,
  req_weight : Weight,
  ids : Array[Int32],
  family_name : String,
) -> Int32? {
  if first_named_fallback_candidate(fs, req_weight, ids, family_name)
    is Some(id) {
    return Some(id)
  }
  for id in ids {
    if id >= 0 &&
      id < fs.fonts.length() &&
      entry_has_family_name(fs.fonts[id], family_name) {
      return Some(id)
    }
  }
  None
}

///|
fn common_fallback_family_names(profile : FallbackProfile) -> Array[String] {
  @font_fallback.common_fallback_family_names(fallback_profile_to_sub(profile))
}

///|
fn script_uses_fallback_stage(script : @moon_swash.Script) -> Bool {
  @font_fallback.script_uses_fallback_stage(script)
}

///|
fn script_fallback_family_names(
  script : @moon_swash.Script,
  locale : String,
  profile : FallbackProfile,
) -> Array[String] {
  @font_fallback.script_fallback_family_names(
    script,
    locale,
    fallback_profile_to_sub(profile),
  )
}

///|
fn script_in_array(
  scripts : Array[@moon_swash.Script],
  script : @moon_swash.Script,
) -> Bool {
  for s in scripts {
    if s.to_opentype() == script.to_opentype() {
      return true
    }
  }
  false
}

///|
fn entry_supports_any_script(
  entry : FontEntry,
  scripts : Array[@moon_swash.Script],
) -> Bool {
  if scripts.length() == 0 {
    return false
  }
  let systems = entry.font.writing_systems()
  for ws in systems.iter() {
    match ws.script() {
      None => ()
      Some(s) => if script_in_array(scripts, s) { return true }
    }
  }
  false
}

///|
fn better_monospace_fallback_candidate(
  cand : (Int32, Bool, Int32, Int32, Int32),
  best : (Int32, Bool, Int32, Int32, Int32),
) -> Bool {
  let cand_id = cand.0
  let cand_is_primary_default = cand.1
  let cand_weight_diff = cand.2
  let cand_non_matches = cand.3
  let cand_weight = cand.4
  let best_id = best.0
  let best_is_primary_default = best.1
  let best_weight_diff = best.2
  let best_non_matches = best.3
  let best_weight = best.4
  if cand_is_primary_default != best_is_primary_default {
    return cand_is_primary_default
  }
  if cand_weight_diff != best_weight_diff {
    return cand_weight_diff < best_weight_diff
  }
  if cand_non_matches != best_non_matches {
    return cand_non_matches < best_non_matches
  }
  if cand_weight != best_weight {
    return cand_weight < best_weight
  }
  cand_id < best_id
}

///|
fn reorder_monospace_fallback_candidates(
  fs : FontSystem,
  attrs : Attrs,
  scripts : Array[@moon_swash.Script],
  ordered : Array[Int32],
  codepoints : Array[UInt32],
) -> Array[Int32] {
  if !(attrs.family_value() is Monospace) {
    return ordered
  }
  if codepoints.length() == 0 || ordered.length() <= 1 {
    return ordered
  }

  let req_weight = attrs.weight_value()
  let mut primary_default_mono_id : Int32? = None
  for id in ordered {
    match fs.get_font_entry(id) {
      None => ()
      Some(entry) =>
        if entry.is_monospace() && entry_weight_diff(entry, req_weight) == 0 {
          primary_default_mono_id = Some(id)
          break
        }
    }
  }

  let mut has_script_specific_monospace = false
  for id in ordered {
    match fs.get_font_entry(id) {
      None => ()
      Some(entry) =>
        if entry.is_monospace() && entry_supports_any_script(entry, scripts) {
          has_script_specific_monospace = true
          break
        }
    }
  }

  let mono_candidates : Array[(Int32, Bool, Int32, Int32, Int32)] = []
  let non_mono_candidates : Array[Int32] = []
  for id in ordered {
    match fs.get_font_entry(id) {
      None => non_mono_candidates.push(id)
      Some(entry) => {
        let keep_as_mono = if !entry.is_monospace() {
          false
        } else if has_script_specific_monospace {
          match primary_default_mono_id {
            Some(pid) => pid == id || entry_supports_any_script(entry, scripts)
            None => entry_supports_any_script(entry, scripts)
          }
        } else {
          true
        }
        if keep_as_mono {
          let supported = fs.count_supported_codepoints(id, codepoints)
          let info = (
            id,
            match primary_default_mono_id {
              Some(pid) => pid == id
              None => false
            },
            entry_weight_diff(entry, req_weight),
            codepoints.length() - supported,
            entry_weight_raw(entry),
          )
          mono_candidates.push(info)
        } else {
          non_mono_candidates.push(id)
        }
      }
    }
  }

  let n = mono_candidates.length()
  let used : Array[Bool] = Array::makei(n, _ => false)
  let reordered_mono : Array[Int32] = []
  for _ in 0..<n {
    let mut best = -1
    for i in 0..<n {
      if used[i] {
        continue
      }
      if best < 0 ||
        better_monospace_fallback_candidate(
          mono_candidates[i],
          mono_candidates[best],
        ) {
        best = i
      }
    }
    if best >= 0 {
      used.set(best, true)
      reordered_mono.push(mono_candidates[best].0)
    }
  }

  let reordered : Array[Int32] = []
  for id in reordered_mono {
    reordered.push(id)
  }
  for id in non_mono_candidates {
    reordered.push(id)
  }
  reordered
}

///|
priv struct FontFallbackIterState {
  ids : Array[Int32]
  defaults : Array[Int32]
  scripts : Array[@moon_swash.Script]
  common_families : Array[String]
  forbidden_families : Array[String]
  req_weight : Weight
  locale : String
  profile : FallbackProfile
  mut han_family : String
  mut default_i : Int32
  mut script_i : Int32
  mut script_family_i : Int32
  /// Moonbow 补丁：当前字体和按文种挑的字体都给完了，接下来是通用的回退列表
  mut scripts_done : Bool
  mut common_i : Int32
  mut other_i : Int32
  mut emoji_i : Int32
  mut end : Bool
}

///|
fn FontFallbackIterState::new(
  ids : Array[Int32],
  defaults : Array[Int32],
  scripts : Array[@moon_swash.Script],
  common_families : Array[String],
  forbidden_families : Array[String],
  req_weight : Weight,
  locale : String,
  profile : FallbackProfile,
) -> FontFallbackIterState {
  {
    ids,
    defaults,
    scripts,
    common_families,
    forbidden_families,
    req_weight,
    locale,
    profile,
    han_family: "",
    default_i: 0,
    script_i: 0,
    script_family_i: 0,
    scripts_done: false,
    common_i: 0,
    other_i: 0,
    emoji_i: 0,
    end: false,
  }
}

///|
/// Moonbow 补丁：系统匹配器给当前语言挑的中日韩字体，每轮回退只给一次。
///
/// iOS 的匹配器给苹方的界面版 `.PingFang UI SC`（TC、HK 同理）。界面版的字身是 1000/1028，汉字
/// 比同一个 `.ttc` 里的 `PingFang SC` 窄约 2.8%，所以 `PingFang` 有要的字重时用它。`PingFang`
/// 最粗只有 600，没有这个字重时才用界面版，粗体才是真粗体。
fn take_han_candidate(fs : FontSystem, state : FontFallbackIterState) -> Int32? {
  if state.han_family.is_empty() {
    return None
  }
  let family_name = state.han_family
  state.han_family = ""
  let plain = family_name.replace(old=".PingFang UI ", new="PingFang ")
  if plain != family_name &&
    first_named_fallback_candidate(fs, state.req_weight, state.ids, plain)
    is Some(id) {
    return Some(id)
  }
  closest_named_fallback_candidate(fs, state.req_weight, state.ids, family_name)
}

///|
fn font_fallback_next(fs : FontSystem, state : FontFallbackIterState) -> Int32? {
  if state.default_i < state.defaults.length() {
    let next = state.defaults[state.default_i]
    state.default_i = state.default_i + 1
    return Some(next)
  }

  while state.script_i < state.scripts.length() {
    let script = state.scripts[state.script_i]
    // Moonbow 补丁：轮到汉字、假名、注音（韩语下还有谚文）时先试当前语言的字体，再试内置
    // 族名。内置族名要等对应的字体文件加载了才存在，让它们排在前面的话，同一段文字用哪个
    // 字体取决于之前显示过什么。其他语言下的谚文仍走内置的韩文族
    if script is (Han | Hiragana | Katakana | Bopomofo) ||
      (script is Hangul && state.locale == "ko") {
      if take_han_candidate(fs, state) is Some(id) {
        return Some(id)
      }
    }
    let script_families = script_fallback_family_names(
      script,
      state.locale,
      state.profile,
    )
    while state.script_family_i < script_families.length() {
      let family_name = script_families[state.script_family_i]
      state.script_family_i = state.script_family_i + 1
      match
        closest_named_fallback_candidate(
          fs,
          state.req_weight,
          state.ids,
          family_name,
        ) {
        None => ()
        Some(id) => return Some(id)
      }
    }
    state.script_i = state.script_i + 1
    state.script_family_i = 0
  }

  // Moonbow 补丁：没有内置的韩文族时，谚文也用当前语言的字体。不含中日韩字符的片段不能走
  // 这一步，否则指定字体缺的英文字母会用中文字体画
  if state.scripts.iter().any(script => script is Hangul) &&
    take_han_candidate(fs, state) is Some(id) {
    return Some(id)
  }

  state.scripts_done = true
  while state.common_i < state.common_families.length() {
    let family_name = state.common_families[state.common_i]
    state.common_i = state.common_i + 1
    match
      first_named_fallback_candidate(
        fs,
        state.req_weight,
        state.ids,
        family_name,
      ) {
      // Moonbow 补丁：emoji 字体留到最后，见下面
      Some(id) if fs.fonts[id].not_emoji => return Some(id)
      _ => ()
    }
  }

  while state.other_i < state.ids.length() {
    let id = state.ids[state.other_i]
    state.other_i = state.other_i + 1
    if id < 0 || id >= fs.fonts.length() {
      continue
    }
    let entry = fs.fonts[id]
    if entry.not_emoji &&
      !entry_in_forbidden_fallback(entry, state.forbidden_families) {
      return Some(id)
    }
  }

  // Moonbow 补丁：默认按文字呈现的“⚠”“☀”“↗”等要用文字或符号字体，所有文字字体都没有
  // 时才轮到 emoji 字体。要按彩色显示的字素簇由 `prefer_emoji_glyphs` 换过去。
  while state.emoji_i < state.ids.length() {
    let id = state.ids[state.emoji_i]
    state.emoji_i = state.emoji_i + 1
    if id >= 0 && id < fs.fonts.length() && !fs.fonts[id].not_emoji {
      return Some(id)
    }
  }

  state.end = true
  None
}

///|
fn font_fallback_iter_init(
  fs : FontSystem,
  attrs : Attrs,
  scripts : Array[@moon_swash.Script],
  codepoints : Array[UInt32],
) -> FontFallbackIterState {
  let req_weight = attrs.weight_value()
  let profile = fallback_profile(fs)
  let ids0 = get_font_matches(fs, attrs)
  let ids = reorder_monospace_fallback_candidates(
    fs, attrs, scripts, ids0, codepoints,
  )
  let forbidden_families = forbidden_fallback_family_names(profile)
  let defaults = split_default_stage_candidates(
    fs,
    attrs.family_value(),
    req_weight,
    ids,
  )
  let seen_scripts : Array[@moon_swash.Script] = []
  for script in scripts {
    if !script_uses_fallback_stage(script) ||
      script_in_array(seen_scripts, script) {
      continue
    }
    seen_scripts.push(script)
  }
  let state = FontFallbackIterState::new(
    ids,
    defaults,
    seen_scripts,
    common_fallback_family_names(profile),
    forbidden_families,
    req_weight,
    fs.locale,
    profile,
  )
  state.han_family = fs.han_family
  state
}

///|
fn font_face_name(fs : FontSystem, id : Int32) -> String {
  if id < 0 || id >= fs.fonts.length() {
    return "invalid font id"
  }
  let entry = fs.fonts[id]
  if entry.family_name != "" {
    entry.family_name
  } else {
    entry.postscript_name
  }
}

///|
fn font_fallback_check_missing(
  fs : FontSystem,
  state : FontFallbackIterState,
  word : String,
) -> FontFallbackMissingInfo? {
  if state.end {
    return Some({
      kind: Exhausted,
      scripts: state.scripts.copy(),
      locale: fs.locale,
      word,
      used: None,
    })
  }
  if state.other_i > 0 {
    let last_i = state.other_i - 1
    let used = if last_i >= 0 && last_i < state.ids.length() {
      Some(font_face_name(fs, state.ids[last_i]))
    } else {
      None
    }
    return Some({
      kind: PresetFallback,
      scripts: state.scripts.copy(),
      locale: fs.locale,
      word,
      used,
    })
  }
  if state.scripts.length() > 0 && state.common_i > 0 {
    let last_i = state.common_i - 1
    let used = if last_i >= 0 && last_i < state.common_families.length() {
      Some(state.common_families[last_i])
    } else {
      None
    }
    return Some({
      kind: ScriptFallback,
      scripts: state.scripts.copy(),
      locale: fs.locale,
      word,
      used,
    })
  }
  None
}

///|
fn font_fallback_missing_message(info : FontFallbackMissingInfo) -> String {
  let mut scripts = "["
  let mut i = 0
  while i < info.scripts.length() {
    if i > 0 {
      scripts = scripts + ", "
    }
    scripts = scripts + info.scripts[i].name()
    i = i + 1
  }
  scripts = scripts + "]"
  match info.kind {
    Exhausted =>
      "Failed to find any fallback for \{scripts} locale '\{info.locale}': '\{info.word}'"
    PresetFallback => {
      let used = match info.used {
        None => "invalid font id"
        Some(v) => v
      }
      "Failed to find preset fallback for \{scripts} locale '\{info.locale}', used '\{used}': '\{info.word}'"
    }
    ScriptFallback => {
      let used = match info.used {
        None => "invalid font id"
        Some(v) => v
      }
      "Failed to find script fallback for \{scripts} locale '\{info.locale}', used '\{used}': '\{info.word}'"
    }
  }
}

///|
fn font_fallback_emit_missing_warning(
  fs : FontSystem,
  info : FontFallbackMissingInfo,
) -> Unit {
  let message = font_fallback_missing_message(info)
  match fs.fallback_warning_handler_opt {
    None => ()
    Some(handler) => handler(message)
  }
}

///|
fn font_maps_codepoint(
  fs : FontSystem,
  entry : FontEntry,
  codepoint : UInt32,
) -> Bool {
  match fs.codepoint_support_cache.get(entry.id) {
    Some(info) => {
      let ok = cached_codepoint_has_support(info, entry, codepoint)
      fs.codepoint_support_cache.set(entry.id, info)
      ok
    }
    None => {
      let info = FontCachedCodepointSupportInfo::new()
      let ok = cached_codepoint_has_support(info, entry, codepoint)
      fs.codepoint_support_cache.set(entry.id, info)
      ok
    }
  }
}

///|
fn sorted_search_uint(arr : Array[UInt32], value : UInt32) -> (Bool, Int32) {
  let mut low = 0
  let mut high = arr.length()
  while low < high {
    let mid = low + (high - low) / 2
    let cur = arr[mid]
    if cur == value {
      return (true, mid)
    }
    if cur < value {
      low = mid + 1
    } else {
      high = mid
    }
  }
  (false, low)
}

///|
fn cached_codepoint_has_support(
  info : FontCachedCodepointSupportInfo,
  entry : FontEntry,
  codepoint : UInt32,
) -> Bool {
  let (supported_hit, supported_insert_pos) = sorted_search_uint(
    info.supported,
    codepoint,
  )
  if supported_hit {
    return true
  }
  let (not_supported_hit, not_supported_insert_pos) = sorted_search_uint(
    info.not_supported,
    codepoint,
  )
  if not_supported_hit {
    return false
  }

  let cm = match info.charmap_opt {
    Some(cached) => cached
    None => {
      let built = entry.charmap_proxy.materialize(entry.font)
      info.charmap_opt = Some(built)
      built
    }
  }
  let ok = cm.map(codepoint) != 0
  if ok {
    if supported_insert_pos != CODEPOINT_SUPPORTED_PER_FONT_LIMIT {
      info.supported.insert(supported_insert_pos, codepoint)
      info.supported.truncate(CODEPOINT_SUPPORTED_PER_FONT_LIMIT)
    }
  } else if not_supported_insert_pos != CODEPOINT_NOT_SUPPORTED_PER_FONT_LIMIT {
    info.not_supported.insert(not_supported_insert_pos, codepoint)
    info.not_supported.truncate(CODEPOINT_NOT_SUPPORTED_PER_FONT_LIMIT)
  }
  ok
}

///|
fn entry_weight_diff(entry : FontEntry, req_weight : Weight) -> Int32 {
  let a = entry.attributes.weight().value.to_int()
  abs_int(a - req_weight.value)
}

///|
fn entry_weight_raw(entry : FontEntry) -> Int32 {
  entry.attributes.weight().value.to_int()
}

///|
fn entry_stretch_raw(entry : FontEntry) -> Int32 {
  entry.attributes.stretch().raw().to_int()
}

///|
fn entry_stretch_diff(
  entry : FontEntry,
  req_stretch : @moon_swash.Stretch,
) -> Int32 {
  abs_int(entry_stretch_raw(entry) - req_stretch.raw().to_int())
}

///|
fn style_bucket(style : @moon_swash.Style) -> Int32 {
  match style {
    Normal => 0
    Italic => 1
    Oblique(_) => 2
  }
}

///|
fn style_diff(lhs : @moon_swash.Style, rhs : @moon_swash.Style) -> Int32 {
  let a = style_bucket(lhs)
  let b = style_bucket(rhs)
  if a == b {
    0
  } else if (a == 1 && b == 2) || (a == 2 && b == 1) {
    1
  } else {
    2
  }
}

///|
fn entry_style_diff(entry : FontEntry, req_style : @moon_swash.Style) -> Int32 {
  style_diff(entry.attributes.style(), req_style)
}

///|
fn entry_variable_weight_match(entry : FontEntry, req_weight : Weight) -> Bool {
  if entry_weight_diff(entry, req_weight) == 0 ||
    !entry.attributes.has_weight_variation() {
    return false
  }
  match entry.wght_axis {
    None => false
    Some((min_w, max_w)) => {
      let w = req_weight.value.to_double()
      w >= min_w && w <= max_w
    }
  }
}

///|
fn better_font_match(
  cand : (Int32, Bool, Int32, Int32, Int32, Int32, Int32, Bool),
  best : (Int32, Bool, Int32, Int32, Int32, Int32, Int32, Bool),
) -> Bool {
  let cand_id = cand.0
  let cand_not_emoji = cand.1
  let cand_wdiff = cand.2
  let cand_stretch_diff = cand.3
  let cand_style_diff = cand.4
  let cand_weight = cand.5
  let cand_stretch = cand.6
  let best_id = best.0
  let best_not_emoji = best.1
  let best_wdiff = best.2
  let best_stretch_diff = best.3
  let best_style_diff = best.4
  let best_weight = best.5
  let best_stretch = best.6
  if cand_not_emoji != best_not_emoji {
    // Keep the same ordering semantics as reference `FontMatchKey` derived Ord.
    return !cand_not_emoji
  }
  if cand_wdiff != best_wdiff {
    return cand_wdiff < best_wdiff
  }
  if cand_stretch_diff != best_stretch_diff {
    return cand_stretch_diff < best_stretch_diff
  }
  if cand_style_diff != best_style_diff {
    return cand_style_diff < best_style_diff
  }
  if cand_weight != best_weight {
    return cand_weight < best_weight
  }
  if cand_stretch != best_stretch {
    return cand_stretch < best_stretch
  }
  cand_id < best_id
}

///|
fn build_font_matches(fs : FontSystem, attrs : Attrs) -> Array[Int32] {
  let family = attrs.family_value()
  let req_weight = attrs.weight_value()
  let req_stretch = attrs.stretch_value()
  let req_style = attrs.style_value()
  let candidates : Array[(Int32, Bool, Int32, Int32, Int32, Int32, Int32, Bool)] = []
  for e in fs.fonts {
    candidates.push(
      (
        e.id,
        e.not_emoji,
        entry_weight_diff(e, req_weight),
        entry_stretch_diff(e, req_stretch),
        entry_style_diff(e, req_style),
        entry_weight_raw(e),
        entry_stretch_raw(e),
        entry_variable_weight_match(e, req_weight),
      ),
    )
  }
  let n = candidates.length()
  let used : Array[Bool] = Array::makei(n, _ => false)
  let ids : Array[Int32] = []
  for _ in 0..<n {
    let mut best_i = -1
    for i in 0..<n {
      if used[i] {
        continue
      }
      if best_i < 0 || better_font_match(candidates[i], candidates[best_i]) {
        best_i = i
      }
    }
    if best_i >= 0 {
      used.set(best_i, true)
      ids.push(candidates[best_i].0)
    }
  }

  // Keep candidate ordering close to upstream:
  // sort globally by match score, then move query best family match to front.
  let mut preferred : (Int32, Bool, Int32, Int32, Int32, Int32, Int32, Bool)? = None
  for e in fs.fonts {
    if !explicit_family_matches(fs, e, family) {
      continue
    }
    let cand = (
      e.id,
      e.not_emoji,
      entry_weight_diff(e, req_weight),
      entry_stretch_diff(e, req_stretch),
      entry_style_diff(e, req_style),
      entry_weight_raw(e),
      entry_stretch_raw(e),
      entry_variable_weight_match(e, req_weight),
    )
    match preferred {
      None => preferred = Some(cand)
      Some(best) => if better_font_match(cand, best) { preferred = Some(cand) }
    }
  }

  match preferred {
    None => ids
    Some(best) => {
      let pid = best.0
      if ids.length() == 0 || ids[0] == pid {
        return ids
      }
      let reordered : Array[Int32] = [pid]
      for id in ids {
        if id != pid {
          reordered.push(id)
        }
      }
      reordered
    }
  }
}

///|
// 内部只读访问，只有把数组交给外部调用者时才复制。
fn get_font_matches(fs : FontSystem, attrs : Attrs) -> Array[Int32] {
  if fs.font_matches_cache.length() >= FONT_MATCHES_CACHE_SIZE_LIMIT {
    fs.font_matches_cache.clear()
  }
  let key = FontMatchAttrs::{
    family: attrs.family_value(),
    weight: attrs.weight_value(),
    stretch: attrs.stretch_value(),
    style: attrs.style_value(),
  }
  match fs.font_matches_cache.get(key) {
    Some(ids) => ids
    None => {
      let ids = build_font_matches(fs, attrs)
      fs.font_matches_cache.set(key, ids)
      ids
    }
  }
}

///|
fn codepoint_to_char(codepoint : UInt32) -> Char? {
  if codepoint > 0x10FFFF {
    None
  } else {
    let v = codepoint.reinterpret_as_int()
    if v >= 0xD800 && v <= 0xDFFF {
      return None
    }
    Some(v.unsafe_to_char())
  }
}

///|
/// Get ordered font match candidates for attrs (cached).
pub fn FontSystem::font_matches(
  self : FontSystem,
  attrs : Attrs,
) -> Array[Int32] {
  get_font_matches(self, attrs).copy()
}

///|
pub fn FontSystem::font_matches_for_script(
  self : FontSystem,
  attrs : Attrs,
  script : @moon_swash.Script,
) -> Array[Int32] {
  self.font_matches_for_scripts_with_codepoints(attrs, [script], [])
}

///|
pub fn FontSystem::font_matches_for_scripts(
  self : FontSystem,
  attrs : Attrs,
  scripts : Array[@moon_swash.Script],
) -> Array[Int32] {
  self.font_matches_for_scripts_with_codepoints(attrs, scripts, [])
}

///|
pub fn FontSystem::font_matches_for_scripts_with_codepoints(
  self : FontSystem,
  attrs : Attrs,
  scripts : Array[@moon_swash.Script],
  codepoints : Array[UInt32],
) -> Array[Int32] {
  let iter = font_fallback_iter_init(self, attrs, scripts, codepoints)
  let staged : Array[Int32] = []
  while true {
    match font_fallback_next(self, iter) {
      None => break
      Some(id) => staged.push(id)
    }
  }
  staged
}

///|
pub fn FontSystem::count_supported_codepoints(
  self : FontSystem,
  font_id : Int32,
  codepoints : Array[UInt32],
) -> Int32 {
  if font_id < 0 || font_id >= self.fonts.length() {
    return 0
  }
  let entry = self.fonts[font_id]
  let mut count = 0
  for cp in codepoints {
    if font_maps_codepoint(self, entry, cp) {
      count = count + 1
    }
  }
  count
}

///|
fn select_family_with_weight(
  fs : FontSystem,
  family : Family,
  req_weight : Weight,
) -> Int32? {
  let attrs = Attrs::new().family(family).weight(req_weight)
  let ids = get_font_matches(fs, attrs)
  for id in ids {
    if id >= 0 &&
      id < fs.fonts.length() &&
      family_matches(fs, fs.fonts[id], family) {
      return Some(id)
    }
  }
  None
}

///|
/// Resolve a font ID for a specific codepoint (best-effort).
///
/// This prefers the requested family (when present) and then minimizes weight
/// difference, falling back to any loaded font that supports the codepoint.
pub fn FontSystem::resolve_for_codepoint(
  self : FontSystem,
  attrs : Attrs,
  codepoint : UInt32,
) -> Int32? {
  let scripts : Array[@moon_swash.Script] = []
  match codepoint_to_char(codepoint) {
    None => ()
    Some(ch) =>
      scripts.push(@moon_swash.CharInfo::from_char(ch).properties().script())
  }
  let matches = if scripts.length() > 0 {
    self.font_matches_for_scripts(attrs, scripts)
  } else {
    get_font_matches(self, attrs)
  }
  for id in matches {
    if id < 0 || id >= self.fonts.length() {
      continue
    }
    let e = self.fonts[id]
    if font_maps_codepoint(self, e, codepoint) {
      return Some(id)
    }
  }
  self.resolve(attrs)
}

///|
/// Resolve a font ID for the given attrs (best-effort).
pub fn FontSystem::resolve(self : FontSystem, attrs : Attrs) -> Int32? {
  let matches = get_font_matches(self, attrs)
  if matches.length() > 0 {
    Some(matches[0])
  } else if self.fonts.length() > 0 {
    Some(0)
  } else {
    None
  }
}

///|
pub fn FontSystem::get_font(
  self : FontSystem,
  font_id : Int32,
) -> @moon_swash.FontRef? {
  if font_id < 0 || font_id >= self.fonts.length() {
    return None
  }
  Some(self.fonts[font_id].font)
}

///|
/// 光栅化用的上游 `FontRef`，见 `FontEntry::scale_font`。
fn FontSystem::get_scale_font(
  self : FontSystem,
  font_id : Int32,
) -> @orig_swash.FontRef? {
  if font_id < 0 || font_id >= self.fonts.length() {
    return None
  }
  self.fonts[font_id].scale_font
}

///|
/// Get the full FontEntry for a font_id (useful for downstream rasterization with TTC collections).
pub fn FontSystem::get_font_entry(
  self : FontSystem,
  font_id : Int32,
) -> FontEntry? {
  if font_id < 0 || font_id >= self.fonts.length() {
    return None
  }
  Some(self.fonts[font_id])
}

///|
pub extend FallbackProfile with Eq::{not_equal, equal}

///|
pub extend FontMatchAttrs with Eq::{not_equal, equal}

///|
pub extend FontMatchAttrs with Hash::{hash, hash_combine}
