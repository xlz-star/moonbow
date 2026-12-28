// 滑块，移植自 gpui-kit 的 `slider.rs`（Apache-2.0）：横向或竖向的轨道，已选
// 部分用 `slider_bar` 色，圆形滑钮悬停、按住、获得焦点时外面长出一圈弹簧动画的
// 光环。单个滑钮是一个值，两个滑钮是一个范围（起点滑钮不越过终点滑钮）。整个
// 滑块只有一个焦点（范围滑块也是），按键移动终点滑钮，光环也画在终点滑钮上；
// 起点滑钮用鼠标拖。值由调用方保存：在轨道上按下、拖动，或者滑块获得焦点后按键时
// 调用 `on_change`（`on_range_change`）；松开鼠标、每次按键走完一步后调用
// `on_release`（`on_range_release`），相当于“提交”。
//
// 布局方向取自应用的全局设置（`@ui.LayoutDirection::global`）：从右往左时横向滑块
// 从右边起、往左增大，左方向键增大；竖向的不受影响。
//
// 键盘（滑块获得焦点时）：方向键走一步（`step`，连续的滑块走范围的百分之一），
// PageUp、PageDown 走十步，Home、End 到两端。竖着的滑块往上增大；横着的在
// 右到左的布局里往左增大。禁用的滑块不画滑钮，也不响应鼠标、按键。

///|
/// 滑块跨帧保存的状态。值每帧都由调用方的值覆盖；拖动中调用方还没来得及
/// 重画时，用这里最新的值。
priv struct SliderState {
  mut value : SliderValue
  /// 上一帧轨道（那条细条）的位置
  mut bounds : @scene.Bounds
  /// 用户按下后动过：松开时才调用 `on_release`
  mut dragging : Bool
  /// 拖动的是不是起点滑钮
  mut active_start : Bool
  /// 起点（下标 0）、终点（下标 1）滑钮的悬停、按下状态
  hover : Array[Bool]
  pressed : Array[Bool]
}

///|
fn SliderState::new(value : SliderValue) -> SliderState {
  {
    value,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    dragging: false,
    active_start: false,
    hover: [false, false],
    pressed: [false, false],
  }
}

///|
let slider_states : @ui.KeyedState[SliderState] = @ui.KeyedState::new()

///|
/// 拖动滑块的载荷类型，载荷是滑块的 id：`Div::on_drag_move` 收到所有滑块的拖动，
/// 按 id 认出是不是自己的。
let slider_drag : @ui.DragType[String] = @ui.DragType::new()

///|
pub struct Slider {
  priv id : String
  priv mut axis : @ui.Axis
  priv mut value : SliderValue
  priv mut min : Double
  priv mut max : Double
  priv mut step : Double
  priv mut mapping : ValueMapping
  priv mut disabled : Bool
  priv mut tab_stop : Bool
  priv mut tab_index : Int32
  priv mut reverse : Bool
  priv mut bar_color : @scene.Rgba?
  priv mut thumb_color : @scene.Background?
  priv mut corner_radii : @scene.Corners?
  priv mut width : Float?
  priv mut height : Float?
  priv mut on_change : ((Double, @ui.Window, @ui.App) -> Unit)?
  priv mut on_range_change : ((Double, Double, @ui.Window, @ui.App) -> Unit)?
  priv mut on_release : ((Double, @ui.Window, @ui.App) -> Unit)?
  priv mut on_range_release : ((Double, Double, @ui.Window, @ui.App) -> Unit)?
  /// 读屏读出的名字（“音量”），滑块本身没有可见的文字
  priv mut a11y_label : String?
}

///|
/// 新建滑块，范围 0 到 100、步长 1，值是 0。`id` 在同一个父元素下要唯一。
pub fn Slider::new(id : String) -> Slider {
  {
    id,
    axis: Horizontal,
    value: Single(0.0),
    min: 0.0,
    max: 100.0,
    step: 1.0,
    mapping: Linear,
    disabled: false,
    tab_stop: true,
    tab_index: 0,
    reverse: false,
    bar_color: None,
    thumb_color: None,
    corner_radii: None,
    width: None,
    height: None,
    on_change: None,
    on_range_change: None,
    on_release: None,
    on_range_release: None,
    a11y_label: None,
  }
}

