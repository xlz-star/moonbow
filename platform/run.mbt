///|
/// 窗口选项。尺寸单位是逻辑像素；`background` 是根视图没有覆盖到的区域的颜色；
/// `titlebar` 为 `Custom` 时应用自己画标题栏（`kit` 的 `TitleBar`），系统的标题栏变透明、
/// 内容铺满整个窗口。其余字段的含义和 `@ui.App::open_window` 的同名参数相同，`placement` 传上次
/// 用 `Window::placement` 保存的区域，窗口回到原处，见 `docs/windows.md`。
pub(all) struct WindowOptions {
  title : String
  width : Float
  height : Float
  background : @scene.Rgba
  titlebar : @ui.TitlebarStyle
  minimum : (Float, Float)?
  maximum : (Float, Float)?
  resizable : Bool
  always_on_top : Bool
  backdrop : @ui.WindowBackdrop
  position : @ui.Point?
  display : String?
  state : @ui.WindowState
  placement : @ui.WindowPlacement?
}

///|
pub fn WindowOptions::new(
  title~ : String = "Moonbow",
  width~ : Float = 800.0,
  height~ : Float = 600.0,
  background? : @scene.Rgba,
  titlebar~ : @ui.TitlebarStyle = Standard,
  minimum? : (Float, Float),
  maximum? : (Float, Float),
  resizable~ : Bool = true,
  always_on_top~ : Bool = false,
  backdrop~ : @ui.WindowBackdrop = Opaque,
  position? : @ui.Point,
  display? : String,
  state~ : @ui.WindowState = Normal,
  placement? : @ui.WindowPlacement,
) -> WindowOptions {
  {
    title,
    width,
    height,
    background: match (background, backdrop) {
      (Some(color), _) => color
      (None, Opaque) => @scene.rgb(0xFFFFFFU)
      (None, _) => clear_color
    },
    titlebar,
    minimum,
    maximum,
    resizable,
    always_on_top,
    backdrop,
    position,
    display,
    state,
    placement,
  }
}

///|
/// 平台层：把 macOS 窗口事件翻译成框架的事件交给 `@ui.Window`，
/// 窗口变脏时请求重绘，重绘时画出根视图并用 GPU 呈现。
priv struct Host {
  app : @ui.App
  desktop : Desktop
  /// 弹层窗口要在绘制之后创建
  event_loop : @macos.ActiveEventLoop
  on_error : (String) -> Unit
  /// 图层现在的底色，见 `Window::set_background`
  mut background : @scene.Rgba
  /// 透出窗口后面的内容，见 `@ui.WindowBackdrop`
  transparent : Bool
  native : @macos.Window
  renderer : @recovery.Slot[@gpu.MetalRenderer]
  window : @ui.Window
  /// 正在生成一帧，见 `Desktop::open` 里的 `on_invalidate`
  mut drawing : Bool
  /// CAMetalLayer 仍显示这一帧时，排队请求和系统通知只提交一次。
  mut presented_frame : Int32
  mut cursor : @ui.CursorStyle
  /// 已向系统开启输入法
  mut ime_enabled : Bool
  /// 上次上报给输入法的光标矩形（逻辑像素）
  mut ime_area : @scene.Bounds?
  /// 设置了环境变量 `GPUI_MBT_TRACE_LATENCY` 时统计输入到呈现的延迟
  trace : LatencyTrace?
  /// 窗口的内容视图（`NSView` 指针），原生层按它找到这个窗口的读屏树、原生视图容器
  ns_view : UInt64
  /// 触控板的捏合和旋转
  gestures : @ui.TrackpadGestures
  /// 读屏订阅：辅助技术在用时才有
  mut ax_sub : @ui.Subscription?
  /// 还没执行的窗口操作，见 `Host::run_commands`
  commands : Array[@ui.WindowCommand]
  /// 正被模态子窗口挡住
  mut blocked : Bool
  /// 超出窗口的弹层各自的小窗口，和它们上次同步时的帧号
  surfaces : Array[SurfaceHost]
  mut surface_frame : Int32
}

