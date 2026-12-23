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
/// Glyph rasterization cache key (ported from `cosmic-text/src/glyph_cache.rs`).
///
/// This file is backend-agnostic; it can be unit-tested on wasm-gc.

///|
/// Flags that change rendering.
pub type CacheKeyFlags = UInt32

///|
pub const CACHE_KEY_FLAG_FAKE_ITALIC : CacheKeyFlags = 1U

///|
pub const CACHE_KEY_FLAG_DISABLE_HINTING : CacheKeyFlags = 2U

///|
pub const CACHE_KEY_FLAG_PIXEL_FONT : CacheKeyFlags = 4U

///|
/// Moonbow 补丁：斜体由字体自己的 `ital` 轴画出，光栅化时把这个轴设为斜体。
pub const CACHE_KEY_FLAG_ITALIC_AXIS : CacheKeyFlags = 8U

///|
fn has_flag(flags : CacheKeyFlags, flag : CacheKeyFlags) -> Bool {
  (flags & flag) != 0U
}

///|
/// Binning of subpixel position for cache optimization.
pub enum SubpixelBin {
  Zero
  One
  Two
  Three
}

///|
fn SubpixelBin::to_int(self : SubpixelBin) -> Int32 {
  match self {
    Zero => 0
    One => 1
    Two => 2
    Three => 3
  }
}

///|
pub impl Eq for SubpixelBin with fn equal(self, other) {
  self.to_int() == other.to_int()
}

///|
pub impl Hash for SubpixelBin with fn hash_combine(self, hasher) {
  hasher.combine_int(self.to_int())
}

///|
pub impl Show for SubpixelBin with fn output(self, logger) {
  logger.write_string(
    match self {
      Zero => "Zero"
      One => "One"
      Two => "Two"
      Three => "Three"
    },
  )
}

///|
pub impl @debug.Debug for SubpixelBin with fn to_repr(self) {
  @debug.Repr::literal(
    match self {
      Zero => "Zero"
      One => "One"
      Two => "Two"
      Three => "Three"
    },
  )
}

///|
pub fn SubpixelBin::as_float(self : SubpixelBin) -> Float {
  match self {
    Zero => 0.0F
    One => 0.25F
    Two => 0.5F
    Three => 0.75F
  }
}

///|
/// Returns (integral pixel position, bin for fractional part).
///
/// Matches upstream `cosmic-text` binning behavior, including negative positions.
pub fn SubpixelBin::new(pos : Float) -> (Int32, SubpixelBin) {
  let trunc = pos.to_int()
  let fract = pos - Float::from_double(trunc.to_double())

  // Note: treat -0.0 as negative to match upstream behavior.
  let is_neg = if pos == 0.0F { 1.0F / pos < 0.0F } else { pos < 0.0F }
  if is_neg {
    if fract > -0.125F {
      (trunc, Zero)
    } else if fract > -0.375F {
      (trunc - 1, Three)
    } else if fract > -0.625F {
      (trunc - 1, Two)
    } else if fract > -0.875F {
      (trunc - 1, One)
    } else {
      (trunc - 1, Zero)
    }
  } else if fract < 0.125F {
    (trunc, Zero)
  } else if fract < 0.375F {
    (trunc, One)
  } else if fract < 0.625F {
    (trunc, Two)
  } else if fract < 0.875F {
    (trunc, Three)
  } else {
    (trunc + 1, Zero)
  }
}

///|
/// Key for building a glyph cache.
///
/// NOTE: we keep this as a plain struct (instead of bitfields) to match the
/// conceptual model of `cosmic-text`.
#valtype
pub struct CacheKey {
  /// Font ID (implementation-defined; see FontSystem)
  font_id : Int32
  /// Glyph ID (normalized to UInt16 domain for swash behavior)
  glyph_id : Int32
  /// `f32` bits of font size
  font_size_bits : UInt32
  /// Binning of fractional X offset
  x_bin : SubpixelBin
  /// Binning of fractional Y offset
  y_bin : SubpixelBin
  /// Font weight (implementation-defined; see Weight)
  font_weight : Int32
  /// CacheKeyFlags bitset
  flags : CacheKeyFlags
  /// Moonbow 补丁：光学字号（pt）的 `f32` 位模式，0 表示不设置 `opsz`
  optical_size_bits : UInt32
}

