// 饼图和环图：元素、绘制和交互。说明见 `chart.mbt` 文件头。

///|
/// 饼图的一块：名字和值（值不大于 0 的块不画，但仍在图例里）。
pub struct PieSlice {
  priv name : String
  priv value : Double
  priv mut color : @scene.Rgba?
}

///|
pub fn PieSlice::new(name : String, value : Double) -> PieSlice {
  { name, value, color: None, }
}

///|
/// 这一块的颜色，默认按顺序取主题的 `chart.1` 到 `chart.5`，循环使用。
pub fn PieSlice::color(self : PieSlice, color : @scene.Rgba) -> PieSlice {
  self.color = Some(color)
  self
}

///|
/// 饼图或环图。`PieChart::new(id).slices([...])`；`donut(true)` 变成环图。
///
/// ```mbt nocheck
/// PieChart::new("browsers")
///   .slice(PieSlice::new("Chrome", 275.0))
///   .slice(PieSlice::new("Safari", 200.0))
///   .donut(true)
///   .center_label("合计")
///   .legend(Bottom)
/// ```
pub struct PieChart {
  priv id : String
  priv slices : Array[PieSlice]
  priv mut inner_ratio : Double
  priv mut pad_angle : Double
  priv mut legend : ChartLegend
  priv mut tooltip : Bool
  priv mut animate : Bool
  priv mut label : String?
  priv mut center_label : String?
  priv mut height : Float
  priv mut value_format : ((Double) -> String)?
  priv mut on_select : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建饼图。`id` 在窗口里要唯一：状态按它保存，图表区域的 id 是 `<id>-plot`，图例条目的
/// id 是 `<id>-legend-<序号>`。
pub fn PieChart::new(id : String) -> PieChart {
  {
    id,
    slices: [],
    inner_ratio: 0.0,
    pad_angle: 0.0,
    legend: Hidden,
    tooltip: true,
    animate: true,
    label: None,
    center_label: None,
    height: 240.0,
    value_format: None,
    on_select: None,
    refine: None,
  }
}

///|
/// 追加一块。
pub fn PieChart::slice(self : PieChart, slice : PieSlice) -> PieChart {
  self.slices.push(slice)
  self
}

///|
/// 内半径占外半径的比例（0 是饼，0.6 左右是环），钳在 0 到 0.95。
pub fn PieChart::inner_radius(self : PieChart, ratio : Double) -> PieChart {
  self.inner_ratio = ratio.clamp(min=0.0, max=0.95)
  self
}

///|
/// 环图：内半径是外半径的 0.6（`false` 变回饼）。
pub fn PieChart::donut(self : PieChart, donut : Bool) -> PieChart {
  self.inner_ratio = if donut { 0.6 } else { 0.0 }
  self
}

///|
/// 块与块之间的间隙角度（弧度），默认 0。
pub fn PieChart::pad_angle(self : PieChart, angle : Double) -> PieChart {
  self.pad_angle = angle.max(0.0)
  self
}

///|
/// 环图中间的文字（下面一行是可见块的合计），只在环图里画。
pub fn PieChart::center_label(self : PieChart, label : String) -> PieChart {
  self.center_label = Some(label)
  self
}

///|
pub fn PieChart::legend(self : PieChart, legend : ChartLegend) -> PieChart {
  self.legend = legend
  self
}

///|
pub fn PieChart::tooltip(self : PieChart, tooltip : Bool) -> PieChart {
  self.tooltip = tooltip
  self
}

///|
pub fn PieChart::animate(self : PieChart, animate : Bool) -> PieChart {
  self.animate = animate
  self
}

///|
/// 图表的名字，读屏读出来；不设时是“饼图”。
pub fn PieChart::label(self : PieChart, label : String) -> PieChart {
  self.label = Some(label)
  self
}

///|
pub fn PieChart::height(self : PieChart, height : Float) -> PieChart {
  self.height = height
  self
}

///|
/// 数值的写法，默认整数不带小数、其余最多两位小数。
pub fn PieChart::value_format(
  self : PieChart,
  format : (Double) -> String,
) -> PieChart {
  self.value_format = Some(format)
  self
}

///|
/// 用户选中一块（指针移到它上面、轻点、键盘移到它）时调用，参数是块在 `slice` 里的序号。
pub fn PieChart::on_select(
  self : PieChart,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> PieChart {
  self.on_select = Some(handler)
  self
}

///|
pub fn PieChart::refine(self : PieChart, f : (@ui.Div) -> @ui.Div) -> PieChart {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for PieChart with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend PieChart with @ui.IntoElement::{into_any}

///|
/// 悬停的那一块往外鼓出的距离。
let chart_pie_pop : Double = 6.0

///|
/// 百分比的写法：一位小数，去掉末尾的 0。
fn chart_percent(part : Double, total : Double) -> String {
  if total <= 0.0 {
    return "0"
  }
  chart_format_value((part / total * 1000.0).round() / 10.0)
}

///|
fn chart_describe_pie(
  text : KitStrings,
  locale : @i18n.Locale,
  names : Array[String],
  values : Array[Double],
  format : (Double) -> String,
) -> String {
  let mut total = 0.0
  for v in values {
    if v > 0.0 {
      total = total + v
    }
  }
  let mut out = kit_format(
      text.plural(text.chart_pie_summary, names.length()),
      [text.chart_pie, kit_integer(locale, names.length())],
    ) +
    text.sentence_end
  for i in 0..<names.length() {
    out = out +
      text.sentence_gap +
      kit_format(text.chart_slice, [
        names[i],
        format(values[i]),
        chart_percent(values[i].max(0.0), total),
      ]) +
      text.sentence_end
  }
  out
}

///|
/// 画整张饼：扇形（或环）、悬停的那块鼓出来、环中间的文字。
fn chart_paint_pie(
  window : @ui.Window,
  bounds : @scene.Bounds,
  arcs : Array[ChartArc],
  visible : Array[Int32],
  colors : Array[@scene.Rgba],
  inner_ratio : Double,
  progress : Float,
  shown : Int32,
  center : String?,
  total_text : String,
  state : ChartState,
) -> Unit {
  let theme = Theme::global()
  let f = Float::from_double
  let cx = (bounds.x + bounds.width / 2.0).to_double()
  let cy = (bounds.y + bounds.height / 2.0).to_double()
  let outer = (bounds.width.min(bounds.height).to_double() / 2.0 -
  8.0 -
  chart_pie_pop).max(0.0)
  let inner = outer * inner_ratio
  state.bounds = bounds
  state.pie = Some({ cx, cy, inner, outer, arcs, })
  let limit = chart_tau * progress.to_double()
  for k in 0..<arcs.length() {
    let arc = arcs[k]
    if arc.start_angle >= limit {
      continue
    }
    let original = visible[arc.index]
    let clipped = { ..arc, end_angle: arc.end_angle.min(limit), }
    let pop = if original == shown { chart_pie_pop } else { 0.0 }
    let path = chart_arc_path(clipped, f(cx), f(cy), f(inner), f(outer + pop))
    window.paint_path(path, 0.0, 0.0, colors[original])
  }
  // 环中间：标题和合计
  if inner_ratio > 0.0 && center is Some(label) {
    let lay_out = (scale : Float) => {
      (
        chart_layout(
          window,
          total_text,
          scale~,
          size=20.0,
          line=24.0,
          weight=600,
        ),
        chart_layout(window, label, scale~),
      )
    }
    let scale = window.text_scale()
    let (big, small) = lay_out(scale)
    // 环的大小由图表高度定：放大后的文字伸出环时缩到放得下，不小于标准大小
    let width = big.width().max(small.width())
    let height = big.height() + small.height()
    let room = f(inner * 2.0) /
      (width * width + height * height).sqrt().max(1.0)
    let (big, small) = if scale > 1.0 && room < 1.0 {
      lay_out((scale * room).max(1.0))
    } else {
      (big, small)
    }
    let top = f(cy) - (big.height() + small.height()) / 2.0
    window.paint_text(
      small,
      f(cx) - small.width() / 2.0,
      top,
      theme.colors.muted_foreground,
    )
    window.paint_text(
      big,
      f(cx) - big.width() / 2.0,
      top + small.height(),
      theme.colors.foreground,
    )
  }
}

///|
/// 指针下是哪一块（块在 `slice` 里的序号），没有是 -1。
fn chart_hit_pie(
  state : ChartState,
  position : @ui.Point,
  visible : Array[Int32],
) -> Int32 {
  match state.pie {
    None => -1
    Some(geometry) => {
      for arc in geometry.arcs {
        if chart_arc_contains(
            arc,
            geometry.cx,
            geometry.cy,
            geometry.inner,
            geometry.outer + chart_pie_pop,
            position.x.to_double(),
            position.y.to_double(),
          ) {
          return visible[arc.index]
        }
      }
      -1
    }
  }
}

///|
pub impl @ui.RenderOnce for PieChart with fn render(self, window, app) {
  let theme = Theme::global()
  let text = KitStrings::of(window)
  let state = window.use_keyed_state(chart_states, self.id, () => {
    ChartState::new()
  })
  let rtl = @ui.LayoutDirection::global(app) is Rtl
  while state.hidden.length() < self.slices.length() {
    state.hidden.push(false)
  }
  let all_names = self.slices.map(s => s.name)
  let all_colors = []
  for i in 0..<self.slices.length() {
    all_colors.push(chart_series_color(self.slices[i].color, i))
  }
  // 可见的、值为正的块，visible[k] 是它在 slices 里的序号
  let visible = []
  let values = []
  for i in 0..<self.slices.length() {
    if !state.is_hidden(i) && self.slices[i].value > 0.0 {
      visible.push(i)
      values.push(self.slices[i].value)
    }
  }
  let arcs = chart_pie_arcs(values, pad_angle=self.pad_angle)
  let mut total = 0.0
  for v in values {
    total = total + v
  }
  let format = match self.value_format {
    Some(f) => f
    None => chart_format_value
  }
  let progress = if self.animate {
    @ui.Presence::new(true, id="\{self.id}#enter")
    .with_transition(@ui.Transition::new(700.0))
    .sample(window).progress
  } else {
    1.0
  }
  let shown = state.shown()
  let shown = if shown >= self.slices.length() || state.is_hidden(shown) {
    -1
  } else {
    shown
  }
  let select = (index : Int32, window : @ui.Window, app : @ui.App) => {
    if self.on_select is Some(handler) {
      handler(index, window, app)
    }
  }
  let describe = (index : Int32) => {
    kit_format(text.chart_slice, [
      self.slices[index].name,
      format(self.slices[index].value),
      chart_percent(self.slices[index].value, total),
    ])
  }
  let focus = window.use_focus_handle("\{self.id}#focus").tab_stop(true)
  let plot_box = v_flex()
    .id("\{self.id}-plot")
    .flex_1()
    .min_h(0.0)
    .track_focus(focus)
    .rounded(theme.radius)
  plot_box
  .on_mouse_move((event, window, app) => {
    state.pointer = Some(event.position)
    let index = chart_hit_pie(state, event.position, visible)
    if index != state.hover {
      state.hover = index
      window.refresh()
      if index >= 0 {
        select(index, window, app)
      }
    } else if index >= 0 {
      // 提示气泡跟着指针
      window.refresh()
    }
  })
  .on_hover((hovered, window, _) => {
    if !hovered && state.hover != -1 {
      state.hover = -1
      state.pointer = None
      window.refresh()
    }
  })
  .on_click((event, window, app) => {
    let index = chart_hit_pie(state, event.position, visible)
    let next = if index == state.pinned { -1 } else { index }
    state.pinned = next
    window.refresh()
    if next >= 0 {
      select(next, window, app)
      window.announce(describe(next))
    }
  })
  .on_pan(
    (event, window, app) => {
      match event {
        Begin(position~, ..) | Update(position~, ..) => {
          let index = chart_hit_pie(state, position, visible)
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
    if visible.is_empty() {
      return
    }
    let key = event.keystroke.key
    // 位置在可见块里的序号
    let position = (index : Int32) => {
      let mut found = -1
      for k in 0..<visible.length() {
        if visible[k] == index {
          found = k
        }
      }
      found
    }
    let current = position(state.shown())
    let next = match key {
      "left" | "right" => {
        let step = if (key == "right") != rtl { 1 } else { -1 }
        if current < 0 {
          if step > 0 {
            0
          } else {
            visible.length() - 1
          }
        } else {
          (current + step).clamp(min=0, max=visible.length() - 1)
        }
      }
      "home" => 0
      "end" => visible.length() - 1
      "escape" => {
        if state.pinned >= 0 || state.hover >= 0 {
          state.pinned = -1
          state.hover = -1
          window.refresh()
          window.stop_propagation()
        }
        return
      }
      _ => return
    }
    window.stop_propagation()
    state.hover = -1
    state.pinned = visible[next]
    window.refresh()
    select(visible[next], window, app)
    window.announce(describe(visible[next]))
  })
  |> ignore
  if focus.is_focus_visible(window) {
    focus_ring(plot_box, radius=theme.radius, line=Outside) |> ignore
  }
  if window.accessibility_recording() {
    let b = KitStrings::of(window)
    plot_box
    .a11y_role(Group)
    .a11y_label(b.chart_data)
    .a11y_hint(b.chart_data_hint)
    |> ignore
  }
  let center = if self.inner_ratio > 0.0 { self.center_label } else { None }
  let total_text = format(total)
  let inner_ratio = self.inner_ratio
  plot_box.child(
    @ui.canvas((bounds, window) => {
      chart_paint_pie(
        window, bounds, arcs, visible, all_colors, inner_ratio, progress, shown,
        center, total_text, state,
      )
    }).flex_1(),
  )
  |> ignore
  // ---- 提示气泡 ----
  if self.tooltip && shown >= 0 {
    if state.pie is Some(geometry) {
      let slice = self.slices[shown]
      let rows = [
        (
          all_colors[shown],
          slice.name,
          kit_format(text.chart_slice_value, [
            format(slice.value),
            chart_percent(slice.value, total),
          ]),
        ),
      ]
      let b = state.bounds
      // 跟着指针；键盘、轻点固定时落在这一块的中心线上
      let (ax, ay) = match (state.hover >= 0, state.pointer) {
        (true, Some(p)) => (p.x - b.x, p.y - b.y - 16.0)
        _ => {
          let mut anchor = (b.width / 2.0, b.height / 2.0)
          for arc in geometry.arcs {
            if visible[arc.index] == shown {
              let (dx, dy) = chart_arc_centroid(
                arc,
                geometry.inner,
                geometry.outer,
              )
              anchor = (
                Float::from_double(geometry.cx + dx) - b.x,
                Float::from_double(geometry.cy + dy) - b.y - 16.0,
              )
            }
          }
          anchor
        }
      }
      plot_box.child(
        chart_tooltip(window, self.id, None, rows, ax, ay, b.width, b.height),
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
    root
    .a11y_role(Figure)
    .a11y_label(self.label.unwrap_or(text.chart_pie))
    .a11y_description(
      chart_describe_pie(
        text,
        window.locale(),
        all_names,
        self.slices.map(s => s.value),
        format,
      ),
    )
    |> ignore
  }
  let root = match self.refine {
    Some(f) => f(root)
    None => root
  }
  root.into_any()
}
