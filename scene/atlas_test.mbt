///|
fn solid(width : Int32, height : Int32, value : Byte) -> Bytes {
  Bytes::make(width * height, value)
}

///|
test "图块互不重叠且留出间隙，高度相近的图块共用一行货架" {
  let atlas = @scene.Atlas::new(page_size=64)
  let a = atlas.insert(10, 8, solid(10, 8, b'\x01')).unwrap()
  let b = atlas.insert(12, 7, solid(12, 7, b'\x02')).unwrap()
  // 高度差太多，开新货架
  let c = atlas.insert(6, 20, solid(6, 20, b'\x03')).unwrap()
  assert_eq(a, { page: 0, x: 0, y: 0, width: 10, height: 8, })
  assert_eq(b, { page: 0, x: 11, y: 0, width: 12, height: 7, })
  assert_eq(c, { page: 0, x: 0, y: 9, width: 6, height: 20, })
}

///|
test "像素写到图块位置，页版本随写入递增" {
  let atlas = @scene.Atlas::new(page_size=16)
  let data = Bytes::makei(6, i => (i + 1).to_byte())
  let tile = atlas.insert(3, 2, data).unwrap()
  assert_eq(atlas.page_version(0), 1)
  let pixels = atlas.page_pixels(0)
  // 第 0 行 1 2 3，第 1 行 4 5 6，页宽 16
  assert_eq(pixels[tile.y * 16 + tile.x], b'\x01')
  assert_eq(pixels[tile.y * 16 + tile.x + 2], b'\x03')
  assert_eq(pixels[(tile.y + 1) * 16 + tile.x], b'\x04')
  assert_eq(pixels[(tile.y + 1) * 16 + tile.x + 3], b'\x00')
}

///|
test "页满后开新页；超过一页的图块和空图块被拒绝" {
  let atlas = @scene.Atlas::new(page_size=16)
  assert_true(
    atlas.insert(15, 15, solid(15, 15, b'\x01')) is Some({ page: 0, .. }),
  )
  assert_true(atlas.insert(4, 4, solid(4, 4, b'\x01')) is Some({ page: 1, .. }))
  assert_eq(atlas.page_count(), 2)
  assert_true(atlas.insert(16, 1, solid(16, 1, b'\x01')) is None)
  assert_true(atlas.insert(0, 4, b"") is None)
}

///|
test "不同图集页的精灵不合批" {
  let scene = @scene.Scene::new()
  let sprite = (page : Int32) => {
    @scene.MonochromeSprite::new(
      @scene.Bounds::new(0.0, 0.0, 4.0, 4.0),
      @scene.rgb(0),
      { page, x: 0, y: 0, width: 4, height: 4, },
    )
  }
  scene.insert_sprite(sprite(0))
  scene.insert_sprite(sprite(0))
  scene.insert_sprite(sprite(1))
  assert_eq(scene.batches().to_owned(), [
    { kind: MonochromeSprite(0), start: 0, len: 2, },
    { kind: MonochromeSprite(1), start: 2, len: 1, },
  ])
}

///|
test "图集彩色页：RGBA 图块按 4 字节像素写入，和单通道页各自编号" {
  let atlas = @scene.Atlas::new(page_size=8)
  let mono = atlas.insert(1, 1, b"\x7F"[:]).unwrap()
  let color = atlas
    .insert_color(2, 1, b"\x01\x02\x03\x04\x05\x06\x07\x08"[:])
    .unwrap()
  assert_eq(mono.page, 0)
  assert_eq(color.page, 0)
  assert_eq(atlas.page_count(), 1)
  assert_eq(atlas.color_page_count(), 1)
  let pixels = atlas.color_page_pixels(0)
  assert_eq(pixels.length(), 8 * 8 * 4)
  let at = (color.y * 8 + color.x) * 4
  assert_eq(pixels[at:at + 8].to_owned(), b"\x01\x02\x03\x04\x05\x06\x07\x08")
  assert_eq(atlas.color_page_version(0), 1)
}

///|
test "图集高度扩容后保留已有纹素、透明间隔和整页导出尺寸" {
  let atlas = @scene.Atlas::new(page_size=150)
  let first = atlas.insert(120, 63, solid(120, 63, b'\x12')).unwrap()
  let (initial, rows) = atlas.upload_pixels(first.page, color=false)
  assert_true(rows < 150)
  assert_eq(initial[63 * 150], b'\x00')
  assert_eq(atlas.page_pixels(0).length(), 150 * 150)
  let second = atlas.insert(120, 72, solid(120, 72, b'\x34')).unwrap()
  let (pixels, height) = atlas.upload_pixels(0, color=false)
  assert_eq(second.page, first.page)
  assert_true(height > second.y + second.height && height <= 150)
  assert_eq(pixels[:initial.length()].to_owned(), initial)
  assert_eq(pixels[second.y * 150], b'\x34')
  assert_eq(pixels[(second.y + second.height) * 150], b'\x00')
  let tile = atlas.insert_color(1, 149, solid(4, 149, b'\x7f')).unwrap()
  let (rgba, height) = atlas.upload_pixels(tile.page, color=true)
  assert_eq(height, 150)
  assert_eq(rgba[148 * 150 * 4 + 3], b'\x7f')
  assert_eq(rgba[149 * 150 * 4], b'\x00')
}