///|
priv struct Desktop {
  app : @ui.App
  hosts : Array[Host]
  /// 剪贴板、文件对话框、拖到别的应用，见 `desktop_io.mbt`
  io : DesktopIo
  mut displays : Array[@ui.DisplayInfo]
  /// 上次同步给 AppKit 的菜单栏、托盘（比较后才重新设置）
  mut menu_token : @ui.MenuToken?
  mut menu_json : String
  mut tray_json : String
  mut tray_icon : @ui.TrayIcon?
  /// 推迟到本轮事件循环结束时执行的窗口操作，见 `Desktop::run_later`
  pending : Array[() -> Unit]
}

///|
/// 输入延迟统计：从输入事件让窗口变脏，到这一帧画完、交给系统合成器（`present`
/// 返回）。之后还要等合成器在下一次垂直同步时上屏，不在统计范围内。
priv struct LatencyTrace {
  /// 还没画出来的最早一次输入的时间
  mut pending : Double?
  /// (输入到画完元素树, 输入到 present 返回)，毫秒
  samples : Array[(Double, Double)]
}

///|
/// 每攒够这么多次就打印一次统计。
let latency_report_every : Int32 = 30

///|
/// 打开初始窗口，事件循环持续到最后一个窗口关闭。后续窗口用 App::open_window。
/// 通常在里面创建根视图实体并交给 `window.set_root`。必须在主线程调用。
pub fn run(
  app : @ui.App,
  options : WindowOptions,
  init : (@ui.Window, @ui.App) -> Unit,
) -> Unit {
  if @worker_host.refuse_ui() {
    return
  }
  if @host.MACOS {
    app.set_window_features(macos_window_features)
  }
  app.open_window(
    init,
    title=options.title,
    width=options.width,
    height=options.height,
    background=options.background,
    titlebar=options.titlebar,
    minimum?=options.minimum,
    maximum?=options.maximum,
    resizable=options.resizable,
    always_on_top=options.always_on_top,
    backdrop=options.backdrop,
    position?=options.position,
    display?=options.display,
    state=options.state,
    placement?=options.placement,
  )
  if !@host.MACOS {
    run_sdl(app)
    return
  }
  app.set_clipboard(() => @clipboard.read_text().unwrap_or(None), text => {
    @clipboard.write_text(text) |> ignore
  })
  app.set_clipboard_media(image=clipboard_image, files=clipboard_files)
  let hosts : Array[Host] = []
  let io = DesktopIo::install(
    app,
    window_of=window => {
      hosts
      .iter()
      .find_first(host => physical_equal(host.window, window))
      .map(host => host.ns_view)
    },
    // 系统拖放由事件循环驱动，不阻塞；要在鼠标事件里开始，AppKit 取当前事件
    start_drag=start => start(),
  )
  app.set_desktop(notify~, badge=set_dock_badge, attention=critical => {
    request_user_attention(critical~)
  })
  // 应用名：包里的显示名，没有包时是进程名；应用可以再改
  app.set_app_name(@utf8.decode(macos_app_name()) catch { _ => "" })
  // 系统通知：从 `.app` 里运行时用通知中心（显示在应用名下，点击回到应用），裸可执行文件
  // 没有 bundle，保留 osascript 的回退（见 `macos_notify.c`）
  if macos_un_init() != 0 {
    app.set_notification_sink(post_user_notification)
    app.set_desktop(notify=(title, body) => {
      post_user_notification(@ui.Notification::new(title, body))
    })
  }
  // 与 `ControlFlow::WaitUntil` 同一时间基，定时重绘直接用请求的时间
  app.set_clock(macos_now_ms)
  // 系统的“减少动态效果”和“降低透明度”：启动时读一次，窗口回到前台时再读（用户可能刚改过）
  app.set_system_reduce_motion(macos_reduce_motion() != 0)
  app.set_system_reduce_transparency(macos_reduce_transparency() != 0)
  // 系统的语言偏好：启动时读一次，窗口回到前台时再读。界面语言、布局方向（阿拉伯语、
  // 希伯来语等从右往左）都由它定；应用自己选过语言、设置过布局方向的不覆盖
  app.set_system_locale_tags(preferred_languages())
  // 系统“显示滚动条”：总是显示还是滚动时显示；变化时由 `scrollers` 事件更新
  app.set_scrollbar_visibility(system_scrollbar_visibility())
  // 语言、滚动条样式变化时原生层投递事件，在 `about_to_wait` 里处理
  macos_observe_system()
  // 显示器变化、全屏动画结束也投递事件
  macos_observe_windows()
  macos_observe_links()
  // 后台任务完成时唤醒事件循环，在 `about_to_wait` 里交付结果
  macos_install_background_waker()
  let event_loop = @macos.EventLoop::EventLoop()
  let desktop : Desktop = {
    app,
    hosts,
    io,
    displays: [],
    menu_token: None,
    menu_json: "",
    tray_json: "",
    tray_icon: None,
    pending: [],
  }
  macos_ax_install_action(
    (callback, view, node, code, number) => callback(view, node, code, number),
    (view, node, code, number) => {
      desktop.perform_accessibility(view, node, code, number)
    },
  )
  macos_views_install_hit((callback, view, x, y) => callback(view, x, y), (
    view,
    x,
    y,
  ) => desktop.platform_view_hit(view, x, y))
  desktop.install_window_chrome()
  desktop.sync_displays()
  event_loop.run_app(desktop)
}

