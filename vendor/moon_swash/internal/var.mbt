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
/// Font and metric variation tables (metrics subset).
///
/// Ported from `swash/src/internal/var.rs` (swash is dual-licensed Apache-2.0 OR MIT).

///|
pub const FVAR : RawTag = 0x66766172 // "fvar"

///|
pub const AVAR : RawTag = 0x61766172 // "avar"

///|
pub const HVAR : RawTag = 0x48564152 // "HVAR"

///|
pub const VVAR : RawTag = 0x56564152 // "VVAR"

///|
pub const MVAR : RawTag = 0x4D564152 // "MVAR"

///|
/// Font variations table.
pub struct Fvar {
  data : BytesView
  axis_offset : UInt32
  axis_count : UInt32
  axis_size : UInt32
  inst_count : UInt32
  inst_size : UInt32
}

///|

///|
pub fn Fvar::Fvar(data : BytesView) -> Fvar {
  let b = BeBytes::from_view(data)
  {
    data,
    axis_offset: b.read_u16(4).unwrap_or(0),
    axis_count: b.read_u16(8).unwrap_or(0),
    axis_size: b.read_u16(10).unwrap_or(0),
    inst_count: b.read_u16(12).unwrap_or(0),
    inst_size: b.read_u16(14).unwrap_or(0),
  }
}

///|
pub fn[T : RawFont] Fvar::from_font(font : T) -> Fvar? {
  table_data(font, FVAR).map(data => Fvar(data))
}

///|
pub fn Fvar::axis_count(self : Fvar) -> UInt32 {
  self.axis_count
}

///|
pub fn Fvar::instance_count(self : Fvar) -> UInt32 {
  self.inst_count
}

///|
fn fvar_fixed_at(b : BeBytes, offset : Int32) -> Fixed? {
  b.read_i32(offset).map(Fixed::from_raw)
}

///|
/// Axis of variation in a variable font.
pub struct VarAxis {
  index : UInt32
  tag : RawTag
  name_id : UInt32
  flags : UInt32
  min : Fixed
  default : Fixed
  max : Fixed
}

///|
pub fn VarAxis::default() -> VarAxis {
  {
    index: 0,
    tag: 0,
    name_id: 0,
    flags: 0,
    min: Fixed::zero(),
    default: Fixed::zero(),
    max: Fixed::zero(),
  }
}

///|
pub fn VarAxis::is_hidden(self : VarAxis) -> Bool {
  (self.flags & 1) != 0
}

///|
/// Returns a normalized axis coordinate for the specified value in 2.14 fixed point format.
pub fn VarAxis::normalized_coord(
  self : VarAxis,
  value0 : Fixed,
  avar : (Bytes, UInt32)?,
) -> Int32 {
  let mut value = value0
  if fixed_raw(value) < fixed_raw(self.min) {
    value = self.min
  } else if fixed_raw(value) > fixed_raw(self.max) {
    value = self.max
  }
  value = if fixed_raw(value) < fixed_raw(self.default) {
    -((self.default - value) / (self.default - self.min))
  } else if fixed_raw(value) > fixed_raw(self.default) {
    (value - self.default) / (self.max - self.default)
  } else {
    Fixed::zero()
  }
  value = value.min(Fixed::one()).max(-Fixed::one())
  value = match avar {
    None => value
    Some((data, avar_off)) =>
      match adjust_axis(data, avar_off, self.index, value) {
        None => value
        Some(v) => v
      }
  }
  value.to_f2dot14()
}

///|
/// Named instance in a variable font.
pub struct VarInstance {
  index : UInt32
  name_id : UInt32
  postscript_name_id : UInt32?
  values : Array[Fixed]
}

