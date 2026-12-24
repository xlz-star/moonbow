///|
fn clamp_system() -> TextSystem {
  let text = TextSystem::new()
  guard text.load_system_fonts() > 0 else { abort("没有系统字体") }
  text
}

///|
/// 原文里可以切开的位置：字素簇的边界。
fn boundaries(text : String) -> Array[Int32] {
  let out = [0]
  let mut pos = 0
  for grapheme in @segmentation.graphemes(text.view()).iter() {
    pos += grapheme.length()
    out.push(pos)
  }
  out
}

///|
/// 各种文字在从窄到宽的宽度下截短，检查每一种都满足的性质：行数和宽度不超、不从字素簇
/// 中间切开、方向不变、放得下时原样返回、变宽时露出的字不会变少。
test "截短：中英混排、emoji 组合、阿拉伯文、希伯来文在任何宽度下都不切开字符" {
  let system = clamp_system()
  let style = TextStyle::new(font_size=14.0, line_height=20.0)
  let samples = [
    "Moonbow 是跨平台的 UI 框架，supports 中英混排 text", "家人👨‍👩‍👧‍👦开发者👩🏽‍💻旗🇨🇳🇯🇵帽é̂数字1️⃣完",
    "مرحبا بالعالم هذا نص طويل للاختبار", "שלום עולם זהו טקסט ארוך",
    "العربية with English inside والعودة", "path مجلد /Users/someone/文件/报告👩‍🚀.pdf",
  ]
  let ellipsis_width = system.layout("…", style).width
  for sample in samples {
    let bounds = boundaries(sample)
    let full = system.layout(sample, style)
    let rtl = full.lines[0].rtl
    // 宽度刚好放下时不截短
    for at in [EllipsisAt::Start, Middle, End] {
      let exact = system.layout_truncated(
        sample,
        style,
        max_width=full.width,
        at~,
      )
      assert_true(physical_equal(exact, full))
      let mut shown = -1
      let mut w : Float = 0.0
      while w < full.width {
        let laid = system.layout_truncated(sample, style, max_width=w, at~)
        guard laid.elision is Some(e) else {
          fail("\{sample} 在 \{w} 应该截短")
        }
        assert_true(bounds.contains(e.start) && bounds.contains(e.end))
        assert_true(e.start < e.end)
        assert_eq(laid.lines.length(), 1)
        assert_eq(laid.lines[0].rtl, rtl)
        let kept = sample.length() - (e.end - e.start)
        assert_true(laid.width <= w + fit_tolerance || kept == 0)
        // 藏中间时两头轮流取，一头换成一个宽的字，字数可能变少
        assert_true(at is Middle || kept >= shown)
        shown = kept
        match at {
          Start => assert_eq(e.start, 0)
          End => assert_eq(e.end, sample.length())
          Middle => ()
        }
        w += 3.0
      }
      // 只够放省略号
      let only = system.layout_truncated(
        sample,
        style,
        max_width=ellipsis_width,
        at~,
      )
      guard only.elision is Some(e) else { fail("应该截短") }
      assert_eq((e.start, e.end), (0, sample.length()))
      assert_eq(only.width, ellipsis_width)
    }
    for max_lines in [2, 3] {
      let mut w : Float = 24.0
      while w < full.width {
        let laid = system.layout_truncated(
          sample,
          style,
          max_width=w,
          max_lines~,
        )
        let wrapped = system.layout(sample, style, wrap_width=w)
        assert_true(laid.lines.length() <= max_lines)
        assert_eq(laid.is_truncated(), wrapped.lines.length() > max_lines)
        if laid.elision is Some(e) {
          assert_true(bounds.contains(e.start))
          assert_eq(e.end, sample.length())
          assert_eq(laid.lines[0].rtl, rtl)
          // 前面的行和不截短时一样，省略号跟在最后一行末尾
          assert_eq(laid.lines.length(), max_lines)
          for i in 0..<(max_lines - 1) {
            assert_eq(laid.lines[i].start, wrapped.lines[i].start)
            assert_eq(laid.lines[i].width, wrapped.lines[i].width)
          }
          assert_true(laid.lines[max_lines - 1].width <= w + fit_tolerance)
        } else {
          assert_true(physical_equal(laid, wrapped))
        }
        w += 7.0
      }
    }
  }
}

