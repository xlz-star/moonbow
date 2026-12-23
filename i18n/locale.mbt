// 语言区域：BCP 47 标签的解析、规范化、可能的子标签推断和回退链。
//
// 一个 `Locale` 由语言、可选的文字（script）、可选的地区和变体组成，再加上
// `-u-` 扩展里的关键字（`nu` 数字系统、`hc` 小时制、`ca` 日历……）。标签规范化为
// `语言[-文字][-地区][-变体][-u-关键字]`：语言小写、文字首字母大写、地区大写。
// 解析接受 `-` 和 `_` 作为分隔符，所以 `zh_Hant_TW` 和 `zh-Hant-TW` 是同一个语言区域。
//
// 数据（复数、数字、日期……）和翻译都按 `Locale::fallback_chain` 逐级回退到更
// 通用的语言区域：`zh-Hant-HK` → `zh-Hant` → `zh`，`zh-TW` 先推断出文字 `Hant`。

///|
/// 语言标签不合法。
pub(all) suberror LocaleError {
  /// 空标签
  Empty
  /// 标签里的某个子标签不合法：（完整标签, 出问题的子标签）
  InvalidSubtag(String, String)
}

///|
pub impl Show for LocaleError with fn output(self, logger) {
  match self {
    Empty => logger.write_string("语言标签为空")
    InvalidSubtag(tag, subtag) =>
      logger.write_string(
        "语言标签 \"\{tag}\" 里的 \"\{subtag}\" 不合法",
      )
  }
}

///|
/// 语言区域。用 `Locale::parse` 或 `Locale::of` 创建，用 `to_tag` 取回规范标签。
#derive(Eq, Hash, Compare)
pub struct Locale {
  priv language : String
  priv script : String?
  priv region : String?
  priv variants : Array[String]
  /// `-u-` 扩展的关键字，按键排序
  priv keywords : Array[(String, String)]
  /// 规范标签，创建时算好，取标签和做哈希键都不用再分配
  priv tag : String
}

///|
fn Locale::build(
  language : String,
  script : String?,
  region : String?,
  variants : Array[String],
  keywords : Array[(String, String)],
) -> Locale {
  let sb = StringBuilder()
  sb.write_string(language)
  if script is Some(s) {
    sb.write_char('-')
    sb.write_string(s)
  }
  if region is Some(r) {
    sb.write_char('-')
    sb.write_string(r)
  }
  for v in variants {
    sb.write_char('-')
    sb.write_string(v)
  }
  if !keywords.is_empty() {
    sb.write_string("-u")
    for kw in keywords {
      sb.write_char('-')
      sb.write_string(kw.0)
      if !kw.1.is_empty() {
        sb.write_char('-')
        sb.write_string(kw.1)
      }
    }
  }
  { language, script, region, variants, keywords, tag: sb.to_string(), }
}

///|
/// 已废弃的语言代码 -> 现行代码（BCP 47 / CLDR 规范化）。
fn canonical_language(language : String) -> String {
  match language {
    "iw" => "he"
    "in" => "id"
    "ji" => "yi"
    "jw" => "jv"
    "mo" => "ro"
    _ => language
  }
}

