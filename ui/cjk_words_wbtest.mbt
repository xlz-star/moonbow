// 中文分词（`cjk_words.mbt`）的内部行为：词典解析、最大概率路径、汉字判断，以及
// 词段合并时对非汉字、带组合符的汉字段和基本平面以外的字的处理。

///|
fn cjk_cut_text(text : String) -> Array[String] {
  let words = []
  for segment in word_segments(text) {
    let (start, end, _) = segment
    words.push(text[start:end].to_owned())
  }
  words
}

///|
test "词典：解析出常用词，词频高的概率大，词典外的单字最小" {
  let dictionary = cjk_dictionary()
  assert_true(dictionary.words.length() > 70000)
  guard dictionary.words.get("了") is Some(common) else {
    abort("词典里没有 了")
  }
  guard dictionary.words.get("北京大学") is Some(rare) else {
    abort("词典里没有 北京大学")
  }
  assert_true(common > rare)
  assert_true(rare > dictionary.unknown)
  // 概率是词频 / 总词频：了 的词频是 883634
  let expected = @math.ln(883634.0) - @math.ln(cjk_dictionary_total)
  assert_true((common - expected).abs() < 1.0e-9)
  // 只收汉字词：带字母、数字的词不在里面
  assert_true(dictionary.words.get("C语言") is None)
  // 再取一次是同一份，不重新解析
  assert_true(cjk_dictionary().words.length() == dictionary.words.length())
}

///|
test "最大概率路径：歧义按词频选，不是机械的最长匹配或最短匹配" {
  let cut = (text : String) => {
    let chars = []
    for c in text {
      chars.push(c)
    }
    cjk_cut(chars)
  }
  // 研究 | 生命 | 的 | 起源（不是 研究生 | 命 | 的 | 起源）
  assert_eq(cut("研究生命的起源"), [2, 2, 1, 2])
  // 结婚 | 的 | 和 | 尚未 | 结婚 | 的
  assert_eq(cut("结婚的和尚未结婚的"), [2, 1, 1, 2, 2, 1])
  assert_eq(cut("中华人民共和国成立了"), [7, 2, 1])
  assert_eq(cut("我们今天去北京大学"), [2, 2, 1, 4])
  // 每一项算一个字，长度加起来就是输入的字数
  assert_eq(cut("今").length(), 1)
}

///|
test "汉字判断：基本区、扩展 A、兼容区和 々 〇 是汉字，假名、标点、字母不是" {
  for c in ['一', '龥', '䶮', '々', '〇', '北', '\u{F900}'] {
    assert_true(is_han(c))
  }
  for c in ['a', 'あ', 'ア', '，', '。', '1', ' ', '한', '\u{20000}'] {
    assert_false(is_han(c))
  }
}

///|
test "词段：非汉字的切分和 UAX #29 一致，汉字词夹在中间也不影响偏移" {
  assert_eq(cjk_cut_text("foo bar, 北京大学 baz"), [
    "foo", " ", "bar", ",", " ", "北京大学", " ", "baz",
  ])
  // 偏移是 UTF-16：表情占两个单元
  let text = "👍北京大学"
  let segments = word_segments(text)
  assert_eq(segments.last(), Some((2, 6, true)))
  // 汉字词都标成词，标点不是
  assert_eq(word_segments("好，好"), [
    (0, 1, true),
    (1, 2, false),
    (2, 3, true),
  ])
}

///|
test "词段：基本平面以外的汉字不查词典，带组合符的汉字段算它的汉字" {
  // U+20000 U+20001 在 UTF-16 里各占两个单元，不进词典，保持 UAX #29 的一字一段
  assert_eq(word_segments("\u{20000}\u{20001}"), [(0, 2, true), (2, 4, true)])
  // 字 + 异体字选择符是一个 UAX #29 段（两个单元），仍然作为一个字参与分词
  let text = "北\u{FE0F}京大学"
  let segments = word_segments(text)
  assert_eq(segments, [(0, 5, true)])
}
