// 标签栏，移植自 gpui-kit 的 `tabs.rs`、`tab/tab.rs`、`tab/tab_bar.rs`
// （Apache-2.0）：六种样式（见 `TabVariant`），分段、胶囊、下划线样式里选中
// 的标记会用弹簧滑到新标签，折叠夹样式的选中标签用路径画出向两侧弯出的底。
// 选中项由调用方保存，点击标签、或者用方向键移到标签上按回车/空格时调用
// `on_click(下标)`。标签放不下时标签条可以横向滚动（滚轮，或者点到被裁掉的
// 标签），见 `TabScroll`。
//
// 键盘：整个标签栏是一个 Tab 停靠点，进入时落在选中的标签上（没有选中就是第一个
// 没禁用的）；左右方向键（右到左的布局里相反）移到前一个、后一个没禁用的标签，
// 到头绕回，Home、End 到第一个、最后一个；回车、空格相当于点击。移动焦点不会选中
// 标签，选中跟着点击走；焦点移到被裁掉的标签上会把它滚进可见区域。
//
// 布局方向取自应用的全局设置（`@ui.LayoutDirection::global`）：从右往左时标签从右边
// 排起，标签条前面的前缀、后面的菜单按钮和后缀左右互换，标签里的前缀、后缀也
// 左右互换，左右方向键的含义相反，折叠夹的分隔线在标签左边。
//
// 菜单：`TabBar::menu(true)` 在标签条后面放一个带下拉箭头的按钮，点开列出所有
// 标签（完整的文字，选中的打勾，禁用的灰掉），选一项和点击标签一样；
// `TabBar::context_menu` 给每个标签加右键菜单，由调用方按标签的下标构造。

///|
/// 一个标签：文字，可带图标、前缀、后缀和任意子元素，可禁用。
pub struct Tab {
  priv label : String?
  priv mut icon : @icons.IconName?
  priv mut prefix : @ui.AnyElement?
  priv mut suffix : @ui.AnyElement?
  priv children : Array[@ui.AnyElement]
  priv mut disabled : Bool
  priv mut width : Float?
  priv mut grow : Bool
  priv mut on_click : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  /// 读屏读出的名字：只有图标的标签没有文字，靠它报名字
  priv mut a11y_label : String?
}

///|
/// 新建带文字的标签。
pub fn Tab::new(label : String) -> Tab {
  {
    label: Some(label),
    icon: None,
    prefix: None,
    suffix: None,
    children: [],
    disabled: false,
    width: None,
    grow: false,
    on_click: None,
    a11y_label: None,
  }
}

///|
/// 新建没有文字的标签，用 `icon`、`child` 等放内容。
pub fn Tab::empty() -> Tab {
  { ..Tab::new(""), label: None, }
}

///|
/// 图标：没有文字时是只有图标的标签（固定大小，不受 `max_width` 限制）；有文字时
/// 画在文字前面，和文字同在内层里，间距 6 像素。要把元素放在标签的边缘（内层
/// 的外面），用 `prefix`。
pub fn Tab::icon(self : Tab, icon : @icons.IconName) -> Tab {
  self.icon = Some(icon)
  self
}

///|
pub fn Tab::label(self : Tab, label : String) -> Tab {
  { ..self, label: Some(label), }
}

///|
/// 标签左边（起始侧）的元素，在文字外面，和文字隔 4 像素。
pub fn[E : @ui.IntoElement] Tab::prefix(self : Tab, prefix : E) -> Tab {
  self.prefix = Some(prefix.into_any())
  self
}

///|
/// 标签右边（结束侧）的元素，例如关闭按钮。
pub fn[E : @ui.IntoElement] Tab::suffix(self : Tab, suffix : E) -> Tab {
  self.suffix = Some(suffix.into_any())
  self
}

///|
/// 文字后面的任意子元素。
pub fn[E : @ui.IntoElement] Tab::child(self : Tab, child : E) -> Tab {
  self.children.push(child.into_any())
  self
}

///|
pub fn Tab::disabled(self : Tab, disabled : Bool) -> Tab {
  self.disabled = disabled
  self
}

///|
/// 固定宽度。
pub fn Tab::w(self : Tab, width : Float) -> Tab {
  self.width = Some(width)
  self
}

///|
/// 占满标签条的剩余空间，几个这样的标签平分宽度。
pub fn Tab::flex_1(self : Tab) -> Tab {
  self.grow = true
  self
}

