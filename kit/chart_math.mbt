// 图表的数值映射：比例尺（线性、带状、点）、nice 刻度、堆叠、饼图角度和弧的命中判断。
// 都是不依赖界面的纯函数，可以直接做确定性测试。
//
// 移植自 gpui-component 的 `plot` 模块（`scale/linear.rs`、`scale/band.rs`、`scale/point.rs`、
// `shape/stack.rs`、`shape/pie.rs`、`shape/arc.rs` 和 `chart/bar_chart.rs` 里的 `nice_extent`，
// Apache-2.0），测试也跟着移植。与上游的不同：
//
// - 比例尺按类别的序号（0 起）而不是按任意的域值取位置，图表的类别本来就按顺序排；
// - 数值用 `Double`，位置也用 `Double`，画的时候才转成 `Float`；
// - 刻度用 d3 的 `ticks` 算法（1、2、5 乘 10 的幂），上游的 `nice_extent` 也是它；
// - 堆叠多了负值：负值从零线往下单独堆，不和正值混在一起（上游只做了正值的累加）。

///|
/// 线性比例尺：域里最小的值映到值域的起点、最大的值映到终点（值域可以反着写，
/// `[height, 0]` 让大的值在上面）。域里的 NaN 和无穷大不参与求范围。
pub struct ChartLinear {
  priv domain_start : Double
  priv domain_diff : Double
  priv range_start : Double
  priv range_diff : Double
}

///|
pub fn ChartLinear::new(
  domain : Array[Double],
  range : (Double, Double),
) -> ChartLinear {
  let mut low : Double? = None
  let mut high : Double? = None
  for value in domain {
    if value.is_nan() || value.is_inf() {
      continue
    }
    if low is Some(l) {
      if value < l {
        low = Some(value)
      }
    } else {
      low = Some(value)
    }
    if high is Some(h) {
      if value > h {
        high = Some(value)
      }
    } else {
      high = Some(value)
    }
  }
  let start = low.unwrap_or(0.0)
  let end = high.unwrap_or(0.0)
  {
    domain_start: start,
    domain_diff: end - start,
    range_start: range.0,
    range_diff: range.1 - range.0,
  }
}

///|
/// 值 `value` 的位置；域只有一个点（或为空）时没有位置。
pub fn ChartLinear::tick(self : ChartLinear, value : Double) -> Double? {
  if self.domain_diff == 0.0 {
    return None
  }
  let ratio = (value - self.domain_start) / self.domain_diff
  Some(ratio * self.range_diff + self.range_start)
}

///|
/// 位置 `position` 对应的值（`tick` 的反函数），值域是一个点时没有。
pub fn ChartLinear::invert(self : ChartLinear, position : Double) -> Double? {
  if self.range_diff == 0.0 {
    return None
  }
  Some(
    (position - self.range_start) / self.range_diff * self.domain_diff +
    self.domain_start,
  )
}

///|
/// 带状比例尺：把值域按类别个数分成等宽的带，带之间可以留内边距、两头留外边距
/// （比例都是相对一个带的平均宽度）。柱状图每个类别占一条带。
pub struct ChartBand {
  priv count : Int32
  priv min_count : Int32
  priv range_start : Double
  priv range_diff : Double
  priv padding_inner : Double
  priv padding_outer : Double
  priv max_width : Double?
}

///|
/// `count` 个带铺在 `range` 上，从值域较小的一端往后排，不管值域怎么写。
pub fn ChartBand::new(count : Int32, range : (Double, Double)) -> ChartBand {
  {
    count,
    min_count: 0,
    range_start: range.0.min(range.1),
    range_diff: (range.1 - range.0).abs(),
    padding_inner: 0.0,
    padding_outer: 0.0,
    max_width: None,
  }
}

///|
/// 带之间的内边距，相对平均带宽。
pub fn ChartBand::padding_inner(
  self : ChartBand,
  padding : Double,
) -> ChartBand {
  { ..self, padding_inner: padding, }
}

///|
/// 两头的外边距，相对平均带宽。
pub fn ChartBand::padding_outer(
  self : ChartBand,
  padding : Double,
) -> ChartBand {
  { ..self, padding_outer: padding, }
}

///|
/// 按 `count` 个带排版：类别占前面的带，后面的留空。小于类别个数时不起作用。
pub fn ChartBand::band_count(self : ChartBand, count : Int32) -> ChartBand {
  { ..self, min_count: count, }
}