///|
pub fn Fvar::get_axis(self : Fvar, index : UInt32) -> VarAxis? {
  if index >= self.axis_count {
    return None
  }
  let b = BeBytes::from_view(self.data)
  let base = self.axis_offset.reinterpret_as_int()
  let axis_size = self.axis_size.reinterpret_as_int()
  let offset = base + index.reinterpret_as_int() * axis_size
  let tag = match b.read_u32(offset) {
    None => return None
    Some(v) => v
  }
  let min = match fvar_fixed_at(b, offset + 4) {
    None => return None
    Some(v) => v
  }
  let default = match fvar_fixed_at(b, offset + 8) {
    None => return None
    Some(v) => v
  }
  let max = match fvar_fixed_at(b, offset + 12) {
    None => return None
    Some(v) => v
  }
  let flags = match b.read_u16(offset + 16) {
    None => return None
    Some(v) => v
  }
  let name_id = match b.read_u16(offset + 18) {
    None => return None
    Some(v) => v
  }
  Some({ index, tag, name_id, flags, min, default, max, })
}

///|
pub fn Fvar::get_axis_by_tag(self : Fvar, tag : RawTag) -> VarAxis? {
  let b = BeBytes::from_view(self.data)
  let base = self.axis_offset.reinterpret_as_int()
  let axis_size = self.axis_size.reinterpret_as_int()
  let count = self.axis_count.reinterpret_as_int()
  for i in 0..<count {
    let tag_off = base + i * axis_size
    if b.read_u32(tag_off) is Some(t) && t == tag {
      return self.get_axis(i.reinterpret_as_uint())
    }
  }
  None
}

///|
pub fn Fvar::get_instance(self : Fvar, index : UInt32) -> VarInstance? {
  if index >= self.inst_count {
    return None
  }
  let b = BeBytes::from_view(self.data)
  let base = self.axis_offset.reinterpret_as_int() +
    self.axis_count.reinterpret_as_int() * self.axis_size.reinterpret_as_int()
  let offset = base +
    index.reinterpret_as_int() * self.inst_size.reinterpret_as_int()
  let name_id = match b.read_u16(offset) {
    None => return None
    Some(v) => v
  }
  let axis_count = self.axis_count.reinterpret_as_int()
  let values : Array[Fixed] = []
  for i in 0..<axis_count {
    let v = match fvar_fixed_at(b, offset + 4 + i * 4) {
      None => return None
      Some(v) => v
    }
    values.push(v)
  }
  let ps_name_offset = 4 + axis_count * 4
  let postscript_name_id = if ps_name_offset ==
    self.inst_size.reinterpret_as_int() - 2 {
    // NOTE: this matches the upstream `upstream swash` implementation.
    b.read_u16(ps_name_offset)
  } else {
    None
  }
  Some({ index, name_id, postscript_name_id, values, })
}

///|
/// Applies adjustments to a coordinate according to the optional axis variation table.
pub fn adjust_axis(
  data : Bytes,
  avar : UInt32,
  axis : UInt32,
  coord0 : Fixed,
) -> Fixed? {
  if avar == 0 {
    return None
  }
  let base = avar.reinterpret_as_int()
  if base < 0 || base >= data.length() {
    return None
  }
  let table = data[base:]
  let b = BeBytes::from_view(table)
  let major = b.read_u16(0).unwrap_or(0).reinterpret_as_int()
  let minor = b.read_u16(2).unwrap_or(0).reinterpret_as_int()
  if major != 1 || minor != 0 {
    return None
  }
  let axis_count = b.read_u16(4).unwrap_or(0)
  if axis >= axis_count {
    return None
  }
  let map_off = match b.read_u16(8 + axis.reinterpret_as_int() * 2) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  if map_off < 0 || map_off + 2 > table.length() {
    return None
  }
  let count = match b.read_u16(map_off) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  if count <= 0 {
    return None
  }
  let from_coords : Array[Fixed] = []
  let to_coords : Array[Fixed] = []
  let mut off = map_off + 2
  for _ in 0..<count {
    let from = b.read_i16(off).unwrap_or(0)
    let to = b.read_i16(off + 2).unwrap_or(0)
    off = off + 4
    from_coords.push(Fixed::from_f2dot14(from))
    to_coords.push(Fixed::from_f2dot14(to))
  }
  if from_coords.length() != to_coords.length() || from_coords.is_empty() {
    return None
  }
  let coord = coord0
  let n = from_coords.length()
  let from0 = from_coords.at(0)
  let to0 = to_coords.at(0)
  if fixed_raw(coord) <= fixed_raw(from0) {
    return Some(to0)
  }
  let from_last = from_coords.at(n - 1)
  let to_last = to_coords.at(n - 1)
  if fixed_raw(coord) >= fixed_raw(from_last) {
    return Some(to_last)
  }
  for i in 0..<(n - 1) {
    let from_a = from_coords.at(i)
    let from_b = from_coords.at(i + 1)
    if fixed_raw(coord) >= fixed_raw(from_a) &&
      fixed_raw(coord) <= fixed_raw(from_b) {
      let to_a = to_coords.at(i)
      let to_b = to_coords.at(i + 1)
      let denom = from_b - from_a
      if fixed_raw(denom) == 0 {
        return Some(to_a)
      }
      return Some(to_a + (coord - from_a) * (to_b - to_a) / denom)
    }
  }
  Some(coord)
}

