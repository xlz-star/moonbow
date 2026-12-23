// 应用菜单栏和状态栏托盘的平台无关数据模型。
//
// 应用用 `MenuItem`（菜单项、分隔线、子菜单、标准项）搭出菜单，交给 `App::set_menu_bar`
// 和 `App::set_tray`。菜单项的“可用”“勾选”“快捷键”在每次宿主同步时重新计算
// （`App::resolve_menu_bar`、`App::resolve_tray`）：
//
// - 可用：显式的 `with_enabled` 优先；绑定了动作的项在前台窗口焦点路径上有人处理这个动作时
//   可用；
// - 勾选：`with_checked`；
// - 快捷键：显式的 `with_shortcut` 优先，否则反查按键绑定（`Window::binding_for_action`），
//   按键序列（`cmd-k cmd-s`）不显示。
//
// 宿主（macOS 的 `NSMenu`、`NSStatusItem`，Windows、Linux 的原生菜单和托盘图标）拿到解析
// 后的 `ResolvedMenuItem` 画出来，用户选中时用编号回调 `App::activate_menu_item`
// （托盘菜单是 `App::activate_tray_item`），点托盘图标回调 `App::tray_clicked`。宿主只在
// `App::menu_token` 变了才需要重新解析。接口约定见 `docs/host-macos.md`。

///|
/// 标准菜单项：宿主和系统有固定的行为，标题、快捷键、可用状态跟平台习惯。
///
/// - 编辑类（`Undo` 到 `SelectAll`）：对应输入框的动作（`input_undo` 等），分发给前台窗口
///   焦点路径上的处理者；
/// - 应用和窗口类（`About` 到 `BringAllToFront`）：由宿主交给系统，没有这个概念的平台
///   不显示（`Services`、`Hide`、`HideOthers`、`ShowAll`、`BringAllToFront` 是 macOS 独有）。
///   给标准项设了动作或 `on_select` 时，改成调用它们，不再走系统默认行为（比如自己的
///   “关于”窗口）。
#derive(Eq, Debug)
pub(all) enum StandardMenuItem {
  About
  Services
  Hide
  HideOthers
  ShowAll
  Quit
  Undo
  Redo
  Cut
  Copy
  Paste
  SelectAll
  Minimize
  Zoom
  Fullscreen
  CloseWindow
  BringAllToFront
}

///|
/// 编辑类标准项对应的动作；应用和窗口类没有（宿主处理）。
pub fn StandardMenuItem::action(self : StandardMenuItem) -> Action? {
  match self {
    Undo => Some(input_undo)
    Redo => Some(input_redo)
    Cut => Some(input_cut)
    Copy => Some(input_copy)
    Paste => Some(input_paste)
    SelectAll => Some(input_select_all)
    _ => None
  }
}

///|
/// 标准项在给定语言下的默认标题（内置 `en`、`zh`、`zh-Hant`，其余用英文）；`app_name`
/// 填进“关于 X”“隐藏 X”“退出 X”。
pub fn StandardMenuItem::default_label(
  self : StandardMenuItem,
  locale : @i18n.Locale,
  app_name : String,
) -> String {
  let tags = locale.fallback_chain().map(l => l.to_tag())
  let table = if tags.contains("zh-Hant") {
    1
  } else if tags.contains("zh") {
    2
  } else {
    0
  }
  let pick = (en : String, hant : String, hans : String) => {
    match table {
      1 => hant
      2 => hans
      _ => en
    }
  }
  // 应用名前后的空格：中文不加
  let named = (en : String, hant : String, hans : String) => {
    let prefix = pick(en, hant, hans)
    if app_name.is_empty() {
      prefix
    } else if table == 0 {
      prefix + " " + app_name
    } else {
      prefix + app_name
    }
  }
  match self {
    About => named("About", "關於", "关于")
    Services => pick("Services", "服務", "服务")
    Hide => named("Hide", "隱藏", "隐藏")
    HideOthers => pick("Hide Others", "隱藏其他", "隐藏其他")
    ShowAll => pick("Show All", "全部顯示", "全部显示")
    Quit => named("Quit", "結束", "退出")
    Undo => pick("Undo", "還原", "撤销")
    Redo => pick("Redo", "重做", "重做")
    Cut => pick("Cut", "剪下", "剪切")
    Copy => pick("Copy", "拷貝", "拷贝")
    Paste => pick("Paste", "貼上", "粘贴")
    SelectAll => pick("Select All", "全選", "全选")
    Minimize => pick("Minimize", "縮到最小", "最小化")
    Zoom => pick("Zoom", "縮放", "缩放")
    Fullscreen =>
      pick("Enter Full Screen", "進入全螢幕", "进入全屏幕")
    CloseWindow => pick("Close Window", "關閉視窗", "关闭窗口")
    BringAllToFront =>
      pick(
        "Bring All to Front", "將所有視窗移至最前", "前置全部窗口",
      )
  }
}

