// 图表元素的行为测试：读屏语义（角色、名字、数据摘要）、悬停提示气泡、轻点固定、键盘移动
// 与朗读、图例切换系列、柱子和扇形的数量、进场动画、饼图悬停、从右往左的布局，以及几何和
// 数值的纯函数（y 轴值域、数字写法、单调曲线斜率、绘图区的类别位置）。数值映射本身的
// 测试在 `chart_math_test.mbt`。

///|
fn chart_line_demo(
  log : Array[Int32]?,
  legend~ : @kit.ChartLegend = Hidden,
) -> @ui.AnyElement {
  let chart = @kit.Chart::line("c")
    .categories(["Jan", "Feb", "Mar"])
    .series(@kit.ChartSeries::new("Desktop", [10.0, 30.0, 20.0]))
    .series(@kit.ChartSeries::new("Mobile", [5.0, 15.0, 25.0]))
    .legend(legend)
    .height(180.0)
  if log is Some(l) {
    chart.on_select((i, _, _) => l.push(i)) |> ignore
  }
  chart.into_any()
}

///|
/// 图表区域（`<id>-plot`）的中心。
fn chart_center(t : @testing.Tester, id : String) -> @ui.Point raise {
  let b = t.one(@testing.by_id("\{id}-plot")).node.bounds
  { x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, }
}

///|
fn chart_tooltip_has(t : @testing.Tester, text : String) -> Bool {
  t.exists(@testing.by_text(text).descendant(of=@testing.by_id("c-tooltip")))
}

// ---- 无障碍 ----

///|
test "图表：根节点是 Figure，名字是图表种类，说明里有系列数、类别数、范围和每个系列的最小最大值" {
  kit_run(t => {
    t.mount_element(() => chart_line_demo(None))
    let node = t.semantic(@testing.by_role(Figure))
    assert_eq(node.node.label(), Some("Line chart"))
    let description = node.node.description().unwrap_or("")
    assert_true(description.contains("2 series, 3 categories from Jan to Mar"))
    assert_true(description.contains("Desktop: minimum 10, maximum 30"))
    assert_true(description.contains("Mobile: minimum 5, maximum 25"))
  })
}

///|
test "图表：自己给的名字盖掉种类；柱状、面积、饼图的种类名；中文语言下是中文" {
  kit_run(t => {
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Chart::bar("b")
        .label("季度销量")
        .categories(["a"])
        .series(@kit.ChartSeries::new("s", [1.0]))
        .height(60.0),
      )
      .child(
        @kit.Chart::area("a")
        .categories(["a"])
        .series(@kit.ChartSeries::new("s", [1.0]))
        .height(60.0),
      )
      .child(
        @kit.PieChart::new("p").slice(@kit.PieSlice::new("x", 1.0)).height(60.0),
      )
      .into_any()
    })
    let labels = t
      .find_semantics(@testing.by_role(Figure))
      .map(n => n.node.label())
    assert_eq(labels, [
      Some("季度销量"),
      Some("Area chart"),
      Some("Pie chart"),
    ])
    t.app().set_locale(@i18n.Locale::of("zh"))
    t.redraw()
    let zh = t.find_semantics(@testing.by_role(Figure)).map(n => n.node.label())
    assert_eq(zh, [Some("季度销量"), Some("面积图"), Some("饼图")])
  })
}

///|
test "饼图：说明列出每一块的名字、值和百分比" {
  kit_run(t => {
    t.mount_element(() => {
      @kit.PieChart::new("p")
      .slice(@kit.PieSlice::new("Chrome", 75.0))
      .slice(@kit.PieSlice::new("Safari", 25.0))
      .height(120.0)
      .into_any()
    })
    let node = t.semantic(@testing.by_role(Figure))
    let description = node.node.description().unwrap_or("")
    assert_true(description.contains("Pie chart, 2 slices"))
    assert_true(description.contains("Chrome: 75 (75%)"))
    assert_true(description.contains("Safari: 25 (25%)"))
  })
}

// ---- 悬停和轻点 ----

