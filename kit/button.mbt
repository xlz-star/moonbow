// 按钮和按钮组，移植自 gpui-kit 的 `button/button.rs`、`button_group.rs`
// （Apache-2.0）。各种样式在常态、悬停、按下、选中、禁用时的颜色和 gpui-kit
// 一一对应；底色取主题令牌，所以主题里写成渐变的底色会画成渐变。

///|
/// 按钮的自定义配色，见 `ButtonVariant::Custom`。
#derive(Eq, Debug)
pub(all) struct ButtonCustomVariant {
  /// 底色：常态下按 20% 混入透明画出来（危险、警告这几种默认就是这样的淡底），
  /// 描边按钮的边框也用它
  color : @scene.Rgba
  foreground : @scene.Rgba
  /// 悬停时的文字颜色，没有时同 `foreground`
  hover_foreground : @scene.Rgba?
  /// 悬停、按下时的底色，原样使用
  hover : @scene.Rgba
  active : @scene.Rgba
  shadow : Bool
}

///|
/// 自定义配色，没给的颜色取透明，文字取主题的前景色。
pub fn ButtonCustomVariant::new(
  color? : @scene.Rgba,
  foreground? : @scene.Rgba,
  hover_foreground? : @scene.Rgba,
  hover? : @scene.Rgba,
  active? : @scene.Rgba,
  shadow~ : Bool = false,
) -> ButtonCustomVariant {
  let theme = Theme::global()
  {
    color: color.unwrap_or(@scene.transparent),
    foreground: foreground.unwrap_or(theme.colors.foreground),
    hover_foreground,
    hover: hover.unwrap_or(@scene.transparent),
    active: active.unwrap_or(@scene.transparent),
    shadow,
  }
}

///|
/// 按钮的样式。
#derive(Eq, Debug)
pub(all) enum ButtonVariant {
  /// 白底（深色主题是半透明的输入框色）加描边
  Default
  Primary
  Secondary
  Danger
  Info
  Success
  Warning
  /// 透明，悬停时才有底色
  Ghost
  /// 链接：没有内边距，带下划线
  Link
  /// 像普通文字一样，没有内边距
  Text
  Custom(ButtonCustomVariant)
}

///|
fn ButtonVariant::no_padding(self : ButtonVariant) -> Bool {
  self is (Link | Text)
}

///|
/// 按钮的圆角。
#derive(Eq, Debug)
pub(all) enum ButtonRounded {
  /// 直角
  Square
  /// 主题圆角的一半
  Small
  /// 主题圆角
  Medium
  /// 主题圆角的两倍
  Large
  Px(Float)
}

///|
priv struct VariantStyle {
  bg : @scene.Background
  border : @scene.Rgba
  fg : @scene.Rgba
  underline : Bool
  shadow : Bool
}

///|
priv enum StyleState {
  Normal
  Hovered
  Active
}

///|
let transparent_white : @scene.Rgba = { r: 1.0, g: 1.0, b: 1.0, a: 0.0, }

///|
/// `opacity` 可能大于 1（gpui-kit 的次要按钮禁用色就是这样写的），结果不超过
/// 不透明。
fn clamp_opacity(color : @scene.Rgba, factor : Float) -> @scene.Rgba {
  { ..color, a: (color.a * factor).min(1.0), }
}

///|
/// 同 `clamp_opacity`，渐变的每个色标各自算。
fn clamp_background_opacity(
  background : @scene.Background,
  factor : Float,
) -> @scene.Background {
  match background {
    Solid(color) => Solid(clamp_opacity(color, factor))
    LinearGradient(angle~, from~, to~, color_space~) =>
      LinearGradient(
        angle~,
        from={ ..from, color: clamp_opacity(from.color, factor), },
        to={ ..to, color: clamp_opacity(to.color, factor), },
        color_space~,
      )
  }
}

///|
/// 描边按钮的底色：对应语义色的令牌背景（可以是渐变）按状态乘上不同的
/// 不透明度，渐变保持原来的走向。
fn ButtonVariant::outline_background(
  self : ButtonVariant,
  state : StyleState,
) -> @scene.Background {
  let theme = Theme::global()
  let c = theme.colors
  let t = theme.tokens
  let tint = (normal : ThemeToken, hover : ThemeToken, active : ThemeToken) => {
    match state {
      Normal => normal.background.opacity(0.1)
      Hovered => hover.background.opacity(0.2)
      Active => active.background.opacity(0.4)
    }
  }
  match self {
    Default =>
      Solid(
        match state {
          Normal => theme.input_background()
          Hovered => mix_oklab(c.input, @scene.transparent, 0.5)
          Active => mix_oklab(c.input, @scene.transparent, 0.7)
        },
      )
    Primary => tint(t.primary, t.primary_hover, t.primary_active)
    Secondary => tint(t.secondary, t.secondary_hover, t.secondary_active)
    Danger => tint(t.danger, t.danger_hover, t.danger_active)
    Warning => tint(t.warning, t.warning_hover, t.warning_active)
    Success => tint(t.success, t.success_hover, t.success_active)
    Info => tint(t.info, t.info_hover, t.info_active)
    Ghost | Link | Text => Solid(@scene.transparent)
    Custom(colors) => Solid(mix_oklab(colors.color, @scene.transparent, 0.2))
  }
}

