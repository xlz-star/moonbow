// macOS 宿主和原生层（`macos_*.c`）的接口：外部函数、宿主事件队列、读屏订阅、原生视图同步、
// 窗口外壳（自绘标题栏用的 `WindowChrome`）。整体说明见 `docs/host-macos.md`。

///|
extern "C" fn macos_host_next_event() -> Bytes = "gpui_mbt_host_next_event"

///|
extern "C" fn macos_observe_system() = "gpui_mbt_macos_observe_system"

///|
extern "C" fn macos_scrollers_legacy() -> Int32 = "gpui_mbt_macos_scrollers_legacy"

///|
extern "C" fn macos_app_name() -> Bytes = "gpui_mbt_macos_app_name"

///|
extern "C" fn macos_title_double_click_action() -> Int32 = "gpui_mbt_macos_title_double_click_action"

///|
extern "C" fn macos_position_traffic_lights(
  ns_view : UInt64,
  x : Double,
  top : Double,
) = "gpui_mbt_macos_position_traffic_lights"

///|
#borrow(json)
extern "C" fn macos_menu_set_bar(json : Bytes) = "gpui_mbt_menu_set_bar"

///|
extern "C" fn macos_menu_clear_bar() = "gpui_mbt_menu_clear_bar"

///|
#borrow(json)
extern "C" fn macos_tray_set(json : Bytes) = "gpui_mbt_tray_set"

///|
#borrow(png)
extern "C" fn macos_tray_image(png : Bytes) = "gpui_mbt_tray_set_image"

///|
extern "C" fn macos_tray_remove() = "gpui_mbt_tray_remove"

///|
extern "C" fn macos_un_init() -> Int32 = "gpui_mbt_un_init"

///|
#borrow(json)
extern "C" fn macos_un_post(json : Bytes) = "gpui_mbt_un_post"

///|
extern "C" fn macos_ax_attach(ns_view : UInt64) = "gpui_mbt_ax_attach"

///|
extern "C" fn macos_ax_wanted(ns_view : UInt64) -> Int32 = "gpui_mbt_ax_wanted"

///|
#borrow(json)
extern "C" fn macos_ax_update(ns_view : UInt64, json : Bytes) = "gpui_mbt_ax_update"

///|
extern "C" fn macos_ax_reset(ns_view : UInt64) = "gpui_mbt_ax_reset"

///|
#borrow(text)
extern "C" fn macos_ax_announce(
  ns_view : UInt64,
  text : Bytes,
  assertive : Int32,
) = "gpui_mbt_ax_announce"

///|
extern "C" fn macos_ax_action_text() -> Bytes = "gpui_mbt_ax_action_text"

///|
#borrow(call_closure)
#owned(callback)
extern "C" fn macos_ax_install_action(
  call_closure : FuncRef[
    ((UInt64, UInt64, Int32, Double) -> Int32, UInt64, UInt64, Int32, Double) -> Int32,
  ],
  callback : (UInt64, UInt64, Int32, Double) -> Int32,
) = "gpui_mbt_ax_install_action"

///|
extern "C" fn macos_views_attach(ns_view : UInt64) = "gpui_mbt_views_attach"

///|
#borrow(json)
extern "C" fn macos_views_sync(ns_view : UInt64, json : Bytes) = "gpui_mbt_views_sync"

///|
#borrow(id)
extern "C" fn macos_views_hit_result(id : Bytes) = "gpui_mbt_views_hit_result"

///|
#borrow(call_closure)
#owned(callback)
extern "C" fn macos_views_install_hit(
  call_closure : FuncRef[
    ((UInt64, Double, Double) -> Int32, UInt64, Double, Double) -> Int32,
  ],
  callback : (UInt64, Double, Double) -> Int32,
) = "gpui_mbt_views_install_hit"

// ---- 宿主事件队列 ----

///|
/// 以第一个换行拆开：事件种类和负载。
fn split_event(text : String) -> (String, String) {
  match text.find("\n") {
    Some(i) => (text[:i].to_owned(), text[i + 1:].to_owned())
    None => (text, "")
  }
}

///|
fn parse_hex(text : String) -> UInt64 {
  let mut n : UInt64 = 0UL
  for c in text {
    let digit = match c {
      '0'..<='9' => c.to_int() - '0'.to_int()
      'a'..<='f' => c.to_int() - 'a'.to_int() + 10
      'A'..<='F' => c.to_int() - 'A'.to_int() + 10
      _ => break
    }
    n = n * 16UL + digit.to_uint64()
  }
  n
}

///|
fn Desktop::host_by_view(self : Desktop, ns_view : UInt64) -> Host? {
  for host in self.hosts {
    if host.ns_view == ns_view {
      return Some(host)
    }
  }
  None
}