///|
/// 带的最大宽度：几条带铺在很宽的值域里时保持窄，带的起点不变。
pub fn ChartBand::max_band_width(self : ChartBand, width : Double) -> ChartBand {
  { ..self, max_width: Some(width), }
}

///|
fn ChartBand::len(self : ChartBand) -> Int32 {
  self.count.max(self.min_count)
}

///|
/// d3 的带步长：值域按“带数减内边距加两头外边距”均分，相邻两带起点的距离。
fn ChartBand::raw_step(self : ChartBand) -> Double {
  let len = self.len()
  if len <= 0 {
    return 0.0
  }
  self.range_diff /
  (len.to_double() - self.padding_inner + 2.0 * self.padding_outer).max(1.0)
}

///|
/// 第一条带的起点离值域起点的距离：把多出来的空白对半分到两头（外边距加上取整误差）。
fn ChartBand::first_offset(self : ChartBand) -> Double {
  (
    self.range_diff -
    self.raw_step() * (self.len().to_double() - self.padding_inner)
  ) /
  2.0
}

///|
/// 一条带的宽度：步长去掉内边距，不超过最大宽度。
pub fn ChartBand::band_width(self : ChartBand) -> Double {
  let width = self.raw_step() * (1.0 - self.padding_inner)
  match self.max_width {
    Some(max) => width.min(max)
    None => width
  }
}

///|
/// 不受最大宽度限制时一条带的宽度（带被压窄时，它在这么宽的格子里居中）。
pub fn ChartBand::slot_width(self : ChartBand) -> Double {
  self.raw_step() * (1.0 - self.padding_inner)
}

///|
/// 相邻两条带起点的距离；只有一条带时是整个值域。
pub fn ChartBand::step(self : ChartBand) -> Double {
  if self.len() <= 1 {
    self.range_diff
  } else {
    self.raw_step()
  }
}

///|
/// 第 `index` 条带的起点；序号越界没有位置。只有一条带时居中。两头的空白一样宽。
pub fn ChartBand::start(self : ChartBand, index : Int32) -> Double? {
  if index < 0 || index >= self.count {
    return None
  }
  if self.len() == 1 {
    return Some(self.range_start + (self.range_diff - self.band_width()) / 2.0)
  }
  Some(
    self.range_start + self.first_offset() + index.to_double() * self.raw_step(),
  )
}

///|
/// 位置 `position` 落在（或最靠近）第几条带：按带的中心比，所以带上的每个位置都
/// 归它，间隙从中间分开，两头钳在第一条和最后一条。没有带时是 0。
pub fn ChartBand::nearest_index(self : ChartBand, position : Double) -> Int32 {
  let len = self.len()
  if len <= 1 {
    return 0
  }
  let adjusted = position -
    self.range_start -
    self.first_offset() -
    self.band_width() / 2.0
  let step = self.raw_step()
  if step == 0.0 {
    return 0
  }
  (adjusted / step).round().to_int().clamp(min=0, max=len - 1)
}

///|
/// 点比例尺：把 `count` 个类别均匀地放在值域上，第一个和最后一个正好在两端
/// （只有一个时在正中）。折线和面积的数据点用它。
pub struct ChartPoint {
  priv count : Int32
  priv range_start : Double
  priv tick : Double
}

///|
pub fn ChartPoint::new(count : Int32, range : (Double, Double)) -> ChartPoint {
  let diff = range.1 - range.0
  match count {
    0 => { count, range_start: 0.0, tick: 0.0, }
    1 => { count, range_start: range.0, tick: diff, }
    _ => { count, range_start: range.0, tick: diff / (count - 1).to_double(), }
  }
}

///|
/// 第 `index` 个点的位置；序号越界没有位置。
pub fn ChartPoint::tick_at(self : ChartPoint, index : Int32) -> Double? {
  if index < 0 || index >= self.count {
    return None
  }
  if self.count == 1 {
    Some(self.range_start + self.tick / 2.0)
  } else {
    Some(self.range_start + index.to_double() * self.tick)
  }
}

///|
/// 离位置 `position` 最近的点的序号（两点正中取后一个），越界钳在两端。
pub fn ChartPoint::nearest_index(self : ChartPoint, position : Double) -> Int32 {
  if self.count == 0 || self.tick == 0.0 {
    return 0
  }
  let index = ((position - self.range_start) / self.tick).round().to_int()
  index.clamp(min=0, max=self.count - 1)
}

