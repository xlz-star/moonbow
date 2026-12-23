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
/// Cache for shaped runs (ported from `cosmic-text/src/shape_run_cache.rs`).

///|
/// Key for caching shape runs.
pub struct ShapeRunKey {
  text : String
  default_attrs : Attrs
  attrs_spans : Array[(Int32, Int32, Attrs)]
  /// Moonbow 补丁：片段的双向级别和整行的方向。缓存的字形带着级别，次序也按两者排好：英文
  /// 单词在希伯来文段落里是倒着存的，不区分的话单独显示时就成了倒序。
  level : Int32
  line_rtl : Bool
}

///|
pub fn ShapeRunKey::new(
  text : String,
  attrs_list : AttrsList,
  level~ : Int32 = 0,
  line_rtl~ : Bool = false,
) -> ShapeRunKey {
  let default_attrs = attrs_list.defaults()
  let spans : Array[(Int32, Int32, Attrs)] = []
  for s in attrs_list.spans_iter() {
    if s.attrs != default_attrs {
      spans.push((s.start, s.end, s.attrs))
    }
  }
  { text, default_attrs, attrs_spans: spans, level, line_rtl, }
}

///|
pub impl Eq for ShapeRunKey with fn equal(self, other) {
  if self.level != other.level ||
    self.line_rtl != other.line_rtl ||
    self.text != other.text ||
    self.default_attrs != other.default_attrs ||
    self.attrs_spans.length() != other.attrs_spans.length() {
    return false
  }
  for i in 0..<self.attrs_spans.length() {
    if self.attrs_spans[i].0 != other.attrs_spans[i].0 ||
      self.attrs_spans[i].1 != other.attrs_spans[i].1 ||
      self.attrs_spans[i].2 != other.attrs_spans[i].2 {
      return false
    }
  }
  true
}

///|
pub impl Hash for ShapeRunKey with fn hash_combine(self, hasher) {
  hasher.combine_string(self.text)
  self.default_attrs.hash_combine(hasher)
  hasher.combine_int(self.level)
  hasher.combine_bool(self.line_rtl)
  hasher.combine_int(self.attrs_spans.length())
  for s in self.attrs_spans {
    hasher.combine_int(s.0)
    hasher.combine_int(s.1)
    s.2.hash_combine(hasher)
  }
}

///|
/// A helper structure for caching shape runs.
pub struct ShapeRunCache {
  mut age : UInt64
  cache : @hashmap.HashMap[ShapeRunKey, (UInt64, Array[ShapeGlyph])]
}

///|
pub fn ShapeRunCache::new() -> ShapeRunCache {
  { age: 0UL, cache: Default::default(), }
}

///|
/// Get a cache item, updating age if found.
pub fn ShapeRunCache::get(
  self : ShapeRunCache,
  key : ShapeRunKey,
) -> Array[ShapeGlyph]? {
  match self.cache.get(key) {
    None => None
    Some((_, glyphs)) => {
      self.cache.set(key, (self.age, glyphs))
      Some(glyphs)
    }
  }
}

///|
/// Peek a cache item without updating its age.
pub fn ShapeRunCache::peek(
  self : ShapeRunCache,
  key : ShapeRunKey,
) -> Array[ShapeGlyph]? {
  match self.cache.get(key) {
    None => None
    Some((_, glyphs)) => Some(glyphs)
  }
}

///|
/// Insert a cache item with current age.
pub fn ShapeRunCache::insert(
  self : ShapeRunCache,
  key : ShapeRunKey,
  glyphs : Array[ShapeGlyph],
) -> Unit {
  self.cache.set(key, (self.age, glyphs))
}

///|
/// Clear all cached runs.
pub fn ShapeRunCache::clear(self : ShapeRunCache) -> Unit {
  self.cache.clear()
}

///|
/// Remove anything in the cache with an age older than `keep_ages`.
///
/// Moonbow 补丁：不再把整张表拷成数组再逐项删除；先在原表上找出过期的键，
/// 没有过期项（常见情形）时不分配。
pub fn ShapeRunCache::trim(self : ShapeRunCache, keep_ages : UInt64) -> Unit {
  let mut stale : Array[ShapeRunKey]? = None
  for k, v in self.cache {
    if v.0 + keep_ages < self.age {
      match stale {
        Some(keys) => keys.push(k)
        None => stale = Some([k])
      }
    }
  }
  if stale is Some(keys) {
    for k in keys {
      self.cache.remove(k)
    }
  }
  self.age = self.age + 1UL
}

///|
pub impl Show for ShapeRunCache with fn output(_self, logger) {
  logger.write_string("ShapeRunCache { .. }")
}

///|
pub extend ShapeRunCache with Show::{to_string, output}

///|
pub extend ShapeRunKey with Eq::{not_equal, equal}

///|
pub extend ShapeRunKey with Hash::{hash, hash_combine}
