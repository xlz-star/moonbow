// 图表：折线、面积、柱状（分组或堆叠）和饼/环，带坐标轴、nice 刻度、网格、图例、
// 悬停和轻点提示气泡、进场动画。参照 gpui-component 的 `chart` 与 `plot` 模块
// （Apache-2.0）：数值映射在 `chart_math.mbt`（比例尺、刻度、堆叠、饼图角度，有确定性
// 单元测试），这里是图表元素。
//
// - 画法：一个 `canvas` 铺满图表区域，在绘制阶段用 `vector` 的路径画折线、面积、扇形，
//   用方块画网格线和柱子，用文字系统直接画坐标轴文字（上游也是在绘制里画文字）；
//   图例和提示气泡是普通元素；
// - 布局：y 轴的宽度取刻度文字的最大宽度，画完把绘制出的几何（`ChartPlot`）存进按 id
//   保存的状态，指针命中用它，下一帧的提示气泡也用它定位；
// - 交互：鼠标移动或悬停时提示气泡跟着最近的类别（饼图是指针下的那一块），轻点或点击
//   固定一个类别（再点同一个取消），触屏单指拖动（`on_pan`）在类别间划动；键盘：图表是
//   一个 Tab 停靠点，左右方向键换类别（从右往左的布局里对调）、Home、End 到头尾、Esc
//   取消，换类别时用 `Window::announce` 朗读该类别的数据；图例项可点、可聚焦，切换系列显示；
// - 动画：第一次出现时折线、面积从起点往终点展开（从右往左时从右边），柱子从零线长出，
//   饼图沿顺时针扫出；系统开了“减少动态效果”时直接到终态；
// - 无障碍：图表根节点是 `Image` 角色，名字是 `label`（没有时是图表种类），说明是数据摘要
//   （种类、系列数、类别数、范围、每个系列的最小最大值；饼图列出每一块和百分比）；
// - 从右往左：x 轴反过来（第一个类别在右边）、y 轴在右边，图例跟着方向。
//
// 与上游的不同：
//
// - 上游每种图表是一个泛型类型，数据是任意结构加取值闭包；这里数据是类别数组加若干
//   系列（`ChartSeries`）或块（`PieSlice`），不支持泛型数据、雷达图、K 线图、桑基图；
// - 一种图表一个元素，不混画（柱加线）；
// - 数字默认不分组、不本地化（`chart_format_number`），要本地化写法用 `value_format`；
// - 提示气泡是元素而不是画出来的，方便主题和文字排版。

// ---- 公共类型 ----

///|
/// 折线（和面积的上沿）的连接方式。
#derive(Eq, Debug)
pub(all) enum ChartCurve {
  /// 折线
  Linear
  /// 平滑曲线（单调三次插值，不会超出数据范围）
  Smooth
  /// 阶梯线（在两个点中间转折）
  Step
}

///|
/// 图例的位置。
#derive(Eq, Debug)
pub(all) enum ChartLegend {
  Hidden
  Top
  Bottom
}

///|
/// 图表的种类。
#derive(Eq, Debug)
pub(all) enum ChartKind {
  Line
  Area
  Bar
}

///|
/// 一个系列：名字和每个类别上的值。值是 NaN 的点是缺口（折线在那里断开，柱子不画）。
pub struct ChartSeries {
  priv name : String
  priv values : Array[Double]
  priv mut color : @scene.Rgba?
}

///|
pub fn ChartSeries::new(name : String, values : Array[Double]) -> ChartSeries {
  { name, values, color: None, }
}

///|
/// 系列颜色，默认按顺序取主题的 `chart.1` 到 `chart.5`，循环使用。
pub fn ChartSeries::color(
  self : ChartSeries,
  color : @scene.Rgba,
) -> ChartSeries {
  self.color = Some(color)
  self
}

///|
/// 系列的颜色：自己设的，或主题调色板里第 `index` 个。
fn chart_series_color(color : @scene.Rgba?, index : Int32) -> @scene.Rgba {
  match color {
    Some(c) => c
    None => {
      let c = Theme::global().colors
      match index % 5 {
        0 => c.chart_1
        1 => c.chart_2
        2 => c.chart_3
        3 => c.chart_4
        _ => c.chart_5
      }
    }
  }
}

