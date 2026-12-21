///|
/// 用不同背景色标记元素，绘制后按颜色找回它的矩形。
fn color(i : UInt32) -> @scene.Rgba {
  @scene.rgb(0x100000U + i)
}

///|
fn draw(
  root : @ui.Div,
  width~ : Float = 400.0,
  height~ : Float = 300.0,
  scale~ : Float = 1.0,
  app~ : @ui.App = @ui.App::new(),
) -> @ui.Window {
  let window = @ui.Window::new(app)
  window.draw(root.into_any(), width, height, scale)
  window
}

///|
fn quad_of(window : @ui.Window, c : @scene.Rgba) -> @scene.Quad {
  for quad in window.scene().quads() {
    if quad.background == Solid(c) {
      return quad
    }
  }
  abort("场景里没有这个颜色的矩形")
}

///|
fn bounds_of(window : @ui.Window, c : @scene.Rgba) -> @scene.Bounds {
  quad_of(window, c).bounds
}

///|
fn fonts() -> @ui.App {
  let app = @ui.App::new()
  guard app.text_system().load_system_fonts() > 0 else {
    abort("没有系统字体")
  }
  app
}

///|
test "flex 行里带 max_w 的气泡：文字按最大宽度折行，高度算上折出来的行" {
  let app = fonts()
  let long = "用 Markdown 简单介绍 MoonBit：一个二级标题，三条带粗体和行内代码的列表，一个三行的表格，一个 moonbit 代码块。不要调用任何工具。"
  let window = draw(
    @ui.div()
    .w(900.0)
    .flex_col()
    .child(
      @ui.div()
      .flex_row()
      .justify_end()
      .child(
        @ui.div()
        .max_w(600.0)
        .px(14.0)
        .py(10.0)
        .line_height(22.0)
        .bg(color(1))
        .child(long),
      ),
    ),
    width=1000.0,
    height=600.0,
    app~,
  )
  let style = { ..@ui.default_text.style, line_height: 22.0, }
  let wrapped = app.text_system().layout(long, style, wrap_width=572.0)
  assert_true(wrapped.line_count() > 1)
  let bubble = bounds_of(window, color(1))
  assert_true(bubble.width <= 600.0)
  assert_eq(bubble.height, wrapped.height() + 20.0)
  // 靠右
  assert_eq(bubble.x + bubble.width, 900.0)
}

///|
test "w_full + max_w 的纵向容器：子项按夹住后的宽度量高度，折行的行撑高整行" {
  let app = fonts()
  let long = "I need to write this in Chinese, include the required line, and lay out a table with three data rows, followed by a moonbit code block."
  let window = draw(
    @ui.div()
    .size_full()
    .flex_col()
    .child(
      @ui.div()
      .w_full()
      .max_w(800.0)
      .self_center()
      .flex_col()
      .gap(16.0)
      .px(24.0)
      .child(
        @ui.div()
        .flex_row()
        .items_start()
        .gap(8.0)
        .line_height(18.0)
        .bg(color(1))
        .child(@ui.div().flex_none().size(14.0))
        // 文字容器 min_w(0.0)：否则它在 flex 行里不会缩到文字的完整宽度以下
        .child(@ui.div().flex_1().min_w(0.0).bg(color(2)).child(long)),
      )
      .child(@ui.div().h(10.0).bg(color(3))),
    ),
    width=1000.0,
    height=600.0,
    app~,
  )
  let row = bounds_of(window, color(1))
  let text = bounds_of(window, color(2))
  // 内容宽 800 - 48，文字宽 752 - 14 - 8
  assert_eq(row.width, 752.0)
  assert_eq(text.width, 730.0)
  assert_true(text.height > 18.0)
  assert_eq(row.height, text.height)
  assert_eq(bounds_of(window, color(3)).y, row.y + row.height + 16.0)
}

///|
test "横向 flex：固定宽度侧栏 + flex_1 内容区，内边距和间距生效" {
  let window = draw(
    @ui.div()
    .size_full()
    .flex_row()
    .p(10.0)
    .gap(10.0)
    .child(@ui.div().w(100.0).bg(color(1)))
    .child(@ui.div().flex_1().bg(color(2))),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 10.0,
    y: 10.0,
    width: 100.0,
    height: 280.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 120.0,
    y: 10.0,
    width: 270.0,
    height: 280.0,
  })
}

///|
test "纵向 flex：两端分布、交叉轴居中" {
  let window = draw(
    @ui.div()
    .size_full()
    .flex_col()
    .justify_between()
    .items_center()
    .child(@ui.div().w(40.0).h(20.0).bg(color(1)))
    .child(@ui.div().w(60.0).h(30.0).bg(color(2))),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 180.0,
    y: 0.0,
    width: 40.0,
    height: 20.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 170.0,
    y: 270.0,
    width: 60.0,
    height: 30.0,
  })
}

///|
test "三层嵌套：子元素位置累加父元素的偏移、边框和内边距" {
  let window = draw(
    @ui.div()
    .flex_row()
    .p(20.0)
    .child(
      @ui.div()
      .flex_col()
      .p(8.0)
      .border(2.0)
      .gap(4.0)
      .bg(color(1))
      .child(@ui.div().w(50.0).h(10.0).bg(color(2)))
      .child(
        @ui.div().flex_row().child(@ui.div().size(12.0).ml_auto().bg(color(3))),
      ),
    ),
  )
  // 外框：20 内边距；宽 = 2 + 8 + 50 + 8 + 2，高 = 2 + 8 + 10 + 4 + 12 + 8 + 2
  assert_eq(bounds_of(window, color(1)), {
    x: 20.0,
    y: 20.0,
    width: 70.0,
    height: 46.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 30.0,
    y: 30.0,
    width: 50.0,
    height: 10.0,
  })
  // 第二行被拉伸到内容宽度，ml_auto 把方块推到行的最右侧
  assert_eq(bounds_of(window, color(3)), {
    x: 68.0,
    y: 44.0,
    width: 12.0,
    height: 12.0,
  })
}

