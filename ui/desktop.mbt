///|
/// 主线程在下一次等待系统事件前创建原生窗口。初始化回调可以继续打开窗口。
pub struct WindowRequest {
  title : String
  width : Float
  height : Float
  minimum : (Float, Float)?
  /// 标题栏样式；`Custom` 时应用自己画标题栏，见 `TitlebarStyle`
  titlebar : TitlebarStyle
  background : @scene.Rgba
  init : (Window, App) -> Unit
  on_error : (String) -> Unit
}

///|
pub fn App::open_window(
  self : App,
  init : (Window, App) -> Unit,
  title~ : String = "Moonbow",
  width~ : Float = 800,
  height~ : Float = 600,
  minimum? : (Float, Float),
  titlebar~ : TitlebarStyle = Standard,
  background~ : @scene.Rgba = @scene.rgb(0xffffffU),
  on_error~ : (String) -> Unit = message => println("Moonbow: " + message),
) -> Unit {
  self.window_requests.push({
    title,
    width,
    height,
    titlebar,
    minimum,
    background,
    init,
    on_error,
  })
}

///|
/// 供桌面宿主取走下一个窗口请求。
pub fn App::next_window_request(self : App) -> WindowRequest? {
  if self.window_requests.is_empty() {
    None
  } else {
    Some(self.window_requests.remove(0))
  }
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
  true
}

///|
/// 只请求关闭当前窗口，宿主在完成本轮分发后释放原生资源。
pub fn Window::request_close(self : Window) -> Bool {
  if self.closing {
    return true
  }
  guard self.can_close() else { return false }
  self.closing = true
  true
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
  self.disposed = true
  self.closing = true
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
  for cleanup in self.closed {
    cleanup()
  }
  self.closed.clear()
}
