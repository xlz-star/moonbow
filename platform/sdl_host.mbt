// Windows、Linux（SDL3）宿主和原生层的接口：宿主事件队列、菜单栏和托盘、系统通知、读屏、
// 原生视图、窗口外壳（自绘标题栏的 `WindowChrome`）。整体说明见 `docs/host-windows-linux.md`。
//
// 和 macOS（`macos_host.mbt`）同一个思路：原生层的回调不执行 MoonBit 代码，菜单选中、托盘点击、
// 通知点击、读屏动作、系统设置变化都往原生层的事件队列里投递一条 `kind\npayload`（可以在任意线程，
// 投递后唤醒事件循环），事件循环每一轮由 MoonBit 一次取完。原生视图的命中测试是唯一同步调回
// MoonBit 的地方（Windows 子窗口的 `WM_NCHITTEST`）。

///|
extern "C" fn host_next_event() -> Bytes = "gpui_host_next_event"

///|
extern "C" fn host_app_name() -> Bytes = "gpui_host_app_name"

///|
extern "C" fn host_scrollbar_always() -> Int32 = "gpui_host_scrollbar_always"

///|
/// 系统的文字大小，1 是标准大小。
extern "C" fn host_text_scale() -> Float = "gpui_host_text_scale"

///|
/// 新窗口创建后、销毁前调用（窗口已用 `sdl_select` 选中）：原生层在这里给窗口挂接读屏、
/// 原生视图容器和消息处理。
extern "C" fn host_window_added() = "gpui_host_window_added"

///|
extern "C" fn host_window_removed() = "gpui_host_window_removed"

///|
/// 窗口操作：0 开始系统拖动，1 最小化，2 最大化或还原，3 查询是否最大化，4 查询是否全屏，
/// 5 切换全屏。
extern "C" fn host_window_op(id : Int32, op : Int32) -> Int32 = "gpui_host_window_op"

///|
#borrow(json)
extern "C" fn host_menu_set_bar(json : Bytes) = "gpui_host_menu_set_bar"

///|
extern "C" fn host_menu_clear_bar() = "gpui_host_menu_clear_bar"

///|
#borrow(json)
extern "C" fn host_tray_set(json : Bytes) = "gpui_host_tray_set"

///|
#borrow(png)
extern "C" fn host_tray_image(png : Bytes) = "gpui_host_tray_set_image"

///|
extern "C" fn host_tray_remove() = "gpui_host_tray_remove"

///|
/// 系统通知可用（Windows 总是可用，Linux 要有会话总线上的通知服务）返回 1。
extern "C" fn host_notify_init() -> Int32 = "gpui_host_notify_init"

///|
#borrow(json)
extern "C" fn host_notify_post(json : Bytes) = "gpui_host_notify_post"

///|
extern "C" fn host_ax_wanted(id : Int32) -> Int32 = "gpui_host_ax_wanted"

///|
#borrow(json)
extern "C" fn host_ax_update(id : Int32, json : Bytes) = "gpui_host_ax_update"

///|
extern "C" fn host_ax_reset(id : Int32) = "gpui_host_ax_reset"

///|
#borrow(text)
extern "C" fn host_ax_announce(id : Int32, text : Bytes, assertive : Int32) = "gpui_host_ax_announce"

///|
#borrow(json)
extern "C" fn host_views_sync(id : Int32, json : Bytes) = "gpui_host_views_sync"

///|
#borrow(id)
extern "C" fn host_views_hit_result(id : Bytes) = "gpui_host_views_hit_result"

///|
#borrow(call_closure)
#owned(callback)
extern "C" fn host_views_install_hit(
  call_closure : FuncRef[
    ((Int32, Double, Double) -> Int32, Int32, Double, Double) -> Int32,
  ],
  callback : (Int32, Double, Double) -> Int32,
) = "gpui_host_views_install_hit"

// ---- 纯函数：菜单、托盘 ----

///|
/// 标准项在 C 一侧的名字（和 macOS 的 `standard_name` 相同）。
fn desktop_standard_name(item : @ui.StandardMenuItem) -> String {
  standard_name(item)
}

