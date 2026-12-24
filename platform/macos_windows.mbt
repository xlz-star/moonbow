// macOS 的显示器、窗口位置和状态、窗口种类、弹层窗口，原生部分在 `macos_windows.c`。规则见
// `docs/windows.md`。

///|
extern "C" fn macos_displays() -> Bytes = "gpui_mbt_macos_displays"

///|
extern "C" fn macos_observe_windows() = "gpui_mbt_macos_observe_windows"

///|
#borrow(out)
extern "C" fn macos_geometry(
  ns_view : UInt64,
  out : FixedArray[Double],
) -> Int32 = "gpui_mbt_macos_geometry"

///|
extern "C" fn macos_window_busy(ns_view : UInt64) -> Bool = "gpui_mbt_macos_window_busy"

///|
/// `op` 见 `MacWindowOp`。
extern "C" fn macos_window_command(
  ns_view : UInt64,
  op : Int32,
  a : Double,
  b : Double,
) = "gpui_mbt_macos_window_command"

///|
extern "C" fn macos_setup_window(
  ns_view : UInt64,
  kind : Int32,
  on_top : Bool,
  transparent : Bool,
) = "gpui_mbt_macos_setup_window"

///|
extern "C" fn macos_show_window(
  ns_view : UInt64,
  parent : UInt64,
  activate : Bool,
) = "gpui_mbt_macos_show_window"

///|
extern "C" fn macos_hide_window(ns_view : UInt64) = "gpui_mbt_macos_hide_window"

///|
extern "C" fn macos_block_window(ns_view : UInt64, blocked : Bool) = "gpui_mbt_macos_block_window"

///|
extern "C" fn macos_place_surface(
  ns_view : UInt64,
  parent : UInt64,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
) = "gpui_mbt_macos_place_surface"

///|
extern "C" fn macos_surface_interactive(ns_view : UInt64, interactive : Bool) = "gpui_mbt_macos_surface_interactive"

///|
extern "C" fn macos_view_under_mouse() -> UInt64 = "gpui_mbt_macos_view_under_mouse"

///|
extern "C" fn macos_ax_attach_surface(ns_view : UInt64, owner : UInt64) = "gpui_mbt_ax_attach_surface"

///|
/// 编号和 `macos_windows.c` 的 `MB_WINDOW_*` 一致。
fn macos_run_command(ns_view : UInt64, command : @ui.WindowCommand) -> Unit {
  let run = (op : Int32, a : Float, b : Float) => {
    macos_window_command(ns_view, op, a.to_double(), b.to_double())
  }
  match command {
    Move(p) => run(0, p.x, p.y)
    Resize(width, height) => run(1, width, height)
    MinimumSize(size) => {
      let (width, height) = size.unwrap_or((0.0, 0.0))
      run(2, width, height)
    }
    MaximumSize(size) => {
      let (width, height) = size.unwrap_or((0.0, 0.0))
      run(3, width, height)
    }
    AlwaysOnTop(on_top) => run(4, if on_top { 1.0 } else { 0.0 }, 0.0)
    Minimize => run(5, 0.0, 0.0)
    Maximize => run(6, 0.0, 0.0)
    Fullscreen(fullscreen) => run(7, if fullscreen { 1.0 } else { 0.0 }, 0.0)
    Restore => run(8, 0.0, 0.0)
    // 窗口库要同时更新按钮的状态，见 `Host::run_commands`
    Resizable(_) => ()
  }
}

///|
/// 编号和 `macos_windows.c` 的 `MB_KIND_*` 一致。
fn macos_kind(kind : @ui.WindowKind) -> Int32 {
  match kind {
    Normal => 0
    Floating(focusable=true) => 1
    Floating(focusable=false) => 2
    Modal => 3
    Popup(_) => 4
  }
}

///|
let macos_surface_kind : Int32 = 5

///|
let macos_window_features : Array[@ui.WindowFeature] = [
  MultipleWindows,
  Position,
  Resize,
  State,
  AlwaysOnTop,
  PopupWindows,
  Transparent,
  Blur,
]

///|
fn Desktop::sync_displays(self : Desktop) -> Unit {
  self.displays = parse_displays(macos_displays())
  self.app.set_displays(self.displays)
}

///|
/// 读窗口现在的位置和状态；正在播放全屏、缩放动画时是 `None`。
fn macos_read_geometry(
  ns_view : UInt64,
  displays : Array[@ui.DisplayInfo],
) -> @ui.WindowGeometry? {
  let out : FixedArray[Double] = FixedArray::make(9, 0.0)
  match macos_geometry(ns_view, out) {
    -1 => None
    state =>
      Some(native_geometry(state, out, displays, unit=1.0, positioned=true))
  }
}