///|
/// 单个滑钮的值。
pub fn Slider::value(self : Slider, value : Double) -> Slider {
  self.value = Single(value)
  self
}

///|
/// 两个滑钮：范围的起点和终点。
pub fn Slider::range(self : Slider, start : Double, end : Double) -> Slider {
  self.value = Range(start, end)
  self
}

///|
/// 读屏读出的名字（“音量”）。滑块没有可见的文字，不设时读屏只能念“滑块”。
pub fn Slider::a11y_label(self : Slider, label : String) -> Slider {
  self.a11y_label = Some(label)
  self
}

///|
pub fn Slider::min(self : Slider, min : Double) -> Slider {
  self.min = min
  self
}

///|
pub fn Slider::max(self : Slider, max : Double) -> Slider {
  self.max = max
  self
}

///|
/// 步长：拖动时取整到从 `min` 数起它的倍数，方向键每次走一步。不是正的有限数时
/// 值是连续的，方向键每次走范围的百分之一。
pub fn Slider::step(self : Slider, step : Double) -> Slider {
  self.step = step
  self
}

///|
/// 值和滑钮位置的对应关系，默认线性。对数要求 `min` 大于 0 且小于 `max`，
/// 否则渲染时中止。
pub fn Slider::mapping(self : Slider, mapping : ValueMapping) -> Slider {
  self.mapping = mapping
  self
}

///|
pub fn Slider::axis(self : Slider, axis : @ui.Axis) -> Slider {
  self.axis = axis
  self
}

///|
pub fn Slider::horizontal(self : Slider) -> Slider {
  self.axis(Horizontal)
}

///|
/// 竖着的滑块，最小值在下面。默认高 120 像素。
pub fn Slider::vertical(self : Slider) -> Slider {
  self.axis(Vertical)
}

///|
pub fn Slider::disabled(self : Slider, disabled : Bool) -> Slider {
  self.disabled = disabled
  self
}

///|
pub fn Slider::tab_stop(self : Slider, tab_stop : Bool) -> Slider {
  self.tab_stop = tab_stop
  self
}

///|
/// 在 Tab 顺序里的位置：小的靠前，负数在 0 之前，相同的按绘制顺序，默认 0。
/// 整个滑块（范围滑块也是）是一个停靠点。
pub fn Slider::tab_index(self : Slider, tab_index : Int32) -> Slider {
  self.tab_index = tab_index
  self
}

///|
/// 反过来填充：默认从最小端填到滑钮，这个选项改成从滑钮填到最大端，适合表示
/// 剩余量（比如剩余时间）。只改外观，值、事件、交互都不变；只对单个滑钮有效，
/// 范围滑块忽略它。
pub fn Slider::reverse(self : Slider) -> Slider {
  self.reverse = true
  self
}

///|
/// 已选部分和滑钮边框的颜色，默认是主题的 `slider_bar`。
pub fn Slider::bar_color(self : Slider, color : @scene.Rgba) -> Slider {
  self.bar_color = Some(color)
  self
}

///|
/// 滑钮中间的颜色，默认是主题的 `slider_thumb`。
pub fn[B : @scene.IntoBackground] Slider::thumb_color(
  self : Slider,
  color : B,
) -> Slider {
  self.thumb_color = Some(color.into_background())
  self
}

///|
/// 轨道的圆角，默认是尽量圆（主题把圆角设成 0 时是直角）。
pub fn Slider::radius(self : Slider, radius : Float) -> Slider {
  self.corner_radii = Some(@scene.Corners::all(radius))
  self
}

///|
/// 轨道四个角各自的圆角。
pub fn Slider::corner_radii(self : Slider, corners : @scene.Corners) -> Slider {
  self.corner_radii = Some(corners)
  self
}

///|
/// 固定宽度，默认横向的占满父元素。
pub fn Slider::w(self : Slider, width : Float) -> Slider {
  self.width = Some(width)
  self
}

