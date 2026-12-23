///|
/// 宿主字形（Moonbow 补丁）：缺字的字素簇整簇换成一个字形，前进宽度用提供者的值，
/// 光标和点击不会落进簇内部。
test "external glyphs replace a whole missing grapheme cluster" {
  let asked : Array[String] = []
  let font_system = @moon_cosmic.FontSystem::new().load_font_data(
    test_font_inter_regular_ttf(),
  )
  font_system.set_external_glyphs((cluster, weight, italic) => {
    asked.push("\{cluster} \{weight} \{italic}")
    Some({ font_id: -1, glyph_id: 7, advance: 1.0, })
  })
  // a、由零宽连接符拼成的一家三口（8 个 UTF-16 码元）、b
  let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
  let buffer = @moon_cosmic.Buffer::new(@moon_cosmic.Metrics::new(20.0F, 24.0F))
    .set_text(
      "a" + family + "b",
      @moon_cosmic.AttrsList::new(
        @moon_cosmic.Attrs::new().family(Name("Inter")),
      ),
      Advanced,
    )
    .set_size(Some(1000.0F), None)
    .layout_all_with_font_system(font_system)
  assert_eq(asked, ["\{family} 400 false"])
  let run = buffer.layout_runs().collect()[0]
  assert_eq(run.glyphs.map(g => (g.start, g.end)), [(0, 1), (1, 9), (9, 10)])
  assert_eq(run.glyphs.map(g => g.font_id < 0), [false, true, false])
  let cluster = run.glyphs[1]
  assert_true((cluster.w - 20.0F).abs() < 0.01F)
  assert_true((run.glyphs[2].x - cluster.x - 20.0F).abs() < 0.01F)
  let y = run.line_top + run.line_height / 2.0F
  assert_eq(buffer.hit(cluster.x + 4.0F, y).map(c => c.index), Some(1))
  assert_eq(buffer.hit(cluster.x + 16.0F, y).map(c => c.index), Some(9))
}

///|
/// 宿主逐簇画字，阿拉伯字母要带上零宽连接符才能画出连写形；`لا` 合成一簇。
test "external glyphs ask for joined Arabic forms" {
  let asked : Array[String] = []
  let font_system = @moon_cosmic.FontSystem::new().load_font_data(
    test_font_inter_regular_ttf(),
  )
  font_system.set_external_glyphs((cluster, _, _) => {
    asked.push(cluster)
    Some({ font_id: -1, glyph_id: asked.length(), advance: 0.5, })
  })
  // سلام：sin、lam、alef、mim
  let buffer = @moon_cosmic.Buffer::new(@moon_cosmic.Metrics::new(20.0F, 24.0F))
    .set_text(
      "\u{0633}\u{0644}\u{0627}\u{0645}",
      @moon_cosmic.AttrsList::new(
        @moon_cosmic.Attrs::new().family(Name("Inter")),
      ),
      Advanced,
    )
    .set_size(Some(1000.0F), None)
    .layout_all_with_font_system(font_system)
  asked.sort()
  let expected = ["\u{0633}\u{200D}", "\u{200D}\u{0644}\u{0627}", "\u{0645}"]
  expected.sort()
  assert_eq(asked, expected)
  let ranges = buffer.layout_runs().collect()[0].glyphs.map(g => {
    (g.start, g.end)
  })
  ranges.sort()
  assert_eq(ranges, [(0, 1), (1, 3), (3, 4)])
}
