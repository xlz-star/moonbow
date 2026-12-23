///|
fn system_text() -> @text.TextSystem {
  let text = @text.TextSystem::new()
  assert_true(text.load_system_fonts() > 0) catch {
    _ => abort("没有系统字体")
  }
  text
}

///|
test "自动行高：空行保留最小高度，选区和点击以实际行界为准，固定行高缓存互不干扰" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=24.0, line_height=8.0)
  let content = "A中\r\n\r\nB"
  let fixed = text.layout(content, style, wrap_width=200.0)
  assert_eq(fixed.height(), 24.0)
  let layout = text.layout(
    content,
    style,
    wrap_width=200.0,
    auto_line_height=true,
  )
  let (top, first) = layout.line_metrics(0)
  assert_eq(top, 0.0)
  assert_true(first > 8.0)
  assert_eq(layout.line_metrics(1), (first, 8.0))
  let (last_y, last_h) = layout.line_metrics(2)
  assert_eq(last_y, first + 8.0)
  assert_eq(layout.height(), last_y + last_h)
  assert_eq(layout.position_for_index(6).1, last_y)
  assert_eq(layout.line_at(-1.0), 0)
  assert_eq(layout.line_at(first - 0.25), 0)
  assert_eq(layout.index_for_position(0.0, first), 4)
  assert_eq(layout.index_for_position(0.0, last_y), 6)
  assert_eq(layout.line_at(layout.height() + 1.0), 2)
  let rects = layout.range_bounds(0, content.length())
  assert_eq(rects.length(), 2)
  assert_eq(rects[0].height, first)
  assert_eq(rects[1].y, last_y)
  assert_eq(rects[1].height, last_h)
  assert_eq(text.layout(content, style, wrap_width=300.0).height(), 24.0)
}

///|
test "自动行高：同一段折行后逐行计算，增宽时恢复原来的高度" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=24.0, line_height=8.0)
  let content = "中文中文"
  let wide = text.layout(content, style, auto_line_height=true)
  let narrow = text.layout(
    content,
    style,
    wrap_width=wide.width() * 0.6,
    auto_line_height=true,
  )
  assert_eq(narrow.line_count(), 2)
  assert_eq(narrow.height(), 2.0 * wide.height())
  assert_eq(narrow.index_for_position(0.0, wide.height()), 2)
  assert_eq(narrow.position_for_index(2).1, wide.height())
  let wider = text.layout(
    content,
    style,
    wrap_width=wide.width() + 50.0,
    auto_line_height=true,
  )
  assert_eq(wider.height(), wide.height())
}

///|
test "富文本：各部分按自己的样式塑形，跨段落的部分按段落切开，绘制时按部分上色" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let bold = { ..style, weight: 700, }
  let mono = { ..style, family: @text.monospace, }
  // "plain " | "bold" | "\n" | "mono"，末尾的 " end" 没有覆盖，用整段的样式
  let content = "plain bold\nmono end"
  let runs : Array[@text.TextRun] = [
    { len: 6, style, },
    { len: 4, style: bold, },
    { len: 1, style, },
    { len: 4, style: mono, },
  ]
  let layout = text.layout(content, style, runs~)
  assert_eq(layout.line_count(), 2)
  let bold_rects = layout.range_bounds(6, 10)
  assert_eq(bold_rects.length(), 1)
  assert_eq(bold_rects[0].width, text.layout("bold", bold).width())
  // 第二段的等宽部分在第二行；等宽字体里 i 和 m 一样宽
  let mono_rects = layout.range_bounds(11, 15)
  assert_eq(mono_rects.length(), 1)
  assert_eq(mono_rects[0].y, 20.0)
  assert_eq(
    text.layout("iiii", mono).width(),
    text.layout("mmmm", mono).width(),
  )
  // 同一段里的等宽部分也用等宽字体（片段在样式变化处切开）
  let inline = text.layout("a iiii mmmm", style, runs=[
    { len: 2, style, },
    { len: 9, style: mono, },
  ])
  // 两段从不同的起点累加，浮点结果可能差最后几位
  assert_true(
    (inline.range_bounds(2, 6)[0].width - inline.range_bounds(7, 11)[0].width).abs() <
    0.01,
  )
  let scene = @scene.Scene::new()
  let colors = [
    @scene.rgb(0x111111U),
    @scene.rgb(0x222222U),
    @scene.rgb(0x333333U),
    @scene.rgb(0x444444U),
  ]
  let rest = @scene.rgb(0x555555U)
  text.paint(
    layout,
    scene,
    @scene.Atlas::new(),
    0.0,
    0.0,
    1.0,
    rest,
    run_colors=colors,
  )
  let count = (color : @scene.Rgba) => {
    scene.sprites().iter().filter(s => s.color == color).count()
  }
  // 空格和换行没有字形
  assert_eq(
    [count(colors[0]), count(colors[1]), count(colors[3]), count(rest)],
    [5, 4, 4, 3],
  )
}