///|
fn Desktop::host_of(self : Desktop, window : @ui.Window) -> Host? {
  for host in self.hosts {
    if physical_equal(host.window, window) {
      return Some(host)
    }
  }
  None
}

///|
/// 取走原生层攒下的事件（菜单、托盘、通知、系统设置、原生视图），`about_to_wait` 里调用。
fn Desktop::poll_host_events(self : Desktop) -> Unit {
  while true {
    let raw = macos_host_next_event()
    if raw.length() == 0 {
      break
    }
    let text = @utf8.decode(raw) catch { _ => "" }
    let (kind, payload) = split_event(text)
    if self.io.handle(kind, payload) {
      continue
    }
    match kind {
      "menu" => {
        let window = self.app.active_window()
        self.app.activate_menu_item(payload, window?) |> ignore
      }
      "tray_menu" => self.app.activate_tray_item(payload) |> ignore
      "tray_click" =>
        self.app.tray_clicked(if payload == "right" { Right } else { Left })
        |> ignore
      "notification" => self.app.notification_clicked(payload) |> ignore
      "locale" => self.app.set_system_locale_tags(preferred_languages())
      "scrollers" =>
        self.app.set_scrollbar_visibility(system_scrollbar_visibility())
      "view_event" => self.deliver_view_event(payload)
      "displays" => self.sync_displays()
      // 只为了唤醒事件循环，`sync_windows` 每轮都会重新读位置
      "geometry" => ()
      "open_link" => self.app.open_link(payload)
      _ => ()
    }
  }
}

///|
/// 系统设置“显示滚动条”：总是（旧式滚动条）还是滚动时显示。
fn system_scrollbar_visibility() -> @ui.ScrollbarVisibility {
  if macos_scrollers_legacy() != 0 {
    Always
  } else {
    WhenScrolling
  }
}

