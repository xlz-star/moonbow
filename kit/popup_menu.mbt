// 弹出菜单，移植自 gpui-kit 的 `menu/popup_menu.rs`（Apache-2.0）：菜单项
// （图标、标签、动作或回调、快捷键提示、勾选、禁用、危险项、分隔线、小标题、
// 自定义内容、链接、子菜单）、键盘导航、鼠标悬停选中、子菜单的开合和翻边、
// 过长时滚动、点外面关闭。
//
// 菜单是一个实体（`Entity[PopupMenu]`），状态（选中项、子菜单）在它自己里面。
// 下拉菜单、右键菜单、菜单栏各自负责把它画在对的地方：放进 `Positioner`，再用
// `deferred(..).with_priority(menu_layer_priority)` 画在最上层。
//
// 和 gpui-kit 的差异：
//
// - 没有无障碍树，菜单项的角色、序号、名称都不移植；
// - 没有全局的布局方向，不支持从右到左；
// - 菜单项里的链接要打开时，用 `/usr/bin/open`（或者由调用方给的函数）；
// - 子菜单挂在父菜单右侧时留 4 像素间距（gpui-kit 里是菜单的内边距算出来的
//   同一个距离），贴窗口右边放不下时换到左边，间距一样。

///|
let menu_context : String = "PopupMenu"

///|
/// 菜单层的绘制优先级：弹出框、菜单、下拉列表画在对话框（100）上面、提示（300）
/// 下面；子菜单每深一层加 1。
let menu_layer_priority : Int32 = 200

///|
/// 菜单用到的按键：菜单里的方向键、回车、Esc，菜单栏里的左右键和 Esc，以及
/// 打开右键菜单的 Shift+F10。由 `setup` 登记。
fn menu_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("enter", confirm, context=menu_context),
    @ui.KeyBinding::new("escape", cancel, context=menu_context),
    @ui.KeyBinding::new("up", select_up, context=menu_context),
    @ui.KeyBinding::new("down", select_down, context=menu_context),
    @ui.KeyBinding::new("left", select_left, context=menu_context),
    @ui.KeyBinding::new("right", select_right, context=menu_context),
    @ui.KeyBinding::new("escape", cancel, context=app_menu_bar_context),
    @ui.KeyBinding::new("left", select_left, context=app_menu_bar_context),
    @ui.KeyBinding::new("right", select_right, context=app_menu_bar_context),
    @ui.KeyBinding::new("shift-f10", show_context_menu),
  ]
}

///|
/// 菜单的构造函数：拿到一个空菜单，往里加项，再把它交回来。
pub type MenuBuilder = (PopupMenu, @ui.Window, @ui.Context[PopupMenu]) -> PopupMenu

///|
priv enum ItemKind {
  Separator
  Label(String)
  /// 标签，是否链接
  Item(String, Bool)
  Element((@ui.Window, @ui.App) -> @ui.AnyElement)
  Submenu(String, @ui.Entity[PopupMenu])
}

///|
/// 弹出菜单里的一项。
pub struct PopupMenuItem {
  priv kind : ItemKind
  priv mut icon : @icons.IconName?
  priv mut disabled : Bool
  priv mut checked : Bool
  priv mut danger : Bool
  priv mut action : @ui.Action?
  priv mut handler : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  /// 勾选项：显式调用过 `checked`（不管勾没勾）。读屏里它是带勾选状态的菜单项，
  /// 没勾的也要报“没勾选”，而不是普通的菜单项
  priv mut checkable : Bool
}

///|
fn PopupMenuItem::make(kind : ItemKind) -> PopupMenuItem {
  {
    kind,
    icon: None,
    disabled: false,
    checked: false,
    danger: false,
    action: None,
    handler: None,
    checkable: false,
  }
}

///|
/// 普通的一项。
pub fn PopupMenuItem::new(label : String) -> PopupMenuItem {
  PopupMenuItem::make(Item(label, false))
}

