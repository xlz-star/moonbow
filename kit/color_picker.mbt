// 取色器，移植自 gpui-kit 的 `color_picker.rs`（base 与 component 两层，Apache-2.0）：
// 触发元素是一个当前颜色的色块，点开弹出面板，面板里有
//
// - 饱和度 / 明度面板（二维，横向是饱和度、纵向是明度）、色相条、透明度条（棋盘格
//   底），用鼠标或手指按下、拖动，键盘上方向键微调（Shift 十倍）；
// - 十六进制输入框：输入合法的 `rgb`、`rgba`、`rrggbb`、`rrggbbaa`（`#` 可省）立即
//   生效；输入框没有焦点时显示当前颜色的规范写法；
// - 当前色预览，以及色板：一排“常用色”（`featured_colors`，默认是主题的红、蓝、绿、黄、
//   青、品红及各自的浅色）和 Tailwind 的 9 个色系 × 11 级。
//
// 与 gpui-kit 的不同：
//
// - gpui-kit 的面板是“色板 / HSLA 滑块”两个标签页，这里是 HSV 二维面板加色相条、
//   透明度条，色板放在同一个面板下半部分；
// - 值是 `@scene.Rgba`，由调用方保存，变了调用 `on_change`（gpui-kit 是 `Hsla` 的状态
//   实体加事件）；内部另存 HSV，饱和度或明度拖到 0 时色相不丢；
// - 色彩区域（饱和度/明度面板、色相条、透明度条）不随从右往左的布局镜像，和各平台
//   原生取色器一致；触发元素、标签和十六进制那一行跟着布局方向走；
// - 悬停色板预览不做（触屏上没有悬停），点色板直接选中；
// - 读屏：触发元素是弹出面板的按钮（名字“颜色 #RRGGBB”，有 `label` 时用它代替“颜色”）；
//   面板里饱和度/明度面板是一个 `Group`，里面是整个面板大小的“饱和度”“明度”两个 `Slider`，
//   色相条、透明度条各是一个 `Slider`，都支持增、减、设值，和方向键、拖动共用一条路径；十六进制
//   输入框的名字是“十六进制颜色”；常用色、色板是两组 `RadioGroup`，每格是 `RadioButton`（名字
//   是十六进制或“色系 色阶”，当前色是选中）。

///|
/// 十六进制输入框的占位文字（颜色写法的示意，各语言一样）。
let color_picker_hex_placeholder : String = "#RRGGBB"

///|
/// 面板里 Tailwind 色系的顺序。
let color_picker_palette_names : Array[String] = [
  "stone", "red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink",
]

///|
/// 面板内容的宽度（逻辑像素）。
let color_picker_panel_width : Float = 240.0

///|
/// 饱和度/明度面板的高度。
let color_picker_area_height : Float = 150.0

///|
/// 色相条、透明度条的粗细，和它们的可按区域高度。
let color_picker_bar_height : Float = 12.0

///|
let color_picker_bar_hit : Float = 22.0

///|
/// 把色块旁的手柄画在位置 `fraction` 上：手柄中心对着那个位置。
let color_picker_handle_size : Float = 16.0

///|
/// 取色器跨帧保存的状态。
priv struct ColorPickerState {
  /// 当前颜色（HSV，色相在饱和度或明度为 0 时也保留）
  mut hsva : Hsva
  /// 上一次外面给的值：和这次不同说明外面改了，要重新换算
  mut last_value : @scene.Rgba
  /// 十六进制输入框，第一次画面板时建
  mut input : @ui.Entity[@ui.TextInput]?
  mut subscription : @ui.Subscription?
  /// 输入框里上一次见到的文字：有变化才是用户输入
  mut last_text : String
  /// 每帧由 `ColorPicker` 刷新，输入框的观察者读它们
  mut alpha : Bool
  mut on_change : ((@scene.Rgba, @ui.Window, @ui.App) -> Unit)?
}

///|
let color_picker_states : @ui.KeyedState[ColorPickerState] = @ui.KeyedState::new()

