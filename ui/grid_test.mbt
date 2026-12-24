// 网格布局对照 CSS Grid 的预期。每个格子用自己的颜色，绘制后按颜色找回矩形。

///|
fn cell(i : UInt32) -> @ui.Div {
  @ui.div().bg(color(i))
}

///|
/// 格子的 (x, y, 宽, 高)，取到 0.01 像素。
fn cell_rect(
  window : @ui.Window,
  i : UInt32,
) -> (Double, Double, Double, Double) {
  let b = bounds_of(window, color(i))
  let near = (v : Float) => (v.to_double() * 100.0).round() / 100.0
  (near(b.x), near(b.y), near(b.width), near(b.height))
}

///|
test "网格：固定列和比例列分剩下的宽度，行高取这一行最高的，间距不算在两头" {
  let window = draw(
    @ui.div()
    .w(400.0)
    .gap_x(10.0)
    .gap_y(6.0)
    .grid_template_cols([Fixed(100.0), Fr(1.0), Fr(3.0)])
    .children([
      cell(1).h(20.0),
      cell(2).h(30.0),
      cell(3),
      cell(4).h(10.0),
      cell(5).h(10.0),
    ]),
  )
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 100.0, 20.0))
  assert_eq(cell_rect(window, 2), (110.0, 0.0, 70.0, 30.0))
  // 没给高度的撑满这一行
  assert_eq(cell_rect(window, 3), (190.0, 0.0, 210.0, 30.0))
  assert_eq(cell_rect(window, 4), (0.0, 36.0, 100.0, 10.0))
  assert_eq(cell_rect(window, 5), (110.0, 36.0, 70.0, 10.0))
}

///|
test "网格：等宽列不被内容撑开，`Fr` 列会；按内容的列取最宽的一格" {
  let wide = () => {
    @ui.div().bg(color(1)).h(10.0).child(@ui.div().w(250.0).h(10.0))
  }
  let even = draw(
    @ui.div()
    .w(300.0)
    .grid_cols(3)
    .children([wide(), cell(2).h(10.0), cell(3).h(10.0)]),
  )
  assert_eq(cell_rect(even, 1), (0.0, 0.0, 100.0, 10.0))
  assert_eq(cell_rect(even, 2), (100.0, 0.0, 100.0, 10.0))
  let pushed = draw(
    @ui.div()
    .w(300.0)
    .grid_template_cols([Repeat(3, [Fr(1.0)])])
    .children([wide(), cell(2).h(10.0), cell(3).h(10.0)]),
  )
  assert_eq(cell_rect(pushed, 1), (0.0, 0.0, 250.0, 10.0))
  assert_eq(cell_rect(pushed, 2), (250.0, 0.0, 25.0, 10.0))
  let form = draw(
    @ui.div()
    .w(300.0)
    .grid_template_cols([Content, Fr(1.0)])
    .children([
      cell(1).child(@ui.div().w(40.0).h(10.0)),
      cell(2).h(10.0),
      cell(3).child(@ui.div().w(70.0).h(24.0)),
      cell(4),
    ]),
  )
  assert_eq(cell_rect(form, 1), (0.0, 0.0, 70.0, 10.0))
  assert_eq(cell_rect(form, 2), (70.0, 0.0, 230.0, 10.0))
  assert_eq(cell_rect(form, 4), (70.0, 10.0, 230.0, 24.0))
}

///|
test "网格：文字在列里折行并撑高这一行" {
  let app = fonts()
  let long = "这一格的文字比列宽长得多，要折成好几行，旁边的格子跟着变高"
  let window = draw(
    @ui.div().w(200.0).grid_cols(2).children([cell(1).child(long), cell(2)]),
    app~,
  )
  let laid = app
    .text_system()
    .layout(long, @ui.default_text.style, wrap_width=100.0)
  assert_true(laid.line_count() > 1)
  let height = laid.height().to_double()
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 100.0, height))
  assert_eq(cell_rect(window, 2), (100.0, 0.0, 100.0, height))
}