///|
/// 快捷键里按键的显示名（`Ctrl+Shift+S` 的 `S`、`Enter`、`PgUp`）。
fn key_display(key : String) -> String {
  match key {
    "enter" => "Enter"
    "tab" => "Tab"
    "escape" => "Esc"
    "backspace" => "Backspace"
    "delete" => "Del"
    "insert" => "Ins"
    "space" => "Space"
    "up" => "Up"
    "down" => "Down"
    "left" => "Left"
    "right" => "Right"
    "home" => "Home"
    "end" => "End"
    "pageup" => "PgUp"
    "pagedown" => "PgDn"
    key => key.to_upper()
  }
}

///|
/// 快捷键的显示项：修饰键在前（`Ctrl`、`Alt`、`Shift`、`Super`），按键在最后。Windows 把它们用
/// `+` 连起来放在菜单项右边，Linux 的 dbusmenu 原样交给桌面。
fn shortcut_tokens(stroke : @ui.Keystroke) -> Array[String] {
  let tokens = []
  let m = stroke.modifiers
  if m.control {
    tokens.push("Ctrl")
  }
  if m.alt {
    tokens.push("Alt")
  }
  if m.shift {
    tokens.push("Shift")
  }
  if m.platform {
    tokens.push("Super")
  }
  tokens.push(key_display(stroke.key))
  tokens
}

///|
/// 桌面上没有对应系统功能的标准项：macOS 独有的，和不带动作、交给系统的“关于”。
fn standard_unsupported(item : @ui.ResolvedMenuItem) -> Bool {
  match item.standard {
    Some(Services | Hide | HideOthers | ShowAll | BringAllToFront) => true
    Some(About) => item.native
    _ => false
  }
}

///|
/// 去掉不支持的标准项，再收拾分隔线（不在开头、结尾，不连续）；菜单变空的子菜单也去掉。
fn visible_menu_items(
  items : Array[@ui.ResolvedMenuItem],
) -> Array[@ui.ResolvedMenuItem] {
  let out : Array[@ui.ResolvedMenuItem] = []
  for item in items {
    if standard_unsupported(item) {
      continue
    }
    if item.kind is Submenu {
      let children = visible_menu_items(item.children)
      // 顶层的空菜单也不显示：桌面菜单栏里放一个打不开的菜单名没有意义
      if children.is_empty() {
        continue
      }
      out.push({ ..item, children, })
    } else if item.kind is Separator {
      if out.is_empty() || out[out.length() - 1].kind is Separator {
        continue
      }
      out.push(item)
    } else {
      out.push(item)
    }
  }
  while !out.is_empty() && out[out.length() - 1].kind is Separator {
    out.pop() |> ignore
  }
  out
}

///|
fn desktop_menu_item_json(item : @ui.ResolvedMenuItem) -> Json {
  let obj : Map[String, Json] = {
    "id": Json::string(item.id),
    "kind": Json::string(
      match item.kind {
        Normal => "normal"
        Separator => "separator"
        Submenu => "submenu"
      },
    ),
    "label": Json::string(item.label),
    "enabled": Json::boolean(item.enabled),
    "checked": Json::boolean(item.checked),
  }
  if item.standard is Some(standard) {
    obj["standard"] = Json::string(desktop_standard_name(standard))
  }
  if item.shortcut is Some(stroke) {
    obj["shortcut"] = Json::array(shortcut_tokens(stroke).map(Json::string))
  }
  obj["children"] = Json::array(item.children.map(desktop_menu_item_json))
  Json::object(obj)
}

///|
fn desktop_menu_json(items : Array[@ui.ResolvedMenuItem]) -> String {
  Json::array(items.map(desktop_menu_item_json)).stringify()
}

///|
/// 托盘图标的显示文字：`Text` 取前两个字符，`Symbol`（SF Symbols 名，别的平台没有）取名字的首字母。
fn tray_icon_text(icon : @ui.TrayIcon) -> String {
  match icon {
    Text(text) => first_chars(text, 2)
    Symbol(name) => first_chars(name, 1).to_upper()
    Image(_, ..) => ""
  }
}

///|
fn first_chars(text : String, count : Int32) -> String {
  let out = StringBuilder()
  let mut n = 0
  for c in text {
    if n >= count {
      break
    }
    out.write_char(c)
    n += 1
  }
  out.to_string()
}