///|
test "绝对定位不占位，按 top / left 相对父元素放置" {
  let window = draw(
    @ui.div()
    .w(200.0)
    .h(100.0)
    .flex_col()
    .child(@ui.div().absolute().top(30.0).left(40.0).size(10.0).bg(color(1)))
    .child(@ui.div().h(20.0).bg(color(2))),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 40.0,
    y: 30.0,
    width: 10.0,
    height: 10.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 0.0,
    y: 0.0,
    width: 200.0,
    height: 20.0,
  })
}

///|
test "缩放系数 2：场景中的位置、圆角和边框都换算成设备像素" {
  let window = draw(
    @ui.div()
    .p(5.0)
    .child(@ui.div().w(30.0).h(20.0).rounded(4.0).border(1.0).bg(color(1))),
    scale=2.0,
  )
  let quad = quad_of(window, color(1))
  assert_eq(quad.bounds, { x: 10.0, y: 10.0, width: 60.0, height: 40.0, })
  assert_eq(quad.corner_radii, @scene.Corners::all(8.0))
  assert_eq(quad.border_widths, @scene.Edges::all(2.0))
}

///|
test "盒阴影：先按偏移平移，再按扩散量外扩，模糊半径随缩放" {
  let window = draw(
    @ui.div()
    .p(20.0)
    .child(
      @ui.div()
      .size(40.0)
      .bg(color(1))
      .shadow(@scene.rgb(0), offset_y=4.0, blur=6.0, spread=-1.0),
    ),
  )
  let shadow = window.scene().shadows()[0]
  assert_eq(shadow.bounds, { x: 21.0, y: 25.0, width: 38.0, height: 38.0, })
  assert_eq(shadow.blur_radius, 6.0)
}

///|
test "背景模糊使用设备像素，交互与普通元素都先画阴影再取样，子元素保持清晰" {
  for interactive in [true, false] {
    let glass = @ui.div()
      .size(80.0)
      .rounded(24.0)
      .shadow(color(1), blur=4.0)
      .backdrop_blur(22.0)
      .bg(color(2).opacity(0.6))
      .child(@ui.div().size(10.0).bg(color(3)))
    if interactive {
      glass.occlude() |> ignore
    }
    let scene = draw(
      @ui.div().size(60.0).overflow_hidden().child(glass),
      scale=3.0,
    ).scene()
    let blur = scene.backdrops()[0]
    assert_eq(blur.sigma, 66.0)
    assert_eq(blur.corner_radii, @scene.Corners::all(72.0))
    assert_eq(blur.content_mask.bounds.width, 180.0)
    assert_eq(scene.batches().iter().map(b => b.kind).to_array(), [
      Shadow,
      BackdropBlur,
      Quad,
    ])
  }
}

///|
test "清晰玻璃的边缘参数随设备缩放，归一化光源和颜色不缩放" {
  let tint = @scene.rgba(0xAABBCC33U)
  let scene = draw(
    @ui.div()
    .size(64)
    .rounded(999)
    .liquid_glass(
      blur=0,
      depth=9,
      refraction=6,
      highlight=0.4,
      light_x=0.25,
      light_y=0.75,
      tint~,
    ),
    scale=2,
  ).scene()
  let filter = scene.backdrops()[0]
  assert_eq(filter.sigma, 0.0F)
  assert_eq(filter.corner_radii, @scene.Corners::all(64))
  assert_eq(
    filter.glass,
    Some({
      refraction: 12,
      depth: 18,
      highlight: 0.4,
      light_x: 0.25,
      light_y: 0.75,
      tint,
    }),
  )
}

///|
test "连续圆角弹窗的前景裁剪按边框收缩，颜色矩阵不随屏幕倍率缩放" {
  let matrix : @scene.ColorMatrix = {
    r: (1.39, -0.56, -0.11, 0.0, 0.30),
    g: (-0.32, 1.14, -0.11, 0.0, 0.30),
    b: (-0.32, -0.56, 1.59, 0.0, 0.30),
    a: (0.0, 0.0, 0.0, 1.0, 0.0),
  }
  let scene = draw(
    @ui.div()
    .size(80.0)
    .rounded(13.0, shape=Continuous)
    .shadow(color(1), blur=4.0)
    .backdrop_blur(30.0, color_matrix=matrix)
    .border(1.0)
    .bg(color(2))
    .overflow_hidden()
    .child(@ui.div().size(90.0).bg(color(3))),
    scale=3.0,
  ).scene()
  let blur = scene.backdrops()[0]
  assert_eq(blur.color_matrix, Some(matrix))
  assert_eq(blur.sigma, 90.0)
  assert_eq(blur.corner_shape, Continuous)
  assert_eq(scene.shadows()[0].corner_shape, Continuous)
  assert_eq(scene.quads()[0].corner_shape, Continuous)
  assert_eq(
    scene.quads()[1].content_mask,
    @scene.ContentMask::new(
      @scene.Bounds::new(3.0, 3.0, 234.0, 234.0),
      corner_radii=@scene.Corners::all(36.0),
      corner_shape=Continuous,
    ),
  )
}

///|
test "overflow_hidden：子元素的裁剪区域是父元素边框以内" {
  let window = draw(
    @ui.div()
    .w(100.0)
    .h(50.0)
    .border(2.0)
    .overflow_hidden()
    .child(@ui.div().w(300.0).h(10.0).bg(color(1))),
  )
  assert_eq(quad_of(window, color(1)).content_mask.bounds, {
    x: 2.0,
    y: 2.0,
    width: 96.0,
    height: 46.0,
  })
}

