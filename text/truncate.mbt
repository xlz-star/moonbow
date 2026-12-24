// 截短：放不下的文字藏起一段，换成省略号。
//
// 藏起一段之后的文字当成一段新的文字重新塑形、排版：阿拉伯文在截断处要换成词尾的字形，
// 从右到左的文字里省略号要落在行尾那一边，都不能靠裁剪字形得到。对外的偏移仍然是原文
// 里的，由 `Elision` 换算。

///|
/// 省略号放在哪里。
#derive(Eq, Hash, Debug)
pub(all) enum EllipsisAt {
  /// 藏起开头，露出末尾
  Start
  /// 藏起中间，两头露出的宽度差不多（长路径：看得到盘符和文件名）
  Middle
  /// 藏起末尾（默认）
  End
}

///|
/// 截短的要求，排版缓存的键的一部分。
#derive(Eq, Hash)
priv struct Clamp {
  max_lines : Int32
  at : EllipsisAt
  ellipsis : String
}

///|
/// 原文的 [`start`, `end`) 藏了起来，换成 `length` 个 UTF-16 单元的省略号。
priv struct Elision {
  start : Int32
  end : Int32
  length : Int32
}

///|
/// 原文偏移换成排版里的偏移：藏起来的部分都在省略号前面，藏到的末尾在省略号后面。
fn TextLayout::laid_index(self : TextLayout, index : Int32) -> Int32 {
  match self.elision {
    None => index
    Some(e) =>
      if index >= e.end {
        index - e.end + e.start + e.length
      } else {
        index.min(e.start)
      }
  }
}

///|
/// 排版里的偏移换回原文偏移。
fn TextLayout::source_index(self : TextLayout, index : Int32) -> Int32 {
  match self.elision {
    None => index
    Some(e) =>
      if index >= e.start + e.length {
        index - e.start - e.length + e.end
      } else {
        index.min(e.start)
      }
  }
}

///|
/// 有没有因为放不下而藏起一部分文字（`TextSystem::layout_truncated`）。
pub fn TextLayout::is_truncated(self : TextLayout) -> Bool {
  self.elision is Some(_)
}

///|
/// 限制行数的排版：按 `max_width` 折行，最多 `max_lines` 行，放不下时藏起一部分换成
/// `ellipsis`。
///
/// - 一行（默认，与 GPUI 的 `truncate` 相同）时不折行，宽度超过 `max_width` 就截短，`at`
///   决定藏起哪一头。原文不止一段时总是带省略号：藏起末尾时留第一段，藏起开头时留最后
///   一段，藏起中间时两头各取一段
/// - 多行时折出来的行不超过 `max_lines` 就原样返回，超过时省略号接在最后一行末尾，不看
///   `at`，前面的行不变
///
/// 不会从字素簇（emoji 组合、带声调的字母）中间切开，截断处的空白去掉；一个字都放不下时
/// 只剩省略号。不给 `max_width` 时宽度不限，只数行。`runs` 同 `layout`，省略号用 `style`。
/// 截短之后 `is_truncated` 为真，各个方法收发的偏移仍然是原文里的。
pub fn TextSystem::layout_truncated(
  self : TextSystem,
  text : String,
  style : TextStyle,
  max_width? : Float,
  max_lines~ : Int32 = 1,
  at~ : EllipsisAt = End,
  ellipsis~ : String = "…",
  runs~ : Array[TextRun] = [],
) -> TextLayout {
  let key = {
    text,
    style,
    runs,
    wrap_width: max_width.unwrap_or(-1.0),
    auto_line_height: false,
    clamp: Some({ max_lines, at, ellipsis, }),
  }
  self.usage.push(key)
  self.layouts.get_or_insert(key, () => {
    let source = { system: self, text, style, runs, ellipsis, }
    if max_lines > 1 {
      source.clamp_lines(max_width, max_lines)
    } else {
      source.clamp_line(max_width, at)
    }
  })
}

///|
/// 正在截短的文字。
priv struct Truncation {
  system : TextSystem
  text : String
  style : TextStyle
  runs : Array[TextRun]
  ellipsis : String
}

///|
/// 不能从中间切开的一段（原文偏移）和它的宽度。
priv struct Cluster {
  start : Int32
  end : Int32
  width : Float
}

///|
/// 原文 [`from`, `to`) 不折行的排版。
fn Truncation::layout_part(
  self : Truncation,
  from : Int32,
  to : Int32,
) -> TextLayout {
  if from == 0 && to == self.text.length() {
    return self.system.layout(self.text, self.style, runs=self.runs)
  }
  self.system.layout(
    self.text.clamped_view(start=from, end=to).to_owned(),
    self.style,
    runs=slice_runs(self.runs, from, to),
  )
}