///|
fn desktop_tray_json(tray : @ui.ResolvedTray) -> String {
  let icon : Map[String, Json] = match tray.icon {
    Image(_, template~) =>
      { "kind": Json::string("image"), "template": Json::boolean(template) }
    icon =>
      {
        "kind": Json::string("text"),
        "text": Json::string(tray_icon_text(icon)),
      }
  }
  Json::object({
    "id": Json::string(tray.id),
    "icon": Json::object(icon),
    "tooltip": Json::string(
      if tray.tooltip.is_empty() {
        tray.title
      } else {
        tray.tooltip
      },
    ),
    "title": Json::string(tray.title),
    "clickable": Json::boolean(tray.clickable),
    "menu": Json::array(
      visible_menu_items(tray.menu).map(desktop_menu_item_json),
    ),
  }).stringify()
}

///|
/// 通知的 JSON，Windows 的气泡和 Linux 的 `org.freedesktop.Notifications` 共用。
fn desktop_notification_json(notification : @ui.Notification) -> String {
  Json::object({
    "id": Json::string(notification.id),
    "title": Json::string(notification.title),
    "subtitle": Json::string(notification.subtitle),
    "body": Json::string(notification.body),
    "silent": Json::boolean(notification.silent),
    "clickable": Json::boolean(true),
  }).stringify()
}

// ---- 纯函数：读屏 ----

///|
/// AccessKit 角色对应的桌面读屏角色名，C 一侧把它翻译成 UIA 的控件类型和 AT-SPI 的角色。
fn desktop_role(role : @ui.Role) -> String {
  match role {
    Button | DefaultButton => "button"
    CheckBox => "checkbox"
    Switch => "switch"
    RadioButton => "radio"
    Slider => "slider"
    ProgressIndicator | Meter => "progress"
    SpinButton => "spin"
    TextInput
    | EmailInput
    | NumberInput
    | UrlInput
    | PhoneNumberInput
    | DateInput
    | DateTimeInput
    | WeekInput
    | MonthInput
    | TimeInput => "entry"
    SearchInput => "search"
    PasswordInput => "password"
    MultilineTextInput => "textarea"
    Link => "link"
    Heading => "heading"
    Image
    | SvgRoot
    | Canvas
    | GraphicsObject
    | GraphicsSymbol
    | GraphicsDocument => "image"
    Label | TextRun | Caption => "label"
    Paragraph => "paragraph"
    List | Feed => "list"
    ListBox => "listbox"
    ListItem | ListBoxOption => "listitem"
    ComboBox | EditableComboBox => "combobox"
    Menu | MenuListPopup => "menu"
    MenuBar => "menubar"
    MenuItem | MenuListOption => "menuitem"
    MenuItemCheckBox => "menucheck"
    MenuItemRadio => "menuradio"
    Table | Grid | TreeGrid => "table"
    Row => "row"
    Cell | GridCell => "cell"
    ColumnHeader => "columnheader"
    RowHeader => "rowheader"
    Tree => "tree"
    TreeItem => "treeitem"
    TabList => "tablist"
    Tab => "tab"
    TabPanel => "tabpanel"
    ScrollView => "scrollpane"
    ScrollBar => "scrollbar"
    Splitter => "splitter"
    Toolbar => "toolbar"
    Tooltip => "tooltip"
    Dialog => "dialog"
    AlertDialog => "alertdialog"
    Alert => "alert"
    Status | Log | Timer | Marquee => "status"
    Window => "window"
    _ => "group"
  }
}

///|
fn node_id_array(ids : Array[@ui.NodeId]) -> Json {
  Json::array(ids.map(id => Json::string(id.to_u64().to_string())))
}