///|
fn physical_u32(value : Int32) -> UInt32 {
  if value <= 0 {
    0U
  } else {
    value.reinterpret_as_uint()
  }
}

///|
/// 创建呈现到 `native` 的渲染器，尺寸取窗口当前的大小。
fn create_metal_renderer(
  native : @macos.Window,
  background : @scene.Rgba,
  transparent : Bool,
) -> @gpu.MetalRenderer raise {
  let size = native.surface_size()
  let renderer = @gpu.MetalRenderer::new(
    native,
    physical_u32(size.width()),
    physical_u32(size.height()),
    transparent~,
  )
  errdefer renderer.release()
  configure_layer(native, background, transparent)
  renderer
}

///|
impl @macos.ApplicationHandler for Desktop with fn can_create_surfaces(
  self,
  event_loop,
) {
  self.sync_windows(event_loop)
  // 启动应用的链接这时已经到了，在画第一帧之前交付
  self.poll_host_events()
  self.app.poll_background() |> ignore
}

///|
fn Desktop::open(
  self : Desktop,
  event_loop : @macos.ActiveEventLoop,
  options : @ui.WindowRequest,
) -> Unit raise {
  let transparent = options.backdrop != Opaque
  let platform_attrs = @core.PlatformWindowAttributes::default().with_panel_behavior(
    match options.kind {
      Normal | Modal => Window
      Floating(focusable=true) => Panel
      Floating(focusable=false) | Popup(_) => NonactivatingPanel
    },
  )
  // 自绘标题栏：标题栏透明、内容铺满整个窗口、隐藏系统画的标题，红绿灯留在左上角。窗口库
  // 创建窗口时会按 `titlebar_hidden` 统一设置这三项（单独设置会被它覆盖），所以先用这一个，再单独把透明标题栏设回去
  let platform_attrs = if options.titlebar is Custom {
    platform_attrs.with_titlebar_hidden(true).with_titlebar_transparent(true)
  } else {
    platform_attrs
  }
  // 摆好位置、设好种类以后才显示，见 `Host::place`
  let attrs = @core.WindowAttributes::default()
    .with_title(options.title)
    .with_visible(false)
    .with_resizable(options.resizable)
    .with_platform_attributes(platform_attrs)
    .with_surface_size(
      @dpi.LogicalSize::LogicalSize(
        options.width.to_double(),
        options.height.to_double(),
      ).into_size(),
    )
  let native = event_loop.try_create_window(attrs)
  errdefer native.drop()
  let ns_view = native.content_view_handle()
  macos_setup_window(
    ns_view,
    macos_kind(options.kind),
    options.always_on_top,
    transparent,
  )
  if options.backdrop is (Blurred | Mica) {
    native.set_blur(true)
  }
  let renderer = create_metal_renderer(native, options.background, transparent)
  errdefer renderer.release()
  if options.titlebar is Custom {
    // 红绿灯在标题栏（34 高）里垂直居中，第一颗离窗口左边 13
    macos_position_traffic_lights(ns_view, 13.0, 34.0)
  }
  let window = options.create_window(self.app)
  // 系统外观：窗口没有单独设置时，`theme` 就是系统的浅色或深色
  window.set_appearance(appearance(native.theme()))
  let host : Host = {
    app: self.app,
    desktop: self,
    event_loop,
    on_error: options.on_error,
    transparent,
    native,
    renderer: @recovery.Slot::new(
      current=renderer,
      clock=macos_now_ms,
      release=renderer => renderer.release(),
      on_error=options.on_error,
    ),
    window,
    background: options.background,
    cursor: Arrow,
    drawing: false,
    presented_frame: -1,
    ime_enabled: false,
    ime_area: None,
    trace: latency_trace(),
    ns_view,
    gestures: @ui.TrackpadGestures::new(),
    ax_sub: None,
    commands: [],
    blocked: false,
    surfaces: [],
    surface_frame: -1,
  }
  // 等待重建渲染器时没有垂直同步来限速，绘制中途又标脏的留到重建之后再画，否则会空转
  window.on_invalidate(() => {
    if !(host.drawing && host.renderer.is_waiting()) {
      native.request_redraw()
    }
  })
  self.hosts.push(host)
  macos_ax_attach(ns_view)
  macos_views_attach(ns_view)
  host.place(options)
  // 摆放时窗口可能换了大小或换到另一台显示器
  host.resize_renderer()
  window.set_active(native.has_focus())
  self.app.update(() => (options.init)(window, self.app))
  native.request_redraw()
}

