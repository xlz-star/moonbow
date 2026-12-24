// 侧边栏，移植自 gpui-kit 的 `sidebar/` 目录（Apache-2.0，shadcn/ui 的 Sidebar）：
// 窗口一侧的导航栏，上面是页眉，中间是可滚动的分组（每组一个小标题和一个菜单），下面是页脚。
// 菜单项有图标、徽标（数字或文字）、后缀、子菜单；当前项高亮。可以折叠成只剩图标
// （`Icon`，宽 48，图标行悬停显示名字）、整个收起来（`Offcanvas`）或不允许折叠（`Fixed`）。
// 折叠状态由调用方保存，`SidebarToggleButton` 是配套的折叠按钮。
//
// 键盘：Tab 进出侧边栏的各行；焦点在侧边栏里时上下方向键沿各行移动（到头绕回）；回车、
// 空格激活一行；有子菜单的行按“终点边”方向键（从左往右是右键，从右往左是左键）展开，
// 另一个方向键收起。方向键由 `setup` 登记。
//
// 与 gpui-kit 的不同：
//
// - 折叠、展开没有宽度动画，直接跳到目标宽度；
// - 各行都是 Tab 停靠点（gpui-kit 整个侧边栏只有一个，行间用方向键，Home、End 也能用）；
//   这里没有 Home、End；
// - 分组的子项固定是 `SidebarMenu`（gpui-kit 里是任何实现 `SidebarItem` 的类型）；
// - 菜单项没有右键菜单；
// - 读屏：侧边栏是 `Navigation`（名字“侧边栏”）；每个分组是名字取小标题的 `Group`；菜单项是有
//   名字的 `Link`（折叠成图标时名字仍是项的文字），徽标文字是项的值，当前项带“当前页”
//   （`a11y_current(Page)`），禁用的项带禁用状态；有子菜单的项带展开状态、支持展开和收起，
//   行末的展开按钮名字是“展开”“收起”；折叠按钮带展开状态；
// - 菜单项用 `SidebarMenuItem::id` 指定编号，没指定时按位置编号（侧边栏编号加分组、菜单、
//   项的下标）；子菜单的展开状态按编号保存；
// - `SidebarMenuItem::badge` 是这里新加的：行末尾的小圆角标签，折叠成图标时变成图标右上角的
//   小圆点；
// - 折叠方式 `Fixed` 对应 gpui-kit 的 `SidebarCollapsible::None`（`None` 会和 `Option` 的
//   构造器混淆）。

///|
/// 侧边栏贴着窗口的哪一边。
#derive(Eq, Debug)
pub(all) enum SidebarSide {
  /// 起点边：从左往右时是左边，从右往左时是右边（gpui-kit 的 `Side::Left`）
  Start
  /// 终点边
  End
}

///|
/// 侧边栏折叠时的样子（shadcn/ui 的三种模式）。
#derive(Eq, Debug)
pub(all) enum SidebarCollapsible {
  /// 折叠成图标宽度
  Icon
  /// 整个收起来，不占布局宽度
  Offcanvas
  /// 不能折叠，忽略折叠状态
  Fixed
}

///|
/// 折叠成图标时侧边栏的宽度。
pub let sidebar_collapsed_width : Float = 48.0

///|
/// 侧边栏默认的宽度。
let sidebar_default_width : Float = 255.0

///|
/// 侧边栏的按键：焦点在侧边栏里时上下方向键沿各行移动；有子菜单的行用左右方向键展开、收起。
pub fn sidebar_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("up", select_up, context="KitSidebar"),
    @ui.KeyBinding::new("down", select_down, context="KitSidebar"),
    @ui.KeyBinding::new("left", select_left, context="KitSidebar"),
    @ui.KeyBinding::new("right", select_right, context="KitSidebar"),
  ]
}

///|
/// 侧边栏里状态：子菜单的展开状态按行的编号保存。
let sidebar_open_states : @ui.KeyedState[Ref[Bool]] = @ui.KeyedState::new()