// ---- 几何：类别和数值怎么映到像素 ----

///|
/// 折线和面积的数据点离绘图区两边的距离，第一个和最后一个点不贴边。
let chart_point_inset : Double = 16.0

///|
/// 一张笛卡尔图表画出来的几何（窗口逻辑坐标）：绘图区、y 轴的刻度和比例尺、x 方向
/// 每个类别的位置。绘制时算好存下来，指针命中和提示气泡定位用同一份。
pub struct ChartPlot {
  left : Double
  top : Double
  right : Double
  bottom : Double
  rtl : Bool
  count : Int32
  /// 柱状图（类别占一条带）还是折线、面积（类别是一个点）
  band : Bool
  ticks : ChartTicks
  y : ChartLinear
  priv x_band : ChartBand
  /// 不压窄的带：命中判断按整个格子算
  priv x_slots : ChartBand
  priv x_point : ChartPoint
}

///|
/// 绘图区 (`left`, `top`) 到 (`right`, `bottom`) 里放 `count` 个类别，y 轴刻度 `ticks`。
/// 从右往左（`rtl`）时第一个类别在右边。
pub fn ChartPlot::new(
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
  count : Int32,
  ticks : ChartTicks,
  band~ : Bool = false,
  rtl~ : Bool = false,
) -> ChartPlot {
  let inset = chart_point_inset.min(((right - left) / 4.0).max(0.0))
  let slots = ChartBand::new(count, (left, right))
    .padding_inner(0.2)
    .padding_outer(0.1)
  {
    left,
    top,
    right,
    bottom,
    rtl,
    count,
    band,
    ticks,
    y: ChartLinear::new([ticks.min, ticks.max], (bottom, top)),
    x_band: slots.max_band_width(72.0),
    x_slots: slots,
    x_point: if rtl {
      ChartPoint::new(count, (right - inset, left + inset))
    } else {
      ChartPoint::new(count, (left + inset, right - inset))
    },
  }
}

///|
/// 数值 `value` 在窗口里的 y 坐标。
pub fn ChartPlot::y_of(self : ChartPlot, value : Double) -> Double {
  self.y.tick(value).unwrap_or(self.bottom)
}

///|
/// 零线的 y 坐标（值域不含零时钳在绘图区里）。
pub fn ChartPlot::zero_y(self : ChartPlot) -> Double {
  self.y_of(0.0).clamp(min=self.top, max=self.bottom)
}

///|
fn ChartPlot::band_index(self : ChartPlot, category : Int32) -> Int32 {
  if self.rtl {
    self.count - 1 - category
  } else {
    category
  }
}

///|
/// 第 `category` 个类别的 x 坐标（带的中心，或数据点）。
pub fn ChartPlot::category_x(self : ChartPlot, category : Int32) -> Double {
  if self.band {
    self.band_start(category) + self.x_band.band_width() / 2.0
  } else {
    self.x_point.tick_at(category).unwrap_or(self.left)
  }
}

///|
/// x 坐标 `x` 最靠近哪个类别（没有类别时是 -1）。
pub fn ChartPlot::index_at(self : ChartPlot, x : Double) -> Int32 {
  if self.count == 0 {
    return -1
  }
  if self.band {
    self.band_index(self.x_slots.nearest_index(x))
  } else {
    self.x_point.nearest_index(x)
  }
}

///|
/// 一个类别里并排画 `slots` 根柱子时，第 `slot` 根的 (x, 宽)：柱子之间留 2 像素，
/// 从右往左时第一根在右边。
pub fn ChartPlot::bar_slot(
  self : ChartPlot,
  category : Int32,
  slot : Int32,
  slots : Int32,
) -> (Double, Double) {
  let start = self.band_start(category)
  let width = self.x_band.band_width()
  let slots = slots.max(1)
  let gap = if slots > 1 { 2.0 } else { 0.0 }
  let each = ((width - gap * (slots - 1).to_double()) / slots.to_double()).max(
    0.0,
  )
  let place = if self.rtl { slots - 1 - slot } else { slot }
  (start + place.to_double() * (each + gap), each)
}

