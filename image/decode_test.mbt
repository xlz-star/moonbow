///|
/// 把非预乘 RGBA8 像素编码成 `format` 格式（用 moonimage，只在测试里用）。
fn encode(
  width : Int32,
  height : Int32,
  pixels : Bytes,
  format~ : @moonimage.Format = Png,
) -> Bytes {
  let image = @moonimage.Image::of(width, height, Rgba8, pixels) catch {
    _ => abort("构造图片失败")
  }
  @moonimage.encode(image, format) catch {
    e => abort("编码失败：\{e}")
  }
}

///|
fn png(width : Int32, height : Int32, pixels : Array[Int32]) -> Bytes {
  encode(width, height, Bytes::from_array(pixels.map(v => v.to_byte())))
}

///|
fn rgba_at(
  level : Bytes,
  width : Int32,
  x : Int32,
  y : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let i = (y * width + x) * 4
  (
    level[i].to_int(),
    level[i + 1].to_int(),
    level[i + 2].to_int(),
    level[i + 3].to_int(),
  )
}

///|
fn error_reason(f : () -> Unit raise @image.ImageError) -> String {
  try {
    f()
    ""
  } catch {
    @image.ImageError(reason~) => reason
  }
}

///|
/// 4x3 的不透明测试图：左两列红、右两列蓝，最下一行白。
fn sample_pixels() -> Bytes {
  Bytes::makei(4 * 3 * 4, i => {
    let p = i / 4
    let (x, y) = (p % 4, p / 4)
    let color = if y == 2 {
      [255, 255, 255, 255]
    } else if x < 2 {
      [255, 0, 0, 255]
    } else {
      [0, 0, 255, 255]
    }
    color[i % 4].to_byte()
  })
}

///|
test "解码 PNG：第 0 层是预乘像素，mip 链逐层减半到 1x1" {
  // 4x2：左上半透明红（alpha 128），其余不透明蓝
  let pixels = []
  for i in 0..<8 {
    if i == 0 {
      pixels.push_iter([255, 0, 0, 128].iter())
    } else {
      pixels.push_iter([0, 0, 255, 255].iter())
    }
  }
  let image = @image.decode(png(4, 2, pixels)[:])
  assert_eq((image.width, image.height), (4, 2))
  assert_eq(image.levels.length(), 3)
  assert_eq(image.levels[0].length(), 4 * 2 * 4)
  assert_eq(image.levels[1].length(), 2 * 1 * 4)
  assert_eq(image.levels[2].length(), 4)
  assert_eq(rgba_at(image.levels[0], 4, 0, 0), (128, 0, 0, 128))
  assert_eq(rgba_at(image.levels[0], 4, 3, 1), (0, 0, 255, 255))
}

///|
test "解码 BMP、GIF、WebP（无损）得到原像素，JPEG 的颜色换算正确" {
  let pixels = sample_pixels()
  for format in [@moonimage.Format::Bmp, Gif, Webp] {
    let image = @image.decode(encode(4, 3, pixels, format~)[:])
    assert_eq((image.width, image.height), (4, 3))
    assert_eq(image.levels[0], pixels, msg="\{format}")
  }
  // JPEG 有损且颜色二次采样，用一块纯色检查 YCbCr 到 RGB 的换算
  let orange = Bytes::makei(16 * 16 * 4, i => {
    [200, 120, 40, 255][i % 4].to_byte()
  })
  let jpeg = @image.decode(encode(16, 16, orange, format=Jpeg)[:])
  assert_eq((jpeg.width, jpeg.height), (16, 16))
  for i in 0..<orange.length() {
    let diff = (jpeg.levels[0][i].to_int() - orange[i].to_int()).abs()
    assert_true(diff <= 8, msg="第 \{i} 字节差 \{diff}")
  }
}

///|
test "缩小时在预乘空间平均：不透明红与全透明像素混成半透明红，而不是暗红" {
  let image = @image.from_rgba(
    2,
    1,
    Bytes::from_array([255, 0, 0, 255, 0, 0, 0, 0].map(v => v.to_byte())),
  )
  let (r, g, b, a) = rgba_at(image.levels[1], 1, 0, 0)
  assert_eq((g, b), (0, 0))
  assert_true((a - 128).abs() <= 1)
  // 还原成非预乘后仍是纯红
  assert_true((r * 255 / a - 255).abs() <= 2)
}

///|
test "超过尺寸上限的图片从第一个不超限的层开始，保持宽高比" {
  let image = @image.from_rgba(
    10,
    6,
    Bytes::make(10 * 6 * 4, b'\xFF'),
    max_size=4,
  )
  // 10x6 → 5x3 → 2x1
  assert_eq((image.width, image.height), (2, 1))
  assert_eq(image.levels.length(), 2)
  let (_, _, _, a) = rgba_at(image.levels[0], 2, 1, 0)
  assert_eq(a, 255)
}

