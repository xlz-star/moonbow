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
/// Core text attributes ported from `cosmic-text/src/attrs.rs`.

///|
/// Text color (ARGB packed, aligned with upstream).
pub struct Color {
  value : UInt32
}

///|
pub impl Eq for Color with fn equal(self, other) {
  self.value == other.value
}

///|
pub impl Hash for Color with fn hash_combine(self, hasher) {
  hasher.combine_uint(self.value)
}

///|
pub fn Color::rgba(r : Byte, g : Byte, b : Byte, a : Byte) -> Color {
  let av = a.to_int().reinterpret_as_uint()
  let rv = r.to_int().reinterpret_as_uint()
  let gv = g.to_int().reinterpret_as_uint()
  let bv = b.to_int().reinterpret_as_uint()
  { value: (av << 24) | (rv << 16) | (gv << 8) | bv, }
}

///|
pub fn Color::rgb(r : Byte, g : Byte, b : Byte) -> Color {
  Color::rgba(r, g, b, 0xFF)
}

///|
pub fn Color::r(self : Color) -> Byte {
  ((self.value & 0x00FF0000) >> 16).reinterpret_as_int().to_byte()
}

///|
pub fn Color::g(self : Color) -> Byte {
  ((self.value & 0x0000FF00) >> 8).reinterpret_as_int().to_byte()
}

///|
pub fn Color::b(self : Color) -> Byte {
  (self.value & 0x000000FF).reinterpret_as_int().to_byte()
}

///|
pub fn Color::a(self : Color) -> Byte {
  ((self.value & 0xFF000000) >> 24).reinterpret_as_int().to_byte()
}

///|
pub fn Color::as_rgba(self : Color) -> (Byte, Byte, Byte, Byte) {
  (self.r(), self.g(), self.b(), self.a())
}

///|
/// Font family selector.
///
/// This mirrors the generic families exposed by `cosmic-text` and extends them
/// with the CSS/Bevy generic families required by modern text stacks.
pub(all) enum Family {
  Name(String)
  Serif
  SansSerif
  Cursive
  Fantasy
  Monospace
  SystemUi
  UiSerif
  UiSansSerif
  UiMonospace
  UiRounded
  Emoji
  Math
  FangSong
}

///|
pub impl Eq for Family with fn equal(self, other) {
  match (self, other) {
    (Name(a), Name(b)) => a == b
    (Serif, Serif) => true
    (SansSerif, SansSerif) => true
    (Cursive, Cursive) => true
    (Fantasy, Fantasy) => true
    (Monospace, Monospace) => true
    (SystemUi, SystemUi) => true
    (UiSerif, UiSerif) => true
    (UiSansSerif, UiSansSerif) => true
    (UiMonospace, UiMonospace) => true
    (UiRounded, UiRounded) => true
    (Emoji, Emoji) => true
    (Math, Math) => true
    (FangSong, FangSong) => true
    _ => false
  }
}

///|
pub impl Hash for Family with fn hash_combine(self, hasher) {
  match self {
    Name(name) => {
      hasher.combine_int(0)
      hasher.combine_string(name)
    }
    Serif => hasher.combine_int(1)
    SansSerif => hasher.combine_int(2)
    Cursive => hasher.combine_int(3)
    Fantasy => hasher.combine_int(4)
    Monospace => hasher.combine_int(5)
    SystemUi => hasher.combine_int(6)
    UiSerif => hasher.combine_int(7)
    UiSansSerif => hasher.combine_int(8)
    UiMonospace => hasher.combine_int(9)
    UiRounded => hasher.combine_int(10)
    Emoji => hasher.combine_int(11)
    Math => hasher.combine_int(12)
    FangSong => hasher.combine_int(13)
  }
}

///|
pub impl Show for Family with fn output(self, logger) {
  match self {
    Name(name) => {
      logger.write_string("Name(\"")
      logger.write_string(name)
      logger.write_string("\")")
    }
    Serif => logger.write_string("Serif")
    SansSerif => logger.write_string("SansSerif")
    Cursive => logger.write_string("Cursive")
    Fantasy => logger.write_string("Fantasy")
    Monospace => logger.write_string("Monospace")
    SystemUi => logger.write_string("SystemUi")
    UiSerif => logger.write_string("UiSerif")
    UiSansSerif => logger.write_string("UiSansSerif")
    UiMonospace => logger.write_string("UiMonospace")
    UiRounded => logger.write_string("UiRounded")
    Emoji => logger.write_string("Emoji")
    Math => logger.write_string("Math")
    FangSong => logger.write_string("FangSong")
  }
}