///|
fn ButtonVariant::bg_color(
  self : ButtonVariant,
  outline : Bool,
) -> @scene.Background {
  if outline {
    return self.outline_background(Normal)
  }
  let t = Theme::global().tokens
  match self {
    Default => t.button.background
    Primary => t.button_primary.background
    Secondary => t.button_secondary.background
    Danger => t.button_danger.background
    Warning => t.button_warning.background
    Success => t.button_success.background
    Info => t.button_info.background
    Ghost | Link | Text => Solid(@scene.transparent)
    Custom(colors) => Solid(mix_oklab(colors.color, @scene.transparent, 0.2))
  }
}

///|
fn ButtonVariant::text_color(
  self : ButtonVariant,
  outline : Bool,
) -> @scene.Rgba {
  let c = Theme::global().colors
  match self {
    Default => c.button_foreground
    Primary => if outline { c.primary } else { c.button_primary_foreground }
    Secondary =>
      if outline {
        c.secondary_foreground
      } else {
        c.button_secondary_foreground
      }
    Ghost => c.secondary_foreground
    Danger => if outline { c.danger } else { c.button_danger_foreground }
    Warning => if outline { c.warning } else { c.button_warning_foreground }
    Success => if outline { c.success } else { c.button_success_foreground }
    Info => if outline { c.info } else { c.button_info_foreground }
    Link => c.link
    Text => c.foreground.opacity(0.9)
    Custom(colors) => colors.foreground
  }
}

///|
fn ButtonVariant::border_color(
  self : ButtonVariant,
  outline : Bool,
) -> @scene.Rgba {
  let c = Theme::global().colors
  let tinted = (base : @scene.Rgba, filled : @scene.Rgba) => {
    if outline {
      mix_oklab(base, transparent_white, 0.4)
    } else {
      filled
    }
  }
  match self {
    Default => c.input
    Secondary => c.border
    Primary => c.primary
    Danger => tinted(c.danger, c.button_danger)
    Info => tinted(c.info, c.button_info)
    Warning => tinted(c.warning, c.button_warning)
    Success => tinted(c.success, c.button_success)
    Ghost | Link | Text => @scene.transparent
    Custom(colors) => tinted(colors.color, colors.color)
  }
}

///|
fn ButtonVariant::shadow(self : ButtonVariant) -> Bool {
  match self {
    Custom(colors) => colors.shadow
    _ => false
  }
}

///|
fn ButtonVariant::normal(self : ButtonVariant, outline : Bool) -> VariantStyle {
  {
    bg: self.bg_color(outline),
    border: self.border_color(outline),
    fg: self.text_color(outline),
    underline: self is Link,
    shadow: self.shadow(),
  }
}

///|
fn ButtonVariant::hovered(self : ButtonVariant, outline : Bool) -> VariantStyle {
  let theme = Theme::global()
  let c = theme.colors
  let t = theme.tokens
  let filled = (token : ThemeToken) => {
    if outline {
      self.outline_background(Hovered)
    } else {
      token.background
    }
  }
  let bg = match self {
    Default => filled(t.button_hover)
    Primary => filled(t.button_primary_hover)
    Secondary => filled(t.button_secondary_hover)
    Danger => filled(t.button_danger_hover)
    Warning => filled(t.button_warning_hover)
    Success => filled(t.button_success_hover)
    Info => filled(t.button_info_hover)
    Custom(colors) => Solid(colors.hover)
    Ghost =>
      if theme.is_dark() {
        t.accent.background.opacity(0.5)
      } else {
        t.accent.background
      }
    Link | Text => Solid(@scene.transparent)
  }
  let fg = match self {
    Link => c.link_hover
    Text => c.foreground
    Ghost => c.accent_foreground
    Custom(colors) => colors.hover_foreground.unwrap_or(colors.foreground)
    _ => self.text_color(outline)
  }
  {
    bg,
    border: self.border_color(outline),
    fg,
    underline: self is Link,
    shadow: self.shadow(),
  }
}

///|
fn ButtonVariant::active(self : ButtonVariant, outline : Bool) -> VariantStyle {
  let c = Theme::global().colors
  let t = Theme::global().tokens
  let filled = (token : ThemeToken) => {
    if outline {
      self.outline_background(Active)
    } else {
      token.background
    }
  }
  let bg = match self {
    Default => filled(t.button_active)
    Primary => filled(t.button_primary_active)
    Secondary => filled(t.button_secondary_active)
    Ghost => t.button_active.background
    Danger => filled(t.button_danger_active)
    Warning => filled(t.button_warning_active)
    Success => filled(t.button_success_active)
    Info => filled(t.button_info_active)
    Custom(colors) => Solid(colors.active)
    Link | Text => Solid(@scene.transparent)
  }
  let fg = match self {
    Link => c.link_active
    Text => c.foreground.opacity(0.7)
    _ => self.text_color(outline)
  }
  {
    bg,
    border: self.border_color(outline),
    fg,
    underline: self is Link,
    shadow: self.shadow(),
  }
}

