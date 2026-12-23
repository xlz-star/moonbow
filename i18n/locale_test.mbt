// 语言区域的解析、规范化、回退链和匹配。

///|
fn tags(locales : Array[@i18n.Locale]) -> Array[String] {
  locales.map(l => l.to_tag())
}

///|
test "解析：大小写和分隔符规范化，废弃的语言代码换成现行的" {
  assert_eq(@i18n.Locale::of("zh_hant_tw").to_tag(), "zh-Hant-TW")
  assert_eq(@i18n.Locale::of("EN-us").to_tag(), "en-US")
  assert_eq(@i18n.Locale::of("iw-IL").to_tag(), "he-IL")
  assert_eq(@i18n.Locale::of("in").to_tag(), "id")
  assert_eq(@i18n.Locale::of("es-419").region(), Some("419"))
  assert_eq(@i18n.Locale::of("sl-nedis-rozaj").variants(), ["nedis", "rozaj"])
  assert_eq(@i18n.Locale::of("zh-Hant-TW").script(), Some("Hant"))
  assert_eq(@i18n.Locale::of("zh").region(), None)
}

///|
test "解析：-u- 关键字保留并排序，其他扩展和私有使用丢弃" {
  let locale = @i18n.Locale::of("AR-eg-u-NU-latn-ca-gregory-x-private")
  assert_eq(locale.to_tag(), "ar-EG-u-ca-gregory-nu-latn")
  assert_eq(locale.keyword("nu"), Some("latn"))
  assert_eq(locale.keyword("hc"), None)
  assert_eq(@i18n.Locale::of("en-t-zh-u-hc-h23").to_tag(), "en-u-hc-h23")
  let changed = locale.with_keyword("nu", "arab")
  assert_eq(changed.keyword("nu"), Some("arab"))
  assert_eq(locale.without_keywords().to_tag(), "ar-EG")
  assert_eq(locale.without_region().to_tag(), "ar")
  assert_eq(locale.language_only().to_tag(), "ar")
}

///|
test "解析：不合法的标签抛错，错误信息指出出问题的子标签" {
  for
    bad in [
      "", "  ", "x", "toolonglanguage", "en-", "en--US", "12", "zh-Hant-Hans", "en-US-US",
      "en-u",
    ] {
    let result = Ok(@i18n.Locale::parse(bad)) catch { e => Err(e) }
    assert_true(result is Err(_))
  }
  match (Ok(@i18n.Locale::parse("en-Latn-1")) catch { e => Err(e) }) {
    Err(@i18n.InvalidSubtag(tag, subtag)) => {
      assert_eq(tag, "en-Latn-1")
      assert_eq(subtag, "1")
    }
    _ => fail("应该抛 InvalidSubtag")
  }
}

///|
test "系统语言标签：编码、修饰符、Java 的文字写法都能解析，C 和乱码是 None" {
  let parse = (raw : String) => {
    @i18n.Locale::parse_system(raw).map(l => l.to_tag())
  }
  assert_eq(parse("zh_CN.UTF-8"), Some("zh-CN"))
  assert_eq(parse("en_US@euro"), Some("en-US"))
  assert_eq(parse("zh_CN_#Hans"), Some("zh-Hans-CN"))
  assert_eq(parse("sr_RS_#Latn"), Some("sr-Latn-RS"))
  assert_eq(parse("  ar-EG  "), Some("ar-EG"))
  assert_eq(parse("C"), None)
  assert_eq(parse("POSIX"), None)
  assert_eq(parse(""), None)
  assert_eq(parse("???"), None)
  assert_eq(
    tags(
      @i18n.locales_from_system(["zh_CN.UTF-8", "C", "en-US", "zh-CN", "xx!"]),
    ),
    ["zh-CN", "en-US"],
  )
}