///|
/// Font weight (1..=1000). This is a simplified stand-in for `fontdb::Weight`.
pub struct Weight {
  value : Int32
}

///|
/// Metrics, but implementing Eq and Hash using u32 representation of f32.
///
/// This mirrors upstream `cosmic-text` CacheMetrics, enabling per-span metrics
/// overrides (font size / line height) while keeping Attrs hashable.
pub struct CacheMetrics {
  font_size_bits : UInt32
  line_height_bits : UInt32
}

///|
fn attrs_f32_from_bits(bits : UInt32) -> Float {
  Float::reinterpret_from_uint(bits)
}

///|
fn float_to_bits(v : Float) -> UInt32 {
  v.reinterpret_as_uint()
}

///|
pub fn CacheMetrics::from_metrics(metrics : Metrics) -> CacheMetrics {
  {
    font_size_bits: float_to_bits(metrics.font_size),
    line_height_bits: float_to_bits(metrics.line_height),
  }
}

///|
pub fn CacheMetrics::to_metrics(self : CacheMetrics) -> Metrics {
  Metrics::new(
    attrs_f32_from_bits(self.font_size_bits),
    attrs_f32_from_bits(self.line_height_bits),
  )
}

///|
pub fn CacheMetrics::font_size(self : CacheMetrics) -> Float {
  attrs_f32_from_bits(self.font_size_bits)
}

///|
pub fn CacheMetrics::line_height(self : CacheMetrics) -> Float {
  attrs_f32_from_bits(self.line_height_bits)
}

///|
pub impl Eq for CacheMetrics with fn equal(self, other) {
  self.font_size_bits == other.font_size_bits &&
  self.line_height_bits == other.line_height_bits
}

///|
pub impl Hash for CacheMetrics with fn hash_combine(self, hasher) {
  hasher.combine_uint(self.font_size_bits)
  hasher.combine_uint(self.line_height_bits)
}

///|
pub impl Show for CacheMetrics with fn output(self, logger) {
  logger.write_string("CacheMetrics{font_size_bits=")
  logger.write_string(self.font_size_bits.to_string())
  logger.write_string(", line_height_bits=")
  logger.write_string(self.line_height_bits.to_string())
  logger.write_string("}")
}

///|
pub fn Weight::new(value : Int32) -> Weight {
  { value, }
}

///|
pub fn Weight::normal() -> Weight {
  Weight::new(400)
}

///|
pub fn Weight::bold() -> Weight {
  Weight::new(700)
}

///|
pub fn Weight::value(self : Weight) -> Int32 {
  self.value
}

///|
pub impl Eq for Weight with fn equal(self, other) {
  self.value == other.value
}

///|
pub impl Hash for Weight with fn hash_combine(self, hasher) {
  hasher.combine_int(self.value)
}

///|
pub impl Show for Weight with fn output(self, logger) {
  logger.write_string(self.value.to_string())
}

///|
pub struct FeatureTag {
  value : UInt32
}

///|
pub fn FeatureTag::new(tag : String) -> FeatureTag {
  { value: @moon_swash.tag_from_str_lossy(tag), }
}

///|
pub fn FeatureTag::from_tag(tag : UInt32) -> FeatureTag {
  { value: tag, }
}

///|
pub fn FeatureTag::as_tag(self : FeatureTag) -> UInt32 {
  self.value
}

///|
pub impl Eq for FeatureTag with fn equal(self, other) {
  self.value == other.value
}

///|
pub impl Hash for FeatureTag with fn hash_combine(self, hasher) {
  hasher.combine_uint(self.value)
}

///|
pub struct Feature {
  tag : FeatureTag
  value : UInt32
}

///|
pub fn Feature::new(tag : FeatureTag, value : UInt32) -> Feature {
  { tag, value, }
}

///|
pub fn Feature::tag(self : Feature) -> FeatureTag {
  self.tag
}

///|
pub fn Feature::value(self : Feature) -> UInt32 {
  self.value
}

///|
pub impl Eq for Feature with fn equal(self, other) {
  self.tag == other.tag && self.value == other.value
}

///|
pub impl Hash for Feature with fn hash_combine(self, hasher) {
  self.tag.hash_combine(hasher)
  hasher.combine_uint(self.value)
}