///|
test "纵向滚动：内容不撑大容器，偏移超出范围时收回到最大值" {
  let scroll = @ui.ScrollHandle::new()
  scroll.scroll_to(500.0)
  let list = @ui.div()
    .h(100.0)
    .flex_col()
    .overflow_y_scroll(scroll)
    .bg(color(20))
  for i in 0..<10 {
    // 列表项不能随容器收缩，否则会被挤进 100 的高度里
    list.child(@ui.div().h(30.0).flex_none().bg(color(i.reinterpret_as_uint())))
    |> ignore
  }
  let window = draw(@ui.div().w(80.0).child(list))
  assert_eq(bounds_of(window, color(20)).height, 100.0)
  assert_eq(scroll.max_offset(), 200.0)
  assert_eq(scroll.offset(), 200.0)
  // 第 i 项在 30i - 200：第 6 项一半露在顶部，裁剪区域是容器
  let partial = quad_of(window, color(6))
  assert_eq(partial.bounds.y, -20.0)
  assert_eq(partial.content_mask.bounds, {
    x: 0.0,
    y: 0.0,
    width: 80.0,
    height: 100.0,
  })
  assert_eq(bounds_of(window, color(8)).y, 40.0)
  // 完全滚出可视区域的第 0~5 项不进场景：容器 + 第 6~9 项 + 滚动条滑块
  assert_eq(window.scene().quads().length(), 6)
  // 滑块在右侧，长度为可视比例 100 / 300，滚到底时贴着轨道下端
  let quads = window.scene().quads()
  let thumb = quads[quads.length() - 1].bounds
  assert_eq(thumb.x, 71.0)
  assert_true((thumb.height - 94.0 / 3.0).abs() < 0.01)
  assert_true((thumb.y + thumb.height - 97.0).abs() < 0.01)
}

///|
test "块级元素放在 flex 行里，里面的文字按最大内容宽度排成一行" {
  let app = fonts()
  let window = draw(
    @ui.div()
    .flex_row()
    .justify_between()
    .line_height(20.0)
    .child(@ui.div().bg(color(1)).child("组件演示 Components"))
    .child(@ui.div().bg(color(2)).child("新建项目")),
    app~,
  )
  // chicle 的块级算法会把这里压成一字一行；按纵向 flex 布局则保持单行
  assert_eq(bounds_of(window, color(1)).height, 20.0)
  assert_eq(bounds_of(window, color(2)).height, 20.0)
  assert_true(bounds_of(window, color(1)).width > 100.0)
}

///|
test "文字：纵向容器交叉轴居中时，块级文字元素按内容宽度居中，不被拉满整行" {
  let app = fonts()
  let window = draw(
    @ui.div()
    .size_full()
    .flex_col()
    .items_center()
    .child(@ui.div().bg(color(1)).child("居中 Centered")),
    app~,
  )
  let label = bounds_of(window, color(1))
  assert_true(label.width > 0.0 && label.width < 200.0)
  assert_true((label.x - (400.0 - label.width) / 2.0).abs() <= 1.0)
}

///|
test "块级容器的子元素不随容器收缩，超出部分照常排在下面" {
  let window = draw(
    @ui.div()
    .h(50.0)
    .child(@ui.div().h(40.0).bg(color(1)))
    .child(@ui.div().h(40.0).bg(color(2))),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 0.0,
    y: 0.0,
    width: 400.0,
    height: 40.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 0.0,
    y: 40.0,
    width: 400.0,
    height: 40.0,
  })
}

///|
/// 弹出框、下拉菜单的根（gpui-kit 的 `Popup`）：块级容器，里面是触发元素、不占位的
/// 绝对定位元素（量尺、弹层）。下面两个测试的期望值取自 taffy 0.15.0（GPUI 用的
/// 版本）对同一棵树的块级布局。
fn popup_root(trigger : @ui.Div) -> @ui.Div {
  @ui.div()
  .bg(color(1))
  .child(trigger)
  .child(@ui.div().absolute().w(0.0).h(0.0))
  .child(@ui.div().absolute().top(0.0).left(0.0).size_full().bg(color(3)))
  .child(@ui.div().absolute().bg(color(4)).child(@ui.div().w(80.0).h(40.0)))
}

///|
/// 按钮：横向 flex，内边距 16 / 8，里面一个 30 × 14 的标签，所以是 62 × 30。
fn popup_trigger() -> @ui.Div {
  @ui.div()
  .flex()
  .items_center()
  .justify_center()
  .px(16.0)
  .py(8.0)
  .bg(color(2))
  .child(@ui.div().w(30.0).h(14.0))
}

///|
test "块级容器在 flex 行里：宽度是内容的最宽处，绝对定位的子元素不撑大它" {
  let window = draw(
    @ui.div()
    .size_full()
    .flex_row()
    .child(popup_root(popup_trigger()))
    .child(@ui.div().w(100.0).h(20.0).bg(color(5))),
  )
  // 宽度是触发元素的 62；高度是交叉轴，随这一行拉伸到 300
  assert_eq(bounds_of(window, color(1)), {
    x: 0.0,
    y: 0.0,
    width: 62.0,
    height: 300.0,
  })
  // 触发元素占满根的内容宽度
  assert_eq(bounds_of(window, color(2)), {
    x: 0.0,
    y: 0.0,
    width: 62.0,
    height: 30.0,
  })
  // 绝对定位的元素按根的边框盒量尺寸，不占位；80 × 40 的弹层不撑大根
  assert_eq(bounds_of(window, color(3)), {
    x: 0.0,
    y: 0.0,
    width: 62.0,
    height: 300.0,
  })
  let layer = bounds_of(window, color(4))
  assert_eq((layer.width, layer.height), (80.0, 40.0))
  assert_eq(bounds_of(window, color(5)), {
    x: 62.0,
    y: 0.0,
    width: 100.0,
    height: 20.0,
  })
  // 不拉伸时高度就是内容的高度；靠终点边排也不改变宽度
  let window = draw(
    @ui.div()
    .size_full()
    .flex_row()
    .items_start()
    .justify_end()
    .child(popup_root(popup_trigger()))
    .child(@ui.div().w(300.0).h(20.0).bg(color(5))),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 38.0,
    y: 0.0,
    width: 62.0,
    height: 30.0,
  })
  let layer = bounds_of(window, color(4))
  assert_eq((layer.width, layer.height), (80.0, 40.0))
}