///|
fn latency_trace() -> LatencyTrace? {
  if @env.get_env_var("GPUI_MBT_TRACE_LATENCY") is Some(_) {
    Some({ pending: None, samples: [], })
  } else {
    None
  }
}

///|
impl @macos.ApplicationHandler for Desktop with fn window_event(
  self,
  _,
  id,
  event,
) {
  for host in self.hosts {
    if host.window.is_closing() {
      continue
    }
    if host.native.id() == id {
      host.dispatch(event)
      return
    }
    for surface in host.surfaces {
      if surface.native.id() == id {
        if surface.id >= 0 && is_pointer_event(event) {
          host.dispatch(event, surface~)
        }
        return
      }
    }
  }
}

///|
/// 弹层窗口上只有鼠标、触控板和拖放的事件要交给父窗口，其余（大小、焦点、重绘）由
/// `Host::sync_surfaces` 自己管。
fn is_pointer_event(event : @core.WindowEvent) -> Bool {
  event
  is (PointerMoved(_, _, _, _)
  | PointerLeft(_, _, _, _)
  | PointerButton(_, _, _, _, _)
  | MouseWheel(_, _, _)
  | PinchGesture(_, _, _)
  | RotationGesture(_, _, _)
  | DragEntered(_, _)
  | DragMoved(_)
  | DragDropped(_, _)
  | DragLeft(_))
}

///|
/// 绘制区改成窗口现在的大小。
fn Host::resize_renderer(self : Host) -> Unit {
  let size = self.native.surface_size()
  self.renderer.attempt(renderer => {
    renderer.resize(physical_u32(size.width()), physical_u32(size.height()))
  })
  |> ignore
}

