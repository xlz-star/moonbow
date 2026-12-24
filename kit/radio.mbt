// 单选框和单选组，移植自 gpui-kit 的 `radio.rs`、`base/radio.rs`、`base/radio_group.rs`
// （Apache-2.0）。单选组里只有一项参与 Tab 切换（选中的那项，没有选中的就是第一个没
// 禁用的），方向键在组内换选中项并跳过禁用项、到头绕回，焦点跟着走；已经选中的单选框
// 不再响应点击。

///|
pub struct Radio {
  priv id : String
  priv mut label : String?
  priv children : Array[@ui.AnyElement]
  priv mut checked : Bool
  priv mut disabled : Bool
  priv mut size : Size
  priv mut focus_ring : Bool
  priv mut tab_stop : Bool
  priv mut tab_index : Int32
  priv mut tooltip : String?
  priv mut tooltip_show_delay : Double?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv mut on_click : ((Bool, @ui.Window, @ui.App) -> Unit)?
  /// 在单选组里的位置（从 1 数起）和总数，由组填写，读屏报“第几项，共几项”
  priv mut position : (Int32, Int32)?
}

///|
/// 新建单选框。`id` 在同一个父元素下要唯一。
pub fn Radio::new(id : String) -> Radio {
  {
    id,
    label: None,
    children: [],
    checked: false,
    disabled: false,
    size: Medium,
    focus_ring: true,
    tab_stop: true,
    tab_index: 0,
    tooltip: None,
    tooltip_show_delay: None,
    refine: None,
    on_click: None,
    position: None,
  }
}

///|
pub fn Radio::label(self : Radio, label : String) -> Radio {
  self.label = Some(label)
  self
}

///|
pub fn[E : @ui.IntoElement] Radio::child(self : Radio, child : E) -> Radio {
  self.children.push(child.into_any())
  self
}

///|
pub fn Radio::checked(self : Radio, checked : Bool) -> Radio {
  self.checked = checked
  self
}

///|
pub fn Radio::disabled(self : Radio, disabled : Bool) -> Radio {
  self.disabled = disabled
  self
}

///|
pub fn Radio::with_size(self : Radio, size : Size) -> Radio {
  self.size = size
  self
}

///|
pub fn Radio::small(self : Radio) -> Radio {
  self.with_size(Small)
}

///|
pub fn Radio::large(self : Radio) -> Radio {
  self.with_size(Large)
}

///|
pub fn Radio::focus_ring(self : Radio, enabled : Bool) -> Radio {
  self.focus_ring = enabled
  self
}

///|
pub fn Radio::tab_stop(self : Radio, tab_stop : Bool) -> Radio {
  self.tab_stop = tab_stop
  self
}

///|
/// 在 Tab 顺序里的位置：小的靠前，负数在 0 之前，相同的按绘制顺序，默认 0。在
/// 单选组里由组决定（整组只有一个停靠点），这个值不起作用。
pub fn Radio::tab_index(self : Radio, tab_index : Int32) -> Radio {
  self.tab_index = tab_index
  self
}

///|
/// 提示文字。
pub fn Radio::tooltip(self : Radio, tooltip : String) -> Radio {
  self.tooltip = Some(tooltip)
  self
}

///|
/// 鼠标停多久才显示提示，毫秒；默认用提示气泡的默认延迟。
pub fn Radio::tooltip_show_delay(self : Radio, delay : Double) -> Radio {
  self.tooltip_show_delay = Some(delay)
  self
}

