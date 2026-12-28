// 折线、面积、柱状图（笛卡尔坐标）：元素、绘制和交互。说明见 `chart.mbt` 文件头。

///|
/// 笛卡尔图表。`Chart::line`、`Chart::area`、`Chart::bar` 建一张，加类别和系列：
///
/// ```mbt nocheck
/// Chart::bar("sales")
///   .categories(["一月", "二月", "三月"])
///   .series(ChartSeries::new("线上", [186.0, 305.0, 237.0]))
///   .series(ChartSeries::new("门店", [80.0, 200.0, 120.0]))
///   .stacked(true)
///   .legend(Bottom)
///   .height(240.0)
/// ```
pub struct Chart {
  priv id : String
  priv kind : ChartKind
  priv mut categories : Array[String]
  priv series : Array[ChartSeries]
  priv mut stacked : Bool
  priv mut curve : ChartCurve
  priv mut dots : Bool
  priv mut grid : Bool
  priv mut x_axis : Bool
  priv mut y_axis : Bool
  priv mut y_ticks : Int32
  priv mut y_min : Double?
  priv mut y_max : Double?
  priv mut legend : ChartLegend
  priv mut tooltip : Bool
  priv mut animate : Bool
  priv mut label : String?
  priv mut height : Float
  priv mut value_format : ((Double) -> String)?
  priv mut on_select : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
fn Chart::new(id : String, kind : ChartKind) -> Chart {
  {
    id,
    kind,
    categories: [],
    series: [],
    stacked: false,
    curve: if kind == Line {
      Smooth
    } else {
      Linear
    },
    dots: kind == Line,
    grid: true,
    x_axis: true,
    y_axis: true,
    y_ticks: 4,
    y_min: None,
    y_max: None,
    legend: Hidden,
    tooltip: true,
    animate: true,
    label: None,
    height: 240.0,
    value_format: None,
    on_select: None,
    refine: None,
  }
}

///|
/// 折线图（默认平滑曲线加数据点）。`id` 在窗口里要唯一：状态按它保存，图表区域的 id 是
/// `<id>-plot`，图例条目的 id 是 `<id>-legend-<序号>`。
pub fn Chart::line(id : String) -> Chart {
  Chart::new(id, Line)
}

///|
/// 面积图（折线下面填渐变色，默认平滑曲线）。
pub fn Chart::area(id : String) -> Chart {
  let chart = Chart::new(id, Area)
  chart.curve = Smooth
  chart
}

///|
/// 柱状图：默认每个类别里各系列的柱子并排（分组），`stacked(true)` 叠起来。
pub fn Chart::bar(id : String) -> Chart {
  Chart::new(id, Bar)
}

///|
/// x 轴的类别名。
pub fn Chart::categories(self : Chart, categories : Array[String]) -> Chart {
  self.categories = categories
  self
}

///|
/// 追加一个系列。
pub fn Chart::series(self : Chart, series : ChartSeries) -> Chart {
  self.series.push(series)
  self
}

///|
/// 堆叠：各系列的值叠在一起（正值向上、负值向下各自累加）。
pub fn Chart::stacked(self : Chart, stacked : Bool) -> Chart {
  self.stacked = stacked
  self
}

///|
/// 折线、面积的连接方式。
pub fn Chart::curve(self : Chart, curve : ChartCurve) -> Chart {
  self.curve = curve
  self
}

///|
/// 折线是否画数据点。
pub fn Chart::dots(self : Chart, dots : Bool) -> Chart {
  self.dots = dots
  self
}

///|
/// 是否画水平网格线，默认画。
pub fn Chart::grid(self : Chart, grid : Bool) -> Chart {
  self.grid = grid
  self
}

///|
/// 是否画 x 轴（类别名），默认画。
pub fn Chart::x_axis(self : Chart, show : Bool) -> Chart {
  self.x_axis = show
  self
}

///|
/// 是否画 y 轴（刻度文字），默认画。
pub fn Chart::y_axis(self : Chart, show : Bool) -> Chart {
  self.y_axis = show
  self
}

///|
/// y 轴大约要几个刻度，默认 4；实际个数由 nice 刻度决定。
pub fn Chart::y_ticks(self : Chart, count : Int32) -> Chart {
  self.y_ticks = count
  self
}

///|
/// y 轴至少要包含 `min`（再扩到刻度上）。
pub fn Chart::y_min(self : Chart, min : Double) -> Chart {
  self.y_min = Some(min)
  self
}

///|
/// y 轴至少要包含 `max`（再扩到刻度上）。
pub fn Chart::y_max(self : Chart, max : Double) -> Chart {
  self.y_max = Some(max)
  self
}

///|
/// 图例的位置，默认不画。
pub fn Chart::legend(self : Chart, legend : ChartLegend) -> Chart {
  self.legend = legend
  self
}

///|
/// 是否显示提示气泡，默认显示。
pub fn Chart::tooltip(self : Chart, tooltip : Bool) -> Chart {
  self.tooltip = tooltip
  self
}

///|
/// 是否播放进场动画，默认播放（系统开了“减少动态效果”时不播放）。
pub fn Chart::animate(self : Chart, animate : Bool) -> Chart {
  self.animate = animate
  self
}

///|
/// 图表的名字，读屏读出来；不设时是图表种类（“折线图”）。
pub fn Chart::label(self : Chart, label : String) -> Chart {
  self.label = Some(label)
  self
}

///|
/// 图表的高度（含图例），默认 240；宽度占满父元素。
pub fn Chart::height(self : Chart, height : Float) -> Chart {
  self.height = height
  self
}

///|
/// 数值的写法（y 轴刻度和提示气泡里），默认整数不带小数、其余最多两位小数。
pub fn Chart::value_format(self : Chart, format : (Double) -> String) -> Chart {
  self.value_format = Some(format)
  self
}

///|
/// 用户选中一个类别（指针移到它上面、轻点、键盘移到它）时调用，参数是类别序号。
pub fn Chart::on_select(
  self : Chart,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> Chart {
  self.on_select = Some(handler)
  self
}

///|
/// 在根元素的样式之后再追加样式。
pub fn Chart::refine(self : Chart, f : (@ui.Div) -> @ui.Div) -> Chart {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Chart with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend Chart with @ui.IntoElement::{into_any}

///|
fn ChartKind::label(self : ChartKind, text : KitStrings) -> String {
  match self {
    Line => text.chart_line
    Area => text.chart_area
    Bar => text.chart_bar
  }
}

///|
/// 绘制一张笛卡尔图表要的全部数据，渲染阶段备好、绘制阶段直接用。
priv struct ChartDraw {
  kind : ChartKind
  curve : ChartCurve
  stacked : Bool
  dots : Bool
  grid : Bool
  x_axis : Bool
  y_axis : Bool
  rtl : Bool
  categories : Array[String]
  count : Int32
  colors : Array[@scene.Rgba]
  /// 可见系列的值，每个系列 `count` 个，缺的补 NaN
  values : Array[Array[Double]]
  ticks : ChartTicks
  tick_labels : Array[String]
  progress : Float
  shown : Int32
}

///|
fn chart_value_at(row : Array[Double], index : Int32) -> Double {
  if index >= 0 && index < row.length() {
    row[index]
  } else {
    0.0 / 0.0
  }
}

///|
/// 按图表区域 `bounds` 排出几何：y 轴的文字宽度决定左（右）边距，x 轴文字占底部。
fn chart_cartesian_plot(
  window : @ui.Window,
  bounds : @scene.Bounds,
  draw : ChartDraw,
) -> ChartPlot {
  let mut label_width : Float = 0.0
  if draw.y_axis {
    for label in draw.tick_labels {
      label_width = label_width.max(chart_text_width(window, label))
    }
  }
  let axis = if draw.y_axis { label_width.to_double() + 12.0 } else { 8.0 }
  let left = bounds.x.to_double() + (if draw.rtl { 8.0 } else { axis })
  let right = bounds.right().to_double() - (if draw.rtl { axis } else { 8.0 })
  // 最上面的刻度文字有半行伸到绘图区上面；x 轴文字上面留半行，不碰到最下面的刻度文字，
  // 下面留 4
  let line = (chart_line * window.text_scale().max(1.0)).to_double()
  let top = bounds.y.to_double() + 4.0 + line / 2.0
  let bottom = bounds.bottom().to_double() -
    (if draw.x_axis { line * 1.5 + 4.0 } else { 8.0 })
  ChartPlot::new(
    left,
    top,
    right.max(left),
    bottom.max(top),
    draw.count,
    draw.ticks,
    band=draw.kind == Bar,
    rtl=draw.rtl,
  )
}

///|
fn chart_circle(
  window : @ui.Window,
  x : Double,
  y : Double,
  radius : Float,
  color : @scene.Rgba,
) -> Unit {
  let path = @vector.Path::new().circle(
    Float::from_double(x),
    Float::from_double(y),
    radius,
  )
  window.paint_path(path, 0.0, 0.0, color)
}

///|
/// 画整张图：网格、坐标轴、系列、悬停的辅助线。
fn chart_paint_cartesian(
  window : @ui.Window,
  bounds : @scene.Bounds,
  draw : ChartDraw,
  state : ChartState,
) -> Unit {
  let theme = Theme::global()
  let colors = theme.colors
  let f = Float::from_double
  let plot = chart_cartesian_plot(window, bounds, draw)
  state.bounds = bounds
  state.plot = Some(plot)
  let n = draw.values.length()
  // ---- 网格和 y 轴 ----
  let ticks = draw.ticks.values
  let line = chart_line * window.text_scale()
  // 文字放大后相邻刻度的文字会叠在一起：隔几个写一个，零刻度总是写
  let zero = ticks.search(0.0).unwrap_or(0)
  let label_every = if window.text_scale() > 1.0 && ticks.length() >= 2 {
    let pitch = (plot.y_of(ticks[0]) - plot.y_of(ticks[1])).abs()
    (line.to_double() / pitch.max(1.0)).ceil().to_int().max(1)
  } else {
    1
  }
  for i in 0..<ticks.length() {
    let value = draw.ticks.values[i]
    let y = plot.y_of(value)
    if draw.grid {
      chart_hline(window, plot.left, plot.right, y, colors.chart_grid)
    }
    if draw.y_axis && (i - zero) % label_every == 0 {
      let label = draw.tick_labels[i]
      let width = chart_text_width(window, label)
      let x = if draw.rtl {
        f(plot.right) + 8.0
      } else {
        f(plot.left) - 8.0 - width
      }
      chart_paint_text(
        window,
        label,
        x,
        f(y) - line / 2.0,
        colors.muted_foreground,
      )
    }
  }
  // 基线，值域跨过零时零线也画
  chart_hline(window, plot.left, plot.right, plot.bottom, colors.border)
  if draw.ticks.min < 0.0 && draw.ticks.max > 0.0 {
    chart_hline(window, plot.left, plot.right, plot.zero_y(), colors.border)
  }
  // ---- x 轴 ----
  if draw.x_axis && draw.count > 0 {
    let mut widest : Float = 0.0
    for name in draw.categories {
      widest = widest.max(chart_text_width(window, name))
    }
    let pitch = if draw.count >= 2 {
      (plot.category_x(1) - plot.category_x(0)).abs()
    } else {
      plot.right - plot.left
    }
    let every = ((widest.to_double() + 8.0) / pitch.max(1.0))
      .ceil()
      .to_int()
      .max(1)
    for i in 0..<draw.count {
      if i % every != 0 || i >= draw.categories.length() {
        continue
      }
      let label = draw.categories[i]
      let width = chart_text_width(window, label)
      let x = (f(plot.category_x(i)) - width / 2.0).clamp(
        min=bounds.x,
        max=(bounds.right() - width).max(bounds.x),
      )
      chart_paint_text(
        window,
        label,
        x,
        f(plot.bottom) + line / 2.0,
        colors.muted_foreground,
      )
    }
  }
  if n == 0 || draw.count == 0 {
    return
  }
  let stacked = if draw.stacked { chart_stack(draw.values) } else { [] }
  // ---- 悬停的类别 ----
  let shown = draw.shown
  if draw.kind == Bar && shown >= 0 && shown < draw.count {
    let x = plot.band_start(shown) - plot.band_width() * 0.1
    window.paint_quad(
      @scene.Bounds::new(
        f(x),
        f(plot.top),
        f(plot.band_width() * 1.2),
        f(plot.bottom - plot.top),
      ),
      background=colors.muted.opacity(0.5),
      corner_radii=@scene.Corners::all(4.0),
    )
  }
  // ---- 系列 ----
  if draw.kind == Bar {
    chart_paint_bars(window, plot, draw, stacked)
  } else {
    // 从起点往终点展开：用裁剪矩形的宽度做进度
    let full = plot.right - plot.left + 16.0
    let width = full * draw.progress.to_double()
    let x = if draw.rtl { plot.right + 8.0 - width } else { plot.left - 8.0 }
    window.with_content_mask(
      @scene.Bounds::new(f(x), bounds.y, f(width), bounds.height),
      () => chart_paint_lines(window, plot, draw, stacked),
    )
  }
  // ---- 悬停的辅助线和数据点 ----
  if draw.kind != Bar && shown >= 0 && shown < draw.count {
    let x = plot.category_x(shown)
    window.paint_quad(
      @scene.Bounds::new(
        f(x.round() - 0.5),
        f(plot.top),
        1.0,
        f(plot.bottom - plot.top),
      ),
      background=colors.border,
    )
    for s in 0..<n {
      let v = chart_value_at(draw.values[s], shown)
      if v.is_nan() {
        continue
      }
      let top = if draw.stacked { stacked[s][shown].y1 } else { v }
      let y = plot.y_of(top)
      chart_circle(window, x, y, 5.5, colors.background)
      chart_circle(window, x, y, 3.5, draw.colors[s])
    }
  }
}

///|
fn chart_paint_bars(
  window : @ui.Window,
  plot : ChartPlot,
  draw : ChartDraw,
  stacked : Array[Array[ChartStackPoint]],
) -> Unit {
  let f = Float::from_double
  let n = draw.values.length()
  let slots = if draw.stacked { 1 } else { n }
  let p = draw.progress.to_double()
  let zero = plot.zero_y()
  for c in 0..<draw.count {
    // 堆叠时只有最外面的一段圆角
    let mut last_up = -1
    let mut last_down = -1
    for s in 0..<n {
      let v = chart_value_at(draw.values[s], c)
      if v > 0.0 {
        last_up = s
      } else if v < 0.0 {
        last_down = s
      }
    }
    for s in 0..<n {
      let v = chart_value_at(draw.values[s], c)
      if v.is_nan() || v == 0.0 {
        continue
      }
      let (v0, v1) = if draw.stacked {
        (stacked[s][c].y0, stacked[s][c].y1)
      } else {
        (0.0, v)
      }
      // 从零线长出来
      let a = zero + (plot.y_of(v0) - zero) * p
      let b = zero + (plot.y_of(v1) - zero) * p
      let top = a.min(b)
      let height = (a - b).abs().max(if p > 0.0 { 1.0 } else { 0.0 })
      let (x, width) = plot.bar_slot(c, if draw.stacked { 0 } else { s }, slots)
      let radius = f(4.0.min(width / 2.0).min(height / 2.0))
      let rounded = !draw.stacked ||
        (if v > 0.0 { s == last_up } else { s == last_down })
      let none : Float = 0.0
      let corners : @scene.Corners = if !rounded {
        @scene.Corners::all(none)
      } else if v > 0.0 {
        {
          top_left: radius,
          top_right: radius,
          bottom_right: none,
          bottom_left: none,
        }
      } else {
        {
          top_left: none,
          top_right: none,
          bottom_right: radius,
          bottom_left: radius,
        }
      }
      window.paint_quad(
        @scene.Bounds::new(f(x), f(top), f(width), f(height)),
        background=draw.colors[s],
        corner_radii=corners,
      )
    }
  }
}

///|
/// 一个系列拆成连续的段（NaN 处断开），每个点是 (x, 上沿 y, 下沿 y)。
fn chart_segments(
  plot : ChartPlot,
  draw : ChartDraw,
  stacked : Array[Array[ChartStackPoint]],
  s : Int32,
) -> Array[Array[(Double, Double, Double)]] {
  let segments : Array[Array[(Double, Double, Double)]] = []
  let mut current : Array[(Double, Double, Double)] = []
  for c in 0..<draw.count {
    let v = chart_value_at(draw.values[s], c)
    if v.is_nan() || v.is_inf() {
      if !current.is_empty() {
        segments.push(current)
        current = []
      }
      continue
    }
    let (v0, v1) = if draw.stacked {
      (stacked[s][c].y0, stacked[s][c].y1)
    } else {
      (0.0, v)
    }
    current.push((plot.category_x(c), plot.y_of(v1), plot.y_of(v0)))
  }
  if !current.is_empty() {
    segments.push(current)
  }
  segments
}

///|
fn chart_paint_lines(
  window : @ui.Window,
  plot : ChartPlot,
  draw : ChartDraw,
  stacked : Array[Array[ChartStackPoint]],
) -> Unit {
  let colors = Theme::global().colors
  let zero = plot.zero_y()
  for s in 0..<draw.values.length() {
    let color = draw.colors[s]
    for segment in chart_segments(plot, draw, stacked, s) {
      let top = segment.map(p => (p.0, p.1))
      if draw.kind == Area && segment.length() >= 2 {
        // 上沿正着走，下沿（堆叠时是下一层的上沿，否则零线）倒着回来
        let area = @vector.Path::new()
        chart_trace(area, top, draw.curve, first=true)
        let bottom = []
        for k in 0..<segment.length() {
          let p = segment[segment.length() - 1 - k]
          bottom.push((p.0, if draw.stacked { p.2 } else { zero }))
        }
        chart_trace(area, bottom, draw.curve, first=false)
        area.close() |> ignore
        let fill = @scene.linear_gradient(
          180.0,
          @scene.linear_color_stop(color.opacity(0.4), 0.0),
          @scene.linear_color_stop(color.opacity(0.03), 1.0),
        )
        window.paint_path(area, 0.0, 0.0, fill)
      }
      if segment.length() >= 2 {
        let line = @vector.Path::new()
        chart_trace(line, top, draw.curve, first=true)
        window.paint_path(
          line,
          0.0,
          0.0,
          color,
          style=@vector.PathStyle::stroke(2.0, cap=Round, join=Round),
        )
      }
      if draw.dots || segment.length() == 1 {
        for p in top {
          chart_circle(window, p.0, p.1, 4.5, colors.background)
          chart_circle(window, p.0, p.1, 3.0, color)
        }
      }
    }
  }
}

///|
/// 指针在窗口里的位置对应哪个类别，不在绘图区里是 -1。
fn chart_hit_cartesian(state : ChartState, position : @ui.Point) -> Int32 {
  match state.plot {
    None => -1
    Some(plot) => {
      let x = position.x.to_double()
      let y = position.y.to_double()
      if x < plot.left - 12.0 ||
        x > plot.right + 12.0 ||
        y < plot.top - 12.0 ||
        y > plot.bottom + 12.0 {
        -1
      } else {
        plot.index_at(x)
      }
    }
  }
}

///|
pub impl @ui.RenderOnce for Chart with fn render(self, window, app) {
  let theme = Theme::global()
  let text = KitStrings::of(window)
  let state = window.use_keyed_state(chart_states, self.id, () => {
    ChartState::new()
  })
  let rtl = @ui.LayoutDirection::global(app) is Rtl
  let count = self.categories.length()
  // 每个系列都有隐藏标记
  while state.hidden.length() < self.series.length() {
    state.hidden.push(false)
  }
  let all_names = self.series.map(s => s.name)
  let all_colors = []
  for i in 0..<self.series.length() {
    all_colors.push(chart_series_color(self.series[i].color, i))
  }
  let names = []
  let colors = []
  let values = []
  for i in 0..<self.series.length() {
    if state.is_hidden(i) {
      continue
    }
    names.push(all_names[i])
    colors.push(all_colors[i])
    let row = []
    for c in 0..<count {
      row.push(chart_value_at(self.series[i].values, c))
    }
    values.push(row)
  }
  // 刻度
  let (lo, hi) = chart_y_extent(
    values,
    self.stacked,
    y_min=self.y_min,
    y_max=self.y_max,
  )
  let ticks = chart_nice_ticks(lo, hi, self.y_ticks)
  let decimals = chart_decimals(ticks.step)
  let format = match self.value_format {
    Some(f) => f
    None => chart_format_value
  }
  let tick_labels = ticks.values.map(v => {
    match self.value_format {
      Some(f) => f(v)
      None => chart_format_number(v, decimals)
    }
  })
  let progress = if self.animate {
    @ui.Presence::new(true, id="\{self.id}#enter")
    .with_transition(@ui.Transition::new(700.0))
    .sample(window).progress
  } else {
    1.0
  }
  let shown = state.shown()
  let shown = if shown >= count { -1 } else { shown }
  let draw : ChartDraw = {
    kind: self.kind,
    curve: self.curve,
    stacked: self.stacked,
    dots: self.dots,
    grid: self.grid,
    x_axis: self.x_axis,
    y_axis: self.y_axis,
    rtl,
    categories: self.categories,
    count,
    colors,
    values,
    ticks,
    tick_labels,
    progress,
    shown,
  }
  // ---- 交互 ----
  let focus = window.use_focus_handle("\{self.id}#focus").tab_stop(true)
  let select = (index : Int32, window : @ui.Window, app : @ui.App) => {
    if self.on_select is Some(handler) {
      handler(index, window, app)
    }
  }
  let announce = (index : Int32, window : @ui.Window) => {
    if index >= 0 && index < count {
      let row = values.map(r => chart_value_at(r, index))
      window.announce(
        chart_announce_text(
          KitStrings::of(window),
          self.categories[index],
          names,
          row,
          format,
        ),
      )
    }
  }
  let plot_box = v_flex()
    .id("\{self.id}-plot")
    .flex_1()
    .min_h(0.0)
    .track_focus(focus)
    .rounded(theme.radius)
  let pointer = (position : @ui.Point, window : @ui.Window, app : @ui.App) => {
    state.pointer = Some(position)
    let index = chart_hit_cartesian(state, position)
    if index != state.hover {
      state.hover = index
      window.refresh()
      if index >= 0 {
        select(index, window, app)
      }
    }
  }
  plot_box
  .on_mouse_move((event, window, app) => pointer(event.position, window, app))
  .on_hover((hovered, window, _) => {
    if !hovered && state.hover != -1 {
      state.hover = -1
      state.pointer = None
      window.refresh()
    }
  })
  .on_click((event, window, app) => {
    // 轻点固定这个类别，再点同一个取消（触屏上没有悬停，靠它看数据）
    let index = chart_hit_cartesian(state, event.position)
    let next = if index == state.pinned { -1 } else { index }
    state.pinned = next
    window.refresh()
    if next >= 0 {
      select(next, window, app)
      announce(next, window)
    }
  })
  .on_pan(
    (event, window, app) => {
      // 触屏单指划过：固定的类别跟着手指
      match event {
        Begin(position~, ..) | Update(position~, ..) => {
          let index = chart_hit_cartesian(state, position)
          if index >= 0 && index != state.pinned {
            state.pinned = index
            window.refresh()
            select(index, window, app)
          }
        }
        _ => ()
      }
    },
    axis=Horizontal,
  )
  .on_key_down((event, window, app) => {
    if count == 0 {
      return
    }
    let key = event.keystroke.key
    let step = match key {
      "left" => if rtl { 1 } else { -1 }
      "right" => if rtl { -1 } else { 1 }
      _ => 0
    }
    let current = state.shown()
    let next = if step != 0 {
      if current < 0 {
        if step > 0 {
          0
        } else {
          count - 1
        }
      } else {
        (current + step).clamp(min=0, max=count - 1)
      }
    } else if key == "home" {
      0
    } else if key == "end" {
      count - 1
    } else if key == "escape" {
      if state.pinned >= 0 || state.hover >= 0 {
        state.pinned = -1
        state.hover = -1
        window.refresh()
        window.stop_propagation()
      }
      return
    } else {
      return
    }
    window.stop_propagation()
    state.hover = -1
    state.pinned = next
    window.refresh()
    select(next, window, app)
    announce(next, window)
  })
  |> ignore
  if focus.is_focus_visible(window) {
    focus_ring(plot_box, radius=theme.radius, line=Outside) |> ignore
  }
  if window.accessibility_recording() {
    // 绘图区可聚焦、可点：读屏读到的是“图表数据”，方向键换类别时朗读该类别的数据
    let b = KitStrings::of(window)
    plot_box
    .a11y_role(Group)
    .a11y_label(b.chart_data)
    .a11y_hint(b.chart_data_hint)
    |> ignore
  }
  plot_box.child(
    @ui.canvas((bounds, window) => {
      chart_paint_cartesian(window, bounds, draw, state)
    }).flex_1(),
  )
  |> ignore
  // ---- 提示气泡 ----
  if self.tooltip && shown >= 0 && shown < count && !values.is_empty() {
    if state.plot is Some(plot) {
      let rows = []
      for s in 0..<values.length() {
        let v = chart_value_at(values[s], shown)
        if !v.is_nan() {
          rows.push((colors[s], names[s], format(v)))
        }
      }
      let b = state.bounds
      plot_box.child(
        chart_tooltip(
          window,
          self.id,
          Some(self.categories[shown]),
          rows,
          Float::from_double(plot.category_x(shown)) - b.x,
          Float::from_double(plot.top) - b.y,
          b.width,
          b.height,
        ),
      )
      |> ignore
    }
  }
  // ---- 根 ----
  let root = v_flex().id(self.id).w_full().h(self.height).gap(4.0)
  if self.legend == Top {
    root.child(
      chart_legend(self.id, all_names, all_colors, state, window, app, text),
    )
    |> ignore
  }
  root.child(plot_box) |> ignore
  if self.legend == Bottom {
    root.child(
      chart_legend(self.id, all_names, all_colors, state, window, app, text),
    )
    |> ignore
  }
  if window.accessibility_recording() {
    let kind = self.kind.label(text)
    root
    .a11y_role(Figure)
    .a11y_label(self.label.unwrap_or(kind))
    .a11y_description(
      if count == 0 || self.series.is_empty() {
        kind + text.sentence_end + text.sentence_gap + text.empty
      } else {
        chart_describe(
          text,
          window.locale(),
          kind,
          self.categories,
          all_names,
          self.series.map(s => {
            let row = []
            for c in 0..<count {
              row.push(chart_value_at(s.values, c))
            }
            row
          }),
          format,
        )
      },
    )
    |> ignore
  }
  let root = match self.refine {
    Some(f) => f(root)
    None => root
  }
  root.into_any()
}