///|
/// 一个节点的 JSON。`bounds` 是窗口逻辑坐标，C 一侧乘窗口缩放、加窗口位置换成屏幕坐标。
/// 密码框的值框架已经是圆点，这里照搬。`words` 是窗口语言的读屏状态词：UIA 没有原生属性的
/// 状态（当前项、排序、弹出类型、忙碌）拼成 `status`，Windows 一侧放进 `ItemStatus`。
fn desktop_ax_node_json(
  id : @ui.NodeId,
  node : @ui.Node,
  words : @a11y.Words,
) -> Json {
  let role = node.role()
  let obj : Map[String, Json] = {
    "id": Json::string(id.to_u64().to_string()),
    "role": Json::string(desktop_role(role)),
    "dis": Json::boolean(node.is_disabled()),
    // 文本框里的 TextRun 只是文字的载体，值已经放在文本框上，不单独成为读屏元素
    "hid": Json::boolean(node.is_hidden() || role is TextRun),
  }
  if node.label() is Some(label) && !label.is_empty() {
    obj["name"] = Json::string(label)
  }
  let status = @a11y.state_words(node, words, state => {
    match state {
      Current | Sort | Popup | Busy => true
      _ => false
    }
  })
  // 和状态词一样的说明（`kit` 给排序表头写的“升序”）不再读一遍
  if @a11y.description_without(node, status) is Some(description) {
    obj["desc"] = Json::string(description)
  }
  if !status.is_empty() {
    obj["status"] = Json::string(status.join(", "))
  }
  if node.state_description() is Some(state) && !state.is_empty() {
    obj["sdesc"] = Json::string(state)
  }
  if node.tooltip() is Some(tip) && !tip.is_empty() {
    obj["help"] = Json::string(tip)
  }
  if node.value() is Some(value) {
    obj["value"] = Json::string(value)
  } else if ax_is_text_input(role) {
    obj["value"] = Json::string("")
  }
  if node.numeric_value() is Some(number) {
    obj["nv"] = Json::number(number)
    if node.min_numeric_value() is Some(min) {
      obj["nmin"] = Json::number(min)
    }
    if node.max_numeric_value() is Some(max) {
      obj["nmax"] = Json::number(max)
    }
    if node.numeric_value_step() is Some(step) {
      obj["nstep"] = Json::number(step)
    }
  }
  if node.toggled() is Some(toggled) {
    obj["tg"] = Json::number(
      match toggled {
        False => 0.0
        True => 1.0
        Mixed => 2.0
      },
    )
  }
  // 三态：可选但没选中的项也要告诉读屏
  if node.is_selected() is Some(selected) {
    obj["sel"] = Json::boolean(selected)
  }
  if node.is_expanded() is Some(expanded) {
    obj["exp"] = Json::boolean(expanded)
  }
  if node.is_required() {
    obj["req"] = Json::boolean(true)
  }
  if node.is_read_only() {
    obj["ro"] = Json::boolean(true)
  }
  if node.is_busy() {
    obj["busy"] = Json::boolean(true)
  }
  if node.is_modal() {
    obj["modal"] = Json::boolean(true)
  }
  match node.aria_current() {
    Some(True) => obj["cur"] = Json::string("true")
    Some(Page) => obj["cur"] = Json::string("page")
    Some(Step) => obj["cur"] = Json::string("step")
    Some(Location) => obj["cur"] = Json::string("location")
    Some(Date) => obj["cur"] = Json::string("date")
    Some(Time) => obj["cur"] = Json::string("time")
    Some(False) | None => ()
  }
  if node.has_popup() is Some(popup) {
    obj["popup"] = Json::string(
      match popup {
        Menu => "menu"
        Listbox => "listbox"
        Tree => "tree"
        Grid => "grid"
        Dialog => "dialog"
      },
    )
  }
  if node.invalid() is Some(invalid) {
    obj["inv"] = Json::string(
      match invalid {
        True => "true"
        Grammar => "grammar"
        Spelling => "spelling"
      },
    )
  }
  if node.sort_direction() is Some(direction) {
    obj["sort"] = Json::string(
      match direction {
        Ascending => "ascending"
        Descending => "descending"
        Other => "other"
      },
    )
  }
  if node.is_multiselectable() {
    obj["multi"] = Json::boolean(true)
  }
  // `pos` 从 1 数起；行列号从 0 数起
  let numbers : Array[(String, Int32?)] = [
    ("level", node.level()),
    ("pos", node.position_in_set()),
    ("size", node.size_of_set()),
    ("rows", node.row_count()),
    ("cols", node.column_count()),
    ("row", node.row_index()),
    ("col", node.column_index()),
    ("rspan", node.row_span()),
    ("cspan", node.column_span()),
  ]
  for entry in numbers {
    let (key, number) = entry
    if number is Some(number) {
      obj[key] = Json::number(number.to_double())
    }
  }
  // 说明、错误文字指向的节点。分组里的说明本来就是子元素，原生层不再把它拼到分组的说明上
  let described_by = node.described_by()
  if !described_by.is_empty() {
    obj["descby"] = node_id_array(described_by)
    if @a11y.is_container(role) {
      obj["cont"] = Json::boolean(true)
    }
  }
  // 给名字的节点（没有自己的名字时原生层从它们的文字取名）和被控制的节点
  let labelled_by = node.labelled_by()
  if !labelled_by.is_empty() {
    obj["labby"] = node_id_array(labelled_by)
  }
  let controls = node.controls()
  if !controls.is_empty() {
    obj["ctrls"] = node_id_array(controls)
  }
  if node.placeholder() is Some(placeholder) {
    obj["ph"] = Json::string(placeholder)
  }
  if node.url() is Some(url) {
    obj["url"] = Json::string(url)
  }
  if node.orientation() is Some(orientation) {
    obj["vertical"] = Json::boolean(orientation is Vertical)
  }
  if node.bounds() is Some(rect) {
    obj["f"] = Json::array([
      Json::number(rect.min_x()),
      Json::number(rect.min_y()),
      Json::number(rect.width()),
      Json::number(rect.height()),
    ])
  }
  let actions = []
  for action in @ui.node_actions(node) {
    match action {
      Click => actions.push(Json::string("press"))
      Focus => actions.push(Json::string("focus"))
      Increment => actions.push(Json::string("increment"))
      Decrement => actions.push(Json::string("decrement"))
      Expand => actions.push(Json::string("expand"))
      Collapse => actions.push(Json::string("collapse"))
      SetValue => actions.push(Json::string("set_value"))
      ShowContextMenu => actions.push(Json::string("show_menu"))
      ScrollIntoView => actions.push(Json::string("scroll_into_view"))
      CustomAction => actions.push(Json::string("dismiss"))
      _ => ()
    }
  }
  obj["act"] = Json::array(actions)
  obj["ch"] = Json::array(
    node.children().map(child => Json::string(child.to_u64().to_string())),
  )
  Json::object(obj)
}