///|
/// 固定高度，默认竖向的 120 像素。
pub fn Slider::h(self : Slider, height : Float) -> Slider {
  self.height = Some(height)
  self
}

///|
/// 单个滑钮的值变了：按下、拖动时每次移动都调用，按键走一步调用一次。
pub fn Slider::on_change(
  self : Slider,
  handler : (Double, @ui.Window, @ui.App) -> Unit,
) -> Slider {
  self.on_change = Some(handler)
  self
}

///|
/// 范围的起点或终点变了，参数是新的起点、终点。
pub fn Slider::on_range_change(
  self : Slider,
  handler : (Double, Double, @ui.Window, @ui.App) -> Unit,
) -> Slider {
  self.on_range_change = Some(handler)
  self
}

///|
/// 单个滑钮的一次调整结束：按下、拖动后松开鼠标，或者按键走完一步（先
/// `on_change`，再 `on_release`）。
pub fn Slider::on_release(
  self : Slider,
  handler : (Double, @ui.Window, @ui.App) -> Unit,
) -> Slider {
  self.on_release = Some(handler)
  self
}

///|
pub fn Slider::on_range_release(
  self : Slider,
  handler : (Double, Double, @ui.Window, @ui.App) -> Unit,
) -> Slider {
  self.on_range_release = Some(handler)
  self
}

///|
pub impl @ui.IntoElement for Slider with fn into_any(self) {
  @ui.component(self)
}

///|
/// 滑钮光环的宽度，完全长出来时。
let thumb_ring_width : Float = 3.0

///|
/// 完全长出来的光环的不透明度。
let thumb_ring_opacity : Float = 0.5

///|
/// 设绝对定位元素的边：按父元素尺寸的比例。
fn set_inset_bottom(element : @ui.Div, fraction : Float) -> Unit {
  let style = element.style()
  style.inset = { ..style.inset, bottom: @ui.Length::Fraction(fraction), }
}

///|
fn set_inset_top(element : @ui.Div, fraction : Float) -> Unit {
  let style = element.style()
  style.inset = { ..style.inset, top: @ui.Length::Fraction(fraction), }
}

