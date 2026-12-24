// 工具栏，移植自 gpui-kit 的 `toolbar.rs`、`base/toolbar.rs`（Apache-2.0）：窗口、面板
// 或区域里的一排命令，背景和边框由外面的标题栏、标签栏之类的容器管，工具栏只管排布和键盘：
//
// - 焦点落在工具栏里的某个控件上时，左右方向键沿工具栏移动焦点，到头绕回（从右往左
//   时方向相反）；输入框自己要用方向键移动光标，所以输入框放在工具栏末尾；
// - 工具栏本身不是 Tab 停靠点，Tab 从它里面的控件进出；
// - `child` 加有尺寸的控件（按钮），工具栏在画的时候把最终的尺寸和“幽灵、紧凑”的
//   工具栏样式交给它，调用顺序不影响；`content` 加分隔线、文字、弹性空白这类不跟着
//   尺寸走的内容，按加入的顺序排。纯图标的按钮要自己带提示文字。
//
// 方向键由 `setup` 登记。
//
// 与 gpui-kit 的不同：
//
// - 控件不是 Rust 的 `Sizable` trait，而是 `ToolbarControl`（`Button` 已实现），
//   也可以用 `Toolbar::child_with` 按最终尺寸构造任意控件（例如带下拉菜单的按钮）；
// - 没有纵向（`axis`）；
// - 读屏：工具栏是一个横向的 `Toolbar`（名字“工具栏”，可以在 `refine` 里改），工具栏分组
//   是 `Group`（名字用 `ToolbarGroup::refine` 里的 `a11y_label` 给）；里面的按钮、切换
//   按钮各自有角色、按下状态。

///|
/// 工具栏的方向键：左右方向键沿工具栏移动焦点。
pub fn toolbar_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("left", select_left, context="KitToolbar"),
    @ui.KeyBinding::new("right", select_right, context="KitToolbar"),
  ]
}

///|
/// 能放进工具栏、跟着工具栏尺寸走的控件。
pub(open) trait ToolbarControl {
  /// 按工具栏的最终尺寸画成工具栏里的样子。
  fn prepare(Self, Size) -> @ui.AnyElement
}

///|
pub impl ToolbarControl for Button with fn prepare(self, size) {
  @ui.IntoElement::into_any(self.prepare_for_toolbar().with_size(size))
}

///|
pub impl ToolbarControl for Toggle with fn prepare(self, size) {
  @ui.IntoElement::into_any(self.with_size(size))
}

///|
priv enum ToolbarItem {
  /// 按尺寸构造的控件
  Sized((Size) -> @ui.AnyElement)
  /// 原样放进去的内容
  Content(@ui.AnyElement)
}

///|
fn ToolbarItem::into_element(
  self : ToolbarItem,
  size : Size,
  window : @ui.Window,
) -> @ui.AnyElement {
  match self {
    Sized(build) => {
      // 给控件一个和输入框同高的槽，不同种类的控件在工具栏里对齐；带文字的控件随文字
      // 长高时槽跟着长
      let slot = h_flex()
      if window.text_scale() > 1.0 {
        slot.min_h(size.input_height()) |> ignore
      } else {
        slot.h(size.input_height()) |> ignore
      }
      slot.child(build(size)).into_any()
    }
    Content(content) => content
  }
}

///|
/// 工具栏只有三档：大号按中号算。
fn toolbar_size(size : Size) -> Size {
  match size {
    Large => Medium
    size => size
  }
}

