// 列表里的一行，移植自 gpui-kit 的 `list/list_item.rs`、`list/separator_item.rs`
// 和 `Selectable` trait（Apache-2.0）。`List` 按键盘光标和右键点中的行，调用
// 行的 `selected`、`secondary_selected` 设置状态，行自己决定怎么画。

///|
/// 列表的全局设置（gpui-kit 的 `ListSettings`）：选中行的画法。
pub(all) struct ListSettings {
  /// 选中的行用 `list_active` 底色、文字颜色不变（真）；还是用 `accent` 底色、
  /// `accent_foreground` 文字（假）。默认为真
  mut active_highlight : Bool
}

///|
let list_settings : ListSettings = { active_highlight: true, }

///|
/// 全局的列表设置，改了以后下一帧生效。
pub fn ListSettings::global() -> ListSettings {
  list_settings
}

///|
/// 能被列表标记成选中的行（gpui-kit 的 `Selectable`）。
pub(open) trait Selectable {
  /// 键盘光标所在的行
  fn selected(Self, Bool) -> Self
  fn is_selected(Self) -> Bool
  /// 被右键点中的行（画一圈 `selection` 色的轮廓）；默认不处理
  fn secondary_selected(Self, Bool) -> Self = _
  /// 弹出内容（弹出框、菜单、下拉）正开着：触发它的控件画成选中的样子；默认不处理
  fn open(Self, Bool) -> Self = _
  fn is_open(Self) -> Bool = _
}

///|
impl Selectable with fn secondary_selected(self, _) {
  self
}

///|
impl Selectable with fn open(self, _) {
  self
}

///|
impl Selectable with fn is_open(_self) {
  false
}

///|
/// 列表要显示的一行：任何 `Selectable` 加 `IntoElement` 的元素，包括
/// `ListItem`、`ListSeparatorItem`、`SearchableListItemElement`，自己写的行也行。
/// `ListDelegate::render_item` 返回它，`List` 在画之前把选中状态交给行。
pub struct ListRow {
  priv build : (Bool, Bool) -> @ui.AnyElement
}

///|
pub fn[T : Selectable + @ui.IntoElement] ListRow::new(item : T) -> ListRow {
  {
    build: (selected, secondary) => {
      let item = Selectable::selected(item, selected)
      let item = Selectable::secondary_selected(item, secondary)
      @ui.IntoElement::into_any(item)
    },
  }
}

///|
/// 按选中状态构建出元素。
fn ListRow::build(
  self : ListRow,
  selected : Bool,
  secondary_selected : Bool,
) -> @ui.AnyElement {
  (self.build)(selected, secondary_selected)
}

///|
priv enum ListItemMode {
  Entry
  Separator
}