///|
/// 树更新的 JSON：`full` 为真时整棵树替换，否则只更新列出的节点。
fn desktop_ax_update_json(
  update : @ui.TreeUpdate,
  title : String,
  words : @a11y.Words,
) -> String {
  let nodes = []
  for entry in update.nodes() {
    nodes.push(desktop_ax_node_json(entry.id(), entry.node(), words))
  }
  Json::object({
    "root": Json::string("0"),
    "focus": Json::string(update.focus().to_u64().to_string()),
    "full": Json::boolean(update.tree() is Some(_)),
    "title": Json::string(title),
    "nodes": Json::array(nodes),
  }).stringify()
}

// ---- 桌面宿主 ----

///|
/// Windows、Linux 宿主的共享状态：打开的窗口，和菜单栏、托盘最近一次同步给原生层的内容。
priv struct SdlDesktop {
  app : @ui.App
  hosts : Array[SdlHost]
  mut displays : Array[@ui.DisplayInfo]
  mut features : Array[@ui.WindowFeature]
  mut wayland : Bool
  /// 系统告诉应用窗口在哪，也允许设置；Wayland 上是假
  mut positioned : Bool
  mut menu_token : @ui.MenuToken?
  mut menu_json : String
  mut tray_json : String
  mut tray_icon : @ui.TrayIcon?
  /// 菜单项编号 -> 解析后的项，选中时据此判断标准项（退出、关闭窗口……）
  menu_items : Map[String, @ui.ResolvedMenuItem]
  /// 推迟到本轮事件循环结束时执行的窗口操作，见 `SdlDesktop::run_later`
  pending : Array[() -> Unit]
  /// `sdl_event` 的输出，各窗口的输入共用
  fields : FixedArray[Int32]
  coords : FixedArray[Float]
  /// 剪贴板、文件对话框、拖到别的应用，见 `desktop_io.mbt`；第一个窗口打开后才有
  mut io : DesktopIo?
}

///|
fn SdlDesktop::new(app : @ui.App) -> SdlDesktop {
  {
    app,
    hosts: [],
    displays: [],
    features: [],
    wayland: false,
    positioned: false,
    menu_token: None,
    menu_json: "",
    tray_json: "",
    tray_icon: None,
    menu_items: {},
    pending: [],
    fields: FixedArray::make(4, 0),
    coords: FixedArray::make(4, 0.0F),
    io: None,
  }
}