///|
/// 工具栏里的一组控件，共享一个尺寸。组本身没有行为和样式，外面工具栏的方向键
/// 照样穿过它的控件。
pub struct ToolbarGroup {
  priv id : String
  priv mut size : Size
  priv items : Array[ToolbarItem]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn ToolbarGroup::new(id : String) -> ToolbarGroup {
  { id, size: Small, items: [], refine: None, }
}

///|
/// 加一个有尺寸的控件，用组最终的尺寸。
pub fn[C : ToolbarControl] ToolbarGroup::child(
  self : ToolbarGroup,
  control : C,
) -> ToolbarGroup {
  self.items.push(Sized(size => ToolbarControl::prepare(control, size)))
  self
}

///|
/// 加一个按最终尺寸构造的控件。
pub fn ToolbarGroup::child_with(
  self : ToolbarGroup,
  build : (Size) -> @ui.AnyElement,
) -> ToolbarGroup {
  self.items.push(Sized(build))
  self
}

///|
/// 加不跟着尺寸走的内容。
pub fn[E : @ui.IntoElement] ToolbarGroup::content(
  self : ToolbarGroup,
  content : E,
) -> ToolbarGroup {
  self.items.push(Content(content.into_any()))
  self
}

///|
pub fn ToolbarGroup::with_size(
  self : ToolbarGroup,
  size : Size,
) -> ToolbarGroup {
  self.size = toolbar_size(size)
  self
}

///|
pub fn ToolbarGroup::xsmall(self : ToolbarGroup) -> ToolbarGroup {
  self.with_size(XSmall)
}

///|
pub fn ToolbarGroup::small(self : ToolbarGroup) -> ToolbarGroup {
  self.with_size(Small)
}

///|
pub fn ToolbarGroup::refine(
  self : ToolbarGroup,
  f : (@ui.Div) -> @ui.Div,
) -> ToolbarGroup {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for ToolbarGroup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for ToolbarGroup with fn render(self, window, app) {
  let size = self.size
  let root = h_flex().id(self.id).flex_row_dir(app)
  if window.accessibility_recording() {
    root.a11y_role(Group) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  for item in self.items {
    root.child(item.into_element(size, window)) |> ignore
  }
  root.into_any()
}

///|
/// 工具栏。
///
/// ```mbt nocheck
/// Toolbar::new("doc-toolbar")
///   .child(Button::new("bold").icon(Pencil).tooltip("加粗"))
///   .content(Separator::vertical())
///   .child(Button::new("copy").icon(Copy).tooltip("复制"))
/// ```
pub struct Toolbar {
  priv id : String
  priv mut size : Size
  priv mut disabled : Bool
  priv items : Array[ToolbarItem]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建空的工具栏，小号。`id` 在窗口里要唯一，键盘焦点按它保存。
pub fn Toolbar::new(id : String) -> Toolbar {
  { id, size: Small, disabled: false, items: [], refine: None, }
}

///|
/// 关掉工具栏自己的方向键导航。里面的控件要自己禁用。
pub fn Toolbar::disabled(self : Toolbar, disabled : Bool) -> Toolbar {
  self.disabled = disabled
  self
}

///|
/// 加一个有尺寸的控件，用工具栏最终的尺寸和工具栏样式（按钮变成幽灵、紧凑）。
pub fn[C : ToolbarControl] Toolbar::child(
  self : Toolbar,
  control : C,
) -> Toolbar {
  self.items.push(Sized(size => ToolbarControl::prepare(control, size)))
  self
}

///|
/// 加一个按最终尺寸构造的控件（带下拉菜单的按钮等）。
pub fn Toolbar::child_with(
  self : Toolbar,
  build : (Size) -> @ui.AnyElement,
) -> Toolbar {
  self.items.push(Sized(build))
  self
}

///|
/// 加不跟着尺寸走的内容：分隔线、文字、弹性空白、一组控件。
pub fn[E : @ui.IntoElement] Toolbar::content(
  self : Toolbar,
  content : E,
) -> Toolbar {
  self.items.push(Content(content.into_any()))
  self
}

///|
/// 工具栏的尺寸：特小、小（默认）、中；大号按中号算。
pub fn Toolbar::with_size(self : Toolbar, size : Size) -> Toolbar {
  self.size = toolbar_size(size)
  self
}

///|
pub fn Toolbar::xsmall(self : Toolbar) -> Toolbar {
  self.with_size(XSmall)
}

///|
pub fn Toolbar::small(self : Toolbar) -> Toolbar {
  self.with_size(Small)
}

///|
pub fn Toolbar::medium(self : Toolbar) -> Toolbar {
  self.with_size(Medium)
}

///|
/// 在工具栏自己的样式之后再追加样式（背景、边框）。
pub fn Toolbar::refine(self : Toolbar, f : (@ui.Div) -> @ui.Div) -> Toolbar {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Toolbar with fn into_any(self) {
  @ui.component(self)
}

///|
/// 把焦点移到 `container` 里的下一个（上一个）可聚焦元素：沿窗口的 Tab 顺序走，
/// 越过容器外的停靠点，落在第一个容器里的；走完一圈没有别的就回到原处。
fn nav_move_focus(
  container : @ui.FocusHandle,
  forward : Bool,
  window : @ui.Window,
) -> Unit {
  let start = window.focused_id()
  for _ in 0..<2000 {
    window.focus_next(reverse=!forward)
    if window.focused_handle() is Some(handle) &&
      container.contains(handle, window) {
      return
    }
    if window.focused_id() == start {
      return
    }
  }
  if start is Some(id) {
    window.focus(id)
  }
}

///|
pub impl @ui.RenderOnce for Toolbar with fn render(self, window, app) {
  let size = self.size
  let focus = window.use_focus_handle("\{self.id}-toolbar").tab_stop(false)
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let root = h_flex()
    .id(self.id)
    .flex_row_dir(app)
    .flex_none()
    .key_context("KitToolbar")
    .track_focus(focus)
  if window.accessibility_recording() {
    root
    .a11y_role(Toolbar)
    .a11y_label(KitStrings::of(window).toolbar)
    .a11y_orientation(Horizontal)
    |> ignore
  }
  match size {
    XSmall =>
      root.min_h(rem(1.75)).p(4.0).gap(4.0).text_size(rem(0.75)) |> ignore
    Small =>
      root.min_h(rem(2.0)).p(4.0).gap(4.0).text_size(rem(0.875)) |> ignore
    _ => root.min_h(rem(3.0)).p(8.0).gap(8.0).text_size(rem(0.875)) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if !self.disabled {
    // 右方向键朝视觉上的右边：从右往左时那是上一项的方向
    root
    .on_action(select_right, (window, _) => nav_move_focus(focus, !rtl, window))
    .on_action(select_left, (window, _) => nav_move_focus(focus, rtl, window))
    |> ignore
  }
  for item in self.items {
    root.child(item.into_element(size, window)) |> ignore
  }
  root.into_any()
}