///|
/// `surface` 是事件所在的弹层窗口，位置换算成父窗口的窗口坐标。
fn Host::dispatch(
  self : Host,
  event : @core.WindowEvent,
  surface? : SurfaceHost,
) -> Unit {
  let native = self.native
  let window = self.window
  let (scale, origin_x, origin_y) = match surface {
    Some(surface) =>
      (
        Float::from_double(surface.native.scale_factor()),
        surface.bounds.x,
        surface.bounds.y,
      )
    None => (Float::from_double(native.scale_factor()), 0.0, 0.0)
  }
  let point = (p : @dpi.PhysicalPositionF64) => @ui.Point::{
    x: Float::from_double(p.x) / scale + origin_x,
    y: Float::from_double(p.y) / scale + origin_y,
  }
  let modifiers = window.modifiers()
  let was_dirty = window.is_dirty()
  let focus = window.focused_id()
  let is_input = event
    is (KeyboardInput(_, _, _)
    | Ime(_)
    | PointerButton(_, _, _, _, _)
    | PointerMoved(_, _, _, _)
    | MouseWheel(_, _, _))
  match event {
    CloseRequested => {
      window.close_from_system()
      return
    }
    Moved(_) => self.sync_geometry()
    SurfaceResized(_) | ScaleFactorChanged(_, _) => {
      self.resize_renderer()
      self.sync_geometry()
      // 当场画出新尺寸的一帧：AppKit 在改尺寸的回调里等绘制完成，等到下一轮
      // 事件循环再画，窗口会先以新尺寸显示旧画面
      self.presented_frame = -1
      window.refresh()
      self.redraw()
    }
    RedrawRequested => self.redraw()
    ModifiersChanged(m) =>
      window.set_modifiers({
        control: m.control_key(),
        alt: m.alt_key(),
        shift: m.shift_key(),
        platform: m.meta_key(),
      })
    PointerMoved(_, position, _, _) =>
      window.dispatch_mouse_event(
        Move({ position: point(position), modifiers, }),
      )
    PointerLeft(_, _, _, _) =>
      if self.surfaces.is_empty() || !self.contains_mouse() {
        window.mouse_exited()
      }
    PointerButton(_, state, position, _, Mouse(button)) => {
      let button : @ui.MouseButton = match button {
        Left => Left
        Right => Right
        Middle => Middle
        _ => Other
      }
      let position = point(position)
      window.dispatch_mouse_event(
        if state.is_pressed() {
          Down({ button, position, modifiers, })
        } else {
          Up({ button, position, modifiers, })
        },
      )
    }
    MouseWheel(_, delta, phase) =>
      if window.mouse_position() is Some(position) {
        // 按行滚动时一行按 20 逻辑像素算；普通鼠标滚轮按行滚动，不是精确的滚动
        let (delta_x, delta_y, precise) = match delta {
          LineDelta(x, y) =>
            (Float::from_double(x) * 20.0, Float::from_double(y) * 20.0, false)
          PixelDelta(p) =>
            (
              Float::from_double(p.x) / scale,
              Float::from_double(p.y) / scale,
              true,
            )
        }
        window.dispatch_mouse_event(
          ScrollWheel({
            position,
            delta_x,
            delta_y,
            modifiers,
            precise,
            touch_phase: scroll_phase(phase),
          }),
        )
      }
    KeyboardInput(_, key_event, _) =>
      if keystroke(key_event, modifiers) is Some(keystroke) {
        if key_event.state().is_pressed() {
          window.dispatch_key_down({ keystroke, is_held: key_event.repeat(), })
          |> ignore
        } else {
          window.dispatch_key_up({ keystroke, }) |> ignore
        }
      }
    Ime(Preedit(text, cursor)) =>
      window.dispatch_ime_preedit(
        text,
        cursor.map(r => {
          (utf16_offset(text, r.start()), utf16_offset(text, r.end()))
        }),
      )
    Ime(Commit(text)) => window.dispatch_ime_commit(text)
    Ime(DeleteSurrounding(before, after)) =>
      window.dispatch_ime_delete_surrounding(before, after)
    Focused(focused) => {
      if focused {
        self.app.set_system_reduce_motion(macos_reduce_motion() != 0)
        self.app.set_system_reduce_transparency(
          macos_reduce_transparency() != 0,
        )
        self.app.set_system_locale_tags(preferred_languages())
      }
      window.set_active(focused)
    }
    DragEntered(paths, position) =>
      window.dispatch_file_drop(Entered(paths~, position=point(position)))
    DragMoved(position) =>
      window.dispatch_file_drop(Pending(position=point(position)))
    DragDropped(paths, position) =>
      window.dispatch_file_drop(Submit(paths~, position=point(position)))
    DragLeft(_) => window.dispatch_file_drop(Exited)
    // 触控板捏合、旋转：焦点是鼠标指针所在的位置（窗口库的事件不带位置）
    PinchGesture(_, magnification, phase) =>
      if window.mouse_position() is Some(focal) {
        self.gestures.pinch(
          window,
          trackpad_phase(phase),
          magnification,
          focal,
          macos_now_ms(),
        )
      }
    RotationGesture(_, degrees, phase) =>
      if window.mouse_position() is Some(focal) {
        // 系统给的是逆时针为正的角度，框架用顺时针为正的弧度
        self.gestures.rotate(
          window,
          trackpad_phase(phase),
          -degrees * degrees_to_radians,
          focal,
          macos_now_ms(),
        )
      }
    ThemeChanged(theme) => window.set_appearance(appearance(Some(theme)))
    _ => ()
  }
  if self.trace is Some(trace) &&
    is_input &&
    !was_dirty &&
    window.is_dirty() &&
    trace.pending is None {
    trace.pending = Some(macos_now_ms())
  }
  // 同一批按键可能先打开编辑器，再送来后续字符。先画出新焦点的输入处理器，
  // 再同步原生输入法，避免按旧帧关掉输入法或漏掉下一个字符。
  // interpretKeyEvents 里的组字也直接重绘，避免再多等半帧。
  if is_input &&
    (event is Ime(_) || window.focused_id() != focus) &&
    window.is_dirty() {
    self.redraw()
  }
  if window.is_closing() {
    return
  }
  self.sync_cursor(native, window)
  self.sync_ime(native, window)
}