///|
fn SdlDesktop::host_of(self : SdlDesktop, window : @ui.Window) -> SdlHost? {
  for host in self.hosts {
    if physical_equal(host.window, window) {
      return Some(host)
    }
  }
  None
}

///|
fn SdlDesktop::host_by_id(self : SdlDesktop, id : Int32) -> SdlHost? {
  for host in self.hosts {
    if host.id == id {
      return Some(host)
    }
  }
  None
}

///|
/// 推迟到本轮事件循环结束时执行。系统拖动（Windows 的 `WM_NCLBUTTONDOWN` 会进入系统自己的模态
/// 循环直到松开鼠标）、最小化、最大化不能在更新实体的回调里同步执行。
fn SdlDesktop::run_later(self : SdlDesktop, task : () -> Unit) -> Unit {
  self.pending.push(task)
}

///|
fn SdlDesktop::run_deferred(self : SdlDesktop) -> Unit {
  while !self.pending.is_empty() {
    let task = self.pending.remove(0)
    task()
  }
}

///|
/// 系统设置“显示滚动条”：总是（经典滚动条）还是滚动时显示（覆盖式）。
fn sdl_scrollbar_visibility() -> @ui.ScrollbarVisibility {
  if host_scrollbar_always() != 0 {
    Always
  } else {
    WhenScrolling
  }
}

///|
/// 取走原生层攒下的事件（菜单、托盘、通知、读屏动作、系统设置、原生视图），事件循环每轮调用。
fn SdlDesktop::poll_host_events(self : SdlDesktop) -> Unit {
  while true {
    let raw = host_next_event()
    if raw.length() == 0 {
      break
    }
    let text = @utf8.decode(raw) catch { _ => "" }
    let (kind, payload) = split_event(text)
    if self.io is Some(io) && io.handle(kind, payload) {
      continue
    }
    match kind {
      "menu" => self.activate_menu(payload)
      "tray_menu" => self.app.activate_tray_item(payload) |> ignore
      "tray_click" =>
        self.app.tray_clicked(if payload == "right" { Right } else { Left })
        |> ignore
      "notification" => self.app.notification_clicked(payload) |> ignore
      "locale" => self.app.set_system_locale_tags(preferred_languages())
      "reduce_motion" => self.app.set_system_reduce_motion(sdl_reduce_motion())
      "reduce_transparency" =>
        self.app.set_system_reduce_transparency(sdl_reduce_transparency())
      "text_scale" => self.app.set_system_text_scale(host_text_scale())
      "scrollers" =>
        self.app.set_scrollbar_visibility(sdl_scrollbar_visibility())
      "displays" => self.sync_displays()
      // Wayland 的标题栏双击，见 `sdl_windows.h.inc`
      "title_double_click" =>
        for host in self.hosts {
          if host.id.to_string() == payload {
            (@ui.WindowChrome::global().double_click)(host.window, self.app)
          }
        }
      "ax_action" => self.deliver_ax_action(payload)
      "view_event" => self.deliver_view_event(payload)
      "open_link" => self.open_link(payload)
      // 辅助技术开始或停止使用：各窗口 `sync_accessibility` 按 `host_ax_wanted` 订阅
      "ax_wanted" => ()
      _ => ()
    }
  }
}

///|
/// 选中菜单项。标准项没有动作也没有 `on_select`（`native`）时由宿主按桌面习惯处理，其余交给
/// `App::activate_menu_item`（分发动作、调用 `on_select`）。
fn SdlDesktop::activate_menu(self : SdlDesktop, id : String) -> Unit {
  let window = self.app.active_window()
  if self.menu_items.get(id) is Some(item) &&
    item.native &&
    item.standard is Some(standard) {
    self.native_standard(standard, window)
    return
  }
  self.app.activate_menu_item(id, window?) |> ignore
}

///|
fn SdlDesktop::native_standard(
  self : SdlDesktop,
  standard : @ui.StandardMenuItem,
  window : @ui.Window?,
) -> Unit {
  let chrome = @ui.WindowChrome::global()
  match standard {
    Quit => self.app.request_quit() |> ignore
    CloseWindow => if window is Some(window) { window.close_from_system() }
    Minimize =>
      if window is Some(window) {
        (chrome.minimize)(window, self.app)
      }
    Zoom =>
      if window is Some(window) {
        (chrome.toggle_maximize)(window, self.app)
      }
    Fullscreen =>
      if window is Some(window) && self.host_of(window) is Some(host) {
        self.run_later(() => host_window_op(host.id, 5) |> ignore)
      }
    _ => ()
  }
}