///|
fn ButtonVariant::selected(
  self : ButtonVariant,
  outline : Bool,
) -> VariantStyle {
  if outline {
    return { ..self.active(outline), fg: self.text_color(outline), }
  }
  let c = Theme::global().colors
  let t = Theme::global().tokens
  let bg = match self {
    Default => t.button_active.background
    Primary => t.button_primary_active.background
    Secondary => t.button_secondary_active.background
    Ghost => t.secondary_active.background
    Danger => t.button_danger_active.background
    Warning => t.button_warning_active.background
    Success => t.button_success_active.background
    Info => t.button_info_active.background
    Link | Text => Solid(@scene.transparent)
    Custom(colors) => Solid(colors.active)
  }
  let fg = match self {
    Link => c.link_active
    Text => c.foreground.opacity(0.7)
    _ => self.text_color(false)
  }
  {
    bg,
    border: self.border_color(outline),
    fg,
    underline: self is Link,
    shadow: self.shadow(),
  }
}

///|
fn ButtonVariant::disabled(
  self : ButtonVariant,
  outline : Bool,
) -> VariantStyle {
  let theme = Theme::global()
  let c = theme.colors
  let t = theme.tokens
  let bg : @scene.Background = match self {
    Default | Link | Ghost | Text => Solid(@scene.transparent)
    Primary => t.button_primary.background.opacity(0.15)
    Danger => t.button_danger.background.opacity(0.15)
    Warning => t.button_warning.background.opacity(0.15)
    Success => t.button_success.background.opacity(0.15)
    Info => t.button_info.background.opacity(0.15)
    Secondary => clamp_background_opacity(t.button_secondary.background, 1.5)
    Custom(colors) => Solid(colors.color.opacity(0.15))
  }
  let fg = c.muted_foreground.opacity(0.5)
  let underline = self is Link
  if outline {
    return {
      bg: self.outline_background(Normal).opacity(0.5),
      border: self.border_color(true).opacity(0.5),
      fg,
      underline,
      shadow: false,
    }
  }
  if self is Default {
    return {
      bg: Solid(theme.input_background().opacity(0.5)),
      border: c.input.opacity(0.5),
      fg,
      underline,
      shadow: false,
    }
  }
  let border = match self {
    Primary => c.button_primary.opacity(0.15)
    Secondary => clamp_opacity(c.button_secondary, 1.5)
    Danger => c.button_danger.opacity(0.15)
    Warning => c.button_warning.opacity(0.15)
    Success => c.button_success.opacity(0.15)
    Info => c.button_info.opacity(0.15)
    Custom(colors) => colors.color.opacity(0.15)
    Default | Link | Ghost | Text => @scene.transparent
  }
  { bg, border, fg, underline, shadow: false, }
}

///|
/// 按钮在按钮组里的位置决定哪几个角是圆的、画哪几条边。
priv struct GroupShape {
  top_left : Bool
  top_right : Bool
  bottom_right : Bool
  bottom_left : Bool
  edge_left : Bool
  edge_top : Bool
  edge_right : Bool
  edge_bottom : Bool
}

///|
let alone_shape : GroupShape = {
  top_left: true,
  top_right: true,
  bottom_right: true,
  bottom_left: true,
  edge_left: true,
  edge_top: true,
  edge_right: true,
  edge_bottom: true,
}

///|
/// 把按钮组给的“左/右”角和边换成物理的左右（gpui-kit 的 `logical_corners_edges`）：
/// 组里第一个按钮从起点边排起，从右到左时它在右边，所以它的“左”角和边是右边的。
fn GroupShape::logical(self : GroupShape, app : @ui.App) -> GroupShape {
  if !@ui.LayoutDirection::global(app).is_rtl() {
    return self
  }
  {
    top_left: self.top_right,
    top_right: self.top_left,
    bottom_right: self.bottom_left,
    bottom_left: self.bottom_right,
    edge_left: self.edge_right,
    edge_top: self.edge_top,
    edge_right: self.edge_left,
    edge_bottom: self.edge_bottom,
  }
}

