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
/// Glyph Definition (GDEF) table wrapper.
///
/// Ported from `upstream swash/src/internal/at.rs` (`Gdef`).
pub struct Gdef {
  data : Bytes
  base : Int32
  classes : UInt16
  mark_classes : UInt16
  mark_sets : UInt16
  var_store : UInt32
  /// Moonbow 补丁：按当前坐标缓存的区域标量，见 `VarCache`
  var_cache : VarCache?
}

///|
pub fn Gdef::from_base(data : Bytes, base : Int32) -> Gdef? {
  let b = BeBytes::BeBytes(data)
  let major = b.read_u16(base).unwrap_or(0).to_uint16()
  let minor = b.read_u16(base + 2).unwrap_or(0).to_uint16()
  let classes = match b.read_u16(base + 4) {
    None => return None
    Some(v) => v.to_uint16()
  }
  let mark_classes = match b.read_u16(base + 10) {
    None => return None
    Some(v) => v.to_uint16()
  }
  let mark_sets = if major > 1 || minor >= 2 {
    b.read_u16(base + 12).unwrap_or(0).to_uint16()
  } else {
    (0).to_uint16()
  }
  let var_store = if major > 1 || minor >= 3 {
    b.read_u32(base + 14).unwrap_or(0U)
  } else {
    0U
  }
  Some({
    data,
    base,
    classes,
    mark_classes,
    mark_sets,
    var_store,
    var_cache: None,
  })
}

///|
pub fn Gdef::from_offset(data : Bytes, offset : UInt32) -> Gdef? {
  if offset == 0U {
    return None
  }
  let start = offset.reinterpret_as_int()
  guard start >= 0 && start <= data.length() else { None }
  Gdef::from_base(data, start)
}

///|
pub fn Gdef::empty() -> Gdef {
  {
    data: Bytes::from_array([]),
    base: 0,
    classes: 0,
    mark_classes: 0,
    mark_sets: 0,
    var_store: 0U,
    var_cache: None,
  }
}

///|
/// Moonbow 补丁：挂上按当前坐标建的 `VarCache`，`delta` 之后走缓存。缓存的坐
/// 标必须和之后传给 `delta` 的一致。
pub fn Gdef::with_var_cache(self : Gdef, cache : VarCache) -> Gdef {
  { ..self, var_cache: Some(cache), }
}

///|
pub fn Gdef::ok(self : Gdef) -> Bool {
  self.data.length() != 0
}

///|
/// Returns true if glyph classes are available.
pub fn Gdef::has_classes(self : Gdef) -> Bool {
  self.classes != 0
}

///|
/// Returns the class for the specified glyph id.
pub fn Gdef::class(self : Gdef, glyph_id : UInt16) -> UInt16 {
  if self.classes == 0 {
    return (0).to_uint16()
  }
  classdef(
    self.data,
    (self.base + self.classes.to_int()).reinterpret_as_uint(),
    glyph_id,
  )
}

///|
/// Returns true if mark glyph classes are available.
pub fn Gdef::has_mark_classes(self : Gdef) -> Bool {
  self.mark_classes != 0
}

///|
/// Returns the mark class for the specified glyph id.
pub fn Gdef::mark_class(self : Gdef, glyph_id : UInt16) -> UInt16 {
  if self.mark_classes == 0 {
    return (0).to_uint16()
  }
  classdef(
    self.data,
    (self.base + self.mark_classes.to_int()).reinterpret_as_uint(),
    glyph_id,
  )
}

///|
pub fn Gdef::mark_set_coverage(
  self : Gdef,
  set_offset : UInt32,
  glyph_id : UInt16,
) -> UInt16? {
  coverage(self.data, set_offset, glyph_id)
}

///|
pub fn Gdef::mark_set_offset(self : Gdef, set_index : UInt16) -> UInt32? {
  if self.mark_sets == 0 {
    return None
  }
  let set = set_index.to_int()
  let b = BeBytes::BeBytes(self.data)
  let sets_base = self.base + self.mark_sets.to_int()
  let len = match b.read_u16(sets_base + 2) {
    None => return None
    Some(v) => v.reinterpret_as_int()
  }
  if set < 0 || set >= len {
    return None
  }
  let offset = match b.read_u32(sets_base + 4 + set * 4) {
    None => return None
    Some(v) => v
  }
  if offset == 0U {
    return None
  }
  let set_offset = sets_base.reinterpret_as_uint() + offset
  if validate_coverage(self.data, set_offset) {
    Some(set_offset)
  } else {
    None
  }
}

///|
pub fn Gdef::has_var_store(self : Gdef) -> Bool {
  self.var_store != 0U
}

///|
pub fn Gdef::delta(
  self : Gdef,
  outer : UInt16,
  inner : UInt16,
  coords : ArrayView[Int32],
) -> Double {
  if self.var_store == 0U {
    return 0.0
  }
  let store = self.base.reinterpret_as_uint() + self.var_store
  if self.var_cache is Some(cache) {
    let d = cache.item_delta(
      self.data,
      store.reinterpret_as_int(),
      outer.to_int().reinterpret_as_uint(),
      inner.to_int().reinterpret_as_uint(),
    )
    return if d == VAR_NONE { 0.0 } else { d.to_int().to_double() / 65536.0 }
  }
  match
    item_delta(
      self.data,
      store,
      outer.to_int().reinterpret_as_uint(),
      inner.to_int().reinterpret_as_uint(),
      coords,
    ) {
    None => 0.0
    Some(d) => d.to_f32()
  }
}