///|
/// 带的宽度（柱状图每个类别占的宽度）。
pub fn ChartPlot::band_width(self : ChartPlot) -> Double {
  self.x_band.band_width()
}

///|
/// 带的起点 x（柱状图，类别 `category`）：带被压窄时在它的格子里居中。
pub fn ChartPlot::band_start(self : ChartPlot, category : Int32) -> Double {
  let slot = self.x_slots.start(self.band_index(category)).unwrap_or(self.left)
  slot + (self.x_slots.slot_width() - self.x_band.band_width()) / 2.0
}

// ---- 数据 ----

///|
/// y 轴的值域：包含零线，堆叠时按堆叠后的上下沿，`y_min`、`y_max` 给定时取它们和数据范围
/// 的并集（再由 `chart_nice_ticks` 扩到刻度上）。`values` 是每个可见系列的值。
pub fn chart_y_extent(
  values : Array[Array[Double]],
  stacked : Bool,
  y_min~ : Double? = None,
  y_max~ : Double? = None,
) -> (Double, Double) {
  let mut lo = 0.0
  let mut hi = 0.0
  if stacked {
    for row in chart_stack(values) {
      for p in row {
        lo = lo.min(p.y0).min(p.y1)
        hi = hi.max(p.y0).max(p.y1)
      }
    }
  } else {
    for row in values {
      for v in row {
        if !v.is_nan() && !v.is_inf() {
          lo = lo.min(v)
          hi = hi.max(v)
        }
      }
    }
  }
  if y_min is Some(m) {
    lo = lo.min(m)
  }
  if y_max is Some(m) {
    hi = hi.max(m)
  }
  (lo, hi)
}

///|
/// 提示气泡、读屏里一个数值的写法：整数不带小数，其余最多两位小数、去掉末尾的 0。
pub fn chart_format_value(value : Double) -> String {
  if value.is_nan() {
    return "–"
  }
  if (value - value.round()).abs() < 1.0e-9 {
    return chart_format_number(value, 0)
  }
  let text = chart_format_number(value, 2)
  let mut end = text.length()
  while end > 0 && text[end - 1] == '0' {
    end -= 1
  }
  if end > 0 && text[end - 1] == '.' {
    end -= 1
  }
  text[:end].to_owned()
}

///|
/// 单调三次插值（Fritsch–Carlson）在每个点上的斜率：曲线不会超出相邻数据点的范围，
/// 极值点和平段上斜率为 0。`xs` 严格单调（增或减都行）。
pub fn chart_monotone_slopes(
  xs : Array[Double],
  ys : Array[Double],
) -> Array[Double] {
  let n = xs.length()
  if n < 2 {
    return Array::make(n, 0.0)
  }
  let d = []
  for k in 0..<(n - 1) {
    d.push((ys[k + 1] - ys[k]) / (xs[k + 1] - xs[k]))
  }
  let m = Array::make(n, 0.0)
  m[0] = d[0]
  m[n - 1] = d[n - 2]
  for k in 1..<(n - 1) {
    m[k] = if d[k - 1] * d[k] <= 0.0 { 0.0 } else { (d[k - 1] + d[k]) / 2.0 }
  }
  for k in 0..<(n - 1) {
    if d[k] == 0.0 {
      m[k] = 0.0
      m[k + 1] = 0.0
    } else {
      let a = m[k] / d[k]
      let b = m[k + 1] / d[k]
      let s = a * a + b * b
      if s > 9.0 {
        let t = 3.0 / Double::sqrt(s)
        m[k] = t * a * d[k]
        m[k + 1] = t * b * d[k]
      }
    }
  }
  m
}