///|
test "回退链：zh-Hant-HK、zh-TW 推断文字、en-GB 的父级 en-001、es-MX 的 es-419" {
  let chain = (tag : String) => tags(@i18n.Locale::of(tag).fallback_chain())
  assert_eq(chain("zh-Hant-HK"), ["zh-Hant-HK", "zh-Hant", "zh"])
  assert_eq(chain("zh-TW"), ["zh-TW", "zh-Hant-TW", "zh-Hant", "zh"])
  assert_eq(chain("zh-HK"), ["zh-HK", "zh-Hant-HK", "zh-Hant", "zh"])
  assert_eq(chain("zh-CN"), ["zh-CN", "zh-Hans-CN", "zh-Hans", "zh"])
  assert_eq(chain("zh-Hans-CN"), ["zh-Hans-CN", "zh-Hans", "zh"])
  assert_eq(chain("zh"), ["zh", "zh-Hans"])
  assert_eq(chain("zh-Hant"), ["zh-Hant", "zh"])
  assert_eq(chain("en-US"), ["en-US", "en"])
  assert_eq(chain("en-GB"), ["en-GB", "en-001", "en"])
  assert_eq(chain("es-MX"), ["es-MX", "es-419", "es"])
  assert_eq(chain("pt-AO"), ["pt-AO", "pt-PT", "pt"])
  assert_eq(chain("pt-BR"), ["pt-BR", "pt"])
  assert_eq(chain("sr-ME"), ["sr-ME", "sr-Latn-ME", "sr-Latn", "sr"])
  assert_eq(chain("ja"), ["ja"])
  // 变体只出现在第一项，关键字不进回退链
  assert_eq(chain("de-DE-1996-u-nu-latn"), ["de-DE-1996", "de-DE", "de"])
}

///|
test "可能的子标签：补全文字和地区" {
  let max = (tag : String) => @i18n.Locale::of(tag).maximize().to_tag()
  assert_eq(max("zh"), "zh-Hans-CN")
  assert_eq(max("zh-TW"), "zh-Hant-TW")
  assert_eq(max("zh-Hant"), "zh-Hant-TW")
  assert_eq(max("zh-HK"), "zh-Hant-HK")
  assert_eq(max("en"), "en-Latn-US")
  assert_eq(max("sr-Latn"), "sr-Latn-RS")
  assert_eq(max("pt-PT"), "pt-Latn-PT")
  // 不认识的语言原样返回
  assert_eq(max("xx-YY"), "xx-YY")
  assert_eq(@i18n.Locale::of("zh-TW").effective_script(), Some("Hant"))
  assert_eq(@i18n.Locale::of("en-US").effective_script(), None)
}

///|
test "书写方向：按文字，没有文字按语言" {
  assert_true(@i18n.Locale::of("ar").is_rtl())
  assert_true(@i18n.Locale::of("he-IL").is_rtl())
  assert_true(@i18n.Locale::of("fa").is_rtl())
  assert_true(@i18n.Locale::of("pa-Arab").is_rtl())
  assert_false(@i18n.Locale::of("en").is_rtl())
  assert_false(@i18n.Locale::of("zh-Hant").is_rtl())
  assert_false(@i18n.Locale::of("uz-Latn").is_rtl())
}

///|
fn pick(
  preferred : Array[String],
  supported : Array[String],
) -> (String, @i18n.MatchKind)? {
  let found = @i18n.match_locale(
    preferred.map(@i18n.Locale::of),
    supported.map(@i18n.Locale::of),
  )
  found.map(m => (m.supported.to_tag(), m.kind))
}

///|
test "匹配：精确、沿回退链、同语言兄弟、文字不同不算" {
  let supported = ["en", "zh", "zh-Hant", "ja"]
  assert_eq(pick(["zh-Hant"], supported), Some(("zh-Hant", Exact)))
  assert_eq(pick(["zh-Hant-HK"], supported), Some(("zh-Hant", Fallback)))
  assert_eq(pick(["zh-TW"], supported), Some(("zh-Hant", Fallback)))
  assert_eq(pick(["zh-HK"], supported), Some(("zh-Hant", Fallback)))
  assert_eq(pick(["zh-CN"], supported), Some(("zh", Fallback)))
  assert_eq(pick(["zh-Hans-SG"], supported), Some(("zh", Fallback)))
  assert_eq(pick(["en-GB"], supported), Some(("en", Fallback)))
  assert_eq(pick(["ja-JP"], supported), Some(("ja", Fallback)))
  assert_eq(pick(["fr"], supported), None)
  // 偏好列表里靠前的语言优先，哪怕后面的是精确匹配
  assert_eq(pick(["zh-TW", "en"], supported), Some(("zh-Hant", Fallback)))
  assert_eq(pick(["fr", "ja", "en"], supported), Some(("ja", Exact)))
}

