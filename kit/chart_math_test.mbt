// 图表数值映射的确定性测试，大多移植自 gpui-component 的 `plot` 模块里的单元测试
// （线性、带状、点比例尺，堆叠，饼图，弧），再加 nice 刻度、数字格式和弧路径。

///|
fn close(a : Double, b : Double) -> Bool {
  (a - b).abs() < 1.0e-9
}

// ---- 线性比例尺 ----

///|
test "线性比例尺：域的两端映到值域两端，值域可以反着写" {
  let scale = @kit.ChartLinear::new([1.0, 2.0, 3.0], (0.0, 100.0))
  assert_eq(scale.tick(1.0), Some(0.0))
  assert_eq(scale.tick(2.0), Some(50.0))
  assert_eq(scale.tick(3.0), Some(100.0))
  let reversed = @kit.ChartLinear::new([1.0, 2.0, 3.0], (100.0, 0.0))
  assert_eq(reversed.tick(1.0), Some(100.0))
  assert_eq(reversed.tick(2.0), Some(50.0))
  assert_eq(reversed.tick(3.0), Some(0.0))
  // 反函数
  assert_eq(scale.invert(50.0), Some(2.0))
  assert_eq(reversed.invert(100.0), Some(1.0))
}

///|
test "线性比例尺：域不用排好序，NaN 和无穷大不参与" {
  let unordered = @kit.ChartLinear::new([3.0, 1.0, 2.0], (0.0, 100.0))
  assert_eq(unordered.tick(1.0), Some(0.0))
  assert_eq(unordered.tick(3.0), Some(100.0))
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  for domain in [[nan, 0.0, 10.0], [0.0, 10.0, nan], [0.0, inf, 10.0, -inf]] {
    let scale = @kit.ChartLinear::new(domain, (0.0, 100.0))
    assert_eq(scale.tick(5.0), Some(50.0))
  }
}

///|
test "线性比例尺：空域、单点域没有位置；值域是一个点时全映到它" {
  let empty = @kit.ChartLinear::new([], (0.0, 100.0))
  assert_eq(empty.tick(1.0), None)
  assert_eq(empty.tick(3.0), None)
  let single = @kit.ChartLinear::new([2.0, 2.0], (0.0, 100.0))
  assert_eq(single.tick(2.0), None)
  let flat = @kit.ChartLinear::new([1.0, 2.0, 3.0], (0.0, 0.0))
  assert_eq(flat.tick(1.0), Some(0.0))
  assert_eq(flat.tick(2.0), Some(0.0))
  assert_eq(flat.tick(3.0), Some(0.0))
  assert_eq(flat.invert(0.0), None)
}

// ---- 带状比例尺 ----

///|
test "带状比例尺：三条带均分值域" {
  let scale = @kit.ChartBand::new(3, (0.0, 90.0))
  assert_eq(scale.start(0), Some(0.0))
  assert_eq(scale.start(1), Some(30.0))
  assert_eq(scale.start(2), Some(60.0))
  assert_eq(scale.start(3), None)
  assert_eq(scale.start(-1), None)
  assert_eq(scale.band_width(), 30.0)
}

///|
test "带状比例尺：最大带宽只压窄带，不改变起点" {
  let wide = @kit.ChartBand::new(2, (0.0, 200.0))
  let capped = @kit.ChartBand::new(2, (0.0, 200.0)).max_band_width(30.0)
  assert_eq(wide.band_width(), 100.0)
  assert_eq(capped.band_width(), 30.0)
  assert_eq(capped.start(1), wide.start(1))
}

///|
test "带状比例尺：相邻两带起点的距离是 step，不管内外边距" {
  let scale = @kit.ChartBand::new(3, (0.0, 90.0))
  assert_eq(scale.step(), scale.start(1).unwrap() - scale.start(0).unwrap())
  let padded = @kit.ChartBand::new(3, (0.0, 90.0))
    .padding_inner(0.4)
    .padding_outer(0.2)
  assert_true(
    close(padded.step(), padded.start(1).unwrap() - padded.start(0).unwrap()),
  )
  // 一条带占满值域
  assert_eq(@kit.ChartBand::new(1, (0.0, 90.0)).step(), 90.0)
}