///|
/// 按窗口当前尺寸画出根视图并呈现。
fn Host::redraw(self : Host) -> Unit {
  let native = self.native
  let window = self.window
  let scale = Float::from_double(native.scale_factor())
  let size = native.surface_size()
  let ready = self.renderer.acquire(() => {
    let renderer = create_metal_renderer(
      native,
      self.background,
      self.transparent,
    )
    // 新图层上还没有画面，窗口内容没变也要提交一次
    self.presented_frame = -1
    renderer
  })
  self.drawing = true
  window.render_root(
    Float::from_int(size.width()) / scale,
    Float::from_int(size.height()) / scale,
    scale,
  )
  |> ignore
  self.drawing = false
  // 原生视图的变化和这一帧画面一起生效，在提交画面之前
  self.sync_platform_views()
  if !ready || self.presented_frame == window.frame_count() {
    return
  }
  let rendered = macos_now_ms()
  native.pre_present_notify()
  let presented = self.renderer.present((renderer, recovering) => {
    if window.background() is Some(color) && color != self.background {
      self.background = color
      configure_layer(native, color, self.transparent)
    }
    renderer.draw(window.scene(), window.atlas(), self.background)
    if recovering {
      renderer.check_frames(wait=true)
    }
  })
  // 失败时由 `sync_windows` 安排重建
  if !presented {
    return
  }
  self.presented_frame = window.frame_count()
  if self.trace is Some(trace) && trace.pending is Some(input) {
    trace.pending = None
    trace.samples.push((rendered - input, macos_now_ms() - input))
    if trace.samples.length() % latency_report_every == 0 {
      trace.report()
    }
  }
}

///|
fn LatencyTrace::report(self : LatencyTrace) -> Unit {
  let stat = (values : Array[Double]) => {
    let sorted = values.copy()
    sorted.sort()
    let n = sorted.length()
    let f = (ms : Double) => ((ms * 10.0).round() / 10.0).to_string()
    "p50 \{f(sorted[n / 2])} ms, p95 \{f(sorted[n * 95 / 100])} ms, max \{f(sorted[n - 1])} ms"
  }
  println(
    "Moonbow 输入延迟（\{self.samples.length()} 次）：到画完 \{stat(self.samples.map(s => s.0))}；到 present 返回 \{stat(self.samples.map(s => s.1))}",
  )
}

///|
extern "C" fn macos_take_quit() -> Bool = "gpui_mbt_macos_take_quit"