///|
test "块级容器在纵向 flex 里：占满一行，里面的子元素也占满" {
  let window = draw(
    @ui.div().size_full().flex_col().child(popup_root(popup_trigger())),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 0.0,
    y: 0.0,
    width: 400.0,
    height: 30.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 0.0,
    y: 0.0,
    width: 400.0,
    height: 30.0,
  })
  let layer = bounds_of(window, color(4))
  assert_eq((layer.width, layer.height), (80.0, 40.0))
  // 交叉轴不拉伸：根只有内容宽，居中；子元素照样占满根
  let window = draw(
    @ui.div()
    .size_full()
    .flex_col()
    .items_center()
    .child(popup_root(popup_trigger())),
  )
  assert_eq(bounds_of(window, color(1)), {
    x: 169.0,
    y: 0.0,
    width: 62.0,
    height: 30.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 169.0,
    y: 0.0,
    width: 62.0,
    height: 30.0,
  })
  // 父元素是块级容器、宽度按内容定（在 flex 行里）时也一样：根占满父元素
  let window = draw(
    @ui.div()
    .size_full()
    .flex_row()
    .items_start()
    .child(
      @ui.div()
      .bg(color(5))
      .child(popup_root(popup_trigger()))
      .child(@ui.div().w(100.0).h(20.0).bg(color(6))),
    ),
  )
  assert_eq(bounds_of(window, color(5)), {
    x: 0.0,
    y: 0.0,
    width: 100.0,
    height: 50.0,
  })
  assert_eq(bounds_of(window, color(1)), {
    x: 0.0,
    y: 0.0,
    width: 100.0,
    height: 30.0,
  })
  assert_eq(bounds_of(window, color(2)), {
    x: 0.0,
    y: 0.0,
    width: 100.0,
    height: 30.0,
  })
  assert_eq(bounds_of(window, color(6)), {
    x: 0.0,
    y: 30.0,
    width: 100.0,
    height: 20.0,
  })
}

///|
test "文字：容器限宽时自动换行，父元素高度随行数增长" {
  let app = fonts()
  let content = "敏捷的棕色狐狸跳过了懒狗 The quick brown fox jumps over the lazy dog"
  let window = draw(
    @ui.div()
    .flex_col()
    .child(
      @ui.div()
      .w(120.0)
      .bg(color(1))
      .text_size(14.0)
      .line_height(20.0)
      .child(content),
    ),
    app~,
  )
  let lines = app
    .text_system()
    .layout(
      content,
      @text.TextStyle::new(font_size=14.0, line_height=20.0),
      wrap_width=120.0,
    )
    .line_count()
  assert_true(lines >= 3)
  assert_eq(bounds_of(window, color(1)).height, Float::from_int(lines) * 20.0)
}

///|
test "文字：flex 行里按内容宽度排开，颜色从祖先继承" {
  let app = fonts()
  let window = draw(
    @ui.div()
    .flex_row()
    .text_color(@scene.rgb(0xFF0000U))
    .child(@ui.div().bg(color(1)).child("OK"))
    .child(@ui.div().flex_1().h(10.0).bg(color(2))),
    app~,
  )
  let label = bounds_of(window, color(1))
  assert_true(label.width > 0.0 && label.width < 40.0)
  assert_eq(bounds_of(window, color(2)).x, label.width)
  let sprites = window.scene().sprites()
  assert_eq(sprites.length(), 2)
  assert_eq(sprites[0].color, @scene.rgb(0xFF0000U))
}

///|
struct Counter {
  count : Int32
}

///|
impl @ui.Render for Counter with fn render(self, _window, _cx) {
  @ui.div().w(Float::from_int(self.count * 10)).h(5.0).bg(color(7)).into_any()
}

///|
test "视图：每次绘制都调用 render，位置与普通元素一致" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let counter = app.new_entity(_ => Counter::{ count: 4, })
  window.draw(@ui.div().p(3.0).child(counter).into_any(), 100.0, 100.0, 1.0)
  assert_eq(bounds_of(window, color(7)), {
    x: 3.0,
    y: 3.0,
    width: 40.0,
    height: 5.0,
  })
}

///|
test "圆角容器 overflow_hidden：子元素的遮罩带圆角，半径按边框宽度收缩" {
  let window = draw(
    @ui.div()
    .w(100.0)
    .h(50.0)
    .rounded(10.0)
    .border(2.0)
    .overflow_hidden()
    .child(@ui.div().w(300.0).h(10.0).bg(color(1))),
  )
  assert_eq(
    quad_of(window, color(1)).content_mask,
    @scene.ContentMask::new(
      @scene.Bounds::new(2.0, 2.0, 96.0, 46.0),
      corner_radii=@scene.Corners::all(8.0),
    ),
  )
}