///|
test "折线图：悬停在中间显示该类别的提示气泡，移出绘图区、鼠标直接离开窗口都收起" {
  kit_run(t => {
    let log = []
    t.mount_element(() => chart_line_demo(Some(log)))
    assert_false(t.exists(@testing.by_id("c-tooltip")))
    t.hover_at(chart_center(t, "c"))
    t.expect_one(@testing.by_id("c-tooltip"))
    assert_true(chart_tooltip_has(t, "Feb"))
    assert_true(chart_tooltip_has(t, "Desktop"))
    assert_true(chart_tooltip_has(t, "30"))
    assert_true(chart_tooltip_has(t, "Mobile"))
    assert_true(chart_tooltip_has(t, "15"))
    assert_eq(log, [1])
    // 移到别的类别：只通知变化
    let b = t.one(@testing.by_id("c-plot")).node.bounds
    t.hover_at({ x: b.x + b.width * 0.25, y: b.y + b.height / 2.0, })
    assert_true(chart_tooltip_has(t, "Jan"))
    assert_eq(log, [1, 0])
    // 鼠标直接离开窗口：气泡收起（on_hover(false) 在离开窗口时也会发出）
    t.mouse_exit()
    assert_false(t.exists(@testing.by_id("c-tooltip")))
  })
}

///|
test "折线图：指针在绘图区上下很远的地方没有提示气泡" {
  kit_run(t => {
    t.mount_element(() => chart_line_demo(None))
    let b = t.one(@testing.by_id("c-plot")).node.bounds
    t.hover_at({ x: b.x + b.width / 2.0, y: b.y + 2.0, })
    // 绘图区上边留了 12 像素，顶边附近仍算在里面
    assert_true(t.exists(@testing.by_id("c-tooltip")))
    t.hover_at({ x: b.x + b.width / 2.0, y: b.y + b.height + 40.0, })
    assert_false(t.exists(@testing.by_id("c-tooltip")))
  })
}

///|
test "触屏轻点固定一个类别，再点同一个取消，不需要悬停" {
  kit_run(input=Touch, t => {
    let log = []
    t.mount_element(() => chart_line_demo(Some(log)))
    let center = chart_center(t, "c")
    t.tap_at(center)
    assert_true(t.exists(@testing.by_id("c-tooltip")))
    assert_true(chart_tooltip_has(t, "Feb"))
    assert_eq(log, [1])
    t.tap_at(center)
    assert_false(t.exists(@testing.by_id("c-tooltip")))
    // 点另一个类别换成它
    let b = t.one(@testing.by_id("c-plot")).node.bounds
    t.tap_at({ x: b.right() - 6.0, y: b.y + b.height / 2.0, })
    assert_true(chart_tooltip_has(t, "Mar"))
  })
}

///|
test "触屏单指划过（on_pan）：固定的类别跟着手指" {
  kit_run(input=Touch, t => {
    t.mount_element(() => chart_line_demo(None))
    let b = t.one(@testing.by_id("c-plot")).node.bounds
    let y = b.y + b.height / 2.0
    let touches = t.start_touches([{ x: b.x + b.width * 0.25, y, }])
    touches.move_to(0, { x: b.x + b.width / 2.0, y, })
    assert_true(chart_tooltip_has(t, "Feb"))
    touches.move_to(0, { x: b.right() - 6.0, y, })
    assert_true(chart_tooltip_has(t, "Mar"))
    touches.up(0)
    // 手指抬起后固定的类别还在
    assert_true(chart_tooltip_has(t, "Mar"))
  })
}

///|
test "触屏从图表上竖滑：不接管，留给页面滚动" {
  kit_run(input=Touch, t => {
    t.mount_element(() => chart_line_demo(None))
    let center = chart_center(t, "c")
    let touches = t.start_touches([center])
    touches.move_to(0, { x: center.x + 6.0, y: center.y - 40.0, })
    assert_false(touches.claimed())
    touches.up(0)
    assert_false(t.exists(@testing.by_id("c-tooltip")))
  })
}

// ---- 键盘 ----

