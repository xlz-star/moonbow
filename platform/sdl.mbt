///|
#borrow(title)
extern "C" fn sdl_open(
  title : Bytes,
  width : Float,
  height : Float,
  custom : Bool,
) -> Bytes = "gpui_sdl_open"

///|
extern "C" fn sdl_close() = "gpui_sdl_close"

///|
extern "C" fn sdl_id() -> Int32 = "gpui_sdl_id"

///|
extern "C" fn sdl_select(id : Int32) = "gpui_sdl_select"

///|
extern "C" fn sdl_raise() = "gpui_sdl_raise"

///|
extern "C" fn sdl_minimum(width : Float, height : Float) = "gpui_sdl_minimum"

///|
#borrow(title)
extern "C" fn sdl_title(title : Bytes) = "gpui_sdl_title"

///|
#borrow(handles)
extern "C" fn sdl_handles(handles : FixedArray[UInt64]) = "gpui_sdl_handles"

///|
#borrow(size)
extern "C" fn sdl_size(size : FixedArray[Int32]) -> Float = "gpui_sdl_size"

///|
extern "C" fn sdl_now() -> Double = "gpui_sdl_now"

///|
extern "C" fn sdl_dark() -> Bool = "gpui_sdl_dark"

///|
extern "C" fn sdl_focused() -> Bool = "gpui_sdl_focused"

///|
extern "C" fn sdl_reduce_motion() -> Bool = "gpui_sdl_reduce_motion"

///|
extern "C" fn sdl_cursor(icon : Int32) = "gpui_sdl_cursor"

///|
extern "C" fn sdl_ime(enabled : Bool) = "gpui_sdl_ime"

///|
extern "C" fn sdl_ime_area(x : Float, y : Float, w : Float, h : Float) = "gpui_sdl_ime_area"

///|
#borrow(fields, coords)
extern "C" fn sdl_event(
  timeout : Int32,
  fields : FixedArray[Int32],
  coords : FixedArray[Float],
) -> Int32 = "gpui_sdl_event"

///|
extern "C" fn sdl_text() -> Bytes = "gpui_sdl_text"

///|
extern "C" fn sdl_clipboard() -> Bytes = "gpui_sdl_clipboard"

///|
#borrow(text)
extern "C" fn sdl_copy(text : Bytes) = "gpui_sdl_copy"

///|
priv struct DesktopSurface {
  window : @windowing.RawWindowHandle
  display : @windowing.RawDisplayHandle
}

///|
impl @windowing.WindowHandleProvider for DesktopSurface with fn raw_window_handle(
  self,
) {
  self.window
}

///|
impl @windowing.DisplayHandleProvider for DesktopSurface with fn raw_display_handle(
  self,
) {
  self.display
}

///|
impl @windowing.HasWindowHandle for DesktopSurface with fn window_handle(self) {
  @windowing.WindowHandle::from_provider(self)
}

///|
impl @windowing.HasDisplayHandle for DesktopSurface with fn display_handle(self) {
  @windowing.DisplayHandle::from_provider(self)
}

///|
fn desktop_surface() -> DesktopSurface raise {
  let h = FixedArray::make(4, 0UL)
  sdl_handles(h)
  guard h[1] != 0UL && h[2] != 0UL else {
    fail("SDL 没有提供 Win32、Wayland 或 X11 窗口句柄")
  }
  match h[0] {
    1UL =>
      {
        window: Win32(@windowing.Win32WindowHandle::new(h[1], hinstance=h[2])),
        display: Windows(@windowing.WindowsDisplayHandle::new()),
      }
    2UL =>
      {
        window: Wayland(@windowing.WaylandWindowHandle::new(h[1])),
        display: Wayland(@windowing.WaylandDisplayHandle::new(h[2])),
      }
    _ =>
      {
        window: Xlib(@windowing.XlibWindowHandle::new(h[1])),
        display: Xlib(
          @windowing.XlibDisplayHandle::new(Some(h[2]), h[3].to_int()),
        ),
      }
  }
}

///|
// SDL 的编辑选区按 Unicode 码点计数，输入框用 UTF-16 偏移。
fn editing_range(
  text : String,
  start : Int32,
  length : Int32,
) -> (Int32, Int32)? {
  if start < 0 {
    return None
  }
  let mut units = 0
  let mut begin = 0
  let mut index = 0
  for ch in text {
    if index >= start + length.max(0) {
      break
    }
    units += if ch.to_int() > 0xffff { 2 } else { 1 }
    if index < start {
      begin = units
    }
    index += 1
  }
  Some((begin, units))
}