// ---- nice 刻度 ----

///|
/// 一组刻度：`values` 从 `min` 到 `max`（含两端）按 `step` 等距，`min`、`max` 已经
/// 取整到刻度上。
pub struct ChartTicks {
  values : Array[Double]
  step : Double
  min : Double
  max : Double
}

///|
/// d3 的 `tickIncrement`：在 `start`、`stop` 之间取大约 `count` 个刻度时，刻度间距
/// 取 1、2、5 乘 10 的幂里最接近的一个。
fn chart_tick_step(start : Double, stop : Double, count : Int32) -> Double {
  let raw = (stop - start) / count.max(1).to_double()
  if !(raw > 0.0) {
    return 1.0
  }
  let power = @math.log10(raw).floor()
  let base = @math.pow(10.0, power)
  let error = raw / base
  let factor = if error >= Double::sqrt(50.0) {
    10.0
  } else if error >= Double::sqrt(10.0) {
    5.0
  } else if error >= Double::sqrt(2.0) {
    2.0
  } else {
    1.0
  }
  factor * base
}

///|
/// 把 `[min, max]` 扩到刻度上，刻度大约 `count` 个。`min == max` 时（没有范围可言）
/// 取 `[min, min + count - 1]`，和上游的 `nice_extent` 一样。
pub fn chart_nice_extent(
  min : Double,
  max : Double,
  count : Int32,
) -> (Double, Double) {
  let count = count.max(2)
  if !(max > min) {
    return (min, min + (count - 1).to_double())
  }
  let step = chart_tick_step(min, max, count)
  ((min / step).floor() * step, (max / step).ceil() * step)
}

///|
/// 去掉浮点误差：把 `value` 按 `step` 的小数位数四舍五入（0.1 的 3 倍是 0.3 而不是
/// 0.30000000000000004）。
fn chart_round_to_step(value : Double, step : Double) -> Double {
  let decimals = chart_decimals(step)
  let scale = @math.pow(10.0, decimals.to_double())
  (value * scale).round() / scale
}

///|
/// 刻度间距需要几位小数才能写准：1 和 5 要 0 位，0.25 要 2 位，最多 8 位。
pub fn chart_decimals(step : Double) -> Int32 {
  let step = step.abs()
  if !(step > 0.0) || step >= 1.0 {
    return 0
  }
  let mut decimals = 0
  let mut scaled = step
  while decimals < 8 {
    if (scaled - scaled.round()).abs() < 1.0e-9 {
      break
    }
    scaled = scaled * 10.0
    decimals += 1
  }
  decimals
}

///|
/// 值域 `[min, max]` 的 nice 刻度：范围先扩到刻度上，刻度大约 `count` 个（至少 2 个）。
/// 数据都是同一个值时按 `chart_nice_extent` 的退化规则（`[0, 0]` 得到 0 到 4）。
pub fn chart_nice_ticks(
  min : Double,
  max : Double,
  count : Int32,
) -> ChartTicks {
  let count = count.max(2)
  if !(max > min) {
    let (lo, hi) = chart_nice_extent(min, max, count)
    let values = []
    for i in 0..<count {
      values.push(lo + i.to_double())
    }
    return { values, step: 1.0, min: lo, max: hi, }
  }
  let step = chart_tick_step(min, max, count)
  let lo = chart_round_to_step((min / step).floor() * step, step)
  let hi = chart_round_to_step((max / step).ceil() * step, step)
  let n = ((hi - lo) / step).round().to_int()
  let values = []
  for i in 0..<=n {
    values.push(chart_round_to_step(lo + i.to_double() * step, step))
  }
  { values, step, min: lo, max: hi, }
}

///|
/// 把 `[from, to]` 等分成 `count` 段，返回 `count` 个位置（含两端，`count` 为 1 时只有起点），
/// 反着写（`from > to`）也行：画横向网格线的位置。
pub fn chart_positions(
  from : Double,
  to : Double,
  count : Int32,
) -> Array[Double] {
  let out = []
  if count <= 0 {
    return out
  }
  if count == 1 {
    out.push(from)
    return out
  }
  let step = (to - from) / (count - 1).to_double()
  for i in 0..<count {
    out.push(from + i.to_double() * step)
  }
  out
}