///|
/// `line` 里的文字按逻辑顺序分成簇，`shift` 加到偏移上换成原文的。一个簇至少是一个字素
/// 簇：字体没有合成的 emoji 组合画成几个字形，也算在一起；一个字形盖住几个字素簇（连字）
/// 时合成一簇。
fn Truncation::clusters(
  self : Truncation,
  line : LaidLine,
  shift : Int32,
) -> Array[Cluster] {
  guard !line.glyphs.is_empty() else { return [] }
  let glyphs = line.glyphs.to_owned()
  glyphs.sort_by((a, b) => a.start.compare(b.start))
  let base = line.offset + shift
  let mut end = 0
  for g in glyphs {
    end = end.max(g.end)
  }
  let out : Array[Cluster] = []
  let mut boundary = base + glyphs[0].start
  let mut i = 0
  for
    grapheme in @segmentation.graphemes(
      self.text.clamped_view(start=boundary, end=base + end),
    ).iter() {
    let start = boundary
    boundary += grapheme.length()
    let mut width : Float = 0.0
    let mut covered = boundary
    while i < glyphs.length() && base + glyphs[i].start < boundary {
      width += glyphs[i].w
      covered = covered.max(base + glyphs[i].end)
      i += 1
    }
    match out.last() {
      // 前一簇的字形盖到了这里
      Some(last) if last.end > start =>
        out[out.length() - 1] = {
          start: last.start,
          end: last.end.max(covered),
          width: last.width + width,
        }
      _ => out.push({ start, end: covered, width, })
    }
  }
  out
}

///|
/// 原文从 `from` 开始、藏起 [`start`, `end`) 之后的不折行排版，字形的偏移从 `from` 算起。
/// `rtl` 是省略号所在的段落原来的方向：露出来的文字里可能已经没有定方向的字符，或者
/// 第一个定方向的字符变了，这时在省略号前面放一个看不见的方向标记，段落方向和原来一样。
fn Truncation::elide(
  self : Truncation,
  start : Int32,
  end : Int32,
  rtl : Bool,
  from~ : Int32 = 0,
) -> TextLayout {
  let mut mark = ""
  for ;; {
    let inserted = mark + self.ellipsis
    let builder = StringBuilder()
    builder.write_view(self.text.clamped_view(start=from, end=start))
    builder.write_string(inserted)
    builder.write_view(self.text.clamped_view(start=end))
    let (runs, sources) = elide_runs(
      self.runs,
      from,
      start,
      end,
      inserted.length(),
      self.style,
    )
    let laid = self.system.layout(builder.to_string(), self.style, runs~)
    if mark.is_empty() && laid.lines[0].rtl != rtl {
      mark = if rtl { "\u{200F}" } else { "\u{200E}" }
      continue
    }
    return {
      ..laid,
      lines: laid.lines.map(line => { ..line, runs: sources, }),
      fit_width: @float.infinity,
      elision: Some({ start, end, length: inserted.length(), }),
    }
  }
}

///|
/// 一行放得下的误差：各簇宽度逐个相加和整行重新塑形的结果有舍入差别。
let fit_tolerance : Float = 0.01

///|
fn Truncation::clamp_line(
  self : Truncation,
  max_width : Float?,
  at : EllipsisAt,
) -> TextLayout {
  let text = self.text
  let length = text.length()
  let limit = max_width.unwrap_or(@float.infinity)
  let mut head_end = 0
  while head_end < length && !is_line_break(text, head_end) {
    head_end += 1
  }
  if head_end == length {
    let full = self.layout_part(0, length)
    if full.width <= limit {
      return full
    }
  }
  let mut tail_start = length
  while tail_start > 0 && !is_line_break(text, tail_start - 1) {
    tail_start -= 1
  }
  // 从开头往后留 `kept_head` 簇，从末尾往前留到第 `kept_tail` 簇
  let head_line = self.layout_part(0, head_end).lines[0]
  let tail_line = self.layout_part(tail_start, length).lines[0]
  let head = if at is Start { [] } else { self.clusters(head_line, 0) }
  let tail = if at is End { [] } else { self.clusters(tail_line, tail_start) }
  let mut room = limit - self.system.layout(self.ellipsis, self.style).width
  let mut kept_head = 0
  let mut kept_tail = tail.length()
  let mut head_width : Float = 0.0
  let mut tail_width : Float = 0.0
  // 两头取自同一段时不能取到重叠
  let same = head_end == length && at is Middle
  while !(same && kept_head >= kept_tail) {
    let from_head = kept_head < head.length() && head[kept_head].width <= room
    let from_tail = kept_tail > 0 && tail[kept_tail - 1].width <= room
    if from_head && (!from_tail || head_width <= tail_width) {
      let width = head[kept_head].width
      head_width += width
      room -= width
      kept_head += 1
    } else if from_tail {
      kept_tail -= 1
      let width = tail[kept_tail].width
      tail_width += width
      room -= width
    } else {
      break
    }
  }
  let rtl = if at is Start { tail_line.rtl } else { head_line.rtl }
  for ;; {
    let mut start = if kept_head > 0 { head[kept_head - 1].end } else { 0 }
    let mut end = if kept_tail < tail.length() {
      tail[kept_tail].start
    } else {
      length
    }
    while start > 0 && is_blank_unit(text, start - 1) {
      start -= 1
    }
    while end < length && is_blank_unit(text, end) {
      end += 1
    }
    let laid = self.elide(start, end, rtl)
    // 截断处的字形和原来不同时（阿拉伯文的词尾形、字距）可能宽一点，再退一簇
    let empty = kept_head == 0 && kept_tail == tail.length()
    if laid.width <= limit + fit_tolerance || empty {
      return laid
    }
    if kept_tail == tail.length() || (kept_head > 0 && head_width >= tail_width) {
      kept_head -= 1
      head_width -= head[kept_head].width
    } else {
      tail_width -= tail[kept_tail].width
      kept_tail += 1
    }
  }
}