///|
/// 菜单栏、托盘有变化才同步给原生层：先看 `App::menu_token`，再比较解析后的 JSON。
fn SdlDesktop::sync_menus(self : SdlDesktop) -> Unit {
  let app = self.app
  let token = app.menu_token()
  if self.menu_token == Some(token) {
    return
  }
  self.menu_token = Some(token)
  self.menu_items.clear()
  if app.menu_bar() is Some(_) {
    let items = visible_menu_items(app.resolve_menu_bar())
    self.index_menu_items(items)
    let json = desktop_menu_json(items)
    if json != self.menu_json {
      self.menu_json = json
      host_menu_set_bar(c_string(json))
    }
  } else if !self.menu_json.is_empty() {
    self.menu_json = ""
    host_menu_clear_bar()
  }
  match app.resolve_tray() {
    Some(tray) => {
      self.index_menu_items(visible_menu_items(tray.menu))
      if self.tray_icon != Some(tray.icon) {
        self.tray_icon = Some(tray.icon)
        if tray.icon is Image(png, ..) {
          host_tray_image(png)
        }
        // 图标变了，菜单 JSON 里没有图标数据：强制重新设置
        self.tray_json = ""
      }
      let json = desktop_tray_json(tray)
      if json != self.tray_json {
        self.tray_json = json
        host_tray_set(c_string(json))
      }
    }
    None =>
      if !self.tray_json.is_empty() || self.tray_icon is Some(_) {
        self.tray_json = ""
        self.tray_icon = None
        host_tray_remove()
      }
  }
}

///|
fn SdlDesktop::index_menu_items(
  self : SdlDesktop,
  items : Array[@ui.ResolvedMenuItem],
) -> Unit {
  for item in items {
    self.menu_items[item.id] = item
    self.index_menu_items(item.children)
  }
}

///|
/// 系统通知：Windows 用托盘气泡，Linux 用 `org.freedesktop.Notifications`，点击回到
/// `Notification::on_click`。
fn post_desktop_notification(notification : @ui.Notification) -> Unit {
  host_notify_post(c_string(desktop_notification_json(notification)))
}

///|
/// 读屏的动作：`窗口\t节点\t动作码\t数值\t文字`（文字可以含制表符，所以放在最后）。动作码和
/// `ax_perform` 一致。
fn SdlDesktop::deliver_ax_action(self : SdlDesktop, payload : String) -> Unit {
  let parts = payload.split("\t").map(p => p.to_owned()).collect()
  guard parts.length() >= 4 else { return }
  guard parse_decimal(parts[0]) is Some(window_id) else { return }
  guard self.host_by_id(window_id.to_int()) is Some(host) else { return }
  guard parse_decimal_u64(parts[1]) is Some(node) else { return }
  let code = match parse_decimal(parts[2]) {
    Some(n) => n.to_int()
    None => return
  }
  let number = @string.parse_double(parts[3]) catch { _ => 0.0 }
  let text = if parts.length() > 4 { parts[4:].join("\t") } else { "" }
  ax_perform(host.window, node, code, number, text) |> ignore
}

///|
fn parse_decimal(text : String) -> Int64? {
  guard !text.is_empty() else { return None }
  let mut n : Int64 = 0L
  for c in text {
    guard c is ('0'..<='9') else { return None }
    n = n * 10L + (c.to_int() - '0'.to_int()).to_int64()
  }
  Some(n)
}

///|
fn parse_decimal_u64(text : String) -> UInt64? {
  guard !text.is_empty() else { return None }
  let mut n : UInt64 = 0UL
  for c in text {
    guard c is ('0'..<='9') else { return None }
    n = n * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
  }
  Some(n)
}

