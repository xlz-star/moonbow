// 桌面的链接入口和应用级生命周期。macOS 由系统把链接发给正在运行的应用（`macos_links.c`）；Windows、
// Linux 用链接作参数启动可执行文件，已经在运行时由新进程转交（`links.h.inc`）。

///|
extern "C" fn macos_observe_links() = "gpui_mbt_macos_observe_links"

///|
extern "C" fn macos_hidden() -> Int32 = "gpui_mbt_macos_hidden"

///|
extern "C" fn host_links_manifest() -> Bytes = "gpui_host_links_manifest"

///|
extern "C" fn host_arguments() -> Bytes = "gpui_host_arguments"

///|
#borrow(id, url)
extern "C" fn host_links_claim(id : Bytes, url : Bytes) -> Int32 = "gpui_host_links_claim"

///|
extern "C" fn host_links_release() = "gpui_host_links_release"

///|
extern "C" fn sdl_minimized(id : Int32) -> Int32 = "gpui_sdl_minimized"

///|
extern "C" fn sdl_present(id : Int32) = "gpui_sdl_present"

///|
/// 构建时写在可执行文件旁边的协议列表；没有声明过、内容不对时是空的。
fn declared_schemes(manifest : Bytes) -> Array[String] {
  let text = @utf8.decode(manifest) catch { _ => return [] }
  match (@json.parse(text) catch { _ => return [] }) {
    { "version": Number(1, ..), "schemes": Array(schemes), .. } =>
      schemes.filter_map(scheme => {
        match scheme {
          String(scheme) => Some(scheme)
          _ => None
        }
      })
    _ => []
  }
}

///|
/// 系统启动应用时给的链接：可执行文件之后的第一个参数，协议是声明过的才算。
fn link_argument(arguments : Array[String], schemes : Array[String]) -> String? {
  guard arguments is [_, url, ..] && url.find(":") is Some(colon) else {
    return None
  }
  if schemes.contains(url[:colon].to_owned().to_lower()) {
    Some(url)
  } else {
    None
  }
}

///|
/// 在打开窗口之前调用。返回 `false` 表示链接已经交给正在运行的进程，这个进程该退出了。
fn begin_links(app : @ui.App) -> Bool {
  let schemes = declared_schemes(host_links_manifest())
  guard schemes is [id, ..] else { return true }
  let arguments = @utf8.decode_lossy(host_arguments())
    .split("\u{0}")
    .map(argument => argument.to_owned())
    .collect()
  let url = link_argument(arguments, schemes)
  if host_links_claim(c_string(id), c_string(url.unwrap_or(""))) != 0 {
    return false
  }
  if url is Some(url) {
    app.open_link(url)
  }
  true
}

///|
/// 别的进程交来的链接：交给应用，并把窗口带到前台。
fn SdlDesktop::open_link(self : SdlDesktop, url : String) -> Unit {
  self.app.open_link(url)
  let hosts = self.hosts
  let active = hosts.iter().find_first(host => host.window.is_active())
  let target = match active {
    Some(host) => Some(host)
    None => hosts.last()
  }
  if target is Some(host) {
    sdl_present(host.id)
  }
}

///|
/// 窗口的情况合成应用的状态：有窗口拿着键盘焦点是 `Active`，全都看不见是 `Background`。在一轮事件
/// 处理完以后算，焦点在自己的窗口之间切换时不会闪一下。
fn desktop_lifecycle(focused : Bool, hidden : Bool) -> @ui.Lifecycle {
  if focused {
    Active
  } else if hidden {
    Background
  } else {
    Inactive
  }
}

///|
/// 模态和弹层窗口跟着父窗口一起收起，系统不算它们最小化，所以不看它们。
fn is_minimized_with_parent(window : @ui.Window) -> Bool {
  window.kind() is (Modal | Popup(_))
}

///|
fn Desktop::sync_lifecycle(self : Desktop) -> Unit {
  let hosts = self.hosts
  // 正在关闭时 `ui` 已经通知过
  guard !hosts.is_empty() && !hosts.any(host => host.window.is_closing()) else {
    return
  }
  self.app.set_lifecycle(
    desktop_lifecycle(
      hosts.any(host => host.window.is_active()),
      macos_hidden() != 0 ||
      hosts.all(host => {
        is_minimized_with_parent(host.window) ||
        host.native.is_minimized().unwrap_or(false)
      }),
    ),
  )
}

///|
fn SdlDesktop::sync_lifecycle(self : SdlDesktop) -> Unit {
  let hosts = self.hosts
  guard !hosts.is_empty() && !hosts.any(host => host.window.is_closing()) else {
    return
  }
  self.app.set_lifecycle(
    desktop_lifecycle(
      hosts.any(host => host.window.is_active()),
      hosts.all(host => {
        is_minimized_with_parent(host.window) || sdl_minimized(host.id) != 0
      }),
    ),
  )
}