///|
fn Truncation::clamp_lines(
  self : Truncation,
  max_width : Float?,
  max_lines : Int32,
) -> TextLayout {
  let text = self.text
  let full = self.system.layout(
    text,
    self.style,
    wrap_width?=max_width,
    runs=self.runs,
  )
  if full.lines.length() <= max_lines {
    return full
  }
  // 前面的行不动，最后一行单独排，留到放得下省略号为止
  let line = full.lines[max_lines - 1]
  let limit = max_width.unwrap_or(@float.infinity)
  let clusters = self.clusters(line, 0)
  let mut room = limit - self.system.layout(self.ellipsis, self.style).width
  let mut kept = 0
  while kept < clusters.length() && clusters[kept].width <= room {
    room -= clusters[kept].width
    kept += 1
  }
  for ;; {
    let mut start = if kept > 0 { clusters[kept - 1].end } else { line.start }
    while start > line.start && is_blank_unit(text, start - 1) {
      start -= 1
    }
    let laid = self.elide(start, text.length(), line.rtl, from=line.start)
    if laid.width <= limit + fit_tolerance || kept == 0 {
      return full.replace_tail(max_lines - 1, laid, max_width)
    }
    kept -= 1
  }
}

///|
/// 第 `index` 行和后面的行换成 `tail` 里的一行。
fn TextLayout::replace_tail(
  self : TextLayout,
  index : Int32,
  tail : TextLayout,
  max_width : Float?,
) -> TextLayout {
  let mut width = tail.width
  for i in 0..<index {
    width = width.max(self.lines[i].width)
  }
  // 从右到左的行贴着右边缘排，不限宽时右边缘是最宽的一行，可能变了
  let edge = (width : Float) => max_width.unwrap_or(width).max(width)
  let full_edge = edge(self.width)
  let new_edge = edge(width)
  let moved = (line : LaidLine, old_edge : Float) => {
    if line.rtl && !line.glyphs.is_empty() {
      line.x + old_edge - new_edge
    } else {
      line.x
    }
  }
  let replaced = self.lines[index]
  let lines = Array(capacity=index + 1)
  for i in 0..<index {
    let line = self.lines[i]
    lines.push({ ..line, x: moved(line, full_edge), })
  }
  let last = tail.lines[0]
  lines.push({
    ..last,
    x: moved(last, tail.width),
    top: replaced.top,
    offset: replaced.start,
    start: replaced.start,
  })
  { ..tail, lines, width, height: replaced.top + replaced.height, }
}

///|
fn is_line_break(text : String, index : Int32) -> Bool {
  text[index] is ('\n' | '\r')
}

///|
/// `runs` 里覆盖原文 [`from`, `to`) 的部分。
fn slice_runs(
  runs : Array[TextRun],
  from : Int32,
  to : Int32,
) -> Array[TextRun] {
  let out = []
  let mut pos = 0
  for run in runs {
    let start = pos.max(from)
    pos += run.len
    let end = pos.min(to)
    if end > start {
      out.push({ ..run, len: end - start, })
    }
    if pos >= to {
      break
    }
  }
  out
}

///|
/// 原文从 `from` 开始、藏起 [`start`, `end`) 并换成 `length` 个单元的省略号之后的分段，
/// 和每段是原文的第几段（从 1 开始，省略号是 0）。省略号用整段的样式；它后面没有文字时
/// 不用单独成段。
fn elide_runs(
  runs : Array[TextRun],
  from : Int32,
  start : Int32,
  end : Int32,
  length : Int32,
  style : TextStyle,
) -> (Array[TextRun], Array[Int32]) {
  let out : Array[TextRun] = []
  let sources = []
  let mut pos = 0
  let mut inserted = false
  for i, run in runs {
    let run_start = pos
    pos += run.len
    let head = pos.min(start) - run_start.max(from)
    if head > 0 {
      out.push({ ..run, len: head, })
      sources.push(i + 1)
    }
    let tail = pos - run_start.max(end)
    if tail > 0 {
      if !inserted {
        inserted = true
        out.push({ len: length, style, })
        sources.push(0)
      }
      out.push({ ..run, len: tail, })
      sources.push(i + 1)
    }
  }
  (out, sources)
}
