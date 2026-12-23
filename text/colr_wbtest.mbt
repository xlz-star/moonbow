// COLR v1 彩色字形的像素测试。字体见 scripts/gen_colr_test_font.py：20 像素字号下整个
// em 方框正好是 20×20 个设备像素，底边在基线上。

///|
/// 画第 `glyph` 个字形，返回图块和取像素的函数（图块左上角为原点，非预乘 RGBA）。
fn colr_draw(
  glyph : Int32,
) -> (GlyphTile, (Int32, Int32) -> (Int32, Int32, Int32, Int32)) raise {
  let text = TextSystem::new()
  text.load_font(colr_test_font)
  let id = text.font_system.fonts()[0].id()
  let (key, _, _) = @cosmic.CacheKey::new(id, glyph, 20.0, (0.0, 0.0), 400, 0U)
  let atlas = @scene.Atlas::new(page_size=64)
  guard text.rasterize_tile(atlas, key) is Some(tile) else {
    fail("第 \{glyph} 个字形没有画出来")
  }
  let pixels = atlas.color_page_pixels(tile.tile.page)
  let at = (x : Int32, y : Int32) => {
    let i = ((tile.tile.y + y) * 64 + tile.tile.x + x) * 4
    (
      pixels[i].to_int(),
      pixels[i + 1].to_int(),
      pixels[i + 2].to_int(),
      pixels[i + 3].to_int(),
    )
  }
  (tile, at)
}

///|
fn colr_near(
  actual : (Int32, Int32, Int32, Int32),
  expected : (Int32, Int32, Int32, Int32),
) -> Bool {
  (actual.0 - expected.0).abs() <= 2 &&
  (actual.1 - expected.1).abs() <= 2 &&
  (actual.2 - expected.2).abs() <= 2 &&
  (actual.3 - expected.3).abs() <= 2
}

///|
test "COLR v1：图层依次叠加，图块位置从基线量起" {
  let (tile, at) = colr_draw(3)
  assert_true(tile.color)
  assert_eq((tile.left, tile.top), (0, 20))
  assert_eq((tile.tile.width, tile.tile.height), (20, 20))
  assert_true(colr_near(at(15, 10), (255, 0, 0, 255)))
  assert_true(colr_near(at(5, 10), (128, 0, 128, 255)))
}

///|
test "COLR v1：线性、径向、扫描渐变" {
  let (_, linear) = colr_draw(4)
  assert_true(colr_near(linear(0, 10), (249, 0, 6, 255)))
  assert_true(colr_near(linear(14, 3), (70, 0, 185, 255)))
  let (_, radial) = colr_draw(5)
  // 离中心 0.71、5.52 像素；角上超出半径，用最后一个颜色
  assert_true(colr_near(radial(10, 10), (237, 0, 18, 255)))
  assert_true(colr_near(radial(15, 10), (114, 0, 141, 255)))
  assert_true(colr_near(radial(0, 0), (0, 0, 255, 255)))
  // 从右边开始逆时针：右边的上侧是起点，上、左、下依次四分之一圈，右边的下侧是终点
  let (_, sweep) = colr_draw(6)
  assert_true(colr_near(sweep(19, 9), (253, 0, 2, 255)))
  assert_true(colr_near(sweep(10, 0), (193, 0, 62, 255)))
  assert_true(colr_near(sweep(0, 9), (130, 0, 125, 255)))
  assert_true(colr_near(sweep(10, 19), (62, 0, 193, 255)))
  assert_true(colr_near(sweep(19, 10), (2, 0, 253, 255)))
}

///|
test "COLR v1：平移和 SRC_IN 合成，只在两层重叠处留下上层的颜色" {
  let (tile, at) = colr_draw(7)
  // 下层在 x 4–14、y -24–-4，上层在 x 0–20、y -20–0
  assert_eq((tile.left, tile.top), (0, 24))
  assert_eq((tile.tile.width, tile.tile.height), (20, 24))
  assert_true(colr_near(at(8, 10), (0, 255, 0, 255)))
  for outside in [(8, 1), (2, 10), (16, 10), (8, 22)] {
    assert_eq(at(outside.0, outside.1).3, 0)
  }
}

///|
test "COLR v1：不带彩色图层的字形仍按普通轮廓画" {
  let text = TextSystem::new()
  text.load_font(colr_test_font)
  let id = text.font_system.fonts()[0].id()
  let (key, _, _) = @cosmic.CacheKey::new(id, 1, 20.0, (0.0, 0.0), 400, 0U)
  let tile = text.rasterize_tile(@scene.Atlas::new(page_size=64), key)
  assert_true(tile is Some({ color: false, .. }))
}

///|
test "变体选择符：字体没有映射时不占位置，不隔开键帽的连字" {
  let text = TextSystem::new()
  text.load_font(colr_test_font)
  let style = TextStyle::new(font_size=20.0, line_height=24.0)
  let draw = (content : String) => {
    let scene = @scene.Scene::new()
    let atlas = @scene.Atlas::new()
    let black = @scene.rgb(0x000000U)
    text.paint(text.layout(content, style), scene, atlas, 0.0, 0.0, 1.0, black)
    (scene.sprites().length(), scene.polychrome_sprites().length())
  }
  assert_eq(draw("1\u{20E3}"), (0, 1))
  assert_eq(draw("1\u{FE0F}\u{20E3}"), (0, 1))
  // 光标停在末尾的位置就是整行的宽度：多一个缺字方框会多出 20 像素
  for content in ["1\u{FE0E}", "1\u{FE0F}"] {
    let layout = text.layout(content, style)
    assert_eq(layout.position_for_index(content.length()).0, 20.0)
  }
}