///|
/// 这个标签自己的点击处理。标签栏设了 `TabBar::on_click` 时被它取代。禁用的
/// 标签不会调用。
pub fn Tab::on_click(
  self : Tab,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> Tab {
  self.on_click = Some(handler)
  self
}

///|
/// 读屏读出的名字。有文字的标签不用设；只有图标的标签没有文字，要用它给名字。
pub fn Tab::a11y_label(self : Tab, label : String) -> Tab {
  self.a11y_label = Some(label)
  self
}

///|
/// 标签右键菜单的构造函数：参数是标签的下标，往收到的空菜单里加项再交回来。
pub type TabContextMenu = (Int32, PopupMenu, @ui.Window, @ui.Context[PopupMenu]) -> PopupMenu

///|
pub struct TabBar {
  priv id : String
  priv tabs : Array[Tab]
  priv mut variant : TabVariant
  priv mut size : Size
  priv mut selected : Int32
  priv mut width : BarWidth?
  priv mut max_width : Float?
  priv mut prefix : @ui.AnyElement?
  priv mut suffix : @ui.AnyElement?
  priv mut last_empty_space : @ui.AnyElement?
  priv mut scroll : TabScroll?
  priv mut menu : Bool
  priv mut context_menu : TabContextMenu?
  priv mut on_click : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut a11y_label : String?
}

///|
/// 标签栏的宽度。
priv enum BarWidth {
  Fixed(Float)
  Full
}

///|
/// 新建标签栏，默认是 Tab 样式、选中第 0 个。`id` 在同一个父元素下要唯一。
pub fn TabBar::new(id : String) -> TabBar {
  {
    id,
    tabs: [],
    variant: Tab,
    size: Medium,
    selected: 0,
    width: None,
    max_width: None,
    prefix: None,
    suffix: None,
    last_empty_space: None,
    scroll: None,
    menu: false,
    context_menu: None,
    on_click: None,
    a11y_label: None,
  }
}

///|
pub fn TabBar::child(self : TabBar, tab : Tab) -> TabBar {
  self.tabs.push(tab)
  self
}

///|
pub fn TabBar::children(self : TabBar, tabs : Array[Tab]) -> TabBar {
  self.tabs.append(tabs)
  self
}

///|
/// 样式，所有标签都按它画。
pub fn TabBar::with_variant(self : TabBar, variant : TabVariant) -> TabBar {
  self.variant = variant
  self
}

///|
pub fn TabBar::outline(self : TabBar) -> TabBar {
  self.with_variant(Outline)
}

///|
pub fn TabBar::pill(self : TabBar) -> TabBar {
  self.with_variant(Pill)
}

///|
pub fn TabBar::segmented(self : TabBar) -> TabBar {
  self.with_variant(Segmented)
}

///|
pub fn TabBar::underline(self : TabBar) -> TabBar {
  self.with_variant(Underline)
}

///|
pub fn TabBar::folder(self : TabBar) -> TabBar {
  self.with_variant(Folder)
}

///|
pub fn TabBar::with_size(self : TabBar, size : Size) -> TabBar {
  self.size = size
  self
}

///|
pub fn TabBar::xsmall(self : TabBar) -> TabBar {
  self.with_size(XSmall)
}

///|
pub fn TabBar::small(self : TabBar) -> TabBar {
  self.with_size(Small)
}

///|
pub fn TabBar::large(self : TabBar) -> TabBar {
  self.with_size(Large)
}

///|
/// 选中的标签，下标超出范围（比如 -1）就是都不选中。
pub fn TabBar::selected_index(self : TabBar, index : Int32) -> TabBar {
  self.selected = index
  self
}

///|
/// 点击标签（或者在标签上按回车、空格）时调用，参数是标签的下标。设了它，
/// 各个标签自己的 `on_click` 就不再调用。
pub fn TabBar::on_click(
  self : TabBar,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> TabBar {
  self.on_click = Some(handler)
  self
}

///|
/// 读屏读出的标签栏名字（“文档标签页”）。
pub fn TabBar::a11y_label(self : TabBar, label : String) -> TabBar {
  self.a11y_label = Some(label)
  self
}

///|
/// 每个标签的最大宽度：更长的文字用省略号截短。只有图标的标签不受限制。溢出
/// 菜单里仍然是完整的文字。
pub fn TabBar::max_width(self : TabBar, width : Float) -> TabBar {
  self.max_width = Some(width)
  self
}

///|
/// 固定宽度。标签放不下时标签条在这个宽度里滚动。
pub fn TabBar::w(self : TabBar, width : Float) -> TabBar {
  self.width = Some(Fixed(width))
  self
}

///|
/// 宽度占满父元素。
pub fn TabBar::w_full(self : TabBar) -> TabBar {
  self.width = Some(Full)
  self
}

///|
/// 跟踪标签条的滚动。点击标签会把它连同旁边一点滚进可见区域；改选中项、标签
/// 或布局不会动滚动位置，需要时用 `TabScroll::scroll_to_item` 之类显式滚。
pub fn TabBar::track_scroll(self : TabBar, scroll : TabScroll) -> TabBar {
  self.scroll = Some(scroll)
  self
}

///|
/// 标签条前面的元素。
pub fn[E : @ui.IntoElement] TabBar::prefix(self : TabBar, prefix : E) -> TabBar {
  self.prefix = Some(prefix.into_any())
  self
}

///|
/// 标签条后面的元素。
pub fn[E : @ui.IntoElement] TabBar::suffix(self : TabBar, suffix : E) -> TabBar {
  self.suffix = Some(suffix.into_any())
  self
}

///|
/// 最后一个标签后面的空白，默认 12 像素宽。有后缀或溢出菜单时才会放。
pub fn[E : @ui.IntoElement] TabBar::last_empty_space(
  self : TabBar,
  space : E,
) -> TabBar {
  self.last_empty_space = Some(space.into_any())
  self
}

///|
/// 在标签条后面显示菜单按钮（默认不显示）：点开列出所有标签，文字是完整的，
/// 选中的标签打勾，禁用的灰掉；选一项和点击那个标签一样（先把标签滚进可见
/// 范围，再调用标签栏的点击处理，没有就调用标签自己的）。没有文字的标签用
/// 图标，两样都没有的显示“未命名”。
pub fn TabBar::menu(self : TabBar, menu : Bool) -> TabBar {
  self.menu = menu
  self
}

///|
/// 给每个标签加右键菜单（也可以用 Shift+F10 打开）：`build` 拿到被点的标签
/// 的下标，往空菜单里加项（关闭、关闭其它、关闭右侧……），项里的处理就能只
/// 对这个标签起作用。
pub fn TabBar::context_menu(self : TabBar, build : TabContextMenu) -> TabBar {
  self.context_menu = Some(build)
  self
}

///|
pub impl @ui.IntoElement for TabBar with fn into_any(self) {
  @ui.component(self)
}

///|
/// 键盘在标签间移动的一步。
priv enum TabStep {
  Next
  Previous
  First
  Last
}

///|
/// 一次按键对应的移动：横排用左右方向键（右到左的布局里互换），竖排用上下方向键，
/// Home、End 跳到两头。带修饰键、别的按键都不算。
fn tab_step(axis : @ui.Axis, rtl : Bool, keystroke : @ui.Keystroke) -> TabStep? {
  let m = keystroke.modifiers
  if m.control || m.alt || m.shift || m.platform {
    return None
  }
  match (axis, keystroke.key) {
    (Horizontal, "left") => Some(if rtl { Next } else { Previous })
    (Horizontal, "right") => Some(if rtl { Previous } else { Next })
    (Vertical, "up") => Some(Previous)
    (Vertical, "down") => Some(Next)
    (_, "home") => Some(First)
    (_, "end") => Some(Last)
    _ => None
  }
}

///|
/// 从 `current` 起按 `step` 找要移到的标签：只在没禁用的标签间走，到头绕回。
fn tab_target(
  disabled : Array[Bool],
  current : Int32,
  step : TabStep,
) -> Int32? {
  let enabled : Array[Int32] = []
  for i, off in disabled {
    if !off {
      enabled.push(i)
    }
  }
  guard !enabled.is_empty() else { return None }
  let first = enabled[0]
  let last = enabled[enabled.length() - 1]
  Some(
    match step {
      First => first
      Last => last
      Next =>
        enabled
        .search_by(i => i > current)
        .map(k => enabled[k])
        .unwrap_or(first)
      Previous => {
        let mut found = last
        for i in enabled {
          if i < current {
            found = i
          }
        }
        found
      }
    },
  )
}

///|
/// 整个标签栏里决定哪个标签是 Tab 停靠点：有焦点的标签，没有就是选中的，再没有
/// 就是第一个没禁用的。
fn tab_stop_index(
  disabled : Array[Bool],
  focused : Int32?,
  selected : Int32,
) -> Int32? {
  if focused is Some(i) && i >= 0 && i < disabled.length() && !disabled[i] {
    return Some(i)
  }
  if selected >= 0 && selected < disabled.length() && !disabled[selected] {
    return Some(selected)
  }
  for i, off in disabled {
    if !off {
      return Some(i)
    }
  }
  None
}

///|
/// 渲染一个标签用到的、来自标签栏的信息。
priv struct TabContext {
  variant : TabVariant
  size : Size
  /// 标签栏随文字放大长高多少，见 `TabBar::text_growth`
  growth : Float
  selected : Bool
  /// 标签栏用滑动指示器表示选中
  indicator_active : Bool
  /// 指示器已经画出来了（它一个标志着选中，标签自己就不画选中的底色了）
  indicator_ready : Bool
  indicator_epoch : Int32
  /// 折叠夹样式：这个标签后面要不要画分隔线
  separator : Bool
  /// 折叠夹样式：鼠标是不是在这个标签上
  hovered : Bool
  max_width : Float?
  focus : @ui.FocusHandle?
  activate : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  /// 这个标签最后一次画出来的位置，键盘激活时给点击事件当位置
  center : @ui.Point
  /// 标签栏一共有几个标签
  count : Int32
}

///|
fn tab_text_size(size : Size) -> Float {
  match size {
    XSmall => rem(0.75)
    Large => rem(1.0)
    _ => rem(0.875)
  }
}

///|
fn tab_icon_size(size : Size) -> Float {
  match size {
    XSmall => rem(0.625)
    Small => rem(0.875)
    _ => rem(1.0)
  }
}

///|
/// 一个充满父元素的、画完只量位置的透明层，`paint` 拿到的是父元素的位置。
fn fill_probe(paint : (@scene.Bounds, @ui.Window) -> Unit) -> @ui.Div {
  @ui.div()
  .absolute()
  .top(0.0)
  .left(0.0)
  .right(0.0)
  .bottom(0.0)
  .flex()
  .child(@ui.canvas(paint).flex_1())
}

///|
/// 把标签画成元素。
fn Tab::build(
  self : Tab,
  ix : Int32,
  ctx : TabContext,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.Div {
  let theme = Theme::global()
  let t = theme.tokens
  let c = theme.colors
  let clear = @scene.transparent
  let clear_bg : @scene.Background = Solid(clear)
  let variant = ctx.variant
  let size = ctx.size
  let selected = ctx.selected
  let disabled = self.disabled
  let normal = variant.normal()
  let selected_style = variant.selected_style()
  let disabled_style = variant.disabled_style(selected)
  let hover_style = if disabled {
    disabled_style
  } else {
    variant.hovered(selected)
  }
  let tab_style = if disabled {
    disabled_style
  } else if selected {
    selected_style
  } else {
    normal
  }
  let radius = variant.radius(size)
  let inner_radius = variant.inner_radius(size)
  let icon_width = variant.inner_height(size) * 1.25
  let inner_height = variant.inner_height(size) + ctx.growth
  let height = variant.height(size) + ctx.growth
  let folder = variant is Folder
  let metrics = FolderTabMetrics::new(size)
  let text_size = tab_text_size(size)
  let icon_only = self.label is None &&
    self.children.is_empty() &&
    self.icon is Some(_)
  let prefix = self.prefix
  let has_prefix = prefix is Some(_)
  let segmented_indicator_active = variant is Segmented && ctx.indicator_active
  let has_inline_inner_bg = selected &&
    segmented_indicator_active &&
    !ctx.indicator_ready
  let inline_inner_bg = tab_style.inner_bg
  let (inner_bg, hover_inner_bg) = if segmented_indicator_active &&
    ctx.indicator_ready {
    (clear_bg, clear_bg)
  } else if has_inline_inner_bg {
    (inline_inner_bg, inline_inner_bg)
  } else {
    (tab_style.inner_bg, hover_style.inner_bg)
  }
  let inner_shadow = tab_style.shadow && !segmented_indicator_active
  // 滑动指示器画好之后，它独自表示选中：选中标签自己的底色、边框要藏起来，
  // 不然切换动画里两层会叠在一起。禁用的选中标签仍然画自己淡一点的样子
  let suppress_active_visual = selected &&
    !disabled &&
    ctx.indicator_active &&
    ctx.indicator_ready
  let selected_outer_bg : @scene.Background = if suppress_active_visual &&
    variant is Pill {
    clear_bg
  } else {
    selected_style.bg
  }
  let selected_outer_border_color = if suppress_active_visual &&
    variant is Underline {
    clear
  } else {
    selected_style.border_color
  }
  let (fg, outer_bg, border_color, borders) = if disabled {
    (
      disabled_style.fg,
      disabled_style.bg,
      disabled_style.border_color,
      disabled_style.borders,
    )
  } else if selected {
    (
      selected_style.fg,
      selected_outer_bg,
      selected_outer_border_color,
      selected_style.borders,
    )
  } else {
    (normal.fg, normal.bg, normal.border_color, normal.borders)
  }
  // 胶囊样式新选中的标签，文字颜色若直接变成 `primary_foreground`，会在指示器
  // 还在滑的时候就先变白；让它和指示器同步从常态颜色渐变过去。第一次排版
  // （`epoch` 为 0）没有滑动，不用渐变
  let animate_fg = selected &&
    !disabled &&
    variant is Pill &&
    ctx.indicator_active &&
    ctx.indicator_ready &&
    ctx.indicator_epoch > 0
  let max_width : Float? = if icon_only { None } else { ctx.max_width }
  let inner = @ui.div()
    .flex()
    .flex_row_dir(app)
    .items_center()
    .justify_center()
    .h(inner_height)
    .line_height(text_size * 1.25)
    .overflow_hidden()
    .mt(variant.inner_margins(size).0)
    .mb(variant.inner_margins(size).1)
    .bg(inner_bg)
    .rounded(inner_radius)
    .hover(s => s.bg(hover_inner_bg))
  if max_width is Some(_) {
    // 有最大宽度时，文字是唯一让步的部分
    inner.style().flex_grow = 1.0
  } else {
    inner.flex_1().style().flex_shrink = 0.0
  }
  if icon_only {
    // `flex_1` 把基准宽度清零，光有 `w` 会缩成图标那么宽；`min_w` 守住要的宽度
    inner
    .w(icon_width)
    .min_w(icon_width)
    .child(
      @icons.icon(self.icon.unwrap()).size(tab_icon_size(size)).decorative(),
    )
    |> ignore
  } else {
    inner.px(variant.padding_x(size)) |> ignore
    if folder && has_prefix {
      // 配上前缀的间距，图标和标题之间是 8 像素，和按钮一样
      inner.ps(4.0, app) |> ignore
    }
    // 有文字时，图标画在文字前面、和文字在同一个内层里，跟着内边距走
    if self.icon is Some(icon) {
      inner
      .gap(rem(0.375))
      .child(@icons.icon(icon).size(tab_icon_size(size)).decorative())
      |> ignore
    }
    match (self.label, max_width) {
      // 文字总是取自己的宽度，所以要放在可以收缩的盒子里才能截出省略号
      (Some(label), Some(_)) =>
        inner.child(@ui.div().min_w(0.0).truncate().child(label)) |> ignore
      (Some(label), None) => inner.child(label) |> ignore
      (None, _) => ()
    }
    for child in self.children {
      inner.child(child) |> ignore
    }
  }
  if inner_shadow {
    shadow_xs(inner) |> ignore
  }
  let inner_element : @ui.AnyElement = if animate_fg {
    let from = normal.fg
    let to = tab_style.fg
    @ui.with_animation(
      inner,
      @ui.Animation::new(200.0).with_easing(@ui.ease_in_out_cubic),
      (el, delta) => el.text_color(@ui.interpolate(from, to, delta)),
      id="tab-fg-\{ctx.indicator_epoch}",
    )
  } else {
    inner.into_any()
  }
  let outer = @ui.div()
    .id("tab-\{ix}")
    .flex()
    .flex_row_dir(app)
    .items_center()
    .justify_center()
    .gap(4.0)
    .flex_none()
    .h(height)
    .text_size(text_size)
    .line_height(text_size)
    .text_color(fg)
    .bg(outer_bg)
    .border_color(border_color)
    .border_l(borders.left)
    .border_r(borders.right)
    .border_t(borders.top)
    .border_b(borders.bottom)
    .rounded(radius)
  if window.accessibility_recording() {
    outer
    .a11y_role(@ui.Role::Tab)
    .a11y_selected(selected)
    .a11y_position(ix + 1, ctx.count)
    |> ignore
    if self.a11y_label is Some(label) {
      outer.a11y_label(label) |> ignore
    }
    if disabled {
      outer.a11y_disabled() |> ignore
    }
  }
  if self.width is Some(width) {
    outer.w(width) |> ignore
  }
  if max_width is Some(max) {
    outer.max_w(max) |> ignore
  }
  if folder {
    // 折叠夹的曲线伸到标签外面，不能裁
    outer.px(metrics.padding_x).pb(metrics.top_padding) |> ignore
  } else {
    outer.overflow_hidden() |> ignore
  }
  if !selected && !disabled {
    outer.hover(s => {
      s
      .text_color(hover_style.fg)
      .bg(hover_style.bg)
      .border_color(hover_style.border_color)
    })
    |> ignore
  }
  // 折叠夹：选中的标签是一整块路径画的底；悬停的标签有一层缩进的圆角底色；
  // 两个标签之间画分隔线（选中、悬停的标签旁边不画）
  if folder && selected {
    let curve = metrics.radius
    outer.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .bottom(0.0)
      .left(-curve)
      .right(-curve)
      .flex()
      .child(
        @ui.canvas((bounds, window) => {
          folder_tab_shape(window, bounds, metrics, t.tab_active.background)
        }).flex_1(),
      ),
    )
    |> ignore
  }
  if folder && ctx.hovered && !selected && !disabled {
    outer.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(metrics.top_padding)
      .rounded(metrics.radius)
      .bg(t.secondary),
    )
    |> ignore
  }
  if folder && ctx.separator {
    // 在标签后面的空隙里（结束侧），落在整数像素上，和内容齐平
    outer.child(
      @ui.div()
      .absolute()
      .inset_e(-(folder_tab_gap / 2.0), app)
      .top((height - metrics.top_padding - metrics.separator_height) / 2.0)
      .w(1.0)
      .h(metrics.separator_height)
      .bg(c.border),
    )
    |> ignore
  }
  if has_inline_inner_bg {
    // 指示器还没画出来的第一帧，选中的一格先自己画个底
    let pill = @ui.div()
      .w_full()
      .h(inner_height)
      .bg(inline_inner_bg)
      .rounded(inner_radius)
    if tab_style.shadow {
      raised_shadow(pill) |> ignore
    }
    outer.child(
      @ui.div()
      .absolute()
      .left(0.0)
      .right(0.0)
      .top(0.0)
      .bottom(0.0)
      .flex()
      .items_center()
      .child(pill),
    )
    |> ignore
  }
  // 有最大宽度时让文字缩，前缀和后缀（比如关闭按钮）保持原大小
  let slot = (element : @ui.AnyElement) => {
    let slot = @ui.div().child(element)
    if max_width is Some(_) {
      slot.flex_none() |> ignore
    }
    slot
  }
  // 前缀、文字、后缀从起始侧排起：外层是 `flex_row_dir`，右到左时前缀在右
  let before = match prefix {
    Some(prefix) => Some(slot(prefix))
    None => None
  }
  let after = match self.suffix {
    Some(suffix) => Some(slot(suffix))
    None => None
  }
  if before is Some(before) {
    outer.child(before) |> ignore
  }
  outer.child(inner_element) |> ignore
  if after is Some(after) {
    outer.child(after) |> ignore
  }
  if !disabled {
    if ctx.focus is Some(focus) {
      keep_typing(outer).track_focus(focus) |> ignore
      if focus.is_focus_visible(window) {
        // 焦点环画在标签里面：画在外面会被标签条裁掉，标签条里换焦点时标签
        // 的位置也不会变
        outer.child(
          @ui.div()
          .absolute()
          .top(0.0)
          .left(0.0)
          .right(0.0)
          .bottom(0.0)
          .border(2.0)
          .border_color(c.ring)
          .corner_radii(@scene.Corners::all(radius)),
        )
        |> ignore
      }
    }
    if ctx.activate is Some(activate) {
      outer.on_click(activate) |> ignore
      let center = ctx.center
      outer.on_key_down((event, window, app) => {
        let m = event.keystroke.modifiers
        let key = event.keystroke.key
        if (key == "enter" || key == "space") &&
          !(m.control || m.alt || m.shift || m.platform) {
          if !event.is_held {
            activate({ position: center, modifiers: m, }, window, app)
          }
          window.stop_propagation()
        }
      })
      |> ignore
    }
  }
  outer
}

///|
/// 菜单里每个标签的信息：文字、图标、是否禁用，和点这个标签时调用的处理。
type TabMenuMeta = (
  String?,
  @icons.IconName?,
  Bool,
  ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?,
)

///|
/// 标签菜单的构造函数：每个标签一项，文字是完整的（没有文字的标签用图标，两样都
/// 没有的显示“未命名”，文字取自 `KitStrings`），选中的标签打勾，禁用的灰掉，选中
/// 调用标签的处理；项多了可以滚动。`names` 是各标签的读屏名字（见
/// `Tab::a11y_label`），只有图标的项读屏按它念。
fn tab_menu_builder(
  metas : Array[TabMenuMeta],
  selected : Int32,
  names~ : Array[String?] = [],
) -> MenuBuilder {
  (menu, window, _) => {
    menu.scrollable(true) |> ignore
    for ix, meta in metas {
      let (label, icon, disabled, handler) = meta
      let base = match (label, icon) {
        (Some(label), _) => PopupMenuItem::new(label)
        (None, Some(icon)) => {
          let name = names.get(ix).bind(name => name)
          PopupMenuItem::element((_, _) => {
            let mark = @icons.icon(icon).size(rem(1.0))
            match name {
              Some(name) => mark.alt(name)
              None => mark
            }
          })
        }
        (None, None) => PopupMenuItem::new(KitStrings::of(window).untitled)
      }
      let item = base.checked(selected == ix).disabled(disabled)
      if handler is Some(handler) {
        item.on_click(handler) |> ignore
      }
      menu.item(item) |> ignore
    }
    menu
  }
}

///|
/// 标签条后面的菜单按钮：小号、没有底色、带下拉箭头，菜单在按钮下方右对齐。
fn tab_menu_button(
  metas : Array[TabMenuMeta],
  selected : Int32,
  names : Array[String?],
  window : @ui.Window,
) -> @ui.AnyElement {
  let button = Button::new("more").xsmall().ghost().dropdown_caret(true)
  if window.accessibility_recording() {
    button.a11y_label(KitStrings::of(window).more_tabs) |> ignore
  }
  let dropdown = button.dropdown_menu_with_anchor(
    TopRight,
    tab_menu_builder(metas, selected, names~),
  )
  @ui.IntoElement::into_any(dropdown)
}

///|
pub impl @ui.RenderOnce for TabBar with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let variant = self.variant
  let size = self.size
  let n = self.tabs.length()
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let selected = self.selected
  let has_indicator = variant is (Segmented | Pill | Underline)
  let has_suffix_or_menu = self.suffix is Some(_) || self.menu
  let default_gap : Float = match size {
    XSmall | Small => 8.0
    Large => 16.0
    _ => 12.0
  }
  let (bar_bg, padding_x, gap) : (@scene.Background, Float, Float) = match
    variant {
    Tab => (theme.tokens.tab_bar.background, 0.0, 0.0)
    Outline => (Solid(@scene.transparent), 0.0, default_gap)
    Pill => (Solid(@scene.transparent), 0.0, 4.0)
    Segmented => {
      let padding : Float = match size {
        XSmall => 2.0
        Small => 3.0
        _ => 4.0
      }
      (theme.tokens.tab_bar_segmented.background, padding, 2.0)
    }
    Underline => {
      let gap : Float = match size {
        XSmall => 10.0
        Small => 12.0
        Large => 20.0
        _ => 16.0
      }
      (Solid(@scene.transparent), 0.0, gap)
    }
    Folder => (theme.tokens.tab_bar.background, 0.0, folder_tab_gap)
  }
  let overhang = variant.overhang(size)
  // 放在标签条里面而不是标签栏上，这样标签栏的前缀、后缀和标签的内容一样，
  // 在整个高度里居中
  let tabs_top_padding = match variant {
    Folder => FolderTabMetrics::new(size).top_padding
    _ => 0.0
  }
  let scroll = match self.scroll {
    Some(scroll) => scroll
    None =>
      window.use_keyed_state(tab_scrolls, "\{self.id}-scroll", () => {
        TabScroll::new()
      })
  }
  scroll.resize(n)
  let state = window.use_keyed_state(tab_bar_states, self.id, () => {
    TabBarState::new(selected)
  })
  state.advance_reveal(scroll, "\{self.id}-reveal", window)
  let peek = peek_for(size)
  // 滑动指示器
  // 选中的标签禁用时不画指示器：它自己画淡一点的样子，下面不能再垫一层
  // 不透明的指示器（gpui-kit 这时仍然画指示器，淡色的标签叠在上面，看起来和
  // 没禁用一样）
  let indicator = if has_indicator &&
    n > 0 &&
    selected >= 0 &&
    selected < n &&
    !self.tabs[selected].disabled {
    self.indicator(state, scroll, window)
  } else {
    None
  }
  let indicator_epoch = match indicator {
    Some((_, epoch)) => epoch
    None => 0
  }
  let indicator_ready = indicator is Some(_)
  let indicator_element = match indicator {
    Some((element, _)) => Some(element)
    None => None
  }
  // 焦点：每个标签一个焦点句柄；整个标签栏只有一个 Tab 停靠点
  let handles = window.with_element_id(Some(self.id), () => {
    self.tabs.mapi((i, _) => window.use_focus_handle("tab-\{i}"))
  })
  let disabled_flags = self.tabs.map(tab => tab.disabled)
  let mut focused : Int32? = None
  for i, handle in handles {
    if focused is None && !disabled_flags[i] && handle.is_focused(window) {
      focused = Some(i)
    }
  }
  let stop = tab_stop_index(disabled_flags, focused, selected)
  let hovered_ix = if variant is Folder { state.hovered } else { -1 }
  let has_shape = (i : Int32) => i == selected || i == hovered_ix
  // 菜单里每个标签一项：文字、图标、是否禁用，和点这个标签时调用的处理
  let menu_metas : Array[TabMenuMeta] = []
  let menu_names : Array[String?] = []
  let strip_items : Array[@ui.AnyElement] = []
  let growth = self.text_growth(window)
  for ix, tab in self.tabs {
    let is_selected = ix == selected
    // 标签栏的点击处理取代标签自己的；点击先把标签滚进可见范围
    let handler : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)? = if tab.disabled {
      None
    } else {
      let base : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)? = match
        self.on_click {
        Some(bar_click) => Some((_, window, app) => bar_click(ix, window, app))
        None => tab.on_click
      }
      match base {
        Some(base) =>
          Some((event, window, app) => {
            let rtl = @ui.LayoutDirection::global(app).is_rtl()
            state.reveal_tab(scroll, ix, peek, rtl, window)
            base(event, window, app)
          })
        None => None
      }
    }
    // 菜单里的一项和可见的标签调用同一个处理
    menu_metas.push((tab.label, tab.icon, tab.disabled, handler))
    menu_names.push(tab.a11y_label)
    let last = scroll
      .item_bounds(ix)
      .unwrap_or(@scene.Bounds::new(0.0, 0.0, 0.0, 0.0))
    let ctx : TabContext = {
      variant,
      size,
      growth,
      selected: is_selected,
      indicator_active: has_indicator,
      indicator_ready,
      indicator_epoch,
      separator: variant is Folder &&
      ix + 1 < n &&
      !has_shape(ix) &&
      !has_shape(ix + 1),
      hovered: hovered_ix == ix,
      max_width: self.max_width,
      focus: if tab.disabled {
        None
      } else {
        Some(handles[ix].tab_stop(stop == Some(ix)))
      },
      activate: handler,
      center: { x: last.x + last.width / 2.0, y: last.y + last.height / 2.0, },
      count: n,
    }
    let tab_element = tab.build(ix, ctx, window, app)
    // 标签外面这一层才是标签条布局的元素，所以标签自己的伸缩要作用在它上面
    let wrapper = @ui.div().flex_none()
    if tab.grow {
      wrapper.style().flex_grow = 1.0
      wrapper.style().flex_basis = @ui.Length::Fraction(0.0)
    }
    // 右到左：最后一个标签排在最前，推到最右边。放不下时自动外边距收成 0，
    // 标签仍然从左端起滚动
    if rtl && !has_suffix_or_menu && ix + 1 == n {
      wrapper.ml_auto() |> ignore
    }
    if variant is Folder && !tab.disabled {
      wrapper.on_hover((hovered, window, _) => {
        let next = if hovered {
          ix
        } else if state.hovered == ix {
          -1
        } else {
          state.hovered
        }
        if next != state.hovered {
          state.hovered = next
          window.refresh()
        }
      })
      |> ignore
    }
    match self.context_menu {
      Some(build) =>
        wrapper.child(
          ContextMenu::new("tab-menu-\{ix}", tab_element).menu((
            menu,
            window,
            cx,
          ) => build(ix, menu, window, cx)),
        )
        |> ignore
      None => wrapper.child(tab_element) |> ignore
    }
    // 量标签的位置：指示器、滚动都按它来。位置变了，下一帧用新位置重新画
    wrapper.child(
      fill_probe((bounds, window) => {
        let mut changed = scroll.measure_item(ix, bounds)
        // 选中的标签禁用时不画指示器（见上），也就不会记下它的位置，不用再比
        if is_selected &&
          has_indicator &&
          !tab.disabled &&
          scroll.viewport.width > 0.0 {
          // 记下的是没滚动时的位置，指示器的目标也是按它算的（从标签条的左边量起）
          let first_x = scroll.viewport.x
          let own = scroll.items[ix]
          if own.x - first_x != state.placed_left ||
            own.width != state.placed_width {
            changed = true
          }
        }
        if changed {
          window.request_animation_frame()
        }
      }),
    )
    |> ignore
    strip_items.push(wrapper.into_any())
  }
  // 右到左时子元素倒着放
  if rtl {
    strip_items.rev_in_place()
  }
  // 最后一个标签后面的空白：左到右时直接放在标签条里，这样占满剩余空间的
  // 空白（比如拖放目标）能一直铺到标签栏末端；右到左时要包一层，用自动外边距
  // 把标签推到末端
  let tail : @ui.AnyElement? = if has_suffix_or_menu {
    let space = match self.last_empty_space {
      Some(space) => space
      None => @ui.div().w(rem(0.75)).into_any()
    }
    if rtl {
      let wrapper = @ui.div().flex().flex_none().ml_auto().child(space)
      wrapper.style().align_self = Some(@ui.Align::Stretch)
      Some(wrapper.into_any())
    } else {
      Some(space)
    }
  } else {
    None
  }
  // 标签条的内容：宽度至少是可视区域那么宽，滚动由外面的横向滚动容器管
  let content = @ui.div()
    .flex()
    .flex_row()
    .items_center()
    .flex_none()
    .px(overhang)
    .pt(tabs_top_padding)
    .gap(gap)
  content.style().min_width = @ui.Length::Fraction(1.0)
  // 指示器是标签条的第一个子元素（绝对定位，不占位置），所以画在所有标签的
  // 下面，选中标签的文字、图标在它上面，左到右、右到左一样。位置从标签条的
  // 左边量起，增减标签、换布局方向都不会让它跟着标签条的内容移动（gpui-kit
  // 挂在第 0 个标签里，右到左时它画在最后，会盖住选中标签的文字）
  if indicator_element is Some(element) {
    content.child(element) |> ignore
  }
  if rtl {
    if tail is Some(tail) {
      content.child(tail) |> ignore
    }
    content.children(strip_items) |> ignore
  } else {
    content.children(strip_items) |> ignore
    if tail is Some(tail) {
      content.child(tail) |> ignore
    }
  }
  // 横向滚动容器：内容超出就滚，不画滚动条；子元素要不收缩才会超出。可视区域
  // 的探针在容器里，随内容一起滚，记下时换回没滚动的位置
  let viewport = @ui.div()
    .flex()
    .flex_row()
    .flex_1()
    .overflow_x_scroll(scroll.handle)
    .hide_scrollbars()
    .child(
      fill_probe((bounds, window) => {
        if scroll.measure_viewport(bounds) {
          window.request_animation_frame()
        }
      }),
    )
    .child(content)
  if window.accessibility_recording() {
    // 标签列表就是会滚动的这一层：滚动状态和动作留在它上面
    viewport.a11y_role(TabList).a11y_orientation(Horizontal) |> ignore
    if self.a11y_label is Some(label) {
      viewport.a11y_label(label) |> ignore
    }
  }
  // 不放进 flex_1 的那一层：负的外边距让标签条盖过标签栏的左右内边距，里面再
  // 把内边距补回来，滚动时标签两端留着空
  let tabs = @ui.div()
    .flex()
    .flex_row()
    .flex_1()
    .min_w(0.0)
    .mx(-padding_x)
    .px(padding_x)
    .child(viewport)
    // 竖着的滚轮也能横向拨标签条：遮罩要和滚动容器是兄弟，不能放在里面
    .child(ScrollableMask::vertical_wheel(scroll.handle))
  let bar = @ui.div()
    .id(self.id)
    .flex()
    .flex_row_dir(app)
    .items_center()
    .group("tab-bar")
    .bg(bar_bg)
    .text_color(c.tab_foreground)
    .rounded(variant.bar_radius(size))
    .px(padding_x)
  match self.width {
    Some(Fixed(width)) => bar.w(width) |> ignore
    Some(Full) => bar.w_full() |> ignore
    None => ()
  }
  if variant is (Underline | Tab) {
    bar.child(
      @ui.div()
      .id("border-b")
      .absolute()
      .left(0.0)
      .bottom(0.0)
      .size_full()
      .border_b(1.0)
      .border_color(c.border),
    )
    |> ignore
  }
  let menu_button : @ui.AnyElement? = if self.menu {
    Some(tab_menu_button(menu_metas, selected, menu_names, window))
  } else {
    None
  }
  let parts : Array[@ui.AnyElement] = []
  if self.prefix is Some(prefix) {
    parts.push(prefix)
  }
  parts.push(tabs.into_any())
  if menu_button is Some(button) {
    parts.push(button)
  }
  if self.suffix is Some(suffix) {
    parts.push(suffix)
  }
  bar.children(parts) |> ignore
  // 键盘：焦点在某个标签上时，左右方向键、Home、End 在没禁用的标签间移焦点
  bar.on_key_down((event, window, app) => {
    let rtl = @ui.LayoutDirection::global(app).is_rtl()
    guard tab_step(Horizontal, rtl, event.keystroke) is Some(step) else {
      return
    }
    let mut current : Int32? = None
    for i, handle in handles {
      if current is None && handle.is_focused(window) {
        current = Some(i)
      }
    }
    guard current is Some(current) else { return }
    if tab_target(disabled_flags, current, step) is Some(target) {
      handles[target].focus(window)
      // 焦点移到被裁掉的标签上时，也把它滚进可见区域
      state.reveal_tab(scroll, target, peek, rtl, window)
      window.stop_propagation()
    }
  })
  |> ignore
  bar.into_any()
}