///|
test "网格：按最小宽度自动填充，放得下几列放几列；不够一行时 auto_fill 留空、auto_fit 撑满" {
  let items = (count : Int32) => {
    Array::makei(count, i => cell(1U + i.reinterpret_as_uint()).h(10.0))
  }
  let fill = (width : Float, count : Int32) => {
    draw(
      @ui.div()
      .w(width)
      .gap(10.0)
      .grid_cols_auto_fill(100.0)
      .children(items(count)),
      width=800.0,
    )
  }
  // 350 放得下 3 列（320），放不下 4 列（430）
  let window = fill(350.0, 4)
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 110.0, 10.0))
  assert_eq(cell_rect(window, 3), (240.0, 0.0, 110.0, 10.0))
  assert_eq(cell_rect(window, 4), (0.0, 20.0, 110.0, 10.0))
  // 刚好 4 列
  assert_eq(cell_rect(fill(430.0, 4), 4), (330.0, 0.0, 100.0, 10.0))
  // 比一列的最小宽度还窄：一列，溢出
  assert_eq(cell_rect(fill(60.0, 2), 2), (0.0, 20.0, 100.0, 10.0))
  // 只有两个：空着的第三列照样占位置
  assert_eq(cell_rect(fill(350.0, 2), 2), (120.0, 0.0, 110.0, 10.0))
  let fit = draw(
    @ui.div().w(350.0).gap(10.0).grid_cols_auto_fit(100.0).children(items(2)),
  )
  assert_eq(cell_rect(fit, 1), (0.0, 0.0, 170.0, 10.0))
  assert_eq(cell_rect(fit, 2), (180.0, 0.0, 170.0, 10.0))
}

///|
test "网格：跨行跨列、指定起止线和负数线号，自动放置的绕开它们" {
  let window = draw(
    @ui.div()
    .w(400.0)
    .grid_cols(4)
    .grid_auto_rows([Fixed(20.0)])
    .children([
      cell(1).col_span_full(),
      cell(2).col_span(2),
      cell(3).row_span(2),
      cell(4),
      // 上一行还剩第 1、2 格
      cell(5),
      cell(6).col_start(-3).col_end(-1).row_start(4),
      cell(7).col_end(3).col_span(2).row_start(5).row_end(7),
    ]),
  )
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 400.0, 20.0))
  assert_eq(cell_rect(window, 2), (0.0, 20.0, 200.0, 20.0))
  assert_eq(cell_rect(window, 3), (200.0, 20.0, 100.0, 40.0))
  assert_eq(cell_rect(window, 4), (300.0, 20.0, 100.0, 20.0))
  assert_eq(cell_rect(window, 5), (0.0, 40.0, 100.0, 20.0))
  assert_eq(cell_rect(window, 6), (200.0, 60.0, 200.0, 20.0))
  assert_eq(cell_rect(window, 7), (0.0, 80.0, 200.0, 40.0))
}

///|
test "网格：放不下的跨列留出空格子，dense 回头填上；空网格没有高度" {
  let build = (dense : Bool) => {
    let grid = @ui.div()
      .w(300.0)
      .grid_cols(3)
      .grid_auto_rows([Fixed(10.0)])
      .children([
        cell(1),
        cell(2).col_span(3),
        cell(3),
        cell(4).col_start(3),
        cell(5),
      ])
    draw(if dense { grid.grid_flow_row_dense() } else { grid })
  }
  let sparse = build(false)
  assert_eq(cell_rect(sparse, 2), (0.0, 10.0, 300.0, 10.0))
  assert_eq(cell_rect(sparse, 3), (0.0, 20.0, 100.0, 10.0))
  assert_eq(cell_rect(sparse, 4), (200.0, 20.0, 100.0, 10.0))
  assert_eq(cell_rect(sparse, 5), (0.0, 30.0, 100.0, 10.0))
  let dense = build(true)
  assert_eq(cell_rect(dense, 3), (100.0, 0.0, 100.0, 10.0))
  assert_eq(cell_rect(dense, 4), (200.0, 0.0, 100.0, 10.0))
  assert_eq(cell_rect(dense, 5), (0.0, 20.0, 100.0, 10.0))
  let empty = draw(
    @ui.div()
    .w(100.0)
    .flex_col()
    .children([
      cell(1).grid_cols_auto_fill(30.0).pt(4.0),
      cell(2).grid_cols(2).children([cell(3).h(8.0)]),
    ]),
  )
  assert_eq(cell_rect(empty, 1), (0.0, 0.0, 100.0, 4.0))
  // 只填了第一格
  assert_eq(cell_rect(empty, 2), (0.0, 4.0, 100.0, 8.0))
  assert_eq(cell_rect(empty, 3), (0.0, 4.0, 50.0, 8.0))
}