///|
/// 上报位置和状态，没有变化时什么也不做。
fn Host::sync_geometry(self : Host) -> Unit {
  if macos_read_geometry(self.ns_view, self.desktop.displays) is Some(geometry) {
    self.window.set_geometry(geometry)
  }
}

///|
/// 窗口创建之后、显示之前：设置种类、尺寸限制，按请求摆好位置。先按普通状态上报一次，之后再
/// 最大化或全屏，还原后的区域才有记录。
fn Host::place(self : Host, options : @ui.WindowRequest) -> Unit {
  let view = self.ns_view
  if options.minimum is Some(_) {
    macos_run_command(view, MinimumSize(options.minimum))
  }
  if options.maximum is Some(_) {
    macos_run_command(view, MaximumSize(options.maximum))
  }
  guard macos_read_geometry(view, self.desktop.displays) is Some(created) else {
    return
  }
  let initial = options.initial(self.desktop.displays, created)
  if initial.width != created.width || initial.height != created.height {
    macos_run_command(view, Resize(initial.width, initial.height))
  }
  if initial.position is Some(position) {
    macos_run_command(view, Move(position))
  }
  self.sync_geometry()
  if initial.state is Maximized {
    macos_run_command(view, Maximize)
    self.sync_geometry()
  }
  let parent = match (options.kind, options.parent) {
    (Modal | Popup(_), Some(parent)) =>
      match self.desktop.host_of(parent) {
        Some(host) => host.ns_view
        None => 0UL
      }
    _ => 0UL
  }
  let activate = options.kind is (Normal | Floating(focusable=true) | Modal)
  if options.kind is Modal {
    self.desktop.sync_blocked()
  }
  macos_show_window(view, parent, activate)
  match initial.state {
    Fullscreen => self.commands.push(Fullscreen(true))
    Minimized => self.commands.push(Minimize)
    _ => ()
  }
}

///|
/// 执行应用排队的窗口操作。全屏动画期间系统不接受别的操作，留到动画结束。
fn Host::run_commands(self : Host) -> Unit {
  self.commands.append(self.window.take_commands())
  while !self.commands.is_empty() && !macos_window_busy(self.ns_view) {
    let command = self.commands.remove(0)
    if command is Resizable(resizable) {
      self.native.set_resizable(resizable)
    } else {
      macos_run_command(self.ns_view, command)
    }
  }
}

///|
/// 弹层窗口跟着父窗口的锚点走：父窗口移动时系统会带着它，改大小、换显示器后要重新算。
fn Host::follow_parent(self : Host) -> Unit {
  guard self.window.kind() is Popup(anchor) &&
    self.window.parent() is Some(parent) &&
    self.window.geometry() is Some(geometry) &&
    geometry.position is Some(now) &&
    parent.popup_window_position(anchor, geometry.width, geometry.height)
    is Some(wanted) else {
    return
  }
  if (wanted.x - now.x).abs() > 0.5 || (wanted.y - now.y).abs() > 0.5 {
    macos_run_command(self.ns_view, Move(wanted))
    self.sync_geometry()
  }
}

///|
/// 被模态子窗口挡住的窗口点了也不成为键盘窗口。
fn Desktop::sync_blocked(self : Desktop) -> Unit {
  for host in self.hosts {
    let blocked = host.window.is_blocked()
    if blocked != host.blocked {
      host.blocked = blocked
      macos_block_window(host.ns_view, blocked)
    }
  }
}

///|
/// 释放正在关闭的窗口。子窗口跟着父窗口一起关，所以要反复找到没有为止。
fn Desktop::close_windows(self : Desktop) -> Unit {
  let mut again = true
  while again {
    again = false
    for i = self.hosts.length() - 1; i >= 0; i = i - 1 {
      let host = self.hosts[i]
      if host.window.is_closing() {
        self.hosts.remove(i) |> ignore
        host.window.dispose()
        for surface in host.surfaces {
          surface.release()
        }
        host.renderer.release()
        macos_hide_window(host.ns_view)
        host.native.drop()
        again = true
      }
    }
  }
}

// ---- 超出窗口的弹层 ----

///|
/// 呈现一层弹层的小窗口，见 `@ui.PopupSurface`。
priv struct SurfaceHost {
  native : @macos.Window
  ns_view : UInt64
  renderer : @recovery.Slot[@gpu.MetalRenderer]
  /// 正在呈现哪一层；收起来等着再用时是 -1
  mut id : Int32
  /// 父窗口的窗口坐标，逻辑像素
  mut bounds : @scene.Bounds
  /// 绘制区的大小，设备像素
  mut size : (Int32, Int32)
}

///|
/// 收起来的弹层窗口最多留几个：菜单反复开合、在子菜单之间移动时不必重新创建。
let spare_surfaces : Int32 = 2

///|
fn SurfaceHost::release(self : SurfaceHost) -> Unit {
  self.renderer.release()
  macos_hide_window(self.ns_view)
  self.native.drop()
}