///|
test "带状比例尺：按更多的带数排版，类别占前面的带" {
  let scale = (count : Int32) => {
    @kit.ChartBand::new(count, (0.0, 100.0))
    .band_count(4)
    .padding_inner(0.4)
    .padding_outer(0.2)
  }
  let short = scale(2)
  let full = scale(4)
  assert_eq(short.start(1), full.start(1))
  assert_eq(short.band_width(), full.band_width())
  assert_eq(short.step(), full.step())
  // 空带解析到类别之后，而不是最后一个类别
  assert_eq(short.nearest_index(full.start(3).unwrap()), 3)
  // 单个类别在第一条带里，不居中
  assert_eq(scale(1).start(0), full.start(0))
  // 小于类别个数时不起作用
  let domain = @kit.ChartBand::new(3, (0.0, 90.0)).band_count(2)
  assert_eq(domain.start(2), Some(60.0))
}

///|
test "带状比例尺：没有类别、值域为零" {
  let empty = @kit.ChartBand::new(0, (0.0, 90.0))
  assert_eq(empty.start(0), None)
  assert_eq(empty.band_width(), 0.0)
  assert_eq(empty.nearest_index(10.0), 0)
  let flat = @kit.ChartBand::new(3, (0.0, 0.0))
  assert_eq(flat.start(0), Some(0.0))
  assert_eq(flat.start(1), Some(0.0))
  assert_eq(flat.start(2), Some(0.0))
  assert_eq(flat.band_width(), 0.0)
}

///|
test "带状比例尺：值域从较小的一端起排，不管怎么写" {
  let scale = @kit.ChartBand::new(3, (10.0, 100.0))
  assert_eq(scale.start(0), Some(10.0))
  assert_eq(scale.start(1), Some(40.0))
  assert_eq(scale.nearest_index(41.0), 1)
  assert_eq(@kit.ChartBand::new(3, (100.0, 10.0)).start(0), Some(10.0))
}

///|
test "带状比例尺：带上的每个位置都归它，间隙从中间分开" {
  let scale = @kit.ChartBand::new(3, (0.0, 90.0))
  assert_eq(scale.nearest_index(1.0), 0)
  assert_eq(scale.nearest_index(29.0), 0)
  assert_eq(scale.nearest_index(31.0), 1)
  assert_eq(scale.nearest_index(59.0), 1)
  assert_eq(scale.nearest_index(61.0), 2)
  assert_eq(scale.nearest_index(89.0), 2)
  let padded = @kit.ChartBand::new(3, (0.0, 90.0))
    .padding_inner(0.4)
    .padding_outer(0.2)
  let width = padded.band_width()
  for index in 0..<3 {
    let start = padded.start(index).unwrap()
    assert_eq(padded.nearest_index(start + 0.5), index)
    assert_eq(padded.nearest_index(start + width - 0.5), index)
  }
  let gap = (padded.start(0).unwrap() + width + padded.start(1).unwrap()) / 2.0
  assert_eq(padded.nearest_index(gap - 0.5), 0)
  assert_eq(padded.nearest_index(gap + 0.5), 1)
  // 压窄的带比它的格子窄，间隙仍从中间分开
  let capped = @kit.ChartBand::new(2, (0.0, 200.0)).max_band_width(30.0)
  assert_eq(capped.nearest_index(64.0), 0)
  assert_eq(capped.nearest_index(66.0), 1)
}

// ---- 点比例尺 ----

///|
test "点比例尺：两端对齐值域，均匀分布" {
  let scale = @kit.ChartPoint::new(3, (0.0, 100.0))
  assert_eq(scale.tick_at(0), Some(0.0))
  assert_eq(scale.tick_at(1), Some(50.0))
  assert_eq(scale.tick_at(2), Some(100.0))
  assert_eq(scale.tick_at(3), None)
  let shifted = @kit.ChartPoint::new(3, (40.0, 80.0))
  assert_eq(shifted.tick_at(0), Some(40.0))
  assert_eq(shifted.tick_at(1), Some(60.0))
  assert_eq(shifted.tick_at(2), Some(80.0))
}

///|
test "点比例尺：空、值域为零、单点在正中" {
  let empty = @kit.ChartPoint::new(0, (0.0, 100.0))
  assert_eq(empty.tick_at(0), None)
  assert_eq(empty.nearest_index(50.0), 0)
  let flat = @kit.ChartPoint::new(3, (0.0, 0.0))
  assert_eq(flat.tick_at(0), Some(0.0))
  assert_eq(flat.tick_at(2), Some(0.0))
  assert_eq(flat.nearest_index(100.0), 0)
  let single = @kit.ChartPoint::new(1, (0.0, 100.0))
  assert_eq(single.tick_at(0), Some(50.0))
  assert_eq(single.nearest_index(0.0), 0)
  assert_eq(single.nearest_index(100.0), 0)
}