///|
pub struct FontFeatures {
  features : Array[Feature]
}

///|
pub fn FontFeatures::new() -> FontFeatures {
  { features: [], }
}

///|
pub fn FontFeatures::features(self : FontFeatures) -> Array[Feature] {
  self.features
}

///|
pub fn FontFeatures::set(
  self : FontFeatures,
  tag : FeatureTag,
  value : UInt32,
) -> FontFeatures {
  let features = self.features
  features.push(Feature::new(tag, value))
  { features, }
}

///|
pub fn FontFeatures::enable(
  self : FontFeatures,
  tag : FeatureTag,
) -> FontFeatures {
  self.set(tag, 1U)
}

///|
pub fn FontFeatures::disable(
  self : FontFeatures,
  tag : FeatureTag,
) -> FontFeatures {
  self.set(tag, 0U)
}

///|
pub impl Eq for FontFeatures with fn equal(self, other) {
  if self.features.length() != other.features.length() {
    return false
  }
  for i in 0..<self.features.length() {
    if self.features[i] != other.features[i] {
      return false
    }
  }
  true
}

///|
pub impl Hash for FontFeatures with fn hash_combine(self, hasher) {
  hasher.combine_int(self.features.length())
  for feature in self.features {
    feature.hash_combine(hasher)
  }
}

///|
pub struct LetterSpacing {
  bits : UInt32
}

///|
fn letter_spacing_is_nan(bits : UInt32) -> Bool {
  (bits & 0x7F800000U) == 0x7F800000U && (bits & 0x007FFFFFU) != 0U
}

///|
fn normalize_letter_spacing_bits(value : Float) -> UInt32 {
  let bits = float_to_bits(value)
  if letter_spacing_is_nan(bits) {
    0x7FC00000U
  } else if bits == 0x80000000U {
    0U
  } else {
    bits
  }
}

///|
pub fn LetterSpacing::new(value : Float) -> LetterSpacing {
  { bits: normalize_letter_spacing_bits(value), }
}

///|
pub fn LetterSpacing::value(self : LetterSpacing) -> Float {
  attrs_f32_from_bits(self.bits)
}

///|
pub impl Eq for LetterSpacing with fn equal(self, other) {
  self.bits == other.bits
}

///|
pub impl Hash for LetterSpacing with fn hash_combine(self, hasher) {
  hasher.combine_uint(self.bits)
}

///|
pub(all) enum UnderlineStyle {
  None
  Single
  Double
}

///|
pub impl Eq for UnderlineStyle with fn equal(self, other) {
  match (self, other) {
    (None, None) => true
    (Single, Single) => true
    (Double, Double) => true
    _ => false
  }
}

///|
pub impl Hash for UnderlineStyle with fn hash_combine(self, hasher) {
  match self {
    None => hasher.combine_int(0)
    Single => hasher.combine_int(1)
    Double => hasher.combine_int(2)
  }
}

///|
pub struct TextDecoration {
  underline : UnderlineStyle
  underline_color_opt : Color?
  strikethrough : Bool
  strikethrough_color_opt : Color?
  overline : Bool
  overline_color_opt : Color?
}

///|
pub fn TextDecoration::new() -> TextDecoration {
  {
    underline: None,
    underline_color_opt: None,
    strikethrough: false,
    strikethrough_color_opt: None,
    overline: false,
    overline_color_opt: None,
  }
}

///|
pub fn TextDecoration::has_decoration(self : TextDecoration) -> Bool {
  self.underline != None || self.strikethrough || self.overline
}

///|
pub impl Eq for TextDecoration with fn equal(self, other) {
  self.underline == other.underline &&
  self.underline_color_opt == other.underline_color_opt &&
  self.strikethrough == other.strikethrough &&
  self.strikethrough_color_opt == other.strikethrough_color_opt &&
  self.overline == other.overline &&
  self.overline_color_opt == other.overline_color_opt
}

///|
pub impl Hash for TextDecoration with fn hash_combine(self, hasher) {
  self.underline.hash_combine(hasher)
  match self.underline_color_opt {
    None => hasher.combine_int(0)
    Some(color) => {
      hasher.combine_int(1)
      color.hash_combine(hasher)
    }
  }
  hasher.combine_int(if self.strikethrough { 1 } else { 0 })
  match self.strikethrough_color_opt {
    None => hasher.combine_int(0)
    Some(color) => {
      hasher.combine_int(1)
      color.hash_combine(hasher)
    }
  }
  hasher.combine_int(if self.overline { 1 } else { 0 })
  match self.overline_color_opt {
    None => hasher.combine_int(0)
    Some(color) => {
      hasher.combine_int(1)
      color.hash_combine(hasher)
    }
  }
}