///|
test "键盘：Tab 到图表后左右方向键换类别并朗读，Home、End 到头尾，Esc 取消" {
  kit_run(t => {
    t.semantic_nodes() |> ignore
    t.mount_element(() => chart_line_demo(None))
    t.press("tab")
    t.press("right")
    assert_true(chart_tooltip_has(t, "Jan"))
    t.press("right")
    assert_true(chart_tooltip_has(t, "Feb"))
    assert_eq(
      t.announcements().last(),
      Some(("Feb, Desktop 30, Mobile 15", Polite)),
    )
    t.press("end")
    assert_true(chart_tooltip_has(t, "Mar"))
    // 到头不再往后
    t.press("right")
    assert_true(chart_tooltip_has(t, "Mar"))
    t.press("home")
    assert_true(chart_tooltip_has(t, "Jan"))
    t.press("escape")
    assert_false(t.exists(@testing.by_id("c-tooltip")))
  })
}

///|
test "键盘：从右往左的布局里右方向键往前一个类别" {
  kit_run(direction=Rtl, t => {
    t.mount_element(() => chart_line_demo(None))
    t.press("tab")
    t.press("right")
    // 从右往左：第一个类别在右边，从最后一个起点往前走
    assert_true(chart_tooltip_has(t, "Mar"))
    t.press("left")
    assert_true(chart_tooltip_has(t, "Mar"))
    t.press("right")
    assert_true(chart_tooltip_has(t, "Feb"))
  })
}

// ---- 图例 ----

///|
test "图例：点条目切换系列，读屏里是勾选框，隐藏的系列不进提示气泡" {
  kit_run(t => {
    t.mount_element(() => chart_line_demo(None, legend=Bottom))
    let desktop = @testing.by_role(CheckBox, name="Desktop")
    t.expect_semantic(desktop)
    assert_eq(t.semantic(desktop).toggled(), Some(True))
    t.tap(@testing.by_id("c-legend-0"))
    assert_eq(t.semantic(desktop).toggled(), Some(False))
    t.hover_at(chart_center(t, "c"))
    assert_false(chart_tooltip_has(t, "Desktop"))
    assert_true(chart_tooltip_has(t, "Mobile"))
    // 再点恢复
    t.tap(@testing.by_id("c-legend-0"))
    assert_eq(t.semantic(desktop).toggled(), Some(True))
  })
}

///|
test "图例：条目是 Tab 停靠点，回车切换" {
  kit_run(t => {
    t.mount_element(() => chart_line_demo(None, legend=Top))
    // 图例在上面，第一个停靠点就是第一个图例条目（Desktop）
    t.press("tab")
    t.press("enter")
    assert_eq(
      t.semantic(@testing.by_role(CheckBox, name="Desktop")).toggled(),
      Some(False),
    )
  })
}

// ---- 画出来的东西 ----

///|
test "柱状图：分组的每个类别每个系列一根柱子，堆叠的也是，颜色取主题的 chart 配色" {
  kit_run(width=320.0, height=240.0, t => {
    t.mount_element(() => {
      @kit.Chart::bar("g")
      .categories(["a", "b", "c", "d"])
      .series(@kit.ChartSeries::new("x", [1.0, 2.0, 3.0, 4.0]))
      .series(@kit.ChartSeries::new("y", [2.0, 1.0, 4.0, 3.0]))
      .height(200.0)
      .into_any()
    })
    let colors = @kit.Theme::global().colors
    assert_eq(ctl_quads(t.window(), colors.chart_1).length(), 4)
    assert_eq(ctl_quads(t.window(), colors.chart_2).length(), 4)
    t.mount_element(() => {
      @kit.Chart::bar("s")
      .categories(["a", "b", "c", "d"])
      .series(@kit.ChartSeries::new("x", [1.0, 2.0, 3.0, 4.0]))
      .series(@kit.ChartSeries::new("y", [2.0, 1.0, 4.0, 3.0]))
      .stacked(true)
      .height(200.0)
      .into_any()
    })
    assert_eq(ctl_quads(t.window(), colors.chart_1).length(), 4)
    assert_eq(ctl_quads(t.window(), colors.chart_2).length(), 4)
    // 堆叠后第二层在第一层上面：同一个类别里 y 的柱子底边是 x 的顶边
    let bottom = ctl_quads(t.window(), colors.chart_2)[0]
    let first = ctl_quads(t.window(), colors.chart_1)[0]
    assert_true((bottom.bottom() - first.y).abs() < 0.6)
  })
}