///|
priv struct DesktopInput {
  fields : FixedArray[Int32]
  coords : FixedArray[Float]
  mut editing : Bool
  mut composing : Bool
  mut area : @scene.Bounds?
  mut files : Array[String]
  /// 触控板捏合（SDL3 的 pinch 事件，目前只有 Wayland 会发）
  gestures : @ui.TrackpadGestures
}

///|
fn DesktopInput::sync(self : DesktopInput, window : @ui.Window) -> Unit {
  let cursor = window.cursor_style()
  sdl_cursor(
    match cursor {
      Arrow => 0
      Pointer => 1
      Text => 2
      ResizeColumn => 3
      ResizeRow => 4
    },
  )
  let editing = window.accepts_text_input() && window.is_active()
  if window.take_ime_reset() && self.editing {
    sdl_ime(false)
    self.editing = false
    self.composing = false
  }
  if self.editing != editing {
    self.editing = editing
    self.composing = false
    self.area = None
    sdl_ime(editing)
  }
  if editing &&
    window.ime_cursor_bounds() is Some(area) &&
    self.area != Some(area) {
    self.area = Some(area)
    sdl_ime_area(area.x, area.y, area.width, area.height)
  }
}

///|
fn DesktopInput::dispatch(
  self : DesktopInput,
  kind : Int32,
  window : @ui.Window,
) -> Unit {
  let i = self.fields
  let p = self.coords
  let position : @ui.Point = { x: p[0], y: p[1], }
  let modifiers = window.modifiers()
  match kind {
    4 | 5 => {
      if kind == 4 {
        window.app().set_system_reduce_motion(sdl_reduce_motion())
        window.app().set_system_locale_tags(preferred_languages())
        window.app().set_scrollbar_visibility(sdl_scrollbar_visibility())
      }
      if kind == 5 {
        window.set_modifiers(@ui.Modifiers::none())
      }
      window.set_active(kind == 4)
    }
    6 => window.set_appearance(if sdl_dark() { Dark } else { Light })
    7 => window.mouse_exited()
    8 => window.dispatch_mouse_event(Move({ position, modifiers, }))
    9 | 10 => {
      let button : @ui.MouseButton = match i[1] {
        1 => Left
        2 => Middle
        3 => Right
        _ => Other
      }
      window.dispatch_mouse_event(
        if kind == 9 {
          Down({ position, button, modifiers, })
        } else {
          Up({ position, button, modifiers, })
        },
      )
    }
    11 =>
      window.dispatch_mouse_event(
        ScrollWheel({
          position,
          delta_x: p[2],
          delta_y: p[3],
          modifiers,
          precise: false,
          touch_phase: Moved,
        }),
      )
    12 | 13 => {
      let mods : @ui.Modifiers = {
        control: (i[0] & 1) != 0,
        alt: (i[0] & 2) != 0,
        shift: (i[0] & 4) != 0,
        platform: (i[0] & 8) != 0,
      }
      window.set_modifiers(mods)
      // 组字键由输入法处理。普通按键只分发动作，实际字符只从 TEXT_INPUT 提交一次。
      if kind == 12 && !self.composing {
        let key = @utf8.decode_lossy(sdl_text()).to_lower()
        window.dispatch_key_down({
          keystroke: { modifiers: mods, key, key_char: None, },
          is_held: i[1] != 0,
        })
        |> ignore
      }
    }
    14 => {
      self.composing = false
      window.dispatch_ime_commit(@utf8.decode_lossy(sdl_text()))
    }
    15 => {
      let text = @utf8.decode_lossy(sdl_text())
      self.composing = !text.is_empty()
      window.dispatch_ime_preedit(text, editing_range(text, i[1], i[2]))
    }
    16 => {
      self.files = []
      window.dispatch_file_drop(Entered(paths=[], position~))
    }
    17 => window.dispatch_file_drop(Pending(position~))
    18 => self.files.push(@utf8.decode_lossy(sdl_text()))
    19 =>
      if self.files.is_empty() {
        window.dispatch_file_drop(Exited)
      } else {
        window.dispatch_file_drop(Submit(paths=self.files, position~))
      }
    // 触控板捏合：`coords[2]` 是自上次事件以来的缩放比（大于 1 放大）
    22 | 23 | 24 =>
      if window.mouse_position() is Some(focal) {
        self.gestures.pinch(
          window,
          match kind {
            22 => Begin
            23 => Update
            _ => End
          },
          if kind == 23 {
            (p[2] - 1.0).to_double()
          } else {
            0.0
          },
          focal,
          sdl_now(),
        )
      }
    _ => ()
  }
}