///|
/// 内容由 `builder` 画的一项（每次绘制都会调用）。
pub fn[E : @ui.IntoElement] PopupMenuItem::element(
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenuItem {
  PopupMenuItem::make(Element((window, app) => builder(window, app).into_any()))
}

///|
/// 打开另一个菜单的一项。
pub fn PopupMenuItem::submenu(
  label : String,
  menu : @ui.Entity[PopupMenu],
) -> PopupMenuItem {
  PopupMenuItem::make(Submenu(label, menu))
}

///|
/// 分隔线。
pub fn PopupMenuItem::separator() -> PopupMenuItem {
  PopupMenuItem::make(Separator)
}

///|
/// 不能选的小标题。
pub fn PopupMenuItem::label(label : String) -> PopupMenuItem {
  PopupMenuItem::make(Label(label))
}

///|
/// 用系统默认的程序打开网页和邮件地址的链接，别的都不打开。
fn open_url(url : String) -> Unit {
  guard url.has_prefix("https://") ||
    url.has_prefix("http://") ||
    url.has_prefix("mailto:") else {
    return
  }
  @process.open(url)
}

///|
/// 链接：选中后打开 `href`，右边画一个外链图标（见 `PopupMenu::external_link_icon`）。
/// `open` 换掉默认的打开方式（只打开 http、https、mailto）。
pub fn PopupMenuItem::link(
  label : String,
  href : String,
  open? : (String, @ui.Window, @ui.App) -> Unit,
) -> PopupMenuItem {
  PopupMenuItem::make(Item(label, true)).on_click((_, window, app) => {
    match open {
      Some(open) => open(href, window, app)
      None => open_url(href)
    }
  })
}

///|
/// 设置图标。只对普通项、自定义项、子菜单项有效。
pub fn PopupMenuItem::icon(
  self : PopupMenuItem,
  icon : @icons.IconName,
) -> PopupMenuItem {
  match self.kind {
    Item(_, _) | Element(_) | Submenu(_, _) => self.icon = Some(icon)
    _ => ()
  }
  self
}

///|
/// 设置选中后触发的动作（选中时从菜单的动作上下文发出）。只对普通项和自定义项
/// 有效。
pub fn PopupMenuItem::action(
  self : PopupMenuItem,
  action : @ui.Action,
) -> PopupMenuItem {
  match self.kind {
    Item(_, _) | Element(_) => self.action = Some(action)
    _ => ()
  }
  self
}

///|
/// 设置是否禁用。只对普通项、自定义项、子菜单项有效。
pub fn PopupMenuItem::disabled(
  self : PopupMenuItem,
  disabled : Bool,
) -> PopupMenuItem {
  match self.kind {
    Item(_, _) | Element(_) | Submenu(_, _) => self.disabled = disabled
    _ => ()
  }
  self
}

///|
/// 设置是否勾选。只对普通项和自定义项有效。
pub fn PopupMenuItem::checked(
  self : PopupMenuItem,
  checked : Bool,
) -> PopupMenuItem {
  match self.kind {
    Item(_, _) | Element(_) => {
      self.checked = checked
      self.checkable = true
    }
    _ => ()
  }
  self
}

///|
/// 标成危险操作（删除、停止、关闭）：标签、图标和选中的高亮用危险色，禁用时
/// 退回灰色。只对普通项有效。
pub fn PopupMenuItem::danger(self : PopupMenuItem) -> PopupMenuItem {
  if self.kind is Item(_, _) {
    self.danger = true
  }
  self
}

///|
/// 设置点击回调；有回调时不再发出动作。只对普通项和自定义项有效。
pub fn PopupMenuItem::on_click(
  self : PopupMenuItem,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> PopupMenuItem {
  match self.kind {
    Item(_, _) | Element(_) => self.handler = Some(handler)
    _ => ()
  }
  self
}

///|
fn PopupMenuItem::is_clickable(self : PopupMenuItem) -> Bool {
  match self.kind {
    Item(_, _) | Element(_) | Submenu(_, _) => !self.disabled
    _ => false
  }
}

///|
fn PopupMenuItem::is_separator(self : PopupMenuItem) -> Bool {
  self.kind is Separator
}

///|
fn PopupMenuItem::is_submenu(self : PopupMenuItem) -> Bool {
  self.kind is Submenu(_, _)
}

///|
fn PopupMenuItem::has_left_icon(
  self : PopupMenuItem,
  check_side : MenuCheckSide,
) -> Bool {
  match self.kind {
    Item(_, _) | Element(_) =>
      self.icon is Some(_) || (check_side.is_left() && self.checked)
    Submenu(_, _) => self.icon is Some(_)
    _ => false
  }
}

///|
fn PopupMenuItem::is_checked(self : PopupMenuItem) -> Bool {
  match self.kind {
    Item(_, _) | Element(_) => self.checked
    _ => false
  }
}

///|
/// 打开菜单后，要等菜单项量出尺寸，才能把选中的那项滚到可见位置，最多等这么多帧。
let scroll_to_checked_frames : Int32 = 4

///|
/// 弹出菜单：一个实体，持有菜单项和选中状态。
pub struct PopupMenu {
  priv focus_handle : @ui.FocusHandle
  priv menu_items : Array[PopupMenuItem]
  /// 动作发给谁：选中某项时先把焦点交给它，再从它分发动作
  priv mut action_context : @ui.FocusHandle?
  /// 关闭菜单时把焦点还给它；和动作上下文不同，动作仍然从菜单自己的焦点路径
  /// （经过触发元素的祖先）冒泡
  priv mut previous_focus : Int32?
  /// 触发元素的分发节点上的一个句柄，快捷键提示按它所在的按键上下文解析：
  /// 菜单第一次画出来时，菜单自己的元素还不在上一帧的元素树里
  priv mut trigger_focus : @ui.FocusHandle?
  priv mut selected_index : Int32?
  priv mut min_width : Float?
  priv mut max_width : Float?
  priv mut max_height : Float?
  /// 上一次预绘制时的范围
  priv mut bounds : @scene.Bounds
  /// 各项上一次预绘制时的范围，不画的项（末尾的分隔线）保持上次的值
  priv item_bounds : Array[@scene.Bounds]
  priv mut size : Size
  priv mut check_side : MenuCheckSide
  priv mut parent_menu : @ui.WeakEntity[PopupMenu]?
  priv mut scrollable : Bool
  /// 还剩几帧可以把选中的项滚到最前，用完就不再动用户滚的位置
  priv mut scroll_to_checked_frames : Int32
  priv mut external_link_icon : Bool
  priv scroll_handle : @ui.ScrollHandle
  /// 子菜单挂在哪个角（每次绘制前更新）
  priv mut submenu_anchor : @ui.Anchor
  /// 本层菜单的绘制优先级：顶层菜单用 `menu_layer_priority`，子菜单每层加 1，
  /// 越深的层越在上面
  priv mut priority : Int32
  /// 选中项是鼠标选的（而不是键盘）：只有这时鼠标离开才取消选中，键盘移动
  /// 选中项以后，鼠标停着的那一项不会再改动它
  priv mut pointer_selected : Bool
  priv dismiss_listeners : Array[(@ui.Window, @ui.App) -> Unit]
  /// 顶层菜单按左右键没人处理时（没有子菜单可开合）交给它：菜单栏用它切换菜单
  priv mut edge_handler : ((Bool, @ui.Window, @ui.App) -> Unit)?
  /// 点在菜单外面的这个位置时，除了关闭菜单还要把这次按下交给下面的元素：菜单栏
  /// 用它让触屏点别的菜单名时直接换过去
  priv mut press_through : ((@ui.Point, @ui.App) -> Bool)?
}

///|
fn zero_bounds() -> @scene.Bounds {
  @scene.Bounds::new(0.0, 0.0, 0.0, 0.0)
}

///|
/// 新建一个空菜单。要显示的话放进实体：用 `PopupMenu::build`。
pub fn PopupMenu::new(app : @ui.App) -> PopupMenu {
  {
    focus_handle: app.focus_handle(),
    menu_items: [],
    action_context: None,
    previous_focus: None,
    trigger_focus: None,
    selected_index: None,
    min_width: None,
    max_width: None,
    max_height: None,
    bounds: zero_bounds(),
    item_bounds: [],
    size: Medium,
    check_side: Left,
    parent_menu: None,
    scrollable: false,
    scroll_to_checked_frames,
    external_link_icon: true,
    scroll_handle: @ui.ScrollHandle::new(),
    submenu_anchor: TopLeft,
    priority: menu_layer_priority,
    pointer_selected: false,
    dismiss_listeners: [],
    edge_handler: None,
    press_through: None,
  }
}

///|
/// 建一个菜单实体：`f` 收到一个空菜单，往里加项再交回来。
pub fn PopupMenu::build(
  window : @ui.Window,
  app : @ui.App,
  f : MenuBuilder,
) -> @ui.Entity[PopupMenu] {
  app.new_entity(cx => f(PopupMenu::new(app), window, cx))
}

///|
/// 菜单自己的焦点句柄：打开菜单时把焦点交给它，按键才进得了菜单。
pub fn PopupMenu::focus_handle(self : PopupMenu) -> @ui.FocusHandle {
  self.focus_handle
}

///|
/// 动作发给谁：选中某项时先把焦点交给这个句柄，再从它分发动作，关闭菜单时
/// 焦点也回到它。子菜单没给的话用最近的上一级给的。
pub fn PopupMenu::action_context(
  self : PopupMenu,
  handle : @ui.FocusHandle,
) -> PopupMenu {
  self.action_context = Some(handle)
  self
}

///|
/// 触发元素分发节点上的句柄：快捷键提示按它所在的按键上下文解析，不改变焦点，
/// 也不改变动作发给谁。没有设过的子菜单沿用上一级的。下拉菜单、右键菜单、
/// 菜单栏会自己设置；自己管理菜单的显示时才需要它。
pub fn PopupMenu::trigger_focus(
  self : PopupMenu,
  handle : @ui.FocusHandle,
) -> PopupMenu {
  self.trigger_focus = Some(handle)
  self
}

///|
/// 同 `action_context`，连同所有子菜单；`None` 表示不设（沿用上一级的）。
fn PopupMenu::set_action_context(
  self : PopupMenu,
  handle : @ui.FocusHandle?,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.action_context = handle
  for item in self.menu_items {
    if item.kind is Submenu(_, menu) {
      menu.update(cx.app(), (menu, cx) => menu.set_action_context(handle, cx))
    }
  }
}

///|
/// 关闭菜单时把焦点还给谁，不改变动作发给谁；连同所有子菜单。
fn PopupMenu::set_previous_focus(
  self : PopupMenu,
  focus : Int32?,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.previous_focus = focus
  for item in self.menu_items {
    if item.kind is Submenu(_, menu) {
      menu.update(cx.app(), (menu, cx) => menu.set_previous_focus(focus, cx))
    }
  }
}

///|
/// 触发元素分发节点上的句柄：快捷键提示按它所在的按键上下文解析，不改变焦点，
/// 也不改变动作发给谁；连同所有子菜单。
fn PopupMenu::set_trigger_focus(
  self : PopupMenu,
  handle : @ui.FocusHandle?,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.trigger_focus = handle
  for item in self.menu_items {
    if item.kind is Submenu(_, menu) {
      menu.update(cx.app(), (menu, cx) => menu.set_trigger_focus(handle, cx))
    }
  }
}

///|
/// 菜单关闭时（点外面、Esc、选了某项、点菜单栏的别处）调用，参数是关闭它的窗口。
/// 子菜单关闭时整条父菜单链一起关，每层都会调用自己的。
pub fn PopupMenu::on_dismiss(
  self : PopupMenu,
  listener : (@ui.Window, @ui.App) -> Unit,
) -> PopupMenu {
  self.dismiss_listeners.push(listener)
  self
}

///|
/// 菜单最小宽度，默认 8rem。
pub fn PopupMenu::min_w(self : PopupMenu, width : Float) -> PopupMenu {
  self.min_width = Some(width)
  self
}

///|
/// 菜单最大宽度，默认 31.25rem（16 像素的 rem 下是 500 像素）。
pub fn PopupMenu::max_w(self : PopupMenu, width : Float) -> PopupMenu {
  self.max_width = Some(width)
  self
}

///|
/// 菜单最大高度（要同时 `scrollable`），默认窗口高度的一半，不超过 28.125rem。
pub fn PopupMenu::max_h(self : PopupMenu, height : Float) -> PopupMenu {
  self.max_height = Some(height)
  self
}

///|
/// 超过最大高度时竖向滚动。从应用菜单建的菜单项多于 20 个时自动打开。
pub fn PopupMenu::scrollable(self : PopupMenu, scrollable : Bool) -> PopupMenu {
  self.scrollable = scrollable
  self
}

///|
/// 勾选标记画在哪一边，默认左边。
pub fn PopupMenu::check_side(
  self : PopupMenu,
  side : MenuCheckSide,
) -> PopupMenu {
  self.check_side = side
  self
}

///|
/// 链接项右边是否画外链图标，默认画。
pub fn PopupMenu::external_link_icon(
  self : PopupMenu,
  visible : Bool,
) -> PopupMenu {
  self.external_link_icon = visible
  self
}

///|
/// 菜单的尺寸：`Small` 的菜单项矮一些、圆角小一半，其余同默认。
pub fn PopupMenu::with_size(self : PopupMenu, size : Size) -> PopupMenu {
  self.size = size
  self
}

///|
pub fn PopupMenu::small(self : PopupMenu) -> PopupMenu {
  self.with_size(Small)
}

///|
/// 加一项动作。
pub fn PopupMenu::menu(
  self : PopupMenu,
  label : String,
  action : @ui.Action,
) -> PopupMenu {
  self.menu_with_disabled(label, action, false)
}

///|
/// 加一项动作，按“可用”设置。
pub fn PopupMenu::menu_with_enable(
  self : PopupMenu,
  label : String,
  action : @ui.Action,
  enable : Bool,
) -> PopupMenu {
  self.add_menu_item(label, None, action, !enable, false)
}

///|
/// 加一项动作，按“禁用”设置。
pub fn PopupMenu::menu_with_disabled(
  self : PopupMenu,
  label : String,
  action : @ui.Action,
  disabled : Bool,
) -> PopupMenu {
  self.add_menu_item(label, None, action, disabled, false)
}

///|
/// 加一个小标题。
pub fn PopupMenu::label(self : PopupMenu, label : String) -> PopupMenu {
  self.menu_items.push(PopupMenuItem::label(label))
  self
}

///|
/// 加一个链接。
pub fn PopupMenu::link(
  self : PopupMenu,
  label : String,
  href : String,
) -> PopupMenu {
  self.link_with_disabled(label, href, false)
}

///|
pub fn PopupMenu::link_with_disabled(
  self : PopupMenu,
  label : String,
  href : String,
  disabled : Bool,
) -> PopupMenu {
  self.menu_items.push(PopupMenuItem::link(label, href).disabled(disabled))
  self
}

///|
pub fn PopupMenu::link_with_icon(
  self : PopupMenu,
  label : String,
  icon : @icons.IconName,
  href : String,
) -> PopupMenu {
  self.link_with_icon_and_disabled(label, icon, href, false)
}

///|
pub fn PopupMenu::link_with_icon_and_disabled(
  self : PopupMenu,
  label : String,
  icon : @icons.IconName,
  href : String,
  disabled : Bool,
) -> PopupMenu {
  self.menu_items.push(
    PopupMenuItem::link(label, href).icon(icon).disabled(disabled),
  )
  self
}

///|
/// 加一项带图标的动作。
pub fn PopupMenu::menu_with_icon(
  self : PopupMenu,
  label : String,
  icon : @icons.IconName,
  action : @ui.Action,
) -> PopupMenu {
  self.menu_with_icon_and_disabled(label, icon, action, false)
}

///|
pub fn PopupMenu::menu_with_icon_and_disabled(
  self : PopupMenu,
  label : String,
  icon : @icons.IconName,
  action : @ui.Action,
  disabled : Bool,
) -> PopupMenu {
  self.add_menu_item(label, Some(icon), action, disabled, false)
}

///|
/// 加一项带勾选标记的动作：勾选的项画一个对号。
pub fn PopupMenu::menu_with_check(
  self : PopupMenu,
  label : String,
  checked : Bool,
  action : @ui.Action,
) -> PopupMenu {
  self.menu_with_check_and_disabled(label, checked, action, false)
}

///|
pub fn PopupMenu::menu_with_check_and_disabled(
  self : PopupMenu,
  label : String,
  checked : Bool,
  action : @ui.Action,
  disabled : Bool,
) -> PopupMenu {
  self.add_menu_item(label, None, action, disabled, checked)
}

///|
/// 加一项自定义内容的动作。
pub fn[E : @ui.IntoElement] PopupMenu::menu_element(
  self : PopupMenu,
  action : @ui.Action,
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenu {
  self.menu_element_with_check(false, action, builder)
}

///|
pub fn[E : @ui.IntoElement] PopupMenu::menu_element_with_disabled(
  self : PopupMenu,
  action : @ui.Action,
  disabled : Bool,
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenu {
  self.menu_element_with_check_and_disabled(false, action, disabled, builder)
}

///|
pub fn[E : @ui.IntoElement] PopupMenu::menu_element_with_icon(
  self : PopupMenu,
  icon : @icons.IconName,
  action : @ui.Action,
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenu {
  self.menu_element_with_icon_and_disabled(icon, action, false, builder)
}

///|
pub fn[E : @ui.IntoElement] PopupMenu::menu_element_with_check(
  self : PopupMenu,
  checked : Bool,
  action : @ui.Action,
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenu {
  self.menu_element_with_check_and_disabled(checked, action, false, builder)
}

///|
pub fn[E : @ui.IntoElement] PopupMenu::menu_element_with_icon_and_disabled(
  self : PopupMenu,
  icon : @icons.IconName,
  action : @ui.Action,
  disabled : Bool,
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenu {
  self.menu_items.push(
    PopupMenuItem::element(builder).action(action).icon(icon).disabled(disabled),
  )
  self
}

///|
pub fn[E : @ui.IntoElement] PopupMenu::menu_element_with_check_and_disabled(
  self : PopupMenu,
  checked : Bool,
  action : @ui.Action,
  disabled : Bool,
  builder : (@ui.Window, @ui.App) -> E,
) -> PopupMenu {
  self.menu_items.push(
    PopupMenuItem::element(builder)
    .action(action)
    .checked(checked)
    .disabled(disabled),
  )
  self
}

///|
/// 加分隔线。开头、连着的第二条不加；末尾的分隔线不画。
pub fn PopupMenu::separator(self : PopupMenu) -> PopupMenu {
  if self.menu_items.is_empty() {
    return self
  }
  if self.menu_items[self.menu_items.length() - 1].is_separator() {
    return self
  }
  self.menu_items.push(PopupMenuItem::separator())
  self
}

///|
/// 加一个子菜单：`f` 构造子菜单的内容。`cx` 是正在构造的这个菜单的上下文。
pub fn PopupMenu::submenu(
  self : PopupMenu,
  label : String,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
  f : MenuBuilder,
) -> PopupMenu {
  self.submenu_with_icon(None, label, window, cx, f)
}

///|
pub fn PopupMenu::submenu_with_icon(
  self : PopupMenu,
  icon : @icons.IconName?,
  label : String,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
  f : MenuBuilder,
) -> PopupMenu {
  let submenu = PopupMenu::build(window, cx.app(), f)
  let parent = cx.weak_entity()
  let priority = self.priority + 1
  submenu.update(cx.app(), (view, _) => {
    view.parent_menu = Some(parent)
    view.priority = priority
  })
  let item = PopupMenuItem::submenu(label, submenu)
  if icon is Some(icon) {
    item.icon(icon) |> ignore
  }
  self.menu_items.push(item)
  self
}

///|
/// 加一个现成的菜单项。
pub fn PopupMenu::item(self : PopupMenu, item : PopupMenuItem) -> PopupMenu {
  self.menu_items.push(item)
  self
}

///|
fn PopupMenu::add_menu_item(
  self : PopupMenu,
  label : String,
  icon : @icons.IconName?,
  action : @ui.Action,
  disabled : Bool,
  checked : Bool,
) -> PopupMenu {
  let item = PopupMenuItem::new(label)
    .disabled(disabled)
    .checked(checked)
    .action(action)
  if icon is Some(icon) {
    item.icon(icon) |> ignore
  }
  self.menu_items.push(item)
  self
}

///|
/// 清掉所有菜单项，让 `f` 重新构造，菜单本身（焦点、父菜单、层级）不变。内容
/// 晚些才到的菜单用它：先显示“加载中”，数据到了再换成真正的菜单项。`f` 要把收到
/// 的菜单交回来。
pub fn PopupMenu::rebuild(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
  f : MenuBuilder,
) -> Unit {
  self.menu_items.clear()
  self.selected_index = None
  f(self, window, cx) |> ignore
  cx.notify()
}

///|
/// 应用菜单（`OwnedMenuItem`）的菜单项：动作项、分隔线、子菜单。项数多于 20
/// 时自动变成可滚动。
pub fn PopupMenu::with_menu_items(
  self : PopupMenu,
  items : Array[OwnedMenuItem],
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> PopupMenu {
  for item in items {
    match item {
      // 应用菜单的每一项都有勾选状态，没勾选的不能当作“可勾选的选项”
      Action(name~, action~, checked~, disabled~) => {
        let entry = PopupMenuItem::new(name)
          .action(action)
          .disabled(disabled)
          .checked(checked)
        // 应用菜单的每一项都有勾选状态，没勾选的不是“可勾选的选项”
        entry.checkable = checked
        self.menu_items.push(entry)
      }
      Separator => self.separator() |> ignore
      Submenu(submenu) =>
        self.submenu(submenu.name, window, cx, (menu, window, cx) => {
          menu.with_menu_items(submenu.items, window, cx)
        })
        |> ignore
    }
  }
  if self.menu_items.length() > 20 {
    self.scrollable = true
  }
  self
}

///|
/// 选中的是不是一个可打开的子菜单。
pub fn PopupMenu::active_submenu(self : PopupMenu) -> @ui.Entity[PopupMenu]? {
  guard self.selected_index is Some(ix) && ix < self.menu_items.length() else {
    return None
  }
  let item = self.menu_items[ix]
  match item.kind {
    Submenu(_, menu) if !item.disabled => Some(menu)
    _ => None
  }
}

///|
pub fn PopupMenu::is_empty(self : PopupMenu) -> Bool {
  self.menu_items.is_empty()
}

///|
/// 菜单项的个数（含分隔线和小标题）。
pub fn PopupMenu::length(self : PopupMenu) -> Int32 {
  self.menu_items.length()
}

///|
/// 有没有能选的项：分隔线、小标题、禁用的项都选不了。
pub fn PopupMenu::has_enabled_items(self : PopupMenu) -> Bool {
  self.menu_items.iter().any(item => item.is_clickable())
}

///|
/// 当前选中的项（鼠标悬停或键盘移到的那项）。
pub fn PopupMenu::selected_index(self : PopupMenu) -> Int32? {
  self.selected_index
}

///|
/// 菜单上一次画出来的范围；还没画过时宽高为 0。
pub fn PopupMenu::bounds(self : PopupMenu) -> @scene.Bounds {
  self.bounds
}

///|
/// 第 `ix` 项上一次画出来的范围。
pub fn PopupMenu::item_bounds(self : PopupMenu, ix : Int32) -> @scene.Bounds? {
  if ix >= 0 && ix < self.item_bounds.length() {
    Some(self.item_bounds[ix])
  } else {
    None
  }
}

///|
/// 竖向滚动的位置（内容往上滚过的距离）。
pub fn PopupMenu::scroll_offset(self : PopupMenu) -> Float {
  self.scroll_handle.offset()
}

///|
fn PopupMenu::first_clickable(self : PopupMenu) -> Int32? {
  for i, item in self.menu_items {
    if item.is_clickable() {
      return Some(i)
    }
  }
  None
}

///|
fn PopupMenu::last_clickable(self : PopupMenu) -> Int32? {
  for i = self.menu_items.length() - 1; i >= 0; i = i - 1 {
    if self.menu_items[i].is_clickable() {
      return Some(i)
    }
  }
  None
}

///|
fn PopupMenu::resolved_action_context(
  self : PopupMenu,
  app : @ui.App,
) -> @ui.FocusHandle? {
  match self.action_context {
    Some(handle) => Some(handle)
    None =>
      match self.parent_menu {
        Some(parent) =>
          match parent.upgrade() {
            Some(parent) => parent.read(app).resolved_action_context(app)
            None => None
          }
        None => None
      }
  }
}

///|
/// 动作发给的焦点编号：自己的动作上下文，没有时用最近的上一级的。
fn PopupMenu::resolved_action_target(self : PopupMenu, app : @ui.App) -> Int32? {
  if self.action_context is Some(handle) {
    return Some(handle.id())
  }
  match self.parent_menu {
    Some(parent) =>
      match parent.upgrade() {
        Some(parent) => parent.read(app).resolved_action_target(app)
        None => None
      }
    None => None
  }
}

///|
/// 给选中某项就会触发的动作找快捷键提示。按几个焦点位置依次找，第一个有结果的
/// 算：动作上下文、菜单打开时的触发元素、菜单自己（画过以后）；都没有时找
/// 不带上下文的全局绑定。
///
/// 按的是上一次画出来的元素树（和 gpui 一样，绘制过程中读到的也是上一帧的），
/// 所以菜单第一次画出来时，动作上下文和触发元素在里面，菜单自己还不在。
pub fn PopupMenu::shortcut_for(
  self : PopupMenu,
  action : @ui.Action,
  window : @ui.Window,
  app : @ui.App,
) -> String? {
  let handles : Array[@ui.FocusHandle] = []
  if self.resolved_action_context(app) is Some(handle) {
    handles.push(handle)
  }
  if self.trigger_focus is Some(handle) {
    handles.push(handle)
  }
  handles.push(self.focus_handle)
  for handle in handles {
    if window.binding_for_action_in(action, handle) is Some(binding) {
      return Some(Kbd::format(binding.keystroke))
    }
  }
  match app.binding_for_action_in_context(action, None) {
    Some(binding) => Some(Kbd::format(binding.keystroke))
    None => None
  }
}

///|
fn PopupMenu::set_selected_index(
  self : PopupMenu,
  ix : Int32,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  if self.selected_index != Some(ix) {
    self.selected_index = Some(ix)
    self.scroll_to_item(ix)
    cx.notify()
  }
}

///|
/// 把第 `ix` 项滚进可见范围（按它上一次画出来的位置算）。
fn PopupMenu::scroll_to_item(self : PopupMenu, ix : Int32) -> Unit {
  guard self.scrollable && ix >= 0 && ix < self.item_bounds.length() else {
    return
  }
  let item = self.item_bounds[ix]
  let view = self.bounds
  guard item.height > 0.0 && view.height > 0.0 else { return }
  let top = view.y + 4.0
  let bottom = view.bottom() - 4.0
  if item.y < top {
    self.scroll_handle.scroll_by(item.y - top)
  } else if item.bottom() > bottom {
    self.scroll_handle.scroll_by(item.bottom() - bottom)
  }
}

///|
/// 可滚动的菜单打开时滚一次，让勾选的那项排在最前面，像原生的选择器那样停在
/// 当前值上。偏移取第一项到勾选项的距离，都是同一帧量出来的，不受菜单被挪到
/// 哪儿的影响。各项在第一次预绘制时才量出尺寸，所以最多再要几帧（见
/// `scroll_to_checked_frames`）。
fn PopupMenu::scroll_to_checked_item(
  self : PopupMenu,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  guard self.scrollable && self.scroll_to_checked_frames > 0 else { return }
  let mut checked : Int32? = None
  for i, item in self.menu_items {
    if item.is_checked() {
      checked = Some(i)
      break
    }
  }
  guard checked is Some(ix) && ix > 0 else {
    self.scroll_to_checked_frames = 0
    return
  }
  if ix < self.item_bounds.length() &&
    self.item_bounds[0].height > 0.0 &&
    self.item_bounds[ix].height > 0.0 {
    self.scroll_to_checked_frames = 0
    self.scroll_handle.scroll_to(self.item_bounds[ix].y - self.item_bounds[0].y)
  } else {
    self.scroll_to_checked_frames -= 1
    cx.notify()
  }
}

///|
fn PopupMenu::select_up(self : PopupMenu, cx : @ui.Context[PopupMenu]) -> Unit {
  self.pointer_selected = false
  let ix = self.selected_index.unwrap_or(0)
  for i = ix - 1; i >= 0; i = i - 1 {
    if self.menu_items[i].is_clickable() {
      self.set_selected_index(i, cx)
      return
    }
  }
  if self.last_clickable() is Some(last) {
    self.set_selected_index(last, cx)
  }
}

///|
fn PopupMenu::select_down(
  self : PopupMenu,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.pointer_selected = false
  if self.selected_index is Some(ix) {
    for i = ix + 1; i < self.menu_items.length(); i = i + 1 {
      if self.menu_items[i].is_clickable() {
        self.set_selected_index(i, cx)
        return
      }
    }
  }
  if self.first_clickable() is Some(first) {
    self.set_selected_index(first, cx)
  }
}

///|
/// 子菜单画在右边时右键打开、左键关闭；画在左边时反过来。
fn PopupMenu::opens_left(self : PopupMenu) -> Bool {
  self.submenu_anchor is (TopRight | BottomRight)
}

///|
fn PopupMenu::select_left(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.pointer_selected = false
  let handled = if self.opens_left() {
    self.select_submenu(window, cx)
  } else {
    self.unselect_submenu(cx)
  }
  if self.parent_opens_left(cx.app()) == false {
    self.focus_parent_menu(window, cx)
  }
  if handled {
    return
  }
  // 顶层菜单没人处理时交给菜单栏
  if self.parent_menu is None && self.edge_handler is Some(handler) {
    handler(true, window, cx.app())
  }
}

///|
fn PopupMenu::select_right(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.pointer_selected = false
  let handled = if self.opens_left() {
    self.unselect_submenu(cx)
  } else {
    self.select_submenu(window, cx)
  }
  if self.parent_opens_left(cx.app()) {
    self.focus_parent_menu(window, cx)
  }
  if handled {
    return
  }
  if self.parent_menu is None && self.edge_handler is Some(handler) {
    handler(false, window, cx.app())
  }
}

///|
/// 把焦点交给选中的子菜单，并选中它的第一项。
fn PopupMenu::select_submenu(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Bool {
  guard self.active_submenu() is Some(submenu) else { return false }
  submenu.update(cx.app(), (view, cx) => {
    view.pointer_selected = false
    if view.first_clickable() is Some(first) {
      view.set_selected_index(first, cx)
    } else {
      view.selected_index = None
      cx.notify()
    }
    view.focus_handle.focus(window)
  })
  cx.notify()
  true
}

///|
/// 子菜单取消选中（焦点还在这一级）。
fn PopupMenu::unselect_submenu(
  self : PopupMenu,
  cx : @ui.Context[PopupMenu],
) -> Bool {
  guard self.active_submenu() is Some(submenu) else { return false }
  submenu.update(cx.app(), (view, cx) => {
    view.selected_index = None
    cx.notify()
  })
  true
}

///|
/// 焦点回到父菜单，自己的选中取消。
fn PopupMenu::focus_parent_menu(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  guard self.parent_menu is Some(parent) else { return }
  guard parent.upgrade() is Some(parent) else { return }
  self.selected_index = None
  cx.notify()
  parent.update(cx.app(), (view, cx) => {
    view.focus_handle.focus(window)
    cx.notify()
  })
}

///|
/// 父菜单的子菜单是不是开在左边；没有父菜单时为否。
fn PopupMenu::parent_opens_left(self : PopupMenu, app : @ui.App) -> Bool {
  guard self.parent_menu is Some(parent) else { return false }
  guard parent.upgrade() is Some(parent) else { return false }
  parent.read(app).opens_left()
}

///|
fn PopupMenu::confirm(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  // 键盘触发的点击没有位置
  self.activate(
    { position: { x: 0.0, y: 0.0, }, modifiers: window.modifiers(), },
    window,
    cx,
  )
}

///|
fn PopupMenu::on_item_click(
  self : PopupMenu,
  ix : Int32,
  event : @ui.ClickEvent,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  window.stop_propagation()
  self.selected_index = Some(ix)
  self.activate(event, window, cx)
}

///|
/// 选中项的处理：有回调调回调，没有就发动作；然后关闭菜单。子菜单项只是打开它。
fn PopupMenu::activate(
  self : PopupMenu,
  event : @ui.ClickEvent,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  guard self.selected_index is Some(index) &&
    index < self.menu_items.length() &&
    self.menu_items[index].is_clickable() else {
    return
  }
  let item = self.menu_items[index]
  match item.kind {
    Item(_, _) | Element(_) => {
      if item.handler is Some(handler) {
        handler(event, window, cx.app())
      } else if item.action is Some(action) {
        self.dispatch_confirm_action(action, window, cx)
      }
      self.dismiss(window, cx)
    }
    Submenu(_, _) => self.select_submenu(window, cx) |> ignore
    _ => ()
  }
}

///|
/// 发出选中项的动作：先把焦点交给动作上下文（有的话），再从当前焦点往外分发。
/// 没有动作上下文时从菜单自己的焦点路径分发，经过触发元素的祖先。
fn PopupMenu::dispatch_confirm_action(
  self : PopupMenu,
  action : @ui.Action,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  if self.resolved_action_target(cx.app()) is Some(id) {
    window.focus(id)
  }
  window.dispatch_action(action) |> ignore
}

///|
/// 关闭菜单和整条父菜单链（和 macOS 一样，子菜单随父菜单一起关）。
fn PopupMenu::dismiss(
  self : PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  self.selected_index = None
  // 焦点回到打开菜单之前的位置；菜单项的回调已经把焦点挪去别处的话
  //（比如打开了对话框，聚焦到里面的输入框），不能再抢回来
  let focus_moved_away = window.focused_id() is Some(_) &&
    !self.focus_handle.contains_focused(window)
  if !focus_moved_away {
    let target = match self.previous_focus {
      Some(id) => Some(id)
      None => self.resolved_action_target(cx.app())
    }
    match target {
      Some(id) => window.focus(id)
      // 打开之前没有焦点，现在也不该有：留着焦点在已经消失的菜单上，之后的按键
      // 和 Tab 都从一个不存在的位置出发
      None => if window.focused_id() is Some(_) { window.blur() }
    }
  }
  cx.notify()
  for listener in self.dismiss_listeners.copy() {
    listener(window, cx.app())
  }
  if self.parent_menu is Some(parent) && parent.upgrade() is Some(parent) {
    parent.update(cx.app(), (view, cx) => view.dismiss(window, cx))
  }
}

///|
/// 点到菜单外面。点在父菜单里，或者自己有展开着的子菜单（点击可能落在子菜单
/// 里，让子菜单自己处理）时不关闭，否则子菜单项的点击会因为菜单先关了而丢失。
fn PopupMenu::handle_dismiss(
  self : PopupMenu,
  position : @ui.Point,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  if self.parent_menu is Some(parent) && parent.upgrade() is Some(parent) {
    if parent.read(cx.app()).bounds.contains(position.x, position.y) {
      return
    }
  }
  if self.active_submenu() is Some(_) {
    return
  }
  // 常驻在页面里的菜单没有登记关闭，点外面关不掉它：吞掉的话整页都点不动。子菜单能收起
  let closes = self.parent_menu is Some(_) || !self.dismiss_listeners.is_empty()
  let consume = closes && !self.presses_through(position, cx.app())
  self.dismiss(window, cx)
  if consume {
    consume_touch_dismiss(window)
  }
}

///|
/// 按顶层菜单的 `press_through` 判断。
fn PopupMenu::presses_through(
  self : PopupMenu,
  position : @ui.Point,
  app : @ui.App,
) -> Bool {
  if self.parent_menu is Some(parent) && parent.upgrade() is Some(parent) {
    return parent.read(app).presses_through(position, app)
  }
  self.press_through is Some(f) && f(position, app)
}

///|
/// 鼠标在菜单项上移动。移进去：选中它（正在往子菜单里走的话，把键盘焦点
/// 收回来）；移出去：取消选中，子菜单项除外（它要保持展开，鼠标才能走进子菜单），
/// 选中项是键盘选的也不动。
fn PopupMenu::on_item_hover(
  self : PopupMenu,
  ix : Int32,
  hovered : Bool,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> Unit {
  guard ix < self.menu_items.length() else { return }
  if hovered {
    if self.selected_index != Some(ix) &&
      self.active_submenu() is Some(submenu) &&
      submenu.read(cx.app()).focus_handle.contains_focused(window) {
      self.focus_handle.focus(window)
    }
    self.selected_index = Some(ix)
    self.pointer_selected = true
  } else if !self.menu_items[ix].is_submenu() &&
    self.selected_index == Some(ix) &&
    self.pointer_selected {
    self.selected_index = None
  }
  cx.notify()
}

///|
/// 计算子菜单挂在哪个角：默认开在右边，右边放不下（加上间距和窗口边距）时开在
/// 左边；菜单已经伸出窗口底部时往上对齐。子菜单的宽度取它上一次画出来的，
/// 还没画过时用本菜单的宽度。弹层能超出窗口（`App::set_popup_windows`）时，窗口里两边都
/// 放不下，或者菜单自己已经在窗口外面，就按屏幕的可用区域算。
fn PopupMenu::update_submenu_anchor(
  self : PopupMenu,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let bounds = self.bounds
  let mut submenu_width = bounds.width
  if self.selected_index is Some(ix) && ix < self.menu_items.length() {
    if self.menu_items[ix].kind is Submenu(_, menu) {
      let width = menu.read(app).bounds.width
      if width > 0.0 {
        submenu_width = width
      }
    }
  }
  let (viewport_width, viewport_height) = window.viewport_size()
  let viewport = @scene.Bounds::new(0.0, 0.0, viewport_width, viewport_height)
  let room = submenu_gap + submenu_width + submenu_gap
  let fits_left = (area : @scene.Bounds) => bounds.x - room >= area.x
  let fits_right = (area : @scene.Bounds) => {
    bounds.right() + room <= area.right()
  }
  let inside = bounds.x >= 0.0 &&
    bounds.y >= 0.0 &&
    bounds.right() <= viewport_width &&
    bounds.bottom() <= viewport_height
  let area = if inside && (fits_left(viewport) || fits_right(viewport)) {
    viewport
  } else {
    window.overlay_area(bounds)
  }
  // 子菜单开在终点边：从左往右时在右边，从右往左时在左边；只有那一边放不下
  // （加上间距和窗口边距）时才换到另一边
  let open_left = if @ui.LayoutDirection::global(app).is_rtl() {
    fits_left(area)
  } else {
    !fits_right(area)
  }
  let anchor : @ui.Anchor = if open_left { TopRight } else { TopLeft }
  self.submenu_anchor = if bounds.bottom() > area.bottom() {
    anchor.other_side_along(Vertical)
  } else {
    anchor
  }
}

///|
/// 子菜单项右端（从右往左时是左端）的箭头：指向子菜单展开的那一边。
fn menu_chevron(app : @ui.App) -> @icons.IconName {
  if @ui.LayoutDirection::global(app).is_rtl() {
    ChevronLeft
  } else {
    ChevronRight
  }
}

///|
/// 子菜单和父菜单之间的距离，也是子菜单和窗口边缘最少留的距离。
let submenu_gap : Float = 4.0

///|
priv struct RenderOptions {
  has_left_icon : Bool
  check_side : MenuCheckSide
  radius : Float
}

///|
/// 危险项的文字和图标颜色：禁用时退回灰色。
fn danger_text_color(danger : Bool, disabled : Bool) -> @scene.Rgba? {
  guard danger else { return None }
  let theme = Theme::global()
  if disabled {
    Some(theme.colors.muted_foreground)
  } else {
    Some(theme.colors.danger)
  }
}

///|
/// 菜单里图标的边长。
fn menu_icon_size() -> Float {
  Size::XSmall.icon_size()
}

///|
fn menu_icon(name : @icons.IconName, color : @scene.Rgba?) -> @ui.AnyElement {
  let icon = @icons.icon(name).size(menu_icon_size()).decorative()
  match color {
    Some(color) => icon.text_color(color).into_any()
    None => icon.into_any()
  }
}

///|
/// 左边的图标栏：有图标画图标；否则勾选的项画对号（勾选标记在左边时）；都没有
/// 就留一个同样大的空位，让同一个菜单里的标签对齐。菜单里没有任何项要图标时
/// 整栏都不要。
fn menu_icon_slot(
  has_icon : Bool,
  checked : Bool,
  icon : @icons.IconName?,
  color : @scene.Rgba?,
) -> @ui.AnyElement? {
  guard has_icon else { return None }
  match icon {
    Some(name) => Some(menu_icon(name, color))
    None =>
      if checked {
        Some(menu_icon(Check, None))
      } else {
        Some(@ui.div().size(menu_icon_size()).flex_none().into_any())
      }
  }
}

///|
/// 快捷键提示：Kbd 的文字样式，没有底色和内边距。
fn menu_shortcut(text : String) -> @ui.AnyElement {
  let theme = Theme::global()
  h_flex()
  .flex_none()
  .justify_center()
  .text_color(theme.colors.muted_foreground)
  .min_w(rem(1.25))
  .text_size(rem(0.75))
  .line_height(rem(0.75))
  .child(text)
  .into_any()
}

///|
/// 标签：占满剩余宽度，放不下时截断成省略号。
fn menu_label(text : String) -> @ui.Div {
  @ui.div().flex_1().min_w(0.0).truncate().child(text)
}

///|
fn PopupMenu::render_item(
  self : PopupMenu,
  ix : Int32,
  item : PopupMenuItem,
  options : RenderOptions,
  window : @ui.Window,
  cx : @ui.Context[PopupMenu],
) -> @ui.Div {
  let theme = Theme::global()
  let app = cx.app()
  let has_left_icon = options.has_left_icon
  let is_left_check = options.check_side.is_left() && item.is_checked()
  let selected = self.selected_index == Some(ix)
  let (item_height, radius) = match self.size {
    Small => (rem(1.25), options.radius / 2.0)
    _ => (rem(1.625), options.radius)
  }
  let item_height = fit_text_height(window, item_height, rem(1.25))
  let element = MenuItemElement::new("item-\{ix}")
    .selected(selected)
    .refine(div => {
      div
      .py(0.0)
      .px(rem(0.5))
      .rounded(radius)
      .items_center()
      .text_size(rem(0.875))
      .line_height(rem(1.25))
    })
    .on_hover(
      cx.listener((this, hovered, window, cx) => {
        this.on_item_hover(ix, hovered, window, cx)
      }),
    )
  let click = cx.listener((this, event, window, cx) => {
    this.on_item_click(ix, event, window, cx)
  })
  let right_check = if options.check_side is Right && item.is_checked() {
    Some(@ui.div().ms(rem(0.75), app).child(menu_icon(Check, None)).into_any())
  } else {
    None
  }
  let div = match item.kind {
    Separator =>
      element
      .disabled(true)
      .refine(div => {
        div
        .p(0.0)
        .my(2.0)
        .mx(-4.0)
        .border_b(2.0)
        .border_color(theme.colors.border)
      })
      .build(app)
    Label(label) =>
      element
      .disabled(true)
      .child(
        h_flex()
        .flex_row_dir(app)
        .gap_x(4.0)
        .items_center()
        .children(
          match menu_icon_slot(has_left_icon, false, None, None) {
            Some(slot) => [slot]
            None => []
          },
        )
        .child(@ui.div().flex_1().child(label)),
      )
      .build(app)
    Element(render) => {
      if !item.disabled {
        element.on_click(click) |> ignore
      }
      let content = h_flex()
        .flex_row_dir(app)
        .flex_1()
        .min_h(item_height)
        .items_center()
        .gap_x(4.0)
      if menu_icon_slot(has_left_icon, is_left_check, item.icon, None)
        is Some(slot) {
        content.child(slot) |> ignore
      }
      content.child(render(window, cx.app())) |> ignore
      if right_check is Some(check) {
        content.child(check) |> ignore
      }
      element.disabled(item.disabled).child(content).build(app)
    }
    Item(label, is_link) => {
      let show_link_icon = is_link && self.external_link_icon
      let color = danger_text_color(item.danger, item.disabled)
      // 绘制时按上一次画出来的元素树解析：打开菜单的那一帧，触发元素在树里
      let hint = match item.action {
        Some(action) => self.shortcut_for(action, window, cx.app())
        None => None
      }
      if !item.disabled {
        element.on_click(click) |> ignore
      }
      let element = element
        .disabled(item.disabled)
        .danger(item.danger)
        .refine(div => div.h(item_height).gap_x(4.0))
      if menu_icon_slot(has_left_icon, is_left_check, item.icon, color)
        is Some(slot) {
        element.child(slot) |> ignore
      }
      let row = h_flex()
        .flex_row_dir(app)
        .flex_1()
        .min_w(0.0)
        .gap(12.0)
        .justify_between()
      if !show_link_icon {
        row.child(menu_label(label)) |> ignore
      }
      if right_check is Some(check) {
        row.child(check) |> ignore
      }
      if show_link_icon {
        row.child(
          h_flex()
          .flex_row_dir(app)
          .flex_1()
          .min_w(0.0)
          .justify_between()
          .gap(6.0)
          .child(menu_label(label))
          .child(
            @icons.icon(ExternalLink)
            .size(menu_icon_size())
            .decorative()
            .text_color(theme.colors.muted_foreground),
          ),
        )
        |> ignore
      }
      if hint is Some(text) {
        row.child(menu_shortcut(text)) |> ignore
      }
      element.child(row).build(app)
    }
    Submenu(label, menu) => {
      if !item.disabled {
        element.on_click(click) |> ignore
      }
      let element = element
        .disabled(item.disabled)
        .refine(div => div.items_start())
      let row = h_flex()
        .flex_row_dir(app)
        .min_h(item_height)
        .flex_1()
        .min_w(0.0)
        .items_center()
        .gap_x(4.0)
      if menu_icon_slot(has_left_icon, false, item.icon, None) is Some(slot) {
        row.child(slot) |> ignore
      }
      row.child(
        h_flex()
        .flex_row_dir(app)
        .flex_1()
        .min_w(0.0)
        .gap(8.0)
        .justify_between()
        .child(menu_label(label))
        .child(
          @icons.icon(menu_chevron(app))
          .size(menu_icon_size())
          .decorative()
          .text_color(theme.colors.muted_foreground),
        ),
      )
      |> ignore
      let div = element.child(row).build(app)
      if selected && !item.disabled {
        div.child(self.render_submenu(ix, menu, cx)) |> ignore
      }
      div
    }
  }
  if window.accessibility_recording() {
    match item.kind {
      // 分隔线是纯装饰；小标题是不能选的静态文字
      Separator | Label(_) => ()
      Item(_, _) | Element(_) =>
        if item.checkable || item.checked {
          div
          .a11y_role(MenuItemCheckBox)
          .a11y_toggled(if item.checked { True } else { False })
          |> ignore
        } else {
          div.a11y_role(MenuItem) |> ignore
        }
      Submenu(_, _) => {
        div
        .a11y_role(MenuItem)
        .a11y_has_popup(Menu)
        .a11y_expanded(selected && !item.disabled)
        |> ignore
        if !item.disabled {
          // 展开：和键盘的右键一样选中这一项并把焦点交给子菜单；收起：取消选中
          div
          .a11y_on_expand(
            cx.handler((this, window, cx) => {
              this.selected_index = Some(ix)
              this.pointer_selected = false
              this.select_submenu(window, cx) |> ignore
            }),
          )
          .a11y_on_collapse(
            cx.handler((this, window, cx) => {
              this.selected_index = None
              this.focus_handle.focus(window)
              cx.notify()
            }),
          )
          |> ignore
        }
      }
    }
    if item.disabled {
      div.a11y_disabled() |> ignore
    }
  }
  div.child(
    MenuProbe::new(bounds => {
      if ix < self.item_bounds.length() {
        self.item_bounds[ix] = bounds
      }
    }),
  )
}

///|
/// 选中的子菜单：画在最上层，贴在菜单的右边（或左边），和选中项上沿对齐。
/// 定位点每次预绘制时从本帧量出的菜单、菜单项范围算，菜单被挪动或者缩放的
/// 那一帧也不会错位。
fn PopupMenu::render_submenu(
  self : PopupMenu,
  ix : Int32,
  menu : @ui.Entity[PopupMenu],
  cx : @ui.Context[PopupMenu],
) -> @ui.Deferred {
  let anchor = self.submenu_anchor
  let to_bottom = anchor is (BottomLeft | BottomRight)
  let to_left = anchor is (TopRight | BottomRight)
  @ui.deferred(
    @ui.Positioner::corner_with(anchor, () => {
      let bounds = self.bounds
      let item = self.item_bounds[ix]
      // 子菜单自己有 4 像素的内边距：上沿（或下沿）错开这么多，它的第一项（或
      // 最后一项）正好和选中项对齐
      {
        x: if to_left {
          bounds.x - submenu_gap
        } else {
          bounds.right() + submenu_gap
        },
        y: if to_bottom {
          item.bottom() + 4.0
        } else {
          item.y - 4.0
        },
      }
    })
    .margin(submenu_gap)
    .popup_window(
      on_dismiss=cx.handler((this, window, cx) => this.dismiss(window, cx)),
    )
    .child(menu),
  ).with_priority(self.priority + 1)
}

///|
pub impl @ui.Render for PopupMenu with fn render(self, window, cx) {
  let theme = Theme::global()
  self.update_submenu_anchor(window, cx.app())
  // 用 `PopupMenu::item` 加进来的子菜单（比如从只有菜单值的地方构造的）没有
  // 在构造时接上父菜单：这里补上，关闭链、点外面的判断、键盘导航才和 `submenu`
  // 建的子菜单一样
  let parent = cx.weak_entity()
  for item in self.menu_items {
    if item.kind is Submenu(_, menu) {
      let priority = self.priority + 1
      let trigger_focus = self.trigger_focus
      let orphan = menu.read(cx.app()).parent_menu is None
      let take_trigger = menu.read(cx.app()).trigger_focus is None &&
        trigger_focus is Some(_)
      if orphan || take_trigger {
        menu.update(cx.app(), (view, _) => {
          if orphan {
            view.parent_menu = Some(parent)
            view.priority = priority
          }
          if take_trigger {
            view.trigger_focus = trigger_focus
          }
        })
      }
    }
  }
  let count = self.menu_items.length()
  while self.item_bounds.length() < count {
    self.item_bounds.push(zero_bounds())
  }
  while self.item_bounds.length() > count {
    self.item_bounds.pop() |> ignore
  }
  self.scroll_to_checked_item(cx)
  let max_height = match self.max_height {
    Some(height) => height
    None => (window.overlay_area(self.bounds).height * 0.5).min(rem(28.125))
  }
  let has_left_icon = self.menu_items
    .iter()
    .any(item => item.has_left_icon(self.check_side))
  let options : RenderOptions = {
    has_left_icon,
    check_side: self.check_side,
    radius: theme.radius.min(8.0),
  }
  let items = v_flex().id("items").p(4.0).gap_y(2.0).min_w(rem(8.0))
  if self.min_width is Some(width) {
    items.min_w(width) |> ignore
  }
  items.max_w(self.max_width.unwrap_or(rem(31.25))) |> ignore
  if self.scrollable {
    items.max_h(max_height).overflow_y_scroll(self.scroll_handle) |> ignore
  }
  for ix, item in self.menu_items {
    // 末尾的分隔线不画
    if ix + 1 == count && item.is_separator() {
      continue
    }
    items.child(self.render_item(ix, item, options, window, cx)) |> ignore
  }
  let app = cx.app()
  let root = popover_style(v_flex())
    .id("popup-menu")
    .key_context(menu_context)
    .track_focus(self.focus_handle)
    .on_action(select_up, cx.handler((this, _, cx) => this.select_up(cx)))
    .on_action(select_down, cx.handler((this, _, cx) => this.select_down(cx)))
    .on_action(
      select_left,
      cx.handler((this, window, cx) => this.select_left(window, cx)),
    )
    .on_action(
      select_right,
      cx.handler((this, window, cx) => this.select_right(window, cx)),
    )
    .on_action(
      confirm,
      cx.handler((this, window, cx) => this.confirm(window, cx)),
    )
    .on_action(
      cancel,
      cx.handler((this, window, cx) => this.dismiss(window, cx)),
    )
    .on_mouse_down_out(
      cx.listener((this, event : @ui.MouseDownEvent, window, cx) => {
        this.handle_dismiss(event.position, window, cx)
      }),
    )
    .occlude()
    .child(items)
    // 量菜单自己：不放在滚动的 `items` 容器里，铺满的探针会算进可滚动的内容，
    // 加上容器的内边距，装得下的菜单也变得能滚动
    .child(
      MenuProbe::new(bounds => {
        let width_changed = self.bounds.width != bounds.width
        self.bounds = bounds
        // 菜单变宽、变窄会改变父菜单里子菜单的位置：让父菜单重画
        if width_changed && self.parent_menu is Some(parent) {
          if parent.upgrade() is Some(parent) {
            parent.notify(app)
          }
        }
      }),
    )
  if window.accessibility_recording() {
    root
    .a11y_role(Menu)
    .a11y_on_dismiss(cx.handler((this, window, cx) => this.dismiss(window, cx)))
    |> ignore
  }
  root.into_any()
}