///|
test "网格：逐列填充，模板以外的列用 grid_auto_cols 轮着来" {
  let window = draw(
    @ui.div()
    .w(400.0)
    .grid_flow_col()
    .grid_template_rows([Fixed(10.0), Fixed(20.0)])
    .grid_auto_cols([Fixed(50.0), Fixed(30.0)])
    .children(Array::makei(5, i => cell(1U + i.reinterpret_as_uint()))),
  )
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 50.0, 10.0))
  assert_eq(cell_rect(window, 2), (0.0, 10.0, 50.0, 20.0))
  assert_eq(cell_rect(window, 3), (50.0, 0.0, 30.0, 10.0))
  assert_eq(cell_rect(window, 5), (80.0, 0.0, 50.0, 10.0))
}

///|
test "网格：格子里的对齐和各行各列整体的对齐" {
  let box = (i : UInt32) => cell(i).w(20.0).h(10.0)
  let window = draw(
    @ui.div()
    .w(200.0)
    .grid_cols(2)
    .grid_auto_rows([Fixed(30.0)])
    .justify_items_center()
    .items_center()
    .children([
      box(1),
      box(2).justify_self_end().self_end(),
      box(3).justify_self_start().self_start(),
      cell(4).justify_self_stretch().self_stretch(),
    ]),
  )
  assert_eq(cell_rect(window, 1), (40.0, 10.0, 20.0, 10.0))
  assert_eq(cell_rect(window, 2), (180.0, 20.0, 20.0, 10.0))
  assert_eq(cell_rect(window, 3), (0.0, 30.0, 20.0, 10.0))
  assert_eq(cell_rect(window, 4), (100.0, 30.0, 100.0, 30.0))
  let spread = draw(
    @ui.div()
    .w(200.0)
    .h(100.0)
    .grid_template_cols([Fixed(40.0), Fixed(40.0)])
    .grid_auto_rows([Fixed(20.0)])
    .justify_between()
    .content_end()
    .children([cell(1), cell(2), cell(3)]),
  )
  assert_eq(cell_rect(spread, 1), (0.0, 60.0, 40.0, 20.0))
  assert_eq(cell_rect(spread, 2), (160.0, 60.0, 40.0, 20.0))
  assert_eq(cell_rect(spread, 3), (0.0, 80.0, 40.0, 20.0))
}

///|
test "网格：嵌套，里层按自己那一格的宽度算；放在 flex 里能缩窄" {
  let window = draw(
    @ui.div()
    .w(420.0)
    .flex_row()
    .children([
      @ui.div().w(20.0).flex_none(),
      @ui.div()
      .flex_1()
      .min_w(0.0)
      .grid_cols(2)
      .gap(10.0)
      .p(5.0)
      .children([
        cell(1)
        .p(5.0)
        .grid_cols(3)
        .children([
          cell(2).h(10.0),
          cell(3).h(10.0),
          cell(4).h(16.0),
          cell(5).h(10.0),
        ]),
        cell(6),
      ]),
    ]),
  )
  assert_eq(cell_rect(window, 1), (25.0, 5.0, 190.0, 36.0))
  assert_eq(cell_rect(window, 3), (90.0, 10.0, 60.0, 10.0))
  assert_eq(cell_rect(window, 5), (30.0, 26.0, 60.0, 10.0))
  assert_eq(cell_rect(window, 6), (225.0, 5.0, 190.0, 36.0))
}