///|
/// 原生视图的事件：`窗口视图(十六进制)\t视图编号\t种类\t消息`，种类 0 已创建、1 创建失败。
fn Desktop::deliver_view_event(self : Desktop, payload : String) -> Unit {
  let parts = payload.split("\t").map(p => p.to_owned()).collect()
  guard parts.length() >= 3 else { return }
  guard self.host_by_view(parse_hex(parts[0])) is Some(host) else { return }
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

// ---- 菜单栏和托盘 ----

///|
/// 菜单栏、托盘有变化才同步给 AppKit：先看 `App::menu_token`，再比较解析后的 JSON。
fn Desktop::sync_menus(self : Desktop) -> Unit {
  let app = self.app
  let token = app.menu_token()
  if self.menu_token == Some(token) {
    return
  }
  self.menu_token = Some(token)
  if app.menu_bar() is Some(_) {
    let json = menu_bar_json(app.resolve_menu_bar())
    if json != self.menu_json {
      self.menu_json = json
      macos_menu_set_bar(c_string(json))
    }
  } else if !self.menu_json.is_empty() {
    self.menu_json = ""
    macos_menu_clear_bar()
  }
  match app.resolve_tray() {
    Some(tray) => {
      if self.tray_icon != Some(tray.icon) {
        self.tray_icon = Some(tray.icon)
        if tray.icon is Image(png, ..) {
          macos_tray_image(png)
        }
        // 图标变了，菜单 JSON 里没有图标数据：强制重新设置
        self.tray_json = ""
      }
      let json = tray_json(tray)
      if json != self.tray_json {
        self.tray_json = json
        macos_tray_set(c_string(json))
      }
    }
    None =>
      if !self.tray_json.is_empty() || self.tray_icon is Some(_) {
        self.tray_json = ""
        self.tray_icon = None
        macos_tray_remove()
      }
  }
}

// ---- 通知 ----

///|
/// 用 `UNUserNotificationCenter` 发通知（要求从 `.app` 里运行，见 `macos_notify.c`）。
fn post_user_notification(notification : @ui.Notification) -> Unit {
  macos_un_post(
    c_string(
      Json::object({
        "id": Json::string(notification.id),
        "title": Json::string(notification.title),
        "subtitle": Json::string(notification.subtitle),
        "body": Json::string(notification.body),
        "silent": Json::boolean(notification.silent),
      }).stringify(),
    ),
  )
}

// ---- 读屏 ----

///|
/// 读屏的订阅按辅助技术有没有在用来开关：在用才订阅语义树，不用了释放整棵树。
fn Host::sync_accessibility(self : Host) -> Unit {
  let wanted = macos_ax_wanted(self.ns_view) != 0
  match self.ax_sub {
    None =>
      if wanted {
        // NSAccessibility 没有实时区域：内容变化时框架补发公告
        self.window.set_announce_live_regions(true)
        self.ax_sub = Some(
          self.window.observe_accessibility(event => {
            self.deliver_accessibility(event)
          }),
        )
      }
    Some(subscription) =>
      if !wanted {
        subscription.unsubscribe()
        self.window.set_announce_live_regions(false)
        self.ax_sub = None
        macos_ax_reset(self.ns_view)
      }
  }
}

///|
fn Host::deliver_accessibility(
  self : Host,
  event : @ui.AccessibilityEvent,
) -> Unit {
  match event {
    Tree(update) => {
      let words = @a11y.Words::of(self.window.locale())
      macos_ax_update(self.ns_view, c_string(ax_update_json(update, words)))
    }
    Announcement(text, politeness) =>
      macos_ax_announce(
        self.ns_view,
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
/// 读屏的动作：AppKit 在处理无障碍请求时同步调用，返回动作有没有被元素处理。
fn Desktop::perform_accessibility(
  self : Desktop,
  ns_view : UInt64,
  node : UInt64,
  code : Int32,
  number : Double,
) -> Int32 {
  guard self.host_by_view(ns_view) is Some(host) else { return 0 }
  let text = if code == 5 {
    @utf8.decode(macos_ax_action_text()) catch {
      _ => ""
    }
  } else {
    ""
  }
  if ax_perform(host.window, node, code, number, text) {
    1
  } else {
    0
  }
}

// ---- 原生视图 ----

///|
/// 窗口画完一帧后把原生视图的变化交给 AppKit，在提交画面之前。
fn Host::sync_platform_views(self : Host) -> Unit {
  if self.window.take_platform_view_sync() is Some(sync) {
    macos_views_sync(self.ns_view, c_string(sync.to_json().stringify()))
  }
}

///|
/// AppKit 的命中测试：点 `(x, y)`（窗口逻辑坐标）是不是落在某个原生视图上，是的话交出
/// 视图编号。
fn Desktop::platform_view_hit(
  self : Desktop,
  ns_view : UInt64,
  x : Double,
  y : Double,
) -> Int32 {
  guard self.host_by_view(ns_view) is Some(host) else { return 0 }
  match
    host.window.platform_view_at({
      x: Float::from_double(x),
      y: Float::from_double(y),
    }) {
    Some(id) => {
      macos_views_hit_result(c_string(id))
      1
    }
    None => 0
  }
}

// ---- 窗口外壳 ----

///|
/// 推迟到本轮事件循环结束时执行（`about_to_wait`）。最小化、缩放会让 AppKit 同步发出尺寸变化
/// 事件并立刻重画；调用者可能正在更新实体（读屏动作、菜单动作、按钮回调），在里面重画会重入。
fn Desktop::run_later(self : Desktop, task : () -> Unit) -> Unit {
  self.pending.push(task)
}

///|
fn Desktop::run_deferred(self : Desktop) -> Unit {
  while !self.pending.is_empty() {
    let task = self.pending.remove(0)
    task()
  }
}

///|
/// 自绘标题栏（`kit` 的 `TitleBar`）要的系统窗口操作：拖动、最小化、缩放、全屏状态。每个
/// 窗口按操作时传来的 `Window` 找到自己的原生窗口。拖动要在鼠标事件里立刻交给系统
/// （`performWindowDragWithEvent:` 取当前事件），最小化和缩放推迟执行。
fn Desktop::install_window_chrome(self : Desktop) -> Unit {
  let chrome = @ui.WindowChrome::global()
  let toggle = (window : @ui.Window, _ : @ui.App) => {
    self.run_later(() => {
      if self.host_of(window) is Some(host) {
        host.native.set_maximized(!host.native.is_maximized())
      }
    })
  }
  let minimize = (window : @ui.Window, _ : @ui.App) => {
    self.run_later(() => {
      if self.host_of(window) is Some(host) {
        host.native.set_minimized(true)
      }
    })
  }
  chrome.start_move = (window, _) => {
    if self.host_of(window) is Some(host) {
      host.native.drag_window() catch {
        _ => ()
      }
    }
  }
  chrome.minimize = minimize
  chrome.toggle_maximize = toggle
  // 双击标题栏按系统偏好：缩放（默认）、最小化或什么也不做
  chrome.double_click = (window, app) => {
    match macos_title_double_click_action() {
      1 => minimize(window, app)
      2 => ()
      _ => toggle(window, app)
    }
  }
  chrome.is_maximized = window => {
    match self.host_of(window) {
      Some(host) => host.native.is_maximized()
      None => false
    }
  }
  chrome.is_fullscreen = window => {
    match self.host_of(window) {
      Some(host) => host.native.is_fullscreen()
      None => false
    }
  }
  chrome.can_minimize = true
  chrome.can_maximize = true
}

// ---- 触控板 ----

///|
let degrees_to_radians : Double = 0.017453292519943295

///|
/// 窗口库的手势阶段换成框架的写法。
fn trackpad_phase(phase : @core.TouchPhase) -> @ui.TrackpadPhase {
  match phase {
    Started => Begin
    Moved => Update
    Ended => End
    Cancelled => Cancel
  }
}