///|
#derive(Eq, Debug)
pub(all) enum MenuItemKind {
  /// 普通项（带不带快捷键、勾选都算）
  Normal
  Separator
  /// 子菜单，`children` 是它的内容
  Submenu
}

///|
/// 菜单项。用 `MenuItem::item`、`MenuItem::separator`、`MenuItem::menu`、
/// `MenuItem::standard` 创建，`with_` 开头的方法调整。
pub(all) struct MenuItem {
  /// 稳定编号，宿主用它报告选中。同一棵菜单里要唯一；空串时按位置生成
  /// （`menu/0/2`），菜单的结构不变时编号不变
  id : String
  kind : MenuItemKind
  label : String
  /// 选中时分发给前台窗口的动作，也用来反查快捷键、判断可不可用
  action : Action?
  /// 选中时调用（在分发动作之后）
  on_select : ((App) -> Unit)?
  standard : StandardMenuItem?
  /// 显式的快捷键，盖过按动作反查的结果
  shortcut : Keystroke?
  enabled : ((App) -> Bool)?
  checked : ((App) -> Bool)?
  children : Array[MenuItem]
}

///|
fn MenuItem::blank(kind : MenuItemKind, label : String) -> MenuItem {
  {
    id: "",
    kind,
    label,
    action: None,
    on_select: None,
    standard: None,
    shortcut: None,
    enabled: None,
    checked: None,
    children: [],
  }
}

///|
/// 普通菜单项：`action` 分发给前台窗口，`on_select` 直接调用，可以都给。
pub fn MenuItem::item(
  label : String,
  action? : Action,
  on_select? : (App) -> Unit,
) -> MenuItem {
  { ..MenuItem::blank(Normal, label), action, on_select, }
}

///|
pub fn MenuItem::separator() -> MenuItem {
  MenuItem::blank(Separator, "")
}

///|
/// 子菜单；放在菜单栏最外层就是顶层菜单。macOS 的第一个顶层菜单是应用菜单，标题由
/// 系统换成应用名。
pub fn MenuItem::menu(label : String, items : Array[MenuItem]) -> MenuItem {
  { ..MenuItem::blank(Submenu, label), children: items, }
}

///|
/// 标准项；`label` 为空时按当前语言用默认标题（`StandardMenuItem::default_label`）。
pub fn MenuItem::standard(item : StandardMenuItem, label? : String) -> MenuItem {
  { ..MenuItem::blank(Normal, label.unwrap_or("")), standard: Some(item), }
}

///|
pub fn MenuItem::with_id(self : MenuItem, id : String) -> MenuItem {
  { ..self, id, }
}

///|
pub fn MenuItem::with_label(self : MenuItem, label : String) -> MenuItem {
  { ..self, label, }
}

///|
pub fn MenuItem::with_action(self : MenuItem, action : Action) -> MenuItem {
  { ..self, action: Some(action), }
}

///|
pub fn MenuItem::with_on_select(
  self : MenuItem,
  on_select : (App) -> Unit,
) -> MenuItem {
  { ..self, on_select: Some(on_select), }
}

///|
/// 显式快捷键，写法同 `Keystroke::parse`（`cmd-shift-n`）。
pub fn MenuItem::with_shortcut(self : MenuItem, keys : String) -> MenuItem {
  { ..self, shortcut: Some(Keystroke::parse(keys)), }
}

///|
/// 可用状态，每次宿主同步时重新计算。
pub fn MenuItem::with_enabled(
  self : MenuItem,
  enabled : (App) -> Bool,
) -> MenuItem {
  { ..self, enabled: Some(enabled), }
}

///|
/// 勾选状态（菜单项前面的对勾），每次宿主同步时重新计算。
pub fn MenuItem::with_checked(
  self : MenuItem,
  checked : (App) -> Bool,
) -> MenuItem {
  { ..self, checked: Some(checked), }
}