///|
test "从右到左的文字截短后省略号在左边，光标偏移仍是原文的" {
  let system = clamp_system()
  let style = TextStyle::new(font_size=14.0, line_height=20.0)
  let text = "مرحبا بالعالم هذا نص طويل"
  let full = system.layout(text, style)
  let laid = system.layout_truncated(text, style, max_width=full.width * 0.6)
  guard laid.elision is Some(e) else { fail("应该截短") }
  let line = laid.lines[0]
  let mut leftmost = line.glyphs[0]
  for g in line.glyphs {
    if g.x < leftmost.x {
      leftmost = g
    }
  }
  assert_true(leftmost.start >= e.start)
  // 最右边是文字开头，最左边是藏起来的部分的起点或终点
  assert_eq(laid.index_for_position(laid.width + 5.0, 0.0), 0)
  assert_eq(laid.index_for_position(-5.0, 0.0), text.length())
  // 藏起来的偏移都落在省略号前面
  let hidden = laid.position_for_index(e.start + 1)
  assert_eq(hidden, laid.position_for_index(e.end - 1))
}

///|
test "富文本跨区间截短：各段的来源、藏起来的区间没有矩形" {
  let system = clamp_system()
  let style = TextStyle::new(font_size=14.0, line_height=20.0)
  let bold = { ..style, weight: 700, }
  let text = "开头 bold 部分，中间普通，结尾链接"
  let runs : Array[TextRun] = [
    { len: 3, style, },
    { len: 7, style: bold, },
    { len: 6, style, },
    { len: 4, style: bold, },
  ]
  assert_eq(text.length(), 20)
  let full = system.layout(text, style, runs~)
  let middle = system.layout_truncated(
    text,
    style,
    max_width=full.width * 0.6,
    at=Middle,
    runs~,
  )
  guard middle.elision is Some(e) else { fail("应该截短") }
  // 省略号不属于任何一段，其余字形的段是原来的段
  for g in middle.lines[0].glyphs {
    let index = middle.source_index(g.start)
    let run = if g.start >= e.start && g.start < e.start + e.length {
      0
    } else if index < 3 {
      1
    } else if index < 10 {
      2
    } else if index < 16 {
      3
    } else {
      4
    }
    assert_eq(middle.lines[0].run_of(g), run)
  }
  // 末尾的区间还在，矩形到右边缘为止
  let tail = middle.range_bounds(16, 20)
  assert_eq(tail.length(), 1)
  assert_true((tail[0].right() - middle.width).abs() < 0.5)
  let end = system.layout_truncated(
    text,
    style,
    max_width=full.width * 0.5,
    runs~,
  )
  assert_true(end.range_bounds(16, 20).is_empty())
  assert_true(end.range_bounds(3, 10).length() == 1)
  // 多行：链接折到第三行，限制两行时没有它的矩形
  let clamped = system.layout_truncated(
    text,
    style,
    max_width=full.width / 2.8,
    max_lines=2,
    runs~,
  )
  assert_true(clamped.is_truncated())
  assert_true(clamped.range_bounds(16, 20).is_empty())
}

///|
test "限制行数：换行符算行，不给宽度也数；结尾的空行藏起来也带省略号" {
  let system = clamp_system()
  let style = TextStyle::new(font_size=14.0, line_height=20.0)
  let laid = system.layout_truncated("一\n二\n三", style, max_lines=2)
  assert_eq(laid.lines.length(), 2)
  guard laid.elision is Some(e) else { fail("应该截短") }
  assert_eq((e.start, e.end), (3, 5))
  assert_eq(laid.height, 40.0)
  assert_false(
    system.layout_truncated("一\n二", style, max_lines=2).is_truncated(),
  )
  let blank = system.layout_truncated("一\n\n三", style, max_lines=2)
  guard blank.elision is Some(e) else { fail("应该截短") }
  assert_eq(blank.lines.length(), 2)
  assert_eq(e.start, 2)
  // 单行藏起中间时两头各取一段
  let ends = system.layout_truncated("首行\n中间\n末行", style, at=Middle)
  guard ends.elision is Some(e) else { fail("应该截短") }
  assert_eq((e.start, e.end), (2, 6))
}