///|
test "斜体字体在第一次排斜体文字时才加载" {
  let text = system_text()
  let style = @text.TextStyle::new()
  let before = text.font_count()
  text.layout("upright", style) |> ignore
  assert_eq(text.font_count(), before)
  text.layout("italic", { ..style, italic: true, }) |> ignore
  assert_true(text.font_count() > before)
}

///|
test "显式字距按逻辑像素改变混排的光标位置和换行" {
  let text = system_text()
  let normal = @text.TextStyle::new(font_size=20.0, letter_spacing=0.0)
  let tight = { ..normal, letter_spacing: Some(-1.0), }
  let content = "中文AB"
  let full = text.layout(content, normal)
  let compact = text.layout(content, tight)
  assert_true((full.width() - compact.width() - 4.0).abs() < 0.01)
  let shift = full.position_for_index(2).0 - compact.position_for_index(2).0
  assert_true((shift - 2.0).abs() < 0.01)
  let limit = compact.width() + 1.0
  assert_eq(text.layout(content, tight, wrap_width=limit).line_count(), 1)
  assert_true(text.layout(content, normal, wrap_width=limit).line_count() > 1)
}

///|
test "显式字距在每行开头分半，富文本换段不重复偏移，光标仍贴行首" {
  let text = system_text()
  let normal = @text.TextStyle::new(font_size=20.0, letter_spacing=0.0)
  let tight = { ..normal, letter_spacing: Some(-1.0), }
  let loose = { ..normal, letter_spacing: Some(2.0), }
  let paint = (layout : @text.TextLayout) => {
    let scene = @scene.Scene::new()
    text.paint(
      layout,
      scene,
      @scene.Atlas::new(),
      16.0,
      0.0,
      2.0,
      @scene.rgb(0U),
    )
    scene.sprites().iter().map(s => s.bounds.x).to_array()
  }
  let plain = text.layout("AA\nA", normal)
  let rich = text.layout("AA\nA", loose, runs=[
    { len: 1, style: tight, },
    { len: 2, style: normal, },
  ])
  let positions = paint(plain)
  let spaced = paint(rich)
  assert_eq(spaced[0], positions[0] - 1.0)
  assert_eq(spaced[1], positions[1] - 3.0)
  assert_eq(spaced[2], positions[2] + 2.0)
  assert_eq(rich.position_for_index(0), plain.position_for_index(0))
  assert_eq(rich.position_for_index(3), plain.position_for_index(3))
}

///|
test "按宽度自动换行，行高决定总高度" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let content = "敏捷的棕色狐狸跳过了懒狗 The quick brown fox jumps over the lazy dog"
  let single = text.layout(content, style)
  assert_eq(single.line_count(), 1)
  assert_eq(single.height(), 20.0)
  let wrapped = text.layout(content, style, wrap_width=120.0)
  assert_true(wrapped.line_count() >= 3)
  assert_true(wrapped.width() <= 120.0)
  assert_eq(wrapped.height(), 20.0 * Float::from_int(wrapped.line_count()))
}

///|
test "中文接在拉丁单词后面继续排，不会被当成一个整词挪到下一行" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let content = "moon_cosmic 排版字形按设备像素光栅化后放进图集再由显卡绘制"
  let full = text.layout(content, style).width()
  // 宽度够放下拉丁单词加十几个汉字：正确折行只需两行，
  // 只在空格处断开则会变成三行（单词独占一行，汉字再被硬拆）
  let wrapped = text.layout(content, style, wrap_width=full * 0.6)
  assert_eq(wrapped.line_count(), 2)
  assert_true(wrapped.width() <= full * 0.6)
}