///|
pub struct DecorationMetrics {
  offset : Float
  thickness : Float
}

///|
pub fn DecorationMetrics::new(
  offset : Float,
  thickness : Float,
) -> DecorationMetrics {
  { offset, thickness, }
}

///|
pub impl Eq for DecorationMetrics with fn equal(self, other) {
  self.offset == other.offset && self.thickness == other.thickness
}

///|
pub impl Hash for DecorationMetrics with fn hash_combine(self, hasher) {
  hasher.combine_uint(float_to_bits(self.offset))
  hasher.combine_uint(float_to_bits(self.thickness))
}

///|
pub struct GlyphDecorationData {
  text_decoration : TextDecoration
  underline_metrics : DecorationMetrics
  strikethrough_metrics : DecorationMetrics
  ascent : Float
}

///|
pub impl Eq for GlyphDecorationData with fn equal(self, other) {
  self.text_decoration == other.text_decoration &&
  self.underline_metrics == other.underline_metrics &&
  self.strikethrough_metrics == other.strikethrough_metrics &&
  self.ascent == other.ascent
}

///|
pub impl Hash for GlyphDecorationData with fn hash_combine(self, hasher) {
  self.text_decoration.hash_combine(hasher)
  self.underline_metrics.hash_combine(hasher)
  self.strikethrough_metrics.hash_combine(hasher)
  hasher.combine_uint(float_to_bits(self.ascent))
}

///|
pub struct Attrs {
  color_opt : Color?
  metadata : Int32
  family : Family
  weight : Weight
  stretch : @moon_swash.Stretch
  style : @moon_swash.Style
  cache_key_flags : CacheKeyFlags
  metrics_opt : CacheMetrics?
  letter_spacing_opt : LetterSpacing?
  font_features : FontFeatures
  text_decoration : TextDecoration
  /// Moonbow 补丁：光学字号（pt）。大于 0 时，带 `opsz` 轴的可变字体按它塑形
  /// 和光栅化（macOS 的 SF 在小字号下字形更宽、间距更松）；0 表示用字体默认值
  optical_size : Float
}

///|
pub fn Attrs::new() -> Attrs {
  Attrs::with_metadata(0)
}

///|
pub fn Attrs::with_metadata(metadata : Int32) -> Attrs {
  {
    color_opt: None,
    metadata,
    family: SansSerif,
    weight: Weight::normal(),
    stretch: @moon_swash.Stretch::normal(),
    style: Normal,
    cache_key_flags: 0U,
    metrics_opt: None,
    letter_spacing_opt: None,
    font_features: FontFeatures::new(),
    text_decoration: TextDecoration::new(),
    optical_size: 0.0,
  }
}

///|
pub fn Attrs::metadata(self : Attrs) -> Int32 {
  self.metadata
}

///|
pub fn Attrs::color(self : Attrs, color : Color) -> Attrs {
  { ..self, color_opt: Some(color), }
}

///|
pub fn Attrs::family(self : Attrs, family : Family) -> Attrs {
  { ..self, family, }
}

///|
pub fn Attrs::weight(self : Attrs, weight : Weight) -> Attrs {
  { ..self, weight, }
}

///|
/// 设置光学字号（pt），见 `optical_size` 字段（Moonbow 补丁）。
pub fn Attrs::optical_size(self : Attrs, size : Float) -> Attrs {
  { ..self, optical_size: size, }
}

///|
pub fn Attrs::optical_size_value(self : Attrs) -> Float {
  self.optical_size
}

///|
pub fn Attrs::stretch(self : Attrs, stretch : @moon_swash.Stretch) -> Attrs {
  { ..self, stretch, }
}

///|
pub fn Attrs::style(self : Attrs, style : @moon_swash.Style) -> Attrs {
  { ..self, style, }
}

///|
pub fn Attrs::cache_key_flags(
  self : Attrs,
  cache_key_flags : CacheKeyFlags,
) -> Attrs {
  { ..self, cache_key_flags, }
}