///|
/// 把一串点接到路径上：`first` 为真时先 `move_to` 第一个点，否则 `line_to` 到它（面积图回程）。
fn chart_trace(
  path : @vector.Path,
  points : Array[(Double, Double)],
  curve : ChartCurve,
  first~ : Bool,
) -> Unit {
  let n = points.length()
  if n == 0 {
    return
  }
  let f = Float::from_double
  if first {
    path.move_to(f(points[0].0), f(points[0].1)) |> ignore
  } else {
    path.line_to(f(points[0].0), f(points[0].1)) |> ignore
  }
  match curve {
    Linear =>
      for k in 1..<n {
        path.line_to(f(points[k].0), f(points[k].1)) |> ignore
      }
    Step =>
      for k in 1..<n {
        let mid = (points[k - 1].0 + points[k].0) / 2.0
        path.line_to(f(mid), f(points[k - 1].1)) |> ignore
        path.line_to(f(mid), f(points[k].1)) |> ignore
        path.line_to(f(points[k].0), f(points[k].1)) |> ignore
      }
    Smooth => {
      let xs = points.map(p => p.0)
      let ys = points.map(p => p.1)
      let m = chart_monotone_slopes(xs, ys)
      for k in 0..<(n - 1) {
        let h = xs[k + 1] - xs[k]
        path.cubic_to(
          f(xs[k] + h / 3.0),
          f(ys[k] + m[k] * h / 3.0),
          f(xs[k + 1] - h / 3.0),
          f(ys[k + 1] - m[k + 1] * h / 3.0),
          f(xs[k + 1]),
          f(ys[k + 1]),
        )
        |> ignore
      }
    }
  }
}

// ---- 读屏摘要 ----

///|
/// 笛卡尔图表的数据摘要：种类、系列数、类别数和范围，再逐个系列给最小最大值。
fn chart_describe(
  text : KitStrings,
  locale : @i18n.Locale,
  kind : String,
  categories : Array[String],
  names : Array[String],
  values : Array[Array[Double]],
  format : (Double) -> String,
) -> String {
  let mut out = kit_format(
    text.plural(text.chart_summary, categories.length()),
    [
      kind,
      kit_integer(locale, names.length()),
      kit_integer(locale, categories.length()),
    ],
  )
  if categories.length() >= 2 {
    out = out +
      kit_format(text.chart_range, [
        categories[0],
        categories[categories.length() - 1],
      ])
  }
  out = out + text.sentence_end
  for i in 0..<names.length() {
    let mut lo = 0.0
    let mut hi = 0.0
    let mut seen = false
    for v in values[i] {
      if v.is_nan() || v.is_inf() {
        continue
      }
      if !seen || v < lo {
        lo = v
      }
      if !seen || v > hi {
        hi = v
      }
      seen = true
    }
    if seen {
      out = out +
        text.sentence_gap +
        kit_format(text.chart_series_range, [names[i], format(lo), format(hi)]) +
        text.sentence_end
    }
  }
  out
}

///|
/// 一个类别的读屏朗读文字：类别名，再逐个系列 “名字 值”。
fn chart_announce_text(
  text : KitStrings,
  category : String,
  names : Array[String],
  values : Array[Double],
  format : (Double) -> String,
) -> String {
  let parts = [category]
  for i in 0..<names.length() {
    parts.push("\{names[i]} \{format(values[i])}")
  }
  parts.join(text.list_separator)
}

// ---- 状态和共用部件 ----

///|
/// 图表跨帧保存的状态，按 id 存在窗口里。
priv struct ChartState {
  /// 指针悬停的类别（饼图是块的序号），-1 没有
  mut hover : Int32
  /// 固定的类别（轻点、键盘），-1 没有
  mut pinned : Int32
  /// 被图例隐藏的系列（块）
  hidden : Array[Bool]
  /// 最近一次指针位置（窗口坐标）
  mut pointer : @ui.Point?
  /// 上一次画出来的图表区域
  mut bounds : @scene.Bounds
  /// 上一次画出来的笛卡尔几何
  mut plot : ChartPlot?
  /// 上一次画出来的饼图几何
  mut pie : ChartPieGeometry?
}

///|
priv struct ChartPieGeometry {
  cx : Double
  cy : Double
  inner : Double
  outer : Double
  arcs : Array[ChartArc]
}

///|
let chart_states : @ui.KeyedState[ChartState] = @ui.KeyedState::new()