///|
fn is_ascii_alpha(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

///|
fn is_ascii_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn all_chars(s : StringView, f : (Char) -> Bool) -> Bool {
  for c in s {
    if !f(c) {
      return false
    }
  }
  true
}

///|
fn is_alpha_string(s : StringView) -> Bool {
  !s.is_empty() && all_chars(s, is_ascii_alpha)
}

///|
fn is_alnum_string(s : StringView) -> Bool {
  !s.is_empty() && all_chars(s, c => is_ascii_alpha(c) || is_ascii_digit(c))
}

///|
fn title_case(s : StringView) -> String {
  let lower = s.to_owned().to_lower()
  match lower.get_char(0) {
    Some(first) =>
      first.to_string().to_upper() +
      lower[first.to_string().length():].to_owned()
    None => lower
  }
}

///|
/// 解析 BCP 47 标签（`-` 或 `_` 分隔，不区分大小写），返回规范化后的语言区域。
/// 只保留语言、文字、地区、变体和 `-u-` 扩展的关键字；其他扩展（`-t-`、`-x-`）
/// 被丢弃。标签不合法时抛 `LocaleError`。
pub fn Locale::parse(tag : String) -> Locale raise LocaleError {
  let text = tag.trim(chars=" \t\r\n").to_owned()
  if text.is_empty() {
    raise Empty
  }
  let subtags = text.replace_all(old="_", new="-").split("-").collect()
  let first = subtags[0]
  if !(first.length() >= 2 && first.length() <= 8 && is_alpha_string(first)) {
    raise InvalidSubtag(text, first.to_owned())
  }
  let language = canonical_language(first.to_owned().to_lower())
  let mut script : String? = None
  let mut region : String? = None
  let variants : Array[String] = []
  let keywords : Array[(String, String)] = []
  let mut i = 1
  // 文字、地区、变体必须按这个顺序出现
  let mut stage = 0
  while i < subtags.length() {
    let sub = subtags[i]
    if sub.is_empty() {
      raise InvalidSubtag(text, "")
    }
    if sub.length() == 1 {
      // 扩展：只保留 `u`；`x` 之后全是私有使用，丢弃
      let singleton = sub.to_owned().to_lower()
      i += 1
      if singleton == "x" {
        break
      }
      let start = i
      while i < subtags.length() && subtags[i].length() > 1 {
        i += 1
      }
      if i == start {
        raise InvalidSubtag(text, sub.to_owned())
      }
      if singleton == "u" {
        parse_unicode_keywords(text, subtags[start:i], keywords)
      }
      continue
    }
    if stage < 1 && sub.length() == 4 && is_alpha_string(sub) {
      script = Some(title_case(sub))
      stage = 1
    } else if stage < 2 &&
      (
        (sub.length() == 2 && is_alpha_string(sub)) ||
        (sub.length() == 3 && all_chars(sub, is_ascii_digit))
      ) {
      region = Some(sub.to_owned().to_upper())
      stage = 2
    } else if is_alnum_string(sub) &&
      (
        (sub.length() >= 5 && sub.length() <= 8) ||
        (sub.length() == 4 && is_ascii_digit(sub.get_char(0).unwrap()))
      ) {
      variants.push(sub.to_owned().to_lower())
      stage = 3
    } else {
      raise InvalidSubtag(text, sub.to_owned())
    }
    i += 1
  }
  variants.sort()
  keywords.sort_by(fn(a, b) { a.0.compare(b.0) })
  Locale::build(language, script, region, variants, keywords)
}

///|
/// `-u-` 扩展：`键[-值...]` 的序列；键是两个字母数字，值是 3 到 8 个。
fn parse_unicode_keywords(
  tag : String,
  subtags : ArrayView[StringView],
  keywords : Array[(String, String)],
) -> Unit raise LocaleError {
  let mut i = 0
  while i < subtags.length() {
    let key = subtags[i]
    // 属性（3 到 8 位）出现在第一个键之前，不保留
    if key.length() != 2 || !is_alnum_string(key) {
      if keywords.is_empty() && key.length() >= 3 && key.length() <= 8 {
        i += 1
        continue
      }
      raise InvalidSubtag(tag, key.to_owned())
    }
    i += 1
    let values : Array[String] = []
    while i < subtags.length() &&
          subtags[i].length() >= 3 &&
          subtags[i].length() <= 8 {
      values.push(subtags[i].to_owned().to_lower())
      i += 1
    }
    let name = key.to_owned().to_lower()
    // 值是 `true` 的关键字写成不带值
    let value = values.join("-")
    // 同一个键只取第一次出现
    if !keywords.any(kw => kw.0 == name) {
      keywords.push((name, if value == "true" { "" } else { value }))
    }
  }
}

///|
/// 同 `Locale::parse`，标签不合法时中止程序，用在字面量上（应用里写死的语言、测试）。
pub fn Locale::of(tag : String) -> Locale {
  Locale::parse(tag) catch {
    err => abort("Locale::of: \{err}")
  }
}

///|
/// 由语言、文字和地区组成语言区域，各部分按 BCP 47 规范化。
pub fn Locale::new(
  language : String,
  script? : String,
  region? : String,
) -> Locale raise LocaleError {
  let sb = StringBuilder()
  sb.write_string(language)
  if script is Some(s) {
    sb.write_char('-')
    sb.write_string(s)
  }
  if region is Some(r) {
    sb.write_char('-')
    sb.write_string(r)
  }
  Locale::parse(sb.to_string())
}

///|
/// 宽松解析：接受操作系统给出的语言标签。`zh_CN.UTF-8`、`en_US@euro`、Java 的
/// `zh_CN_#Hans` 都能解析；`C`、`POSIX`、空串和不合法的标签返回 `None`。
/// 宿主把系统语言交给框架时使用。
pub fn Locale::parse_system(raw : String) -> Locale? {
  let mut text = raw.trim(chars=" \t\r\n").to_owned()
  // 编码和修饰符：`.UTF-8`、`@euro`
  for sep in ['.', '@'] {
    if text.find(sep.to_string()) is Some(at) {
      text = text[:at].to_owned()
    }
  }
  if text.is_empty() || text == "C" || text == "POSIX" {
    return None
  }
  // Java 的 `Locale.toString()`：`zh_CN_#Hans`，文字在 `#` 之后
  let mut script : String? = None
  if text.find("_#") is Some(at) {
    script = Some(text[at + 2:].to_owned())
    text = text[:at].to_owned()
  }
  let parsed = Locale::parse(text) catch { _ => return None }
  match script {
    Some(s) => {
      let with_script = Locale::new(
        parsed.language,
        script=s,
        region?=parsed.region,
      ) catch {
        _ => return Some(parsed)
      }
      Some(with_script)
    }
    None => Some(parsed)
  }
}

///|
/// 一批系统语言标签（按用户偏好从高到低）转成语言区域：不合法的跳过，重复的只留
/// 第一个。
pub fn locales_from_system(tags : Array[String]) -> Array[Locale] {
  let out : Array[Locale] = []
  for tag in tags {
    if Locale::parse_system(tag) is Some(locale) && !out.contains(locale) {
      out.push(locale)
    }
  }
  out
}

///|
/// 语言子标签，小写：`zh-Hant-TW` 是 `zh`。
pub fn Locale::language(self : Locale) -> String {
  self.language
}

///|
/// 文字子标签，首字母大写：`zh-Hant-TW` 是 `Hant`；没写时是 `None`。
pub fn Locale::script(self : Locale) -> String? {
  self.script
}

///|
/// 地区子标签，大写：`zh-Hant-TW` 是 `TW`；没写时是 `None`。
pub fn Locale::region(self : Locale) -> String? {
  self.region
}

///|
/// 变体子标签（小写、排序）。
pub fn Locale::variants(self : Locale) -> Array[String] {
  self.variants.copy()
}

///|
/// 规范化的 BCP 47 标签，带 `-u-` 关键字。
pub fn Locale::to_tag(self : Locale) -> String {
  self.tag
}

///|
pub impl Show for Locale with fn output(self, logger) {
  logger.write_string(self.tag)
}

///|
pub impl Debug for Locale with fn to_repr(self) {
  @debug.Repr::string(self.tag)
}

///|
/// `-u-` 扩展里的关键字，例如 `ar-u-nu-latn` 的 `nu` 是 `latn`；没有时是 `None`。
pub fn Locale::keyword(self : Locale, key : String) -> String? {
  for kw in self.keywords {
    if kw.0 == key {
      return Some(kw.1)
    }
  }
  None
}

///|
/// 加上或替换一个 `-u-` 关键字（`nu`、`hc`、`ca` ……）。
pub fn Locale::with_keyword(
  self : Locale,
  key : String,
  value : String,
) -> Locale {
  let keywords = self.keywords.filter(kw => kw.0 != key.to_lower())
  keywords.push((key.to_lower(), value.to_lower()))
  keywords.sort_by(fn(a, b) { a.0.compare(b.0) })
  Locale::build(
    self.language,
    self.script,
    self.region,
    self.variants,
    keywords,
  )
}

///|
/// 去掉全部 `-u-` 关键字。
pub fn Locale::without_keywords(self : Locale) -> Locale {
  if self.keywords.is_empty() {
    self
  } else {
    Locale::build(self.language, self.script, self.region, self.variants, [])
  }
}

///|
/// 去掉地区：`zh-Hant-TW` 变成 `zh-Hant`。
pub fn Locale::without_region(self : Locale) -> Locale {
  Locale::build(self.language, self.script, None, [], [])
}

///|
/// 只留语言子标签：`zh-Hant-TW` 变成 `zh`。
pub fn Locale::language_only(self : Locale) -> Locale {
  Locale::build(self.language, None, None, [], [])
}

///|
/// 不带变体和关键字的 `语言[-文字][-地区]`，匹配时用它比较。
fn Locale::base(self : Locale) -> Locale {
  if self.variants.is_empty() && self.keywords.is_empty() {
    self
  } else {
    Locale::build(self.language, self.script, self.region, [], [])
  }
}

// ---- 可能的子标签（CLDR likelySubtags 的精简版） ----

///|
/// 语言 -> (最可能的文字, 最可能的地区)。只列常用语言，其余的语言原样返回。
let likely_languages : Map[String, (String, String)] = {
  "en": ("Latn", "US"),
  "zh": ("Hans", "CN"),
  "ja": ("Jpan", "JP"),
  "ko": ("Kore", "KR"),
  "fr": ("Latn", "FR"),
  "de": ("Latn", "DE"),
  "es": ("Latn", "ES"),
  "pt": ("Latn", "BR"),
  "ru": ("Cyrl", "RU"),
  "ar": ("Arab", "EG"),
  "he": ("Hebr", "IL"),
  "it": ("Latn", "IT"),
  "nl": ("Latn", "NL"),
  "sv": ("Latn", "SE"),
  "da": ("Latn", "DK"),
  "nb": ("Latn", "NO"),
  "no": ("Latn", "NO"),
  "fi": ("Latn", "FI"),
  "pl": ("Latn", "PL"),
  "cs": ("Latn", "CZ"),
  "sk": ("Latn", "SK"),
  "hu": ("Latn", "HU"),
  "ro": ("Latn", "RO"),
  "el": ("Grek", "GR"),
  "tr": ("Latn", "TR"),
  "uk": ("Cyrl", "UA"),
  "bg": ("Cyrl", "BG"),
  "hr": ("Latn", "HR"),
  "sr": ("Cyrl", "RS"),
  "bs": ("Latn", "BA"),
  "sl": ("Latn", "SI"),
  "vi": ("Latn", "VN"),
  "th": ("Thai", "TH"),
  "id": ("Latn", "ID"),
  "ms": ("Latn", "MY"),
  "hi": ("Deva", "IN"),
  "bn": ("Beng", "BD"),
  "fa": ("Arab", "IR"),
  "ur": ("Arab", "PK"),
  "ta": ("Taml", "IN"),
  "te": ("Telu", "IN"),
  "ca": ("Latn", "ES"),
  "fil": ("Latn", "PH"),
  "az": ("Latn", "AZ"),
  "uz": ("Latn", "UZ"),
  "pa": ("Guru", "IN"),
  "mn": ("Cyrl", "MN"),
  "kk": ("Cyrl", "KZ"),
  "yue": ("Hant", "HK"),
}

///|
/// 一种语言有几种常用文字时，文字不能只由语言决定；这些语言才会推断文字。
let multi_script_languages : Array[String] = [
  "zh", "sr", "uz", "az", "pa", "mn", "yue",
]

///|
/// (语言, 地区) -> 文字，地区把文字从语言的默认值改掉。
let region_scripts : Array[(String, String, String)] = [
  ("zh", "TW", "Hant"),
  ("zh", "HK", "Hant"),
  ("zh", "MO", "Hant"),
  ("sr", "ME", "Latn"),
  ("uz", "AF", "Arab"),
  ("az", "IR", "Arab"),
  ("pa", "PK", "Arab"),
  ("mn", "CN", "Mong"),
  ("yue", "CN", "Hans"),
]

///|
/// (语言, 文字) -> 地区，文字把地区从语言的默认值改掉。
let script_regions : Array[(String, String, String)] = [
  ("zh", "Hant", "TW"),
  ("sr", "Latn", "RS"),
  ("uz", "Arab", "AF"),
  ("uz", "Cyrl", "UZ"),
  ("az", "Cyrl", "AZ"),
  ("az", "Arab", "IR"),
  ("pa", "Arab", "PK"),
  ("mn", "Mong", "CN"),
  ("yue", "Hans", "CN"),
]

///|
/// 补全缺省的文字和地区（CLDR 的 `likelySubtags`）：`zh` 是 `zh-Hans-CN`，`zh-TW`
/// 是 `zh-Hant-TW`，`zh-Hant` 是 `zh-Hant-TW`。只覆盖常用语言，不认识的语言原样返回。
pub fn Locale::maximize(self : Locale) -> Locale {
  guard likely_languages.get(self.language)
    is Some((default_script, default_region)) else {
    return self
  }
  let script = match self.script {
    Some(s) => s
    None =>
      match self.region {
        Some(r) =>
          match
            region_scripts.search_by(e => e.0 == self.language && e.1 == r) {
            Some(index) => region_scripts[index].2
            None => default_script
          }
        None => default_script
      }
  }
  let region = match self.region {
    Some(r) => r
    None =>
      match
        script_regions.search_by(e => e.0 == self.language && e.1 == script) {
        Some(index) => script_regions[index].2
        None => default_region
      }
  }
  Locale::build(
    self.language,
    Some(script),
    Some(region),
    self.variants,
    self.keywords,
  )
}

///|
/// 语言区域的文字：写了就是写的；没写时，只有中文这类多文字语言才按语言和地区
/// 推断（`zh-TW` 是 `Hant`），其余语言是 `None`。
pub fn Locale::effective_script(self : Locale) -> String? {
  if self.script is Some(_) {
    return self.script
  }
  if multi_script_languages.contains(self.language) {
    return self.maximize().script
  }
  None
}

// ---- 书写方向 ----

///|
let rtl_scripts : Array[String] = [
  "Arab", "Hebr", "Thaa", "Syrc", "Nkoo", "Adlm", "Rohg",
]

///|
let rtl_languages : Array[String] = [
  "ar", "ckb", "dv", "fa", "he", "ks", "ps", "sd", "ug", "ur", "yi",
]

///|
/// 是不是从右往左书写：看文字，没写文字时看语言。
pub fn Locale::is_rtl(self : Locale) -> Bool {
  match self.script {
    Some(s) => rtl_scripts.contains(s)
    None => rtl_languages.contains(self.language)
  }
}

// ---- 回退链 ----

///|
let en_001_regions : String = "AG AI AU BB BM BS BW BZ CC CK CM CX CY DG DM ER FJ FK FM GB GD GG GH GI GM GY HK IE IL IM IN IO JE JM KE KI KN KY LC LR LS MG MO MS MT MU MV MW MY NA NF NG NR NU NZ PG PK PN PW RW SB SC SD SG SH SL SS SX SZ TC TK TO TT TV TZ UG VC VG VU WS ZA ZM ZW 001"

///|
let es_419_regions : String = "AR BO BR BZ CL CO CR CU DO EC GT HN MX NI PA PE PR PY SV US UY VE 419"

///|
let pt_pt_regions : String = "AO CH CV GQ GW LU MO MZ PT ST TL"

///|
/// 地区的父语言区域（CLDR 的 `parentLocales`）：`en-GB` 的父级是 `en-001`，
/// `es-MX` 的是 `es-419`，`pt-AO` 的是 `pt-PT`。
fn parent_region(language : String, region : String) -> String? {
  let regions = match language {
    "en" => en_001_regions
    "es" => es_419_regions
    "pt" => pt_pt_regions
    _ => return None
  }
  let target = match language {
    "en" => "001"
    "es" => "419"
    _ => "PT"
  }
  if region == target {
    return None
  }
  if regions.split(" ").any(r => r == region) {
    Some(target)
  } else {
    None
  }
}

///|
/// 回退链：从最具体到最通用，查数据和翻译时逐个尝试。
///
/// - `zh-Hant-HK` → `zh-Hant-HK`、`zh-Hant`、`zh`
/// - `zh-TW` 先推断文字 → `zh-TW`、`zh-Hant-TW`、`zh-Hant`、`zh`
/// - `en-GB` → `en-GB`、`en-001`、`en`；`es-MX` → `es-MX`、`es-419`、`es`
///
/// 链里没有 `-u-` 关键字，变体只出现在第一项。
pub fn Locale::fallback_chain(self : Locale) -> Array[Locale] {
  let out : Array[Locale] = []
  let add = (locale : Locale) => if !out.contains(locale) { out.push(locale) }
  let plain = self.without_keywords()
  add(plain)
  let base = plain.base()
  add(base)
  let script = self.effective_script()
  if self.script is None && script is Some(s) {
    // 推断出的文字：带地区的先出现
    if base.region is Some(r) {
      add(Locale::build(self.language, Some(s), Some(r), [], []))
    }
    add(Locale::build(self.language, Some(s), None, [], []))
  } else if script is Some(s) && base.region is Some(_) {
    add(Locale::build(self.language, Some(s), None, [], []))
  }
  if base.region is Some(r) && parent_region(self.language, r) is Some(parent) {
    add(Locale::build(self.language, None, Some(parent), [], []))
  }
  add(self.language_only())
  out
}