///|
/// 数值写成文字：小数位数 `decimals`，去掉负零（`-0` 写成 `0`）。不分组、不本地化，
/// 要本地化的写法用 `Chart::value_format`。
pub fn chart_format_number(value : Double, decimals : Int32) -> String {
  let decimals = decimals.clamp(min=0, max=8)
  let scale = @math.pow(10.0, decimals.to_double())
  let scaled = (value * scale).round()
  if scaled == 0.0 {
    return if decimals == 0 { "0" } else { "0." + "0".repeat(decimals) }
  }
  let negative = scaled < 0.0
  let magnitude = scaled.abs()
  let whole = (magnitude / scale).floor()
  let frac = (magnitude - whole * scale).round().to_int64()
  let mut text = whole.to_int64().to_string()
  if decimals > 0 {
    let digits = frac.to_string()
    text = text + "." + "0".repeat(decimals - digits.length()) + digits
  }
  if negative {
    "-" + text
  } else {
    text
  }
}

// ---- 堆叠 ----

///|
/// 堆叠后的一个数据点：从 `y0`（下沿）到 `y1`（上沿）。
#derive(Eq, Debug)
pub(all) struct ChartStackPoint {
  y0 : Double
  y1 : Double
}

///|
/// 堆叠：`series[i][j]` 是第 `i` 个系列在第 `j` 个类别上的值（缺的算 0）。正值从零线
/// 往上按系列顺序累加，负值从零线往下累加，两边互不相干。返回的形状和输入一样。
pub fn chart_stack(
  series : Array[Array[Double]],
) -> Array[Array[ChartStackPoint]] {
  let mut width = 0
  for row in series {
    width = width.max(row.length())
  }
  let out : Array[Array[ChartStackPoint]] = []
  for _ in series {
    out.push([])
  }
  for j in 0..<width {
    let mut up = 0.0
    let mut down = 0.0
    for i in 0..<series.length() {
      let value = if j < series[i].length() { series[i][j] } else { 0.0 }
      let value = if value.is_nan() || value.is_inf() { 0.0 } else { value }
      if value >= 0.0 {
        out[i].push({ y0: up, y1: up + value, })
        up = up + value
      } else {
        out[i].push({ y0: down, y1: down + value, })
        down = down + value
      }
    }
  }
  out
}

// ---- 饼图 ----

///|
pub let chart_tau : Double = @math.PI * 2.0

///|
/// 饼图的一块：`index` 是它在输入数组里的序号（零和负值的块被跳过，序号保留），
/// 角度以 12 点钟为 0、顺时针为正。
#derive(Eq, Debug)
pub(all) struct ChartArc {
  index : Int32
  value : Double
  start_angle : Double
  end_angle : Double
  pad_angle : Double
}

///|
/// 把 `values` 按比例分到 `start_angle`、`end_angle` 之间：只有大于 0 的值占角度，
/// 其余的跳过；最后一块的终点就是 `end_angle`（累加的误差不留缝）。
pub fn chart_pie_arcs(
  values : Array[Double],
  start_angle~ : Double = 0.0,
  end_angle~ : Double = chart_tau,
  pad_angle~ : Double = 0.0,
) -> Array[ChartArc] {
  let kept : Array[(Int32, Double)] = []
  let mut sum = 0.0
  for index in 0..<values.length() {
    let value = values[index]
    if !value.is_nan() && !value.is_inf() && value > 0.0 {
      sum = sum + value
      kept.push((index, value))
    }
  }
  let arcs = []
  let mut at = start_angle
  for k in 0..<kept.length() {
    let (index, value) = kept[k]
    let from = at
    at = if k == kept.length() - 1 {
      end_angle
    } else if sum > 0.0 {
      at + value / sum * (end_angle - start_angle)
    } else {
      at
    }
    arcs.push({ index, value, start_angle: from, end_angle: at, pad_angle, })
  }
  arcs
}

///|
/// 弧的中心线中点（相对圆心）：半径取内外半径的平均，角度取起止的平均。
pub fn chart_arc_centroid(
  arc : ChartArc,
  inner : Double,
  outer : Double,
) -> (Double, Double) {
  let half_pi = @math.PI / 2.0
  let angle = (arc.start_angle - half_pi + (arc.end_angle - half_pi)) / 2.0
  let radius = (inner + outer) / 2.0
  (radius * @math.cos(angle), radius * @math.sin(angle))
}

