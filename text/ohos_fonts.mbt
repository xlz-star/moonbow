///|
/// Native Drawing 返回交替排列的 UTF-8 族名和文件路径。同一 TTC 的不同族可以指向
/// 同一个文件；目录和文件映射在整个进程内共享，排版缓存仍归各 TextSystem 所有。
extern "C" fn ohos_font_descriptors() -> FixedArray[Bytes] = "gpui_text_ohos_fonts"

///|
priv struct OhosFonts {
  families : @hashmap.HashMap[String, Array[OhosFile]]
  names : Array[String]
}

///|
priv struct OhosFile {
  path : String
  mut faces : Array[OhosFace]?
}

///|
priv struct OhosFace {
  path : String
  family : String
  attributes : @swash.Attributes
  font : @swash.FontRef
  charmap : @swash.Charmap
}

///|
let ohos_catalog : Ref[OhosFonts?] = Ref(None)

///|
fn ohos_fonts() -> OhosFonts {
  if ohos_catalog.val is Some(catalog) {
    return catalog
  }
  let catalog = OhosFonts::new(ohos_font_descriptors())
  ohos_catalog.val = Some(catalog)
  catalog
}

///|
fn OhosFonts::new(descriptors : FixedArray[Bytes]) -> OhosFonts {
  let files : @hashmap.HashMap[String, OhosFile] = @hashmap.HashMap([])
  let families : @hashmap.HashMap[String, Array[OhosFile]] = @hashmap.HashMap([])
  for i in 0..<(descriptors.length() / 2) {
    let family = @utf8.decode_lossy(descriptors[i * 2])
    let path = @utf8.decode_lossy(descriptors[i * 2 + 1])
    if path.is_empty() || family == "HarmonyOS Sans Notdef" {
      continue
    }
    let file = files.get_or_init(path, () => { path, faces: None, })
    let lower = path.to_lower()
    if lower.has_suffix(".ttc") || lower.has_suffix(".otc") {
      // 描述符可能只列出了合集中的一部分字体。用实际的 name 表来索引每个族。
      if file.faces is None {
        for face in file.faces() {
          let group = families.get_or_init(face.family, () => [])
          if !group.iter().any(other => physical_equal(other, file)) {
            group.push(file)
          }
        }
      }
    } else {
      let group = families.get_or_init(family, () => [])
      if !group.iter().any(other => physical_equal(other, file)) {
        group.push(file)
      }
    }
  }
  // 系统不保证描述符的枚举顺序。没有预设候选时也保持相同的回退顺序。
  let names = families.keys().to_array()
  names.sort()
  { families, names, }
}

///|
/// API 21 的字体描述符不带 TTC 索引和可变轴信息。读出各面的实际样式与 cmap，
/// 直到命中才把整个文件交给 moon_cosmic，未命中的文件不加入排版候选。
fn OhosFile::faces(self : OhosFile) -> Array[OhosFace] {
  if self.faces is Some(faces) {
    return faces
  }
  let faces = []
  self.faces = Some(faces)
  guard read_font_file(self.path) is Some(data) &&
    @swash.FontDataRef::from_data(data) is Some(collection) else {
    return faces
  }
  for font in collection.fonts() {
    let strings = font.localized_strings()
    let family = match strings.find_by_id(Family, Some("en-US")) {
      Some(name) => name.to_string()
      None =>
        strings.find_by_id(Family, None).map(s => s.to_string()).unwrap_or("")
    }
    faces.push({
      path: self.path,
      family,
      attributes: font.attributes(),
      font,
      charmap: @swash.Charmap::from_font(font),
    })
  }
  faces
}

///|
/// 先匹配正斜体，再找最接近的字重。可变字体的 wght 值由排版器按样式设置。
fn OhosFace::distance(self : OhosFace, query : FontQuery) -> Int32 {
  let italic = !(self.attributes.style() is Normal)
  let weight = if self.attributes.has_weight_variation() {
    0
  } else {
    (self.attributes.weight().value.to_int() - query.weight).abs()
  }
  if italic == query.italic {
    weight
  } else {
    weight + 1000
  }
}