///|
/// 点击或按回车、空格时调用，参数总是真（单选框只能选中，不能点掉）。已经选中的
/// 单选框、禁用的单选框不调用。
pub fn Radio::on_click(
  self : Radio,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Radio {
  self.on_click = Some(handler)
  self
}

///|
/// 同 `on_click`：值是受控的，调用方自己写下请求的值再重画。两个名字共用一个回调，
/// 后设的盖掉先设的。
pub fn Radio::on_change(
  self : Radio,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Radio {
  self.on_click = Some(handler)
  self
}

///|
/// 在整行（圆框加标签）自己的样式之后再追加样式。
pub fn Radio::refine(self : Radio, f : (@ui.Div) -> @ui.Div) -> Radio {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Radio with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Radio with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let checked = self.checked
  let disabled = self.disabled
  let has_content = self.label is Some(_) || !self.children.is_empty()
  let dot_size = indicator_size(self.size)
  let text_size = match self.size {
    Px(_) => Size::Medium.input_text_size()
    size => size.input_text_size()
  }
  let (border, bg) = if checked {
    (c.primary, c.primary)
  } else {
    (c.input, c.input.opacity(0.5))
  }
  let (border, bg) = if disabled {
    (border.opacity(0.5), bg.opacity(0.5))
  } else {
    (border, bg)
  }
  // 指示器在最前面，也就是起点边
  let root = h_flex()
    .flex_row_dir(app)
    .id(self.id)
    .gap_x(rem(0.5))
    .items_start()
    .text_size(text_size)
    .line_height(text_size)
    .text_color(if disabled { c.muted_foreground } else { c.foreground })
    .rounded(theme.radius * 0.5)
  let indicator = @ui.div()
    .size(dot_size)
    .flex_none()
    .rounded(theme.radius_full())
    .border(1.0)
    .border_color(border)
    .bg(
      if !checked {
        @scene.Background::Solid(theme.input_background())
      } else if disabled {
        @scene.Background::Solid(bg)
      } else {
        theme.tokens.primary.background
      },
    )
    .child(
      check_mark(
        self.id,
        self.size,
        if checked {
          Some(Check)
        } else {
          None
        },
        disabled,
        window,
      ),
    )
  if has_content {
    // 和第一行文字对齐
    let shift = text_line_shift(window, text_size * 1.25)
    indicator.mt((dot_size * 0.125 + shift).max(0.0)) |> ignore
  }
  root.child(indicator) |> ignore
  if has_content {
    let column = v_flex().w_full().line_height(text_size * 1.25).gap(rem(0.25))
    if self.label is Some(label) {
      column.child(@ui.div().size_full().child(label)) |> ignore
    }
    root.child(column.children(self.children)) |> ignore
  }
  if !disabled {
    let focus = window
      .use_focus_handle(self.id)
      .tab_stop(self.tab_stop)
      .tab_index(self.tab_index)
    root.track_focus(focus).key_context("KitToggle") |> ignore
    // 选中了的单选框点不掉，也不再报告
    if !checked && self.on_click is Some(handler) {
      root
      .on_click((_, window, app) => {
        window.prevent_default()
        handler(true, window, app)
      })
      .on_action(toggle, (window, app) => {
        window.prevent_default()
        handler(true, window, app)
      })
      |> ignore
    }
    if self.focus_ring && focus.is_focus_visible(window) {
      focus_ring(root, radius=theme.radius * 0.5) |> ignore
    }
  }
  // 鼠标按下不移焦点（参考实现保持的旧行为），禁用时也一样：不让外层可聚焦元素抢走
  root.on_mouse_down(Left, (_, window, _) => window.prevent_default()) |> ignore
  if window.accessibility_recording() {
    root.a11y_role(RadioButton).a11y_toggled(if checked { True } else { False })
    |> ignore
    if disabled {
      root.a11y_disabled() |> ignore
    }
    if self.position is Some((index, count)) {
      root.a11y_position(index, count) |> ignore
    }
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  match self.tooltip {
    Some(text) =>
      with_tooltip_content(
        root,
        self.id,
        Tooltip::new(text),
        window,
        show_delay?=self.tooltip_show_delay,
      )
      |> ignore
    None => ()
  }
  root.into_any()
}

///|
/// 单选组：一组互斥的单选框，竖排（默认）或横排。选中项由调用方保存，
/// 点击某一项、或在组内按方向键时调用 `on_change(下标)`。
pub struct RadioGroup {
  priv id : String
  priv radios : Array[Radio]
  priv mut selected : Int32?
  priv mut layout : @ui.Axis
  priv mut disabled : Bool
  priv mut on_change : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 竖排、没有选中项的单选组。
pub fn RadioGroup::new(id : String) -> RadioGroup {
  {
    id,
    radios: [],
    selected: None,
    layout: Vertical,
    disabled: false,
    on_change: None,
    refine: None,
  }
}

///|
/// 竖排的单选组，同 `new`。
pub fn RadioGroup::vertical(id : String) -> RadioGroup {
  RadioGroup::new(id)
}

///|
/// 横排的单选组：第一项在起点边，放不下时换行。
pub fn RadioGroup::horizontal(id : String) -> RadioGroup {
  RadioGroup::new(id).layout(Horizontal)
}

///|
/// 排列方向，默认竖排。
pub fn RadioGroup::layout(self : RadioGroup, layout : @ui.Axis) -> RadioGroup {
  self.layout = layout
  self
}

///|
pub fn RadioGroup::child(self : RadioGroup, radio : Radio) -> RadioGroup {
  self.radios.push(radio)
  self
}

///|
pub fn RadioGroup::children(
  self : RadioGroup,
  radios : Array[Radio],
) -> RadioGroup {
  self.radios.append(radios)
  self
}

///|
pub fn RadioGroup::selected_index(
  self : RadioGroup,
  index : Int32?,
) -> RadioGroup {
  self.selected = index
  self
}

///|
pub fn RadioGroup::disabled(self : RadioGroup, disabled : Bool) -> RadioGroup {
  self.disabled = disabled
  self
}

///|
/// 在选中另一项时调用（点击、或在组内按方向键），参数是新选中项的下标；值是受控的，
/// 调用方自己写下再重画。禁用时不调用。
pub fn RadioGroup::on_change(
  self : RadioGroup,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> RadioGroup {
  self.on_change = Some(handler)
  self
}

///|
/// 同 `on_change`。两个名字共用一个回调，后设的盖掉先设的。
pub fn RadioGroup::on_click(
  self : RadioGroup,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> RadioGroup {
  self.on_change = Some(handler)
  self
}

///|
/// 在单选组自己的样式之后再追加样式。
pub fn RadioGroup::refine(
  self : RadioGroup,
  f : (@ui.Div) -> @ui.Div,
) -> RadioGroup {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for RadioGroup with fn into_any(self) {
  @ui.component(self)
}

///|
/// 从 `from` 起往 `step` 方向找下一个没禁用的项，绕回开头；都禁用时为 `None`。
fn RadioGroup::step(self : RadioGroup, from : Int32, step : Int32) -> Int32? {
  let n = self.radios.length()
  for k in 1..<=n {
    let i = ((from + step * k) % n + n) % n
    if !self.radios[i].disabled {
      return Some(i)
    }
  }
  None
}

///|
pub impl @ui.RenderOnce for RadioGroup with fn render(self, window, app) {
  let root = @ui.div()
    .id(self.id)
    .flex()
    .flex_1()
    .key_context("KitRadioGroup")
    .gap(rem(0.75))
  if window.accessibility_recording() {
    root
    .a11y_role(RadioGroup)
    .a11y_orientation(
      if self.layout is Horizontal {
        Horizontal
      } else {
        Vertical
      },
    )
    |> ignore
    if self.disabled {
      root.a11y_disabled() |> ignore
    }
  }
  if self.layout is Horizontal {
    // 横排时第一项在起点边，换行也从起点边开始
    root.flex_row_dir(app).w_full().flex_wrap() |> ignore
  } else {
    root.flex_col() |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  // 单选框的焦点句柄按“组 id / 单选框 id”保存：这里取到的和单选框渲染时
  // 取到的是同一个，方向键换选中项时可以把焦点移过去
  let handles = window.with_element_id(Some(self.id), () => {
    self.radios.map(radio => window.use_focus_handle(radio.id))
  })
  let tab_index = match self.selected {
    Some(i) => i
    None => self.step(-1, 1).unwrap_or(0)
  }
  for i, radio in self.radios {
    radio.checked = self.selected == Some(i)
    radio.tab_stop = i == tab_index
    // 整组只有一个停靠点，位置由组定
    radio.tab_index = 0
    radio.position = Some((i + 1, self.radios.length()))
    if self.disabled {
      radio.disabled = true
    }
    if self.on_change is Some(on_change) {
      radio.on_click = Some((_, window, app) => on_change(i, window, app))
    }
    root.child(radio) |> ignore
  }
  if !self.disabled && self.on_change is Some(on_change) {
    let go = (direction : Int32) => {
      (window : @ui.Window, app : @ui.App) => {
        // 选中的那项再按方向键（只剩它一项能选时）不算换项
        if self.step(self.selected.unwrap_or(-1), direction) is Some(next) {
          handles[next].focus(window)
          if self.selected != Some(next) {
            on_change(next, window, app)
          }
        }
      }
    }
    // 左右方向键按布局方向读：从右往左时，右边是上一项、左边是下一项。按下的那一刻
    // 才读方向，所以改了全局方向不用重画也生效
    let horizontal_step = (right : Bool, app : @ui.App) => {
      let rtl = @ui.LayoutDirection::global(app).is_rtl()
      if right != rtl {
        1
      } else {
        -1
      }
    }
    root
    .on_action(select_down, go(1))
    .on_action(select_up, go(-1))
    .on_action(select_right, (window, app) => {
      go(horizontal_step(true, app))(window, app)
    })
    .on_action(select_left, (window, app) => {
      go(horizontal_step(false, app))(window, app)
    })
    |> ignore
  }
  root.into_any()
}

///|
/// 单选组的按键：上、下方向键换到上一项、下一项，左、右方向键按布局方向换（从右往左时
/// 右边是上一项）。绑定带 `KitRadioGroup` 上下文，由 `setup` 登记。
fn radio_group_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("down", select_down, context="KitRadioGroup"),
    @ui.KeyBinding::new("up", select_up, context="KitRadioGroup"),
    @ui.KeyBinding::new("right", select_right, context="KitRadioGroup"),
    @ui.KeyBinding::new("left", select_left, context="KitRadioGroup"),
  ]
}