///|
test "网格：从右往左时列从右边排起，内边距和外边距仍是物理的左右；可以固定成从左往右" {
  let app = @ui.App::new()
  @ui.LayoutDirection::Rtl.set_global(app)
  let build = () => {
    @ui.div()
    .w(300.0)
    .pl(20.0)
    .pr(40.0)
    .gap(10.0)
    .grid_template_cols([Fixed(50.0), Fr(1.0), Fixed(30.0)])
    .grid_auto_rows([Fixed(10.0)])
    .children([
      cell(1),
      cell(2).ml(4.0),
      cell(3),
      cell(4).col_span(2),
      cell(5).w(10.0).justify_self_start(),
      cell(6).grid_cols(2).col_span_full().children([cell(7), cell(8)]),
    ])
  }
  let window = draw(build(), app~)
  // 内容区是 [20, 260)：第一列贴右边
  assert_eq(cell_rect(window, 1), (210.0, 0.0, 50.0, 10.0))
  assert_eq(cell_rect(window, 2), (64.0, 0.0, 136.0, 10.0))
  assert_eq(cell_rect(window, 3), (20.0, 0.0, 30.0, 10.0))
  assert_eq(cell_rect(window, 4), (60.0, 20.0, 200.0, 10.0))
  assert_eq(cell_rect(window, 5), (40.0, 20.0, 10.0, 10.0))
  assert_eq(cell_rect(window, 7), (140.0, 40.0, 120.0, 10.0))
  assert_eq(cell_rect(window, 8), (20.0, 40.0, 120.0, 10.0))
  let fixed = draw(build().grid_direction(Ltr), app~)
  assert_eq(cell_rect(fixed, 1), (20.0, 0.0, 50.0, 10.0))
  assert_eq(cell_rect(fixed, 3), (230.0, 0.0, 30.0, 10.0))
  // 里层的网格仍然跟随应用
  assert_eq(cell_rect(fixed, 7), (140.0, 40.0, 120.0, 10.0))
  // 沿用上一帧布局树的窗口里换方向
  @ui.LayoutDirection::Ltr.set_global(app)
  window.draw(build().into_any(), 400.0, 300.0, 1.0)
  assert_eq(cell_rect(window, 1), (20.0, 0.0, 50.0, 10.0))
  assert_eq(cell_rect(window, 2), (84.0, 0.0, 136.0, 10.0))
  @ui.LayoutDirection::Rtl.set_global(app)
  window.draw(build().into_any(), 400.0, 300.0, 1.0)
  assert_eq(cell_rect(window, 1), (210.0, 0.0, 50.0, 10.0))
}

///|
test "网格：下一帧换列数、换跨列，沿用的布局树跟着变" {
  let window = draw(
    @ui.div().w(300.0).grid_cols(3).children([cell(1).h(9.0), cell(2).h(9.0)]),
  )
  assert_eq(cell_rect(window, 2), (100.0, 0.0, 100.0, 9.0))
  window.draw(
    @ui.div()
    .w(300.0)
    .grid_cols(2)
    .children([cell(1).h(9.0), cell(2).h(9.0)])
    .into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(cell_rect(window, 2), (150.0, 0.0, 150.0, 9.0))
  window.draw(
    @ui.div()
    .w(300.0)
    .grid_cols(2)
    .children([cell(1).h(9.0).col_span(2), cell(2).h(9.0)])
    .into_any(),
    400.0,
    300.0,
    1.0,
  )
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 300.0, 9.0))
  assert_eq(cell_rect(window, 2), (0.0, 9.0, 150.0, 9.0))
}

///|
test "宽高比：给一边算出另一边，拉伸得到的宽度也算；网格里的方格跟着列宽变" {
  let window = draw(
    @ui.div()
    .w(400.0)
    .flex_col()
    .items_start()
    .children([
      cell(1).w(160.0).aspect_ratio(16.0 / 9.0),
      cell(2).h(30.0).aspect_ratio(2.0),
      cell(3).w_full().aspect_ratio(8.0),
      cell(4).w(10.0).h(10.0).aspect_ratio(5.0),
    ]),
    height=600.0,
  )
  assert_eq(cell_rect(window, 1), (0.0, 0.0, 160.0, 90.0))
  assert_eq(cell_rect(window, 2), (0.0, 90.0, 60.0, 30.0))
  assert_eq(cell_rect(window, 3), (0.0, 120.0, 400.0, 50.0))
  assert_eq(cell_rect(window, 4), (0.0, 170.0, 10.0, 10.0))
  let album = draw(
    @ui.div()
    .w(320.0)
    .gap(10.0)
    .grid_cols(3)
    .children(
      Array::makei(4, i => cell(1U + i.reinterpret_as_uint()).aspect_square()),
    ),
  )
  assert_eq(cell_rect(album, 1), (0.0, 0.0, 100.0, 100.0))
  assert_eq(cell_rect(album, 4), (0.0, 110.0, 100.0, 100.0))
}