///|
/// Metrics variation table wrapper.
pub struct Mvar {
  data : Bytes
  coords : ArrayView[Int32]
  base : Int32
  rec_size : Int32
  rec_count : Int32
  store : UInt32
}

///|
pub fn Mvar::from_data(
  data : Bytes,
  mvar : UInt32,
  coords : ArrayView[Int32],
) -> Mvar? {
  let base = mvar.reinterpret_as_int()
  let b = match BeBytes::with_offset(data, base) {
    None => return None
    Some(v) => v
  }
  let rec_size = match b.read_u16(6) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  let rec_count = match b.read_u16(8) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  let store_rel = match b.read_u16(10) {
    None => return None
    Some(v) => v
  }
  if rec_count == 0 || store_rel == 0 {
    return None
  }
  Some({ data, coords, base, rec_size, rec_count, store: store_rel + mvar, })
}

///|
pub fn Mvar::delta(self : Mvar, metric : RawTag) -> Double {
  match self.read_delta(metric) {
    None => 0.0
    Some(d) => d.to_f32()
  }
}

///|
fn Mvar::read_delta(self : Mvar, metric : RawTag) -> Fixed? {
  let base = self.base
  let b = BeBytes::BeBytes(self.data)
  let rec_size = self.rec_size
  let mut l = 0
  let mut h = self.rec_count
  while l < h {
    let i = (l + h) / 2
    let offset = base + 12 + i * rec_size
    let t = match b.read_u32(offset) {
      None => return None
      Some(v) => v
    }
    if metric < t {
      h = i
    } else if metric > t {
      l = i + 1
    } else {
      let inner = match b.read_u16(offset + 4) {
        None => return None
        Some(v) => v
      }
      let outer = match b.read_u16(offset + 6) {
        None => return None
        Some(v) => v
      }
      return item_delta(self.data, self.store, outer, inner, self.coords)
    }
  }
  None
}

///|
/// Returns the advance delta for the specified glyph.
pub fn advance_delta(
  data : Bytes,
  xvar : UInt32,
  glyph_id : UInt32,
  coords : ArrayView[Int32],
) -> Double {
  match metric_delta(data, xvar, 8, glyph_id, coords) {
    None => 0.0
    Some(d) => d.to_f32()
  }
}

///|
/// Returns the side bearing delta for the specified glyph.
pub fn sb_delta(
  data : Bytes,
  xvar : UInt32,
  glyph_id : UInt32,
  coords : ArrayView[Int32],
) -> Double {
  match metric_delta(data, xvar, 12, glyph_id, coords) {
    None => 0.0
    Some(d) => d.to_f32()
  }
}

///|
fn read_i8(data : Bytes, offset : Int32) -> Int32? {
  match BeBytes::BeBytes(data).read_u8(offset) {
    None => None
    Some(b) => {
      let u = b.to_int()
      if u >= 128 {
        Some(u - 256)
      } else {
        Some(u)
      }
    }
  }
}

///|
fn fixed_raw(f : Fixed) -> Int32 {
  f.raw()
}