///|
/// Set Metrics, overriding values in Buffer for this span.
pub fn Attrs::metrics(self : Attrs, metrics : Metrics) -> Attrs {
  { ..self, metrics_opt: Some(CacheMetrics::from_metrics(metrics)), }
}

///|
pub fn Attrs::letter_spacing(self : Attrs, letter_spacing : Float) -> Attrs {
  { ..self, letter_spacing_opt: Some(LetterSpacing::new(letter_spacing)), }
}

///|
pub fn Attrs::font_features(
  self : Attrs,
  font_features : FontFeatures,
) -> Attrs {
  { ..self, font_features, }
}

///|
pub fn Attrs::text_decoration(
  self : Attrs,
  text_decoration : TextDecoration,
) -> Attrs {
  { ..self, text_decoration, }
}

///|
pub fn Attrs::underline(self : Attrs, style : UnderlineStyle) -> Attrs {
  let td = TextDecoration::{ ..self.text_decoration, underline: style, }
  { ..self, text_decoration: td, }
}

///|
pub fn Attrs::underline_color(self : Attrs, color : Color) -> Attrs {
  let td = TextDecoration::{
    ..self.text_decoration,
    underline_color_opt: Some(color),
  }
  { ..self, text_decoration: td, }
}

///|
pub fn Attrs::strikethrough(self : Attrs) -> Attrs {
  let td = TextDecoration::{ ..self.text_decoration, strikethrough: true, }
  { ..self, text_decoration: td, }
}

///|
pub fn Attrs::strikethrough_color(self : Attrs, color : Color) -> Attrs {
  let td = TextDecoration::{
    ..self.text_decoration,
    strikethrough_color_opt: Some(color),
  }
  { ..self, text_decoration: td, }
}

///|
pub fn Attrs::overline(self : Attrs) -> Attrs {
  let td = TextDecoration::{ ..self.text_decoration, overline: true, }
  { ..self, text_decoration: td, }
}

///|
pub fn Attrs::overline_color(self : Attrs, color : Color) -> Attrs {
  let td = TextDecoration::{
    ..self.text_decoration,
    overline_color_opt: Some(color),
  }
  { ..self, text_decoration: td, }
}

///|
/// Return optional Metrics override.
pub fn Attrs::metrics_opt(self : Attrs) -> Metrics? {
  match self.metrics_opt {
    None => None
    Some(cm) => Some(cm.to_metrics())
  }
}

///|
pub fn Attrs::family_value(self : Attrs) -> Family {
  self.family
}

///|
pub fn Attrs::weight_value(self : Attrs) -> Weight {
  self.weight
}

///|
pub fn Attrs::stretch_value(self : Attrs) -> @moon_swash.Stretch {
  self.stretch
}

///|
pub fn Attrs::style_value(self : Attrs) -> @moon_swash.Style {
  self.style
}

///|
pub fn Attrs::color_opt_value(self : Attrs) -> Color? {
  self.color_opt
}

///|
pub fn Attrs::cache_key_flags_value(self : Attrs) -> CacheKeyFlags {
  self.cache_key_flags
}

///|
pub fn Attrs::letter_spacing_opt(self : Attrs) -> Float? {
  match self.letter_spacing_opt {
    None => None
    Some(ls) => Some(ls.value())
  }
}

///|
pub fn Attrs::font_features_value(self : Attrs) -> FontFeatures {
  self.font_features
}

///|
pub fn Attrs::text_decoration_value(self : Attrs) -> TextDecoration {
  self.text_decoration
}

///|
pub fn Attrs::compatible(self : Attrs, other : Attrs) -> Bool {
  self.family == other.family &&
  self.stretch == other.stretch &&
  self.style == other.style &&
  self.weight == other.weight
}

///|
pub impl Eq for Attrs with fn equal(self, other) {
  self.color_opt == other.color_opt &&
  self.metadata == other.metadata &&
  self.family == other.family &&
  self.weight == other.weight &&
  self.stretch == other.stretch &&
  self.style == other.style &&
  self.cache_key_flags == other.cache_key_flags &&
  self.metrics_opt == other.metrics_opt &&
  self.letter_spacing_opt == other.letter_spacing_opt &&
  self.font_features == other.font_features &&
  self.text_decoration == other.text_decoration &&
  self.optical_size == other.optical_size
}