///|
fn ChartState::new() -> ChartState {
  {
    hover: -1,
    pinned: -1,
    hidden: [],
    pointer: None,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    plot: None,
    pie: None,
  }
}

///|
fn ChartState::is_hidden(self : ChartState, index : Int32) -> Bool {
  index >= 0 && index < self.hidden.length() && self.hidden[index]
}

///|
fn ChartState::toggle_hidden(
  self : ChartState,
  index : Int32,
  count : Int32,
) -> Unit {
  while self.hidden.length() < count {
    self.hidden.push(false)
  }
  if index >= 0 && index < count {
    self.hidden[index] = !self.hidden[index]
  }
}

///|
/// 提示气泡现在该显示哪个类别：指针悬停的，否则固定的。
fn ChartState::shown(self : ChartState) -> Int32 {
  if self.hover >= 0 {
    self.hover
  } else {
    self.pinned
  }
}

///|
/// 图表文字的行高，字号是 12；和元素里的文字一样再乘文字倍数。
let chart_line : Float = 16.0

///|
/// 在绘制阶段排一段图表文字：放大 `scale` 倍（默认是当前的文字倍数），其余设置继承。
fn chart_layout(
  window : @ui.Window,
  content : String,
  scale~ : Float = window.text_scale(),
  size~ : Float = 12.0,
  line~ : Float = chart_line,
  weight? : Int32,
) -> @text.TextLayout {
  let base = window.text_style().style
  window
  .text_system()
  .layout(content, {
    ..base,
    font_size: size * scale,
    line_height: line * scale,
    weight: weight.unwrap_or(base.weight),
  })
}

///|
/// 在绘制阶段画一段图表文字，`x` 是文字盒的左边，`y` 是顶边。
fn chart_paint_text(
  window : @ui.Window,
  content : String,
  x : Float,
  y : Float,
  color : @scene.Rgba,
) -> Unit {
  window.paint_text(chart_layout(window, content), x, y, color)
}

///|
fn chart_text_width(window : @ui.Window, content : String) -> Float {
  chart_layout(window, content).width()
}

///|
/// 一条 1 像素的水平线（用方块画，边缘清晰）。
fn chart_hline(
  window : @ui.Window,
  x0 : Double,
  x1 : Double,
  y : Double,
  color : @scene.Rgba,
) -> Unit {
  let f = Float::from_double
  window.paint_quad(
    @scene.Bounds::new(f(x0), f(y.round() - 0.5), f((x1 - x0).max(0.0)), 1.0),
    background=color,
  )
}

///|
/// 图例：每个条目一个色块加名字，可点、可聚焦，切换对应系列（块）的显示。
fn chart_legend(
  id : String,
  names : Array[String],
  colors : Array[@scene.Rgba],
  state : ChartState,
  window : @ui.Window,
  app : @ui.App,
  text : KitStrings,
) -> @ui.Div {
  let theme = Theme::global()
  let row = @ui.div()
    .flex()
    .flex_row_dir(app)
    .flex_wrap()
    .items_center()
    .justify_center()
    .gap(12.0)
    .px(8.0)
    .py(4.0)
  for i in 0..<names.length() {
    let hidden = state.is_hidden(i)
    let swatch = @ui.div()
      .w(10.0)
      .h(10.0)
      .flex_none()
      .rounded(2.0)
      .bg(
        if hidden {
          theme.colors.muted_foreground.opacity(0.4)
        } else {
          colors[i]
        },
      )
    let label = @ui.div()
      .text_size(12.0)
      .line_height(16.0)
      .text_color(
        if hidden {
          theme.colors.muted_foreground
        } else {
          theme.colors.foreground
        },
      )
      .child(names[i])
    let item = @ui.div()
      .flex()
      .flex_row()
      .items_center()
      .gap(6.0)
      .px(4.0)
      .py(2.0)
      .rounded(theme.radius)
      .child(swatch)
      .child(label)
    cb_activatable(item, "\{id}-legend-\{i}", window, radius=theme.radius, (
      _,
      window,
      _,
    ) => {
      state.toggle_hidden(i, names.length())
      window.refresh()
    })
    |> ignore
    if window.accessibility_recording() {
      item
      .a11y_role(CheckBox)
      .a11y_label(names[i])
      .a11y_checked(!hidden)
      .a11y_description(if hidden { text.chart_hidden } else { "" })
      |> ignore
    }
    row.child(item) |> ignore
  }
  row.id("\{id}-legend")
}

