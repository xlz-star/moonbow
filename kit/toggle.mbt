// 切换按钮和切换按钮组，移植自 gpui-kit 的 `button/toggle.rs`、`base/toggle.rs`
// （Apache-2.0）：一个按下去保持按下的按钮（粗体、斜体这类开关），按下时底色用
// `accent`。切换按钮组把几个排成一排，可以连成一条分段控件（`segmented`），可以只允许
// 选一个（`single`）。
//
// 选中状态由调用方保存：点击、回车或空格时调用 `on_click(下一个状态)`，组里调用
// `on_click(各项的状态)`。
//
// 和 gpui-kit 一样，放进组里的切换按钮自己的 `on_click` 会被组接管（组只记下点的是
// 哪一项，再由组上的 `on_click` 汇总）；回车、空格触发的“键盘点击”不会传到组上的
// `on_click`。读屏里每一项是带按下状态的按钮，语义点击走组的同一份汇总处理。

///|
/// 切换按钮的样式。
#derive(Eq, Debug)
pub(all) enum ToggleVariant {
  /// 没有边框和底色，只在悬停、按下时有底色（默认）
  Ghost
  /// 有边框和底色
  Outline
}

///|
priv enum ToggleChild {
  Label(String)
  Icon(@icons.IconName)
  Element(@ui.AnyElement)
}

