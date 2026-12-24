// 限制行数、省略号的位置、查询有没有截短，以及渐变文字。

///|
let clamp_text : String = "多行摘要 supports mixed content：先折行，超过行数的部分换成省略号👨‍👩‍👧‍👦，读屏仍然读到完整的文字，一个字都不少。"

///|
test "line_clamp：高度不超过 N 行；容器变宽、行数和文字倍数变化后重新计算；取消限制" {
  let app = fonts()
  let handle = @ui.TextHandle::new()
  let window = @ui.Window::new(app)
  let show = (width : Float, lines : Int32) => {
    frame(
      window,
      @ui.div()
      .w(width)
      .line_height(20.0)
      .line_clamp(lines)
      .bg(color(1))
      .child(@ui.text(clamp_text).track(handle)),
    )
    (bounds_of(window, color(1)).height, handle.is_truncated())
  }
  assert_false(handle.is_truncated())
  assert_eq(show(200.0, 2), (40.0, true))
  assert_eq(show(200.0, 3), (60.0, true))
  // 放宽到两行放得下
  let half = app
    .text_system()
    .layout(clamp_text, @ui.default_text.style)
    .width()
  let wide = (half * 0.6).ceil()
  window.draw(
    @ui.div()
    .w(wide)
    .line_height(20.0)
    .line_clamp(2)
    .bg(color(1))
    .child(@ui.text(clamp_text).track(handle))
    .into_any(),
    wide,
    300.0,
    1.0,
  )
  assert_eq(bounds_of(window, color(1)).height, 40.0)
  assert_false(handle.is_truncated())
  assert_eq(handle.layout().unwrap().line_count(), 2)
  // 变窄，又截短
  assert_eq(show(200.0, 2), (40.0, true))
  app.set_text_scale(2.0)
  assert_eq(show(200.0, 2), (80.0, true))
  app.set_text_scale(1.0)
  let (height, truncated) = show(200.0, 0)
  assert_true(height > 60.0)
  assert_false(truncated)
}

///|
test "line_clamp：里面的 truncate 仍是一行；line_clamp(0) 取消祖先的截短" {
  let app = fonts()
  let one = @ui.TextHandle::new()
  let all = @ui.TextHandle::new()
  let nested = @ui.TextHandle::new()
  let window = draw(
    @ui.div()
    .w(150.0)
    .line_clamp(3)
    .child(@ui.div().truncate().child(@ui.text(clamp_text).track(one)))
    .child(@ui.div().line_clamp(0).child(@ui.text(clamp_text).track(all)))
    .child(
      @ui.div()
      .truncate()
      .child(@ui.div().line_clamp(0).child(@ui.text(clamp_text).track(nested))),
    ),
    app~,
  )
  ignore(window)
  assert_eq(one.layout().unwrap().line_count(), 1)
  assert_true(one.is_truncated())
  for handle in [all, nested] {
    assert_true(handle.layout().unwrap().line_count() > 3)
    assert_false(handle.is_truncated())
  }
}

///|
test "省略号在开头、中间：长路径露出文件名，宽度变化后重新计算，放得下时不截短" {
  let app = fonts()
  let path = "/Users/someone/projects/moonbow/examples/文档/组件画廊/main.mbt"
  let handle = @ui.TextHandle::new()
  let window = @ui.Window::new(app)
  let show = (width : Float, style : (@ui.Div) -> @ui.Div) => {
    window.draw(
      style(@ui.div().w(width).truncate())
      .child(@ui.text(path).track(handle))
      .into_any(),
      1000.0,
      100.0,
      1.0,
    )
    guard handle.layout() is Some(layout) else { abort("没有排版") }
    assert_true(layout.width() <= width) catch {
      _ => abort("超出宽度")
    }
    // 文字开头和结尾的一个字有没有露出来
    (
      !layout.range_bounds(0, 1).is_empty(),
      !layout.range_bounds(path.length() - 1, path.length()).is_empty(),
    )
  }
  for width in [120.0F, 200.0] {
    assert_eq(show(width, d => d), (true, false))
    assert_eq(show(width, d => d.text_ellipsis_start()), (false, true))
    assert_eq(show(width, d => d.text_ellipsis_middle()), (true, true))
    assert_true(handle.is_truncated())
  }
  assert_eq(show(900.0, d => d.text_ellipsis_middle()), (true, true))
  assert_false(handle.is_truncated())
}

