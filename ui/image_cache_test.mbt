///|
/// 场景里第 `index` 张图片在图集里的像素尺寸。
fn texture_size(window : @ui.Window, index : Int32) -> (Int32, Int32) {
  guard window.atlas().image(window.scene().images()[index].image) is Some(data) else {
    abort("场景里的图片不在图集里")
  }
  (data.width, data.height)
}

///|
/// 场景里的图片都还在图集里，没有空白。
fn all_images_live(window : @ui.Window) -> Bool {
  window
  .scene()
  .images()
  .iter()
  .all(sprite => window.atlas().image(sprite.image) is Some(_))
}

///|
/// 等加载完再画一帧。
fn settle(
  app : @ui.App,
  window : @ui.Window,
  root : () -> @ui.Div,
  scale~ : Float = 1.0,
) -> Unit {
  window.draw(root().into_any(), 400.0, 300.0, scale)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, scale)
}

///|
/// 不透明像素连同 mipmap 的字节数。
fn mip_bytes(width : Int32, height : Int32) -> Int64 {
  let mut bytes = 4L
  let mut level = 0
  while @scene.mip_size(width, height, level) != (1, 1) {
    let (w, h) = @scene.mip_size(width, height, level)
    bytes += (w * h * 4).to_int64()
    level += 1
  }
  bytes
}

///|
test "图片：大图放进小框时按显示尺寸解码，原图尺寸不变" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let big = png_source("big", 1024, 512)
  settle(app, window, scale=2.0, () => @ui.div().child(@ui.img(big).size(50.0)))
  assert_eq(
    window.scene().images()[0].bounds,
    @scene.Bounds::new(0.0, 25.0, 100.0, 50.0),
  )
  // 要 100x50 设备像素：减半到 128x64 仍够，再减就不够了
  assert_eq(texture_size(window, 0), (128, 64))
  assert_eq(window.image_size(big), Some((1024, 512)))
  assert_eq(app.image_cache_bytes(), mip_bytes(128, 64))
  assert_eq(window.atlas().image_ids().length(), 1)
  assert_false(window.is_dirty())
}

///|
test "图片：各种摆放和给尺寸的方式下，布局按原图尺寸算，像素够显示又不多一倍" {
  let source_width = 640
  let source_height = 400
  let build : Array[((@ui.Img) -> @ui.Img, @scene.Bounds)] = [
    (
      i => i.size(60.0).object_fit(Fill),
      @scene.Bounds::new(0.0, 0.0, 60.0, 60.0),
    ),
    (i => i.size(80.0), @scene.Bounds::new(0.0, 15.0, 80.0, 50.0)),
    (
      i => i.size(50.0).object_fit(Cover),
      @scene.Bounds::new(-15.0, 0.0, 80.0, 50.0),
    ),
    (
      i => i.size(80.0).object_fit(ScaleDown),
      @scene.Bounds::new(0.0, 15.0, 80.0, 50.0),
    ),
    (
      i => i.w(100.0).h(80.0).object_fit(None),
      @scene.Bounds::new(-270.0, -160.0, 640.0, 400.0),
    ),
    (i => i.w(160.0), @scene.Bounds::new(0.0, 0.0, 160.0, 100.0)),
    (i => i.h(100.0), @scene.Bounds::new(0.0, 0.0, 160.0, 100.0)),
    (i => i, @scene.Bounds::new(0.0, 0.0, 640.0, 400.0)),
    (i => i.shrink_to_fit(), @scene.Bounds::new(0.0, 0.0, 400.0, 250.0)),
    (i => i.w_full(), @scene.Bounds::new(0.0, 0.0, 400.0, 250.0)),
  ]
  for i, item in build {
    let (style, expected) = item
    let app = @ui.App::new()
    let window = @ui.Window::new(app)
    let source = png_source("layout", source_width, source_height)
    let root = () => {
      @ui.div().flex_col().items_start().child(style(@ui.img(source)))
    }
    settle(app, window, root)
    // 事先不知道会显示多大的，先按窗口大小解码，不够清晰再解一次
    settle(app, window, root)
    let bounds = window.scene().images()[0].bounds
    assert_eq(bounds, expected, msg="第 \{i} 种")
    let (width, height) = texture_size(window, 0)
    let enough = Float::from_int(width) >= bounds.width &&
      Float::from_int(height) >= bounds.height
    assert_true(enough, msg="第 \{i} 种不够清晰：\{width}x\{height}")
    let half = Float::from_int(width / 2) >= bounds.width &&
      Float::from_int(height / 2) >= bounds.height
    assert_false(half, msg="第 \{i} 种解码得太大：\{width}x\{height}")
  }
}