///|
/// Returns a delta from an item variation store.
pub fn item_delta(
  data : Bytes,
  offset : UInt32,
  outer : UInt32,
  inner : UInt32,
  coords : ArrayView[Int32],
) -> Fixed? {
  if offset == 0 {
    return None
  }
  let b = BeBytes::BeBytes(data)
  let store = offset.reinterpret_as_int()
  let count = match b.read_u16(store + 6) {
    None => return None
    Some(v) => v
  }
  if outer >= count {
    return None
  }
  let region_base = match b.read_u32(store + 2) {
    None => return None
    Some(v) => store + v.reinterpret_as_int()
  }
  let axis_count = match b.read_u16(region_base) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  let region_record_size = axis_count * 6
  let region_count = match b.read_u16(region_base + 2) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  let data_base = match b.read_u32(store + 8 + outer.reinterpret_as_int() * 4) {
    None => return None
    Some(v) => store + v.reinterpret_as_int()
  }
  let region_index_base = data_base + 6
  let region_index_count = match b.read_u16(data_base + 4) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  let short_count = match b.read_u16(data_base + 2) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  let elem_len = region_index_count - short_count + short_count * 2
  let mut delta_base = data_base +
    6 +
    region_index_count * 2 +
    inner.reinterpret_as_int() * elem_len
  let zero = Fixed::zero()
  let one = Fixed::one()
  let mut idx = 0
  let mut delta = zero
  for i in 0..<region_index_count {
    let region_index = match b.read_u16(region_index_base + i * 2) {
      None => return None
      Some(v) => v.reinterpret_as_int()
    }
    if region_index < 0 || region_index >= region_count {
      return None
    }
    let region_offset = region_base + 4 + region_index * region_record_size
    let mut scalar = one
    for axis in 0..<axis_count {
      let region_axis_base = region_offset + axis * 6
      let start = match b.read_i16(region_axis_base) {
        None => return None
        Some(v) => Fixed::from_f2dot14(v)
      }
      let peak = match b.read_i16(region_axis_base + 2) {
        None => return None
        Some(v) => Fixed::from_f2dot14(v)
      }
      let end = match b.read_i16(region_axis_base + 4) {
        None => return None
        Some(v) => Fixed::from_f2dot14(v)
      }
      let coord = if axis < coords.length() {
        Fixed::from_f2dot14(coords[axis])
      } else {
        zero
      }
      if fixed_raw(start) > fixed_raw(peak) ||
        fixed_raw(peak) > fixed_raw(end) ||
        fixed_raw(peak) == 0 ||
        (fixed_raw(start) < 0 && fixed_raw(end) > 0) {
        continue
      } else if fixed_raw(coord) < fixed_raw(start) ||
        fixed_raw(coord) > fixed_raw(end) {
        scalar = zero
        break
      } else if fixed_raw(coord) == fixed_raw(peak) {
        continue
      } else if fixed_raw(coord) < fixed_raw(peak) {
        scalar = scalar * (coord - start) / (peak - start)
      } else {
        scalar = scalar * (end - coord) / (end - peak)
      }
    }
    let val : Int32 = if idx >= short_count {
      delta_base = delta_base + 1
      match read_i8(data, delta_base - 1) {
        None => return None
        Some(v) => v
      }
    } else {
      delta_base = delta_base + 2
      match b.read_i16(delta_base - 2) {
        None => return None
        Some(v) => v
      }
    }
    idx = idx + 1
    delta = delta + scalar * Fixed::from_i32(val)
  }
  Some(delta)
}

