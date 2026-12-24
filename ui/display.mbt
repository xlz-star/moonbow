// 显示器：枚举、插拔通知。宿主把系统的显示器列表交给 `App::set_displays`，这里只存数据。
//
// 桌面坐标：窗口位置和显示器区域用系统自己的单位，左上角是主显示器的左上角，向右、向下为正，
// 副屏可以是负的。macOS 和 Wayland 的单位是逻辑像素，Windows 和 X11 是物理像素；一个逻辑像素
// 占多少桌面坐标是 `DisplayInfo::unit`。窗口的宽高始终是逻辑像素。整体说明见 `docs/windows.md`。

///|
/// 一台显示器。
#derive(Eq, Debug)
pub(all) struct DisplayInfo {
  /// 跨重启不变的标识，可以保存。同一台显示器换了接口可能会变
  id : String
  /// 给人看的名字，可能为空
  name : String
  /// 整体区域，桌面坐标
  bounds : @scene.Bounds
  /// 可用区域：去掉菜单栏、程序坞、任务栏，桌面坐标
  work_area : @scene.Bounds
  /// 设备像素和逻辑像素的比例
  scale : Float
  /// 一个逻辑像素占多少桌面坐标：macOS、Wayland 是 1，Windows、X11 等于 `scale`
  unit : Float
  /// 主显示器
  primary : Bool
}

///|
/// 宿主能做的窗口操作，用 `App::supports` 查询。
#derive(Eq, Debug)
pub(all) enum WindowFeature {
  /// 打开第二个窗口
  MultipleWindows
  /// 读取和设置窗口位置。Wayland 不允许应用定位窗口
  Position
  /// 改大小、最小和最大尺寸、是否可缩放
  Resize
  /// 最小化、最大化、全屏、还原
  State
  /// 置顶
  AlwaysOnTop
  /// 菜单、下拉框等弹层可以超出窗口，见 `App::set_popup_windows`
  PopupWindows
  /// 透明背景，见 `WindowBackdrop::Transparent`
  Transparent
  /// 模糊背景，见 `WindowBackdrop::Blurred`
  Blur
}

///|
/// 显示器和窗口能力在 `App` 里的状态。
priv struct Desktop {
  mut displays : Array[DisplayInfo]
  observers : Array[(Int32, (App) -> Unit)]
  /// 宿主还没启动时是 `None`
  mut features : Array[WindowFeature]?
  mut popup_windows : Bool
}

///|
fn Desktop::new() -> Desktop {
  { displays: [], observers: [], features: None, popup_windows: false, }
}

///|
/// 全部显示器，主显示器在最前。没有显示器接口的平台（移动端、网页）返回一台，区域就是应用
/// 画面；窗口画出第一帧之前是空的。
pub fn App::displays(self : App) -> Array[DisplayInfo] {
  if !self.desktop.displays.is_empty() {
    return self.desktop.displays.copy()
  }
  guard self.windows is [window, ..] else { return [] }
  let (width, height, scale) = window.last_frame
  guard width > 0.0 && height > 0.0 else { return [] }
  let bounds = @scene.Bounds::new(0.0, 0.0, width, height)
  [
    {
      id: "main",
      name: "",
      bounds,
      work_area: bounds,
      scale,
      unit: 1.0,
      primary: true,
    },
  ]
}

///|
/// 主显示器。
pub fn App::primary_display(self : App) -> DisplayInfo? {
  primary_of(self.displays())
}

///|
fn primary_of(displays : Array[DisplayInfo]) -> DisplayInfo? {
  match displays.search_by(d => d.primary) {
    Some(i) => Some(displays[i])
    None => displays.get(0)
  }
}

///|
/// 显示器增减、改分辨率、改缩放、可用区域变化时调用 `f`，在里面用 `App::displays` 取新的列表。
pub fn App::observe_displays(self : App, f : (App) -> Unit) -> Subscription {
  let key = self.next_id()
  let observers = self.desktop.observers
  observers.push((key, f))
  { cancel: Some(() => observers.retain(entry => entry.0 != key)), }
}