///|
test "滚动条：拖动滑块按比例滚动，拖出容器也跟随，不触发下面内容的点击" {
  let scroll = @ui.ScrollHandle::new()
  let clicks = Ref(0)
  let root = () => {
    let list = @ui.div().h(100.0).flex_col().overflow_y_scroll(scroll)
    for i in 0..<10 {
      list.child(
        @ui.div()
        .id("row-\{i}")
        .h(30.0)
        .flex_none()
        .on_click((_, _, _) => clicks.val += 1),
      )
      |> ignore
    }
    @ui.div().w(80.0).child(list).into_any()
  }
  let window = @ui.Window::new(@ui.App::new())
  window.draw(root(), 400.0, 300.0, 1.0)
  // 滑块在 x = 71..77，y = 3 起，长 94 / 3；可移动距离 94 - 94 / 3
  press_at(window, 74.0, 10.0)
  assert_true(scroll.is_dragging())
  let travel : Float = 94.0 - 94.0 / 3.0
  move_to(window, 74.0, 10.0 + travel / 2.0)
  assert_true((scroll.offset() - 100.0).abs() < 0.01)
  // 拖出容器下方：停在最底
  move_to(window, 300.0, 280.0)
  assert_eq(scroll.offset(), 200.0)
  release_at(window, 300.0, 280.0)
  assert_true(!scroll.is_dragging())
  assert_eq(clicks.val, 0)
  // 不在滑块上按下照常点到列表项
  window.draw(root(), 400.0, 300.0, 1.0)
  press_at(window, 20.0, 50.0)
  release_at(window, 20.0, 50.0)
  assert_eq(clicks.val, 1)
}

///|
test "SVG 图标：按元素尺寸放大到设备像素，颜色继承文字颜色，也可单独指定" {
  let icon =
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    #|<circle cx="12" cy="12" r="10" fill="black"/></svg>
  let window = draw(
    @ui.div()
    .p(10.0)
    .flex_row()
    .gap(4.0)
    .text_color(color(1))
    .child(@ui.svg(icon).size(16.0))
    .child(@ui.svg(icon).size(16.0).text_color(color(2))),
    scale=2.0,
  )
  let sprites = window.scene().sprites()
  assert_eq(sprites.length(), 2)
  assert_eq(sprites[0].bounds, @scene.Bounds::new(20.0, 20.0, 32.0, 32.0))
  assert_eq(sprites[0].color, color(1))
  assert_eq(sprites[1].bounds.x, 60.0)
  assert_eq(sprites[1].color, color(2))
  // 同一图标、同一尺寸只光栅化一次
  assert_eq(sprites[1].tile, sprites[0].tile)
}

///|
test "canvas：绘制回调拿到布局后的位置，路径画在该位置" {
  let seen : Ref[@scene.Bounds?] = { val: None, }
  let window = draw(
    @ui.div()
    .p(8.0)
    .flex_row()
    .child(
      @ui.canvas((bounds, window) => {
        seen.val = Some(bounds)
        window.paint_path(
          @vector.Path::new()
          .move_to(0.0, 0.0)
          .line_to(20.0, 0.0)
          .line_to(20.0, 10.0)
          .close(),
          bounds.x,
          bounds.y,
          color(3),
        )
      })
      .w(40.0)
      .h(20.0),
    ),
  )
  assert_eq(seen.val, Some(@scene.Bounds::new(8.0, 8.0, 40.0, 20.0)))
  let sprite = window.scene().sprites()[0]
  assert_eq(sprite.bounds, @scene.Bounds::new(8.0, 8.0, 20.0, 10.0))
  assert_eq(sprite.color, color(3))
}

///|
test "underline 由子孙文字继承，按文字颜色画在文字下方；波浪下划线画成路径" {
  let window = draw(
    @ui.div()
    .text_color(color(4))
    .underline()
    .child(@ui.div().child("链接 link"))
    .child(
      @ui.canvas((bounds, window) => {
        window.paint_underline(
          bounds.x,
          bounds.y,
          bounds.width,
          color(5),
          wavy=true,
        )
      })
      .w(60.0)
      .h(4.0),
    ),
    app=fonts(),
  )
  let line = quad_of(window, color(4))
  assert_true(line.bounds.width > 20.0)
  let glyph = window.scene().sprites()[0].bounds
  assert_true(line.bounds.y >= glyph.y + glyph.height / 2.0)
  // 波浪线：一个精灵，宽度覆盖整段，高度是粗细的 4 倍
  let wave = window
    .scene()
    .sprites()
    .iter()
    .find_first(s => s.color == color(5))
    .unwrap()
  assert_true((wave.bounds.width - 60.0).abs() <= 2.0)
  // 抗锯齿边缘向外取整，上下各可能多出 1 像素
  assert_true(wave.bounds.height >= 4.0 && wave.bounds.height <= 6.0)
}

///|
test "纵向容器里的一行（图标 + 文字）：文字自己不缩窄，溢出行外；文字容器 min_w(0.0) 后折行，行高随之增长" {
  let app = fonts()
  let label = "组件 Components 布局"
  // `narrow`：文字包在一层清零最小宽度的容器里
  let draw_row = (narrow : Bool) => {
    let text = if narrow {
      @ui.div().min_w(0.0).child(label).into_any()
    } else {
      @ui.text(label).into_any()
    }
    draw(
      @ui.div()
      .w(120.0)
      .flex_col()
      .child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(10.0)
        .px(12.0)
        .py(8.0)
        .bg(color(1))
        .child(@ui.div().size(16.0).flex_none().bg(color(2)))
        .child(text),
      ),
      app~,
    )
  }
  let line_height = @ui.default_text.style.line_height
  let full = app.text_system().layout(label, @ui.default_text.style)

  // 直接放在行里：最小内容宽度就是文字的完整宽度，行放不下也不折行
  let plain = draw_row(false)
  let row = bounds_of(plain, color(1))
  // 布局结果取整到整像素
  assert_eq(row.height, (full.height() + 16.0).round())
  let (left, right, _) = text_align_extent(plain, @ui.default_text.color)
  assert_true(
    right > row.x + row.width,
    msg="文字右端 \{right} 没有超出行的右端 \{row.x + row.width}",
  )
  assert_true((left - (row.x + 12.0 + 16.0 + 10.0)).abs() <= 1.0)

  // 文字容器 min_w(0.0)：缩到行里剩下的宽度，文字折行，最后一行字形仍在背景以内
  let narrow = draw_row(true)
  let row = bounds_of(narrow, color(1))
  assert_true(row.height > line_height + 16.0 + 1.0)
  let mut bottom : Float = 0.0
  for s in narrow.scene().sprites() {
    bottom = bottom.max(s.bounds.bottom())
    assert_true(
      s.bounds.x + s.bounds.width <= row.x + row.width + 1.0,
      msg="字形右端 \{s.bounds.x + s.bounds.width} 超出行右端 \{row.x + row.width}",
    )
  }
  assert_true(
    bottom <= row.bottom(),
    msg="字形底边 \{bottom} 超出行底边 \{row.bottom()}",
  )
}