///|
pub impl @ui.RenderOnce for Slider with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let axis = self.axis
  let vertical = axis is Vertical
  if self.mapping.is_logarithmic() {
    guard self.min > 0.0 && self.max > self.min else {
      abort("对数滑块要求 min 大于 0 且小于 max")
    }
  }
  let scale : SliderScale = {
    min: self.min,
    max: self.max,
    step: self.step,
    mapping: self.mapping,
  }
  let is_range = self.value.is_range()
  let state = window.use_keyed_state(slider_states, self.id, () => {
    SliderState::new(self.value)
  })
  state.value = self.value
  let (start_p, end_p) = scale.percentages(self.value)
  let (bar_start, bar_end) = if self.reverse && !is_range {
    // 从滑钮填到最大端
    (end_p, 0.0)
  } else {
    (start_p, 1.0 - end_p)
  }
  let bar : @scene.Background = match self.bar_color {
    Some(color) => Solid(color)
    None => theme.tokens.slider_bar.background
  }
  let thumb_bg : @scene.Background = match self.thumb_color {
    Some(color) => color
    None => theme.tokens.slider_thumb.background
  }
  // 轨道默认是胶囊；主题把圆角设成 0 时是直角。调用方给的圆角优先
  let radius_full = theme.radius_full()
  let corners = self.corner_radii.unwrap_or(@scene.Corners::all(radius_full))
  let step_size = accessibility_step(self.min, self.max, self.step)
  let range = self.max - self.min
  let enabled = !self.disabled
  // 竖向的长度用像素：条、轨道、根元素逐层按百分比取父元素的高度，在父元素
  // 高度不确定的容器里会变成 0
  let length = self.height.unwrap_or(120.0)
  // 整个滑块只有一个焦点句柄（范围滑块也一样）：方向键移动终点滑钮，所以光环
  // 也画在终点滑钮上
  let focus = window
    .use_focus_handle("\{self.id}-focus")
    .tab_index(self.tab_index)
    .tab_stop(self.tab_stop && enabled)
  let focused = focus.is_focused(window)
  // 事件处理里共用的动作 -------------------------------------------------
  let emit_change = (value : SliderValue, window : @ui.Window, app : @ui.App) => {
    match value {
      Single(v) =>
        if self.on_change is Some(handler) {
          handler(v, window, app)
        }
      Range(a, b) =>
        if self.on_range_change is Some(handler) {
          handler(a, b, window, app)
        }
    }
  }
  let emit_release = (value : SliderValue, window : @ui.Window, app : @ui.App) => {
    match value {
      Single(v) =>
        if self.on_release is Some(handler) {
          handler(v, window, app)
        }
      Range(a, b) =>
        if self.on_range_release is Some(handler) {
          handler(a, b, window, app)
        }
    }
  }
  // 指针离最小一端多远：横向是起始边（右到左时是右边），竖向是下边。布局方向
  // 在事件到来时读，不用画这一帧时的
  let along = (position : @ui.Point, app : @ui.App) => {
    let b = state.bounds
    if vertical {
      (b.bottom() - position.y).to_double()
    } else if @ui.LayoutDirection::global(app).is_rtl() {
      (b.right() - position.x).to_double()
    } else {
      (position.x - b.x).to_double()
    }
  }
  let total = () => {
    let b = state.bounds
    (if vertical { b.height } else { b.width }).to_double()
  }
  let nearer_start = (position : @ui.Point, app : @ui.App) => {
    is_range &&
    total() > 0.0 &&
    scale.is_nearer_start(state.value, along(position, app), total())
  }
  let update_by_position = (
    position : @ui.Point,
    is_start : Bool,
    window : @ui.Window,
    app : @ui.App,
  ) => {
    state.dragging = true
    let size = total()
    if size <= 0.0 {
      return
    }
    // 滑钮落在值上（取整后的位置），而不是指针处
    let next = scale.value_at(state.value, along(position, app), size, is_start)
    state.value = next
    emit_change(next, window, app)
  }
  let release = (window : @ui.Window, app : @ui.App) => {
    if state.dragging {
      state.dragging = false
      emit_release(state.value, window, app)
    }
  }
  let set_pressed = (is_start : Bool, pressed : Bool, window : @ui.Window) => {
    let i = if is_start { 0 } else { 1 }
    if state.pressed[i] != pressed {
      state.pressed[i] = pressed
      window.refresh()
    }
  }
  // 滑钮 ----------------------------------------------------------------
  let make_thumb = (is_start : Bool, position : Double, focused : Bool) => {
    let i = if is_start { 0 } else { 1 }
    let name = if is_start { "start" } else { "end" }
    // 悬停、按住、获得焦点时光环长出来
    let active = focused || state.hover[i] || state.pressed[i]
    let target : Float = if active { 1.0 } else { 0.0 }
    let progress = window.spring(
      target,
      theme.motion.spring_control,
      id="\{self.id}-ring-\{name}",
    )
    let ring_width = thumb_ring_width * progress
    let ring_color = { ..c.ring, a: thumb_ring_opacity * progress, }
    let thumb = @ui.div()
      .id("\{self.id}-thumb-\{name}")
      .absolute()
      .flex()
      .items_center()
      .justify_center()
      .flex_none()
      .rounded(radius_full)
      .bg(bar.opacity(0.5))
      .size(rem(1.0))
      .p(1.0)
    let pos = Float::from_double(position)
    // 让滑钮中心落在值上：相对轨道居中，再沿主轴退回半个滑钮
    if vertical {
      set_inset_bottom(thumb, pos)
      thumb.left(-rem(0.3125)).mb(-rem(0.5)) |> ignore
    } else {
      // 离起点边（右到左时是右边）`pos`，起点边那一侧的外边距退回半个滑钮
      thumb.top(-rem(0.3125)).inset_s_relative(pos, app).ms(-rem(0.5), app)
      |> ignore
    }
    // 光环从滑钮边缘向外长：往外缩进自己的宽度，里沿正好贴着滑钮
    thumb
    .child(
      @ui.div()
      .flex_none()
      .absolute()
      .top(-ring_width)
      .left(-ring_width)
      .right(-ring_width)
      .bottom(-ring_width)
      .rounded(radius_full)
      .border(ring_width)
      .border_color(ring_color),
    )
    .child(@ui.div().flex_none().size_full().rounded(radius_full).bg(thumb_bg))
    |> ignore
    thumb.on_hover((entered, window, _) => {
      if state.hover[i] != entered {
        state.hover[i] = entered
        window.refresh()
      }
    })
    |> ignore
    // 在滑钮上按下：滑钮自己拖，按下时值不动（指针不一定在中心），拖动了才改；
    // 按下的事件不再传给轨道，不然轨道会让值跳到指针处
    thumb.on_mouse_down(Left, (_, window, _) => {
      window.stop_propagation()
      state.active_start = is_start
      set_pressed(is_start, true, window)
      if !typing_on_touch(window) {
        focus.focus(window)
      }
    })
    |> ignore
    thumb.on_drag(slider_drag, self.id, (_, _, _, app) => @ui.Empty::view(app))
    |> ignore
    thumb
  }
  // 条：未选部分的底，上面叠已选部分和滑钮 ---------------------------------
  let fill = @ui.div().absolute().bg(bar).rounded(radius_full)
  if vertical {
    fill.w_full() |> ignore
    set_inset_bottom(fill, Float::from_double(bar_start))
    set_inset_top(fill, Float::from_double(bar_end))
  } else {
    // 已选部分从起点边算起（右到左时是右边）
    fill
    .h_full()
    .inset_s_relative(Float::from_double(bar_start), app)
    .inset_e_relative(Float::from_double(bar_end), app)
    |> ignore
  }
  let bar_div = @ui.div()
    .id("\{self.id}-bar")
    .bg(bar.opacity(0.2))
    .active(s => s.bg(bar.opacity(0.4)))
    .corner_radii(corners)
  if vertical {
    bar_div.h(length).w(rem(0.375)) |> ignore
  } else {
    bar_div.w_full().h(rem(0.375)) |> ignore
  }
  bar_div
  .child(fill)
  .child(
    fill_probe((bounds, window) => {
      // 把条的位置记下来，拖动时按它把指针位置换算成值
      state.bounds = bounds
      // 松开鼠标（在不在滑块上都算）：光环收回，拖动过就提交一次
      if enabled {
        window.on_mouse_event((event, phase, window, app) => {
          if phase is Capture && event is Up(e) && e.button is Left {
            set_pressed(true, false, window)
            set_pressed(false, false, window)
            release(window, app)
          }
        })
      }
    }),
  )
  |> ignore
  // 读屏：单个滑块的语义在根元素上；范围滑块根元素是一组，起点、终点两个滑钮各是一个滑块
  let declare_a11y : ((@ui.Div, Bool) -> Unit)? = if window.accessibility_recording() {
    Some((element, is_start) => {
      let adjust = (delta : Double, window : @ui.Window, app : @ui.App) => {
        let next = step_thumb(
          state.value,
          is_start,
          delta,
          self.min,
          self.max,
          self.step,
        )
        if next != state.value {
          state.value = next
          emit_change(next, window, app)
          emit_release(next, window, app)
        }
      }
      let set_to = (value : Double, window : @ui.Window, app : @ui.App) => {
        let next = thumb_value_at(
          state.value,
          is_start,
          value,
          self.min,
          self.max,
          self.step,
        )
        if next != state.value {
          state.value = next
          emit_change(next, window, app)
          emit_release(next, window, app)
        }
      }
      let value = if is_start { self.value.start() } else { self.value.end() }
      // 范围滑块里两个滑钮互相夹着：起点最大到终点，终点最小到起点
      let low = if is_range && !is_start {
        self.value.start()
      } else {
        self.min
      }
      let high = if is_range && is_start { self.value.end() } else { self.max }
      let text = KitStrings::of(window)
      let name = self.a11y_label.unwrap_or("")
      let name = if is_range {
        let part = if is_start { text.range_start } else { text.range_end }
        if name.is_empty() {
          part
        } else {
          "\{name} \{part}"
        }
      } else {
        name
      }
      element
      .a11y_role(Slider)
      .a11y_label(name)
      .a11y_range(
        value,
        min=low,
        max=high,
        step=step_size,
        jump=step_size * page_steps,
      )
      .a11y_orientation(if vertical { Vertical } else { Horizontal })
      |> ignore
      if enabled {
        element
        .a11y_on_increment((window, app) => adjust(step_size, window, app))
        .a11y_on_decrement((window, app) => adjust(-step_size, window, app))
        .a11y_on_set_numeric_value(set_to)
        |> ignore
      } else {
        element.a11y_disabled() |> ignore
      }
    })
  } else {
    None
  }
  if enabled {
    if is_range {
      let start_thumb = make_thumb(true, start_p, false)
      if declare_a11y is Some(declare_a11y) {
        declare_a11y(start_thumb, true)
      }
      bar_div.child(start_thumb) |> ignore
    }
    let end_thumb = make_thumb(false, end_p, focused)
    if is_range && declare_a11y is Some(declare_a11y) {
      declare_a11y(end_thumb, false)
    }
    bar_div.child(end_thumb) |> ignore
  }
  let track = @ui.div().id("\{self.id}-track").flex().flex_none().child(bar_div)
  if vertical {
    track.justify_center().w(rem(1.5)).h(length) |> ignore
  } else {
    track.items_center().h(rem(1.5)).w_full() |> ignore
  }
  if enabled {
    // 在轨道上按下：最近的滑钮跳到指针处，继续拖就继续移动它
    track
    .on_mouse_down(Left, (event, window, app) => {
      let is_start = nearer_start(event.position, app)
      state.active_start = is_start
      set_pressed(is_start, true, window)
      if !typing_on_touch(window) {
        focus.focus(window)
      }
      update_by_position(event.position, is_start, window, app)
    })
    .on_drag(slider_drag, self.id, (_, _, _, app) => @ui.Empty::view(app))
    // 拖动中：按指针位置移动正在拖的滑钮，指针在不在轨道上都一样
    .on_drag_move(slider_drag, (event, window, app) => {
      if event.drag == self.id {
        update_by_position(
          event.event.position,
          state.active_start,
          window,
          app,
        )
      }
    })
    |> ignore
  }
  let root = @ui.div()
    .id(self.id)
    .flex()
    .items_center()
    .justify_center()
    .flex_1()
    .text_color(c.foreground)
    .child(track)
  if vertical {
    root.h(length) |> ignore
    if self.width is Some(width) {
      root.w(width) |> ignore
    }
  } else {
    match self.width {
      Some(width) => root.w(width) |> ignore
      None => root.w_full() |> ignore
    }
    if self.height is Some(height) {
      root.h(height) |> ignore
    }
  }
  // 禁用时焦点还在滑块上：留在焦点树里，Tab 才能往两个方向离开
  if enabled || focused {
    keep_typing(root).track_focus(focus) |> ignore
  }
  if declare_a11y is Some(declare_a11y) {
    if is_range {
      // 范围滑块：根是一组；禁用时没有滑钮，范围写在值里
      root.a11y_role(Group).a11y_label(self.a11y_label.unwrap_or("")) |> ignore
      if !enabled {
        root
        .a11y_value(
          "\{a11y_number(self.value.start())} – \{a11y_number(self.value.end())}",
        )
        .a11y_disabled()
        |> ignore
      }
    } else {
      declare_a11y(root, false)
    }
  }
  if enabled {
    // 按键：滑块获得焦点时，方向键、翻页键、Home、End 移动终点滑钮
    root.on_key_down((event, window, app) => {
      let rtl = @ui.LayoutDirection::global(app).is_rtl()
      guard key_delta(event.keystroke, axis, rtl, step_size, range)
        is Some(delta) else {
        return
      }
      let next = step_thumb(
        state.value,
        false,
        delta,
        self.min,
        self.max,
        self.step,
      )
      if next != state.value {
        state.value = next
        emit_change(next, window, app)
        // 按键走一步就是完整的一次调整
        emit_release(next, window, app)
      }
      window.stop_propagation()
    })
    |> ignore
  }
  root.into_any()
}