///|
test "图片：放大到不够清晰时重新解码，期间接着画旧图；小幅改变不重新解码" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let big = png_source("big", 1024, 512)
  let size : Ref[Float] = Ref(100.0)
  let root = () => @ui.div().child(@ui.img(big).size(size.val))
  settle(app, window, root)
  let small = window.scene().images()[0].image
  for width in ([110.0, 128.0, 90.0, 104.0] : Array[Float]) {
    size.val = width
    window.draw(root().into_any(), 400.0, 300.0, 1.0)
    assert_eq(app.pending_work().background, 0)
    assert_eq(window.scene().images()[0].image, small)
  }
  size.val = 250.0
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(app.pending_work().background, 1)
  // 新图就绪前的每一帧都还有旧图
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images()[0].image, small)
  assert_eq(
    window.scene().images()[0].bounds,
    @scene.Bounds::new(0.0, 62.5, 250.0, 125.0),
  )
  assert_true(all_images_live(window))
  app.wait_background()
  // 解完到下一帧之间，画面用的旧图还在
  assert_true(all_images_live(window))
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(texture_size(window, 0), (256, 128))
  // 旧图不再有人用，已经移除
  assert_eq(window.atlas().image_ids(), [window.scene().images()[0].image])
  assert_eq(app.image_cache_bytes(), mip_bytes(256, 128))
}

///|
test "图片：外层变换放大时按放大后的尺寸解码" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let big = png_source("big", 1024, 512)
  settle(app, window, () => {
    @ui.div().child(
      @ui.div().size(100.0).scale(4.0).child(@ui.img(big).size(100.0)),
    )
  })
  assert_eq(texture_size(window, 0), (512, 256))
}

///|
test "图片：一直显示得很小时丢掉用不到的几层，不重新解码；马上放回去的不换" {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let big = png_source("big", 1024, 512)
  let size : Ref[Float] = Ref(200.0)
  let root = () => @ui.div().child(@ui.img(big).size(size.val))
  settle(app, window, root)
  let first = window.scene().images()[0].image
  size.val = 20.0
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.next_frame_at(), Some(1000.0))
  now.val = 500.0
  size.val = 200.0
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images()[0].image, first)
  size.val = 20.0
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  now.val = 1500.0
  assert_true(window.advance_time())
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_true(all_images_live(window))
  assert_true(window.is_dirty())
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(app.pending_work().background, 0)
  assert_eq(texture_size(window, 0), (32, 16))
  assert_eq(app.image_cache_bytes(), mip_bytes(32, 16))
  assert_false(window.is_dirty())
}

///|
test "图片：同一张图以不同尺寸同时出现时共用够最大那处用的一份" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let big = png_source("big", 1024, 512)
  let tail : Ref[Bool] = Ref(false)
  let root = () => {
    let row = @ui.div()
      .flex_row()
      .items_start()
      .child(@ui.img(big).size(30.0))
      .child(@ui.img(big).size(120.0))
      .child(@ui.img(big).size(60.0).object_fit(Cover))
    if tail.val {
      row.child(@ui.img(big).size(10.0)) |> ignore
    }
    row
  }
  settle(app, window, root)
  let images = window.scene().images()
  assert_eq(images.length(), 3)
  for i in 0..<3 {
    assert_eq(images[i].image, images[0].image)
  }
  assert_eq(texture_size(window, 0), (128, 64))
  tail.val = true
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 4)
  assert_eq(window.atlas().image_ids().length(), 1)
  assert_eq(app.pending_work().background, 0)
}

