///|
#borrow(title)
extern "C" fn sdl_open(
  title : Bytes,
  width : Float,
  height : Float,
  options : Int32,
  parent : Int32,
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
extern "C" fn sdl_reduce_transparency() -> Bool = "gpui_sdl_reduce_transparency"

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
/// 按键事件里这个键打出的字符，只在按着 Ctrl 或 Super 时有。
extern "C" fn sdl_key_char() -> Bytes = "gpui_sdl_key_char"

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
        window.app().set_system_reduce_transparency(sdl_reduce_transparency())
        window.app().set_system_text_scale(host_text_scale())
        window.app().set_system_locale_tags(preferred_languages())
        window.app().set_scrollbar_visibility(sdl_scrollbar_visibility())
      }
      if kind == 5 {
        window.set_modifiers(@ui.Modifiers::none())
      }
      window.set_active(kind == 4)
    }
    6 => window.set_appearance(if sdl_dark() { Dark } else { Light })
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
    12 | 13 | 25 => {
      let mods : @ui.Modifiers = {
        control: (i[0] & 1) != 0,
        alt: (i[0] & 2) != 0,
        shift: (i[0] & 4) != 0,
        platform: (i[0] & 8) != 0,
      }
      window.set_modifiers(mods)
      guard kind != 13 else { return }
      let char = @utf8.decode_lossy(sdl_key_char())
      let keystroke : @ui.Keystroke = {
        modifiers: mods,
        key: @utf8.decode_lossy(sdl_text()).to_lower(),
        key_char: if char.is_empty() {
          None
        } else {
          Some(char)
        },
        // SDL 的扫描码就是 USB HID 的用法编号
        code: @ui.physical_key_name(i[2]),
      }
      // 组字键由输入法处理。普通按键只分发动作，实际字符只从 TEXT_INPUT 提交一次。松开总是
      // 送去，没有送到过按下的由窗口忽略
      if kind == 25 {
        window.dispatch_key_up({ keystroke, }) |> ignore
      } else if !self.composing {
        window.dispatch_key_down({ keystroke, is_held: i[1] != 0, }) |> ignore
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
    // `fields[1]` 不为 0：放在窗口里的是自己拖出去的东西，不一定有文件
    19 =>
      if self.files.is_empty() && i[1] == 0 {
        window.dispatch_file_drop(Exited)
      } else {
        window.dispatch_file_drop(
          Submit(
            paths=self.files,
            position=if i[1] == 0 {
              position
            } else {
              window.mouse_position().unwrap_or(position)
            },
          ),
        )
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
/// 离下一次要处理的时间还有多少毫秒：0 是马上画下一帧，-1 是一直等事件。`retry` 是离重建渲染器
/// 还有多久，这期间没有画面可以更新，不为重绘和动画醒来。
fn wait_ms(
  app : @ui.App,
  window : @ui.Window,
  visible : Bool,
  retry : Double?,
) -> Int32 {
  if visible && retry is None && window.is_dirty() {
    return 0
  }
  let frame = match retry {
    _ if !visible => None
    Some(ms) => Some(app.now() + ms)
    None => window.next_frame_at()
  }
  let at = match (frame, app.next_timer_at()) {
    (Some(a), Some(b)) => Some(a.min(b))
    (Some(a), None) => Some(a)
    (None, b) => b
  }
  match at {
    None => -1
    Some(at) => (at - app.now()).ceil().max(0.0).min(2147483647.0).to_int()
  }
}

///|
priv struct SdlHost {
  id : Int32
  desktop : SdlDesktop
  on_error : (String) -> Unit
  window : @ui.Window
  input : DesktopInput
  renderer : @recovery.Slot[@gpu.Renderer]
  background : @scene.Rgba
  /// 透出窗口后面的内容，见 `@ui.WindowBackdrop`
  transparent : Bool
  /// 已经呈现的帧，见 `Window::frame_count`；-1 表示要重新提交
  mut presented_frame : Int32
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
  /// 内容区的尺寸限制，逻辑像素。换到缩放不同的显示器后要重新设
  mut minimum : (Float, Float)?
  mut maximum : (Float, Float)?
  /// 一个逻辑像素占多少桌面坐标，见 `@ui.WindowGeometry`
  mut unit : Float
  /// 从什么时候起处在最大化、还原的中间状态，见 `looks_transitional`
  mut transition_since : Double?
  /// 弹层窗口（`WindowKind::Popup`）现在相对父窗口的位置
  mut popup_at : (Float, Float)?
  /// 超出窗口的弹层各自的小窗口，和它们上次同步时的帧号
  surfaces : Array[SdlSurface]
  mut surface_frame : Int32
}

///|
fn SdlHost::open(
  desktop : SdlDesktop,
  options : @ui.WindowRequest,
  fields : FixedArray[Int32],
  coords : FixedArray[Float],
) -> SdlHost raise {
  let app = desktop.app
  let parent = match (options.kind, options.parent) {
    (Modal | Popup(_), Some(parent)) =>
      match desktop.host_of(parent) {
        Some(host) => host.id
        None => 0
      }
    _ => 0
  }
  let error = sdl_open(
    c_string(options.title),
    options.width,
    options.height,
    sdl_open_options(options),
    parent,
  )
  if error.length() != 0 {
    fail(@utf8.decode_lossy(error))
  }
  errdefer sdl_close()
  let id = sdl_id()
  // 原生层给窗口挂接读屏、原生视图容器和系统消息处理
  host_window_added()
  errdefer host_window_removed()
  let window = options.create_window(app)
  errdefer window.dispose()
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
  let host : SdlHost = {
    id,
    desktop,
    on_error: options.on_error,
    window,
    input,
    transparent: options.backdrop != Opaque,
    renderer: @recovery.Slot::new(
      clock=sdl_now,
      release=renderer => renderer.release(),
      on_error=options.on_error,
    ),
    background: options.background,
    presented_frame: -1,
    size: FixedArray::make(2, 0),
    scale: 1.0,
    expose: true,
    width: options.width,
    height: options.height,
    trace: latency_trace(),
    title: options.title,
    ax_sub: None,
    ax_locale: "",
    minimum: options.minimum,
    maximum: options.maximum,
    unit: 1.0,
    transition_since: None,
    popup_at: None,
    surfaces: [],
    surface_frame: -1,
  }
  host.place(options)
  host.scale = sdl_size(host.size)
  // 第一个渲染器建不出来就不开这个窗口，报给应用
  let renderer = create_sdl_renderer(host.size, transparent=host.transparent)
  host.renderer.acquire(() => renderer) |> ignore
  window.set_active(sdl_focused())
  host
}

///|
/// 创建呈现到选中窗口的渲染器，`size` 是物理像素。
fn create_sdl_renderer(
  size : FixedArray[Int32],
  transparent~ : Bool,
) -> @gpu.Renderer raise {
  @gpu.Renderer::new(
    desktop_surface(),
    physical_u32(size[0]),
    physical_u32(size[1]),
    transparent~,
  )
}

///|
fn SdlHost::close(self : SdlHost) -> Unit {
  self.close_surfaces()
  sdl_select(self.id)
  io_drag_cancel(self.id.to_uint64())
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
/// 同步窗口状态，有变化时画一帧，返回多久之后再调用，见 `wait_ms`。
fn SdlHost::draw(self : SdlHost) -> Int32 {
  let window = self.window
  let size = self.size
  let input = self.input
  let renderer = self.renderer
  sdl_select(self.id)
  if window.take_activation_request() {
    sdl_raise()
  }
  // 窗口静止时设备也可能被移除：渲染器会唤醒事件循环，在这里取走错误
  renderer.attempt(renderer => renderer.check_frames(wait=false)) |> ignore
  if self.expose {
    self.expose = false
    self.scale = sdl_size(size)
    renderer.attempt(renderer => {
      renderer.resize(physical_u32(size[0]), physical_u32(size[1]))
    })
    |> ignore
    self.presented_frame = -1
    input.area = None
  }
  let scale = self.scale
  let visible = size[0] > 0 && size[1] > 0
  if visible {
    self.width = Float::from_int(size[0]) / scale
    self.height = Float::from_int(size[1]) / scale
    let ready = renderer.acquire(() => {
      let renderer = create_sdl_renderer(size, transparent=self.transparent)
      // 新交换链上还没有画面，窗口内容没变也要提交一次
      self.presented_frame = -1
      renderer
    })
    if ready {
      window.advance_time() |> ignore
    }
    if window.is_dirty() || self.presented_frame != window.frame_count() {
      window.render_root(self.width, self.height, scale) |> ignore
      // 原生视图和新一帧画面在同一轮里生效
      self.sync_platform_views()
      if ready {
        self.present()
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
  wait_ms(window.app(), window, visible, renderer.retry_in())
}

///|
/// 提交最近生成的一帧。失败时渲染器已经释放，下一次 `draw` 按重试节奏重建。
fn SdlHost::present(self : SdlHost) -> Unit {
  let window = self.window
  let rendered = sdl_now()
  let presented = self.renderer.present((renderer, recovering) => {
    renderer.draw(
      window.scene(),
      window.atlas(),
      window.background().unwrap_or(self.background),
    )
    if recovering {
      renderer.check_frames(wait=true)
    }
  })
  if !presented {
    return
  }
  self.presented_frame = window.frame_count()
  if self.trace is Some(t) && t.pending is Some(start) {
    t.pending = None
    t.samples.push((rendered - start, sdl_now() - start))
    if t.samples.length() % latency_report_every == 0 {
      t.report()
    }
  }
}

///|
fn run_sdl(app : @ui.App) -> Unit {
  guard begin_links(app) else { return }
  defer host_links_release()
  windows_plugins_start()
  defer windows_plugins_stop()
  // 第一个窗口的 `init` 里就可能登记定时器，要在它之前换成 SDL 的时钟
  app.set_clock(sdl_now)
  let desktop = SdlDesktop::new(app)
  let started = sdl_start()
  if started {
    desktop.features = sdl_window_features(sdl_features())
    desktop.wayland = sdl_wayland()
    desktop.positioned = desktop.features.contains(Position)
    app.set_window_features(desktop.features.copy())
    desktop.sync_displays()
    desktop.install_drag_area()
  }
  desktop.run()
  if started {
    sdl_stop()
  }
}

///|
/// 事件循环。`nested` 为真时在系统的模态循环里跑一轮就返回（Windows 的拖放）：只处理 SDL 已经
/// 收到的事件，窗口也留到外面再关。
fn SdlDesktop::run(desktop : SdlDesktop, nested~ : Bool = false) -> Unit {
  let app = desktop.app
  let hosts = desktop.hosts
  let fields = desktop.fields
  let coords = desktop.coords
  let poll = if nested { -2 } else { 0 }
  let mut timeout = poll
  while true {
    while app.next_window_request() is Some(options) {
      let host = SdlHost::open(desktop, options, fields, coords) catch {
        err => {
          (options.on_error)(err.to_string())
          continue
        }
      }
      hosts.push(host)
      if desktop.io is None {
        setup_sdl(desktop)
      }
      sdl_select(host.id)
      app.update(() => (options.init)(host.window, app))
      timeout = poll
    }
    if hosts.is_empty() {
      break
    }
    for _ in 0..<128 {
      let kind = sdl_event(timeout, fields, coords)
      timeout = poll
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
      // 键盘布局变了
      if kind == 26 {
        if desktop.io is Some(io) {
          io.refresh_layout()
        }
        continue
      }
      // 显示器增减、改分辨率、改缩放、任务栏挪动
      if kind == 27 {
        desktop.sync_displays()
        continue
      }
      let mut focus_changed = false
      for host in hosts {
        let w = host.window
        if kind != 6 && host.id != fields[3] {
          let focus = w.focused_id()
          if host.dispatch_surface_event(kind, fields[3]) {
            focus_changed = w.focused_id() != focus
            break
          }
          continue
        }
        if w.is_closing() {
          continue
        }
        match kind {
          2 => w.close_from_system()
          3 => host.expose = true
          7 => host.mouse_left()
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
    // Windows 插件工作线程完成的回复/事件：只在主线程、本轮事件处理完成后交付
    if !nested {
      windows_plugins_poll()
    }
    desktop.run_deferred()
    desktop.sync_lifecycle()
    desktop.sync_menus()
    if !nested {
      desktop.close_windows()
    }
    timeout = -1
    let wake = (ms : Int32) => {
      if ms >= 0 && (timeout < 0 || ms < timeout) {
        timeout = ms
      }
    }
    // 先更新所有窗口的位置：弹层窗口跟着父窗口走
    for host in hosts {
      host.run_commands()
      if host.sync_geometry() is Some(ms) {
        wake(ms.ceil().to_int())
      }
    }
    for i = hosts.length() - 1; i >= 0; i = i - 1 {
      let host = hosts[i]
      if host.window.is_closing() {
        // 嵌套时留到外面关；上面的回调里刚要求关闭的，下一轮就关
        wake(0)
        continue
      }
      host.follow_parent()
      host.sync_accessibility()
      wake(host.draw())
      wake(host.sync_surfaces())
    }
    if nested {
      return
    }
  }
}

///|
fn setup_sdl(desktop : SdlDesktop) -> Unit {
  let app = desktop.app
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
  desktop.io = Some(
    DesktopIo::install(
      app,
      window_of=window => {
        desktop.host_of(window).map(host => host.id.to_uint64())
      },
      // Windows 的拖放会阻塞到松手，不能在鼠标事件的更新里开始
      start_drag=start => desktop.run_later(start),
    ),
  )
  io_install_turn(callback => callback(), () => desktop.run(nested=true))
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
  // 系统的“减少动态效果”和“降低透明度”：启动时读一次，窗口回到前台、系统设置变化时再读
  app.set_system_reduce_motion(sdl_reduce_motion())
  app.set_system_reduce_transparency(sdl_reduce_transparency())
  // 系统的文字大小：读取时机同上
  app.set_system_text_scale(host_text_scale())
  // 系统的语言偏好：启动时读一次，窗口回到前台、系统通知语言变化时再读；界面语言和布局方向由它定
  app.set_system_locale_tags(preferred_languages())
  // 系统“显示滚动条”：总是显示还是滚动时显示
  app.set_scrollbar_visibility(sdl_scrollbar_visibility())
  desktop.install_window_chrome()
  host_views_install_hit((callback, id, x, y) => callback(id, x, y), (id, x, y) => {
    desktop.platform_view_hit(id, x, y)
  })
}
