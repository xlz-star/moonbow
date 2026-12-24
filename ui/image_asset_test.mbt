///|
/// `width` x `height` 的单色 PNG。
fn solid_png(width : Int32, height : Int32, shade : Byte) -> Bytes {
  let pixels = Bytes::makei(width * height * 4, i => {
    if i % 4 == 3 {
      b'\xFF'
    } else {
      shade
    }
  })
  let image = @moonimage.Image::of(width, height, Rgba8, pixels) catch {
    _ => abort("构造图片失败")
  }
  @moonimage.encode(image, Png) catch {
    _ => abort("编码失败")
  }
}

///|
/// 换上一批随包资源，返回之后读过的文件，按先后。
fn install_assets(files : Map[String, Bytes]) -> Array[String] {
  let reads = []
  let names : Map[String, Json] = Map([])
  for name, _ in files {
    names[name] = Json::string(name)
  }
  @assets.install({ "version": 1, "files": Json::object(names), "fonts": [] }, name => {
    reads.push(name)
    files.get(name)
  })
  reads
}

///|
/// 1 倍图 40x20，连同 2 倍、3 倍的版本。
fn logo_files() -> Map[String, Bytes] {
  {
    "logo.png": solid_png(40, 20, b'\x10'),
    "2.0x/logo.png": solid_png(80, 40, b'\x20'),
    "3.0x/logo.png": solid_png(120, 60, b'\x30'),
  }
}

///|
/// 场景里第 `index` 张图片左上角的颜色。
fn shade_of(window : @ui.Window, index : Int32) -> Byte {
  let id = window.scene().images()[index].image
  window.atlas().image(id).unwrap().levels[0][0]
}

///|
test "随包图片：按窗口缩放选变体，没给尺寸时各变体一样大，每次解码只读一次文件" {
  for
    item in (
      [
        (1.0, "logo.png", (40, 20)),
        (1.5, "2.0x/logo.png", (80, 40)),
        (2.0, "2.0x/logo.png", (80, 40)),
        (3.0, "3.0x/logo.png", (120, 60)),
      ] : Array[(Float, String, (Int32, Int32))]) {
    let (scale, file, pixels) = item
    let reads = install_assets(logo_files())
    let app = @ui.App::new()
    let window = @ui.Window::new(app)
    let logo = @ui.ImageSource::asset("logo.png")
    let root = () => @ui.div().flex_row().items_start().child(@ui.img(logo))
    settle(app, window, root, scale~)
    for _ in 0..<3 {
      window.draw(root().into_any(), 400.0, 300.0, scale)
    }
    assert_eq(
      window.scene().images()[0].bounds,
      @scene.Bounds::new(0.0, 0.0, 40.0 * scale, 20.0 * scale),
    )
    assert_eq(texture_size(window, 0), pixels)
    assert_eq(window.image_size(logo), Some((40, 20)))
    assert_eq(reads, [file])
  }
}

///|
test "随包图片：高分辨率变体在各种摆放方式下按自然尺寸布局" {
  // 只有 2 倍图：自然尺寸 40x20
  install_assets({ "2.0x/logo.png": solid_png(80, 40, b'\x20') }) |> ignore
  let build : Array[((@ui.Img) -> @ui.Img, @scene.Bounds)] = [
    (i => i, @scene.Bounds::new(0.0, 0.0, 40.0, 20.0)),
    (i => i.w(100.0), @scene.Bounds::new(0.0, 0.0, 100.0, 50.0)),
    (i => i.h(30.0), @scene.Bounds::new(0.0, 0.0, 60.0, 30.0)),
    (i => i.size(60.0), @scene.Bounds::new(0.0, 15.0, 60.0, 30.0)),
    (
      i => i.size(60.0).object_fit(Cover),
      @scene.Bounds::new(-30.0, 0.0, 120.0, 60.0),
    ),
    (
      i => i.size(60.0).object_fit(ScaleDown),
      @scene.Bounds::new(10.0, 20.0, 40.0, 20.0),
    ),
    (
      i => i.size(60.0).object_fit(None),
      @scene.Bounds::new(10.0, 20.0, 40.0, 20.0),
    ),
    (i => i.shrink_to_fit(), @scene.Bounds::new(0.0, 0.0, 40.0, 20.0)),
  ]
  for i, item in build {
    let (style, expected) = item
    let app = @ui.App::new()
    let window = @ui.Window::new(app)
    settle(app, window, () => {
      @ui.div()
      .flex_col()
      .items_start()
      .child(style(@ui.img(@ui.ImageSource::asset("logo.png"))))
    })
    assert_eq(window.scene().images()[0].bounds, expected, msg="第 \{i} 种")
  }
  // 容器比自然尺寸窄才缩小
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  settle(app, window, () => {
    @ui.div()
    .w(30.0)
    .flex_col()
    .child(@ui.img(@ui.ImageSource::asset("logo.png")).shrink_to_fit())
  })
  assert_eq(
    window.scene().images()[0].bounds,
    @scene.Bounds::new(0.0, 0.0, 30.0, 15.0),
  )
}