///|
/// 标准的应用菜单：关于、服务、隐藏、隐藏其他、全部显示、退出。`first` 里的项放在
/// “关于”之后（设置、检查更新……）。
pub fn MenuItem::app_menu(
  title? : String,
  first? : Array[MenuItem],
) -> MenuItem {
  let items = [MenuItem::standard(About), MenuItem::separator()]
  for item in first.unwrap_or([]) {
    items.push(item)
  }
  if !first.unwrap_or([]).is_empty() {
    items.push(MenuItem::separator())
  }
  items.push(MenuItem::standard(Services))
  items.push(MenuItem::separator())
  items.push(MenuItem::standard(Hide))
  items.push(MenuItem::standard(HideOthers))
  items.push(MenuItem::standard(ShowAll))
  items.push(MenuItem::separator())
  items.push(MenuItem::standard(Quit))
  MenuItem::menu(title.unwrap_or(""), items)
}

///|
/// 标准的编辑菜单：撤销、重做、剪切、拷贝、粘贴、全选。`title` 为空时是 “Edit”。
pub fn MenuItem::edit_menu(title? : String) -> MenuItem {
  MenuItem::menu(title.unwrap_or("Edit"), [
    MenuItem::standard(Undo),
    MenuItem::standard(Redo),
    MenuItem::separator(),
    MenuItem::standard(Cut),
    MenuItem::standard(Copy),
    MenuItem::standard(Paste),
    MenuItem::standard(SelectAll),
  ])
}

///|
/// 标准的窗口菜单：最小化、缩放、全屏、前置全部窗口、关闭窗口。
pub fn MenuItem::window_menu(title? : String) -> MenuItem {
  MenuItem::menu(title.unwrap_or("Window"), [
    MenuItem::standard(Minimize),
    MenuItem::standard(Zoom),
    MenuItem::standard(Fullscreen),
    MenuItem::separator(),
    MenuItem::standard(BringAllToFront),
    MenuItem::separator(),
    MenuItem::standard(CloseWindow),
  ])
}

// ---- 解析后的菜单 ----

///|
/// 解析后的菜单项：宿主按它画。相同的菜单两次解析得到相等的值，宿主据此跳过没有变化的
/// 同步。
#derive(Eq, Debug)
pub(all) struct ResolvedMenuItem {
  id : String
  kind : MenuItemKind
  /// 最终标题（标准项已按语言填好默认标题）
  label : String
  /// 要显示的快捷键（单键序列）
  shortcut : Keystroke?
  enabled : Bool
  checked : Bool
  /// 标准项；`native` 为真时宿主按系统默认处理
  standard : StandardMenuItem?
  /// 标准项没有动作也没有 `on_select`：由宿主交给系统（隐藏、最小化、退出……）
  native : Bool
  children : Array[ResolvedMenuItem]
}

///|
/// 当前的菜单栏。`None` 表示应用没有设置，宿主保留系统默认的菜单。
pub fn App::menu_bar(self : App) -> Array[MenuItem]? {
  self.shell.menu_bar
}

///|
/// 设置应用菜单栏；顶层每一项应当是子菜单（`MenuItem::menu`）。可以随时再调用来换整张
/// 菜单；只想刷新可用、勾选状态用 `App::refresh_menus`。
pub fn App::set_menu_bar(self : App, menus : Array[MenuItem]) -> Unit {
  self.shell.menu_bar = Some(menus)
  self.shell.menu_epoch += 1
}

///|
/// 清除应用菜单栏，宿主恢复系统默认的菜单。
pub fn App::clear_menu_bar(self : App) -> Unit {
  self.shell.menu_bar = None
  self.shell.menu_epoch += 1
}

///|
/// 菜单项的可用、勾选状态依赖了框架看不到的东西（`with_enabled`、`with_checked` 里读的
/// 外部状态）变了：要求宿主重新解析。状态在界面里能看到的变化（重绘）宿主自己会发现。
pub fn App::refresh_menus(self : App) -> Unit {
  self.shell.menu_epoch += 1
}

///|
/// 菜单解析结果可能变化的标记：宿主在每轮事件循环里取一次，和上次不同才重新解析和同步。
/// 包含菜单定义、按键绑定、窗口的重绘次数。
#derive(Eq, Debug)
pub(all) struct MenuToken {
  epoch : Int32
  bindings : Int32
  windows : Int32
  frame : Int32
  tray : Bool
}