///|
fn Host::open_surface(self : Host) -> SurfaceHost raise {
  let native = self.event_loop.try_create_window(
    @core.WindowAttributes::default()
    .with_title("")
    .with_visible(false)
    .with_active(false)
    .with_platform_attributes(
      @core.PlatformWindowAttributes::default().with_panel_behavior(
        NonactivatingPanel,
      ),
    ),
  )
  errdefer native.drop()
  let ns_view = native.content_view_handle()
  macos_setup_window(ns_view, macos_surface_kind, false, true)
  macos_ax_attach_surface(ns_view, self.ns_view)
  {
    native,
    ns_view,
    renderer: @recovery.Slot::new(
      clock=macos_now_ms,
      release=renderer => renderer.release(),
      on_error=self.on_error,
    ),
    id: -1,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    size: (0, 0),
  }
}

///|
/// 让弹层窗口和框架这一帧的 `Window::popup_surfaces` 一致：摆放、绘制，收起不再有的。在
/// `about_to_wait` 里调用，本轮的重绘已经画完。
fn Host::sync_surfaces(self : Host) -> Unit {
  let wanted = self.window.popup_surfaces()
  if wanted.is_empty() && self.surfaces.is_empty() {
    return
  }
  let frame = self.window.frame_count()
  let changed = frame != self.surface_frame
  self.surface_frame = frame
  if changed {
    for host in self.surfaces {
      if host.id >= 0 && !wanted.iter().any(s => s.id == host.id) {
        host.id = -1
        macos_hide_window(host.ns_view)
      }
    }
  }
  for surface in wanted {
    let host = match self.surfaces.search_by(h => h.id == surface.id) {
      Some(i) => self.surfaces[i]
      None => {
        guard changed else { continue }
        match self.surfaces.search_by(h => h.id < 0) {
          Some(i) => self.surfaces[i]
          None => {
            let host = self.open_surface() catch {
              err => {
                (self.on_error)(
                  "不能使用弹层窗口，弹层留在窗口里：\{err}",
                )
                self.app.set_window_features(
                  macos_window_features.filter(f => !(f is PopupWindows)),
                )
                return
              }
            }
            self.surfaces.push(host)
            host
          }
        }
      }
    }
    if changed || host.renderer.retry_in() is Some(0.0) {
      self.present_surface(host, surface)
    }
  }
  let mut spare = 0
  for i = self.surfaces.length() - 1; i >= 0; i = i - 1 {
    if self.surfaces[i].id < 0 {
      spare += 1
      if spare > spare_surfaces {
        self.surfaces.remove(i).release()
      }
    }
  }
}

///|
fn Host::present_surface(
  self : Host,
  host : SurfaceHost,
  surface : @ui.PopupSurface,
) -> Unit {
  let window = self.window
  let scale = window.scale()
  let b = surface.bounds
  let size = (
    (b.width * scale).round().to_int(),
    (b.height * scale).round().to_int(),
  )
  // 每次都摆：父窗口改大小时系统按左下角带着它走，和窗口坐标不一致。位置没变时不起作用
  macos_place_surface(
    host.ns_view,
    self.ns_view,
    b.x.to_double(),
    b.y.to_double(),
    b.width.to_double(),
    b.height.to_double(),
  )
  host.bounds = b
  let created = !host.renderer.is_ready()
  let ready = host.renderer.acquire(() => {
    @gpu.MetalRenderer::new(
      host.native,
      physical_u32(size.0),
      physical_u32(size.1),
      transparent=true,
    )
  })
  if ready {
    if !created && host.size != size {
      host.renderer.attempt(renderer => {
        renderer.resize(physical_u32(size.0), physical_u32(size.1))
      })
      |> ignore
    }
    host.size = size
    host.renderer.present((renderer, recovering) => {
      renderer.draw(surface.scene, window.atlas(), clear_color)
      if recovering {
        renderer.check_frames(wait=true)
      }
    })
    |> ignore
  }
  if host.id != surface.id {
    host.id = surface.id
    macos_surface_interactive(host.ns_view, surface.interactive)
    host.native.set_cursor_icon(cursor_icon(self.cursor))
    macos_show_window(host.ns_view, self.ns_view, false)
  }
}

///|
/// 鼠标指针在窗口自己或它的某个能点的弹层上：从一个移到另一个时不算离开。
fn Host::contains_mouse(self : Host) -> Bool {
  let view = macos_view_under_mouse()
  if view == self.ns_view {
    return true
  }
  guard self.surfaces.search_by(h => h.id >= 0 && h.ns_view == view) is Some(i) else {
    return false
  }
  let id = self.surfaces[i].id
  self.window.popup_surfaces().iter().any(s => s.id == id && s.interactive)
}
