// 开关，移植自 gpui-kit 的 `switch.rs`（Apache-2.0）：圆角轨道里的滑块按
// 弹簧滑到另一端。状态由调用方保存，点击或按回车、空格时调用 `on_click(下一个状态)`。

///|
/// 标签在开关的哪一边。
#derive(Eq, Debug)
pub(all) enum LabelSide {
  Left
  Right
}

///|
pub struct Switch {
  priv id : String
  priv mut label : String?
  priv mut label_side : LabelSide
  priv mut checked : Bool
  priv mut disabled : Bool
  priv mut size : Size
  priv mut color : @scene.Rgba?
  priv mut focus_ring : Bool
  priv mut tab_stop : Bool
  priv mut tab_index : Int32
  priv mut tooltip : String?
  priv mut tooltip_show_delay : Double?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv mut on_click : ((Bool, @ui.Window, @ui.App) -> Unit)?
}

///|
/// 新建开关。`id` 在同一个父元素下要唯一。
pub fn Switch::new(id : String) -> Switch {
  {
    id,
    label: None,
    label_side: Right,
    checked: false,
    disabled: false,
    size: Medium,
    color: None,
    focus_ring: true,
    tab_stop: true,
    tab_index: 0,
    tooltip: None,
    tooltip_show_delay: None,
    refine: None,
    on_click: None,
  }
}

///|
pub fn Switch::label(self : Switch, label : String) -> Switch {
  self.label = Some(label)
  self
}

///|
pub fn Switch::label_side(self : Switch, side : LabelSide) -> Switch {
  self.label_side = side
  self
}

///|
pub fn Switch::checked(self : Switch, checked : Bool) -> Switch {
  self.checked = checked
  self
}

///|
pub fn Switch::disabled(self : Switch, disabled : Bool) -> Switch {
  self.disabled = disabled
  self
}

///|
pub fn Switch::with_size(self : Switch, size : Size) -> Switch {
  self.size = size
  self
}

///|
pub fn Switch::small(self : Switch) -> Switch {
  self.with_size(Small)
}

///|
pub fn Switch::large(self : Switch) -> Switch {
  self.with_size(Large)
}

///|
/// 打开时轨道的颜色，默认是主题的主色。
pub fn Switch::color(self : Switch, color : @scene.Rgba) -> Switch {
  self.color = Some(color)
  self
}

///|
pub fn Switch::focus_ring(self : Switch, enabled : Bool) -> Switch {
  self.focus_ring = enabled
  self
}

///|
pub fn Switch::tab_stop(self : Switch, tab_stop : Bool) -> Switch {
  self.tab_stop = tab_stop
  self
}

///|
/// 在 Tab 顺序里的位置：小的靠前，负数在 0 之前，相同的按绘制顺序，默认 0。
pub fn Switch::tab_index(self : Switch, tab_index : Int32) -> Switch {
  self.tab_index = tab_index
  self
}

///|
/// 提示文字，挂在轨道上（标签不触发）。
pub fn Switch::tooltip(self : Switch, tooltip : String) -> Switch {
  self.tooltip = Some(tooltip)
  self
}

///|
/// 鼠标停多久才显示提示，毫秒；默认用提示气泡的默认延迟。
pub fn Switch::tooltip_show_delay(self : Switch, delay : Double) -> Switch {
  self.tooltip_show_delay = Some(delay)
  self
}