///|
/// 常规、斜体与倾斜角度分别编码，匹配字体和查找塑形结果时都不必格式化字符串。
fn font_style_key(style : @moon_swash.Style) -> Int32 {
  match style {
    Normal => -1
    Italic => -2
    Oblique(angle) => angle.value.to_int()
  }
}

///|
pub impl Hash for Attrs with fn hash_combine(self, hasher) {
  match self.color_opt {
    None => hasher.combine_int(0)
    Some(color) => {
      hasher.combine_int(1)
      color.hash_combine(hasher)
    }
  }
  hasher.combine_int(self.metadata)
  self.family.hash_combine(hasher)
  self.weight.hash_combine(hasher)
  hasher.combine_int(self.stretch.raw().to_int())
  hasher.combine_int(font_style_key(self.style))
  hasher.combine_uint(self.cache_key_flags)
  hasher.combine_uint(self.optical_size.reinterpret_as_uint())
  match self.metrics_opt {
    None => hasher.combine_int(0)
    Some(cm) => {
      hasher.combine_int(1)
      cm.hash_combine(hasher)
    }
  }
  match self.letter_spacing_opt {
    None => hasher.combine_int(0)
    Some(letter_spacing) => {
      hasher.combine_int(1)
      letter_spacing.hash_combine(hasher)
    }
  }
  self.font_features.hash_combine(hasher)
  self.text_decoration.hash_combine(hasher)
}

///|
pub struct AttrsSpan {
  start : Int32
  end : Int32
  attrs : Attrs
}

///|
pub impl Eq for AttrsSpan with fn equal(self, other) {
  self.start == other.start &&
  self.end == other.end &&
  self.attrs == other.attrs
}

///|
pub impl Hash for AttrsSpan with fn hash_combine(self, hasher) {
  hasher.combine_int(self.start)
  hasher.combine_int(self.end)
  self.attrs.hash_combine(hasher)
}

///|
pub struct AttrsList {
  defaults : Attrs
  spans : Array[AttrsSpan]
}

///|
pub fn AttrsList::new(defaults : Attrs) -> AttrsList {
  { defaults, spans: [], }
}

///|
pub fn AttrsList::defaults(self : AttrsList) -> Attrs {
  self.defaults
}

///|
pub fn AttrsList::spans_iter(self : AttrsList) -> Array[AttrsSpan] {
  self.spans
}

///|
pub impl Eq for AttrsList with fn equal(self, other) {
  if self.defaults != other.defaults ||
    self.spans.length() != other.spans.length() {
    return false
  }
  for i in 0..<self.spans.length() {
    if self.spans[i] != other.spans[i] {
      return false
    }
  }
  true
}

///|
pub impl Hash for AttrsList with fn hash_combine(self, hasher) {
  self.defaults.hash_combine(hasher)
  hasher.combine_int(self.spans.length())
  for s in self.spans {
    s.hash_combine(hasher)
  }
}

///|
fn merge_adjacent_spans(spans : Array[AttrsSpan]) -> Array[AttrsSpan] {
  if spans.length() <= 1 {
    return spans
  }
  let merged : Array[AttrsSpan] = []
  for span in spans {
    if merged.length() == 0 {
      merged.push(span)
      continue
    }
    let last = merged[merged.length() - 1]
    if last.end == span.start && last.attrs == span.attrs {
      merged.set(merged.length() - 1, {
        start: last.start,
        end: span.end,
        attrs: last.attrs,
      })
    } else {
      merged.push(span)
    }
  }
  merged
}

///|
pub fn AttrsList::add_span(
  self : AttrsList,
  start : Int32,
  end : Int32,
  attrs : Attrs,
) -> AttrsList {
  if end <= start {
    return self
  }

  // Align with RangeMap insert semantics:
  // new span overwrites overlapping ranges and preserves non-overlapping pieces.
  let spans0 : Array[AttrsSpan] = []
  let mut inserted = false
  for span in self.spans {
    // Fully before new range.
    if span.end <= start {
      spans0.push(span)
      continue
    }
    // Fully after new range.
    if span.start >= end {
      if !inserted {
        spans0.push({ start, end, attrs, })
        inserted = true
      }
      spans0.push(span)
      continue
    }
    // Overlap: keep left remainder.
    if span.start < start {
      spans0.push({ start: span.start, end: start, attrs: span.attrs, })
    }
    // Overlap with right remainder means this old span crosses `end`.
    if span.end > end {
      if !inserted {
        spans0.push({ start, end, attrs, })
        inserted = true
      }
      spans0.push({ start: end, end: span.end, attrs: span.attrs, })
    }
  }
  if !inserted {
    spans0.push({ start, end, attrs, })
  }
  let spans = merge_adjacent_spans(spans0)
  { ..self, spans, }
}

