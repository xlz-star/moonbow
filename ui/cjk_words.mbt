// 中文分词，只用来决定文本输入框的词边界（Option / Ctrl + 方向键、Option + 退格、
// 双击选词）。UAX #29 对汉字没有词的概念，每个汉字切成一段；这里把 UAX #29 切出的
// 连续单个汉字段合起来，按词典重新切成词，非汉字（拉丁字母、数字、标点、空白、假名）
// 的切分不变。
//
// 算法和 jieba 的精确模式一致，但没有隐马尔可夫的未登录词识别：
// 1. 词典里的词在连续汉字里连成一张有向无环图（每个位置往后能接哪些词，单字永远可以）；
// 2. 从右往左动态规划，选总概率最大的切法（词的概率 = 词频 / 总词频，取对数相加），
//    概率相同取更长的词；词典里没有的单字按词频 1 算。
// 词典见 `cjk_dict_data.mbt`（jieba 词典按词频筛出的 8 万个常用词，MIT 许可，来源和
// 许可见该文件开头），第一次遇到连续两个以上汉字时才解析，之后常驻内存。
//
// 局限：词典外的词（人名、新词）会按单字或者更短的已知词切开；日文假名和韩文不处理。

///|
/// 是不是汉字：CJK 统一表意文字（基本区和扩展 A）、兼容表意文字，以及 々、〇。
fn is_han(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 0x4E00 && code <= 0x9FFF) ||
  (code >= 0x3400 && code <= 0x4DBF) ||
  (code >= 0xF900 && code <= 0xFAFF) ||
  code == 0x3005 ||
  code == 0x3007
}

///|
/// 词典：词 -> 概率的自然对数（负数）。
priv struct CjkDictionary {
  words : @hashmap.HashMap[String, Double]
  /// 词典外的单字的对数概率（词频按 1 算）
  unknown : Double
}

///|
let cjk_dictionary_cache : Ref[CjkDictionary?] = Ref(None)

///|
/// 解析内嵌的词表（第一次调用时），之后复用。
fn cjk_dictionary() -> CjkDictionary {
  if cjk_dictionary_cache.val is Some(dictionary) {
    return dictionary
  }
  let log_total = @math.ln(cjk_dictionary_total)
  let words = @hashmap.HashMap([], capacity=131072)
  for chunk in cjk_dictionary_chunks {
    for line in chunk.split("\n") {
      let mut freq = 0
      let mut first = true
      let mut log_prob = 0.0
      for token in line.split(" ") {
        if first {
          for c in token {
            freq = freq * 10 + (c.to_int() - '0'.to_int())
          }
          log_prob = @math.ln(freq.to_double()) - log_total
          first = false
        } else if !token.is_empty() {
          words[token.to_owned()] = log_prob
        }
      }
    }
  }
  let dictionary = { words, unknown: -log_total, }
  cjk_dictionary_cache.val = Some(dictionary)
  dictionary
}

///|
/// 把一串连续汉字（每一项是一个 UAX #29 段里的汉字）切成词：返回每个词包含的项数，
/// 加起来等于 `chars` 的长度。
fn cjk_cut(chars : Array[Char]) -> Array[Int32] {
  let n = chars.length()
  let dictionary = cjk_dictionary()
  // route[i]：从第 i 项到末尾的最大对数概率；next[i]：这条路径上第 i 项开头的词的项数
  let route = Array::make(n + 1, 0.0)
  let next = Array::make(n + 1, 1)
  for i = n - 1; i >= 0; i = i - 1 {
    let mut best = -1.0e300
    let mut best_len = 1
    let limit = (i + cjk_dictionary_max_chars).min(n)
    let mut word = ""
    for j = i; j < limit; j = j + 1 {
      word += chars[j].to_string()
      let score = match dictionary.words.get(word) {
        Some(log_prob) => log_prob
        None => if j == i { dictionary.unknown } else { continue }
      }
      let total = score + route[j + 1]
      // 概率相同取更长的词
      if total >= best {
        best = total
        best_len = j - i + 1
      }
    }
    route[i] = best
    next[i] = best_len
  }
  let lengths = []
  let mut i = 0
  while i < n {
    lengths.push(next[i])
    i += next[i]
  }
  lengths
}

///|
/// 把 UAX #29 的词段里连续的汉字段合并后按词典重新切分。`raw` 每一项是
/// (起点, 终点, 是否是词, 汉字段的第一个字符)：汉字段（一个汉字，可能带组合符）的
/// 第四项是那个汉字，其余是 `None`。连续两个以上的汉字段才查词典。
fn refine_cjk_segments(
  raw : Array[(Int32, Int32, Bool, Char?)],
) -> Array[(Int32, Int32, Bool)] {
  let segments = []
  let mut i = 0
  while i < raw.length() {
    let (start, end, is_word, han) = raw[i]
    if han is None {
      segments.push((start, end, is_word))
      i += 1
      continue
    }
    // 连续的汉字段 [i, j)
    let mut j = i
    let chars = []
    while j < raw.length() && raw[j].3 is Some(c) {
      chars.push(c)
      j += 1
    }
    if chars.length() == 1 {
      segments.push((start, end, is_word))
    } else {
      let mut index = i
      for length in cjk_cut(chars) {
        segments.push((raw[index].0, raw[index + length - 1].1, true))
        index += length
      }
    }
    i = j
  }
  segments
}