///|
test "随包图片：除不尽的倍率，image_size 四舍五入" {
  install_assets({ "1.5x/logo.png": solid_png(61, 32, b'\x20') }) |> ignore
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let logo = @ui.ImageSource::asset("logo.png")
  settle(app, window, () => @ui.div().child(@ui.img(logo)))
  // 40.67 x 21.33
  assert_eq(window.image_size(logo), Some((41, 21)))
}

///|
test "随包图片：窗口缩放变了换变体，期间接着画旧的，布局不变" {
  let reads = install_assets(logo_files())
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let root = () => {
    @ui.div()
    .flex_col()
    .items_start()
    .child(@ui.img(@ui.ImageSource::asset("logo.png")))
    .child(@ui.div().size(10.0).bg(color(1)))
  }
  settle(app, window, root)
  let old = window.scene().images()[0].image
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(reads, ["logo.png", "2.0x/logo.png"])
  // 新变体就绪之前的每一帧
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(window.scene().images()[0].image, old)
  assert_true(all_images_live(window))
  assert_eq(
    window.scene().images()[0].bounds,
    @scene.Bounds::new(0.0, 0.0, 80.0, 40.0),
  )
  assert_eq(bounds_of(window, color(1)).y, 40.0)
  app.wait_background()
  assert_true(all_images_live(window))
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(texture_size(window, 0), (80, 40))
  assert_eq(shade_of(window, 0), b'\x20')
  assert_eq(
    window.scene().images()[0].bounds,
    @scene.Bounds::new(0.0, 0.0, 80.0, 40.0),
  )
  assert_eq(bounds_of(window, color(1)).y, 40.0)
  assert_eq(window.atlas().image_ids().length(), 1)
  // 2.2 倍仍选 2 倍图：不重新读
  window.draw(root().into_any(), 400.0, 300.0, 2.2)
  assert_eq(app.pending_work().background, 0)
  assert_eq(reads.length(), 2)
}

///|
test "随包图片：大图按显示尺寸解码；加载途中换了缩放，只留最后选中的变体" {
  let reads = install_assets({
    "photo.png": solid_png(512, 256, b'\x10'),
    "2.0x/photo.png": solid_png(1024, 512, b'\x20'),
  })
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let photo = @ui.ImageSource::asset("photo.png")
  let root = () => @ui.div().child(@ui.img(photo).size(50.0))
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(app.pending_work().background, 1)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(texture_size(window, 0), (128, 64))
  assert_eq(shade_of(window, 0), b'\x20')
  assert_eq(window.image_size(photo), Some((512, 256)))
  assert_eq(reads, ["photo.png", "2.0x/photo.png"])
}

///|
test "随包图片：找不到时显示 fallback，原因里有资源名；补上声明后自动显示" {
  install_assets({}) |> ignore
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let logo = @ui.ImageSource::asset("icons/logo.png")
  let root = () => {
    @ui.div()
    .flex_row()
    .items_start()
    .child(
      @ui.img(logo).size(30.0).fallback(@ui.div().size_full().bg(color(1))),
    )
    .child(@ui.img(logo).fallback(@ui.div().size(20.0).bg(color(2))))
  }
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_true(window.is_dirty())
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(
    bounds_of(window, color(1)),
    @scene.Bounds::new(0.0, 0.0, 30.0, 30.0),
  )
  assert_eq(
    bounds_of(window, color(2)),
    @scene.Bounds::new(30.0, 0.0, 20.0, 20.0),
  )
  guard window.image_error(logo) is Some(reason) else { fail("应该失败") }
  assert_true(
    reason.contains("icons/logo.png") && reason.contains("moonbow.json"),
    msg=reason,
  )
  assert_false(window.is_dirty())
  install_assets({ "icons/logo.png": solid_png(8, 8, b'\x10') }) |> ignore
  app.refresh_windows()
  settle(app, window, root)
  assert_eq(window.scene().images().length(), 2)
  assert_eq(window.image_error(logo), None)
}

///|
test "随包图片：清单里有、文件读不出来时也算失败" {
  @assets.install(
    { "version": 1, "files": { "lost.png": "lost.png" }, "fonts": [] },
    _ => None,
  )
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let lost = @ui.ImageSource::asset("lost.png")
  let root = () => @ui.div().child(@ui.img(lost).size(30.0))
  settle(app, window, root)
  assert_true(
    window.image_error(lost) is Some(reason) && reason.contains("lost.png"),
  )
}