///|
test "拉丁单词能留在行尾时，全角左括号和括号里的文字一起换行" {
  let text = system_text()
  let style = @text.TextStyle::new(
    font_size=17.0,
    line_height=24.6,
    letter_spacing=-0.41,
  )
  let prefix = "Blocked TTL"
  let content = prefix + "（秒）"
  let width = text.layout(prefix, style).width() + 1.0
  let layout = text.layout(content, style, wrap_width=width)
  assert_eq(layout.line_count(), 2)
  assert_eq(layout.index_for_position(0.0, 30.0), prefix.length())
  assert_eq(text.layout(content, style).line_count(), 1)
}

///|
test "单词比整行还宽时在字形之间断开" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let layout = text.layout(
    "Supercalifragilisticexpialidocious",
    style,
    wrap_width=60.0,
  )
  assert_true(layout.line_count() >= 3)
  assert_true(layout.width() <= 60.0)
}

///|
test "排版缓存：同帧和下一帧复用结果，连续两帧没用到就丢弃" {
  let text = system_text()
  let style = @text.TextStyle::new()
  let first = text.layout("缓存 cache", style)
  assert_true(physical_equal(text.layout("缓存 cache", style), first))
  // 样式不同不能复用
  assert_false(
    physical_equal(
      text.layout("缓存 cache", @text.TextStyle::new(weight=700)),
      first,
    ),
  )
  text.finish_frame()
  assert_true(physical_equal(text.layout("缓存 cache", style), first))
  text.finish_frame()
  text.finish_frame()
  assert_false(physical_equal(text.layout("缓存 cache", style), first))
}

///|
test "排版缓存：沿用上一帧的使用记录时，没重新排版的结果也留在缓存里" {
  let text = system_text()
  let style = @text.TextStyle::new()
  let mark = text.usage_mark()
  let kept = text.layout("留下 kept", style, wrap_width=80.0)
  let usage = text.usage_since(mark)
  let dropped = text.layout("丢弃 dropped", style)
  for _ in 0..<5 {
    text.finish_frame()
    text.retain_usage(usage)
  }
  assert_true(
    physical_equal(text.layout("留下 kept", style, wrap_width=80.0), kept),
  )
  assert_false(physical_equal(text.layout("丢弃 dropped", style), dropped))
}

///|
test "同一字形只光栅化一次：重复绘制不再写图集" {
  let text = system_text()
  let atlas = @scene.Atlas::new(page_size=256)
  let scene = @scene.Scene::new()
  let layout = text.layout("aaa 中中", @text.TextStyle::new(font_size=16.0))
  text.paint(layout, scene, atlas, 0.0, 0.0, 1.0, @scene.rgb(0))
  let version = atlas.page_version(0)
  // 空格没有像素，不生成精灵
  assert_eq(scene.sprites().length(), 5)
  text.paint(layout, scene, atlas, 0.0, 40.0, 1.0, @scene.rgb(0))
  assert_eq(atlas.page_version(0), version)
  assert_eq(scene.sprites().length(), 10)
  // 同一排版画到另一张空图集时，原图集的坐标不可复用。
  let other = @scene.Atlas::new(page_size=256)
  let second = @scene.Scene::new()
  text.paint(layout, second, other, 0.0, 0.0, 1.0, @scene.rgb(0))
  assert_eq(other.page_pixels(0), atlas.page_pixels(0))
  assert_eq(second.sprites(), scene.sprites()[:5])
  // 同一应用的窗口交替重绘，切回来不能重复占用图集空间。
  text.paint(layout, scene, atlas, 0.0, 0.0, 1.0, @scene.rgb(0))
  assert_eq(atlas.page_version(0), version)
  assert_eq(scene.sprites()[10:], second.sprites())
}