///|
/// 画一帧：只有 `page` 上的一个精灵。
fn frame_with(atlas : @scene.Atlas, page : Int32) -> Unit {
  let scene = @scene.Scene::new()
  scene.insert_sprite(
    @scene.MonochromeSprite::new(
      @scene.Bounds::new(0.0, 0.0, 4.0, 4.0),
      @scene.rgb(0),
      { page, x: 0, y: 0, width: 4, height: 4, },
    ),
  )
  atlas.use_scene(scene)
  atlas.finish_frame()
}

///|
test "可回收的页：不再显示后整页重用，正在显示的和字形的页不动" {
  let atlas = @scene.Atlas::new(page_size=16)
  let full = (value : Byte) => {
    atlas.insert_transient(15, 15, solid(15, 15, value)).unwrap()
  }
  let glyph = atlas.insert(15, 15, solid(15, 15, b'\x09')).unwrap()
  // 一直显示的一块，之后每帧换一块占满整页的内容
  let kept = full(b'\x08')
  let kept_id = atlas.page_id(kept.page)
  let mut last = full(b'\x01')
  let versions : Map[Int32, Int32] = Map([])
  for i in 0..<40 {
    assert_true(atlas.use_tile(kept, kept_id))
    frame_with(atlas, last.page)
    let previous = last
    last = full((i % 7 + 1).to_byte())
    // 上一帧画出来的那一页还没有被顶替
    assert_true(last.page != previous.page)
    // 渲染器只看版本号：同一个位置换了内容，版本号要变大
    let version = atlas.page_version(last.page)
    if versions.get(last.page) is Some(old) {
      assert_true(version > old)
    }
    versions.set(last.page, version)
  }
  assert_true(atlas.page_count() <= 5)
  assert_eq(atlas.page_id(kept.page), kept_id)
  assert_eq(atlas.page_pixels(kept.page)[0], b'\x08')
  assert_eq(atlas.page_pixels(glyph.page)[0], b'\x09')
  // 从不调用 `finish_frame` 的使用方，图块一直有效
  let still = @scene.Atlas::new(page_size=16)
  let first = still.insert_transient(15, 15, solid(15, 15, b'\x01')).unwrap()
  let id = still.page_id(first.page)
  for _ in 0..<10 {
    still.insert_transient(15, 15, solid(15, 15, b'\x02')) |> ignore
  }
  assert_true(still.use_tile(first, id))
}

///|
test "录制用到的页被重用之后还能找回，图元改指新的页" {
  let atlas = @scene.Atlas::new(page_size=16)
  let scene = @scene.Scene::new()
  let tiles = [b'\x11', b'\x22'].map(value => {
    atlas.insert_transient(15, 15, solid(15, 15, value)).unwrap()
  })
  for tile in tiles {
    scene.insert_sprite(
      @scene.MonochromeSprite::new(
        @scene.Bounds::new(0.0, 0.0, 15.0, 15.0),
        @scene.rgb(0),
        tile,
      ),
    )
  }
  scene.insert_path_sprite(
    @scene.PathSprite::new(
      @scene.Bounds::new(0.0, 0.0, 15.0, 15.0),
      @scene.Bounds::new(0.0, 0.0, 15.0, 15.0),
      Solid(@scene.rgb(0)),
      tiles[0],
    ),
  )
  let recording = scene.record_since(@scene.Scene::new().mark())
  let pages = atlas.recorded_pages(recording)
  assert_false(pages.is_empty())
  for i in 0..<12 {
    let tile = atlas.insert_transient(15, 15, solid(15, 15, b'\x33')).unwrap()
    frame_with(atlas, tile.page)
    ignore(i)
  }
  // 重放两次：第二次页已经在图集里，不再搬动
  for _ in 0..<2 {
    atlas.restore_pages(pages, recording)
    let replayed = @scene.Scene::new()
    replayed.replay(recording)
    let sprites = replayed.sprites()
    assert_eq(atlas.page_pixels(sprites[0].tile.page)[0], b'\x11')
    assert_eq(atlas.page_pixels(sprites[1].tile.page)[0], b'\x22')
    let path = replayed.path_sprites()[0].tile.page
    assert_eq(path, sprites[0].tile.page)
    assert_eq(replayed.batches().iter().map(b => b.kind).collect(), [
      @scene.PrimitiveKind::MonochromeSprite(sprites[0].tile.page),
      @scene.PrimitiveKind::MonochromeSprite(sprites[1].tile.page),
      @scene.PrimitiveKind::PathSprite(path),
    ])
    atlas.use_scene(replayed)
    atlas.finish_frame()
  }
  assert_true(atlas.page_count() <= 6)
}