///|
/// 提示气泡：标题加若干行（色块、名字、值）。行高固定，气泡高度可以预先算出。
fn chart_tooltip_bubble(
  id : String,
  title : String?,
  rows : Array[(@scene.Rgba, String, String)],
) -> @ui.Div {
  let theme = Theme::global()
  let bubble = v_flex()
    .id("\{id}-tooltip")
    .min_w(96.0)
    .px(10.0)
    .py(8.0)
    .gap(2.0)
    .rounded(theme.radius)
    .bg(theme.colors.popover)
    .text_color(theme.colors.popover_foreground)
    .text_size(12.0)
    .line_height(16.0)
  popover_shadow(bubble) |> ignore
  if title is Some(title) && !title.is_empty() {
    bubble.child(@ui.div().font_weight(600).whitespace_nowrap().child(title))
    |> ignore
  }
  for row in rows {
    let (color, name, value) = row
    bubble.child(
      h_flex()
      .gap(8.0)
      .justify_between()
      .child(
        h_flex()
        .gap(6.0)
        .child(@ui.div().w(8.0).h(8.0).flex_none().rounded(2.0).bg(color))
        .child(
          @ui.div()
          .text_color(theme.colors.muted_foreground)
          .whitespace_nowrap()
          .child(name),
        ),
      )
      .child(@ui.div().font_weight(600).whitespace_nowrap().child(value)),
    )
    |> ignore
  }
  bubble.a11y_exclude()
}

///|
/// 提示气泡在当前文字倍数下的宽度，和 `chart_tooltip_bubble` 的排法一致。
fn chart_tooltip_width(
  window : @ui.Window,
  title : String?,
  rows : Array[(@scene.Rgba, String, String)],
) -> Float {
  let bold = (content : String) => {
    chart_layout(window, content, weight=600).width()
  }
  let mut content = bold(title.unwrap_or(""))
  for row in rows {
    let (_, name, value) = row
    content = content.max(
      8.0 + 6.0 + chart_text_width(window, name) + 8.0 + bold(value),
    )
  }
  (content + 20.0).ceil().max(96.0)
}

///|
/// 提示气泡在当前文字倍数下的高度：行高固定，加上内边距和行距。
fn chart_tooltip_height(
  window : @ui.Window,
  title : Bool,
  rows : Int32,
) -> Float {
  let lines = rows + (if title { 1 } else { 0 })
  chart_line * window.text_scale() * Float::from_int(lines) +
  2.0 * Float::from_int((lines - 1).max(0)) +
  16.0
}

///|
/// 做好提示气泡并放进图表区域（宽 `width`、高 `height`，相对坐标）：锚点 `ax` 在中线的
/// 左边就放在锚点右边，否则放左边；`ay` 是希望的顶边，夹在区域里。文字放大后一侧可能
/// 放不下，往锚点挪到放得下为止。
fn chart_tooltip(
  window : @ui.Window,
  id : String,
  title : String?,
  rows : Array[(@scene.Rgba, String, String)],
  ax : Float,
  ay : Float,
  width : Float,
  height : Float,
) -> @ui.Div {
  let bubble = chart_tooltip_bubble(id, title, rows)
  let bubble_height = chart_tooltip_height(
    window,
    title is Some(_),
    rows.length(),
  )
  let top = ay.clamp(min=4.0, max=(height - bubble_height - 4.0).max(4.0))
  let before = ax < width / 2.0
  let mut side = (if before { ax } else { width - ax }) + 12.0
  if window.text_scale() > 1.0 {
    let room = width - chart_tooltip_width(window, title, rows)
    side = side.min(room.max(0.0))
  }
  bubble.absolute().top(top) |> ignore
  if before {
    bubble.left(side)
  } else {
    bubble.right(side)
  }
}