///|
fn metric_delta(
  data : Bytes,
  base : UInt32,
  which : Int32,
  glyph_id : UInt32,
  coords : ArrayView[Int32],
) -> Fixed? {
  if base == 0 {
    return None
  }
  let b = BeBytes::BeBytes(data)
  let base_i = base.reinterpret_as_int()
  let mut store = match b.read_u32(base_i + 4) {
    None => return None
    Some(v) => v
  }
  if store == 0 {
    return None
  }
  store = store + base
  let mut offset = match b.read_u32(base_i + which) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  if offset == 0 {
    if which == 8 {
      return item_delta(data, store, 0, glyph_id, coords)
    } else {
      return None
    }
  }
  offset = offset + base_i
  let format = match b.read_u16(offset) {
    None => return None
    Some(v) => v
  }
  let count = match b.read_u16(offset + 2) {
    None => return None
    Some(v) => v
  }
  if count == 0 {
    return None
  }
  let bit_count = ((format & 0xF) + 1).reinterpret_as_int()
  let entry_size = (((format & 0x30) >> 4) + 1).reinterpret_as_int()
  let base = offset + 4
  let index = (if glyph_id >= count { count - 1 } else { glyph_id }).reinterpret_as_int()
  let entry : UInt32 = match entry_size {
    1 =>
      match b.read_u8(base + index) {
        None => return None
        Some(v) => v.to_int().reinterpret_as_uint()
      }
    2 =>
      match b.read_u16(base + index * 2) {
        None => return None
        Some(v) => v
      }
    3 =>
      match b.read_u24(base + index * 3) {
        None => return None
        Some(v) => v
      }
    4 =>
      match b.read_u32(base + index * 4) {
        None => return None
        Some(v) => v
      }
    _ => return None
  }
  let outer = entry >> bit_count
  let inner = entry & (((1).reinterpret_as_uint() << bit_count) - 1)
  item_delta(data, store, outer, inner, coords)
}

///|
/// Tags for metrics from the `MVAR` table.
pub const HASC : RawTag = 0x68617363 // "hasc"

///|
pub const HDSC : RawTag = 0x68647363 // "hdsc"

///|
pub const HLGP : RawTag = 0x686C6770 // "hlgp"

///|
pub const VASC : RawTag = 0x76617363 // "vasc"

///|
pub const VDSC : RawTag = 0x76647363 // "vdsc"

///|
pub const VLGP : RawTag = 0x766C6770 // "vlgp"

///|
pub const XHGT : RawTag = 0x78686774 // "xhgt"

///|
pub const CPHT : RawTag = 0x63706874 // "cpht"

///|
pub const UNDO : RawTag = 0x756E646F // "undo"

///|
pub const UNDS : RawTag = 0x756E6473 // "unds"

///|
pub const STRO : RawTag = 0x7374726F // "stro"

// ---------------------------------------------------------------------------
// Moonbow 补丁：item variation store 的区域标量缓存。
//
// 上游的 `item_delta` 每次调用都按字体数据重新读区域表、重新算每个区域的标量
// （每个字形的前进量、每条 GPOS 数值记录都要来一遍），并且每一步都分配
// `Option`/`Fixed`。标量只取决于（字体数据，store，归一化坐标），所以这里按
// 一组坐标把区域标量惰性算一次放进 `VarCache`；之后每次查询只读行里的增量再
// 乘上缓存的标量。运算（16.16 定点的 mul / div、回绕加法）和越界时返回 `None`
// 的行为与 `item_delta` 完全一致。
// ---------------------------------------------------------------------------

///|
/// “没有值”的哨兵：有效的增量是 16.16 的 Int32，哨兵在 Int32 范围之外。
pub const VAR_NONE : Int64 = 0x100000000L

///|
struct VarStore {
  offset : Int32
  /// 头部（区域列表等）读得出来
  valid : Bool
  outer_count : Int32
  region_base : Int32
  axis_count : Int32
  region_count : Int32
  /// 各区域的标量（16.16 原始值），`state` 为 1 时有效
  scalars : FixedArray[Int32]
  /// 0 还没算，1 已算出，2 区域数据越界（相当于上游返回 `None`）
  state : FixedArray[Byte]
  /// `(outer, inner)` -> 增量的直接映射记忆（`memo_keys` 为 -1 表示空槽）；
  /// 增量只取决于字体数据、坐标和 `(outer, inner)`
  memo_keys : FixedArray[Int32]
  memo_vals : FixedArray[Int32]
}

///|
const VAR_MEMO_SIZE : Int32 = 256

