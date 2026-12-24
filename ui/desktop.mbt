///|
/// 主线程在下一次等待系统事件前创建原生窗口。初始化回调可以继续打开窗口。
pub struct WindowRequest {
  title : String
  width : Float
  height : Float
  minimum : (Float, Float)?
  maximum : (Float, Float)?
  resizable : Bool
  always_on_top : Bool
  /// 标题栏样式；`Custom` 时应用自己画标题栏，见 `TitlebarStyle`
  titlebar : TitlebarStyle
  background : @scene.Rgba
  backdrop : WindowBackdrop
  kind : WindowKind
  parent : Window?
  position : Point?
  display : String?
  state : WindowState
  placement : WindowPlacement?
  init : (Window, App) -> Unit
  on_error : (String) -> Unit
}

///|
/// 打开一个窗口，`init` 里设置根视图。窗口在本轮事件处理完之后创建，失败时调用 `on_error`；
/// 只有一个窗口的平台（移动端、网页）立即调用它。
///
/// 放在哪里按这个顺序决定，都没给时由系统决定：
///
/// - `placement`：上次保存的区域（`Window::placement`），自动用 `WindowPlacement::fit_to`
///   放回现在的显示器上，宽高和状态也用它的；
/// - `position`：外框左上角，桌面坐标；
/// - `display`：显示器的标识（`DisplayInfo::id`），窗口放在它的可用区域中间；
/// - `kind`：模态子窗口放在父窗口中间，弹层窗口贴在锚点旁。
///
/// `state` 是打开后的状态。`kind`、`parent` 见 `WindowKind`，父窗口关闭时子窗口一起关闭。
/// `background` 默认白色，`backdrop` 不是 `Opaque` 时默认全透明。平台不支持的选项忽略，用
/// `App::supports` 查询。
pub fn App::open_window(
  self : App,
  init : (Window, App) -> Unit,
  title~ : String = "Moonbow",
  width~ : Float = 800,
  height~ : Float = 600,
  minimum? : (Float, Float),
  maximum? : (Float, Float),
  resizable~ : Bool = true,
  always_on_top~ : Bool = false,
  titlebar~ : TitlebarStyle = Standard,
  background? : @scene.Rgba,
  backdrop~ : WindowBackdrop = Opaque,
  kind~ : WindowKind = Normal,
  parent? : Window,
  position? : Point,
  display? : String,
  state~ : WindowState = Normal,
  placement? : WindowPlacement,
  on_error~ : (String) -> Unit = message => println("Moonbow: " + message),
) -> Unit {
  if self.desktop.features is Some(features) &&
    !features.contains(MultipleWindows) {
    on_error(single_window_message)
    return
  }
  if kind is (Modal | Popup(_)) && parent is None {
    on_error("模态子窗口和弹层窗口要用 parent 指定父窗口")
    return
  }
  self.window_requests.push({
    title,
    width,
    height,
    titlebar,
    minimum,
    maximum,
    resizable,
    always_on_top,
    background: match (background, backdrop) {
      (Some(color), _) => color
      (None, Opaque) => @scene.rgb(0xffffffU)
      (None, _) => @scene.transparent
    },
    backdrop,
    kind,
    parent,
    position,
    display,
    state,
    placement,
    init,
    on_error,
  })
}

///|
/// 供桌面宿主取走下一个窗口请求。父窗口已经关闭的请求作废。
pub fn App::next_window_request(self : App) -> WindowRequest? {
  while !self.window_requests.is_empty() {
    let request = self.window_requests.remove(0)
    if request.parent is Some(parent) && parent.closing {
      (request.on_error)("父窗口已经关闭")
      continue
    }
    return Some(request)
  }
  None
}

///|
/// 宿主创建好原生窗口之后，按请求建框架的窗口并登记父子关系。
pub fn WindowRequest::create_window(self : WindowRequest, app : App) -> Window {
  let window = Window::new(app)
  window.adopt(self.kind, self.parent)
  window
}

///|
/// 关闭守卫可以据此区分退出应用和关闭单个窗口。
pub fn App::is_quit_request(self : App) -> Bool {
  self.checking_quit
}

///|
/// 先检查所有窗口。有窗口拒绝时将它带到前台，其他窗口保持打开。
pub fn App::request_quit(self : App) -> Bool {
  guard !self.checking_quit else { return false }
  self.checking_quit = true
  defer {
    self.checking_quit = false
  }
  for w in self.windows {
    if !w.closing && !w.can_close() {
      w.raise_window = true
      w.refresh()
      return false
    }
  }
  self.window_requests.clear()
  for w in self.windows {
    w.closing = true
  }
  self.set_lifecycle(Terminating)
  self.stop_tasks()
  true
}