///|
test "文字的最小内容宽度等于最大内容宽度：按 min-content、max-content 单独布局的结果相同，宽度确定时才折行" {
  let app = fonts()
  let long = "I need to write this in Chinese, include the required line, and lay out a table with three data rows, followed by a moonbit code block."
  let style = @ui.default_text.style
  let full = app.text_system().layout(long, style)
  // 单独布局 `element`（可用空间 `w` x `h`），返回根容器的尺寸
  let measure = (
    element : @ui.AnyElement,
    w : @ui.AvailableSpace,
    h : @ui.AvailableSpace,
  ) => {
    let size : Ref[(Float, Float)] = Ref((0.0, 0.0))
    draw(
      @ui.div().child(
        hosted(_ => @ui.LayoutRoot::new(), element, width=w, height=h, size~),
      ),
      app~,
    )
    |> ignore
    size.val
  }
  let unwrapped = (full.width().ceil(), full.height().ceil())
  assert_true(full.line_count() == 1)
  for
    element in [
      @ui.text(long).into_any(),
      @ui.styled_text(long).into_any(),
      // 截短同样只在宽度确定时生效
      @ui.div().truncate().child(long).into_any(),
      @ui.div().flex().flex_row().child(long).into_any(),
    ] {
    let max_content = measure(element, MaxContent, MaxContent)
    assert_eq(max_content, unwrapped)
    assert_eq(measure(element, MinContent, MaxContent), unwrapped)
    assert_eq(measure(element, MinContent, MinContent), unwrapped)
  }
  // 宽度确定：按这个宽度折行，或截短
  let width : Float = 300.0
  let wrapped = app.text_system().layout(long, style, wrap_width=width)
  assert_true(wrapped.line_count() > 1)
  assert_eq(
    measure(@ui.text(long).into_any(), Definite(width), MaxContent),
    (width, wrapped.height().ceil()),
  )
  assert_eq(
    measure(
      @ui.div().truncate().child(long).into_any(),
      Definite(width),
      MaxContent,
    ),
    (width, full.height().ceil()),
  )
}

///|
test "滚动列表里的行（头像 + flex_1 文字列）：行高按实际宽度算，不被最小内容测量撑高" {
  let list = @ui.div()
    .flex_1()
    .flex_col()
    .overflow_y_scroll(@ui.ScrollHandle::new())
  for i in 0..<10 {
    list.child(
      @ui.div()
      .flex_none()
      .flex_row()
      .items_center()
      .gap(12.0)
      .py(10.0)
      .child(
        @ui.div().size(32.0).flex_none().bg(color(i.reinterpret_as_uint())),
      )
      .child(
        @ui.div()
        .flex_1()
        .flex_col()
        .child("提交了第 \{i + 1} 个变更")
        .child("feat: 元素树、flex 布局与滚动"),
      ),
    )
    |> ignore
  }
  let window = draw(
    @ui.div()
    .size_full()
    .flex_col()
    .child(
      @ui.div()
      .flex_1()
      .min_h(0.0)
      .flex_row()
      .gap(16.0)
      .child(@ui.div().flex_1().min_h(0.0).flex_col().p(16.0).child(list))
      .child(@ui.div().w(100.0).flex_none()),
    ),
    width=600.0,
    height=400.0,
    app=fonts(),
  )
  // 两行文字约 40 高，加内边距 20：每行约 60，头像依次往下排
  let first = bounds_of(window, color(0))
  let second = bounds_of(window, color(1))
  assert_true(first.y < 40.0, msg="第一个头像在 \{first.y}")
  assert_true(second.y - first.y < 80.0, msg="行高 \{second.y - first.y}")
}

///|
/// `width` x `height` 的不透明 PNG。
fn png_source(key : String, width : Int32, height : Int32) -> @ui.ImageSource {
  let image = @moonimage.Image::of(
    width,
    height,
    Rgba8,
    Bytes::make(width * height * 4, b'\xFF'),
  ) catch {
    _ => abort("构造图片失败")
  }
  let bytes = @moonimage.encode(image, Png) catch { _ => abort("编码失败") }
  Data(key~, bytes~)
}

///|
test "img：后台解码，加载期间不画；解完窗口变脏，重绘后按像素尺寸摆放" {
  let app = @ui.App::new()
  let wide = png_source("wide", 40, 20)
  let root = () => {
    @ui.div()
    .p(10.0)
    .flex_row()
    .items_start()
    .gap(10.0)
    .child(@ui.img(wide))
    .child(@ui.img(wide).w(100.0))
  }
  let window = draw(root(), scale=2.0, app~)
  assert_eq(window.scene().images().length(), 0)
  assert_eq(window.image_size(wide), None)
  assert_false(window.is_dirty())
  app.wait_background()
  assert_true(window.is_dirty())
  window.draw(root().into_any(), 400.0, 300.0, 2.0)
  let images = window.scene().images()
  assert_eq(images.length(), 2)
  assert_eq(images[0].bounds, @scene.Bounds::new(20.0, 20.0, 80.0, 40.0))
  assert_eq(images[1].bounds, @scene.Bounds::new(120.0, 20.0, 200.0, 100.0))
  // 两个元素用同一来源：只解码、登记一次
  assert_eq(images[1].image, images[0].image)
  assert_eq(window.atlas().image_ids().length(), 1)
}