///|
/// 某一组归一化坐标下的区域标量缓存。只对同一份字体数据使用。
pub struct VarCache {
  coords : Array[Int32]
  stores : Array[VarStore]
  /// 前进量增量的直接映射记忆（按字形 id），只对第一次见到的前进量表（HVAR）
  /// 有效；`adv_keys` 为 -1 表示空槽
  mut adv_base : Int32
  adv_keys : FixedArray[Int32]
  adv_vals : FixedArray[Double]
}

///|
const VAR_ADV_MEMO_SIZE : Int32 = 512

///|
pub fn VarCache::new(coords : ArrayView[Int32]) -> VarCache {
  {
    coords: coords.to_owned(),
    stores: [],
    adv_base: 0,
    adv_keys: FixedArray::make(VAR_ADV_MEMO_SIZE, -1),
    adv_vals: FixedArray::make(VAR_ADV_MEMO_SIZE, 0.0),
  }
}

///|
/// 缓存是不是按这组坐标建的。
pub fn VarCache::matches(self : VarCache, coords : ArrayView[Int32]) -> Bool {
  let n = self.coords.length()
  if coords.length() != n {
    return false
  }
  for i in 0..<n {
    if self.coords[i] != coords[i] {
      return false
    }
  }
  true
}

///|
/// 读 u16；越界返回 -1（与 `BeBytes::read_u16` 的范围检查一致）。
fn raw_u16(data : Bytes, offset : Int32) -> Int32 {
  let end = data.length()
  if offset < 0 || offset >= end || end - offset < 2 {
    -1
  } else {
    (data[offset].to_int() << 8) | data[offset + 1].to_int()
  }
}

///|
/// 读 i16；越界返回 `VAR_NONE`。
fn raw_i16(data : Bytes, offset : Int32) -> Int64 {
  let v = raw_u16(data, offset)
  if v < 0 {
    VAR_NONE
  } else if v >= 0x8000 {
    (v - 0x10000).to_int64()
  } else {
    v.to_int64()
  }
}

///|
/// 读 u32（0..2^32-1）；越界返回 -1。
fn raw_u32(data : Bytes, offset : Int32) -> Int64 {
  let end = data.length()
  if offset < 0 || offset >= end || end - offset < 4 {
    -1L
  } else {
    (data[offset].to_int64() << 24) |
    (data[offset + 1].to_int64() << 16) |
    (data[offset + 2].to_int64() << 8) |
    data[offset + 3].to_int64()
  }
}

///|
fn VarCache::store(self : VarCache, data : Bytes, offset : Int32) -> VarStore {
  for s in self.stores {
    if s.offset == offset {
      return s
    }
  }
  let count = raw_u16(data, offset + 6)
  let region_off = raw_u32(data, offset + 2)
  let mut valid = count >= 0 && region_off >= 0
  let region_base = if region_off >= 0 {
    offset + region_off.to_int()
  } else {
    0
  }
  let axis_count = if valid { raw_u16(data, region_base) } else { -1 }
  let region_count = if valid { raw_u16(data, region_base + 2) } else { -1 }
  if axis_count < 0 || region_count < 0 {
    valid = false
  }
  let n = if valid { region_count } else { 0 }
  let s : VarStore = {
    offset,
    valid,
    outer_count: if valid {
      count
    } else {
      0
    },
    region_base,
    axis_count: if valid {
      axis_count
    } else {
      0
    },
    region_count: n,
    scalars: FixedArray::make(n, 0),
    state: FixedArray::make(n, (0 : Byte)),
    memo_keys: FixedArray::make(VAR_MEMO_SIZE, -1),
    memo_vals: FixedArray::make(VAR_MEMO_SIZE, 0),
  }
  self.stores.push(s)
  s
}