///|
test "光标位置：偏移越大 x 越大，点回同一位置得到同一偏移" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let content = "ab汉字👍🏽c"
  let layout = text.layout(content, style)
  assert_eq(layout.position_for_index(0), (0.0, 0.0))
  let mut previous : Float = 0.0
  // 字形边界：a b 汉 字 👍🏽（两个代理对）c
  for index in [1, 2, 3, 4, 8, 9] {
    let (x, y) = layout.position_for_index(index)
    assert_true(x > previous)
    assert_eq(y, 0.0)
    // 点在光标位置右边一点，落回同一偏移
    assert_eq(layout.index_for_position(x + 0.5, 10.0), index)
    previous = x
  }
  assert_eq(layout.position_for_index(content.length()).0, layout.width())
  // 超出两端时取最近的端点
  assert_eq(layout.index_for_position(-10.0, 10.0), 0)
  assert_eq(layout.index_for_position(1000.0, 10.0), content.length())
}

///|
test "光标位置：换行符后的偏移在下一行行首，按 y 选行" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let layout = text.layout("abc\nde", style)
  assert_eq(layout.position_for_index(4), (0.0, 20.0))
  assert_eq(layout.position_for_index(6).1, 20.0)
  assert_eq(layout.index_for_position(1000.0, 5.0), 3)
  assert_eq(layout.index_for_position(1000.0, 25.0), 6)
  assert_eq(layout.index_for_position(-1.0, 25.0), 4)
}

///|
test "彩色 emoji：字体在第一次遇到 emoji 时才加载，emoji 画成彩色精灵、文字仍是单色精灵" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=20.0, line_height=24.0)
  text.layout("没有表情 plain", style) |> ignore
  let fonts_before = text.font_count()
  text.layout("好 plain", style) |> ignore
  assert_eq(text.font_count(), fonts_before)
  let layout = text.layout("好👍", style)
  assert_true(text.font_count() > fonts_before)
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  text.paint(layout, scene, atlas, 0.0, 0.0, 2.0, @scene.rgb(0x000000U))
  assert_eq(scene.sprites().length(), 1)
  assert_eq(scene.polychrome_sprites().length(), 1)
  assert_eq(atlas.page_count(), 1)
  assert_eq(atlas.color_page_count(), 1)
  // 有些系统的彩色字体只有压缩位图。确认图集里确实有彩色像素，排除空白或单色遮罩。
  let tile = scene.polychrome_sprites()[0].tile
  let pixels = atlas.color_page_pixels(tile.page)
  let mut has_color = false
  for y in tile.y..<(tile.y + tile.height) {
    for x in tile.x..<(tile.x + tile.width) {
      let i = (y * atlas.page_size() + x) * 4
      if pixels[i + 3] != 0 && pixels[i] != pixels[i + 2] {
        has_color = true
        break
      }
    }
    if has_color {
      break
    }
  }
  assert_true(has_color)
  // emoji 和汉字差不多高，按设备像素光栅化
  let emoji = scene.polychrome_sprites()[0].bounds
  assert_true(emoji.height >= 30.0 && emoji.height <= 50.0)
  // 和同一行的汉字上下对齐：竖直中心相差不到 8 个设备像素
  let han = scene.sprites()[0].bounds
  let center = (b : @scene.Bounds) => b.y + b.height / 2.0
  assert_true((center(emoji) - center(han)).abs() < 8.0)
}

///|
test "从右到左：希伯来文，逻辑起点在右边，点击位置和光标位置互逆" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let content = "שלום עולם"
  let layout = text.layout(content, style)
  assert_eq(layout.line_count(), 1)
  // 第一个字符在最右边，末尾在最左边，偏移越大 x 越小
  let (start_x, _) = layout.position_for_index(0)
  let (end_x, _) = layout.position_for_index(content.length())
  assert_true((start_x - layout.width()).abs() < 0.5)
  assert_true(end_x.abs() < 0.5)
  let mut prev = start_x + 1.0
  for i in 0..<=content.length() {
    let (x, _) = layout.position_for_index(i)
    assert_true(x < prev, msg="偏移 \{i}: \{x} 不小于 \{prev}")
    assert_eq(layout.index_for_position(x, 10.0), i)
    prev = x
  }
}

