// 内置的复数规则，取自 CLDR 的 `plurals.xml`（基数）和 `ordinals.xml`（序数）。
// 没有列出的语言：基数、序数都只有 `other`。语法见 `plural.mbt`。
// 规则是否和 ICU 一致由 `plural_oracle_test.mbt` 对照检查。

///|
/// 紧凑记数法里"百万的整数倍"的 `many`（法语、西班牙语、葡萄牙语、意大利语、
/// 加泰罗尼亚语共用）。
let many_millions : String = "many: e = 0 and i != 0 and i % 1000000 = 0 and v = 0 or e != 0..5"

///|
let slavic_one_few : String = "one: v = 0 and i % 10 = 1 and i % 100 != 11; few: v = 0 and i % 10 = 2..4 and i % 100 != 12..14"

///|
/// 基数规则：语言（或 `语言-地区`）-> 规则文字。
pub fn builtin_cardinal_rules() -> Map[String, String] {
  let one_i_v = "one: i = 1 and v = 0"
  let one_n = "one: n = 1"
  let hi_like = "one: i = 0 or n = 1"
  let balkan = "one: v = 0 and i % 10 = 1 and i % 100 != 11 or f % 10 = 1 and f % 100 != 11; few: v = 0 and i % 10 = 2..4 and i % 100 != 12..14 or f % 10 = 2..4 and f % 100 != 12..14"
  let czech = "one: i = 1 and v = 0; few: i = 2..4 and v = 0; many: v != 0"
  {
    "en": one_i_v,
    "de": one_i_v,
    "nl": one_i_v,
    "sv": one_i_v,
    "fi": one_i_v,
    "it": "\{one_i_v}; \{many_millions}",
    "ca": "\{one_i_v}; \{many_millions}",
    "es": "one: n = 1; \{many_millions}",
    "fr": "one: i = 0,1; \{many_millions}",
    "pt": "one: i = 0..1; \{many_millions}",
    "pt-PT": "\{one_i_v}; \{many_millions}",
    "ru": "\{slavic_one_few}; many: v = 0 and i % 10 = 0 or v = 0 and i % 10 = 5..9 or v = 0 and i % 100 = 11..14",
    "uk": "\{slavic_one_few}; many: v = 0 and i % 10 = 0 or v = 0 and i % 10 = 5..9 or v = 0 and i % 100 = 11..14",
    "pl": "\{one_i_v}; few: v = 0 and i % 10 = 2..4 and i % 100 != 12..14; many: v = 0 and i != 1 and i % 10 = 0..1 or v = 0 and i % 10 = 5..9 or v = 0 and i % 100 = 12..14",
    "cs": czech,
    "sk": czech,
    "hr": balkan,
    "sr": balkan,
    "bs": balkan,
    "ro": "\{one_i_v}; few: v != 0 or n = 0 or n != 1 and n % 100 = 1..19",
    "ar": "zero: n = 0; one: n = 1; two: n = 2; few: n % 100 = 3..10; many: n % 100 = 11..99",
    "he": "one: i = 1 and v = 0 or i = 0 and v != 0; two: i = 2 and v = 0",
    "tr": one_n,
    "hu": one_n,
    "el": one_n,
    "bg": one_n,
    "nb": one_n,
    "no": one_n,
    "da": "one: n = 1 or t != 0 and i = 0,1",
    "hi": hi_like,
    "bn": hi_like,
    "fa": hi_like,
    "zh": "",
    "ja": "",
    "ko": "",
    "vi": "",
    "th": "",
    "id": "",
    "ms": "",
  }
}

///|
/// 序数规则：语言 -> 规则文字。
pub fn builtin_ordinal_rules() -> Map[String, String] {
  let one_n = "one: n = 1"
  {
    "en": "one: n % 10 = 1 and n % 100 != 11; two: n % 10 = 2 and n % 100 != 12; few: n % 10 = 3 and n % 100 != 13",
    "fr": one_n,
    "ms": one_n,
    "vi": one_n,
    "ro": one_n,
    "it": "many: n = 11,8,80,800",
    "sv": "one: n % 10 = 1,2 and n % 100 != 11,12",
    "uk": "few: n % 10 = 3 and n % 100 != 13",
    "hu": "one: n = 1,5",
    "ca": "one: n = 1,3; two: n = 2; few: n = 4",
    "hi": "one: n = 1; two: n = 2,3; few: n = 4; many: n = 6",
    "bn": "one: n = 1,5,7..10; two: n = 2,3; few: n = 4; many: n = 6",
  }
}