///|
/// 点击或按回车、空格时调用，参数是下一个状态。
pub fn Switch::on_click(
  self : Switch,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Switch {
  self.on_click = Some(handler)
  self
}

///|
/// 同 `on_click`：值是受控的，调用方自己写下请求的值再重画；禁用时不调用。
/// 两个名字共用一个回调，后设的盖掉先设的。
pub fn Switch::on_change(
  self : Switch,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Switch {
  self.on_click = Some(handler)
  self
}

///|
/// 在整行（轨道加标签）自己的样式之后再追加样式。
pub fn Switch::refine(self : Switch, f : (@ui.Div) -> @ui.Div) -> Switch {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Switch with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Switch with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let checked = self.checked
  let on_color : @scene.Background = match self.color {
    Some(color) => Solid(color)
    None => theme.tokens.primary.background
  }
  let track_color = if checked {
    on_color
  } else {
    theme.tokens.switch.background
  }
  let track_color = if self.disabled {
    track_color.opacity(0.5)
  } else {
    track_color
  }
  let (width, height) : (Float, Float) = match self.size {
    XSmall | Small => (28.0, 16.0)
    Large => (44.0, 24.0)
    _ => (36.0, 20.0)
  }
  let thumb_size : Float = match self.size {
    XSmall | Small => 12.0
    Large => 20.0
    _ => 16.0
  }
  let inset : Float = 2.0
  let radius = if theme.radius >= 4.0 { height } else { theme.radius }
  let thumb_x = window.spring(
    if checked {
      width - thumb_size - inset * 2.0
    } else {
      0.0
    },
    theme.motion.spring_move,
    id=self.id + "#thumb",
  )
  // 滑块停在起点边，往终点边滑
  let track = h_flex()
    .flex_row_dir(app)
    .w(width)
    .h(height)
    .flex_none()
    .rounded(radius)
    .border(1.0)
    .border_color(@scene.transparent)
    .p(inset - 1.0)
    .bg(track_color)
    .child(
      @ui.div()
      .size(thumb_size)
      .flex_none()
      .rounded(radius)
      .bg(theme.tokens.switch_thumb)
      .inset_s(thumb_x, app),
    )
  let root = h_flex()
    .id(self.id)
    .gap(rem(0.5))
    .items_start()
    .text_color(if self.disabled { c.muted_foreground } else { c.foreground })
  let label = match self.label {
    Some(text) => {
      let size = match self.size {
        Px(_) => Size::Medium
        size => size
      }
      Some(
        @ui.div()
        .min_w(0.0)
        .text_size(size.input_text_size())
        .line_height(height)
        .child(text),
      )
    }
    None => None
  }
  // `label_side` 是逻辑上的：右边是开关之后，从右往左时那是开关的左边
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  root.child(track) |> ignore
  if label is Some(label) {
    // 标签的行高是轨道的高度：文字缩放后两者不一样高，矮的一方往下挪到第一行的中线
    let shift = text_line_shift(window, height)
    if shift > 0.0 {
      track.mt(shift) |> ignore
    } else if shift < 0.0 {
      label.mt(-shift) |> ignore
    }
    root.child(label) |> ignore
    if (self.label_side is Left) != rtl {
      root.flex_row_reverse() |> ignore
    }
  }
  if window.accessibility_recording() {
    root.a11y_role(Switch).a11y_toggled(if checked { True } else { False })
    |> ignore
    if self.disabled {
      root.a11y_disabled() |> ignore
    }
    if self.tooltip is Some(tip) {
      root.a11y_hint(tip) |> ignore
    }
  }
  if self.disabled {
    // 禁用的开关不显示手形光标，也挡住点击，不让它落到后面的元素上
    root.cursor(Arrow).on_click((_, window, _) => window.stop_propagation())
    |> ignore
  } else {
    let focus = window
      .use_focus_handle(self.id)
      .tab_stop(self.tab_stop)
      .tab_index(self.tab_index)
    keep_typing(root).track_focus(focus).key_context("KitToggle") |> ignore
    if self.on_click is Some(handler) {
      root
      .on_click((_, window, app) => handler(!checked, window, app))
      .on_action(toggle, (window, app) => handler(!checked, window, app))
      |> ignore
    }
    if self.focus_ring && focus.is_focus_visible(window) {
      focus_ring(track, radius~, border=1.0) |> ignore
    }
  }
  // 提示挂在轨道上
  match self.tooltip {
    Some(text) =>
      with_tooltip_content(
        track,
        self.id + "#track",
        Tooltip::new(text),
        window,
        show_delay?=self.tooltip_show_delay,
      )
      |> ignore
    None => ()
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root.into_any()
}
