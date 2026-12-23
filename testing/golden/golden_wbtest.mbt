///|
test "包目录取自 SourceLoc 里的文件路径，不受运行时工作目录影响" {
  assert_eq(
    package_dir_of("testing/golden/golden_test.mbt:12:3-12:30@xlz-star/moonbow"),
    "testing/golden",
  )
  assert_eq(
    package_dir_of("examples/showcase/counter_wbtest.mbt:3:1-3:5@a/b"),
    "examples/showcase",
  )
  // 模块根目录下的文件
  assert_eq(package_dir_of("root_test.mbt:1:1-1:2@a/b"), ".")
  assert_eq(join(".", "__golden__"), "__golden__")
  assert_eq(join("a/b", "__golden__"), "a/b/__golden__")
  assert_eq(join("a/b", "/abs/dir"), "/abs/dir")
  assert_eq(join("a/", "x.png"), "a/x.png")
}

///|
test "UPDATE_GOLDENS：设置了且不是空、0、false 才重写基准图" {
  assert_false(update_requested(None))
  for value in ["", "0", "false", "FALSE"] {
    assert_false(update_requested(Some(value)))
  }
  for value in ["1", "true", "yes"] {
    assert_true(update_requested(Some(value)))
  }
}

///|
fn solid(
  width : Int32,
  height : Int32,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
) -> Pixels {
  {
    width,
    height,
    rgba: Bytes::makei(width * height * 4, i => {
      match i % 4 {
        0 => r.to_byte()
        1 => g.to_byte()
        2 => b.to_byte()
        _ => a.to_byte()
      }
    }),
  }
}

///|
test "compare：一致返回 None；差异图红色标出不同的像素，其余淡化" {
  let a = solid(4, 3, 10, 20, 30, 255)
  assert_true(compare(a, a) is None)
  // (1, 2) 处红通道差 7
  let b = {
    ..a,
    rgba: Bytes::makei(a.rgba.length(), i => {
      if i == (2 * 4 + 1) * 4 {
        (a.rgba[i].to_int() + 7).to_byte()
      } else {
        a.rgba[i]
      }
    }),
  }
  guard compare(a, b) is Some(difference) else { fail("应当不同") }
  assert_eq(difference.different, 1)
  assert_eq(difference.max_channel, 7)
  assert_eq(difference.region, (1, 2, 1, 1))
  let image = difference.image
  let red = (2 * 4 + 1) * 4
  assert_eq(
    (image.rgba[red], image.rgba[red + 1], image.rgba[red + 2]),
    (b'\xFF', b'\x00', b'\x00'),
  )
  // 其余像素是实际图淡化后的颜色（(c + 765) / 4），不是红色
  assert_eq(image.rgba[0].to_int(), (10 + 765) / 4)
  assert_eq(image.rgba[1].to_int(), (20 + 765) / 4)
  assert_eq(image.rgba[3], b'\xFF')
}

///|
test "compare：每个通道单独比较，alpha 也算，差等于容差不算不同" {
  let base = solid(2, 2, 100, 100, 100, 255)
  for channel in 0..<4 {
    let changed : Pixels = {
      ..base,
      rgba: Bytes::makei(base.rgba.length(), i => {
        if i == channel {
          (base.rgba[i].to_int() - 4).to_byte()
        } else {
          base.rgba[i]
        }
      }),
    }
    assert_true(compare(base, changed, tolerance=4) is None)
    guard compare(base, changed, tolerance=3) is Some(difference) else {
      fail("通道 \{channel} 差 4，容差 3 应当不同")
    }
    assert_eq((difference.different, difference.max_channel), (1, 4))
  }
}

///|
test "compare：尺寸不同时按两张图的并集比较，只在一张里有的像素都算不同" {
  let wide = solid(5, 2, 0, 0, 0, 255)
  let tall = solid(3, 4, 0, 0, 0, 255)
  guard compare(wide, tall) is Some(difference) else {
    fail("尺寸不同应当不一致")
  }
  // 并集 5x4 = 20 个像素，重叠的 3x2 = 6 个相同
  assert_eq((difference.width, difference.height), (5, 4))
  assert_eq(difference.different, 14)
  assert_eq(difference.max_channel, 0)
  assert_eq(difference.region, (0, 0, 5, 4))
  assert_eq(difference.image.rgba.length(), 5 * 4 * 4)
}