///|
test "报错：不是图片、像素数与尺寸不符、图片头里的尺寸超过上限" {
  let not_image = error_reason(() => {
    @image.decode(b"definitely not an image"[:]) |> ignore
  })
  assert_true(not_image != "")
  let mismatch = error_reason(() => {
    @image.from_rgba(2, 2, Bytes::make(4, b'\x00')) |> ignore
  })
  assert_eq(mismatch, "像素数据与尺寸不符：2x2")
  // 一边 20000 像素：按图片头拒绝，不分配像素内存
  let wide = encode(20000, 1, Bytes::make(20000 * 4, b'\xFF'))
  assert_eq(
    error_reason(() => @image.decode(wide[:]) |> ignore),
    "图片太大：20000x1",
  )
}

///|
fn take_next(executor : @background.Executor) -> @scene.ImageData raise {
  guard executor.wait_next() is Some((_, job)) else {
    fail("没有交回任务")
  }
  @image.take(job)
}

///|
test "后台任务：数据和文件解出的图片与同步解码相同，文件读不了时带路径" {
  let bytes = png(3, 2, [
    255, 0, 0, 255, 0, 255, 0, 128, 0, 0, 255, 0, 10, 20, 30, 255, 40, 50, 60, 200,
    70, 80, 90, 100,
  ])
  let expected = @image.decode(bytes[:])
  let executor = @background.Executor::new()
  executor.spawn(@image.decode_job(bytes[:])) |> ignore
  assert_eq(take_next(executor), expected)
  let path = "gpui_mbt_图片_job_test.png"
  @fs.write_bytes_to_file(path, bytes)
  executor.spawn(@image.decode_file_job(path)) |> ignore
  assert_eq(take_next(executor), expected)
  @fs.remove_file(path)
  executor.spawn(@image.decode_file_job(path)) |> ignore
  guard executor.wait_next() is Some((_, job)) else {
    fail("没有交回任务")
  }
  let reason = error_reason(() => @image.take(job) |> ignore)
  assert_true(reason.contains(path), msg=reason)
}

///|
test "压力：多个工作线程同时解码，每张图都和同步解码的结果相同" {
  let sources = Array::makei(48, i => {
    let width = 17 + i
    let height = 9 + i % 7
    let pixels = Bytes::makei(width * height * 4, k => {
      ((k * 31 + i * 7) % 251).to_byte()
    })
    encode(width, height, pixels)
  })
  let expected = sources.map(bytes => @image.decode(bytes[:]))
  let executor = @background.Executor::new()
  let index : Map[@background.TaskId, Int32] = Map([])
  for i, bytes in sources {
    index.set(executor.spawn(@image.decode_job(bytes[:])), i)
  }
  let mut received = 0
  while executor.wait_next() is Some((id, job)) {
    guard index.get(id) is Some(i) else { fail("未知任务") }
    assert_eq(@image.take(job), expected[i])
    received += 1
  }
  assert_eq(received, sources.length())
}

///|
test "按目标解码：停在仍不小于显示尺寸的最后一层，像素和整张解码的那一层相同，记得原图尺寸" {
  let pixels = Bytes::makei(200 * 100 * 4, i => (i * 37 % 253).to_byte())
  let bytes = encode(200, 100, pixels)
  let full = @image.decode(bytes[:])
  let cases : Array[(@image.Target, Int32)] = [
    ({ width: 200.0, height: 100.0, cover: false, }, 0),
    ({ width: 100.0, height: 100.0, cover: false, }, 1),
    ({ width: 101.0, height: 100.0, cover: false, }, 0),
    ({ width: 60.0, height: 60.0, cover: true, }, 0),
    ({ width: 50.0, height: 50.0, cover: true, }, 1),
    // 一边给 0：只按另一边算
    ({ width: 25.0, height: 0.0, cover: true, }, 3),
    ({ width: 0.0, height: 25.0, cover: true, }, 2),
    ({ width: 1000.0, height: 1000.0, cover: false, }, 0),
    ({ width: 0.5, height: 0.5, cover: false, }, 7),
  ]
  for item in cases {
    let (target, level) = item
    assert_eq(target.level(200, 100), level, msg="\{target.width}")
    let job = @image.decode_job(bytes[:], target~)
    job.run_now()
    assert_eq(@image.source_size(job), (200, 100))
    let image = @image.take(job)
    assert_eq((image.width, image.height), @scene.mip_size(200, 100, level))
    assert_eq(image.levels, full.levels[level:].to_owned())
  }
}

///|
test "按目标解码：C 和 MoonBit 选的层一致" {
  for size in [(1, 1), (1, 300), (333, 77), (1023, 511), (640, 641)] {
    let (width, height) = size
    let bytes = encode(width, height, Bytes::make(width * height * 4, b'\xFF'))
    for i in 0..<24 {
      let target : @image.Target = {
        width: Float::from_int(i * 53 % 700),
        height: Float::from_int((i * 91 + 7) % 500),
        cover: i % 2 == 0,
      }
      let job = @image.decode_job(bytes[:], target~)
      job.run_now()
      let image = @image.take(job)
      assert_eq(
        (image.width, image.height),
        @scene.mip_size(width, height, target.level(width, height)),
        msg="\{width}x\{height} 第 \{i} 个目标",
      )
    }
  }
}