///|
test "柱状图：柱子高度和数值成正比，零线在底边，负值向下" {
  kit_run(width=320.0, height=240.0, t => {
    t.mount_element(() => {
      @kit.Chart::bar("g")
      .categories(["a", "b", "c"])
      .series(@kit.ChartSeries::new("x", [10.0, 20.0, -10.0]))
      .height(200.0)
      .animate(false)
      .into_any()
    })
    let bars = ctl_quads(t.window(), @kit.Theme::global().colors.chart_1)
    assert_eq(bars.length(), 3)
    // 20 是 10 的两倍高；-10 和 10 一样高、在零线下面
    assert_true((bars[1].height - bars[0].height * 2.0).abs() < 1.0)
    assert_true((bars[2].height - bars[0].height).abs() < 1.0)
    assert_true(bars[2].y >= bars[0].bottom() - 1.0)
  })
}

///|
test "图例隐藏的系列不画；饼图隐藏的块不占角度" {
  kit_run(width=320.0, height=240.0, t => {
    t.mount_element(() => {
      @kit.Chart::bar("g")
      .categories(["a", "b"])
      .series(@kit.ChartSeries::new("x", [1.0, 2.0]))
      .series(@kit.ChartSeries::new("y", [2.0, 1.0]))
      .legend(Bottom)
      .height(200.0)
      .into_any()
    })
    let colors = @kit.Theme::global().colors
    // 每个系列：两根柱子加图例里的一个色块
    assert_eq(ctl_quads(t.window(), colors.chart_2).length(), 3)
    t.tap(@testing.by_id("g-legend-1"))
    // 隐藏后柱子没了，图例的色块换成灰色
    assert_eq(ctl_quads(t.window(), colors.chart_2).length(), 0)
    assert_eq(ctl_quads(t.window(), colors.chart_1).length(), 3)
  })
}

///|
test "进场动画：减少动态效果时直接到终态；开着动画时先没有柱子，播完全部长出来，之后不再动" {
  // 减少动态效果（kit_run 默认）：第一帧就是终态
  kit_run(width=320.0, height=240.0, t => {
    t.mount_element(() => {
      @kit.Chart::bar("g")
      .categories(["a", "b"])
      .series(@kit.ChartSeries::new("x", [1.0, 2.0]))
      .height(200.0)
      .into_any()
    })
    assert_eq(
      ctl_quads(t.window(), @kit.Theme::global().colors.chart_1).length(),
      2,
    )
  })
  kit_run(width=320.0, height=240.0, motion=true, t => {
    t.mount_element(() => {
      @kit.Chart::bar("g")
      .categories(["a", "b"])
      .series(@kit.ChartSeries::new("x", [1.0, 2.0]))
      .height(200.0)
      .into_any()
    })
    let color = @kit.Theme::global().colors.chart_1
    assert_eq(ctl_quads(t.window(), color).length(), 0)
    // 动画中途柱子比终态矮
    t.pump(ms=250.0)
    let growing = ctl_quads(t.window(), color)
    assert_eq(growing.length(), 2)
    t.pump_and_settle()
    let done = ctl_quads(t.window(), color)
    assert_true(growing[1].height < done[1].height)
    // 终态稳定
    t.pump(ms=500.0)
    assert_eq(ctl_quads(t.window(), color)[1].height, done[1].height)
  })
}

///|
test "animate(false)：没有动画，第一帧就是终态" {
  kit_run(width=320.0, height=240.0, motion=true, t => {
    t.mount_element(() => {
      @kit.Chart::bar("g")
      .categories(["a", "b"])
      .series(@kit.ChartSeries::new("x", [1.0, 2.0]))
      .animate(false)
      .height(200.0)
      .into_any()
    })
    assert_eq(
      ctl_quads(t.window(), @kit.Theme::global().colors.chart_1).length(),
      2,
    )
  })
}

// ---- 饼图 ----

///|
fn chart_pie_demo() -> @ui.AnyElement {
  @kit.PieChart::new("p")
  .slice(@kit.PieSlice::new("Chrome", 75.0))
  .slice(@kit.PieSlice::new("Safari", 25.0))
  .legend(Bottom)
  .height(200.0)
  .into_any()
}