///|
test "从右到左：拉丁段落里嵌一段希伯来文，嵌入段内部反向" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let content = "abc שלום def"
  let layout = text.layout(content, style)
  let x = (i : Int32) => layout.position_for_index(i).0
  // 段落从左到右："abc" 在最左，"def" 在最右
  assert_true(x(0) < x(1))
  assert_true(x(9) < x(12))
  assert_true(x(3) < x(9))
  // 希伯来文 4..8 在中间，从右往左排
  assert_true(x(4) > x(5) && x(5) > x(6) && x(6) > x(7))
  assert_true(x(4) > x(3) && x(7) < x(9))
}

///|
test "从右到左：阿拉伯文折行后每行不超宽，各行贴容器右边缘" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let content = "مرحبا بالعالم هذا نص تجريبي طويل"
  let wrapped = text.layout(content, style, wrap_width=80.0)
  assert_true(wrapped.line_count() >= 3)
  assert_true(wrapped.width() <= 80.0)
  // 每行行首（逻辑起点）都在折行宽度处，即容器右边缘，而不是最宽一行的右边缘
  assert_true((wrapped.position_for_index(0).0 - 80.0).abs() < 0.5)
  let mut line_start = 0
  for i in 0..<content.length() {
    let (x, y) = wrapped.position_for_index(i)
    if y > wrapped.position_for_index(line_start).1 {
      line_start = i
      assert_true(
        (x - 80.0).abs() < 0.5,
        msg="第 \{i} 个字符所在行没贴右边缘: \{x}",
      )
    }
  }
}

///|
test "下划线在基线下方、删除线在基线上方，宽度覆盖整段文字，没有装饰时不画" {
  let text = system_text()
  let paint = (style : @text.TextStyle) => {
    let layout = text.layout("Underline 下划线", style)
    let scene = @scene.Scene::new()
    text.paint(
      layout,
      scene,
      @scene.Atlas::new(),
      0.0,
      0.0,
      2.0,
      @scene.rgb(0x123456U),
    )
    (layout, scene)
  }
  let (_, plain) = paint(@text.TextStyle::new(font_size=20.0, line_height=24.0))
  assert_eq(plain.quads().length(), 0)
  let (layout, underlined) = paint(
    @text.TextStyle::new(font_size=20.0, line_height=24.0, underline=true),
  )
  let (_, struck) = paint(
    @text.TextStyle::new(font_size=20.0, line_height=24.0, strikethrough=true),
  )
  let under = underlined.quads()[0]
  let strike = struck.quads()[0]
  assert_eq(underlined.quads().length(), 1)
  assert_eq(under.background, Solid(@scene.rgb(0x123456U)))
  // 设备像素：宽度等于文字宽度，粗细至少 1 像素且竖直方向对齐像素
  assert_true((under.bounds.width - layout.width() * 2.0).abs() < 1.0)
  assert_true(under.bounds.height >= 1.0 && under.bounds.height <= 6.0)
  assert_eq(under.bounds.y, under.bounds.y.round())
  // 行高 24、字号 20：基线大约在 2 * 19 设备像素处；下划线在其下，删除线在其上，
  // 都在行框以内
  let glyph_bottom = underlined.sprites()[0].bounds.bottom()
  assert_true(under.bounds.y >= glyph_bottom - 2.0)
  assert_true(under.bounds.bottom() <= 48.0)
  assert_true(strike.bounds.y < glyph_bottom - 6.0 && strike.bounds.y > 0.0)
}

///|
test "单行截短：放得下原样返回；放不下截到字形簇边界再加省略号，截断处的空格去掉；多行只取第一行" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let width = (s : String) => text.layout(s, style).width()
  let full = text.layout("hello world", style)
  assert_true(physical_equal(text.layout_truncated("hello world", style), full))
  assert_true(
    physical_equal(
      text.layout_truncated(
        "hello world",
        style,
        max_width=width("hello world"),
      ),
      full,
    ),
  )
  // 空格放得下、w 放不下：截在空格后，再把空格去掉
  let cut = text.layout_truncated(
    "hello world",
    style,
    max_width=width("hello …") + 1.0,
  )
  assert_true(physical_equal(cut, text.layout("hello…", style)))
  assert_true(cut.width() <= width("hello …") + 1.0)
  let cjk = text.layout_truncated(
    "第一行很长的标题",
    style,
    max_width=width("第一行…") + 1.0,
  )
  assert_true(physical_equal(cjk, text.layout("第一行…", style)))
  // 不止一行时总带省略号，只排一行
  let lines = text.layout_truncated(
    "第一行\n第二行",
    style,
    max_width=500.0,
  )
  assert_true(physical_equal(lines, text.layout("第一行…", style)))
  assert_eq(lines.line_count(), 1)
  // 一个字都放不下时只剩省略号
  assert_true(
    physical_equal(
      text.layout_truncated("hello", style, max_width=0.0),
      text.layout("…", style),
    ),
  )
}