///|
/// 标签栏随文字放大长高多少；所有标签都只有图标时是 0。
fn TabBar::text_growth(self : TabBar, window : @ui.Window) -> Float {
  if self.tabs.any(tab => tab.label is Some(_) || !tab.children.is_empty()) {
    text_growth(window, tab_text_size(self.size) * 1.25)
  } else {
    0.0
  }
}

///|
/// 滑动指示器：选中的标记，切换时用弹簧滑到新标签（宽度也跟着变）。返回元素和
/// 当前的切换次数。上一帧还没量出标签的位置时返回 `None`。弹簧记着指示器自己的
/// 位置和速度，所以滑到一半又切换，是从它现在的位置转向，而不是重来。
fn TabBar::indicator(
  self : TabBar,
  state : TabBarState,
  scroll : TabScroll,
  window : @ui.Window,
) -> (@ui.AnyElement, Int32)? {
  state.update_indicator_target(self.selected, scroll)
  state.placed_left = state.to_left
  state.placed_width = state.to_width
  if state.to_width <= 0.0 {
    return None
  }
  let theme = Theme::global()
  let policy = theme.motion.spring_move
  let left = window.spring(
    state.to_left,
    policy,
    id="\{self.id}-indicator-left",
  )
  let width = window.spring(
    state.to_width,
    policy,
    id="\{self.id}-indicator-width",
  )
  let variant = self.variant
  let size = self.size
  let indicator = @ui.div().absolute().top(0.0).bottom(0.0).left(left).w(width)
  match variant {
    Segmented => {
      let pill = @ui.div()
        .w_full()
        .h(variant.inner_height(size) + self.text_growth(window))
        .bg(theme.tokens.background)
        .rounded(variant.inner_radius(size))
      raised_shadow(pill) |> ignore
      indicator.flex().items_center().child(pill) |> ignore
    }
    Pill =>
      indicator
      .flex()
      .items_center()
      .child(
        @ui.div()
        .size_full()
        .bg(theme.tokens.primary)
        .rounded(theme.radius_full()),
      )
      |> ignore
    Underline =>
      indicator.child(
        @ui.div()
        .absolute()
        .left(0.0)
        .right(0.0)
        .bottom(0.0)
        .h(2.0)
        .bg(theme.tokens.primary),
      )
      |> ignore
    _ => ()
  }
  Some((indicator.into_any(), state.epoch))
}
