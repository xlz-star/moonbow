// 语言匹配：按用户偏好列表，在应用支持的语言里挑一个。
//
// 对偏好列表里的每个语言区域（先出现的优先），沿它的回退链找第一个应用支持的语言：
// `zh-Hant-HK` 依次试 `zh-Hant-HK`、`zh-Hant`、`zh`；`zh-TW` 先推断文字 `Hant`；
// `en-GB` 试 `en-GB`、`en-001`、`en`。所有偏好的回退链都找不到时，再放宽到
// "同一语言、文字兼容的兄弟"：偏好 `en-GB`、应用只支持 `en-US`，选 `en-US`；偏好
// `zh-CN`、应用只支持 `zh-Hant`，因为文字不同（简体和繁体），不选。

///|
/// 匹配到的程度。
#derive(Eq, Debug)
pub(all) enum MatchKind {
  /// 语言、文字、地区都一样
  Exact
  /// 沿回退链找到：偏好更具体，支持的是它的上级（`zh-Hant-HK` 找到 `zh-Hant`）
  Fallback
  /// 同一语言、文字兼容的兄弟（`en-GB` 找到 `en-US`）
  Language
}

///|
/// 匹配结果。
pub struct LocaleMatch {
  /// 应用支持的语言区域
  supported : Locale
  /// 是偏好列表里的哪一项选中了它
  preferred : Locale
  /// 匹配的程度
  kind : MatchKind
}

///|
/// 比较时只看语言、文字、地区。
fn same_base(a : Locale, b : Locale) -> Bool {
  a.base() == b.base()
}

///|
/// 在 `supported` 里为 `preferred`（按偏好从高到低）找最合适的语言，没有匹配时返回
/// `None`。`supported` 里的元素原样返回（不改写）。
pub fn match_locale(
  preferred : Array[Locale],
  supported : Array[Locale],
) -> LocaleMatch? {
  // 第一轮：沿每个偏好语言的回退链
  for pref in preferred {
    let chain = pref.fallback_chain()
    for step in 0..<chain.length() {
      let candidate = chain[step]
      for s in supported {
        if same_base(s, candidate) {
          let kind = if step == 0 && same_base(s, pref) {
            Exact
          } else {
            Fallback
          }
          return Some({ supported: s, preferred: pref, kind, })
        }
      }
    }
  }
  // 第二轮：同一语言、文字兼容的兄弟
  for pref in preferred {
    for s in supported {
      if s.language() == pref.language() &&
        s.effective_script() == pref.effective_script() {
        return Some({ supported: s, preferred: pref, kind: Language, })
      }
    }
  }
  None
}

///|
/// 同 `match_locale`，没有匹配时返回 `default_locale`。
pub fn resolve_locale(
  preferred : Array[Locale],
  supported : Array[Locale],
  default_locale : Locale,
) -> Locale {
  match match_locale(preferred, supported) {
    Some(found) => found.supported
    None => default_locale
  }
}

///|
/// 解析 HTTP `Accept-Language`：`zh-CN,zh;q=0.9,en;q=0.8`，按 `q` 从高到低（同样的 `q`
/// 保持原来的顺序），`q=0` 的丢掉，`*` 和不合法的标签跳过。
pub fn parse_accept_language(header : String) -> Array[Locale] {
  let entries : Array[(Locale, Double, Int32)] = []
  let mut order = 0
  for item in header.split(",") {
    let parts = item
      .split(";")
      .map(p => p.trim(chars=" \t").to_owned())
      .collect()
    if parts.is_empty() || parts[0].is_empty() || parts[0] == "*" {
      continue
    }
    let mut quality = 1.0
    for param in parts[1:] {
      if param.has_prefix("q=") || param.has_prefix("Q=") {
        quality = @string.parse_double(param[2:]) catch { _ => 1.0 }
      }
    }
    if quality <= 0.0 {
      continue
    }
    let locale = Locale::parse(parts[0]) catch { _ => continue }
    entries.push((locale, quality, order))
    order += 1
  }
  entries.sort_by(fn(a, b) {
    let by_quality = b.1.compare(a.1)
    if by_quality != 0 {
      by_quality
    } else {
      a.2.compare(b.2)
    }
  })
  entries.map(e => e.0)
}
