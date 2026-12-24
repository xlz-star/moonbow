// 分体按钮，移植自 gpui-kit 的 `button/dropdown_button.rs`（Apache-2.0）：一个动作按钮
// 加一个打开菜单的小按钮（只有一个下拉箭头），两半连成一体。幽灵样式的分体按钮平时是
// 透明的：悬停任何一半，整个控件（另一半）浮出淡淡的底色，被悬停的那一半更深；菜单开着
// 的时候动作按钮那一半一直浮着，两个按钮看起来是一个控件。
//
// 与 gpui-kit 的不同：没有读屏树，不给菜单按钮设读屏名字（`menu_accessibility_label`）。

///|
/// 两半共用的悬停组名，悬停一半时另一半也能跟着变样。
let dropdown_button_group : String = "dropdown-button"

///|
/// 各分体按钮的菜单开没开，按分体按钮的 id 保存。
let dropdown_button_open : @ui.KeyedState[Ref[Bool]] = @ui.KeyedState::new()

///|
pub struct DropdownButton {
  priv id : String
  priv mut button : Button?
  priv mut menu : MenuBuilder?
  priv mut selected : Bool
  priv mut disabled : Bool
  /// 两半共用的按钮属性：没设就保留里面按钮自己的
  priv mut outline : Bool
  priv mut variant : ButtonVariant?
  priv mut size : Size?
  priv mut anchor : @ui.Anchor
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建分体按钮。`id` 在同一个父元素下要唯一。
pub fn DropdownButton::new(id : String) -> DropdownButton {
  {
    id,
    button: None,
    menu: None,
    selected: false,
    disabled: false,
    outline: false,
    variant: None,
    size: None,
    anchor: TopRight,
    refine: None,
  }
}

///|
/// 左边的动作按钮。它保留自己的标签、图标、提示和点击处理；分体按钮上设的样式、
/// 尺寸盖过它自己的，没设时它的值就是两半共用的值。
pub fn DropdownButton::button(
  self : DropdownButton,
  button : Button,
) -> DropdownButton {
  self.button = Some(button)
  self
}

///|
/// 右边那个箭头按钮打开的菜单。菜单在按钮下方、和按钮右边对齐。
pub fn DropdownButton::dropdown_menu(
  self : DropdownButton,
  menu : MenuBuilder,
) -> DropdownButton {
  self.menu = Some(menu)
  self
}

///|
/// 同 `dropdown_menu`，指定菜单的哪个角贴在按钮上：`TopLeft` 在下方左对齐，
/// `TopRight` 在下方右对齐（默认），`BottomLeft`、`BottomRight` 在上方。
pub fn DropdownButton::dropdown_menu_with_anchor(
  self : DropdownButton,
  anchor : @ui.Anchor,
  menu : MenuBuilder,
) -> DropdownButton {
  self.menu = Some(menu)
  self.anchor = anchor
  self
}

///|
/// 描边样式，两半都是。
pub fn DropdownButton::outline(self : DropdownButton) -> DropdownButton {
  self.outline = true
  self
}

///|
pub fn DropdownButton::disabled(
  self : DropdownButton,
  disabled : Bool,
) -> DropdownButton {
  self.disabled = disabled
  self
}

///|
pub fn DropdownButton::selected(
  self : DropdownButton,
  selected : Bool,
) -> DropdownButton {
  self.selected = selected
  self
}

///|
pub fn DropdownButton::with_variant(
  self : DropdownButton,
  variant : ButtonVariant,
) -> DropdownButton {
  self.variant = Some(variant)
  self
}

///|
pub fn DropdownButton::primary(self : DropdownButton) -> DropdownButton {
  self.with_variant(Primary)
}

///|
pub fn DropdownButton::secondary(self : DropdownButton) -> DropdownButton {
  self.with_variant(Secondary)
}

///|
pub fn DropdownButton::danger(self : DropdownButton) -> DropdownButton {
  self.with_variant(Danger)
}

///|
pub fn DropdownButton::warning(self : DropdownButton) -> DropdownButton {
  self.with_variant(Warning)
}

///|
pub fn DropdownButton::success(self : DropdownButton) -> DropdownButton {
  self.with_variant(Success)
}

///|
pub fn DropdownButton::info(self : DropdownButton) -> DropdownButton {
  self.with_variant(Info)
}

///|
pub fn DropdownButton::ghost(self : DropdownButton) -> DropdownButton {
  self.with_variant(Ghost)
}

///|
pub fn DropdownButton::with_size(
  self : DropdownButton,
  size : Size,
) -> DropdownButton {
  self.size = Some(size)
  self
}

///|
pub fn DropdownButton::xsmall(self : DropdownButton) -> DropdownButton {
  self.with_size(XSmall)
}

///|
pub fn DropdownButton::small(self : DropdownButton) -> DropdownButton {
  self.with_size(Small)
}

///|
pub fn DropdownButton::large(self : DropdownButton) -> DropdownButton {
  self.with_size(Large)
}

///|
/// 在分体按钮自己的样式之后再追加样式。
pub fn DropdownButton::refine(
  self : DropdownButton,
  f : (@ui.Div) -> @ui.Div,
) -> DropdownButton {
  self.refine = Some(f)
  self
}

///|
pub impl Selectable for DropdownButton with fn selected(self, selected) {
  DropdownButton::selected(self, selected)
}

///|
pub impl Selectable for DropdownButton with fn is_selected(self) {
  self.selected
}

///|
pub impl @ui.IntoElement for DropdownButton with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DropdownButton with fn render(self, window, app) {
  if self.button is None && self.menu is None {
    abort("分体按钮要有 `button`、`dropdown_menu` 或者两个都有")
  }
  let variant = match (self.variant, self.button) {
    (Some(variant), _) => variant
    (None, Some(button)) => button.variant
    _ => Default
  }
  let size = match (self.size, self.button) {
    (Some(size), _) => size
    (None, Some(button)) => button.size
    _ => Medium
  }
  let selected = self.selected ||
    (self.button is Some(button) && button.selected)
  // 只有幽灵样式的分体按钮平时没有底色，只有它要悬停一半就让另一半浮出来，
  // 菜单开着时动作按钮那一半一直浮着
  let is_ghost = variant is Ghost
  let menu_open = window.use_keyed_state(dropdown_button_open, self.id, () => {
    Ref(false)
  })
  let root = h_flex().flex_row_dir(app).id(self.id)
  if is_ghost {
    root.group(dropdown_button_group) |> ignore
  }
  if window.accessibility_recording() {
    root.a11y_role(Group) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if self.button is Some(button) {
    // 动作按钮：只有靠起点边的两个角圆，四边都有边框
    button.shape = {
      top_left: true,
      top_right: false,
      bottom_right: false,
      bottom_left: true,
      edge_left: true,
      edge_top: true,
      edge_right: true,
      edge_bottom: true,
    }
    button.selected = selected
    button.disabled = self.disabled || button.disabled
    if self.outline {
      button.outline = true
    }
    button.size = size
    button.variant = variant
    if is_ghost {
      button.hover_group = Some(dropdown_button_group)
      button.hover_group_held = menu_open.val
    }
    root.child(button) |> ignore
  }
  if self.menu is Some(menu) {
    let caret = Button::new(self.id + "-popup").dropdown_caret(true)
    if window.accessibility_recording() {
      caret.a11y_label(KitStrings::of(window).more) |> ignore
    }
    // 菜单按钮：只有靠终点边的两个角圆，不画起点边的边框（和动作按钮的边框并成一条）
    caret.shape = {
      top_left: false,
      top_right: true,
      bottom_right: true,
      bottom_left: false,
      edge_left: false,
      edge_top: true,
      edge_right: true,
      edge_bottom: true,
    }
    caret.selected = selected
    caret.disabled = self.disabled
    if self.outline {
      caret.outline = true
    }
    caret.size = size
    caret.variant = variant
    caret.beside_text = self.button is Some(button) && button.has_content()
    if is_ghost {
      caret.hover_group = Some(dropdown_button_group)
    }
    root.child(
      caret
      .dropdown_menu_with_anchor(self.anchor, menu)
      .on_open_change((open, window, _) => {
        menu_open.val = open
        window.refresh()
      }),
    )
    |> ignore
  }
  root.into_any()
}