///|
fn Desktop::sync_windows(
  self : Desktop,
  event_loop : @macos.ActiveEventLoop,
) -> Unit {
  while self.app.next_window_request() is Some(request) {
    self.open(event_loop, request) catch {
      err => (request.on_error)(err.to_string())
    }
  }
  self.close_windows()
  self.sync_blocked()
  for host in self.hosts {
    host.run_commands()
    host.sync_geometry()
  }
  let mut wake = self.app.next_timer_at()
  for i = self.hosts.length() - 1; i >= 0; i = i - 1 {
    let host = self.hosts[i]
    let w = host.window
    host.follow_parent()
    host.sync_surfaces()
    if w.take_activation_request() {
      host.native.focus_window()
    }
    if w.take_title() is Some((title, edited)) {
      host.native.set_title(title)
      host.native.set_document_edited(edited)
    }
    // 窗口静止时也可能出错：渲染器会唤醒事件循环，在这里取走错误
    host.renderer.attempt(renderer => renderer.check_frames(wait=false))
    |> ignore
    for surface in host.surfaces {
      surface.renderer.attempt(renderer => renderer.check_frames(wait=false))
      |> ignore
      if surface.renderer.retry_in() is Some(ms) {
        let at = macos_now_ms() + ms
        wake = Some(at.min(wake.unwrap_or(at)))
      }
    }
    match host.renderer.retry_in() {
      Some(ms) if ms > 0.0 => {
        let at = macos_now_ms() + ms
        wake = Some(at.min(wake.unwrap_or(at)))
      }
      Some(_) => host.native.request_redraw()
      None =>
        if w.next_frame_at() is Some(at) && !w.advance_time() {
          wake = Some(at.min(wake.unwrap_or(at)))
        }
    }
  }
  if self.hosts.is_empty() {
    event_loop.exit()
    return
  }
  match wake {
    Some(at) => event_loop.set_control_flow(WaitUntil(at.ceil().to_int64()))
    None => event_loop.set_control_flow(Wait)
  }
}

///|
impl @macos.ApplicationHandler for Desktop with fn about_to_wait(
  self,
  event_loop,
) {
  if macos_take_quit() {
    self.app.request_quit() |> ignore
  }
  self.poll_host_events()
  self.app.poll_background() |> ignore
  self.run_deferred()
  self.sync_lifecycle()
  self.sync_windows(event_loop)
  self.sync_menus()
  for host in self.hosts {
    host.sync_accessibility()
  }
}

///|
extern "C" fn macos_now_ms() -> Double = "gpui_mbt_macos_now_ms"

///|
extern "C" fn macos_reduce_motion() -> Int32 = "gpui_mbt_macos_reduce_motion"

///|
extern "C" fn macos_reduce_transparency() -> Int32 = "gpui_mbt_macos_reduce_transparency"

///|
extern "C" fn macos_install_background_waker() = "gpui_mbt_macos_install_background_waker"

///|
#borrow(ns_view)
extern "C" fn macos_configure_layer(
  ns_view : UInt64,
  r : Double,
  g : Double,
  b : Double,
  a : Double,
) = "gpui_mbt_macos_configure_layer"

///|
/// 改尺寸时露出的区域显示图层底色，见 `macos_native.c`。透明窗口的底色已经画在画面里，图层再有
/// 底色会叠加两次。
fn configure_layer(
  native : @macos.Window,
  background : @scene.Rgba,
  transparent : Bool,
) -> Unit raise {
  let background = if transparent { clear_color } else { background }
  if @windowing.HasWindowHandle::window_handle(native).as_raw()
    is AppKit(handle) {
    macos_configure_layer(
      handle.ns_view(),
      background.r.to_double(),
      background.g.to_double(),
      background.b.to_double(),
      background.a.to_double(),
    )
  }
}

///|
/// 有获得焦点的输入框时开启输入法，并把光标矩形告诉输入法以摆放候选框。
fn Host::sync_ime(
  self : Host,
  native : @macos.Window,
  window : @ui.Window,
) -> Unit {
  let wanted = window.accepts_text_input()
  if wanted != self.ime_enabled {
    self.ime_enabled = wanted
    self.ime_area = None
    native.set_ime_allowed(wanted)
  }
  // 元素已接受预编辑文字：关一下输入法让它丢掉这次组字，再重新开启
  if window.take_ime_reset() && wanted {
    native.set_ime_allowed(false)
    native.set_ime_allowed(true)
    self.ime_area = None
  }
  guard wanted && window.ime_cursor_bounds() is Some(area) else { return }
  if self.ime_area != Some(area) {
    self.ime_area = Some(area)
    native.set_ime_cursor_area(
      @dpi.LogicalPosition::LogicalPosition(
        area.x.to_double(),
        area.y.to_double(),
      ).into_position(),
      @dpi.LogicalSize::LogicalSize(
        area.width.to_double(),
        area.height.to_double(),
      ).into_size(),
    )
  }
}