///|
/// 第 `region` 个区域在当前坐标下的标量（16.16）；区域数据越界返回 `VAR_NONE`。
fn VarCache::region_scalar(
  self : VarCache,
  data : Bytes,
  s : VarStore,
  region : Int32,
) -> Int64 {
  let state = s.state[region]
  if state == (1 : Byte) {
    return s.scalars[region].to_int64()
  }
  if state == (2 : Byte) {
    return VAR_NONE
  }
  let region_offset = s.region_base + 4 + region * (s.axis_count * 6)
  let coords = self.coords
  let mut scalar = 0x10000
  for axis in 0..<s.axis_count {
    let at = region_offset + axis * 6
    let start = raw_i16(data, at)
    let peak = raw_i16(data, at + 2)
    let end = raw_i16(data, at + 4)
    if start == VAR_NONE || peak == VAR_NONE || end == VAR_NONE {
      s.state[region] = (2 : Byte)
      return VAR_NONE
    }
    let start = start.to_int() * 4
    let peak = peak.to_int() * 4
    let end = end.to_int() * 4
    let coord = if axis < coords.length() { coords[axis] * 4 } else { 0 }
    if start > peak || peak > end || peak == 0 || (start < 0 && end > 0) {
      continue
    } else if coord < start || coord > end {
      scalar = 0
      break
    } else if coord == peak {
      continue
    } else if coord < peak {
      scalar = div(mul(scalar, coord - start), peak - start)
    } else {
      scalar = div(mul(scalar, end - coord), end - peak)
    }
  }
  s.scalars[region] = scalar
  s.state[region] = (1 : Byte)
  scalar.to_int64()
}

///|
/// 与 `item_delta` 等价（按缓存的坐标），返回 16.16 原始值；取不到时返回
/// `VAR_NONE`。
pub fn VarCache::item_delta(
  self : VarCache,
  data : Bytes,
  offset : Int32,
  outer : UInt32,
  inner : UInt32,
) -> Int64 {
  if offset == 0 {
    return VAR_NONE
  }
  let s = self.store(data, offset)
  if !s.valid || outer >= s.outer_count.reinterpret_as_uint() {
    return VAR_NONE
  }
  // outer 不超过 u16；inner 超出 15 位或 outer 超出 16 位时不记忆
  let memoable = inner < 0x8000U && outer < 0xFFFFU
  let key = (outer.reinterpret_as_int() << 15) | inner.reinterpret_as_int()
  let slot = (key * 31 + (key >> 8)) & (VAR_MEMO_SIZE - 1)
  if memoable && s.memo_keys[slot] == key {
    return s.memo_vals[slot].to_int64()
  }
  let result = self.item_delta_row(data, offset, s, outer, inner)
  if memoable && result != VAR_NONE {
    s.memo_keys[slot] = key
    s.memo_vals[slot] = result.to_int()
  }
  result
}

///|
fn VarCache::item_delta_row(
  self : VarCache,
  data : Bytes,
  offset : Int32,
  s : VarStore,
  outer : UInt32,
  inner : UInt32,
) -> Int64 {
  let row = raw_u32(data, offset + 8 + outer.reinterpret_as_int() * 4)
  if row < 0 {
    return VAR_NONE
  }
  let data_base = offset + row.to_int()
  let region_index_count = raw_u16(data, data_base + 4)
  let short_count = raw_u16(data, data_base + 2)
  if region_index_count < 0 || short_count < 0 {
    return VAR_NONE
  }
  let region_index_base = data_base + 6
  let elem_len = region_index_count - short_count + short_count * 2
  let mut delta_base = data_base +
    6 +
    region_index_count * 2 +
    inner.reinterpret_as_int() * elem_len
  let end = data.length()
  let mut delta = 0
  for i in 0..<region_index_count {
    let region = raw_u16(data, region_index_base + i * 2)
    if region < 0 || region >= s.region_count {
      return VAR_NONE
    }
    let scalar = self.region_scalar(data, s, region)
    if scalar == VAR_NONE {
      return VAR_NONE
    }
    let val = if i >= short_count {
      let at = delta_base
      delta_base += 1
      if at < 0 || at >= end {
        return VAR_NONE
      }
      let b = data[at].to_int()
      if b >= 128 {
        b - 256
      } else {
        b
      }
    } else {
      let v = raw_i16(data, delta_base)
      delta_base += 2
      if v == VAR_NONE {
        return VAR_NONE
      }
      v.to_int()
    }
    if scalar != 0L {
      delta = delta + mul(scalar.to_int(), val << 16)
    }
  }
  delta.to_int64()
}