///|
pub struct ColorPicker {
  priv id : String
  priv mut value : @scene.Rgba
  priv mut alpha : Bool
  priv mut featured : Array[@scene.Rgba]?
  priv mut palette : Bool
  priv mut label : String?
  priv mut size : Size
  priv mut disabled : Bool
  priv mut anchor : @ui.Anchor
  priv mut on_change : ((@scene.Rgba, @ui.Window, @ui.App) -> Unit)?
}

///|
/// 新建取色器：黑色、带透明度、带色板、中号。`id` 在同一个父元素下要唯一；触发元素
/// 是 `<id>-trigger`，面板里：饱和度/明度面板 `<id>-sv`、色相条 `<id>-hue`、透明度条
/// `<id>-alpha`、十六进制输入框容器 `<id>-hex`、常用色 `<id>-featured-<序号>`、
/// 色板 `<id>-swatch-<色系>-<色阶>`。
pub fn ColorPicker::new(id : String) -> ColorPicker {
  {
    id,
    value: @scene.rgb(0x000000U),
    alpha: true,
    featured: None,
    palette: true,
    label: None,
    size: Medium,
    disabled: false,
    anchor: TopLeft,
    on_change: None,
  }
}

///|
pub fn ColorPicker::value(
  self : ColorPicker,
  value : @scene.Rgba,
) -> ColorPicker {
  self.value = value
  self
}

///|
/// 是不是能调透明度，默认能。关掉后没有透明度条，颜色一律不透明。
pub fn ColorPicker::alpha(self : ColorPicker, alpha : Bool) -> ColorPicker {
  self.alpha = alpha
  self
}

///|
/// 面板里的常用色，比如用户最近用过的颜色。不给就用主题的 12 种颜色。
pub fn ColorPicker::featured_colors(
  self : ColorPicker,
  colors : Array[@scene.Rgba],
) -> ColorPicker {
  self.featured = Some(colors)
  self
}

///|
/// 面板里要不要画色板（常用色和 Tailwind 调色板），默认画。
pub fn ColorPicker::palette(self : ColorPicker, palette : Bool) -> ColorPicker {
  self.palette = palette
  self
}

///|
/// 色块旁边的文字。
pub fn ColorPicker::label(self : ColorPicker, label : String) -> ColorPicker {
  self.label = Some(label)
  self
}

///|
pub fn ColorPicker::with_size(self : ColorPicker, size : Size) -> ColorPicker {
  self.size = size
  self
}

///|
pub fn ColorPicker::small(self : ColorPicker) -> ColorPicker {
  self.with_size(Small)
}

///|
pub fn ColorPicker::large(self : ColorPicker) -> ColorPicker {
  self.with_size(Large)
}

///|
pub fn ColorPicker::disabled(
  self : ColorPicker,
  disabled : Bool,
) -> ColorPicker {
  self.disabled = disabled
  self
}

///|
/// 面板自己的锚角，默认 `TopLeft`：在触发元素下方、左边对齐。
pub fn ColorPicker::anchor(
  self : ColorPicker,
  anchor : @ui.Anchor,
) -> ColorPicker {
  self.anchor = anchor
  self
}

///|
/// 颜色变了（拖动、点色板、输入十六进制）：参数是新颜色。拖动时每次移动都调用。
pub fn ColorPicker::on_change(
  self : ColorPicker,
  handler : (@scene.Rgba, @ui.Window, @ui.App) -> Unit,
) -> ColorPicker {
  self.on_change = Some(handler)
  self
}

///|
pub impl @ui.IntoElement for ColorPicker with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend ColorPicker with @ui.IntoElement::{into_any}

///|
/// 颜色近似相等（逐分量差不到千分之一）。
fn color_close(a : @scene.Rgba, b : @scene.Rgba) -> Bool {
  (a.r - b.r).abs() < 0.001 &&
  (a.g - b.g).abs() < 0.001 &&
  (a.b - b.b).abs() < 0.001 &&
  (a.a - b.a).abs() < 0.001
}

///|
/// 色块：棋盘格底上盖当前色，圆角，边框。
fn color_picker_swatch(
  color : @scene.Rgba,
  size : Float,
  radius : Float,
) -> @ui.Div {
  let theme = Theme::global()
  let box = @ui.div()
    .size(size)
    .flex_none()
    .flex()
    .rounded(radius)
    .overflow_hidden()
    .border(1.0)
    .border_color(theme.colors.border)
  if color.a < 1.0 {
    box.child(cb_checker(size / 3.0)) |> ignore
  }
  box.child(@ui.div().absolute().top(0.0).left(0.0).size_full().bg(color))
}

