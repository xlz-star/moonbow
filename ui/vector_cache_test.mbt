// 大图形在窗口里的缓存和回收：整套流程经过 `Window::draw`，图块随帧回收。

///|
/// 宽 `width`、高 30 的实心矩形。2 倍屏上宽过 64 就不算图标，放在可回收的页里。
fn bar(width : Int32) -> @ui.Canvas {
  let source =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1" preserveAspectRatio="none">
    #|<rect width="1" height="1"/></svg>
  @ui.canvas((bounds, window) => {
    window.paint_svg(
      source,
      { ..bounds, width: Float::from_int(width), height: 30.0, },
      @scene.rgb(0xFF0000U),
    )
  }).h(40.0)
}

///|
/// 精灵右下角那个像素的覆盖率。图块换成别的内容时不会是 255，或者尺寸对不上。
fn last_texel(window : @ui.Window, tile : @scene.AtlasTile) -> Int32 {
  let atlas = window.atlas()
  let at = (tile.y + tile.height - 1) * atlas.page_size() +
    tile.x +
    tile.width -
    1
  atlas.page_pixels(tile.page)[at].to_int()
}

///|
test "动画中的大图形不会让图集一直变大；隔了很多帧重放的录制照样画出原来的图形" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let draw = (element : @ui.AnyElement) => {
    window.draw(element, 1200.0, 300.0, 2.0)
  }
  draw(bar(77).into_any())
  let recording = window.record_paint(@scene.Scene::new().mark())
  let mut most = 0
  for i in 0..<400 {
    // 2 倍屏上最宽 1980 像素，要切块
    draw(@ui.div().child(bar(500 + i)).child(bar(90 + i)).into_any())
    most = most.max(window.atlas().page_count())
    for sprite in window.scene().sprites() {
      assert_eq(last_texel(window, sprite.tile), 255)
    }
  }
  assert_true(most <= 8)
  for _ in 0..<3 {
    draw(
      @ui.canvas((_, window) => window.replay_recording(recording))
      .h(40.0)
      .into_any(),
    )
    let sprite = window.scene().sprites()[0]
    assert_eq((sprite.tile.width, sprite.tile.height), (154, 60))
    assert_eq(last_texel(window, sprite.tile), 255)
  }
}

///|
test "缓存视图沿用录制时，里面的图形所在的页不会被旁边的动画顶掉" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let still = app.new_entity(_ => Still::{ renders: Ref(0), })
  for i in 0..<60 {
    window.draw(
      @ui.div()
      .child(@ui.cached_view(still, @ui.div().w(200.0).h(40.0).style()))
      .child(bar(300 + i))
      .into_any(),
      1200.0,
      300.0,
      2.0,
    )
    let sprite = window.scene().sprites()[0]
    assert_eq((sprite.tile.width, sprite.tile.height), (140, 60))
    assert_eq(last_texel(window, sprite.tile), 255)
  }
  assert_eq(still.read(app).renders.val, 1)
}

///|
priv struct Still {
  renders : Ref[Int32]
}

///|
impl @ui.Render for Still with fn render(self, _window, _cx) {
  self.renders.val += 1
  bar(70).into_any()
}