///|
/// 与 `metric_delta` 等价（按缓存的坐标），`which` 为 8（前进量）或 12（侧
/// 空白）。返回 16.16 原始值；取不到时返回 `VAR_NONE`。
fn VarCache::metric_delta(
  self : VarCache,
  data : Bytes,
  base : UInt32,
  which : Int32,
  glyph_id : UInt32,
) -> Int64 {
  if base == 0 {
    return VAR_NONE
  }
  let base_i = base.reinterpret_as_int()
  let store_rel = raw_u32(data, base_i + 4)
  if store_rel <= 0 {
    return VAR_NONE
  }
  let store = store_rel.to_int() + base_i
  let map_rel = raw_u32(data, base_i + which)
  if map_rel < 0 {
    return VAR_NONE
  }
  if map_rel == 0 {
    return if which == 8 {
      self.item_delta(data, store, 0, glyph_id)
    } else {
      VAR_NONE
    }
  }
  let offset = map_rel.to_int() + base_i
  let format = raw_u16(data, offset)
  let count = raw_u16(data, offset + 2)
  if format < 0 || count <= 0 {
    return VAR_NONE
  }
  let bit_count = (format & 0xF) + 1
  let entry_size = ((format & 0x30) >> 4) + 1
  let entries = offset + 4
  let last = count - 1
  let index = if glyph_id >= count.reinterpret_as_uint() {
    last
  } else {
    glyph_id.reinterpret_as_int()
  }
  let entry : Int64 = match entry_size {
    1 => {
      let at = entries + index
      if at < 0 || at >= data.length() {
        return VAR_NONE
      }
      data[at].to_int64()
    }
    2 => {
      let v = raw_u16(data, entries + index * 2)
      if v < 0 {
        return VAR_NONE
      }
      v.to_int64()
    }
    3 => {
      let at = entries + index * 3
      let end = data.length()
      if at < 0 || at >= end || end - at < 3 {
        return VAR_NONE
      }
      (data[at].to_int64() << 16) |
      (data[at + 1].to_int64() << 8) |
      data[at + 2].to_int64()
    }
    4 => {
      let v = raw_u32(data, entries + index * 4)
      if v < 0 {
        return VAR_NONE
      }
      v
    }
    _ => return VAR_NONE
  }
  let outer = entry >> bit_count
  let inner = entry & ((1L << bit_count) - 1L)
  self.item_delta(
    data,
    store,
    outer.to_int().reinterpret_as_uint(),
    inner.to_int().reinterpret_as_uint(),
  )
}

///|
/// 与 `advance_delta` 等价（按缓存的坐标）。
pub fn VarCache::advance_delta(
  self : VarCache,
  data : Bytes,
  xvar : UInt32,
  glyph_id : UInt32,
) -> Double {
  let base = xvar.reinterpret_as_int()
  if self.adv_base == 0 {
    self.adv_base = base
  }
  let memoable = base == self.adv_base && glyph_id < 0x7FFFFFFFU
  let key = glyph_id.reinterpret_as_int()
  let slot = key & (VAR_ADV_MEMO_SIZE - 1)
  if memoable && self.adv_keys[slot] == key {
    return self.adv_vals[slot]
  }
  let d = self.metric_delta(data, xvar, 8, glyph_id)
  let result = if d == VAR_NONE {
    0.0
  } else {
    d.to_int().to_double() / 65536.0
  }
  if memoable {
    self.adv_keys[slot] = key
    self.adv_vals[slot] = result
  }
  result
}

///|
/// 与 `sb_delta` 等价（按缓存的坐标）。
pub fn VarCache::sb_delta(
  self : VarCache,
  data : Bytes,
  xvar : UInt32,
  glyph_id : UInt32,
) -> Double {
  let d = self.metric_delta(data, xvar, 12, glyph_id)
  if d == VAR_NONE {
    0.0
  } else {
    d.to_int().to_double() / 65536.0
  }
}