///|
test "img：Contain 整张放进元素并居中，Cover 铺满后由元素的圆角遮罩裁剪" {
  let app = @ui.App::new()
  let wide = png_source("wide", 40, 20)
  let root = () => {
    @ui.div()
    .flex_row()
    .child(@ui.img(wide).size(60.0))
    .child(@ui.img(wide).size(60.0).object_fit(Cover).rounded(8.0))
  }
  let window = draw(root(), app~)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  let images = window.scene().images()
  assert_eq(images[0].bounds, @scene.Bounds::new(0.0, 15.0, 60.0, 30.0))
  assert_eq(images[1].bounds, @scene.Bounds::new(30.0, 0.0, 120.0, 60.0))
  assert_eq(
    images[1].content_mask,
    @scene.ContentMask::new(
      @scene.Bounds::new(60.0, 0.0, 60.0, 60.0),
      corner_radii=@scene.Corners::all(8.0),
    ),
  )
}

///|
test "img：release_image 释放图集里的图片，再用到时重新解码；加载中释放会取消解码" {
  let app = @ui.App::new()
  let source = png_source("icon", 8, 8)
  let root = () => @ui.div().child(@ui.img(source))
  let window = draw(root(), app~)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  let first = window.scene().images()[0].image
  window.release_image(source)
  assert_eq(window.atlas().image_ids().length(), 0)
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(window.scene().images().length(), 0)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_true(window.scene().images()[0].image != first)
  let other = png_source("other", 4, 4)
  window.draw(@ui.div().child(@ui.img(other)).into_any(), 400.0, 300.0, 1.0)
  window.release_image(other)
  app.wait_background()
  assert_eq(window.atlas().image_ids().length(), 1)
  assert_false(window.is_dirty())
}

///|
test "img：加载超过 200 ms 才显示 loading；解不出来时显示 fallback 并记下原因" {
  let app = @ui.App::new()
  let now = Ref(1000.0)
  app.set_clock(() => now.val)
  let good = png_source("good", 10, 10)
  let broken : @ui.ImageSource = Data(key="broken", bytes=b"not a png")
  let root = () => {
    @ui.div()
    .flex_row()
    .items_start()
    .child(@ui.img(good).size(30.0).loading(@ui.div().size_full().bg(color(1))))
    .child(
      @ui.img(broken)
      .size(20.0)
      .loading(@ui.div().size_full().bg(color(2)))
      .fallback(@ui.div().size_full().bg(color(3))),
    )
  }
  // 刚开始加载：什么也不画，约好 200 ms 后重绘
  let window = draw(root(), app~)
  for quad in window.scene().quads() {
    assert_true(
      quad.background != Solid(color(1)) && quad.background != Solid(color(2)),
    )
  }
  assert_eq(window.next_frame_at(), Some(1200.0))
  now.val = 1250.0
  assert_true(window.advance_time())
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  assert_eq(
    bounds_of(window, color(1)),
    @scene.Bounds::new(0.0, 0.0, 30.0, 30.0),
  )
  assert_eq(
    bounds_of(window, color(2)),
    @scene.Bounds::new(30.0, 0.0, 20.0, 20.0),
  )
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  let images = window.scene().images()
  assert_eq(images.length(), 1)
  assert_eq(images[0].bounds, @scene.Bounds::new(0.0, 0.0, 30.0, 30.0))
  assert_true(window.image_error(broken) is Some(_))
  assert_eq(
    bounds_of(window, color(3)),
    @scene.Bounds::new(30.0, 0.0, 20.0, 20.0),
  )
  for quad in window.scene().quads() {
    assert_true(
      quad.background != Solid(color(1)) && quad.background != Solid(color(2)),
    )
  }
}

///|
test "img：Rgba 来源不经过解码，第一帧就画出；像素数不符时记下原因" {
  let app = @ui.App::new()
  let generated : @ui.ImageSource = Rgba(
    key="generated",
    width=6,
    height=3,
    pixels=Bytes::make(6 * 3 * 4, b'\x80'),
  )
  let bad : @ui.ImageSource = Rgba(key="bad", width=6, height=3, pixels=b"\x00")
  let window = draw(
    @ui.div()
    .flex_row()
    .items_start()
    .child(@ui.img(generated))
    .child(@ui.img(bad)),
    app~,
  )
  let images = window.scene().images()
  assert_eq(images.length(), 1)
  assert_eq(images[0].bounds, @scene.Bounds::new(0.0, 0.0, 6.0, 3.0))
  assert_true(window.image_error(bad) is Some(_))
}