///|
pub fn validate_coverage(b : Bytes, coverage_offset : UInt32) -> Bool {
  if coverage_offset == 0U {
    return false
  }
  let base = coverage_offset.reinterpret_as_int()
  let arr = base + 4
  let bb = BeBytes::BeBytes(b)
  match (bb.read_u16(base), bb.read_u16(base + 2)) {
    (Some(_), Some(len_u)) if len_u == 0 => false
    (Some(fmt_u), Some(len_u)) => {
      let fmt = fmt_u.reinterpret_as_int()
      let len = len_u.reinterpret_as_int()
      if fmt == 1 {
        bb.check_range(arr, len * 2)
      } else if fmt == 2 {
        bb.check_range(arr, len * 6)
      } else {
        false
      }
    }
    _ => false
  }
}

///|
/// Moonbow 补丁：`coverage` / `classdef` 在每个字形、每个子表上都会调用，上游
/// 版本每读一个值都建 `BytesView` 和 `Option`；这里直接读字节，结果相同。
fn range_ok(data : Bytes, offset : Int32, len : Int32) -> Bool {
  let end = data.length()
  offset >= 0 && len >= 0 && offset < end && end - offset >= len
}

///|
/// 覆盖表里字形 `gid` 的下标（0..=65535，与上游的 `UInt16` 回绕一致）；不在
/// 覆盖表里或表越界返回 -1。
pub fn coverage_index(
  b : Bytes,
  coverage_offset : UInt32,
  gid : Int32,
) -> Int32 {
  if coverage_offset == 0U {
    return -1
  }
  let base = coverage_offset.reinterpret_as_int()
  let fmt = raw_u16(b, base)
  let len = raw_u16(b, base + 2)
  if fmt < 0 || len < 0 {
    return -1
  }
  let arr = base + 4
  if fmt == 1 {
    if !range_ok(b, arr, len * 2) {
      return -1
    }
    let mut l = 0
    let mut h = len
    while l < h {
      let i = (l + h) / 2
      let g = raw_u16(b, arr + i * 2)
      if g < 0 {
        return -1
      }
      if gid < g {
        h = i
      } else if gid > g {
        l = i + 1
      } else {
        return i & 0xFFFF
      }
    }
    -1
  } else if fmt == 2 {
    if !range_ok(b, arr, len * 6) {
      return -1
    }
    let mut l = 0
    let mut h = len
    while l < h {
      let i = (l + h) / 2
      let rec = arr + i * 6
      let start = raw_u16(b, rec)
      if start < 0 {
        return -1
      }
      if gid < start {
        h = i
      } else {
        let last = raw_u16(b, rec + 2)
        if last < 0 {
          return -1
        }
        if gid > last {
          l = i + 1
        } else {
          let base_ix = raw_u16(b, rec + 4)
          if base_ix < 0 {
            return -1
          }
          return (base_ix + gid - start) & 0xFFFF
        }
      }
    }
    -1
  } else {
    -1
  }
}

///|
pub fn coverage(
  b : Bytes,
  coverage_offset : UInt32,
  glyph_id : UInt16,
) -> UInt16? {
  let i = coverage_index(b, coverage_offset, glyph_id.to_int())
  if i < 0 {
    None
  } else {
    Some(i.to_uint16())
  }
}

///|
pub fn classdef(
  b : Bytes,
  classdef_offset : UInt32,
  glyph_id : UInt16,
) -> UInt16 {
  if classdef_offset == 0U {
    return (0).to_uint16()
  }
  let base = classdef_offset.reinterpret_as_int()
  let fmt = raw_u16(b, base)
  let gid = glyph_id.to_int()
  if fmt == 1 {
    let start = raw_u16(b, base + 2)
    let len = raw_u16(b, base + 4)
    let start = if start < 0 { 0 } else { start }
    let len = if len < 0 { 0 } else { len }
    if len == 0 {
      return (0).to_uint16()
    }
    // 上游用 UInt16 做 `start + len - 1`，会回绕
    let end = (start + len - 1) & 0xFFFF
    let arr = base + 6
    if gid >= start && gid <= end {
      let v = raw_u16(b, arr + ((gid - start) & 0xFFFF) * 2)
      if v < 0 {
        (0).to_uint16()
      } else {
        v.to_uint16()
      }
    } else {
      (0).to_uint16()
    }
  } else if fmt == 2 {
    let len = raw_u16(b, base + 2)
    let len = if len < 0 { 0 } else { len }
    let arr = base + 4
    if !range_ok(b, arr, len * 6) {
      return (0).to_uint16()
    }
    let mut l = 0
    let mut h = len
    while l < h {
      let i = (l + h) / 2
      let rec = arr + i * 6
      let start = raw_u16(b, rec)
      let start = if start < 0 { 0 } else { start }
      if gid < start {
        h = i
      } else {
        let last = raw_u16(b, rec + 2)
        let last = if last < 0 { 0 } else { last }
        if gid > last {
          l = i + 1
        } else {
          let v = raw_u16(b, rec + 4)
          return if v < 0 { (0).to_uint16() } else { v.to_uint16() }
        }
      }
    }
    (0).to_uint16()
  } else {
    (0).to_uint16()
  }
}