///|
test "饼图：悬停在一块上显示它的名字、值和百分比，移到洞外或窗口外收起" {
  kit_run(width=320.0, height=240.0, t => {
    t.mount_element(chart_pie_demo)
    let b = t.one(@testing.by_id("p-plot")).node.bounds
    let cx = b.x + b.width / 2.0
    let cy = b.y + b.height / 2.0
    // 12 点钟起顺时针：Chrome 占 3/4（右、下、左），Safari 占左上 1/4
    t.hover_at({ x: cx + 20.0, y: cy, })
    t.expect_one(@testing.by_id("p-tooltip"))
    assert_true(
      t.exists(
        @testing.by_text("Chrome").descendant(of=@testing.by_id("p-tooltip")),
      ),
    )
    assert_true(
      t.exists(
        @testing.by_text("75 (75%)").descendant(of=@testing.by_id("p-tooltip")),
      ),
    )
    t.hover_at({ x: cx - 20.0, y: cy - 20.0, })
    assert_true(
      t.exists(
        @testing.by_text("Safari").descendant(of=@testing.by_id("p-tooltip")),
      ),
    )
    t.hover_at({ x: b.x + 2.0, y: b.y + 2.0, })
    assert_false(t.exists(@testing.by_id("p-tooltip")))
    t.hover_at({ x: cx + 20.0, y: cy, })
    t.mouse_exit()
    assert_false(t.exists(@testing.by_id("p-tooltip")))
  })
}

///|
test "饼图：轻点固定一块，键盘左右在可见的块之间走并朗读" {
  kit_run(width=320.0, height=240.0, input=Touch, t => {
    t.semantic_nodes() |> ignore
    t.mount_element(chart_pie_demo)
    let b = t.one(@testing.by_id("p-plot")).node.bounds
    t.tap_at({ x: b.x + b.width / 2.0 + 20.0, y: b.y + b.height / 2.0, })
    assert_true(t.exists(@testing.by_id("p-tooltip")))
    assert_eq(t.announcements().last(), Some(("Chrome: 75 (75%)", Polite)))
    t.press("right")
    assert_true(
      t.exists(
        @testing.by_text("Safari").descendant(of=@testing.by_id("p-tooltip")),
      ),
    )
  })
}

///|
test "饼图：图例隐藏一块后其余的重新分配角度，百分比按可见的算" {
  kit_run(width=320.0, height=240.0, t => {
    t.mount_element(chart_pie_demo)
    t.tap(@testing.by_id("p-legend-0"))
    let b = t.one(@testing.by_id("p-plot")).node.bounds
    // 只剩 Safari，整圈都是它
    t.hover_at({ x: b.x + b.width / 2.0 + 20.0, y: b.y + b.height / 2.0, })
    assert_true(
      t.exists(
        @testing.by_text("25 (100%)").descendant(of=@testing.by_id("p-tooltip")),
      ),
    )
  })
}

// ---- 纯函数 ----

///|
test "y 轴值域：含零线，堆叠按上下沿，y_min、y_max 取并集，忽略 NaN" {
  assert_eq(@kit.chart_y_extent([[3.0, 7.0], [2.0, 1.0]], false), (0.0, 7.0))
  assert_eq(@kit.chart_y_extent([[3.0, 7.0], [2.0, 1.0]], true), (0.0, 8.0))
  assert_eq(@kit.chart_y_extent([[-4.0, 2.0]], false), (-4.0, 2.0))
  assert_eq(@kit.chart_y_extent([[5.0, -3.0], [-2.0, 6.0]], true), (-3.0, 6.0))
  assert_eq(@kit.chart_y_extent([[3.0]], false, y_max=Some(10.0)), (0.0, 10.0))
  assert_eq(@kit.chart_y_extent([[3.0]], false, y_min=Some(-5.0)), (-5.0, 3.0))
  assert_eq(@kit.chart_y_extent([[0.0 / 0.0, 4.0]], false), (0.0, 4.0))
  assert_eq(@kit.chart_y_extent([], false), (0.0, 0.0))
}

///|
test "数值写法：整数不带小数，其余最多两位、去掉末尾的 0，NaN 是破折号" {
  assert_eq(@kit.chart_format_value(3.0), "3")
  assert_eq(@kit.chart_format_value(3.5), "3.5")
  assert_eq(@kit.chart_format_value(3.14159), "3.14")
  assert_eq(@kit.chart_format_value(2.999), "3")
  assert_eq(@kit.chart_format_value(-0.5), "-0.5")
  assert_eq(@kit.chart_format_value(1200.0), "1200")
  assert_eq(@kit.chart_format_value(0.0 / 0.0), "–")
}