///|
/// 按钮：标签、图标或任意子元素，十种样式、四档尺寸，可描边、可选中、可
/// 禁用、可显示加载中。获得焦点后按回车或空格等同点击（需要先调用 `setup`）。
///
/// ```mbt nocheck
/// Button::new("save").primary().label("保存").on_click((_, _) => save())
/// ```
pub struct Button {
  priv id : String
  priv mut label : String?
  priv mut icon : @icons.IconName?
  priv children : Array[@ui.AnyElement]
  priv mut variant : ButtonVariant
  priv mut size : Size
  priv mut rounded : ButtonRounded
  priv mut outline : Bool
  priv mut compact : Bool
  priv mut disabled : Bool
  priv mut selected : Bool
  priv mut loading : Bool
  priv mut dropdown_caret : Bool
  priv mut focus_ring : Bool
  priv mut tab_stop : Bool
  priv mut tab_index : Int32
  priv mut tooltip : String?
  /// 提示里显示快捷键的动作和按键上下文
  priv mut tooltip_action : (@ui.Action, String?)?
  priv mut tooltip_placement : @ui.Placement?
  priv mut tooltip_show_delay : Double?
  priv mut tooltip_builder : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut shape : GroupShape
  /// 触发的弹出内容（弹出框、菜单、下拉）正开着：和选中画成一样，但含义不同
  priv mut open : Bool
  /// 分体按钮（`DropdownButton`）两半共用的悬停组：悬停任何一半，另一半也露出淡的底色
  priv mut hover_group : String?
  /// 悬停组一直露出着（比如它的菜单开着）
  priv mut hover_group_held : Bool
  priv mut on_hover : ((Bool, @ui.Window, @ui.App) -> Unit)?
  priv mut loading_icon : @icons.IconName?
  priv mut focus_handle : @ui.FocusHandle?
  priv mut on_click_event : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  priv mut on_click : ((@ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  /// 读屏读出的名字：没设时取标签文字；只有图标的按钮取提示文字
  priv mut a11y_label : String?
  /// 读屏要报“按下 / 没按下”：按钮组的按钮是一组可选中的按钮，没选中的也要报没按下
  priv mut pressable : Bool
  /// 点出的弹层种类（下拉菜单的触发按钮），读屏据此报“有弹出菜单”
  priv mut has_popup : @ui.HasPopup?
  /// 只有图标、又没有提示文字时读屏读的名字（关闭按钮的“关闭”），由组件内部填写
  priv mut fallback_label : String?
}

///|
/// 新建按钮。`id` 在同一个父元素下要唯一，焦点等状态按它跨帧保存。
pub fn Button::new(id : String) -> Button {
  {
    id,
    label: None,
    icon: None,
    children: [],
    variant: Default,
    size: Medium,
    rounded: Medium,
    outline: false,
    compact: false,
    disabled: false,
    selected: false,
    open: false,
    hover_group: None,
    hover_group_held: false,
    on_hover: None,
    loading_icon: None,
    focus_handle: None,
    on_click_event: None,
    loading: false,
    dropdown_caret: false,
    focus_ring: true,
    tab_stop: true,
    tab_index: 0,
    tooltip: None,
    tooltip_action: None,
    tooltip_placement: None,
    tooltip_show_delay: None,
    tooltip_builder: None,
    shape: alone_shape,
    on_click: None,
    refine: None,
    a11y_label: None,
    pressable: false,
    has_popup: None,
    fallback_label: None,
  }
}

///|
/// 标签文字。没有标签和子元素、只有图标时是正方形的图标按钮。
pub fn Button::label(self : Button, label : String) -> Button {
  self.label = Some(label)
  self
}

///|
pub fn Button::icon(self : Button, icon : @icons.IconName) -> Button {
  self.icon = Some(icon)
  self
}

///|
/// 在标签后面加任意子元素。
pub fn[E : @ui.IntoElement] Button::child(self : Button, child : E) -> Button {
  self.children.push(child.into_any())
  self
}

///|
pub fn Button::with_variant(self : Button, variant : ButtonVariant) -> Button {
  self.variant = variant
  self
}

///|
pub fn Button::primary(self : Button) -> Button {
  self.with_variant(Primary)
}

///|
pub fn Button::secondary(self : Button) -> Button {
  self.with_variant(Secondary)
}

///|
pub fn Button::danger(self : Button) -> Button {
  self.with_variant(Danger)
}

///|
pub fn Button::warning(self : Button) -> Button {
  self.with_variant(Warning)
}

///|
pub fn Button::success(self : Button) -> Button {
  self.with_variant(Success)
}

///|
pub fn Button::info(self : Button) -> Button {
  self.with_variant(Info)
}

///|
pub fn Button::ghost(self : Button) -> Button {
  self.with_variant(Ghost)
}

///|
pub fn Button::link(self : Button) -> Button {
  self.with_variant(Link)
}

///|
/// 像普通文字一样的按钮，没有内边距。
pub fn Button::text(self : Button) -> Button {
  self.with_variant(Text)
}

///|
pub fn Button::custom(self : Button, colors : ButtonCustomVariant) -> Button {
  self.with_variant(Custom(colors))
}

///|
/// 描边样式：淡底加同色边框。
pub fn Button::outline(self : Button) -> Button {
  self.outline = true
  self
}

///|
pub fn Button::rounded(self : Button, rounded : ButtonRounded) -> Button {
  self.rounded = rounded
  self
}

///|
/// 尺寸；直接给像素时只决定左右内边距（像素的 0.2 倍），图标按钮是边长。
pub fn Button::with_size(self : Button, size : Size) -> Button {
  self.size = size
  self
}

///|
pub fn Button::xsmall(self : Button) -> Button {
  self.with_size(XSmall)
}

///|
pub fn Button::small(self : Button) -> Button {
  self.with_size(Small)
}

///|
pub fn Button::large(self : Button) -> Button {
  self.with_size(Large)
}

///|
/// 紧凑：减小左右内边距，宽度不小于高度。
pub fn Button::compact(self : Button) -> Button {
  self.compact = true
  self
}

///|
/// 禁用：换成禁用配色，不响应点击和按键，也不能获得焦点；点击不会穿透到
/// 后面的元素。
pub fn Button::disabled(self : Button, disabled : Bool) -> Button {
  self.disabled = disabled
  self
}

///|
/// 选中：保持按下时的配色，不再有悬停效果。
pub fn Button::selected(self : Button, selected : Bool) -> Button {
  self.selected = selected
  self
}

///|
/// 加载中：没有图标时在图标位置显示转圈，整体半透明，不响应点击。
pub fn Button::loading(self : Button, loading : Bool) -> Button {
  self.loading = loading
  self
}

///|
/// 在末尾显示下拉箭头。
pub fn Button::dropdown_caret(self : Button, caret : Bool) -> Button {
  self.dropdown_caret = caret
  self
}

///|
/// 是否在键盘获得焦点时画焦点环，默认画。
pub fn Button::focus_ring(self : Button, enabled : Bool) -> Button {
  self.focus_ring = enabled
  self
}

///|
/// 是否参与 Tab 键切换焦点，默认参与。
pub fn Button::tab_stop(self : Button, tab_stop : Bool) -> Button {
  self.tab_stop = tab_stop
  self
}

///|
/// 在 Tab 顺序里的位置：小的靠前，负数在 0 之前，相同的按绘制顺序，默认 0。
pub fn Button::tab_index(self : Button, tab_index : Int32) -> Button {
  self.tab_index = tab_index
  self
}

///|
/// 鼠标停留一会儿后显示的提示文字。换掉之前用 `tooltip_with_action` 设的动作。
pub fn Button::tooltip(self : Button, tooltip : String) -> Button {
  self.tooltip = Some(tooltip)
  self.tooltip_action = None
  self
}

///|
/// 提示文字，右边显示动作 `action` 现在绑定的快捷键，没有绑定时不显示。`context`
/// 是按键上下文，不给时按焦点现在的位置找，见 `Kbd::binding_for_action`。
pub fn Button::tooltip_with_action(
  self : Button,
  tooltip : String,
  action : @ui.Action,
  context? : String,
) -> Button {
  self.tooltip = Some(tooltip)
  self.tooltip_action = Some((action, context))
  self
}

///|
/// 提示偏好放在按钮的哪一侧，放不下时翻到对侧；不给时自动。对 `tooltip`、
/// `tooltip_with_action` 和 `tooltip_builder` 都有效。
pub fn Button::tooltip_placement(
  self : Button,
  placement : @ui.Placement,
) -> Button {
  self.tooltip_placement = Some(placement)
  self
}

///|
/// 这个按钮的提示显示延迟（毫秒），不给时用 `TooltipDefaults::show_delay`。
pub fn Button::tooltip_show_delay(self : Button, delay : Double) -> Button {
  self.tooltip_show_delay = Some(delay)
  self
}

///|
/// 自定义的提示内容，显示时调用 `builder` 构造（一般是一个 `Tooltip`）。给了它
/// 就不再用 `tooltip` 的文字。
pub fn Button::tooltip_builder(
  self : Button,
  builder : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> Button {
  self.tooltip_builder = Some(builder)
  self
}

///|
/// 点击或获得焦点时按回车、空格调用。
pub fn Button::on_click(
  self : Button,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> Button {
  self.on_click = Some(handler)
  self
}

///|
/// 点击时调用，带上点击事件（位置和修饰键，比如按住 ⌘ 点）。回车、空格触发时事件的
/// 位置是原点、没有修饰键。和 `on_click` 可以同时设，先调用 `on_click`。
pub fn Button::on_click_event(
  self : Button,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> Button {
  self.on_click_event = Some(handler)
  self
}

///|
/// 鼠标进入、离开时调用，参数是鼠标现在是不是在按钮上。禁用、加载中不调用。
pub fn Button::on_hover(
  self : Button,
  handler : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Button {
  self.on_hover = Some(handler)
  self
}

///|
/// 加载中（没有图标时）显示的转圈图标，默认是 Lucide 的 `loader`。
pub fn Button::loading_icon(self : Button, icon : @icons.IconName) -> Button {
  self.loading_icon = Some(icon)
  self
}

///|
/// 用调用方自己的焦点句柄，不用按钮自己记着的那个：应用可以聚焦这个按钮、把焦点
/// 还给它。焦点环、回车和空格激活都跟着这个句柄走。
pub fn Button::track_focus(self : Button, handle : @ui.FocusHandle) -> Button {
  self.focus_handle = Some(handle)
  self
}

///|
/// 它触发的弹出内容（弹出框、菜单、下拉）正开着：画成选中的样子，但和 `selected`
/// 是两回事。
pub fn Button::open(self : Button, open : Bool) -> Button {
  self.open = open
  self
}

///|
/// 放进工具栏：幽灵样式加紧凑（gpui-kit 的 `prepare_for_toolbar`）。
pub fn Button::prepare_for_toolbar(self : Button) -> Button {
  self.ghost().compact()
}

///|
pub impl Selectable for Button with fn selected(self, selected) {
  Button::selected(self, selected)
}

///|
pub impl Selectable for Button with fn is_selected(self) {
  self.selected
}

///|
pub impl Selectable for Button with fn open(self, open) {
  Button::open(self, open)
}

///|
pub impl Selectable for Button with fn is_open(self) {
  self.open
}

///|
/// 在按钮根元素上追加样式（例如 `w_full`、`flex_1`），在按钮自己的样式之后
/// 调用。
pub fn Button::refine(self : Button, f : (@ui.Div) -> @ui.Div) -> Button {
  self.refine = Some(f)
  self
}

///|
/// 读屏读出的名字。只有图标的按钮没有文字，用它或者 `tooltip` 给名字；有文字标签的
/// 按钮不用设，名字就是标签。
pub fn Button::a11y_label(self : Button, label : String) -> Button {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for Button with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Button with fn render(self, window, app) {
  let theme = Theme::global()
  let variant = self.variant
  let outline = self.outline
  let disabled = self.disabled
  let interactive = !(disabled || self.loading)
  // 画成选中的样子：调用方设了选中，或者它触发的弹出内容正开着
  let selected = self.selected || self.open
  let normal = variant.normal(outline)
  let radius : Float = match self.rounded {
    Square => 0.0
    Small => theme.radius * 0.5
    Medium => theme.radius
    Large => theme.radius * 2.0
    Px(r) => r
  }
  let shape = self.shape.logical(app)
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
  let icon_only = self.label is None && self.children.is_empty()
  let text_size = self.size.button_text_size()
  let root = h_flex()
    .flex_row_dir(app)
    .id(self.id)
    .flex_none()
    .justify_center()
    .corner_radii(corners)
    .text_size(text_size)
    .line_height(text_size * 1.25)
    .gap(if self.size is (XSmall | Small) { rem(0.25) } else { rem(0.5) })
  if interactive && variant.no_padding() {
    root.cursor_pointer() |> ignore
  }
  if !disabled && theme.shadow && normal.shadow {
    shadow_xs(root) |> ignore
  }
  if !variant.no_padding() {
    if icon_only {
      root.size(
        match self.size {
          Px(v) => v
          XSmall => rem(1.25)
          Small => rem(1.5)
          Medium | Large => rem(2.0)
        },
      )
      |> ignore
    } else {
      match self.size {
        Px(v) => root.px(v * 0.2) |> ignore
        XSmall => {
          root.h(rem(1.25)).px(rem(0.25)) |> ignore
          if self.compact {
            root.min_w(rem(1.25)) |> ignore
          }
        }
        Small => {
          root.h(rem(1.5)) |> ignore
          if self.compact {
            root.min_w(rem(1.5)).px(rem(0.375)) |> ignore
          } else {
            root.px(rem(0.5)) |> ignore
          }
        }
        Medium => {
          root.h(rem(2.0)) |> ignore
          if self.compact {
            root.min_w(rem(2.0)).px(rem(0.5)) |> ignore
          } else {
            root.px(rem(0.625)) |> ignore
          }
        }
        Large => {
          root.h(rem(2.0)) |> ignore
          if self.compact {
            root.min_w(rem(2.0)).px(rem(0.5)) |> ignore
          } else {
            root.px(rem(0.75)) |> ignore
          }
        }
      }
    }
  }
  let has_border = variant is Default || outline
  if has_border {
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
  }
  let colors = if disabled {
    variant.disabled(outline)
  } else if selected {
    variant.selected(outline)
  } else {
    normal
  }
  root.border_color(colors.border).bg(colors.bg).text_color(colors.fg) |> ignore
  if colors.underline {
    root.underline() |> ignore
  }
  if interactive && !selected {
    let hovered = variant.hovered(outline)
    let active = variant.active(outline)
    // 同一个悬停组里的另一半被悬停时，这一半露出半透明的悬停底色（先登记，自己被悬停时的
    // 样式盖过它）
    if self.hover_group is Some(group) {
      let idle_bg = hovered.bg.opacity(0.5)
      if self.hover_group_held {
        root.bg(idle_bg) |> ignore
      }
      root.group_hover(group, s => s.bg(idle_bg)) |> ignore
    }
    root
    .hover(s => {
      s.bg(hovered.bg).border_color(hovered.border).text_color(hovered.fg)
    })
    .active(s => {
      s.bg(active.bg).border_color(active.border).text_color(active.fg)
    })
    |> ignore
  }
  // 内容：图标（加载中没有图标时是转圈）、标签、子元素、下拉箭头。和 gpui-kit 一样
  // 放在一层占满按钮、不换行、带裁剪的容器里
  let icon_size = match self.size {
    Px(v) => v * 0.75
    size => size.icon_size()
  }
  let content = h_flex()
    .flex_row_dir(app)
    .size_full()
    .min_w(0.0)
    .overflow_hidden()
    .whitespace_nowrap()
    .justify_center()
    .gap(
      match self.size {
        XSmall | Small => rem(0.25)
        _ => rem(0.5)
      },
    )
  match self.icon {
    Some(name) =>
      content.child(@icons.icon(name).size(icon_size).decorative()) |> ignore
    None =>
      if self.loading {
        // 加载中没有图标时，图标的位置是转圈
        let spinner = Spinner::new().with_size(Px(icon_size))
        spinner.silent = true
        if self.loading_icon is Some(name) {
          spinner.icon(name) |> ignore
        }
        content.child(spinner) |> ignore
      }
  }
  if self.label is Some(label) {
    content.child(@ui.div().min_w(0.0).truncate().child(label)) |> ignore
  }
  content.children(self.children) |> ignore
  if self.dropdown_caret {
    if !icon_only {
      content.justify_between() |> ignore
    }
    content.child(
      @icons.icon(ChevronDown)
      .size(icon_size)
      .decorative()
      .text_color(normal.fg.opacity(0.75)),
    )
    |> ignore
  }
  root.child(content) |> ignore
  if self.loading && !disabled {
    root.opacity(0.8) |> ignore
  }
  // 加载中的按钮和参考实现一样还能拿到焦点（Tab 能到），只是不响应点击和回车、空格
  if !disabled {
    let focus = match self.focus_handle {
      Some(handle) => handle.tab_stop(self.tab_stop).tab_index(self.tab_index)
      None =>
        window
        .use_focus_handle(self.id)
        .tab_stop(self.tab_stop)
        .tab_index(self.tab_index)
    }
    keep_typing(root).track_focus(focus).key_context("KitButton") |> ignore
    if interactive && self.on_hover is Some(handler) {
      root.on_hover(handler) |> ignore
    }
    if interactive &&
      (self.on_click is Some(_) || self.on_click_event is Some(_)) {
      let on_click = self.on_click
      let on_click_event = self.on_click_event
      root.on_click((event, window, app) => {
        if on_click is Some(handler) {
          handler(window, app)
        }
        if on_click_event is Some(handler) {
          handler(event, window, app)
        }
      })
      |> ignore
      root.on_action(press, (window, app) => {
        if on_click is Some(handler) {
          handler(window, app)
        }
        if on_click_event is Some(handler) {
          handler(
            { position: { x: 0.0, y: 0.0, }, modifiers: @ui.Modifiers::none(), },
            window,
            app,
          )
        }
      })
      |> ignore
    }
    if self.focus_ring && focus.is_focus_visible(window) {
      let line = if variant.no_padding() {
        FocusLine::Outside
      } else if variant is Ghost {
        Edge
      } else {
        Inside(normal.fg.opacity(0.6))
      }
      focus_ring(
        root,
        radius~,
        corners~,
        border=if has_border { 1.0 } else { 0.0 },
        line~,
      )
      |> ignore
    }
  }
  if window.accessibility_recording() {
    root.a11y_role(Button) |> ignore
    let name = match self.a11y_label {
      Some(_) as label => label
      None =>
        if icon_only {
          match self.tooltip {
            Some(_) as tip => tip
            None => self.fallback_label
          }
        } else {
          None
        }
    }
    if name is Some(name) {
      root.a11y_label(name) |> ignore
    }
    if self.tooltip is Some(tip) && name != self.tooltip {
      root.a11y_hint(tip) |> ignore
    }
    if disabled || self.loading {
      root.a11y_disabled() |> ignore
    }
    if self.loading {
      root.a11y_busy() |> ignore
    }
    if self.has_popup is Some(popup) {
      // 下拉菜单的触发按钮：打开时画成选中，但那是“展开”不是“按下”
      root.a11y_has_popup(popup).a11y_expanded(self.open || self.selected)
      |> ignore
    } else if self.selected {
      root.a11y_toggled(True) |> ignore
    } else if self.pressable {
      root.a11y_toggled(False) |> ignore
    }
  }
  if !interactive {
    // 禁用、加载中的按钮挡住点击，不让它落到后面的元素上
    root.on_click((_, window, _) => window.stop_propagation()) |> ignore
  }
  let root = match self.tooltip_builder {
    Some(build) =>
      with_managed_tooltip(
        root,
        self.id,
        window,
        build,
        placement?=self.tooltip_placement,
        show_delay?=self.tooltip_show_delay,
      )
    None =>
      match self.tooltip {
        Some(text) => {
          let tooltip = Tooltip::new(text)
          if self.tooltip_action is Some((action, context)) {
            tooltip.action(action, context?) |> ignore
          }
          with_tooltip_content(
            root,
            self.id,
            tooltip,
            window,
            placement?=self.tooltip_placement,
            show_delay?=self.tooltip_show_delay,
          )
        }
        None => root
      }
  }
  match self.refine {
    Some(f) => f(root).into_any()
    None => root.into_any()
  }
}

///|
/// 按钮组：几个按钮连成一排（或一列），相邻的边框合并，只有外侧的角是圆的。
/// 组上设置的样式、尺寸、描边、紧凑、禁用会覆盖每个按钮自己的设置。
///
/// 设置了 `on_click` 时点任意一个按钮都会调用它，参数是点击后应当选中的按钮
/// 下标：单选时就是被点的那个，多选（`multiple`）时在原来选中的基础上切换
/// 被点的那个。选中状态由调用方保存，通过各按钮的 `selected` 传回来。
pub struct ButtonGroup {
  priv id : String
  priv buttons : Array[Button]
  priv mut variant : ButtonVariant?
  priv mut size : Size?
  priv mut outline : Bool
  priv mut compact : Bool
  priv mut disabled : Bool
  priv mut multiple : Bool
  priv mut vertical : Bool
  priv mut on_click : ((Array[Int32], @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn ButtonGroup::new(id : String) -> ButtonGroup {
  {
    id,
    buttons: [],
    variant: None,
    size: None,
    outline: false,
    compact: false,
    disabled: false,
    multiple: false,
    vertical: false,
    on_click: None,
    refine: None,
  }
}

///|
pub fn ButtonGroup::child(self : ButtonGroup, button : Button) -> ButtonGroup {
  self.buttons.push(button)
  self
}

///|
pub fn ButtonGroup::children(
  self : ButtonGroup,
  buttons : Array[Button],
) -> ButtonGroup {
  self.buttons.append(buttons)
  self
}

///|
pub fn ButtonGroup::with_variant(
  self : ButtonGroup,
  variant : ButtonVariant,
) -> ButtonGroup {
  self.variant = Some(variant)
  self
}

///|
pub fn ButtonGroup::with_size(self : ButtonGroup, size : Size) -> ButtonGroup {
  self.size = Some(size)
  self
}

///|
pub fn ButtonGroup::small(self : ButtonGroup) -> ButtonGroup {
  self.with_size(Small)
}

///|
pub fn ButtonGroup::xsmall(self : ButtonGroup) -> ButtonGroup {
  self.with_size(XSmall)
}

///|
pub fn ButtonGroup::large(self : ButtonGroup) -> ButtonGroup {
  self.with_size(Large)
}

///|
/// 排列方向，默认横排。
pub fn ButtonGroup::layout(
  self : ButtonGroup,
  layout : @ui.Axis,
) -> ButtonGroup {
  self.vertical = layout is Vertical
  self
}

///|
pub fn ButtonGroup::primary(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Primary)
}

///|
pub fn ButtonGroup::secondary(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Secondary)
}

///|
pub fn ButtonGroup::danger(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Danger)
}

///|
pub fn ButtonGroup::warning(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Warning)
}

///|
pub fn ButtonGroup::success(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Success)
}

///|
pub fn ButtonGroup::info(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Info)
}

///|
pub fn ButtonGroup::ghost(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Ghost)
}

///|
pub fn ButtonGroup::link(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Link)
}

///|
pub fn ButtonGroup::text(self : ButtonGroup) -> ButtonGroup {
  self.with_variant(Text)
}

///|
/// 在按钮组自己的样式之后再追加样式。
pub fn ButtonGroup::refine(
  self : ButtonGroup,
  f : (@ui.Div) -> @ui.Div,
) -> ButtonGroup {
  self.refine = Some(f)
  self
}

///|
pub fn ButtonGroup::outline(self : ButtonGroup) -> ButtonGroup {
  self.outline = true
  self
}

///|
pub fn ButtonGroup::compact(self : ButtonGroup) -> ButtonGroup {
  self.compact = true
  self
}

///|
pub fn ButtonGroup::disabled(
  self : ButtonGroup,
  disabled : Bool,
) -> ButtonGroup {
  self.disabled = disabled
  self
}

///|
/// 允许同时选中多个按钮。
pub fn ButtonGroup::multiple(
  self : ButtonGroup,
  multiple : Bool,
) -> ButtonGroup {
  self.multiple = multiple
  self
}

///|
/// 竖排。
pub fn ButtonGroup::vertical(self : ButtonGroup) -> ButtonGroup {
  self.vertical = true
  self
}

///|
pub fn ButtonGroup::on_click(
  self : ButtonGroup,
  handler : (Array[Int32], @ui.Window, @ui.App) -> Unit,
) -> ButtonGroup {
  self.on_click = Some(handler)
  self
}

///|
/// 点了第 `index` 个按钮之后应当选中的下标。
fn ButtonGroup::next_selection(
  self : ButtonGroup,
  index : Int32,
) -> Array[Int32] {
  let selected = []
  for i, button in self.buttons {
    if button.selected {
      selected.push(i)
    }
  }
  if !self.multiple {
    return [index]
  }
  match selected.search(index) {
    Some(pos) => {
      selected.remove(pos) |> ignore
      selected
    }
    None => {
      selected.push(index)
      selected
    }
  }
}

///|
pub impl @ui.IntoElement for ButtonGroup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for ButtonGroup with fn render(self, window, app) {
  let vertical = self.vertical
  let count = self.buttons.length()
  let root = @ui.div().id(self.id).flex()
  if window.accessibility_recording() {
    root.a11y_role(Group) |> ignore
  }
  if vertical {
    root.flex_col().justify_center() |> ignore
  } else {
    root.flex_row_dir(app).items_center() |> ignore
  }
  for i, button in self.buttons {
    if count > 1 {
      let first = i == 0
      let last = i == count - 1
      button.shape = {
        top_left: first,
        top_right: if first {
          vertical
        } else {
          last && !vertical
        },
        bottom_right: last,
        bottom_left: if first {
          !vertical
        } else {
          last && vertical
        },
        edge_left: first || vertical,
        edge_top: first || !vertical,
        edge_right: true,
        edge_bottom: true,
      }
    }
    if self.disabled {
      button.disabled = true
    }
    if self.variant is Some(variant) {
      button.variant = variant
    }
    if self.size is Some(size) {
      button.size = size
    }
    if self.compact {
      button.compact = true
    }
    if self.outline {
      button.outline = true
    }
    if self.on_click is Some(_) {
      button.pressable = true
    }
    if self.on_click is Some(on_click) && !self.disabled {
      let own = button.on_click
      let next = self.next_selection(i)
      button.on_click = Some((window, app) => {
        if own is Some(f) {
          f(window, app)
        }
        on_click(next, window, app)
      })
    }
    root.child(button) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root.into_any()
}