///|
pub fn App::menu_token(self : App) -> MenuToken {
  let window = self.menu_window()
  {
    epoch: self.shell.menu_epoch,
    bindings: self.bindings.length(),
    windows: self.windows.length(),
    frame: match window {
      Some(w) => w.frame_count()
      None => -1
    },
    tray: self.shell.tray is Some(_),
  }
}

///|
/// 菜单分发动作用的窗口：前台窗口，没有时取最前面还开着的窗口。
fn App::menu_window(self : App) -> Window? {
  if self.active_window() is Some(window) {
    return Some(window)
  }
  for window in self.windows {
    if !window.closing {
      return Some(window)
    }
  }
  None
}

///|
/// 焦点路径上有没有人处理 `action`（菜单项据此判断可不可用）。按上一帧的元素树。
pub fn Window::action_available(self : Window, action : Action) -> Bool {
  guard !self.dispatch_nodes.is_empty() else { return false }
  for node in self.focus_path() {
    let node = self.dispatch_nodes[node]
    if node.actions.any(entry => entry.0 == action) ||
      node.capture_actions.any(entry => entry.0 == action) {
      return true
    }
  }
  false
}

///|
fn App::menu_shortcut(
  self : App,
  item : MenuItem,
  action : Action?,
  window : Window?,
) -> Keystroke? {
  if item.shortcut is Some(_) {
    return item.shortcut
  }
  guard action is Some(action) else { return None }
  let binding = match window {
    Some(window) => window.binding_for_action(action)
    None => self.binding_for_action_in_context(action, None)
  }
  match binding {
    Some(binding) if !binding.is_sequence() => Some(binding.keystroke)
    _ => None
  }
}

///|
fn App::resolve_menu_items(
  self : App,
  items : Array[MenuItem],
  prefix : String,
  window : Window?,
) -> Array[ResolvedMenuItem] {
  let locale = self.locale()
  let resolved = []
  for i, item in items {
    let id = if item.id.is_empty() { "\{prefix}/\{i}" } else { item.id }
    let action = match item.action {
      Some(_) => item.action
      None =>
        match item.standard {
          Some(standard) => standard.action()
          None => None
        }
    }
    let label = if item.label.is_empty() {
      match item.standard {
        Some(standard) => standard.default_label(locale, self.shell.app_name)
        None => ""
      }
    } else {
      item.label
    }
    let enabled = match item.enabled {
      Some(f) => f(self)
      None =>
        match action {
          Some(action) =>
            item.on_select is Some(_) ||
            (window is Some(w) && w.action_available(action))
          None => true
        }
    }
    resolved.push({
      id,
      kind: item.kind,
      label,
      shortcut: self.menu_shortcut(item, action, window),
      enabled,
      checked: match item.checked {
        Some(f) => f(self)
        None => false
      },
      standard: item.standard,
      native: item.standard is Some(_) &&
      item.action is None &&
      item.on_select is None &&
      action is None,
      children: self.resolve_menu_items(item.children, id, window),
    })
  }
  resolved
}

///|
/// 解析菜单栏：按前台窗口的焦点路径和按键绑定算出标题、快捷键、可用和勾选。没有设置
/// 菜单栏时是空的。
pub fn App::resolve_menu_bar(self : App) -> Array[ResolvedMenuItem] {
  match self.shell.menu_bar {
    Some(menus) => self.resolve_menu_items(menus, "menu", self.menu_window())
    None => []
  }
}

///|
fn find_menu_item(
  items : Array[MenuItem],
  prefix : String,
  id : String,
) -> MenuItem? {
  for i, item in items {
    let item_id = if item.id.is_empty() { "\{prefix}/\{i}" } else { item.id }
    if item_id == id {
      return Some(item)
    }
    if find_menu_item(item.children, item_id, id) is Some(found) {
      return Some(found)
    }
  }
  None
}