///|
test "truncate：子孙文字只排一行，超宽截短；flex 行里能缩窄，带 max_w 的标签夹在最大宽度" {
  let app = fonts()
  let long = "在 notes.md 末尾加一行“第三行”，再用一句话说明改了什么。"
  let window = draw(
    @ui.div()
    .w(300.0)
    .flex_col()
    .child(
      // 侧栏标题：flex_1 + min_w(0) 缩到剩下的宽度，截短的属性传给孙子
      @ui.div()
      .flex_row()
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .line_height(20.0)
        .truncate()
        .bg(color(1))
        .child(@ui.div().child(long)),
      )
      .child(@ui.div().flex_none().w(40.0).h(10.0).bg(color(2))),
    )
    .child(
      // 胶囊：自己不伸缩，标签夹在 max_w，后面的部分不截短
      @ui.div()
      .flex_row()
      .child(
        @ui.div()
        .flex_none()
        .flex_row()
        .child(
          @ui.div()
          .min_w(0.0)
          .max_w(120.0)
          .line_height(16.0)
          .truncate()
          .bg(color(3))
          .child(long),
        )
        .child(@ui.div().flex_none().w(30.0).h(16.0).bg(color(4))),
      ),
    )
    .child(
      // 放得下时宽度就是文字宽度
      @ui.div()
      .flex_row()
      .child(@ui.div().line_height(16.0).truncate().bg(color(5)).child("short")),
    ),
    app~,
  )
  let title = bounds_of(window, color(1))
  assert_eq((title.width, title.height), (260.0, 20.0))
  let label = bounds_of(window, color(3))
  // 标签宽度是截短后文字的宽度，不超过 max_w；后面的部分紧跟着
  assert_true(label.width <= 120.0 && label.width > 60.0)
  assert_eq(label.height, 16.0)
  assert_eq(bounds_of(window, color(4)).x, label.x + label.width)
  let short = bounds_of(window, color(5))
  let style = { ..@ui.default_text.style, line_height: 16.0, }
  assert_eq(
    short.width,
    app.text_system().layout("short", style).width().ceil(),
  )
  // 字形都画在各自的一行里，没有越过右边缘
  let sprites = window.scene().sprites()
  assert_true(!sprites.is_empty())
  for sprite in sprites {
    let b = sprite.bounds
    let row = if b.y < 18.0 {
      title
    } else if b.y < 34.0 {
      label
    } else {
      short
    }
    assert_true(b.x + b.width <= row.x + row.width + 1.0)
    assert_true(
      b.y >= row.y - 2.0 && b.y + b.height <= row.y + row.height + 2.0,
    )
  }
}

///|
test "img：shrink_to_fit 超宽的图片按宽高比缩到父元素宽度，窄的不放大，都靠起始边" {
  let app = @ui.App::new()
  let wide = png_source("wide", 400, 200)
  let narrow = png_source("narrow", 40, 20)
  let root = () => {
    @ui.div()
    .w(300.0)
    .flex_col()
    .gap(10.0)
    .child(@ui.img(wide).shrink_to_fit())
    .child(@ui.img(narrow).shrink_to_fit())
    // 在换行的 flex 行里：一行放不下两张时各自缩窄，高度跟着算
    .child(
      @ui.div()
      .flex_row()
      .flex_wrap()
      .gap(10.0)
      .child(@ui.img(narrow).shrink_to_fit())
      .child(@ui.img(wide).shrink_to_fit()),
    )
  }
  let window = draw(root(), app~)
  app.wait_background()
  window.draw(root().into_any(), 400.0, 300.0, 1.0)
  let bounds = window.scene().images().map(i => i.bounds)
  assert_eq(bounds[0], @scene.Bounds::new(0.0, 0.0, 300.0, 150.0))
  assert_eq(bounds[1], @scene.Bounds::new(0.0, 160.0, 40.0, 20.0))
  assert_eq(bounds[2], @scene.Bounds::new(0.0, 190.0, 40.0, 20.0))
  // 400 宽的图在 300 宽的行里放不下 40 + 间距 10 + 400：换到下一行，缩成 300 宽
  assert_eq(bounds[3], @scene.Bounds::new(0.0, 220.0, 300.0, 150.0))
}

///|
/// 小标题 + `flex_1` 的折行容器（组件展示页的一行）：`n` 个带文字的标签。
fn labeled_wrap_row(n : Int32) -> @ui.Div {
  let content = @ui.div()
    .flex()
    .flex_row()
    .flex_wrap()
    .gap(8.0)
    .flex_1()
    .min_w(0.0)
    .bg(color(2))
  for i in 0..<n {
    content.child(
      @ui.div()
      .flex()
      .flex_row()
      .items_center()
      .flex_none()
      .px(8.0)
      .border(1.0)
      .line_height(18.0)
      .bg(color(10 + i.reinterpret_as_uint()))
      .child("标签\{i}"),
    )
    |> ignore
  }
  @ui.div()
  .flex()
  .flex_row()
  .items_center()
  .gap(8.0)
  .bg(color(1))
  .child(@ui.div().w(64.0).flex_none().child("小标题"))
  .child(content)
}

///|
test "flex_1 的折行容器：高度按最终宽度排出的行数算，每项只拉伸到所在行的高度" {
  let app = fonts()
  for n in [4, 9] {
    let window = draw(
      @ui.div()
      .w(400.0)
      .flex()
      .flex_row()
      .items_start()
      .child(
        @ui.div()
        .flex()
        .flex_col()
        .flex_1()
        .min_w(0.0)
        .child(labeled_wrap_row(n)),
      ),
      app~,
    )
    let content = bounds_of(window, color(2))
    assert_eq(content.width, 328.0)
    let tops : Array[Float] = []
    for i in 0..<n {
      let item = bounds_of(window, color(10 + i.reinterpret_as_uint()))
      // 一行文字 18 + 上下边框各 1
      assert_eq(item.height, 20.0)
      assert_true(item.y + item.height <= content.y + content.height)
      if !tops.contains(item.y) {
        tops.push(item.y)
      }
    }
    // 4 项一行放得下；9 项折成两行。原先 flex_1 先按基准宽度量出的高度偏大，
    // 伸到最终宽度后不再改小，每项还被拉伸到整个容器的高度
    let lines = Float::from_int(tops.length())
    assert_eq(tops.length(), if n == 4 { 1 } else { 2 })
    assert_eq(content.height, lines * 20.0 + (lines - 1.0) * 8.0)
    assert_eq(bounds_of(window, color(1)).height, content.height)
  }
}
