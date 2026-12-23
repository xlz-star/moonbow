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
fn f32_from_bits(bits : UInt32) -> Float {
  Float::reinterpret_from_uint(bits)
}

///|
fn clamp_double(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn build_scaler(
  context : @scale.ScaleContext,
  font : @orig_swash.FontRef,
  cache_key : CacheKey,
) -> @scale.Scaler {
  let size = f32_from_bits(cache_key.font_size_bits).to_double()
  let mut builder = context.builder(font).size(size)

  // Apply variable font weight axis if present (upstream uses "wght").
  let settings : Array[@orig_swash.Setting[Double]] = []
  let variations = font.variations()
  let wght_tag = @orig_swash.tag_from_str_lossy("wght")
  if variations.find_by_tag(wght_tag) is Some(variation) {
    let weight = clamp_double(
      cache_key.font_weight.to_double(),
      variation.min_value(),
      variation.max_value(),
    )
    if weight != variation.default_value() {
      settings.push(Setting(wght_tag, weight))
    }
  }
  // Moonbow 补丁：设置了光学字号时按它设置 `opsz`，与塑形一致
  let optical_size = f32_from_bits(cache_key.optical_size_bits).to_double()
  let opsz_tag = @orig_swash.tag_from_str_lossy("opsz")
  if optical_size > 0.0 && variations.find_by_tag(opsz_tag) is Some(variation) {
    let size = clamp_double(
      optical_size,
      variation.min_value(),
      variation.max_value(),
    )
    if size != variation.default_value() {
      settings.push(Setting(opsz_tag, size))
    }
  }
  // Moonbow 补丁：斜体在 `ital` 轴上的字体（Android 的 Roboto），与塑形一致
  let ital_tag = @orig_swash.tag_from_str_lossy("ital")
  if cache_key.has_italic_axis() &&
    variations.find_by_tag(ital_tag) is Some(variation) {
    settings.push(
      Setting(
        ital_tag,
        clamp_double(1.0, variation.min_value(), variation.max_value()),
      ),
    )
  }
  // moon_skrifa 0.2.0 的自动微调从 glyf 重新取点，丢失 gvar 的轮廓变化。
  // 只对非默认的 TrueType 变体跳过微调，CFF2 仍用 PostScript 解释器。
  let varies_glyf = !settings.is_empty() && font.table_offset(0x67766172U) != 0U
  if !settings.is_empty() {
    builder = builder.variations(settings[:])
  }
  builder.hint(!cache_key.has_disable_hinting() && !varies_glyf).build()
}

///|
fn swash_image(
  font_system : FontSystem,
  context : @scale.ScaleContext,
  cache_key : CacheKey,
) -> @scale.Image? {
  let font = match font_system.get_scale_font(cache_key.font_id) {
    None => return None
    Some(f) => f
  }
  // Build scaler (with variable font weight axis when available).
  let scaler = build_scaler(context, font, cache_key)
  render_glyph(scaler, cache_key)
}

///|
fn glyph_offset(cache_key : CacheKey) -> @moon_zeno.Vector {
  if cache_key.has_pixel_font() {
    // Quantize to pixel grid (x + 1 matches upstream).
    @scale.Vector::Vector(
      cache_key.x_bin.as_float().to_double().round() + 1.0,
      cache_key.y_bin.as_float().to_double().round(),
    )
  } else {
    Vector(
      cache_key.x_bin.as_float().to_double(),
      cache_key.y_bin.as_float().to_double(),
    )
  }
}

///|
fn render_glyph(scaler : @scale.Scaler, cache_key : CacheKey) -> @scale.Image? {
  @scale.Render::Render([ColorOutline(0), ColorBitmap(BestFit), Outline])
  .format(Alpha)
  .offset(glyph_offset(cache_key))
  .transform(
    if cache_key.has_fake_italic() {
      Some(
        @moon_zeno.Transform::skew(
          @moon_zeno.Angle::from_degrees(14.0),
          @moon_zeno.Angle::from_degrees(0.0),
        ),
      )
    } else {
      None
    },
  )
  .render(scaler, cache_key.glyph_id.to_uint16())
}

///|
/// 同一行的字形共享字号、字重、光学字号、斜体轴和微调选项。只保留最后一个缩放器，
/// 因为在同一个 ScaleContext 中构建新缩放器时，上游会就地重用提示实例。
priv struct ActiveScaler {
  font : @orig_swash.FontRef
  key : CacheKey
  scaler : @scale.Scaler
}

///|
struct GlyphRasterizer {
  context : @scale.ScaleContext
  mut active : ActiveScaler?
  scratch : Ref[@moon_zeno.Scratch]
  /// 相同轮廓可以在不同子像素位置绘制。直接映射，槽位冲突时替换。
  outlines : FixedArray[(Int32, @scale.Outline)?]
}

///|
pub fn GlyphRasterizer::new() -> GlyphRasterizer {
  {
    context: ScaleContext(),
    active: None,
    scratch: Ref(Scratch()),
    outlines: FixedArray::make(64, None),
  }
}

///|
fn GlyphRasterizer::scaler(
  self : GlyphRasterizer,
  font : @orig_swash.FontRef,
  key : CacheKey,
) -> @scale.Scaler {
  if self.active is Some(active) &&
    physical_equal(active.font, font) &&
    active.key.font_size_bits == key.font_size_bits &&
    active.key.font_weight == key.font_weight &&
    active.key.optical_size_bits == key.optical_size_bits &&
    active.key.has_italic_axis() == key.has_italic_axis() &&
    active.key.has_disable_hinting() == key.has_disable_hinting() {
    return active.scaler
  }
  let scaler = build_scaler(self.context, font, key)
  self.active = Some({ font, key, scaler, })
  self.outlines.fill(None)
  scaler
}

///|
/// 图集本身保留光栅化结果，这里只缓存缩放后的轮廓。彩色字体与模拟斜体
/// 仍按上游的来源优先级和变换绘制，普通轮廓在栅格化时才加子像素偏移。
pub fn GlyphRasterizer::rasterize(
  self : GlyphRasterizer,
  fonts : FontSystem,
  key : CacheKey,
) -> (@moon_zeno.Placement, Bytes, @scale.Content, @scale.Source)? {
  guard fonts.get_scale_font(key.font_id) is Some(font) else { return None }
  let scaler = self.scaler(font, key)
  if scaler.has_color_outlines() ||
    scaler.has_color_bitmaps() ||
    key.has_fake_italic() {
    guard render_glyph(scaler, key) is Some(image) else { return None }
    return Some(
      (image.placement(), image.data(), image.content(), image.source()),
    )
  }
  let id = key.glyph_id.to_uint16().to_int()
  let slot = id % self.outlines.length()
  let outline = match self.outlines[slot] {
    Some((old, outline)) if old == id => outline
    _ => {
      guard scaler.scale_outline(id.to_uint16()) is Some(outline) else {
        return None
      }
      self.outlines[slot] = Some((id, outline))
      outline
    }
  }
  let offset = glyph_offset(key)
  let (pixels, placement) = @moon_zeno.Mask::with_scratch(
      outline.path(),
      self.scratch,
    )
    .origin(BottomLeft)
    .offset(offset)
    .render_offset(offset)
    .render()
  Some((placement, Bytes::from_array(pixels[:]), Mask, Outline))
}

///|
fn swash_outline_path(
  font_system : FontSystem,
  context : @scale.ScaleContext,
  cache_key : CacheKey,
) -> (Array[@moon_zeno.Vector], Array[@moon_zeno.Verb])? {
  let font = match font_system.get_scale_font(cache_key.font_id) {
    None => return None
    Some(f) => f
  }
  let scaler = build_scaler(context, font, cache_key)
  let outline_opt = match scaler.scale_outline(cache_key.glyph_id.to_uint16()) {
    None => scaler.scale_color_outline(cache_key.glyph_id.to_uint16())
    Some(o) => Some(o)
  }
  let outline = match outline_opt {
    None => return None
    Some(o) => o
  }
  if cache_key.has_fake_italic() {
    outline.transform(
      @moon_zeno.Transform::skew(
        @moon_zeno.Angle::from_degrees(14.0),
        @moon_zeno.Angle::from_degrees(0.0),
      ),
    )
  }
  Some(outline.path())
}

///|
pub struct SwashCache {
  context : @scale.ScaleContext
  image_cache : @hashmap.HashMap[CacheKey, @scale.Image?]
  outline_path_cache : @hashmap.HashMap[
    CacheKey,
    (Array[@moon_zeno.Vector], Array[@moon_zeno.Verb])?,
  ]
}

///|
pub fn SwashCache::new() -> SwashCache {
  {
    context: ScaleContext(),
    image_cache: Default::default(),
    outline_path_cache: Default::default(),
  }
}

///|
pub fn SwashCache::get_image_uncached(
  self : SwashCache,
  font_system : FontSystem,
  cache_key : CacheKey,
) -> @scale.Image? {
  swash_image(font_system, self.context, cache_key)
}

///|
pub fn SwashCache::get_image(
  self : SwashCache,
  font_system : FontSystem,
  cache_key : CacheKey,
) -> @scale.Image? {
  match self.image_cache.get(cache_key) {
    Some(v) => v
    None => {
      let img = swash_image(font_system, self.context, cache_key)
      self.image_cache.set(cache_key, img)
      img
    }
  }
}

///|
/// Create outline commands (path data) from a cache key, without caching results.
///
/// This matches upstream `SwashCache::get_outline_commands_uncached`.
pub fn SwashCache::get_outline_commands_uncached(
  self : SwashCache,
  font_system : FontSystem,
  cache_key : CacheKey,
) -> (Array[@moon_zeno.Vector], Array[@moon_zeno.Verb])? {
  swash_outline_path(font_system, self.context, cache_key)
}

///|
/// Create outline commands (path data) from a cache key, caching results.
///
/// This matches upstream `SwashCache::get_outline_commands`.
pub fn SwashCache::get_outline_commands(
  self : SwashCache,
  font_system : FontSystem,
  cache_key : CacheKey,
) -> (Array[@moon_zeno.Vector], Array[@moon_zeno.Verb])? {
  match self.outline_path_cache.get(cache_key) {
    Some(v) => v
    None => {
      let path = swash_outline_path(font_system, self.context, cache_key)
      self.outline_path_cache.set(cache_key, path)
      path
    }
  }
}

///|
/// Enumerate pixels in a cached glyph image.
pub fn SwashCache::with_pixels(
  self : SwashCache,
  font_system : FontSystem,
  cache_key : CacheKey,
  base : Color,
  f : (Int32, Int32, Color) -> Unit,
) -> Unit {
  fn scale_byte_alpha(v : Byte, alpha : UInt32) -> Byte {
    (v.to_int().reinterpret_as_uint() * alpha / 255U)
    .reinterpret_as_int()
    .to_byte()
  }

  fn emit_rgba_pixels(
    x0 : Int32,
    y0 : Int32,
    width : Int32,
    height : Int32,
    data : Bytes,
    alpha_scale : UInt32?,
    f : (Int32, Int32, Color) -> Unit,
  ) -> Unit {
    let mut i = 0
    for off_y in 0..<height {
      for off_x in 0..<width {
        let mut r = if data.get(i) is Some(v) { v } else { 0x00 }
        let mut g = if data.get(i + 1) is Some(v) { v } else { 0x00 }
        let mut b = if data.get(i + 2) is Some(v) { v } else { 0x00 }
        let mut a = if data.get(i + 3) is Some(v) { v } else { 0x00 }
        if alpha_scale is Some(s) {
          r = scale_byte_alpha(r, s)
          g = scale_byte_alpha(g, s)
          b = scale_byte_alpha(b, s)
          a = scale_byte_alpha(a, s)
        }
        f(x0 + off_x, y0 + off_y, Color::rgba(r, g, b, a))
        i = i + 4
      }
    }
  }

  match self.get_image(font_system, cache_key) {
    None => ()
    Some(image) => {
      let placement = image.placement()
      let x0 = placement.left
      let y0 = -placement.top
      let width = placement.width.reinterpret_as_int()
      let height = placement.height.reinterpret_as_int()
      let data = image.data()
      match image.content() {
        Mask => {
          let rgba = image
          if rgba.to_rgba8([base.r(), base.g(), base.b(), base.a()]) {
            emit_rgba_pixels(x0, y0, width, height, rgba.data(), None, f)
          }
        }
        Color => {
          let alpha_scale : UInt32? = {
            let a = base.a().to_int().reinterpret_as_uint()
            if a == 255U {
              None
            } else {
              Some(a)
            }
          }
          emit_rgba_pixels(x0, y0, width, height, data, alpha_scale, f)
        }
        SubpixelMask => {
          let rgba = image
          if rgba.to_rgba8([base.r(), base.g(), base.b(), base.a()]) {
            emit_rgba_pixels(x0, y0, width, height, rgba.data(), None, f)
          }
        }
      }
    }
  }
}