///|
test "随包图片：换了资源立即显示新图，旧图不残留" {
  install_assets({
    "a.png": solid_png(64, 64, b'\x10'),
    "b.png": solid_png(64, 64, b'\x11'),
  })
  |> ignore
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let show = (names : Array[String]) => {
    () => {
      let row = @ui.div().flex_row()
      for name in names {
        row.child(@ui.img(@ui.ImageSource::asset(name)).size(64.0)) |> ignore
      }
      row
    }
  }
  settle(app, window, show(["a.png", "b.png"]))
  let recording = window.record_paint(@scene.Scene::new().mark())
  // b 还在缓存里，但没有显示
  settle(app, window, show(["a.png"]))
  // 尺寸相同、内容不同
  install_assets({
    "a.png": solid_png(64, 64, b'\x80'),
    "b.png": solid_png(64, 64, b'\x81'),
  })
  |> ignore
  app.refresh_windows()
  // 正在显示的画到新图就绪为止
  window.draw(show(["a.png"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(shade_of(window, 0), b'\x10')
  assert_true(all_images_live(window))
  app.wait_background()
  assert_true(window.is_dirty())
  window.draw(show(["a.png"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(shade_of(window, 0), b'\x80')
  assert_eq(app.pending_work().background, 0)
  // 缓存里的旧图不再拿出来，之前的录制也带不回来
  window.draw(show(["b.png"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 0)
  window.draw(
    @ui.canvas((_, window) => window.replay_recording(recording))
    .size(100.0)
    .into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(window.scene().images().length(), 2)
  window.draw(show(["b.png"])().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 0)
  settle(app, window, show(["a.png", "b.png"]))
  assert_eq((shade_of(window, 0), shade_of(window, 1)), (b'\x80', b'\x81'))
  assert_eq(window.atlas().image_ids().length(), 2)
  assert_eq(app.image_cache_bytes(), mip_bytes(64, 64) * 2L)
}

///|
test "随包图片：换资源后尺寸变了重新布局；资源删掉了显示 fallback，不留旧图" {
  install_assets({ "a.png": solid_png(40, 20, b'\x10') }) |> ignore
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let root = () => {
    @ui.div()
    .flex_row()
    .items_start()
    .child(
      @ui.img(@ui.ImageSource::asset("a.png")).fallback(
        @ui.div().size(10.0).bg(color(1)),
      ),
    )
  }
  settle(app, window, root)
  install_assets({ "a.png": solid_png(60, 50, b'\x20') }) |> ignore
  app.refresh_windows()
  settle(app, window, root)
  assert_eq(
    window.scene().images()[0].bounds,
    @scene.Bounds::new(0.0, 0.0, 60.0, 50.0),
  )
  install_assets({}) |> ignore
  app.refresh_windows()
  settle(app, window, root)
  assert_eq(window.scene().images().length(), 0)
  assert_eq(bounds_of(window, color(1)).width, 10.0)
  assert_eq(window.atlas().image_ids().length(), 0)
  assert_eq(app.image_cache_bytes(), 0L)
}

///|
test "随包图片：缓存视图里的图片同样换变体、换资源" {
  install_assets(logo_files()) |> ignore
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (inner, _) = panel(app, (_, _) => {
    @ui.div().child(@ui.img(@ui.ImageSource::asset("logo.png")))
  })
  host(app, window, () => @ui.div().child(@ui.cached_view(inner, box100())))
  |> ignore
  let settle = (scale : Float) => {
    for _ in 0..<3 {
      window.render_root(400.0, 300.0, scale) |> ignore
      app.wait_background()
    }
    assert_false(window.is_dirty())
  }
  settle(1.0)
  assert_eq(shade_of(window, 0), b'\x10')
  settle(3.0)
  assert_eq(shade_of(window, 0), b'\x30')
  install_assets({ "logo.png": solid_png(40, 20, b'\x77') }) |> ignore
  app.refresh_windows()
  settle(3.0)
  assert_eq(shade_of(window, 0), b'\x77')
}

///|
test "随包图片：淘汰之后再次显示时重新读取，布局不变" {
  let reads = install_assets(logo_files())
  let app = @ui.App::new()
  app.set_image_cache_limit(0)
  let window = @ui.Window::new(app)
  let root = () => {
    @ui.div()
    .flex_col()
    .items_start()
    .child(@ui.img(@ui.ImageSource::asset("logo.png")))
    .child(@ui.div().size(10.0).bg(color(1)))
  }
  settle(app, window, root, scale=2.0)
  window.draw(tiles([])().into_any(), 400.0, 300.0, 2.0)
  assert_eq(app.image_cache_bytes(), 0L)
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(window.scene().images().length(), 0)
  assert_eq(bounds_of(window, color(1)).y, 40.0)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  assert_eq(texture_size(window, 0), (80, 40))
  assert_eq(reads, ["2.0x/logo.png", "2.0x/logo.png"])
}