///|
/// 点 (`x`, `y`) 在不在以 (`cx`, `cy`) 为圆心的这段弧里：半径在 `inner` 到 `outer` 之间
/// （含内半径、不含外半径外的部分），角度在起止之间（含起点、不含终点）。
pub fn chart_arc_contains(
  arc : ChartArc,
  cx : Double,
  cy : Double,
  inner : Double,
  outer : Double,
  x : Double,
  y : Double,
) -> Bool {
  let dx = x - cx
  let dy = y - cy
  let distance = Double::sqrt(dx * dx + dy * dy)
  if distance < inner || distance > outer {
    return false
  }
  // 12 点钟为 0、顺时针为正的角度
  let mut angle = @math.atan2(dx, -dy)
  if angle < 0.0 {
    angle = angle + chart_tau
  }
  let span = arc.end_angle - arc.start_angle
  if span >= chart_tau - 1.0e-9 {
    return true
  }
  let mut from = arc.start_angle
  while from >= chart_tau {
    from = from - chart_tau
  }
  while from < 0.0 {
    from = from + chart_tau
  }
  let mut relative = angle - from
  if relative < 0.0 {
    relative = relative + chart_tau
  }
  relative < span
}

///|
/// 一段弧（环）的路径，圆心在 (`cx`, `cy`)：外弧顺时针、内弧逆时针闭合；内半径为 0 时
/// 是扇形（回到圆心）。`pad_angle` 在两条边上各让出一半，内侧让出的角度按半径比放大，
/// 两块之间的缝宽度一致。整圆画成两个半圆。
pub fn chart_arc_path(
  arc : ChartArc,
  cx : Float,
  cy : Float,
  inner : Float,
  outer : Float,
) -> @vector.Path {
  let path = @vector.Path::new()
  let r1 = outer.to_double().max(0.0)
  let r0 = inner.to_double().max(0.0).min(r1)
  let span = arc.end_angle - arc.start_angle
  if r1 < 1.0e-9 || span.abs() < 1.0e-12 {
    return path
  }
  let half_pi = @math.PI / 2.0
  let pad = if span >= @math.PI { 0.0001 } else { arc.pad_angle }
  let pad_outer = (pad / 2.0).min(span * 0.4)
  let pad_inner = if r0 > 1.0e-9 {
    (pad * r1 / r0 / 2.0).min(span * 0.4)
  } else {
    0.0
  }
  let a0 = arc.start_angle - half_pi + pad_outer
  let a1 = arc.end_angle - half_pi - pad_outer
  let b0 = arc.start_angle - half_pi + pad_inner
  let b1 = arc.end_angle - half_pi - pad_inner
  let x = fn(radius : Double, angle : Double) -> Float {
    cx + Float::from_double(radius * @math.cos(angle))
  }
  let y = fn(radius : Double, angle : Double) -> Float {
    cy + Float::from_double(radius * @math.sin(angle))
  }
  let r1f = Float::from_double(r1)
  let r0f = Float::from_double(r0)
  if span >= chart_tau - 1.0e-6 {
    // 整圆：两个半圆
    let mid = a0 + @math.PI
    path
    .move_to(x(r1, a0), y(r1, a0))
    .arc_to(r1f, r1f, 0.0, false, true, x(r1, mid), y(r1, mid))
    .arc_to(r1f, r1f, 0.0, false, true, x(r1, a0), y(r1, a0))
    .close()
    |> ignore
    if r0 > 1.0e-9 {
      path
      .move_to(x(r0, a0), y(r0, a0))
      .arc_to(r0f, r0f, 0.0, false, false, x(r0, mid), y(r0, mid))
      .arc_to(r0f, r0f, 0.0, false, false, x(r0, a0), y(r0, a0))
      .close()
      |> ignore
    }
    return path
  }
  let large_outer = a1 - a0 > @math.PI
  path.move_to(x(r1, a0), y(r1, a0)) |> ignore
  path.arc_to(r1f, r1f, 0.0, large_outer, true, x(r1, a1), y(r1, a1)) |> ignore
  if r0 > 1.0e-9 {
    path.line_to(x(r0, b1), y(r0, b1)) |> ignore
    path.arc_to(r0f, r0f, 0.0, b1 - b0 > @math.PI, false, x(r0, b0), y(r0, b0))
    |> ignore
  } else {
    path.line_to(cx, cy) |> ignore
  }
  path.close()
}