///|
test "点比例尺：最近的点，两点正中取后一个，越界钳在两端" {
  let scale = @kit.ChartPoint::new(3, (0.0, 100.0))
  assert_eq(scale.nearest_index(0.0), 0)
  assert_eq(scale.nearest_index(50.0), 1)
  assert_eq(scale.nearest_index(100.0), 2)
  assert_eq(scale.nearest_index(24.0), 0)
  assert_eq(scale.nearest_index(25.0), 1)
  assert_eq(scale.nearest_index(26.0), 1)
  assert_eq(scale.nearest_index(74.0), 1)
  assert_eq(scale.nearest_index(75.0), 2)
  assert_eq(scale.nearest_index(76.0), 2)
  assert_eq(scale.nearest_index(-10.0), 0)
  assert_eq(scale.nearest_index(150.0), 2)
  let shifted = @kit.ChartPoint::new(3, (40.0, 80.0))
  assert_eq(shifted.nearest_index(49.0), 0)
  assert_eq(shifted.nearest_index(50.0), 1)
  assert_eq(shifted.nearest_index(69.0), 1)
  assert_eq(shifted.nearest_index(70.0), 2)
  assert_eq(shifted.nearest_index(30.0), 0)
  assert_eq(shifted.nearest_index(100.0), 2)
}

///|
test "点比例尺：值域反着写（从右往左的图表）" {
  let scale = @kit.ChartPoint::new(3, (100.0, 0.0))
  assert_eq(scale.tick_at(0), Some(100.0))
  assert_eq(scale.tick_at(2), Some(0.0))
  assert_eq(scale.nearest_index(90.0), 0)
  assert_eq(scale.nearest_index(10.0), 2)
}

// ---- nice 刻度 ----

///|
test "nice 范围：扩到 1、2、5 乘 10 的幂的刻度上（移植自上游 nice_extent）" {
  assert_eq(@kit.chart_nice_extent(0.0, 0.0, 5), (0.0, 4.0))
  assert_eq(@kit.chart_nice_extent(0.0, 9834.0, 3), (0.0, 10000.0))
  assert_eq(@kit.chart_nice_extent(0.0, 9834.0, 5), (0.0, 10000.0))
  assert_eq(@kit.chart_nice_extent(0.0, 87.0, 5), (0.0, 100.0))
  let (lo, hi) = @kit.chart_nice_extent(-30.0, 87.0, 5)
  assert_true(lo <= -30.0 && hi >= 87.0)
}

///|
test "nice 刻度：值、间距和两端" {
  let ticks = @kit.chart_nice_ticks(0.0, 87.0, 5)
  assert_eq(ticks.values, [0.0, 20.0, 40.0, 60.0, 80.0, 100.0])
  assert_eq(ticks.step, 20.0)
  assert_eq(ticks.min, 0.0)
  assert_eq(ticks.max, 100.0)
  let big = @kit.chart_nice_ticks(0.0, 305.0, 5)
  assert_eq(big.values, [0.0, 50.0, 100.0, 150.0, 200.0, 250.0, 300.0, 350.0])
  assert_eq(big.step, 50.0)
  let coarse = @kit.chart_nice_ticks(0.0, 305.0, 3)
  assert_eq(coarse.values, [0.0, 100.0, 200.0, 300.0, 400.0])
  assert_eq(coarse.step, 100.0)
  // 负值：扩到刻度上，零在刻度里
  let negative = @kit.chart_nice_ticks(-30.0, 87.0, 5)
  assert_eq(negative.values, [-40.0, -20.0, 0.0, 20.0, 40.0, 60.0, 80.0, 100.0])
  // 数据都一样：退化范围
  let flat = @kit.chart_nice_ticks(0.0, 0.0, 5)
  assert_eq(flat.values, [0.0, 1.0, 2.0, 3.0, 4.0])
}