///|
test "单调曲线：极值点和平段斜率为 0，不超出相邻数据，端点取相邻割线的斜率" {
  let xs = [0.0, 1.0, 2.0, 3.0]
  let slopes = @kit.chart_monotone_slopes(xs, [0.0, 10.0, 0.0, 5.0])
  // 1、2 号是局部极值
  assert_eq(slopes[1], 0.0)
  assert_eq(slopes[2], 0.0)
  assert_eq(slopes[0], 10.0)
  assert_eq(slopes[3], 5.0)
  let flat = @kit.chart_monotone_slopes(xs, [4.0, 4.0, 4.0, 4.0])
  assert_eq(flat, [0.0, 0.0, 0.0, 0.0])
  // 单调递增：斜率都是正的，且不超过割线斜率的 3 倍（Fritsch–Carlson 的限制）
  let rising = @kit.chart_monotone_slopes(xs, [0.0, 1.0, 10.0, 11.0])
  for m in rising {
    assert_true(m >= 0.0)
  }
  assert_true(rising[1] <= 3.0 * 1.0)
  assert_eq(@kit.chart_monotone_slopes([1.0], [3.0]), [0.0])
  assert_eq(@kit.chart_monotone_slopes([], []), [])
}

///|
test "绘图区几何：折线的点两头缩进，类别位置、最近类别、从右往左反过来" {
  let ticks = @kit.chart_nice_ticks(0.0, 100.0, 4)
  let plot = @kit.ChartPlot::new(40.0, 10.0, 240.0, 110.0, 3, ticks)
  assert_eq(plot.category_x(0), 56.0)
  assert_eq(plot.category_x(1), 140.0)
  assert_eq(plot.category_x(2), 224.0)
  assert_eq(plot.index_at(60.0), 0)
  assert_eq(plot.index_at(139.0), 1)
  assert_eq(plot.index_at(500.0), 2)
  // y：最小刻度在底边，最大刻度在顶边
  assert_eq(plot.y_of(0.0), 110.0)
  assert_eq(plot.y_of(100.0), 10.0)
  assert_eq(plot.y_of(50.0), 60.0)
  assert_eq(plot.zero_y(), 110.0)
  let rtl = @kit.ChartPlot::new(40.0, 10.0, 240.0, 110.0, 3, ticks, rtl=true)
  assert_eq(rtl.category_x(0), 224.0)
  assert_eq(rtl.category_x(2), 56.0)
  assert_eq(rtl.index_at(60.0), 2)
  assert_eq(rtl.index_at(220.0), 0)
}

///|
test "绘图区几何：柱状图每个类别一条带，并排的柱子留 2 像素的缝，从右往左时第一根在右边" {
  let ticks = @kit.chart_nice_ticks(0.0, 100.0, 4)
  let plot = @kit.ChartPlot::new(0.0, 0.0, 300.0, 100.0, 3, ticks, band=true)
  let (x0, w0) = plot.bar_slot(0, 0, 2)
  let (x1, w1) = plot.bar_slot(0, 1, 2)
  assert_eq(w0, w1)
  assert_true((x1 - (x0 + w0) - 2.0).abs() < 1.0e-9)
  // 两根柱子加缝正好占满一条带
  assert_true((x1 + w1 - x0 - plot.band_width()).abs() < 1.0e-9)
  // 类别中心在带的中央，最近类别按带分
  assert_true((plot.category_x(1) - 150.0).abs() < 1.0e-9)
  assert_eq(plot.index_at(10.0), 0)
  assert_eq(plot.index_at(290.0), 2)
  let rtl = @kit.ChartPlot::new(
    0.0,
    0.0,
    300.0,
    100.0,
    3,
    ticks,
    band=true,
    rtl=true,
  )
  let (rx0, _) = rtl.bar_slot(0, 0, 2)
  let (rx1, _) = rtl.bar_slot(0, 1, 2)
  assert_true(rx0 > rx1)
  assert_true(rtl.category_x(0) > rtl.category_x(2))
  assert_eq(rtl.index_at(290.0), 0)
}