///|
/// 原生视图的事件：`窗口\t视图编号\t种类\t消息`，种类 0 已创建、1 创建失败。
fn SdlDesktop::deliver_view_event(self : SdlDesktop, payload : String) -> Unit {
  let parts = payload.split("\t").map(p => p.to_owned()).collect()
  guard parts.length() >= 3 else { return }
  guard parse_decimal(parts[0]) is Some(window_id) else { return }
  guard self.host_by_id(window_id.to_int()) is Some(host) else { return }
  let message = if parts.length() > 3 { parts[3] } else { "" }
  host.window.dispatch_platform_view_event(
    parts[1],
    if parts[2] == "0" {
      Created
    } else {
      Failed(message)
    },
  )
}

///|
/// 原生视图的命中测试（Windows 子窗口的 `WM_NCHITTEST`）：点 `(x, y)`（窗口逻辑坐标）落在某个原生
/// 视图上返回 1，并交出视图编号。
fn SdlDesktop::platform_view_hit(
  self : SdlDesktop,
  id : Int32,
  x : Double,
  y : Double,
) -> Int32 {
  guard self.host_by_id(id) is Some(host) else { return 0 }
  match
    host.window.platform_view_at({
      x: Float::from_double(x),
      y: Float::from_double(y),
    }) {
    Some(view) => {
      host_views_hit_result(c_string(view))
      1
    }
    None => 0
  }
}

///|
/// 自绘标题栏（`kit` 的 `TitleBar`）要的系统窗口操作。每个窗口按操作时传来的 `Window` 找到自己
/// 的原生窗口。窗口操作都推迟到本轮事件循环结束：拖动在 Windows 上进入系统的模态移动循环，
/// 最小化和最大化会让原生层同步改尺寸。
fn SdlDesktop::install_window_chrome(self : SdlDesktop) -> Unit {
  let chrome = @ui.WindowChrome::global()
  let op = (window : @ui.Window, code : Int32) => {
    if self.host_of(window) is Some(host) {
      let id = host.id
      self.run_later(() => host_window_op(id, code) |> ignore)
    }
  }
  chrome.start_move = (window, _) => op(window, 0)
  chrome.minimize = (window, _) => op(window, 1)
  chrome.toggle_maximize = (window, _) => op(window, 2)
  chrome.double_click = (window, _) => op(window, 2)
  chrome.is_maximized = window => {
    match self.host_of(window) {
      Some(host) => host_window_op(host.id, 3) != 0
      None => false
    }
  }
  chrome.is_fullscreen = window => {
    match self.host_of(window) {
      Some(host) => host_window_op(host.id, 4) != 0
      None => false
    }
  }
  chrome.can_minimize = true
  chrome.can_maximize = true
}

// ---- 窗口：读屏、原生视图 ----

///|
/// 读屏的订阅按辅助技术有没有在用来开关：在用才订阅语义树，不用了释放整棵树。窗口语言变了
/// 重新订阅，拿一棵按新语言翻译状态词的完整树。
fn SdlHost::sync_accessibility(self : SdlHost) -> Unit {
  let wanted = host_ax_wanted(self.id) != 0
  match self.ax_sub {
    None => if wanted { self.subscribe_accessibility() }
    Some(subscription) =>
      if !wanted {
        subscription.unsubscribe()
        self.ax_sub = None
        host_ax_reset(self.id)
      } else if self.window.locale().to_tag() != self.ax_locale {
        subscription.unsubscribe()
        self.subscribe_accessibility()
      }
  }
}

///|
fn SdlHost::subscribe_accessibility(self : SdlHost) -> Unit {
  self.ax_locale = self.window.locale().to_tag()
  self.ax_sub = Some(
    self.window.observe_accessibility(event => self.deliver_accessibility(event)),
  )
}

///|
fn SdlHost::deliver_accessibility(
  self : SdlHost,
  event : @ui.AccessibilityEvent,
) -> Unit {
  match event {
    Tree(update) =>
      host_ax_update(
        self.id,
        c_string(
          desktop_ax_update_json(
            update,
            self.title,
            @a11y.Words::of(self.window.locale()),
          ),
        ),
      )
    Announcement(text, politeness) =>
      host_ax_announce(
        self.id,
        c_string(text),
        if politeness is Assertive {
          1
        } else {
          0
        },
      )
  }
}

///|
/// 窗口画完一帧后把原生视图的变化交给原生层，在提交画面之前。
fn SdlHost::sync_platform_views(self : SdlHost) -> Unit {
  if self.window.take_platform_view_sync() is Some(sync) {
    host_views_sync(self.id, c_string(sync.to_json().stringify()))
  }
}