///|
/// 手柄：白边圆圈，里面是它指的颜色，中心落在 (`x`, `y`)（相对放它的区域左上角）。
fn color_picker_handle(
  id : String,
  x : Float,
  y : Float,
  color : @scene.Rgba,
) -> @ui.Div {
  let half = color_picker_handle_size / 2.0
  @ui.div()
  .id(id)
  .absolute()
  .left(x - half)
  .top(y - half)
  .size(color_picker_handle_size)
  .rounded(half)
  .border(2.0)
  .border_color(@scene.rgb(0xFFFFFFU))
  .bg(color)
  .shadow({ r: 0.0, g: 0.0, b: 0.0, a: 0.35, }, blur=3.0)
}

///|
/// 键盘调节的步长：Shift 十倍。
fn color_picker_step(keystroke : @ui.Keystroke, base : Float) -> Float {
  if keystroke.modifiers.shift {
    base * 10.0
  } else {
    base
  }
}

///|
/// 色相条的七个色标：红、黄、绿、青、蓝、品红、红。
let color_picker_hue_stops : Array[UInt32] = [
  0xFF0000U, 0xFFFF00U, 0x00FF00U, 0x00FFFFU, 0x0000FFU, 0xFF00FFU, 0xFF0000U,
]

///|
/// 色相条的底：六段两色渐变首尾相接。
fn color_picker_hue_track(radius : Float) -> @ui.Div {
  let track = @ui.div()
    .w_full()
    .h(color_picker_bar_height)
    .flex()
    .rounded(radius)
    .overflow_hidden()
  for i in 0..<6 {
    track.child(
      @ui.div()
      .flex_1()
      .h_full()
      .bg(
        @scene.linear_gradient(
          90.0,
          @scene.linear_color_stop(@scene.rgb(color_picker_hue_stops[i]), 0.0),
          @scene.linear_color_stop(
            @scene.rgb(color_picker_hue_stops[i + 1]),
            1.0,
          ),
        ),
      ),
    )
    |> ignore
  }
  track
}