///|
test "nice 刻度：小数间距没有浮点误差" {
  let ticks = @kit.chart_nice_ticks(0.0, 0.9, 5)
  assert_eq(ticks.values, [0.0, 0.2, 0.4, 0.6, 0.8, 1.0])
  assert_eq(ticks.step, 0.2)
  let tiny = @kit.chart_nice_ticks(0.0, 0.3, 3)
  assert_eq(tiny.values, [0.0, 0.1, 0.2, 0.3])
  assert_eq(@kit.chart_decimals(1.0), 0)
  assert_eq(@kit.chart_decimals(500.0), 0)
  assert_eq(@kit.chart_decimals(0.25), 2)
  assert_eq(@kit.chart_decimals(0.2), 1)
}

///|
test "等分位置：含两端，反着写也行" {
  assert_eq(@kit.chart_positions(10.0, 110.0, 5), [
    10.0, 35.0, 60.0, 85.0, 110.0,
  ])
  assert_eq(@kit.chart_positions(110.0, 10.0, 3), [110.0, 60.0, 10.0])
  assert_eq(@kit.chart_positions(0.0, 50.0, 2), [0.0, 50.0])
  assert_eq(@kit.chart_positions(7.0, 9.0, 1), [7.0])
  assert_eq(@kit.chart_positions(7.0, 9.0, 0), [])
}

///|
test "数字格式：小数位数、去掉负零、负数" {
  assert_eq(@kit.chart_format_number(1500.0, 0), "1500")
  assert_eq(@kit.chart_format_number(0.5, 1), "0.5")
  assert_eq(@kit.chart_format_number(2.0, 2), "2.00")
  assert_eq(@kit.chart_format_number(-0.0, 0), "0")
  assert_eq(@kit.chart_format_number(-0.001, 1), "0.0")
  assert_eq(@kit.chart_format_number(-12.34, 1), "-12.3")
  assert_eq(@kit.chart_format_number(1.005, 0), "1")
  assert_eq(@kit.chart_format_number(0.05, 2), "0.05")
}

// ---- 堆叠 ----

///|
test "堆叠：按系列顺序累加（移植自上游 test_basic_stack）" {
  // 苹果、香蕉、樱桃 × 一月、二月
  let stacked = @kit.chart_stack([[10.0, 15.0], [20.0, 25.0], [30.0, 35.0]])
  assert_eq(stacked.length(), 3)
  assert_eq(stacked[0][0], { y0: 0.0, y1: 10.0, })
  assert_eq(stacked[1][0], { y0: 10.0, y1: 30.0, })
  assert_eq(stacked[2][0], { y0: 30.0, y1: 60.0, })
  assert_eq(stacked[2][1], { y0: 40.0, y1: 75.0, })
}

///|
test "堆叠：负值从零线往下单独堆，缺的值算 0，空输入得到空" {
  let stacked = @kit.chart_stack([[5.0, -2.0], [-3.0, 4.0], [2.0]])
  assert_eq(stacked[0][0], { y0: 0.0, y1: 5.0, })
  assert_eq(stacked[1][0], { y0: 0.0, y1: -3.0, })
  assert_eq(stacked[2][0], { y0: 5.0, y1: 7.0, })
  assert_eq(stacked[0][1], { y0: 0.0, y1: -2.0, })
  assert_eq(stacked[1][1], { y0: 0.0, y1: 4.0, })
  assert_eq(stacked[2][1], { y0: 4.0, y1: 4.0, })
  assert_eq(@kit.chart_stack([]), [])
}

// ---- 饼图 ----

///|
test "饼图：三等份，首尾相接，最后一块止于整圈（移植自上游 test_pie）" {
  let arcs = @kit.chart_pie_arcs([1.0, 1.0, 1.0])
  assert_eq(arcs.length(), 3)
  assert_eq(arcs[0].value, 1.0)
  assert_eq(arcs[0].start_angle, 0.0)
  assert_eq(arcs[0].end_angle, arcs[1].start_angle)
  assert_eq(arcs[1].end_angle, arcs[2].start_angle)
  assert_eq(arcs[2].end_angle, @kit.chart_tau)
  assert_true(close(arcs[0].end_angle, @kit.chart_tau / 3.0))
}

///|
test "饼图：零和负值的块被跳过，序号保留（移植自上游 test_pie_zero_values）" {
  let arcs = @kit.chart_pie_arcs([0.0, 1.0, 0.0, 2.0, -4.0])
  assert_eq(arcs.length(), 2)
  assert_eq(arcs[0].value, 1.0)
  assert_eq(arcs[1].value, 2.0)
  assert_eq(arcs[0].index, 1)
  assert_eq(arcs[1].index, 3)
  assert_true(close(arcs[0].end_angle, @kit.chart_tau / 3.0))
  assert_eq(@kit.chart_pie_arcs([0.0, 0.0]), [])
}