///|
pub impl Eq for CacheKey with fn equal(self, other) {
  self.font_id == other.font_id &&
  self.glyph_id == other.glyph_id &&
  self.font_size_bits == other.font_size_bits &&
  self.x_bin == other.x_bin &&
  self.y_bin == other.y_bin &&
  self.font_weight == other.font_weight &&
  self.flags == other.flags &&
  self.optical_size_bits == other.optical_size_bits
}

///|
pub impl Hash for CacheKey with fn hash_combine(self, hasher) {
  hasher.combine_int(self.font_id)
  hasher.combine_int(self.glyph_id)
  hasher.combine_uint(self.font_size_bits)
  hasher.combine_int(self.x_bin.to_int())
  hasher.combine_int(self.y_bin.to_int())
  hasher.combine_int(self.font_weight)
  hasher.combine_uint(self.flags)
  hasher.combine_uint(self.optical_size_bits)
}

///|
pub impl Show for CacheKey with fn output(self, logger) {
  logger.write_string("CacheKey{")
  logger.write_string("font_id=")
  logger.write_string(self.font_id.to_string())
  logger.write_string(", glyph_id=")
  logger.write_string(self.glyph_id.to_string())
  logger.write_string(", font_size_bits=")
  logger.write_string(self.font_size_bits.to_string())
  logger.write_string(", x_bin=")
  logger.write_string(self.x_bin.to_string())
  logger.write_string(", y_bin=")
  logger.write_string(self.y_bin.to_string())
  logger.write_string(", font_weight=")
  logger.write_string(self.font_weight.to_string())
  logger.write_string(", flags=")
  logger.write_string(self.flags.to_string())
  logger.write_string("}")
}

///|
/// `physical` 已将基线对齐到整数像素，直接传入零分箱即可。
fn glyph_cache_key(
  font_id : Int32,
  glyph_id : Int32,
  font_size : Float,
  x_bin : SubpixelBin,
  y_bin : SubpixelBin,
  font_weight : Int32,
  flags : CacheKeyFlags,
  optical_size : Float,
) -> CacheKey {
  {
    font_id,
    glyph_id: glyph_id.to_uint16().to_int(),
    font_size_bits: font_size.reinterpret_as_uint(),
    x_bin,
    y_bin,
    font_weight,
    flags,
    optical_size_bits: optical_size.reinterpret_as_uint(),
  }
}

///|
pub fn CacheKey::new(
  font_id : Int32,
  glyph_id : Int32,
  font_size : Float,
  pos : (Float, Float),
  font_weight : Int32,
  flags : CacheKeyFlags,
  optical_size~ : Float = 0.0,
) -> (CacheKey, Int32, Int32) {
  let (x, x_bin) = SubpixelBin::new(pos.0)
  let (y, y_bin) = SubpixelBin::new(pos.1)
  (
    glyph_cache_key(
      font_id, glyph_id, font_size, x_bin, y_bin, font_weight, flags, optical_size,
    ),
    x,
    y,
  )
}

///|
pub fn CacheKey::has_fake_italic(self : CacheKey) -> Bool {
  has_flag(self.flags, CACHE_KEY_FLAG_FAKE_ITALIC)
}

///|
pub fn CacheKey::has_disable_hinting(self : CacheKey) -> Bool {
  has_flag(self.flags, CACHE_KEY_FLAG_DISABLE_HINTING)
}

///|
pub fn CacheKey::has_pixel_font(self : CacheKey) -> Bool {
  has_flag(self.flags, CACHE_KEY_FLAG_PIXEL_FONT)
}

///|
pub fn CacheKey::has_italic_axis(self : CacheKey) -> Bool {
  has_flag(self.flags, CACHE_KEY_FLAG_ITALIC_AXIS)
}

///|
pub fn CacheKey::x_bin(self : CacheKey) -> SubpixelBin {
  self.x_bin
}

///|
pub fn CacheKey::y_bin(self : CacheKey) -> SubpixelBin {
  self.y_bin
}

///|
pub extend CacheKey with Eq::{not_equal, equal}

///|
pub extend CacheKey with Hash::{hash, hash_combine}

///|
pub extend CacheKey with Show::{to_string, output}

///|
pub extend SubpixelBin with Debug::{to_repr}

///|
pub extend SubpixelBin with Eq::{not_equal, equal}

///|
pub extend SubpixelBin with Hash::{hash, hash_combine}

///|
pub extend SubpixelBin with Show::{to_string, output}