///|
/// 把 `element` 声明成取色面板里的读屏滑块：`get` 读当前值（`0..=max`，显示的单位），
/// `text` 是读出的值，`set` 把值设成 `v`（已夹在范围内），和拖动、方向键走同一个 `apply`。
fn color_picker_a11y_slider(
  element : @ui.Div,
  name : String,
  max : Double,
  get : () -> Double,
  text : String,
  set : (Double, @ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  element
  .a11y_role(Slider)
  .a11y_label(name)
  .a11y_value(text)
  .a11y_range(get(), min=0.0, max~, step=1.0, jump=10.0)
  .a11y_orientation(Horizontal)
  .a11y_on_increment((window, app) => set((get() + 1.0).min(max), window, app))
  .a11y_on_decrement((window, app) => set((get() - 1.0).max(0.0), window, app))
  .a11y_on_set_numeric_value((value, window, app) => {
    set(value.clamp(min=0.0, max~), window, app)
  })
}

///|
/// 0 到 1 的分量换成 0 到 100 的整数百分比。
fn color_percent(value : Float) -> Double {
  (value.to_double() * 100.0).round()
}

///|
/// 面板内容。`state` 是取色器的状态，`apply` 把新的 HSV 写进去并通知。
fn color_picker_panel(
  picker : ColorPicker,
  state : ColorPickerState,
  window : @ui.Window,
  app : @ui.App,
  apply : (Hsva, @ui.Window, @ui.App) -> Unit,
  done : (@ui.Window) -> Unit,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let c = theme.colors
  let width = color_picker_panel_width
  let hsva = state.hsva
  let current = hsva.to_rgba()
  let radius = theme.radius
  let id = picker.id
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  let ring_focus = (name : String) => {
    window.use_focus_handle("\{id}-\{name}#focus")
  }
  // ---- 饱和度/明度面板 ----
  let sv_focus = ring_focus("sv")
  let hue_color = Hsva::new(hsva.h, 1.0, 1.0, 1.0).to_rgba()
  let sv = @ui.div()
    .id("\{id}-sv")
    .w(width)
    .h(color_picker_area_height)
    .flex_none()
    .rounded(radius)
    .cursor_pointer()
    .bg(hue_color)
    .track_focus(sv_focus)
    .child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .size_full()
      .rounded(radius)
      .bg(
        @scene.linear_gradient(
          90.0,
          @scene.linear_color_stop(@scene.rgb(0xFFFFFFU), 0.0),
          @scene.linear_color_stop({ r: 1.0, g: 1.0, b: 1.0, a: 0.0, }, 1.0),
        ),
      ),
    )
    .child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .size_full()
      .rounded(radius)
      .bg(
        @scene.linear_gradient(
          180.0,
          @scene.linear_color_stop({ r: 0.0, g: 0.0, b: 0.0, a: 0.0, }, 0.0),
          @scene.linear_color_stop(@scene.rgb(0x000000U), 1.0),
        ),
      ),
    )
    .child(
      color_picker_handle(
        "\{id}-sv-handle",
        hsva.s * width,
        (1.0 - hsva.v) * color_picker_area_height,
        { ..current, a: 1.0, },
      ),
    )
  cb_pointer_area(sv, "\{id}-sv#pointer", window, (x, y, _, window, app) => {
    sv_focus.focus(window)
    apply(Hsva::new(state.hsva.h, x, 1.0 - y, state.hsva.a), window, app)
  })
  |> ignore
  sv.on_key_down((event, window, app) => {
    let k = event.keystroke
    if k.modifiers.control || k.modifiers.alt || k.modifiers.platform {
      return
    }
    let step = color_picker_step(k, 0.01)
    let h = state.hsva
    let next = match k.key {
      "left" => Some(Hsva::new(h.h, h.s - step, h.v, h.a))
      "right" => Some(Hsva::new(h.h, h.s + step, h.v, h.a))
      "up" => Some(Hsva::new(h.h, h.s, h.v + step, h.a))
      "down" => Some(Hsva::new(h.h, h.s, h.v - step, h.a))
      _ => None
    }
    if next is Some(next) {
      window.stop_propagation()
      apply(next, window, app)
    }
  })
  |> ignore
  if sv_focus.is_focus_visible(window) {
    focus_ring(sv, radius~, line=Outside) |> ignore
  }
  if text is Some(text) {
    let saturation = () => color_percent(state.hsva.s)
    let brightness = () => color_percent(state.hsva.v)
    sv
    .a11y_role(Group)
    .a11y_label(text.color_sv)
    .a11y_value(
      kit_format(text.color_sv_value, [
        a11y_number(saturation()),
        a11y_number(brightness()),
      ]),
    )
    .child(
      color_picker_a11y_slider(
        @ui.div()
        .id("\{id}-saturation")
        .absolute()
        .top(0.0)
        .left(0.0)
        .size_full(),
        text.color_saturation,
        100.0,
        saturation,
        "\{a11y_number(saturation())}%",
        (value, window, app) => {
          let h = state.hsva
          apply(
            Hsva::new(h.h, Float::from_double(value / 100.0), h.v, h.a),
            window,
            app,
          )
        },
      ),
    )
    .child(
      color_picker_a11y_slider(
        @ui.div()
        .id("\{id}-brightness")
        .absolute()
        .top(0.0)
        .left(0.0)
        .size_full(),
        text.color_brightness,
        100.0,
        brightness,
        "\{a11y_number(brightness())}%",
        (value, window, app) => {
          let h = state.hsva
          apply(
            Hsva::new(h.h, h.s, Float::from_double(value / 100.0), h.a),
            window,
            app,
          )
        },
      ),
    )
    |> ignore
  }
  // ---- 色相条 ----
  let hue_focus = ring_focus("hue")
  let hue = @ui.div()
    .id("\{id}-hue")
    .w(width)
    .h(color_picker_bar_hit)
    .flex_none()
    .flex()
    .items_center()
    .track_focus(hue_focus)
    .child(color_picker_hue_track(color_picker_bar_height / 2.0))
    .child(
      color_picker_handle(
        "\{id}-hue-handle",
        hsva.h / 360.0 * width,
        color_picker_bar_hit / 2.0,
        hue_color,
      ),
    )
  cb_pointer_area(hue, "\{id}-hue#pointer", window, (x, _, _, window, app) => {
    hue_focus.focus(window)
    let h = state.hsva
    apply(Hsva::new(x * 359.999, h.s, h.v, h.a), window, app)
  })
  |> ignore
  hue.on_key_down((event, window, app) => {
    let k = event.keystroke
    if k.modifiers.control || k.modifiers.alt || k.modifiers.platform {
      return
    }
    let step = color_picker_step(k, 1.0)
    let h = state.hsva
    let next = match k.key {
      "left" | "down" => Some(Hsva::new(h.h - step, h.s, h.v, h.a))
      "right" | "up" => Some(Hsva::new(h.h + step, h.s, h.v, h.a))
      "home" => Some(Hsva::new(0.0, h.s, h.v, h.a))
      "end" => Some(Hsva::new(359.0, h.s, h.v, h.a))
      _ => None
    }
    if next is Some(next) {
      window.stop_propagation()
      apply(next, window, app)
    }
  })
  |> ignore
  if hue_focus.is_focus_visible(window) {
    focus_ring(hue, radius=radius / 2.0, line=Outside) |> ignore
  }
  if text is Some(text) {
    let degrees = () => state.hsva.h.to_double().round()
    color_picker_a11y_slider(
      hue,
      text.color_hue,
      359.0,
      degrees,
      "\{a11y_number(degrees())}°",
      (value, window, app) => {
        let h = state.hsva
        apply(Hsva::new(Float::from_double(value), h.s, h.v, h.a), window, app)
      },
    )
    |> ignore
  }
  let column = v_flex().w(width).gap(8.0).child(sv).child(hue)
  // ---- 透明度条 ----
  if picker.alpha {
    let alpha_focus = ring_focus("alpha")
    let opaque = { ..current, a: 1.0, }
    let clear = { ..current, a: 0.0, }
    let bar = @ui.div()
      .w_full()
      .h(color_picker_bar_height)
      .flex()
      .rounded(color_picker_bar_height / 2.0)
      .overflow_hidden()
      .child(cb_checker(4.0))
      .child(
        @ui.div()
        .absolute()
        .top(0.0)
        .left(0.0)
        .size_full()
        .bg(
          @scene.linear_gradient(
            90.0,
            @scene.linear_color_stop(clear, 0.0),
            @scene.linear_color_stop(opaque, 1.0),
          ),
        ),
      )
    let alpha = @ui.div()
      .id("\{id}-alpha")
      .w(width)
      .h(color_picker_bar_hit)
      .flex_none()
      .flex()
      .items_center()
      .track_focus(alpha_focus)
      .child(bar)
      .child(
        color_picker_handle(
          "\{id}-alpha-handle",
          hsva.a * width,
          color_picker_bar_hit / 2.0,
          current,
        ),
      )
    cb_pointer_area(alpha, "\{id}-alpha#pointer", window, (x, _, _, window, app) => {
      alpha_focus.focus(window)
      let h = state.hsva
      apply(Hsva::new(h.h, h.s, h.v, x), window, app)
    })
    |> ignore
    alpha.on_key_down((event, window, app) => {
      let k = event.keystroke
      if k.modifiers.control || k.modifiers.alt || k.modifiers.platform {
        return
      }
      let step = color_picker_step(k, 0.01)
      let h = state.hsva
      let next = match k.key {
        "left" | "down" => Some(Hsva::new(h.h, h.s, h.v, h.a - step))
        "right" | "up" => Some(Hsva::new(h.h, h.s, h.v, h.a + step))
        "home" => Some(Hsva::new(h.h, h.s, h.v, 0.0))
        "end" => Some(Hsva::new(h.h, h.s, h.v, 1.0))
        _ => None
      }
      if next is Some(next) {
        window.stop_propagation()
        apply(next, window, app)
      }
    })
    |> ignore
    if alpha_focus.is_focus_visible(window) {
      focus_ring(alpha, radius=radius / 2.0, line=Outside) |> ignore
    }
    if text is Some(text) {
      let percent = () => color_percent(state.hsva.a)
      color_picker_a11y_slider(
        alpha,
        text.color_alpha,
        100.0,
        percent,
        "\{a11y_number(percent())}%",
        (value, window, app) => {
          let h = state.hsva
          apply(
            Hsva::new(h.h, h.s, h.v, Float::from_double(value / 100.0)),
            window,
            app,
          )
        },
      )
      |> ignore
    }
    column.child(alpha) |> ignore
  }
  // ---- 预览加十六进制输入框 ----
  let input = match state.input {
    Some(input) => input
    None => {
      let input = app.new_entity(input => {
        @ui.TextInput::new(input, placeholder=color_picker_hex_placeholder, style_fn=() => {
          input_style(size=Small)
        })
      })
      state.input = Some(input)
      state.subscription = Some(
        app.observe(input, (_, app) => {
          let text = input.read(app).text()
          if text == state.last_text {
            return
          }
          state.last_text = text
          guard color_from_hex(text) is Some(parsed) else { return }
          let parsed = if state.alpha { parsed } else { { ..parsed, a: 1.0, } }
          if color_close(parsed, state.hsva.to_rgba()) {
            return
          }
          let next = Hsva::from_rgba(parsed, hue=state.hsva.h)
          state.hsva = next
          window.refresh()
          if state.on_change is Some(handler) {
            handler(next.to_rgba(), window, app)
          }
        }),
      )
      input
    }
  }
  if text is Some(text) {
    input.update(app, (ti, cx) => ti.set_a11y_label(Some(text.color_hex), cx))
  }
  // 输入框没有焦点时显示规范写法
  let canonical = color_to_hex(current, alpha=picker.alpha)
  if !input.read(app).focus_handle().is_focused(window) &&
    input.read(app).text() != canonical {
    state.last_text = canonical
    input.update(app, (ti, cx) => ti.set_text(canonical, cx))
  }
  column.child(
    h_flex()
    .id("\{id}-hex")
    .flex_row_dir(app)
    .gap(8.0)
    .child(color_picker_swatch(current, 24.0, radius))
    .child(@ui.div().flex_1().min_w(0.0).child(input)),
  )
  |> ignore
  // ---- 色板 ----
  if picker.palette {
    let featured = match picker.featured {
      Some(colors) => colors
      None =>
        [
          c.red,
          c.red_light,
          c.blue,
          c.blue_light,
          c.green,
          c.green_light,
          c.yellow,
          c.yellow_light,
          c.cyan,
          c.cyan_light,
          c.magenta,
          c.magenta_light,
        ]
    }
    let pick = (color : @scene.Rgba, window : @ui.Window, app : @ui.App) => {
      apply(
        Hsva::from_rgba(
          if picker.alpha {
            color
          } else {
            { ..color, a: 1.0, }
          },
          hue=state.hsva.h,
        ),
        window,
        app,
      )
    }
    let cell = (name : String, label : String, color : @scene.Rgba) => {
      let selected = color_close(color, current)
      let swatch = @ui.div()
        .id(name)
        .size(18.0)
        .flex_none()
        .rounded(4.0)
        .cursor_pointer()
        .bg(color)
        .border(1.0)
        .border_color(if selected { c.foreground } else { c.border })
        .hover(s => s.border_color(c.ring))
        .on_click((_, window, app) => pick(color, window, app))
      if text is Some(_) {
        swatch
        .a11y_role(RadioButton)
        .a11y_label(label)
        .a11y_toggled(if selected { True } else { False })
        |> ignore
      }
      swatch
    }
    let featured_row = h_flex().gap(4.0).flex_wrap()
    if text is Some(text) {
      featured_row.a11y_role(RadioGroup).a11y_label(text.color_featured)
      |> ignore
    }
    for i, color in featured {
      featured_row.child(
        cell(
          "\{id}-featured-\{i}",
          color_to_hex(color, alpha=picker.alpha),
          color,
        ),
      )
      |> ignore
    }
    column.child(Separator::horizontal()).child(featured_row) |> ignore
    let rows = v_flex().gap(3.0)
    if text is Some(text) {
      rows.a11y_role(RadioGroup).a11y_label(text.color_palette) |> ignore
    }
    let strings = KitStrings::of(window)
    for index, name in color_picker_palette_names {
      guard palette_row(name) is Some(shades) else { continue }
      // 色系名按语言读出来，元素编号仍用英文名
      let spoken = strings.color_palette_names.get(index).unwrap_or(name)
      let row = h_flex().gap(3.0)
      for i, shade in shades {
        row.child(
          cell(
            "\{id}-swatch-\{name}-\{palette_scales[i]}",
            "\{spoken} \{palette_scales[i]}",
            @scene.rgb(shade),
          ),
        )
        |> ignore
      }
      rows.child(row) |> ignore
    }
    column.child(rows) |> ignore
  }
  column
  .child(
    h_flex()
    .justify_end()
    .child(
      Button::new("\{id}-done")
      .label(KitStrings::of(window).done)
      .primary()
      .small()
      .on_click((window, _) => done(window)),
    ),
  )
  .into_any()
}