///|
/// 只请求关闭当前窗口，宿主在完成本轮分发后释放原生资源。子窗口跟着一起关：先问子窗口的
/// 关闭守卫，有一个拒绝就都不关，并把它带到前台。
pub fn Window::request_close(self : Window) -> Bool {
  if self.closing {
    return true
  }
  let family = []
  self.family(family)
  for w in family {
    if !w.closing && !w.can_close() {
      if !physical_equal(w, self) {
        w.activate()
      }
      return false
    }
  }
  for w in family {
    w.closing = true
  }
  true
}

///|
/// 用户点了系统的关闭按钮，宿主调用。有模态子窗口开着时不关，把那个子窗口带到前台。
pub fn Window::close_from_system(self : Window) -> Unit {
  if self.is_blocked() {
    self.activate()
  } else {
    self.request_close() |> ignore
  }
}

///|
pub fn Window::is_closing(self : Window) -> Bool {
  self.closing
}

///|
pub fn Window::set_title(
  self : Window,
  title : String,
  edited~ : Bool = false,
) -> Unit {
  self.pending_title = Some((title, edited))
  self.a11y_set_title(title)
}

///|
pub fn Window::take_title(self : Window) -> (String, Bool)? {
  let title = self.pending_title
  self.pending_title = None
  title
}

///|
/// 换窗口的底色：界面没有画到的地方露出它，比如移动端状态栏和键盘后面、改窗口尺寸时
/// 刚露出来的边。没设过时是启动时传给 `run` 的 `background`。
///
/// 界面会切换深浅色时，在根视图的 `render` 里按当前主题设一次；颜色没变时什么也不做。
pub fn Window::set_background(self : Window, color : @scene.Rgba) -> Unit {
  if self.background != Some(color) {
    self.background = Some(color)
    self.request_redraw()
  }
}

///|
/// `set_background` 设置的底色，没设过时是 `None`。宿主每次呈现时读它。
pub fn Window::background(self : Window) -> @scene.Rgba? {
  self.background
}

///|
pub fn Window::take_activation_request(self : Window) -> Bool {
  let wanted = self.raise_window
  self.raise_window = false
  wanted
}

///|
/// 释放窗口独占的实体、计时器等。取消关闭时不会执行。
pub fn Window::on_closed(self : Window, cleanup : () -> Unit) -> Unit {
  if self.disposed {
    cleanup()
  } else {
    self.closed.push(cleanup)
  }
}

///|
/// 宿主摘除窗口。清除可能持有窗口或应用的监听器，解除对原生句柄的引用。
pub fn Window::dispose(self : Window) -> Unit {
  if self.disposed {
    return
  }
  let requested = self.closing
  // 关掉最后一个窗口，桌面程序随即退出：趁实体都还在的时候通知
  if requested &&
    self.app.window_requests.is_empty() &&
    self.app.windows.iter().all(w => physical_equal(w, self)) {
    self.app.set_lifecycle(Terminating)
  }
  // 附着在窗口上的文件对话框一起关掉，等着结果的代码收到取消
  for prompt in self.file_prompts.copy() {
    prompt.cancel()
  }
  self.app.abandon_drag_out(self)
  self.disposed = true
  self.closing = true
  self.orphan()
  self.app.windows.retain(w => !physical_equal(w, self))
  self.active = false
  self.on_invalidate = None
  self.close_guard = None
  self.root = None
  self.input_handler = None
  self.next_input_handler = None
  self.mouse_listeners.clear()
  self.cancel_touch()
  self.hitboxes.clear()
  self.gestures.target = None
  self.gestures.pointer = None
  self.dispatch_nodes.clear()
  self.next_dispatch_nodes.clear()
  self.deferred_draws.clear()
  self.held_keys.clear()
  self.popups.list.clear()
  self.popups.previous.clear()
  self.placement_state.observers.clear()
  self.active_observers.clear()
  self.appearance_observers.clear()
  self.a11y.observers.clear()
  self.a11y.holds = 0
  self.a11y_update_demand()
  self.focus_events.listeners.clear()
  self.focus_events.lost_listeners.clear()
  self.layout_state.nodes.clear()
  self.layout_state.next_nodes.clear()
  self.caches.entries.clear()
  self.caches.next_entries.clear()
  self.inspect_records.clear()
  self.dispose_images()
  // 在释放窗口独占的实体之前，任务的清理代码还能用它们
  self.app.cancel_window_tasks(self)
  for cleanup in self.closed {
    cleanup()
  }
  self.closed.clear()
  // 最后一个窗口按正常流程关闭，桌面程序随即退出
  if requested && self.app.windows.is_empty() {
    self.app.stop_tasks()
  }
}