///|
/// 宿主在启动时和显示器变化时调用。列表没变时什么也不做。
pub fn App::set_displays(self : App, displays : Array[DisplayInfo]) -> Unit {
  guard self.desktop.displays != displays else { return }
  let first = self.desktop.displays.is_empty()
  self.desktop.displays = displays
  if first {
    return
  }
  self.update(() => {
    for window in self.windows {
      window.reposition_popups()
    }
    for entry in self.desktop.observers.copy() {
      (entry.1)(self)
    }
  })
}

///|
/// 宿主在启动时声明能做哪些窗口操作；之后发现某一项其实用不了时再设一次。不能开第二个窗口的
/// 平台上，启动之前排队的 `App::open_window` 在这里报错。
pub fn App::set_window_features(
  self : App,
  features : Array[WindowFeature],
) -> Unit {
  let popups = self.popup_windows()
  self.desktop.features = Some(features)
  if self.popup_windows() != popups {
    self.refresh_windows()
  }
  if !features.contains(MultipleWindows) {
    let requests = self.window_requests.copy()
    self.window_requests.clear()
    for request in requests {
      (request.on_error)(single_window_message)
    }
  }
}

///|
let single_window_message : String = "当前平台不支持打开新窗口"

///|
/// 当前平台能不能做这件事。不能时，对应的 `Window` 方法返回 `false`，什么也不做。在
/// `platform.run` 的回调里和之后调用才有结果，之前都是 `false`。
pub fn App::supports(self : App, feature : WindowFeature) -> Bool {
  self.desktop.features is Some(features) && features.contains(feature)
}

///|
/// 菜单、右键菜单、下拉框、组合框、弹出框和提示放不进窗口时，是否放进单独的弹层窗口、超出
/// 父窗口显示。默认关闭：弹层始终收进窗口里。平台不支持时打开也不起作用。
pub fn App::set_popup_windows(self : App, enabled : Bool) -> Unit {
  if self.desktop.popup_windows != enabled {
    self.desktop.popup_windows = enabled
    self.refresh_windows()
  }
}

///|
/// 弹层现在能不能超出窗口：应用打开了 `App::set_popup_windows`，平台也支持。
pub fn App::popup_windows(self : App) -> Bool {
  self.desktop.popup_windows && self.supports(PopupWindows)
}

// ---- 区域计算 ----

///|
/// 包含点 (`x`, `y`) 的显示器；点不在任何显示器上时是最近的那台。
fn display_at(
  displays : Array[DisplayInfo],
  x : Float,
  y : Float,
) -> DisplayInfo? {
  let mut best : DisplayInfo? = None
  let mut distance : Float = 0.0
  for display in displays {
    let b = display.bounds
    let dx = (b.x - x).max(x - b.right()).max(0.0)
    let dy = (b.y - y).max(y - b.bottom()).max(0.0)
    let d = dx * dx + dy * dy
    if best is None || d < distance {
      best = Some(display)
      distance = d
    }
  }
  best
}

///|
/// 两个区域重叠部分的面积。
fn overlap_area(a : @scene.Bounds, b : @scene.Bounds) -> Float {
  let width = a.right().min(b.right()) - a.x.max(b.x)
  let height = a.bottom().min(b.bottom()) - a.y.max(b.y)
  if width > 0.0 && height > 0.0 {
    width * height
  } else {
    0.0
  }
}

///|
/// 和 `bounds` 重叠最多的显示器；一点都不重叠时是 `None`。
fn display_overlapping(
  displays : Array[DisplayInfo],
  bounds : @scene.Bounds,
) -> DisplayInfo? {
  let mut best : DisplayInfo? = None
  let mut area : Float = 0.0
  for display in displays {
    let overlap = overlap_area(display.bounds, bounds)
    if overlap > area {
      best = Some(display)
      area = overlap
    }
  }
  best
}
