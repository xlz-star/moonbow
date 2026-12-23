// 桌面外壳：应用名、系统通知（带点击回调）、窗口标题栏样式，以及菜单栏和托盘的存放处
// （数据模型在 `menu.mbt`）。这里全是平台无关的数据，宿主（platform 里的 macOS、SDL）
// 负责翻译成系统控件、把用户的操作交回来。

///|
/// 窗口标题栏的样式，`App::open_window` 和 `platform.WindowOptions` 用。
#derive(Eq, Debug)
pub(all) enum TitlebarStyle {
  /// 系统标题栏
  Standard
  /// 应用自己画标题栏（`kit` 的 `TitleBar`）：内容铺满整个窗口，系统窗口按钮的位置
  /// 由宿主保留。macOS 是透明标题栏加全尺寸内容、隐藏标题，红绿灯留在左上角；
  /// Windows、Linux 是无边框窗口（保留缩放边框和阴影）
  Custom
}

///|
/// 一条系统通知。
pub(all) struct Notification {
  /// 通知编号：同一编号的通知互相替换，点击时带回；空串时由 `post_notification`
  /// 生成
  id : String
  title : String
  /// 标题下面的一行小字，空串不显示
  subtitle : String
  body : String
  /// 为真时不播放提示音
  silent : Bool
  /// 用户点击通知时在主线程调用。应用重新启动后（通知是上一次运行发的）这个回调
  /// 已经不在了，用 `App::on_notification_click` 按编号处理
  on_click : ((App) -> Unit)?
}

///|
pub fn Notification::new(
  title : String,
  body : String,
  id~ : String = "",
  subtitle~ : String = "",
  silent~ : Bool = false,
  on_click? : (App) -> Unit,
) -> Notification {
  { id, title, subtitle, body, silent, on_click, }
}

///|
/// 桌面外壳在 `App` 里的状态。
priv struct DesktopShell {
  mut app_name : String
  mut menu_bar : Array[MenuItem]?
  /// 每次换菜单栏或要求重新计算（`App::refresh_menus`）加一
  mut menu_epoch : Int32
  mut tray : Tray?
  mut next_notification : Int32
  /// 通知编号 -> 点击回调
  notification_clicks : @hashmap.HashMap[String, (App) -> Unit]
  mut notification_observer : ((String, App) -> Unit)?
  /// 宿主接管通知的发送；没有时退回 `App::show_notification`
  mut notification_sink : ((Notification) -> Unit)?
}

///|
fn DesktopShell::new() -> DesktopShell {
  {
    app_name: "",
    menu_bar: None,
    menu_epoch: 0,
    tray: None,
    next_notification: 0,
    notification_clicks: @hashmap.HashMap([]),
    notification_observer: None,
    notification_sink: None,
  }
}

///|
/// 应用名，菜单里“关于 X”“隐藏 X”“退出 X”用它。宿主启动时按系统给的名字（macOS 的
/// 包名或进程名）设一次，应用可以再改。
pub fn App::app_name(self : App) -> String {
  self.shell.app_name
}

///|
pub fn App::set_app_name(self : App, name : String) -> Unit {
  if self.shell.app_name != name {
    self.shell.app_name = name
    self.shell.menu_epoch += 1
  }
}

///|
/// 发一条系统通知，返回它的编号。宿主支持带点击回调的通知（macOS 在 `.app` 里用
/// `UNUserNotificationCenter`）时点击会回到 `Notification::on_click` 和
/// `App::on_notification_click`；宿主不支持时退回 `App::show_notification`（只有标题
/// 和正文，没有点击）。
pub fn App::post_notification(
  self : App,
  notification : Notification,
) -> String {
  let id = if notification.id.is_empty() {
    self.shell.next_notification += 1
    "moonbow-\{self.shell.next_notification}"
  } else {
    notification.id
  }
  let notification = { ..notification, id, }
  if notification.on_click is Some(handler) {
    self.shell.notification_clicks.set(id, handler)
  } else {
    self.shell.notification_clicks.remove(id)
  }
  match self.shell.notification_sink {
    Some(sink) => sink(notification)
    None =>
      self.show_notification(
        notification.title,
        if notification.subtitle.is_empty() {
          notification.body
        } else {
          notification.subtitle + "\n" + notification.body
        },
      )
  }
  id
}

///|
/// 登记一个按编号处理通知点击的函数。通知可能是上一次运行发出的（应用被点击通知
/// 启动），这时 `Notification::on_click` 已经没有了，只有这个函数收得到。
pub fn App::on_notification_click(
  self : App,
  handler : (String, App) -> Unit,
) -> Unit {
  self.shell.notification_observer = Some(handler)
}

///|
/// 宿主接管通知的发送（平台层接入系统通知时调用）。
pub fn App::set_notification_sink(
  self : App,
  sink : (Notification) -> Unit,
) -> Unit {
  self.shell.notification_sink = Some(sink)
}

///|
/// 宿主在用户点击通知时调用，主线程。先调用发通知时给的回调，再调用
/// `on_notification_click` 登记的函数；返回有没有人处理。
pub fn App::notification_clicked(self : App, id : String) -> Bool {
  let handler = self.shell.notification_clicks.get(id)
  self.shell.notification_clicks.remove(id)
  let observer = self.shell.notification_observer
  if handler is None && observer is None {
    return false
  }
  self.update(() => {
    if handler is Some(f) {
      f(self)
    }
    if observer is Some(f) {
      f(id, self)
    }
  })
  true
}