///|
test "富文本限制行数：藏起来的链接没有命中区域，露出来的能点；读屏读完整内容" {
  let app = fonts()
  let clicked = []
  let handle = @ui.TextHandle::new()
  let content = "前面的链接，" + clamp_text + "后面的链接"
  let last = content.length() - 5
  let window = @ui.Window::new(app)
  let (_, sub) = a11y_observe(window)
  let show = (lines : Int32) => {
    frame(
      window,
      @ui.div()
      .w(200.0)
      .line_height(20.0)
      .line_clamp(lines)
      .child(
        @ui.styled_text(content)
        .highlight(0, 5, @ui.HighlightStyle::new(weight=700))
        .on_click("links", [(0, 5), (last, content.length())], (i, _, _) => {
          clicked.push(i)
        })
        .track(handle),
      ),
    )
  }
  show(2)
  assert_true(handle.is_truncated())
  assert_true(a11y_find(window, Label, content) is Some(_))
  let layout = handle.layout().unwrap()
  assert_eq(layout.line_count(), 2)
  assert_true(layout.range_bounds(last, content.length()).is_empty())
  assert_eq(layout.range_bounds(0, 5).length(), 1)
  show(0)
  assert_false(handle.is_truncated())
  assert_false(
    handle.layout().unwrap().range_bounds(last, content.length()).is_empty(),
  )
  sub.unsubscribe()
}

///|
test "渐变文字：字和下划线用同一个渐变外框，另设颜色的子树和悬停改色用纯色" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let gradient = @scene.linear_gradient_stops(90.0, [
    @scene.linear_color_stop(@scene.rgb(0xFF0000U), 0.0),
    @scene.linear_color_stop(@scene.rgb(0x00FF00U), 0.5),
    @scene.linear_color_stop(@scene.rgb(0x0000FFU), 1.0),
  ])
  let root = () => {
    @ui.div()
    .flex_col()
    .items_start()
    .child(
      @ui.div()
      .id("hover")
      .h(20.0)
      .hover(s => s.text_color(color(3)))
      .text_gradient(gradient)
      .underline()
      .child("渐变 text")
      .child(@ui.div().text_color(color(2)).child("纯色")),
    )
  }
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  let scene = window.scene()
  let sprites = scene.gradient_sprites()
  assert_eq(sprites.length(), 6)
  let text_box = sprites[0].gradient_bounds
  assert_eq(text_box.x, 0.0)
  for sprite in sprites {
    assert_eq(sprite.background, gradient)
    assert_eq(sprite.gradient_bounds, text_box)
  }
  assert_eq(scene.gradient_quads().length(), 1)
  assert_eq(scene.gradient_quads()[0].gradient_bounds, text_box)
  // 里面另设颜色的两个字
  assert_eq(scene.sprites().length(), 2)
  // 鼠标移上去：换成纯色
  move_to(window, 5.0, 5.0)
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().gradient_sprites().length(), 0)
  assert_eq(window.scene().sprites().length(), 8)
}

///|
test "图片的宽高比：没加载就占住位置，代替原图的比例" {
  let window = @ui.Window::new(@ui.App::new())
  let red = Bytes::make(4 * 2 * 4, b'\xFF')
  let source : @ui.ImageSource = Rgba(
    key="ratio",
    width=4,
    height=2,
    pixels=red,
  )
  let missing : @ui.ImageSource = File("/不存在/ratio.png")
  window.draw(
    @ui.div()
    .w(300.0)
    .flex_col()
    .items_start()
    .children([
      @ui.div().bg(color(1)).child(@ui.img(missing).w(160.0).aspect_ratio(1.6)),
      @ui.div().bg(color(2)).child(@ui.img(source).h(50.0).aspect_ratio(1.0)),
      @ui.div().bg(color(3)).child(@ui.img(source).w(60.0)),
      @ui.div()
      .w_full()
      .bg(color(4))
      .child(@ui.img(source).w_full().aspect_ratio(3.0)),
    ])
    .into_any(),
    400.0,
    600.0,
    1.0,
  )
  assert_eq(bounds_of(window, color(1)).height, 100.0)
  assert_eq(bounds_of(window, color(2)).width, 50.0)
  assert_eq(bounds_of(window, color(3)).height, 30.0)
  assert_eq(bounds_of(window, color(4)).height, 100.0)
}