///|
/// 执行选中的菜单项：先把动作分发给 `window`（宿主不指定时用前台窗口），再调用
/// `on_select`。返回有没有执行了什么：标准项交给宿主处理（`native`）、编号找不到都是
/// `false`。
fn App::run_menu_item(self : App, item : MenuItem, window : Window?) -> Bool {
  let action = match item.action {
    Some(_) => item.action
    None =>
      match item.standard {
        Some(standard) => standard.action()
        None => None
      }
  }
  if action is None && item.on_select is None {
    return false
  }
  let target = match window {
    Some(_) => window
    None => self.menu_window()
  }
  self.update(() => {
    if action is Some(action) && target is Some(target) {
      target.dispatch_action(action) |> ignore
    }
    if item.on_select is Some(f) {
      f(self)
    }
  })
  true
}

///|
/// 宿主在用户选中菜单栏里的项时调用（主线程）。`id` 是 `ResolvedMenuItem::id`。
pub fn App::activate_menu_item(
  self : App,
  id : String,
  window? : Window,
) -> Bool {
  guard self.shell.menu_bar is Some(menus) else { return false }
  match find_menu_item(menus, "menu", id) {
    Some(item) if item.kind == Normal => self.run_menu_item(item, window)
    _ => false
  }
}

// ---- 托盘 ----

///|
/// 托盘图标的外观。
#derive(Eq, Debug)
pub(all) enum TrayIcon {
  /// PNG 图像；`template` 为真时只取 alpha 通道，系统按菜单栏的深浅着色（macOS）
  Image(Bytes, template~ : Bool)
  /// 系统图标名（macOS 的 SF Symbols，如 `bell.fill`）；平台没有时退回文字
  Symbol(String)
  /// 只显示文字
  Text(String)
}

///|
#derive(Eq, Debug)
pub(all) enum TrayClick {
  Left
  Right
}

///|
/// 状态栏（macOS 菜单栏右侧、Windows 通知区、Linux 系统托盘）里的图标。
///
/// 点击行为：只有 `menu` 没有 `on_click`，点击就弹出菜单；有 `on_click` 时左键调用它，
/// 右键弹出菜单（没有菜单时右键也调用它）。
pub(all) struct Tray {
  id : String
  icon : TrayIcon
  /// 鼠标悬停时的提示
  tooltip : String
  /// 图标旁边的文字（macOS），空串不显示
  title : String
  menu : Array[MenuItem]
  on_click : ((TrayClick, App) -> Unit)?
}

///|
pub fn Tray::new(
  icon : TrayIcon,
  id~ : String = "tray",
  tooltip~ : String = "",
  title~ : String = "",
  menu~ : Array[MenuItem] = [],
  on_click? : (TrayClick, App) -> Unit,
) -> Tray {
  { id, icon, tooltip, title, menu, on_click, }
}

///|
/// 解析后的托盘。
#derive(Eq, Debug)
pub(all) struct ResolvedTray {
  id : String
  icon : TrayIcon
  tooltip : String
  title : String
  menu : Array[ResolvedMenuItem]
  /// 应用登记了点击回调（宿主据此决定左键是弹菜单还是回调）
  clickable : Bool
}

///|
pub fn App::tray(self : App) -> Tray? {
  self.shell.tray
}

///|
/// 显示（或换掉）状态栏图标。
pub fn App::set_tray(self : App, tray : Tray) -> Unit {
  self.shell.tray = Some(tray)
  self.shell.menu_epoch += 1
}

///|
/// 移除状态栏图标。
pub fn App::remove_tray(self : App) -> Unit {
  self.shell.tray = None
  self.shell.menu_epoch += 1
}

///|
pub fn App::resolve_tray(self : App) -> ResolvedTray? {
  guard self.shell.tray is Some(tray) else { return None }
  Some({
    id: tray.id,
    icon: tray.icon,
    tooltip: tray.tooltip,
    title: tray.title,
    menu: self.resolve_menu_items(tray.menu, "tray", self.menu_window()),
    clickable: tray.on_click is Some(_),
  })
}

///|
/// 宿主在用户选中托盘菜单里的项时调用（主线程）。
pub fn App::activate_tray_item(self : App, id : String) -> Bool {
  guard self.shell.tray is Some(tray) else { return false }
  match find_menu_item(tray.menu, "tray", id) {
    Some(item) if item.kind == Normal => self.run_menu_item(item, None)
    _ => false
  }
}

///|
/// 宿主在用户点击托盘图标时调用（主线程），返回应用有没有登记 `on_click`。
pub fn App::tray_clicked(self : App, click : TrayClick) -> Bool {
  guard self.shell.tray is Some({ on_click: Some(handler), .. }) else {
    return false
  }
  self.update(() => handler(click, self))
  true
}
