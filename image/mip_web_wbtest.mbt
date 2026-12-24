///|
fn rgba(r : Int32, g : Int32, b : Int32, a : Int32) -> Bytes {
  [r.to_byte(), g.to_byte(), b.to_byte(), a.to_byte()]
}

///|
test "预乘按四舍五入，不透明像素不变；mip 链每层宽高减半到 1x1" {
  let pixels = Bytes::from_array(
    [
      rgba(255, 128, 0, 128),
      rgba(10, 20, 30, 255),
      rgba(200, 100, 50, 0),
      rgba(255, 255, 255, 1),
    ]
    .map(b => b.to_array())
    .flatten(),
  )
  let image = build_levels(pixels, 2, 2, 4096)
  assert_eq((image.width, image.height), (2, 2))
  assert_eq(image.levels.length(), 2)
  // 255*128/255 = 128, 128*128/255 = 64.25 -> 64
  assert_eq(image.levels[0][0:4].to_owned(), rgba(128, 64, 0, 128))
  assert_eq(image.levels[0][4:8].to_owned(), rgba(10, 20, 30, 255))
  assert_eq(image.levels[0][8:12].to_owned(), rgba(0, 0, 0, 0))
  assert_eq(image.levels[0][12:16].to_owned(), rgba(1, 1, 1, 1))
  // 2x2 平均：(128+10+0+1+2)/4 向上取整
  assert_eq(image.levels[1].length(), 4)
  assert_eq(image.levels[1][0].to_int(), (128 + 10 + 0 + 1 + 2) / 4)
}

///|
test "超过上限的图片先逐级减半，奇数边和单行单列沿另一方向减半" {
  let pixels = Bytes::makei(8 * 3 * 4, i => if i % 4 == 3 { 255 } else { 0x40 })
  let image = build_levels(pixels, 8, 3, 4)
  assert_eq((image.width, image.height), (4, 1))
  assert_eq(image.levels.length(), 3)
  assert_eq(image.levels[0].length(), 4 * 1 * 4)
  assert_eq(image.levels[1].length(), 2 * 1 * 4)
  assert_eq(image.levels[2].length(), 1 * 1 * 4)
  assert_eq(image.levels[2][0].to_int(), 0x40)
}

///|
test "按目标减半：和 `max_size` 取更小的那个" {
  let pixels = Bytes::make(64 * 32 * 4, b'\xFF')
  let target : Target = { width: 20.0, height: 20.0, cover: false, }
  let image = build_levels(pixels, 64, 32, 4096, target~)
  assert_eq((image.width, image.height), (32, 16))
  assert_eq(image.levels.length(), 6)
  let image = build_levels(pixels, 64, 32, 8, target~)
  assert_eq((image.width, image.height), (8, 4))
}