///|
test "富文本单行截短：分段跟着截掉，省略号用整段的样式" {
  let text = system_text()
  let style = @text.TextStyle::new(font_size=14.0, line_height=20.0)
  let bold = { ..style, weight: 700, }
  let runs : Array[@text.TextRun] = [
    { len: 6, style: bold, },
    { len: 5, style, },
  ]
  let width = (s : String) => text.layout(s, style).width()
  let cut = text.layout_truncated(
    "hello world",
    style,
    max_width=width("hello …") + 1.0,
    runs~,
  )
  assert_true(
    physical_equal(
      cut,
      text.layout("hello…", style, runs=[{ len: 5, style: bold, }]),
    ),
  )
  // 放得下时和不截短的富文本排版是同一个
  assert_true(
    physical_equal(
      text.layout_truncated("hello world", style, max_width=500.0, runs~),
      text.layout("hello world", style, runs~),
    ),
  )
}

///|
test "emoji 字体：真正的 emoji 或带 U+FE0F 时才加载" {
  let text = system_text()
  let style = @text.TextStyle::new()
  let base = text.font_count()
  text.layout("完成 😀", style) |> ignore
  assert_true(text.font_count() > base)
  let other = system_text()
  other.layout("❤\u{FE0F}", style) |> ignore
  assert_true(other.font_count() > base)
}

///|
test "折行宽度变化：单行放得下时复用排版，放不下或从右到左时重新折行" {
  let style = @text.TextStyle::new()
  let text = system_text()
  let content = "one line of text"
  let wide = text.layout(content, style, wrap_width=400.0)
  assert_eq(wide.line_count(), 1)
  // 收窄但仍放得下：结果和换了一个全新的文本系统直接按这个宽度排的一样
  let narrower = text.layout(content, style, wrap_width=200.0)
  let fresh = system_text().layout(content, style, wrap_width=200.0)
  assert_eq(narrower.line_count(), 1)
  assert_eq(narrower.width(), fresh.width())
  assert_eq(
    narrower.position_for_index(content.length()),
    fresh.position_for_index(content.length()),
  )
  // 放不下了：必须折行，不能沿用单行结果
  let narrow = text.layout(content, style, wrap_width=60.0)
  assert_true(narrow.line_count() > 1)
  assert_eq(
    narrow.line_count(),
    system_text().layout(content, style, wrap_width=60.0).line_count(),
  )
  // 从右到左的行贴容器右边缘，位置随宽度变，每个宽度都要重排
  let hebrew = "שלום עולם"
  let rtl_wide = text.layout(hebrew, style, wrap_width=300.0)
  let rtl_narrow = text.layout(hebrew, style, wrap_width=200.0)
  let fresh_rtl = system_text().layout(hebrew, style, wrap_width=200.0)
  assert_eq(rtl_wide.line_count(), 1)
  assert_eq(rtl_narrow.position_for_index(0), fresh_rtl.position_for_index(0))
}

///|
test "先按自然宽度测量再折行与直接折行的字形位置一致" {
  let style = @text.TextStyle::new()
  let warm = system_text()
  let direct = system_text()
  for
    content in [
      "office  ", "订单 123\t元", "abc אבג 12", "简单\n第二行", "e\u{301}  fi",
    ] {
    let natural = warm.layout(content, style)
    for w in [natural.width() + 50.0, natural.width(), natural.width() / 2.0] {
      let actual = warm.layout(content, style, wrap_width=w)
      let expected = direct.layout(content, style, wrap_width=w)
      assert_eq(actual.line_count(), expected.line_count())
      assert_eq(actual.width(), expected.width())
      for i in 0..<=content.length() {
        assert_eq(actual.position_for_index(i), expected.position_for_index(i))
      }
    }
  }
}