///|
pub struct Toggle {
  priv id : String
  priv mut checked : Bool
  priv mut size : Size
  priv mut variant : ToggleVariant
  priv mut disabled : Bool
  priv mut shape : GroupShape
  /// 和带文字的切换按钮排成一组：只有图标时高度也跟着文字放大
  priv mut beside_text : Bool
  priv children : Array[ToggleChild]
  priv mut tooltip : String?
  priv mut tooltip_show_delay : Double?
  priv mut on_click : ((Bool, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  /// 读屏的点击在组里要走组的汇总处理（鼠标点击靠冒泡到组上，读屏的点击不冒泡）
  priv mut a11y_activate : ((@ui.Window, @ui.App) -> Unit)?
}

///|
/// 新建切换按钮。`id` 在同一个父元素下要唯一，焦点等状态按它跨帧保存。
pub fn Toggle::new(id : String) -> Toggle {
  {
    id,
    checked: false,
    size: Medium,
    variant: Ghost,
    disabled: false,
    shape: alone_shape,
    beside_text: false,
    children: [],
    tooltip: None,
    tooltip_show_delay: None,
    on_click: None,
    refine: None,
    a11y_activate: None,
  }
}

///|
/// 提示文字。
pub fn Toggle::tooltip(self : Toggle, tooltip : String) -> Toggle {
  self.tooltip = Some(tooltip)
  self
}

///|
/// 鼠标停多久才显示提示，毫秒；默认用提示气泡的默认延迟。
pub fn Toggle::tooltip_show_delay(self : Toggle, delay : Double) -> Toggle {
  self.tooltip_show_delay = Some(delay)
  self
}

///|
/// 加一段文字。
pub fn Toggle::label(self : Toggle, label : String) -> Toggle {
  self.children.push(Label(label))
  self
}

///|
/// 加一个图标，大小同文字。
pub fn Toggle::icon(self : Toggle, icon : @icons.IconName) -> Toggle {
  self.children.push(Icon(icon))
  self
}

///|
/// 加任意子元素。
pub fn[E : @ui.IntoElement] Toggle::child(self : Toggle, child : E) -> Toggle {
  self.children.push(Element(child.into_any()))
  self
}

///|
/// 按下（选中）与否，由调用方保存，默认没按下。
pub fn Toggle::checked(self : Toggle, checked : Bool) -> Toggle {
  self.checked = checked
  self
}

///|
/// 点击或按回车、空格时调用，参数是新的状态。禁用时不调用。
pub fn Toggle::on_click(
  self : Toggle,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Toggle {
  self.on_click = Some(handler)
  self
}

///|
pub fn Toggle::with_variant(self : Toggle, variant : ToggleVariant) -> Toggle {
  self.variant = variant
  self
}

///|
pub fn Toggle::ghost(self : Toggle) -> Toggle {
  self.with_variant(Ghost)
}

///|
pub fn Toggle::outline(self : Toggle) -> Toggle {
  self.with_variant(Outline)
}

///|
pub fn Toggle::disabled(self : Toggle, disabled : Bool) -> Toggle {
  self.disabled = disabled
  self
}

///|
pub fn Toggle::with_size(self : Toggle, size : Size) -> Toggle {
  self.size = size
  self
}

///|
pub fn Toggle::xsmall(self : Toggle) -> Toggle {
  self.with_size(XSmall)
}

///|
pub fn Toggle::small(self : Toggle) -> Toggle {
  self.with_size(Small)
}

///|
pub fn Toggle::large(self : Toggle) -> Toggle {
  self.with_size(Large)
}

///|
/// 在切换按钮自己的样式之后再追加样式，按下时也盖过按下的底色。
pub fn Toggle::refine(self : Toggle, f : (@ui.Div) -> @ui.Div) -> Toggle {
  self.refine = Some(f)
  self
}

///|
/// 不是只有图标。
fn Toggle::has_text(self : Toggle) -> Bool {
  self.children.any(child => !(child is Icon(_)))
}

///|
pub impl @ui.IntoElement for Toggle with fn into_any(self) {
  @ui.component(self)
}

///|
/// 各档尺寸的最小宽高、水平内边距和字号。
fn Toggle::metrics(size : Size) -> (Float, Float, Float) {
  match size {
    XSmall => (rem(1.25), rem(0.125), rem(0.75))
    Small => (rem(1.5), rem(0.25), rem(0.875))
    Large => (rem(2.25), rem(0.75), rem(1.0))
    _ => (rem(2.0), rem(0.5), rem(0.875))
  }
}

///|
pub impl @ui.RenderOnce for Toggle with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let checked = self.checked
  let disabled = self.disabled
  let (min_size, px, text_size) = Toggle::metrics(self.size)
  let shape = self.shape.logical(app)
  let radius = theme.radius
  let corners : @scene.Corners = {
    top_left: if shape.top_left {
      radius
    } else {
      0.0
    },
    top_right: if shape.top_right {
      radius
    } else {
      0.0
    },
    bottom_right: if shape.bottom_right {
      radius
    } else {
      0.0
    },
    bottom_left: if shape.bottom_left {
      radius
    } else {
      0.0
    },
  }
  let outline = self.variant is Outline
  let root = h_flex()
    .flex_row_dir(app)
    .id(self.id)
    .flex()
    .items_center()
    .justify_center()
    .min_w(min_size)
    .h(
      if self.beside_text || self.has_text() {
        fit_text_height(window, min_size, text_size * 1.25)
      } else {
        min_size
      },
    )
    .px(px)
    .text_size(text_size)
    .line_height(text_size * 1.25)
    .text_color(c.foreground)
    .corner_radii(corners)
  if outline {
    if shape.edge_left {
      root.border_l(1.0) |> ignore
    }
    if shape.edge_right {
      root.border_r(1.0) |> ignore
    }
    if shape.edge_top {
      root.border_t(1.0) |> ignore
    }
    if shape.edge_bottom {
      root.border_b(1.0) |> ignore
    }
    root.border_color(c.border).bg(theme.tokens.background) |> ignore
  }
  // 悬停样式无条件登记：选中的切换按钮被别处改成没选中时，不会留下过时的悬停色
  let hoverable = !disabled && !checked
  root.hover(style => {
    if hoverable {
      style.bg(theme.tokens.accent).text_color(c.accent_foreground)
    } else {
      style
    }
  })
  |> ignore
  if checked {
    root.bg(theme.tokens.accent).text_color(c.accent_foreground) |> ignore
  }
  for child in self.children {
    match child {
      Label(text) => root.child(text) |> ignore
      Icon(name) =>
        root.child(@icons.icon(name).size(text_size).decorative()) |> ignore
      Element(element) => root.child(element) |> ignore
    }
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if disabled {
    // 禁用的切换按钮挡住点击，不让它落到后面的元素上
    root.on_click((_, window, _) => window.stop_propagation()) |> ignore
  } else {
    let focus = window.use_focus_handle(self.id).tab_stop(true)
    keep_typing(root).track_focus(focus).key_context("KitToggle") |> ignore
    if self.on_click is Some(handler) {
      root
      .on_click((_, window, app) => handler(!checked, window, app))
      .on_action(toggle, (window, app) => handler(!checked, window, app))
      |> ignore
    }
    // 键盘焦点要自己看得出来：分段控件里被聚焦的那项和别的项没有别的区别
    if focus.is_focus_visible(window) {
      focus_ring(
        root,
        radius~,
        corners~,
        border=if outline { 1.0 } else { 0.0 },
        line=Edge,
      )
      |> ignore
    }
  }
  if window.accessibility_recording() {
    root.a11y_role(Button).a11y_toggled(if checked { True } else { False })
    |> ignore
    if disabled {
      root.a11y_disabled() |> ignore
    }
    // 只有图标的切换按钮用提示文字当名字，否则读屏只能念“按钮”
    if self.tooltip is Some(tip) {
      if self.children.iter().all(child => child is Icon(_)) {
        root.a11y_label(tip) |> ignore
      } else {
        root.a11y_hint(tip) |> ignore
      }
    }
    if !disabled && self.a11y_activate is Some(activate) {
      root.a11y_on_action(Click, (_, window, app) => activate(window, app))
      |> ignore
    }
  }
  match self.tooltip {
    Some(text) =>
      with_tooltip_content(
        root,
        self.id,
        Tooltip::new(text),
        window,
        show_delay?=self.tooltip_show_delay,
      ).into_any()
    None => root.into_any()
  }
}

///|
/// 切换按钮组：把几个切换按钮排成一排。
pub struct ToggleGroup {
  priv id : String
  priv mut size : Size
  priv mut variant : ToggleVariant
  priv mut disabled : Bool
  priv mut segmented : Bool
  priv mut single : Bool
  priv items : Array[Toggle]
  priv mut on_click : ((Array[Bool], @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn ToggleGroup::new(id : String) -> ToggleGroup {
  {
    id,
    size: Medium,
    variant: Ghost,
    disabled: false,
    segmented: false,
    single: false,
    items: [],
    on_click: None,
    refine: None,
  }
}

///|
/// 加一个切换按钮。
pub fn ToggleGroup::child(self : ToggleGroup, toggle : Toggle) -> ToggleGroup {
  self.items.push(toggle)
  self
}

///|
/// 加几个切换按钮。
pub fn ToggleGroup::children(
  self : ToggleGroup,
  toggles : Array[Toggle],
) -> ToggleGroup {
  self.items.append(toggles)
  self
}

///|
/// 组里的状态变了时调用，参数是点完之后每一项的状态；`single` 的组里最多一项为真。
/// 禁用时不调用。组会接管每个切换按钮自己的 `on_click`。
pub fn ToggleGroup::on_click(
  self : ToggleGroup,
  handler : (Array[Bool], @ui.Window, @ui.App) -> Unit,
) -> ToggleGroup {
  self.on_click = Some(handler)
  self
}

///|
/// 画成连在一起的分段控件：没有间隙，相邻的边框并成一条。只改外观，要单选再加
/// `single`。
pub fn ToggleGroup::segmented(self : ToggleGroup) -> ToggleGroup {
  self.segmented = true
  self
}

///|
/// 同一时间最多选中一项：点没选中的项选中它并清掉别的，点选中的项把它清掉（所以也可以
/// 一项都不选）。调用方自己保证最多一项是选中的，组不去整理有好几项选中的状态。
pub fn ToggleGroup::single(self : ToggleGroup) -> ToggleGroup {
  self.single = true
  self
}

///|
pub fn ToggleGroup::with_size(self : ToggleGroup, size : Size) -> ToggleGroup {
  self.size = size
  self
}

///|
pub fn ToggleGroup::xsmall(self : ToggleGroup) -> ToggleGroup {
  self.with_size(XSmall)
}

///|
pub fn ToggleGroup::small(self : ToggleGroup) -> ToggleGroup {
  self.with_size(Small)
}

///|
pub fn ToggleGroup::large(self : ToggleGroup) -> ToggleGroup {
  self.with_size(Large)
}

///|
pub fn ToggleGroup::with_variant(
  self : ToggleGroup,
  variant : ToggleVariant,
) -> ToggleGroup {
  self.variant = variant
  self
}

///|
pub fn ToggleGroup::ghost(self : ToggleGroup) -> ToggleGroup {
  self.with_variant(Ghost)
}

///|
pub fn ToggleGroup::outline(self : ToggleGroup) -> ToggleGroup {
  self.with_variant(Outline)
}

///|
pub fn ToggleGroup::disabled(
  self : ToggleGroup,
  disabled : Bool,
) -> ToggleGroup {
  self.disabled = disabled
  self
}

///|
/// 在切换按钮排成的那一行自己的样式之后再追加样式。
pub fn ToggleGroup::refine(
  self : ToggleGroup,
  f : (@ui.Div) -> @ui.Div,
) -> ToggleGroup {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for ToggleGroup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for ToggleGroup with fn render(self, window, app) {
  let disabled = self.disabled
  let single = self.single
  let count = self.items.length()
  let checks = self.items.map(item => item.checked)
  // 点的是哪一项：每一项的点击处理记下它，组上的点击处理（点击往外冒泡到那里）再取走
  let clicked : Ref[Int32?] = Ref(None)
  let row = h_flex().flex_row_dir(app)
  if !self.segmented {
    row.gap(rem(0.5)) |> ignore
  }
  if self.refine is Some(f) {
    f(row) |> ignore
  }
  // 有带文字的项时，只有图标的项和它们一样高
  let has_text = self.items.any(Toggle::has_text)
  for ix, item in self.items {
    // 分段控件：第一项只有左边的角圆，最后一项只有右边的，中间的都是方的；
    // 除第一项外都不画左边框，相邻的边框并成一条
    if self.segmented && count > 1 {
      item.shape = if ix == 0 {
        {
          top_left: true,
          top_right: false,
          bottom_right: false,
          bottom_left: true,
          edge_left: true,
          edge_top: true,
          edge_right: true,
          edge_bottom: true,
        }
      } else if ix == count - 1 {
        {
          top_left: false,
          top_right: true,
          bottom_right: true,
          bottom_left: false,
          edge_left: false,
          edge_top: true,
          edge_right: true,
          edge_bottom: true,
        }
      } else {
        {
          top_left: false,
          top_right: false,
          bottom_right: false,
          bottom_left: false,
          edge_left: false,
          edge_top: true,
          edge_right: true,
          edge_bottom: true,
        }
      }
    }
    item.disabled = disabled || item.disabled
    item.size = self.size
    item.variant = self.variant
    item.on_click = Some((_, _, _) => clicked.val = Some(ix))
    item.beside_text = has_text
    row.child(item) |> ignore
  }
  let outer = @ui.div().id(self.id).child(row)
  if window.accessibility_recording() {
    outer.a11y_role(Group) |> ignore
  }
  if !disabled && self.on_click is Some(handler) {
    let commit = (ix : Int32, window : @ui.Window, app : @ui.App) => {
      clicked.val = None
      // 单选的组清掉别的项；点选中的那项照样把它翻成没选中
      let next = if single {
        Array::make(checks.length(), false)
      } else {
        checks.copy()
      }
      next[ix] = !checks[ix]
      handler(next, window, app)
    }
    outer.on_click((_, window, app) => {
      guard clicked.val is Some(ix) else { return }
      commit(ix, window, app)
    })
    |> ignore
    if window.accessibility_recording() {
      // 读屏的点击只落在被点的那一项上，不会冒泡到组：直接走同一份汇总处理；组上的
      // 处理只收冒泡，读屏里组本身不可点
      outer.a11y_ignore_click() |> ignore
      for ix, item in self.items {
        item.a11y_activate = Some((window, app) => commit(ix, window, app))
      }
    }
  }
  outer.into_any()
}