///|
fn wait_ms(app : @ui.App, window : @ui.Window, visible : Bool) -> Int32 {
  if visible && window.is_dirty() {
    return 0
  }
  let frame = if visible { window.next_frame_at() } else { None }
  let at = match (frame, app.next_timer_at()) {
    (Some(a), Some(b)) => Some(a.min(b))
    (Some(a), None) => Some(a)
    (None, b) => b
  }
  match at {
    None => -1
    Some(at) => (at - sdl_now()).ceil().max(0.0).min(2147483647.0).to_int()
  }
}

///|
priv struct SdlHost {
  id : Int32
  window : @ui.Window
  input : DesktopInput
  renderer : @gpu.Renderer
  background : @scene.Rgba
  on_error : (String) -> Unit
  size : FixedArray[Int32]
  mut scale : Float
  mut expose : Bool
  trace : LatencyTrace?
  /// 窗口标题（读屏树的根节点名字）
  mut title : String
  /// 最近一次可见时的视口（逻辑像素），最小化时生成语义树用
  mut width : Float
  mut height : Float
  /// 读屏订阅：辅助技术在用时才有
  mut ax_sub : @ui.Subscription?
  /// 订阅时的窗口语言，读屏状态词按它翻译
  mut ax_locale : String
}

///|
fn SdlHost::open(
  app : @ui.App,
  options : @ui.WindowRequest,
  fields : FixedArray[Int32],
  coords : FixedArray[Float],
) -> SdlHost raise {
  let error = sdl_open(
    c_string(options.title),
    options.width,
    options.height,
    options.titlebar is Custom,
  )
  if error.length() != 0 {
    fail(@utf8.decode_lossy(error))
  }
  errdefer sdl_close()
  let id = sdl_id()
  // 原生层给窗口挂接读屏、原生视图容器和系统消息处理
  host_window_added()
  errdefer host_window_removed()

  if options.minimum is Some((width, height)) {
    sdl_minimum(width, height)
  }
  let size = FixedArray::make(2, 0)
  let scale = sdl_size(size)
  let renderer = @gpu.Renderer::new(
    desktop_surface(),
    physical_u32(size[0]),
    physical_u32(size[1]),
  )
  let window = @ui.Window::new(app)
  window.set_active(sdl_focused())
  window.set_appearance(if sdl_dark() { Dark } else { Light })
  let input : DesktopInput = {
    fields,
    coords,
    editing: false,
    composing: false,
    area: None,
    files: [],
    gestures: @ui.TrackpadGestures::new(),
  }
  app.update(() => (options.init)(window, app))
  {
    id,
    window,
    input,
    renderer,
    background: options.background,
    on_error: options.on_error,
    size,
    scale,
    expose: true,
    width: options.width,
    height: options.height,
    trace: latency_trace(),
    title: options.title,
    ax_sub: None,
    ax_locale: "",
  }
}

///|
fn SdlHost::close(self : SdlHost) -> Unit {
  sdl_select(self.id)
  if self.ax_sub is Some(subscription) {
    subscription.unsubscribe()
    self.ax_sub = None
  }
  self.window.dispose()
  self.renderer.release()
  host_window_removed()
  sdl_close()
}

///|
fn SdlHost::draw(self : SdlHost) -> Int32 raise {
  let window = self.window
  let size = self.size
  let input = self.input
  let renderer = self.renderer
  let expose = self.expose
  let trace = self.trace
  sdl_select(self.id)
  if window.take_activation_request() {
    sdl_raise()
  }
  if expose {
    self.scale = sdl_size(size)
    renderer.resize(physical_u32(size[0]), physical_u32(size[1]))
    input.area = None
  }
  let scale = self.scale
  let visible = size[0] > 0 && size[1] > 0
  if visible {
    self.width = Float::from_int(size[0]) / scale
    self.height = Float::from_int(size[1]) / scale
    window.advance_time() |> ignore
    if expose || window.is_dirty() {
      window.render_root(self.width, self.height, scale) |> ignore
      // 原生视图和新一帧画面在同一轮里生效
      self.sync_platform_views()
      let rendered = sdl_now()
      renderer.draw(
        window.scene(),
        window.atlas(),
        window.background().unwrap_or(self.background),
      )
      if trace is Some(t) && t.pending is Some(start) {
        t.pending = None
        t.samples.push((rendered - start, sdl_now() - start))
        if t.samples.length() % latency_report_every == 0 {
          t.report()
        }
      }
    }
  } else if self.ax_sub is Some(_) && window.is_dirty() {
    // 最小化时不呈现，但读屏要的语义树照样按最小化前的视口生成：否则空闲释放之后就再也查不到内容
    window.render_root(self.width, self.height, scale) |> ignore
  }
  input.sync(window)
  if window.take_title() is Some((title, edited)) {
    self.title = title
    sdl_title(c_string(if edited { "*" + title } else { title }))
  }
  self.expose = false
  wait_ms(window.app(), window, visible)
}