///|
pub struct ListItem {
  priv id : String
  priv mut mode : ListItemMode
  priv mut disabled : Bool
  priv mut selected : Bool
  priv mut secondary_selected : Bool
  priv mut confirmed : Bool
  priv mut check_icon : @icons.IconName?
  priv mut rounded : Float?
  priv mut on_click : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  priv on_mouse_down : Array[
    (@ui.MouseButton, (@ui.MouseDownEvent, @ui.Window, @ui.App) -> Unit),
  ]
  priv mut on_mouse_enter : ((@ui.MouseMoveEvent, @ui.Window, @ui.App) -> Unit)?
  priv mut suffix : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建一行。`id` 在同一个列表里要唯一。
pub fn ListItem::new(id : String) -> ListItem {
  {
    id,
    mode: Entry,
    disabled: false,
    selected: false,
    secondary_selected: false,
    confirmed: false,
    check_icon: None,
    rounded: None,
    on_click: None,
    on_mouse_down: [],
    on_mouse_enter: None,
    suffix: None,
    children: [],
    refine: None,
  }
}

///|
/// 变成分隔行：灰色文字，不能选中，也不响应鼠标。
pub fn ListItem::separator(self : ListItem) -> ListItem {
  self.mode = Separator
  self
}

///|
/// 已确认的行右边显示这个图标（比如选中项的对勾）。
pub fn ListItem::check_icon(
  self : ListItem,
  icon : @icons.IconName,
) -> ListItem {
  self.check_icon = Some(icon)
  self
}

///|
/// 键盘光标所在的行的样式。
pub fn ListItem::selected(self : ListItem, selected : Bool) -> ListItem {
  self.selected = selected
  self
}

///|
/// 已确认的行：显示 `check_icon`，并且不再响应悬停变色。
pub fn ListItem::confirmed(self : ListItem, confirmed : Bool) -> ListItem {
  self.confirmed = confirmed
  self
}

///|
pub fn ListItem::disabled(self : ListItem, disabled : Bool) -> ListItem {
  self.disabled = disabled
  self
}

///|
/// 圆角。右键轮廓是绝对定位的子元素，要重复行自己的圆角，所以圆角要用它设，
/// 不要在 `refine` 里设。
pub fn ListItem::rounded(self : ListItem, radius : Float) -> ListItem {
  self.rounded = Some(radius)
  self
}

///|
/// 行末尾的元素，比如清除按钮。每帧调用。
pub fn[E : @ui.IntoElement] ListItem::suffix(
  self : ListItem,
  builder : (@ui.Window, @ui.App) -> E,
) -> ListItem {
  self.suffix = Some((window, app) => builder(window, app).into_any())
  self
}

///|
pub fn ListItem::on_click(
  self : ListItem,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> ListItem {
  self.on_click = Some(handler)
  self
}

///|
/// 在行上按下 `button` 键。同一个键只保留最后设置的处理。
pub fn ListItem::on_mouse_down(
  self : ListItem,
  button : @ui.MouseButton,
  handler : (@ui.MouseDownEvent, @ui.Window, @ui.App) -> Unit,
) -> ListItem {
  self.on_mouse_down.retain(entry => entry.0 != button)
  self.on_mouse_down.push((button, handler))
  self
}

///|
/// 鼠标在行上移动。
pub fn ListItem::on_mouse_enter(
  self : ListItem,
  handler : (@ui.MouseMoveEvent, @ui.Window, @ui.App) -> Unit,
) -> ListItem {
  self.on_mouse_enter = Some(handler)
  self
}

///|
pub fn[E : @ui.IntoElement] ListItem::child(
  self : ListItem,
  child : E,
) -> ListItem {
  self.children.push(child.into_any())
  self
}

///|
pub fn[E : @ui.IntoElement] ListItem::children(
  self : ListItem,
  children : Array[E],
) -> ListItem {
  for child in children {
    self.children.push(child.into_any())
  }
  self
}

///|
/// 在行自己的样式之后再追加样式（高度、内边距，也可以挂拖放、悬停处理）。
/// 悬停变色由行自己管，不要用 `hover`。
pub fn ListItem::refine(self : ListItem, f : (@ui.Div) -> @ui.Div) -> ListItem {
  self.refine = Some(f)
  self
}

///|
pub impl Selectable for ListItem with fn selected(self, selected) {
  self.selected = selected
  self
}

///|
pub impl Selectable for ListItem with fn is_selected(self) {
  self.selected
}

///|
pub impl Selectable for ListItem with fn secondary_selected(self, selected) {
  self.secondary_selected = selected
  self
}

///|
pub impl @ui.IntoElement for ListItem with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for ListItem with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let is_active = self.confirmed || self.selected || self.secondary_selected
  let separator = self.mode is Separator
  let selectable = !(self.disabled || separator)
  let root = h_flex()
    .flex_row_dir(app)
    .id(self.id)
    .gap_x(4.0)
    .py(4.0)
    .px(12.0)
    .text_size(rem(1.0))
    .text_color(c.foreground)
    .items_center()
    .justify_between()
  if self.rounded is Some(radius) {
    root.rounded(radius) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if selectable {
    if self.on_click is Some(handler) {
      root.on_click(handler) |> ignore
    }
    if self.on_mouse_enter is Some(handler) {
      root.on_mouse_move(handler) |> ignore
    }
    for entry in self.on_mouse_down {
      root.on_mouse_down(entry.0, entry.1) |> ignore
    }
    // 悬停样式无条件登记：行变成选中时再撤掉登记，会留下过时的悬停底色
    root.hover(style => {
      if is_active {
        style
      } else {
        style.bg(theme.tokens.list_hover)
      }
    })
    |> ignore
  } else {
    root.text_color(c.muted_foreground) |> ignore
  }
  let body = h_flex()
    .flex_row_dir(app)
    .w_full()
    .items_center()
    .justify_between()
    .gap_x(4.0)
    .child(@ui.div().w_full().children(self.children))
  if self.check_icon is Some(icon) {
    let check = h_flex().w(20.0).flex_none().justify_center()
    if self.confirmed {
      check.child(
        @icons.icon(icon)
        .size(Size::Small.icon_size())
        .decorative()
        .text_color(c.muted_foreground),
      )
      |> ignore
    }
    body.child(check) |> ignore
  }
  root.child(body) |> ignore
  if self.suffix is Some(suffix) {
    root.child(suffix(window, app)) |> ignore
  }
  if selectable && self.selected {
    if list_settings.active_highlight {
      root.bg(theme.tokens.list_active) |> ignore
    } else {
      root.bg(theme.tokens.accent).text_color(c.accent_foreground) |> ignore
    }
  }
  if selectable && self.secondary_selected {
    let outline = @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(0.0)
      .border(1.0)
      .border_color(c.selection)
    if self.rounded is Some(radius) {
      outline.rounded(radius) |> ignore
    }
    root.child(outline) |> ignore
  }
  root.into_any()
}

///|
/// 分隔行（gpui-kit 的 `ListSeparatorItem`）：灰色、不能选中的一行，里面放分组
/// 标题之类的内容。
pub struct ListSeparatorItem {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn ListSeparatorItem::new() -> ListSeparatorItem {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] ListSeparatorItem::child(
  self : ListSeparatorItem,
  child : E,
) -> ListSeparatorItem {
  self.children.push(child.into_any())
  self
}

///|
pub fn ListSeparatorItem::refine(
  self : ListSeparatorItem,
  f : (@ui.Div) -> @ui.Div,
) -> ListSeparatorItem {
  self.refine = Some(f)
  self
}

///|
pub impl Selectable for ListSeparatorItem with fn selected(self, _) {
  self
}

///|
pub impl Selectable for ListSeparatorItem with fn is_selected(_) {
  false
}

///|
pub impl @ui.IntoElement for ListSeparatorItem with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for ListSeparatorItem with fn render(
  self,
  _window,
  _app,
) {
  let item = ListItem::new("separator").separator().children(self.children)
  match self.refine {
    Some(f) => @ui.component(item.refine(f))
    None => @ui.component(item)
  }
}