///|
test "匹配：只支持带地区的语言时，同一语言的兄弟兜底；简繁体不互相兜底" {
  assert_eq(pick(["en-GB"], ["en-US", "fr"]), Some(("en-US", Language)))
  assert_eq(pick(["pt-BR"], ["pt-PT"]), Some(("pt-PT", Language)))
  assert_eq(pick(["zh-Hans-CN"], ["zh-CN", "en"]), Some(("zh-CN", Language)))
  // 繁体用户、应用只有简体：沿回退链 zh-Hant → zh 能找到 zh
  assert_eq(pick(["zh-TW"], ["zh", "en"]), Some(("zh", Fallback)))
  // 简体用户、应用只有繁体：文字不同，不兜底
  assert_eq(pick(["zh-CN"], ["zh-Hant", "en"]), None)
  // 兄弟兜底排在所有偏好语言的回退链之后
  assert_eq(pick(["en-GB", "fr"], ["en-US", "fr"]), Some(("fr", Exact)))
}

///|
test "匹配：resolve_locale 没有匹配时给默认语言" {
  let supported = ["en", "zh"].map(@i18n.Locale::of)
  let fallback = @i18n.Locale::of("en")
  assert_eq(
    @i18n.resolve_locale([@i18n.Locale::of("zh-CN")], supported, fallback).to_tag(),
    "zh",
  )
  assert_eq(
    @i18n.resolve_locale([@i18n.Locale::of("ko")], supported, fallback).to_tag(),
    "en",
  )
  assert_eq(@i18n.resolve_locale([], supported, fallback).to_tag(), "en")
}

///|
test "Accept-Language：按 q 排序，q=0、通配符、乱码被丢弃" {
  assert_eq(
    tags(@i18n.parse_accept_language("zh-CN,zh;q=0.9,en;q=0.8,*;q=0.1")),
    ["zh-CN", "zh", "en"],
  )
  assert_eq(
    tags(
      @i18n.parse_accept_language("en;q=0.5, fr;q=0.9, de;q=0, ja, bad!tag;q=1"),
    ),
    ["ja", "fr", "en"],
  )
  // 同样的 q 保持原来的顺序
  assert_eq(tags(@i18n.parse_accept_language("de;q=0.7, fr;q=0.7, en")), [
    "en", "de", "fr",
  ])
  assert_eq(tags(@i18n.parse_accept_language("")), [])
}

///|
test "数据包按回退链取数据：zh-Hant-HK 有自己的，zh-TW 取 zh-Hant，未知语言取回退语言" {
  let pack = @i18n.DataPack::builtin()
  assert_eq(pack.locale_data(@i18n.Locale::of("zh-Hant-HK")).tag, "zh-Hant-HK")
  assert_eq(pack.locale_data(@i18n.Locale::of("zh-TW")).tag, "zh-Hant")
  assert_eq(pack.locale_data(@i18n.Locale::of("zh-CN")).tag, "zh")
  assert_eq(pack.locale_data(@i18n.Locale::of("en-AU")).tag, "en")
  assert_eq(pack.locale_data(@i18n.Locale::of("en-GB")).tag, "en-GB")
  assert_eq(pack.locale_data(@i18n.Locale::of("es-MX")).tag, "es-419")
  assert_eq(pack.locale_data(@i18n.Locale::of("sv")).tag, "en")
  assert_eq(pack.tags().length(), 18)
}