///|
fn run_sdl(app : @ui.App) -> Unit {
  let desktop = SdlDesktop::new(app)
  let hosts = desktop.hosts
  let fields = FixedArray::make(4, 0)
  let coords = FixedArray::make(4, 0.0F)
  let mut timeout = 0
  let mut initialized = false
  while true {
    while app.next_window_request() is Some(options) {
      let host = SdlHost::open(app, options, fields, coords) catch {
        err => {
          (options.on_error)(err.to_string())
          continue
        }
      }
      hosts.push(host)
      if !initialized {
        initialized = true
        setup_sdl(desktop)
      }
      timeout = 0
    }
    if hosts.is_empty() {
      break
    }
    for _ in 0..<128 {
      let kind = sdl_event(timeout, fields, coords)
      timeout = 0
      if kind == 0 {
        break
      }
      if kind == 1 {
        continue
      }
      if kind == 20 {
        app.request_quit() |> ignore
        break
      }
      // 系统语言变了（SDL 在支持变化通知的平台上发）
      if kind == 21 {
        app.set_system_locale_tags(preferred_languages())
        continue
      }
      let mut focus_changed = false
      for host in hosts {
        if kind != 6 && host.id != fields[3] {
          continue
        }
        let w = host.window
        if w.is_closing() {
          continue
        }
        match kind {
          2 => w.request_close() |> ignore
          3 => host.expose = true
          _ => {
            let dirty = w.is_dirty()
            let focus = w.focused_id()
            host.input.dispatch(kind, w)
            if host.trace is Some(t) &&
              kind >= 8 &&
              !dirty &&
              w.is_dirty() &&
              t.pending is None {
              t.pending = Some(sdl_now())
            }
            focus_changed = w.focused_id() != focus
          }
        }
      }
      if focus_changed {
        break
      }
    }
    app.poll_background() |> ignore
    // 原生层攒下的菜单、托盘、通知、读屏动作、系统设置变化
    desktop.poll_host_events()
    desktop.run_deferred()
    desktop.sync_menus()
    timeout = -1
    for i = hosts.length() - 1; i >= 0; i = i - 1 {
      let host = hosts[i]
      if host.window.is_closing() {
        hosts.remove(i).close()
        continue
      }
      host.sync_accessibility()
      let wait = host.draw() catch {
        err => {
          (host.on_error)(err.to_string())
          hosts.remove(i).close()
          continue
        }
      }
      if wait >= 0 && (timeout < 0 || wait < timeout) {
        timeout = wait
      }
    }
  }
}

///|
fn setup_sdl(desktop : SdlDesktop) -> Unit {
  let app = desktop.app
  app.set_clock(sdl_now)
  app.set_clipboard(
    () => {
      let bytes = sdl_clipboard()
      if bytes.is_empty() {
        None
      } else {
        Some(@utf8.decode_lossy(bytes))
      }
    },
    text => sdl_copy(c_string(text)),
  )
  app.set_clipboard_media(image=clipboard_image, files=clipboard_files)
  app.set_desktop(notify~, badge=set_dock_badge, attention=critical => {
    request_user_attention(critical~)
  })
  // 应用名：可执行文件名；应用可以再改
  app.set_app_name(@utf8.decode(host_app_name()) catch { _ => "" })
  // 系统通知：Windows 用托盘气泡，Linux 用 org.freedesktop.Notifications，点击回到应用；
  // 原生通知不可用时保留 `notify`（Linux 的 notify-send）
  if host_notify_init() != 0 {
    app.set_notification_sink(post_desktop_notification)
    app.set_desktop(notify=(title, body) => {
      post_desktop_notification(@ui.Notification::new(title, body))
    })
  }
  // 系统的“减少动态效果”：启动时读一次，窗口回到前台、系统设置变化时再读
  app.set_system_reduce_motion(sdl_reduce_motion())
  // 系统的语言偏好：启动时读一次，窗口回到前台、系统通知语言变化时再读；界面语言和布局方向由它定
  app.set_system_locale_tags(preferred_languages())
  // 系统“显示滚动条”：总是显示还是滚动时显示
  app.set_scrollbar_visibility(sdl_scrollbar_visibility())
  desktop.install_window_chrome()
  host_views_install_hit((callback, id, x, y) => callback(id, x, y), (id, x, y) => {
    desktop.platform_view_hit(id, x, y)
  })
}