///|
test "饼图：半圆起止角度和间隙角" {
  let arcs = @kit.chart_pie_arcs(
    [3.0, 1.0],
    start_angle=-@math.PI / 2.0,
    end_angle=@math.PI / 2.0,
    pad_angle=0.02,
  )
  assert_eq(arcs[0].start_angle, -@math.PI / 2.0)
  assert_true(close(arcs[0].end_angle, @math.PI / 4.0))
  assert_eq(arcs[1].end_angle, @math.PI / 2.0)
  assert_eq(arcs[0].pad_angle, 0.02)
}

// ---- 弧 ----

///|
test "弧：中心线中点（移植自上游 test_arc_centroid）" {
  let arc : @kit.ChartArc = {
    index: 0,
    value: 1.0,
    start_angle: 0.0,
    end_angle: @math.PI,
    pad_angle: 0.0,
  }
  let (x, y) = @kit.chart_arc_centroid(arc, 10.0, 20.0)
  // 右半圆的中点在 3 点钟方向，半径 15
  assert_true(close(x, 15.0))
  assert_true(close(y, 0.0))
}

///|
test "弧：点在不在里面（移植自上游 test_arc_contains）" {
  // 100x100 的区域，圆心 (50, 50)；右半圆，12 点到 6 点
  let right_half : @kit.ChartArc = {
    index: 0,
    value: 1.0,
    start_angle: 0.0,
    end_angle: @math.PI,
    pad_angle: 0.0,
  }
  let contains = (inner : Double, outer : Double, x : Double, y : Double) => {
    @kit.chart_arc_contains(right_half, 50.0, 50.0, inner, outer, x, y)
  }
  // 3 点钟，在两个半径之间
  assert_true(contains(10.0, 40.0, 80.0, 50.0))
  // 9 点钟是另一半
  assert_false(contains(10.0, 40.0, 20.0, 50.0))
  // 洞里和外缘之外
  assert_false(contains(10.0, 40.0, 55.0, 50.0))
  assert_false(contains(10.0, 40.0, 95.0, 50.0))
  // 外半径更大的弧够得着
  assert_true(contains(10.0, 50.0, 95.0, 50.0))
  // 12 点钟是这段弧的起点，6 点钟是下一段的起点
  assert_true(contains(10.0, 40.0, 50.0, 20.0))
  assert_false(contains(10.0, 40.0, 50.0, 80.0))
}

///|
test "弧：整圆包含所有角度；起点在 12 点钟之后的弧" {
  let full = @kit.chart_pie_arcs([1.0])[0]
  assert_true(@kit.chart_arc_contains(full, 0.0, 0.0, 0.0, 10.0, -5.0, 0.0))
  assert_true(@kit.chart_arc_contains(full, 0.0, 0.0, 0.0, 10.0, 0.0, -5.0))
  let tail = @kit.chart_pie_arcs([1.0, 1.0, 2.0])[2]
  // 后一半圆（6 点到 12 点，经过 9 点钟）
  assert_true(@kit.chart_arc_contains(tail, 0.0, 0.0, 0.0, 10.0, -5.0, 0.0))
  assert_false(@kit.chart_arc_contains(tail, 0.0, 0.0, 0.0, 10.0, 5.0, 0.0))
}

///|
test "弧路径：扇形、环和整圆都不为空，零半径或零角度为空" {
  let arcs = @kit.chart_pie_arcs([1.0, 3.0])
  assert_false(@kit.chart_arc_path(arcs[0], 50.0, 50.0, 0.0, 40.0).is_empty())
  assert_false(@kit.chart_arc_path(arcs[1], 50.0, 50.0, 20.0, 40.0).is_empty())
  let whole = @kit.chart_pie_arcs([5.0])[0]
  assert_false(@kit.chart_arc_path(whole, 50.0, 50.0, 20.0, 40.0).is_empty())
  assert_true(@kit.chart_arc_path(arcs[0], 50.0, 50.0, 0.0, 0.0).is_empty())
  let empty : @kit.ChartArc = {
    index: 0,
    value: 1.0,
    start_angle: 1.0,
    end_angle: 1.0,
    pad_angle: 0.0,
  }
  assert_true(@kit.chart_arc_path(empty, 50.0, 50.0, 0.0, 40.0).is_empty())
}