///|
test "图片：Rgba 也只登记够显示的尺寸，放大时当帧换成清晰的" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let source : @ui.ImageSource = Rgba(
    key="big",
    width=256,
    height=256,
    pixels=Bytes::make(256 * 256 * 4, b'\xFF'),
  )
  window.draw(
    @ui.div().child(@ui.img(source).size(50.0)).into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(texture_size(window, 0), (64, 64))
  window.draw(
    @ui.div().child(@ui.img(source).size(200.0)).into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(texture_size(window, 0), (256, 256))
  assert_eq(window.atlas().image_ids().length(), 1)
}

///|
/// 64x64，显示成 64 时占 `mip_bytes(64, 64)`。
fn tile(name : String) -> @ui.ImageSource {
  png_source(name, 64, 64)
}

///|
fn tiles(names : Array[String]) -> () -> @ui.Div {
  () => {
    let row = @ui.div().flex_row()
    for name in names {
      row.child(@ui.img(tile(name)).size(64.0)) |> ignore
    }
    row
  }
}

///|
test "图片缓存：超出上限时先淘汰最久没显示的，再次显示时重新加载" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let one = mip_bytes(64, 64)
  app.set_image_cache_limit((one * 3L).to_int())
  settle(app, window, tiles(["a"]))
  settle(app, window, tiles(["b"]))
  settle(app, window, tiles(["c"]))
  assert_eq(window.atlas().image_ids().length(), 3)
  // a 重新显示过，最久没显示的是 b
  settle(app, window, tiles(["a"]))
  assert_eq(app.pending_work().background, 0)
  settle(app, window, tiles(["d"]))
  assert_eq(app.image_cache_bytes(), one * 3L)
  window.draw(tiles(["a", "c"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 2)
  assert_eq(app.pending_work().background, 0)
  window.draw(tiles(["b"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 0)
  // 尺寸还记得，没给尺寸的图片布局不变
  assert_eq(window.image_size(tile("b")), Some((64, 64)))
  app.wait_background()
  window.draw(tiles(["b"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 1)
  assert_true(all_images_live(window))
}

///|
test "图片缓存：在用的即使超限也不淘汰，不显示之后才降到上限以内" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let one = mip_bytes(64, 64)
  app.set_image_cache_limit(one.to_int())
  let root = tiles(["a", "b", "c", "d"])
  settle(app, window, root)
  for _ in 0..<3 {
    window.draw(root().into_any(), 400.0, 300.0, 1.0)
    assert_eq(window.scene().images().length(), 4)
    assert_true(all_images_live(window))
  }
  assert_eq(app.image_cache_bytes(), one * 4L)
  window.draw(tiles(["d"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(app.image_cache_bytes(), one)
  assert_true(all_images_live(window))
  // 收到内存警告：只剩在显示的
  app.set_image_cache_limit((one * 10L).to_int())
  settle(app, window, tiles(["a", "b"]))
  window.draw(tiles(["b"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(app.image_cache_bytes(), one * 3L)
  app.clear_unused_images()
  assert_eq(app.image_cache_bytes(), one)
  assert_true(all_images_live(window))
}

///|
test "图片缓存：几个窗口合用一个上限，窗口关闭时释放它的图片" {
  let app = @ui.App::new()
  let first = @ui.Window::new(app)
  let second = @ui.Window::new(app)
  let one = mip_bytes(64, 64)
  settle(app, first, tiles(["a", "b"]))
  first.draw(tiles(["b"])().into_any(), 400.0, 300.0, 1.0)
  settle(app, second, tiles(["c"]))
  assert_eq(app.image_cache_bytes(), one * 3L)
  app.set_image_cache_limit((one * 2L).to_int())
  assert_eq(first.atlas().image_ids().length(), 1)
  assert_true(all_images_live(first) && all_images_live(second))
  first.dispose()
  assert_eq(app.image_cache_bytes(), one)
  second.dispose()
  assert_eq(app.image_cache_bytes(), 0L)
}

///|
test "图片缓存：缓存视图沿用的图片算在用，加载中的不会因此取消" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  app.set_image_cache_limit(0)
  let (inner, renders) = panel(app, (_, _) => tiles(["a"])())
  let shade : Ref[UInt32] = Ref(1)
  let (root, _) = host(app, window, () => {
    @ui.div()
    .flex_col()
    .child(@ui.cached_view(inner, box100()))
    .child(@ui.div().size(10.0).bg(color(shade.val)))
  })
  let repaint = () => {
    shade.val += 1
    root.notify(app)
    render(window)
  }
  render(window)
  // 还在加载时缓存视图就开始沿用
  repaint()
  assert_eq(renders.val, 1)
  assert_eq(app.pending_work().background, 1)
  app.wait_background()
  render(window)
  assert_eq(renders.val, 2)
  assert_eq(window.scene().images().length(), 1)
  for _ in 0..<4 {
    repaint()
    assert_eq(renders.val, 2)
    assert_eq(window.scene().images().length(), 1)
    assert_true(all_images_live(window))
  }
}

///|
test "图片缓存：录制隔了很多帧再重放，淘汰过的图片原样画出；页面接着显示时不用重新加载" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  app.set_image_cache_limit(0)
  settle(app, window, tiles(["a"]))
  let mark = @scene.Scene::new().mark()
  let recording = window.record_paint(mark)
  let id = window.scene().images()[0].image
  for _ in 0..<3 {
    window.draw(tiles([])().into_any(), 400.0, 300.0, 1.0)
  }
  assert_eq(window.atlas().image_ids().length(), 0)
  assert_eq(app.image_cache_bytes(), 0L)
  window.draw(
    @ui.canvas((_, window) => window.replay_recording(recording))
    .size(100.0)
    .into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(window.scene().images()[0].image, id)
  assert_true(all_images_live(window))
  window.draw(tiles(["a"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 1)
  assert_eq(app.pending_work().background, 0)
  // 明确释放过的不再带回来，录制里照样有
  window.release_image(tile("a"))
  window.draw(tiles(["a"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 0)
  assert_eq(app.pending_work().background, 1)
}

///|
test "图片：给了尺寸的看得见才加载，没解完就滚出去的取消；预先加载的不取消" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let offset : Ref[Float] = Ref(0.0)
  let root = () => {
    @ui.div()
    .size(100.0)
    .overflow_hidden()
    .child(
      @ui.div()
      .absolute()
      .top(offset.val)
      .left(0.0)
      .flex_col()
      .child(@ui.img(tile("a")).size(100.0).flex_none())
      .child(@ui.img(tile("b")).size(100.0).flex_none()),
    )
  }
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(app.pending_work().background, 1)
  offset.val = -100.0
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(app.pending_work().background, 1)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 1)
  assert_eq(window.image_size(tile("b")), Some((64, 64)))
  assert_eq(window.atlas().image_ids().length(), 1)
  // 绘制之外问尺寸：没有显示也加载完
  assert_eq(window.image_size(tile("c")), None)
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  app.wait_background()
  assert_eq(window.image_size(tile("c")), Some((64, 64)))
}

///|
test "图片：没给尺寸的图片淘汰后占位不变，重新加载期间的提示画在占位里" {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  app.set_image_cache_limit(0)
  let window = @ui.Window::new(app)
  let root = () => {
    @ui.div()
    .flex_col()
    .items_start()
    .child(@ui.img(tile("a")).loading(@ui.div().size_full().bg(color(1))))
    .child(@ui.div().size(10.0).bg(color(2)))
  }
  settle(app, window, root)
  window.draw(tiles([])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.atlas().image_ids().length(), 0)
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(bounds_of(window, color(2)).y, 64.0)
  assert_eq(window.next_frame_at(), Some(200.0))
  now.val = 200.0
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(bounds_of(window, color(2)).y, 64.0)
  assert_eq(
    bounds_of(window, color(1)),
    @scene.Bounds::new(0.0, 0.0, 64.0, 64.0),
  )
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 1)
}