///|
/// 输入法给的 UTF-8 字节偏移换成 `text` 里的 UTF-16 偏移。
fn utf16_offset(text : String, utf8_offset : Int32) -> Int32 {
  let mut bytes = 0
  let mut units = 0
  for c in text {
    if bytes >= utf8_offset {
      break
    }
    let code = c.to_int()
    bytes += if code < 0x80 {
      1
    } else if code < 0x800 {
      2
    } else if code < 0x10000 {
      3
    } else {
      4
    }
    units += if code >= 0x10000 { 2 } else { 1 }
  }
  units
}

///|
fn Host::sync_cursor(
  self : Host,
  native : @macos.Window,
  window : @ui.Window,
) -> Unit {
  let cursor = window.cursor_style()
  if cursor != self.cursor {
    self.cursor = cursor
    let icon = cursor_icon(cursor)
    native.set_cursor_icon(icon)
    for surface in self.surfaces {
      surface.native.set_cursor_icon(icon)
    }
  }
}

///|
fn cursor_icon(cursor : @ui.CursorStyle) -> @core.CursorIcon {
  match cursor {
    Arrow => Default
    Pointer => Pointer
    Text => Text
    ResizeColumn => ColResize
    ResizeRow => RowResize
  }
}

///|
/// 把平台按键翻译成框架的按键；修饰键本身的按下不产生按键事件。
fn keystroke(
  event : @core.KeyEvent,
  modifiers : @ui.Modifiers,
) -> @ui.Keystroke? {
  let key = match event.key_without_modifiers() {
    Named(named) =>
      match named {
        Enter => "enter"
        Tab => "tab"
        Backspace => "backspace"
        Escape => "escape"
        Delete => "delete"
        ArrowLeft => "left"
        ArrowRight => "right"
        ArrowUp => "up"
        ArrowDown => "down"
        Home => "home"
        End => "end"
        PageUp => "pageup"
        PageDown => "pagedown"
        F1 => "f1"
        F2 => "f2"
        F3 => "f3"
        F4 => "f4"
        F5 => "f5"
        F6 => "f6"
        F7 => "f7"
        F8 => "f8"
        F9 => "f9"
        F10 => "f10"
        F11 => "f11"
        F12 => "f12"
        F13 => "f13"
        F14 => "f14"
        F15 => "f15"
        F16 => "f16"
        F17 => "f17"
        F18 => "f18"
        F19 => "f19"
        F20 => "f20"
        F21 => "f21"
        F22 => "f22"
        F23 => "f23"
        F24 => "f24"
        _ => return None
      }
    Character(" ") => "space"
    Character(s) | Dead(Some(s)) => s.to_lower()
    _ => return None
  }
  let key_char = match event.logical_key() {
    Character(s) => Some(s)
    _ => None
  }
  let code = match event.physical_key() {
    // 窗口库的键位枚举和 W3C 的名字相同
    Code(Unidentified) | Unidentified(_) => None
    Code(code) => Some(code.to_string())
  }
  Some({ modifiers, key, key_char, code, })
}

///|
/// 滚轮事件的手势阶段换成框架的写法，与 GPUI 的 macOS 后端相同：手指按下是
/// `Started`，抬起是 `Ended`，其余都是 `Moved`。窗口库报的阶段只来自手指的
/// `phase`，惯性滚动和鼠标滚轮没有阶段；被系统取消的手势也当作 `Moved`。
fn scroll_phase(phase : @core.TouchPhase) -> @ui.TouchPhase {
  match phase {
    @core.TouchPhase::Started => @ui.TouchPhase::Started
    @core.TouchPhase::Ended => @ui.TouchPhase::Ended
    @core.TouchPhase::Moved | @core.TouchPhase::Cancelled =>
      @ui.TouchPhase::Moved
  }
}

///|
fn appearance(theme : @core.Theme?) -> @ui.WindowAppearance {
  match theme {
    Some(Dark) => Dark
    _ => Light
  }
}