///|
pub fn AttrsList::get_span(self : AttrsList, pos : Int32) -> Attrs {
  let mut found : Attrs? = None
  for span in self.spans {
    if pos >= span.start && pos < span.end {
      found = Some(span.attrs)
    }
  }
  if found is Some(attrs) {
    attrs
  } else {
    self.defaults
  }
}

///|
fn clamp_nonneg(v : Int32) -> Int32 {
  if v < 0 {
    0
  } else {
    v
  }
}

///|
/// Splits spans at `index` and returns (left, right).
pub fn AttrsList::split_off(
  self : AttrsList,
  index : Int32,
) -> (AttrsList, AttrsList) {
  let index = clamp_nonneg(index)
  let left : Array[AttrsSpan] = []
  let right : Array[AttrsSpan] = []
  for span in self.spans {
    if span.end <= index {
      left.push(span)
    } else if span.start >= index {
      right.push({
        start: span.start - index,
        end: span.end - index,
        attrs: span.attrs,
      })
    } else {
      // Span crosses the split point.
      left.push({ start: span.start, end: index, attrs: span.attrs, })
      right.push({ start: 0, end: span.end - index, attrs: span.attrs, })
    }
  }
  (
    { defaults: self.defaults, spans: left, },
    { defaults: self.defaults, spans: right, },
  )
}

///|
pub fn AttrsList::eq(self : AttrsList, other : AttrsList) -> Bool {
  if !self.defaults.equal(other.defaults) {
    return false
  }
  if self.spans.length() != other.spans.length() {
    return false
  }
  let n = self.spans.length()
  for i in 0..<n {
    let a = self.spans[i]
    let b = other.spans[i]
    if a.start != b.start || a.end != b.end || !a.attrs.equal(b.attrs) {
      return false
    }
  }
  true
}

///|
pub extend Attrs with Eq::{not_equal, equal}

///|
pub extend Attrs with Hash::{hash, hash_combine}

///|
pub extend AttrsList with Eq::{not_equal, equal}

///|
pub extend AttrsList with Hash::{hash, hash_combine}

///|
pub extend AttrsSpan with Eq::{not_equal, equal}

///|
pub extend AttrsSpan with Hash::{hash, hash_combine}

///|
pub extend CacheMetrics with Eq::{not_equal, equal}

///|
pub extend CacheMetrics with Hash::{hash, hash_combine}

///|
pub extend CacheMetrics with Show::{to_string, output}

///|
pub extend Color with Eq::{not_equal, equal}

///|
pub extend Color with Hash::{hash, hash_combine}

///|
pub extend DecorationMetrics with Eq::{not_equal, equal}

///|
pub extend DecorationMetrics with Hash::{hash, hash_combine}

///|
pub extend Family with Eq::{not_equal, equal}

///|
pub extend Family with Hash::{hash, hash_combine}

///|
pub extend Family with Show::{to_string, output}

///|
pub extend Feature with Eq::{not_equal, equal}

///|
pub extend Feature with Hash::{hash, hash_combine}

///|
pub extend FeatureTag with Eq::{not_equal, equal}

///|
pub extend FeatureTag with Hash::{hash, hash_combine}

///|
pub extend FontFeatures with Eq::{not_equal, equal}

///|
pub extend FontFeatures with Hash::{hash, hash_combine}

///|
pub extend GlyphDecorationData with Eq::{not_equal, equal}

///|
pub extend GlyphDecorationData with Hash::{hash, hash_combine}

///|
pub extend LetterSpacing with Eq::{not_equal, equal}

///|
pub extend LetterSpacing with Hash::{hash, hash_combine}

///|
pub extend TextDecoration with Eq::{not_equal, equal}

///|
pub extend TextDecoration with Hash::{hash, hash_combine}

///|
pub extend UnderlineStyle with Eq::{not_equal, equal}

///|
pub extend UnderlineStyle with Hash::{hash, hash_combine}

///|
pub extend Weight with Eq::{not_equal, equal}

///|
pub extend Weight with Hash::{hash, hash_combine}

///|
pub extend Weight with Show::{to_string, output}