///|
pub impl @ui.RenderOnce for ColorPicker with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let state = window.use_keyed_state(color_picker_states, self.id, () => {
    hsva: Hsva::from_rgba(self.value),
    last_value: self.value,
    input: None,
    subscription: None,
    last_text: "",
    alpha: self.alpha,
    on_change: self.on_change,
  })
  state.alpha = self.alpha
  state.on_change = self.on_change
  // 外面给的值变了：重新换算；和内部的 HSV 等价时（调用方把我们发出的值原样传回）
  // 不动它，不然色相、饱和度会在换算里漂移
  if !color_close(state.last_value, self.value) {
    state.last_value = self.value
    if !color_close(self.value, state.hsva.to_rgba()) {
      state.hsva = Hsva::from_rgba(self.value, hue=state.hsva.h)
    }
  }
  if !self.alpha && state.hsva.a < 1.0 {
    state.hsva = { ..state.hsva, a: 1.0, }
  }
  let apply = (hsva : Hsva, window : @ui.Window, app : @ui.App) => {
    let hsva = if self.alpha { hsva } else { { ..hsva, a: 1.0, } }
    if hsva == state.hsva {
      return
    }
    state.hsva = hsva
    window.refresh()
    if self.on_change is Some(handler) {
      handler(hsva.to_rgba(), window, app)
    }
  }
  let current = state.hsva.to_rgba()
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  let swatch_size = self.size.input_height() - 12.0
  let trigger = @ui.div()
    .id("\{self.id}-trigger")
    .flex()
    .flex_row_dir(app)
    .items_center()
    .gap(8.0)
    .h(
      if self.label is Some(_) {
        self.size.fit_input_height(window)
      } else {
        self.size.input_height()
      },
    )
    .px(6.0)
    .rounded(theme.radius)
    .border(1.0)
    .border_color(c.input)
    .bg(theme.input_background())
    .text_color(c.foreground)
    .text_size(self.size.input_text_size())
    .child(color_picker_swatch(current, swatch_size, theme.radius / 2.0))
  if self.label is Some(label) {
    let caption = @ui.div().child(label)
    if text is Some(_) {
      // 读屏：文字已经在按钮的名字里
      caption.a11y_exclude() |> ignore
    }
    trigger.child(caption) |> ignore
  }
  if self.disabled {
    trigger.opacity(0.5) |> ignore
  } else {
    trigger.cursor_pointer() |> ignore
  }
  if text is Some(text) {
    let name = self.label.unwrap_or(text.color)
    trigger.a11y_label("\{name} \{color_to_hex(current, alpha=self.alpha)}")
    |> ignore
    if self.disabled {
      trigger.a11y_role(Button).a11y_disabled() |> ignore
    }
  }
  let focus = window
    .use_focus_handle("\{self.id}-trigger#focus")
    .tab_stop(!self.disabled)
  if !self.disabled {
    trigger.track_focus(focus) |> ignore
    if focus.is_focus_visible(window) {
      focus_ring(trigger, radius=theme.radius, border=1.0) |> ignore
    }
  }
  if self.disabled {
    return trigger.into_any()
  }
  @ui.component(
    Popover::new("\{self.id}-popover")
    .anchor(self.anchor)
    .trigger(trigger)
    .content_with_state((popover, window, app) => {
      color_picker_panel(self, state, window, app, apply, w => {
        popover.dismiss(w)
      })
    }),
  )
}