///|
fn OhosFonts::match_family(
  self : OhosFonts,
  family : String,
  query : FontQuery,
) -> OhosFace? {
  guard self.families.get(family) is Some(files) else { return None }
  let code = if query.code != 0 {
    query.code
  } else {
    match query.family {
      "" | "sans-serif" | "monospace" => 0x41
      "emoji" => 0x1F600
      _ => 0
    }
  }
  let mut best = None
  let mut distance = 0x7FFFFFFF
  for file in files {
    let faces = file.faces()
    for face in faces {
      if faces.length() > 1 && face.family != family {
        continue
      }
      if query.family == "monospace" &&
        !face.family.contains("Mono") &&
        !face.font.metrics([]).is_monospace {
        continue
      }
      if code != 0 && face.charmap.map(code.reinterpret_as_uint()) == 0 {
        continue
      }
      let d = face.distance(query)
      if d == 0 {
        return Some(face)
      }
      if d < distance {
        best = Some(face)
        distance = d
      }
    }
  }
  best
}

///|
/// HarmonyOS Sans 的西文和简体中文分开提供。彩色表情与旗帜也可能分属不同文件。
/// 先按族名、语言和文字系统缩小范围，最后再从其他字体逐个检查实际码点。
/// 天城文先查专门的字体：系统的 Noto Sans 也有全部天城文字符，但默认语言下没有合字规则。
fn OhosFonts::lookup(self : OhosFonts, query : FontQuery) -> OhosFace? {
  let names = match query.family {
    "monospace" => ["Noto Sans Mono", "Droid Sans Mono"]
    "emoji" =>
      ["HMOS Color Emoji", "HMOS Color Emoji Flags", "Noto Color Emoji"]
    "" | "sans-serif" =>
      match query.lang {
        "zh-Hans" => ["HarmonyOS Sans SC", "Noto Sans CJK SC", "Noto Sans SC"]
        "zh-Hant" => ["HarmonyOS Sans TC", "Noto Sans CJK TC", "Noto Sans TC"]
        "zh-Hant-HK" =>
          ["HarmonyOS Sans TC", "Noto Sans CJK HK", "Noto Sans HK"]
        "ja" => ["Noto Sans CJK JP", "Noto Sans JP"]
        "ko" => ["Noto Sans CJK KR", "Noto Sans KR"]
        _ if is_devanagari(query.code) =>
          ["Noto Sans Devanagari", "HarmonyOS Sans", "Noto Sans", "Roboto"]
        _ => ["HarmonyOS Sans", "Noto Sans", "Roboto"]
      }
    name => [name]
  }
  for name in names {
    if self.match_family(name, query) is Some(face) {
      return Some(face)
    }
  }
  if query.code != 0 && query.family != "emoji" {
    guard query.code.to_char() is Some(ch) else { return None }
    let script = @swash.CharInfo::from_char(ch).properties().script()
    let candidates = @font_fallback.script_fallback_family_names(
      script,
      match query.lang {
        "ja" => "ja"
        "ko" => "ko"
        "zh-Hant" => "zh-TW"
        "zh-Hant-HK" => "zh-HK"
        _ => "zh-CN"
      },
      Unix,
    )
    for name in candidates {
      if self.match_family(name, query) is Some(face) {
        return Some(face)
      }
    }
    for name in ["Noto Sans Symbols", "Noto Sans Symbols 2"] {
      if self.match_family(name, query) is Some(face) {
        return Some(face)
      }
    }
  }
  if self.match_any(query, query.family == "emoji") is Some(face) {
    return Some(face)
  }
  guard query.code != 0 else { return None }
  // 补充平面中也有只有单色字形的符号；反过来，没有任何文字字体带的符号用 emoji 字体。
  self.match_any(query, query.family != "emoji")
}

///|
/// 在全部字体族（`emoji` 为真时只看名字带 Emoji 的，否则只看不带的）里找第一个匹配的。
fn OhosFonts::match_any(
  self : OhosFonts,
  query : FontQuery,
  emoji : Bool,
) -> OhosFace? {
  for name in self.names {
    if name.contains("Emoji") == emoji &&
      self.match_family(name, query) is Some(face) {
      return Some(face)
    }
  }
  None
}