///|
/// 侧边栏滚动区的滚动位置，按侧边栏编号保存。
let sidebar_scrolls : @ui.KeyedState[@ui.ScrollHandle] = @ui.KeyedState::new()

///|
/// 菜单项。
pub struct SidebarMenuItem {
  priv label : String
  priv mut id : String?
  priv mut icon : @icons.IconName?
  priv mut active : Bool
  priv mut disabled : Bool
  priv mut badge : String?
  priv mut suffix : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut on_click : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  priv children : Array[SidebarMenuItem]
  priv mut default_open : Bool
  priv mut click_to_open : Bool
  priv mut click_to_toggle : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn SidebarMenuItem::new(label : String) -> SidebarMenuItem {
  {
    label,
    id: None,
    icon: None,
    active: false,
    disabled: false,
    badge: None,
    suffix: None,
    on_click: None,
    children: [],
    default_open: false,
    click_to_open: false,
    click_to_toggle: false,
    refine: None,
  }
}

///|
/// 这一行的元素编号（也是焦点、子菜单展开状态的键）。没指定时按位置编号，在项前面插入、
/// 调换顺序后焦点和展开状态留在原来的位置；指定后跟着这一项走。在侧边栏里要唯一。
pub fn SidebarMenuItem::id(
  self : SidebarMenuItem,
  id : String,
) -> SidebarMenuItem {
  self.id = Some(id)
  self
}

///|
pub fn SidebarMenuItem::icon(
  self : SidebarMenuItem,
  icon : @icons.IconName,
) -> SidebarMenuItem {
  self.icon = Some(icon)
  self
}

///|
/// 当前项：加粗、用侧边栏强调色做底。
pub fn SidebarMenuItem::active(
  self : SidebarMenuItem,
  active : Bool,
) -> SidebarMenuItem {
  self.active = active
  self
}

///|
/// 禁用：文字变灰，点不动，也不能聚焦。
pub fn SidebarMenuItem::disabled(
  self : SidebarMenuItem,
  disabled : Bool,
) -> SidebarMenuItem {
  self.disabled = disabled
  self
}

///|
/// 徽标：行末尾的小标签，比如未读数。折叠成图标时变成图标右上角的小圆点。
pub fn SidebarMenuItem::badge(
  self : SidebarMenuItem,
  badge : String,
) -> SidebarMenuItem {
  self.badge = Some(badge)
  self
}

///|
/// 行末尾的任意元素（折叠成图标时不显示），每帧调用。
pub fn[E : @ui.IntoElement] SidebarMenuItem::suffix(
  self : SidebarMenuItem,
  builder : (@ui.Window, @ui.App) -> E,
) -> SidebarMenuItem {
  self.suffix = Some((window, app) => builder(window, app).into_any())
  self
}

///|
/// 点击或聚焦后按回车、空格时调用。
pub fn SidebarMenuItem::on_click(
  self : SidebarMenuItem,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> SidebarMenuItem {
  self.on_click = Some(handler)
  self
}

///|
/// 加子菜单项，这一行右边出现展开的小箭头。
pub fn SidebarMenuItem::children(
  self : SidebarMenuItem,
  children : Array[SidebarMenuItem],
) -> SidebarMenuItem {
  self.children.append(children)
  self
}

///|
/// 子菜单第一次画出来时是不是展开的，默认收起。之后以用户的操作为准。
pub fn SidebarMenuItem::default_open(
  self : SidebarMenuItem,
  open : Bool,
) -> SidebarMenuItem {
  self.default_open = open
  self
}

///|
/// 点这一行（不只是箭头）时展开子菜单，默认只有箭头能展开、收起。
pub fn SidebarMenuItem::click_to_open(
  self : SidebarMenuItem,
  click_to_open : Bool,
) -> SidebarMenuItem {
  self.click_to_open = click_to_open
  self
}

///|
/// 点这一行时切换子菜单的展开状态；`click_to_open` 为真时没有作用。
pub fn SidebarMenuItem::click_to_toggle(
  self : SidebarMenuItem,
  click_to_toggle : Bool,
) -> SidebarMenuItem {
  self.click_to_toggle = click_to_toggle
  self
}

///|
/// 在这一行自己的样式之后再追加样式。
pub fn SidebarMenuItem::refine(
  self : SidebarMenuItem,
  f : (@ui.Div) -> @ui.Div,
) -> SidebarMenuItem {
  self.refine = Some(f)
  self
}

///|
/// 一个菜单：一列菜单项。
pub struct SidebarMenu {
  priv items : Array[SidebarMenuItem]
}

///|
pub fn SidebarMenu::new() -> SidebarMenu {
  { items: [], }
}

///|
pub fn SidebarMenu::child(
  self : SidebarMenu,
  item : SidebarMenuItem,
) -> SidebarMenu {
  self.items.push(item)
  self
}

///|
pub fn SidebarMenu::children(
  self : SidebarMenu,
  items : Array[SidebarMenuItem],
) -> SidebarMenu {
  self.items.append(items)
  self
}

///|
/// 侧边栏里的一组：小标题加一些菜单。
pub struct SidebarGroup {
  priv label : String
  priv mut suffix : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv menus : Array[SidebarMenu]
}

///|
pub fn SidebarGroup::new(label : String) -> SidebarGroup {
  { label, suffix: None, menus: [], }
}

///|
/// 小标题末尾的元素，比如“添加”按钮；标题缩短给它让位。折叠成图标时和标题一起隐藏。
pub fn[E : @ui.IntoElement] SidebarGroup::suffix(
  self : SidebarGroup,
  builder : (@ui.Window, @ui.App) -> E,
) -> SidebarGroup {
  self.suffix = Some((window, app) => builder(window, app).into_any())
  self
}

///|
pub fn SidebarGroup::child(
  self : SidebarGroup,
  menu : SidebarMenu,
) -> SidebarGroup {
  self.menus.push(menu)
  self
}

///|
pub fn SidebarGroup::children(
  self : SidebarGroup,
  menus : Array[SidebarMenu],
) -> SidebarGroup {
  self.menus.append(menus)
  self
}

///|
/// 侧边栏页眉、页脚里的一块（比如团队切换、用户信息）：悬停、选中时用强调色做底。
pub struct SidebarHeader {
  priv id : String
  priv children : Array[@ui.AnyElement]
  priv mut selected : Bool
  priv mut on_click : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn SidebarHeader::new(id : String) -> SidebarHeader {
  { id, children: [], selected: false, on_click: None, refine: None, }
}

///|
pub fn[E : @ui.IntoElement] SidebarHeader::child(
  self : SidebarHeader,
  child : E,
) -> SidebarHeader {
  self.children.push(child.into_any())
  self
}

///|
pub fn SidebarHeader::selected(
  self : SidebarHeader,
  selected : Bool,
) -> SidebarHeader {
  self.selected = selected
  self
}

///|
/// 点击或聚焦后按回车、空格时调用；设了它才能聚焦。
pub fn SidebarHeader::on_click(
  self : SidebarHeader,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> SidebarHeader {
  self.on_click = Some(handler)
  self
}

///|
pub fn SidebarHeader::refine(
  self : SidebarHeader,
  f : (@ui.Div) -> @ui.Div,
) -> SidebarHeader {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for SidebarHeader with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for SidebarHeader with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let root = h_flex()
    .flex_row_dir(app)
    .id(self.id)
    .w_full()
    .gap(8.0)
    .p(8.0)
    .justify_between()
    .rounded(theme.radius)
    .hover(style => {
      style
      .bg(theme.tokens.sidebar_accent)
      .text_color(c.sidebar_accent_foreground)
    })
    .children(self.children)
  if self.selected {
    root.bg(theme.tokens.sidebar_accent).text_color(c.sidebar_accent_foreground)
    |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if self.on_click is Some(handler) {
    nav_activatable(root, self.id, window, radius=theme.radius, handler)
    |> ignore
    if self.selected && window.accessibility_recording() {
      root.a11y_selected(true) |> ignore
    }
  }
  root.into_any()
}

///|
/// 折叠按钮：点它折叠、展开侧边栏。图标按折叠状态和侧边栏在哪一边换。
pub struct SidebarToggleButton {
  priv mut collapsed : Bool
  priv mut side : SidebarSide
  priv mut on_click : ((@ui.Window, @ui.App) -> Unit)?
}

///|
pub fn SidebarToggleButton::new() -> SidebarToggleButton {
  { collapsed: false, side: Start, on_click: None, }
}

///|
pub fn SidebarToggleButton::side(
  self : SidebarToggleButton,
  side : SidebarSide,
) -> SidebarToggleButton {
  self.side = side
  self
}

///|
pub fn SidebarToggleButton::collapsed(
  self : SidebarToggleButton,
  collapsed : Bool,
) -> SidebarToggleButton {
  self.collapsed = collapsed
  self
}

///|
pub fn SidebarToggleButton::on_click(
  self : SidebarToggleButton,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> SidebarToggleButton {
  self.on_click = Some(handler)
  self
}

///|
pub impl @ui.IntoElement for SidebarToggleButton with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for SidebarToggleButton with fn render(
  self,
  window,
  app,
) {
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let physical_left = (self.side is Start) != rtl
  let button = Button::new("sidebar-toggle")
    .ghost()
    .small()
    .compact()
    .tooltip(KitStrings::of(window).sidebar_toggle)
  if physical_left {
    button.child(
      nav_icon(if self.collapsed { PanelLeftOpen } else { PanelLeftClose }),
    )
    |> ignore
  } else {
    button.icon(PanelRight) |> ignore
  }
  if self.on_click is Some(handler) {
    button.on_click(handler) |> ignore
  }
  if window.accessibility_recording() {
    let expanded = !self.collapsed
    button
    .a11y_label(KitStrings::of(window).sidebar_toggle)
    .refine(r => r.a11y_expanded(expanded))
    |> ignore
  }
  @ui.IntoElement::into_any(button)
}

///|
/// 侧边栏。
///
/// ```mbt nocheck
/// Sidebar::new("nav")
///   .collapsed(self.collapsed)
///   .header(SidebarHeader::new("team").child("我的团队"))
///   .child(
///     SidebarGroup::new("平台").child(
///       SidebarMenu::new()
///         .child(SidebarMenuItem::new("首页").icon(Folder).active(true))
///         .child(SidebarMenuItem::new("收件箱").icon(Inbox).badge("12")),
///     ),
///   )
/// ```
pub struct Sidebar {
  priv id : String
  priv mut side : SidebarSide
  priv mut collapsible : SidebarCollapsible
  priv mut collapsed : Bool
  priv mut width : Float
  priv mut header : @ui.AnyElement?
  priv mut footer : @ui.AnyElement?
  priv groups : Array[SidebarGroup]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建侧边栏：起点边、可折叠成图标、展开、255 宽。`id` 在窗口里要唯一，滚动位置、焦点按它保存。
pub fn Sidebar::new(id : String) -> Sidebar {
  {
    id,
    side: Start,
    collapsible: Icon,
    collapsed: false,
    width: sidebar_default_width,
    header: None,
    footer: None,
    groups: [],
    refine: None,
  }
}

///|
pub fn Sidebar::side(self : Sidebar, side : SidebarSide) -> Sidebar {
  self.side = side
  self
}

///|
pub fn Sidebar::collapsible(
  self : Sidebar,
  collapsible : SidebarCollapsible,
) -> Sidebar {
  self.collapsible = collapsible
  self
}

///|
/// 是不是折叠着，由调用方保存；`Fixed` 的侧边栏忽略它。
pub fn Sidebar::collapsed(self : Sidebar, collapsed : Bool) -> Sidebar {
  self.collapsed = collapsed
  self
}

///|
/// 展开时的宽度（逻辑像素），默认 255。
pub fn Sidebar::width(self : Sidebar, width : Float) -> Sidebar {
  self.width = width
  self
}

///|
pub fn[E : @ui.IntoElement] Sidebar::header(
  self : Sidebar,
  header : E,
) -> Sidebar {
  self.header = Some(header.into_any())
  self
}

///|
pub fn[E : @ui.IntoElement] Sidebar::footer(
  self : Sidebar,
  footer : E,
) -> Sidebar {
  self.footer = Some(footer.into_any())
  self
}

///|
pub fn Sidebar::child(self : Sidebar, group : SidebarGroup) -> Sidebar {
  self.groups.push(group)
  self
}

///|
pub fn Sidebar::children(
  self : Sidebar,
  groups : Array[SidebarGroup],
) -> Sidebar {
  self.groups.append(groups)
  self
}

///|
/// 在侧边栏自己的样式之后再追加样式。
pub fn Sidebar::refine(self : Sidebar, f : (@ui.Div) -> @ui.Div) -> Sidebar {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Sidebar with fn into_any(self) {
  @ui.component(self)
}

///|
fn SidebarMenuItem::row_id(
  self : SidebarMenuItem,
  prefix : String,
  index : Int32,
) -> String {
  match self.id {
    Some(id) => id
    None => "\{prefix}-\{index}"
  }
}

///|
/// 画一个菜单项（和展开的子菜单）。`depth` 是嵌套层数，`collapsed` 是侧边栏折叠成了图标。
fn SidebarMenuItem::render_item(
  self : SidebarMenuItem,
  row_id : String,
  collapsed : Bool,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let c = theme.colors
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let has_children = !self.children.is_empty()
  let open_state = if has_children && !collapsed {
    Some(
      window.use_keyed_state(sidebar_open_states, "\{row_id}#open", () => {
        Ref(self.default_open)
      }),
    )
  } else {
    None
  }
  let open = match open_state {
    Some(state) => state.val
    None => false
  }
  let set_open = (value : Bool, window : @ui.Window) => {
    if open_state is Some(state) && state.val != value {
      state.val = value
      window.refresh()
    }
  }
  let row = h_flex()
    .flex_row_dir(app)
    .w_full()
    .flex_none()
    .overflow_hidden()
    .gap(8.0)
    .rounded(theme.radius)
    .text_size(rem(0.875))
  if collapsed {
    row.h(rem(2.0)).justify_center() |> ignore
  } else {
    row.h(fit_text_height(window, rem(1.75), rem(0.875) * 1.4)).px(8.0)
    |> ignore
  }
  if self.disabled {
    row.text_color(c.muted_foreground) |> ignore
  } else if self.active {
    row
    .font_weight(500)
    .bg(theme.tokens.sidebar_accent)
    .text_color(c.sidebar_accent_foreground)
    |> ignore
  } else {
    row.hover(style => {
      style
      .bg(c.sidebar_accent.opacity(0.8))
      .text_color(c.sidebar_accent_foreground)
    })
    |> ignore
  }
  // 图标；折叠成图标时徽标变成它右上角的小圆点
  match self.icon {
    Some(icon) => {
      let icon_el = @icons.icon(icon).size(rem(1.0))
      if collapsed && self.badge is Some(_) {
        row.child(
          @ui.div()
          .flex_none()
          .child(icon_el)
          .child(
            @ui.div()
            .absolute()
            .top(-2.0)
            .inset_e(-2.0, app)
            .size(8.0)
            .rounded(theme.radius_full())
            .bg(c.sidebar_primary),
          ),
        )
        |> ignore
      } else {
        row.child(icon_el) |> ignore
      }
    }
    None => ()
  }
  if !collapsed {
    let body = h_flex()
      .flex_row_dir(app)
      .flex_1()
      .min_w(0.0)
      .gap(8.0)
      .justify_between()
      .overflow_hidden()
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .truncate()
        .text_start(app)
        .child(self.label),
      )
    if self.badge is Some(text) {
      let badge_growth = text_growth(window, rem(0.75) * 1.4)
      body.child(
        h_flex()
        .flex_none()
        .justify_center()
        .h(20.0 + badge_growth)
        .min_w(20.0 + badge_growth)
        .px(6.0)
        .rounded(theme.radius_full())
        .bg(c.sidebar_primary)
        .text_color(c.sidebar_primary_foreground)
        .text_size(rem(0.75))
        .child(text),
      )
      |> ignore
    }
    if self.suffix is Some(suffix) {
      body.child(suffix(window, app)) |> ignore
    }
    row.child(body) |> ignore
    if open_state is Some(state) {
      let caret_icon : @icons.IconName = if open {
        ChevronDown
      } else if rtl {
        ChevronLeft
      } else {
        ChevronRight
      }
      let caret = Button::new("\{row_id}-caret")
        .xsmall()
        .ghost()
        .tab_stop(false)
        .disabled(self.disabled)
        .icon(caret_icon)
        .on_click((window, _) => {
          // 只展开、收起子菜单，不触发这一行的点击
          window.stop_propagation()
          set_open(!state.val, window)
        })
      if window.accessibility_recording() {
        let text = KitStrings::of(window)
        caret.a11y_label(if open { text.collapse } else { text.expand })
        |> ignore
      }
      row.child(caret) |> ignore
    }
  }
  if self.refine is Some(f) {
    f(row) |> ignore
  }
  if !self.disabled {
    let on_click = self.on_click
    let click_to_open = self.click_to_open
    let click_to_toggle = self.click_to_toggle
    nav_activatable(
      row,
      row_id,
      window,
      radius=theme.radius,
      (event, window, app) => {
        if on_click is Some(handler) {
          handler(event, window, app)
        }
        if click_to_open {
          set_open(true, window)
        } else if click_to_toggle {
          set_open(!open, window)
        }
      },
      line=Edge,
    )
    |> ignore
    // 展开方向的方向键展开，另一个方向收起；没有子菜单、已经是目标状态时交给外层
    let (expand_key, collapse_key) = if rtl {
      (select_left, select_right)
    } else {
      (select_right, select_left)
    }
    row
    .on_action(expand_key, (window, _) => {
      if open_state is Some(_) && !open {
        set_open(true, window)
      } else {
        window.propagate()
      }
    })
    .on_action(collapse_key, (window, _) => {
      if open_state is Some(_) && open {
        set_open(false, window)
      } else {
        window.propagate()
      }
    })
    |> ignore
  } else {
    row.id(row_id) |> ignore
  }
  if window.accessibility_recording() {
    row.a11y_role(Link).a11y_label(self.label) |> ignore
    if self.badge is Some(text) {
      row.a11y_value(text) |> ignore
    }
    if self.active {
      row.a11y_current(Page) |> ignore
    }
    if self.disabled {
      row.a11y_disabled() |> ignore
    }
    if open_state is Some(_) {
      row
      .a11y_expanded(open)
      .a11y_on_expand((window, _) => set_open(true, window))
      .a11y_on_collapse((window, _) => set_open(false, window))
      |> ignore
    }
  }
  // 折叠成图标的行：悬停显示名字
  let element = if collapsed && self.icon is Some(_) {
    with_tooltip_content(
      row,
      "\{row_id}-tooltip",
      Tooltip::new(self.label),
      window,
      placement=Right,
    )
  } else {
    row
  }
  if open && open_state is Some(_) {
    let sub = v_flex()
      .id("\{row_id}-sub")
      .border_s(1.0, app)
      .border_color(c.sidebar_border)
      .gap(4.0)
      .ms(rem(0.875), app)
      .ps(rem(0.625), app)
      .py(2.0)
    for i, child in self.children {
      sub.child(
        child.render_item(child.row_id("\{row_id}-sub", i), false, window, app),
      )
      |> ignore
    }
    v_flex().w_full().child(element).child(sub).into_any()
  } else {
    element.into_any()
  }
}

///|
fn SidebarGroup::render_group(
  self : SidebarGroup,
  prefix : String,
  collapsed : Bool,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let root = v_flex().id(prefix).w_full()
  let recording = window.accessibility_recording()
  if recording {
    root.a11y_role(Group).a11y_label(self.label) |> ignore
  }
  if !collapsed {
    let title = h_flex()
      .flex_row_dir(app)
      .flex_none()
      .h(fit_text_height(window, rem(2.0), rem(0.75) * 1.4))
      .px(8.0)
      .rounded(theme.radius)
      .text_size(rem(0.75))
      .text_color(theme.colors.sidebar_foreground.opacity(0.7))
    // 读屏：小标题已经是分组的名字，不再单独出现
    match self.suffix {
      Some(suffix) => {
        let label = @ui.div()
          .flex_1()
          .min_w(0.0)
          .overflow_hidden()
          .whitespace_nowrap()
          .text_ellipsis()
          .child(self.label)
        if recording {
          label.a11y_exclude() |> ignore
        }
        title
        .gap(8.0)
        .justify_between()
        .child(label)
        .child(h_flex().flex_none().child(suffix(window, app)))
        |> ignore
      }
      None => {
        if recording {
          title.a11y_exclude() |> ignore
        }
        title.child(self.label) |> ignore
      }
    }
    root.child(title) |> ignore
  }
  let menus = v_flex().gap(8.0)
  for mi, menu in self.menus {
    let list = v_flex().gap(4.0)
    for ii, item in menu.items {
      list.child(
        item.render_item(
          item.row_id("\{prefix}-m\{mi}", ii),
          collapsed,
          window,
          app,
        ),
      )
      |> ignore
    }
    menus.child(list) |> ignore
  }
  root.child(menus).into_any()
}

///|
pub impl @ui.RenderOnce for Sidebar with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let collapsed = self.collapsed && !(self.collapsible is Fixed)
  let icon_collapsed = collapsed && self.collapsible is Icon
  if collapsed && self.collapsible is Offcanvas {
    // 整个收起来：不占宽度，里面的控件也退出 Tab 顺序
    return @ui.div().id(self.id).w(0.0).h_full().flex_none().into_any()
  }
  let focus = window.use_focus_handle("\{self.id}-sidebar").tab_stop(false)
  let scroll = window.use_keyed_state(sidebar_scrolls, self.id, () => {
    @ui.ScrollHandle::new()
  })
  let root = v_flex()
    .id(self.id)
    .flex_none()
    .h_full()
    .overflow_hidden()
    .w(if icon_collapsed { sidebar_collapsed_width } else { self.width })
    .bg(theme.tokens.sidebar)
    .text_color(c.sidebar_foreground)
    .border_color(c.sidebar_border)
    .key_context("KitSidebar")
    .track_focus(focus)
  if window.accessibility_recording() {
    root.a11y_role(Navigation).a11y_label(KitStrings::of(window).sidebar)
    |> ignore
  }
  // 贴起点边的侧边栏，分隔线画在终点边（内容那一边）
  if self.side is Start {
    root.border_e(1.0, app) |> ignore
  } else {
    root.border_s(1.0, app) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root
  .on_action(select_down, (window, _) => nav_move_focus(focus, true, window))
  .on_action(select_up, (window, _) => nav_move_focus(focus, false, window))
  |> ignore
  let edge : Float = if icon_collapsed { 8.0 } else { 12.0 }
  if self.header is Some(header) {
    root.child(
      h_flex()
      .flex_row_dir(app)
      .id("\{self.id}-header")
      .flex_none()
      .pt(edge)
      .px(edge)
      .gap(8.0)
      .child(header),
    )
    |> ignore
  }
  let content = v_flex()
    .id("\{self.id}-content")
    .flex_1()
    .min_h(0.0)
    .overflow_y_scroll(scroll)
    .p(edge)
    .gap(12.0)
  for gi, group in self.groups {
    content.child(
      group.render_group("\{self.id}-g\{gi}", icon_collapsed, window, app),
    )
    |> ignore
  }
  root.child(content) |> ignore
  if self.footer is Some(footer) {
    root.child(
      h_flex()
      .flex_row_dir(app)
      .id("\{self.id}-footer")
      .flex_none()
      .pb(edge)
      .px(edge)
      .gap(8.0)
      .child(footer),
    )
    |> ignore
  }
  root.into_any()
}
