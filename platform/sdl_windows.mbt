// Windows、Linux 的显示器、窗口位置和状态、窗口种类、弹层窗口，原生部分在 `sdl_windows.h.inc`。规则见
// `docs/windows.md`。

///|
extern "C" fn sdl_start() -> Bool = "gpui_sdl_start"

///|
extern "C" fn sdl_stop() = "gpui_sdl_stop"

///|
extern "C" fn sdl_features() -> Int32 = "gpui_sdl_features"

///|
extern "C" fn sdl_displays() -> Bytes = "gpui_sdl_displays"

///|
#borrow(out)
extern "C" fn sdl_geometry(out : FixedArray[Double]) -> Int32 = "gpui_sdl_geometry"

///|
/// `op` 见 `sdl_windows.h.inc` 的 `COMMAND_*`。
extern "C" fn sdl_command(op : Int32, a : Double, b : Double) = "gpui_sdl_command"

///|
extern "C" fn sdl_show() = "gpui_sdl_show"

///|
extern "C" fn sdl_hide() = "gpui_sdl_hide"

///|
extern "C" fn sdl_wayland() -> Bool = "gpui_sdl_wayland"

///|
extern "C" fn sdl_backdrop(kind : Int32) -> Bool = "gpui_sdl_backdrop"

///|
extern "C" fn sdl_place_popup(x : Float, y : Float) = "gpui_sdl_place_popup"

///|
extern "C" fn sdl_surface_open(
  parent : Int32,
  owner : Int32,
  interactive : Bool,
) -> Bytes = "gpui_sdl_surface_open"

///|
extern "C" fn sdl_surface_close() = "gpui_sdl_surface_close"

///|
#borrow(size)
extern "C" fn sdl_surface_place(
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  scale : Float,
  size : FixedArray[Int32],
) = "gpui_sdl_surface_place"

///|
extern "C" fn sdl_mouse_window() -> Int32 = "gpui_sdl_mouse_window"

///|
#borrow(call_closure)
#owned(callback)
extern "C" fn sdl_install_drag_area(
  call_closure : FuncRef[
    ((Int32, Double, Double) -> Int32, Int32, Double, Double) -> Int32,
  ],
  callback : (Int32, Double, Double) -> Int32,
) = "gpui_sdl_install_drag_area"

///|
/// `gpui_sdl_features` 的各位，和 `sdl_windows.h.inc` 的 `FEATURE_*` 一致。
fn sdl_window_features(bits : Int32) -> Array[@ui.WindowFeature] {
  let features : Array[@ui.WindowFeature] = [MultipleWindows, Resize, State]
  let optional : Array[(Int32, @ui.WindowFeature)] = [
    (1, Position),
    (2, AlwaysOnTop),
    (4, Transparent),
    (8, Blur),
    (16, PopupWindows),
  ]
  for entry in optional {
    if (bits & entry.0) != 0 {
      features.push(entry.1)
    }
  }
  features
}

///|
/// `gpui_sdl_open` 的 `options`，各位和 `sdl_windows.h.inc` 的 `OPEN_*` 一致。
fn sdl_open_options(options : @ui.WindowRequest) -> Int32 {
  let mut bits = match options.kind {
    Normal => 0
    Floating(focusable=true) => 4 | 16
    Floating(focusable=false) => 4 | 16 | 32
    Modal => 64
    Popup(_) => 128
  }
  if options.titlebar is Custom {
    bits = bits | 1
  }
  if options.resizable && !(options.kind is Popup(_)) {
    bits = bits | 2
  }
  if options.always_on_top {
    bits = bits | 4
  }
  if options.backdrop != Opaque {
    bits = bits | 8
  }
  bits
}

///|
/// 编号和 `sdl_windows.h.inc` 的 `COMMAND_*` 一致。
fn sdl_run_command(command : @ui.WindowCommand) -> Unit {
  let run = (op : Int32, a : Float, b : Float) => {
    sdl_command(op, a.to_double(), b.to_double())
  }
  let flag = (value : Bool) => if value { 1.0F } else { 0.0F }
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
    AlwaysOnTop(on_top) => run(4, flag(on_top), 0.0)
    Minimize => run(5, 0.0, 0.0)
    Maximize => run(6, 0.0, 0.0)
    Fullscreen(fullscreen) => run(7, flag(fullscreen), 0.0)
    Restore => run(8, 0.0, 0.0)
    Resizable(resizable) => run(9, flag(resizable), 0.0)
  }
}

///|
/// 读选中窗口的位置和状态。
fn sdl_read_geometry(
  displays : Array[@ui.DisplayInfo],
  positioned : Bool,
) -> @ui.WindowGeometry {
  let out : FixedArray[Double] = FixedArray::make(10, 0.0)
  let state = sdl_geometry(out)
  native_geometry(
    state,
    out,
    displays,
    unit=Float::from_double(out[9]),
    positioned~,
  )
}

///|
/// X11 的窗口管理器先改大小、后通知状态（还原时反过来），中间会读到一个“普通”但和屏幕一样大的
/// 窗口。照着上报会把它当成还原后的区域保存下来。
fn looks_transitional(
  geometry : @ui.WindowGeometry,
  displays : Array[@ui.DisplayInfo],
) -> Bool {
  guard geometry.state is Normal &&
    geometry.outer_bounds() is Some(outer) &&
    displays.search_by(d => Some(d.id) == geometry.display) is Some(i) else {
    return false
  }
  let area = displays[i].work_area
  outer.width >= area.width - 1.0 && outer.height >= area.height - 1.0
}

///|
/// 过渡中的样子最多等这么久（毫秒）；到时还没变，就是用户真的把窗口拉到了这么大。
let transition_timeout : Double = 250.0

///|
/// 上报位置和状态，没有变化时什么也不做。返回还要等多久再看一次，不用等时是 `None`。
fn SdlHost::sync_geometry(self : SdlHost) -> Double? {
  sdl_select(self.id)
  let desktop = self.desktop
  let geometry = sdl_read_geometry(desktop.displays, desktop.positioned)
  // 换到缩放不同的显示器：尺寸限制按新的缩放再设一次
  if geometry.unit != self.unit {
    self.unit = geometry.unit
    self.apply_size_limits()
  }
  if @host.LINUX &&
    self.window.geometry() is Some(current) &&
    current != geometry &&
    looks_transitional(geometry, desktop.displays) {
    let now = sdl_now()
    let since = self.transition_since.unwrap_or(now)
    self.transition_since = Some(since)
    if now - since < transition_timeout {
      return Some(transition_timeout - (now - since))
    }
  }
  self.transition_since = None
  self.window.set_geometry(geometry)
  None
}

///|
fn SdlHost::apply_size_limits(self : SdlHost) -> Unit {
  // 先去掉上限，否则新的下限大于旧的上限时设不上
  sdl_run_command(MaximumSize(None))
  sdl_run_command(MinimumSize(self.minimum))
  if self.maximum is Some(_) {
    sdl_run_command(MaximumSize(self.maximum))
  }
}

///|
/// 窗口创建之后、显示之前：设置尺寸限制，按请求摆好位置再显示。先按普通状态上报一次，还原后的
/// 区域才有记录。
fn SdlHost::place(self : SdlHost, options : @ui.WindowRequest) -> Unit {
  let desktop = self.desktop
  let created = sdl_read_geometry(desktop.displays, desktop.positioned)
  self.unit = created.unit
  if options.kind is Popup(anchor) && options.parent is Some(parent) {
    let bounds = parent.place_popup_window(
      anchor,
      options.width,
      options.height,
    )
    sdl_place_popup(bounds.x, bounds.y)
  } else {
    let initial = options.initial(desktop.displays, created)
    if initial.position is Some(position) && desktop.positioned {
      sdl_run_command(Move(position))
    }
    // 移到缩放不同的显示器之后，按那里的缩放重新算尺寸
    self.unit = sdl_read_geometry(desktop.displays, desktop.positioned).unit
    if initial.width != created.width ||
      initial.height != created.height ||
      self.unit != created.unit {
      sdl_run_command(Resize(initial.width, initial.height))
    }
    if self.minimum is Some(_) || self.maximum is Some(_) {
      self.apply_size_limits()
    }
    self.sync_geometry() |> ignore
    match initial.state {
      Normal => ()
      Minimized => sdl_run_command(Minimize)
      Maximized => sdl_run_command(Maximize)
      Fullscreen => sdl_run_command(Fullscreen(true))
    }
  }
  match options.backdrop {
    Blurred => sdl_backdrop(1) |> ignore
    Mica => sdl_backdrop(2) |> ignore
    Opaque | Transparent => ()
  }
  sdl_show()
  self.sync_geometry() |> ignore
}

///|
/// 执行应用排队的窗口操作。
fn SdlHost::run_commands(self : SdlHost) -> Unit {
  let commands = self.window.take_commands()
  if commands.is_empty() {
    return
  }
  sdl_select(self.id)
  for command in commands {
    match command {
      MinimumSize(size) => {
        self.minimum = size
        self.apply_size_limits()
      }
      MaximumSize(size) => {
        self.maximum = size
        self.apply_size_limits()
      }
      _ => sdl_run_command(command)
    }
  }
}

///|
/// 弹层窗口跟着父窗口的锚点走：父窗口移动时 SDL 会带着它，改大小、换显示器后要重新算。
fn SdlHost::follow_parent(self : SdlHost) -> Unit {
  guard self.window.kind() is Popup(anchor) &&
    self.window.parent() is Some(parent) else {
    return
  }
  let bounds = parent.place_popup_window(anchor, self.width, self.height)
  if self.popup_at != Some((bounds.x, bounds.y)) {
    self.popup_at = Some((bounds.x, bounds.y))
    sdl_select(self.id)
    sdl_place_popup(bounds.x, bounds.y)
  }
}

// ---- 超出窗口的弹层 ----

///|
/// 呈现一层弹层的小窗口，见 `@ui.PopupSurface`。
priv struct SdlSurface {
  /// SDL 窗口编号
  id : Int32
  /// 父窗口：所属的窗口，子菜单是上一层菜单的窗口
  parent : Int32
  interactive : Bool
  renderer : @recovery.Slot[@gpu.Renderer]
  /// 正在呈现哪一层；收起来等着再用时是 -1
  mut surface : Int32
  /// 所属窗口的窗口坐标，逻辑像素
  mut bounds : @scene.Bounds
  /// 绘制区的大小，设备像素
  size : FixedArray[Int32]
  mut expose : Bool
}

///|
/// 关掉一个弹层窗口。SDL 销毁窗口时连同它的子窗口一起销毁，所以先关子窗口。
fn SdlHost::close_surface(self : SdlHost, surface : SdlSurface) -> Unit {
  while self.surfaces.search_by(s => s.parent == surface.id) is Some(i) {
    self.close_surface(self.surfaces[i])
  }
  self.surfaces.retain(s => s.id != surface.id)
  sdl_select(surface.id)
  surface.renderer.release()
  sdl_surface_close()
}

///|
fn SdlHost::close_surfaces(self : SdlHost) -> Unit {
  while self.surfaces.last() is Some(surface) {
    self.close_surface(surface)
  }
}

///|
/// 建不了透明的弹层窗口：以后弹层都留在窗口里。
fn SdlHost::give_up_popups(self : SdlHost, reason : String) -> Unit {
  self.close_surfaces()
  (self.on_error)(
    "不能使用弹层窗口，弹层留在窗口里：\{reason}",
  )
  let desktop = self.desktop
  desktop.features.retain(f => !(f is PopupWindows))
  desktop.app.set_window_features(desktop.features.copy())
}

///|
fn SdlHost::open_surface(
  self : SdlHost,
  parent : Int32,
  interactive : Bool,
) -> SdlSurface raise {
  let error = sdl_surface_open(parent, self.id, interactive)
  if error.length() != 0 {
    fail(@utf8.decode_lossy(error))
  }
  {
    id: sdl_id(),
    parent,
    interactive,
    renderer: @recovery.Slot::new(
      clock=sdl_now,
      release=renderer => renderer.release(),
      on_error=self.on_error,
    ),
    surface: -1,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    size: FixedArray::make(2, 0),
    expose: false,
  }
}

///|
/// 让弹层窗口和框架这一帧的 `Window::popup_surfaces` 一致：摆放、绘制，收起不再有的。窗口画完之后
/// 调用。返回离重建渲染器还有多少毫秒，不用等时是 -1。
fn SdlHost::sync_surfaces(self : SdlHost) -> Int32 {
  let wanted = self.window.popup_surfaces()
  if wanted.is_empty() && self.surfaces.is_empty() {
    return -1
  }
  let frame = self.window.frame_count()
  let changed = frame != self.surface_frame
  self.surface_frame = frame
  if changed {
    // 先收子菜单：SDL 会在父窗口再显示时把没有单独收起的子窗口也带出来
    for i = self.surfaces.length() - 1; i >= 0; i = i - 1 {
      let host = self.surfaces[i]
      if host.surface >= 0 && !wanted.iter().any(s => s.id == host.surface) {
        host.surface = -1
        sdl_select(host.id)
        sdl_hide()
      }
    }
  }
  for surface in wanted {
    let (parent, origin_x, origin_y) = match surface.owner {
      Some(owner) =>
        match self.surfaces.search_by(h => h.surface == owner) {
          Some(i) => {
            let host = self.surfaces[i]
            (host.id, host.bounds.x, host.bounds.y)
          }
          None => (self.id, 0.0F, 0.0F)
        }
      None => (self.id, 0.0F, 0.0F)
    }
    let host = match self.surfaces.search_by(h => h.surface == surface.id) {
      Some(i) => self.surfaces[i]
      None => {
        guard changed else { continue }
        match
          self.surfaces.search_by(h => {
            h.surface < 0 &&
            h.parent == parent &&
            h.interactive == surface.interactive
          }) {
          Some(i) => self.surfaces[i]
          None => {
            let host = self.open_surface(parent, surface.interactive) catch {
              err => {
                self.give_up_popups(err.to_string())
                return -1
              }
            }
            self.surfaces.push(host)
            host
          }
        }
      }
    }
    if changed || host.expose || host.renderer.retry_in() is Some(0.0) {
      if !self.present_surface(host, surface, origin_x, origin_y) {
        self.give_up_popups("系统不能按透明度混合窗口")
        return -1
      }
    }
  }
  self.trim_surfaces()
  let mut wait = -1
  for host in self.surfaces {
    host.renderer.attempt(renderer => renderer.check_frames(wait=false))
    |> ignore
    if host.surface >= 0 && host.renderer.retry_in() is Some(ms) {
      let ms = ms.ceil().to_int()
      wait = if wait < 0 { ms } else { wait.min(ms) }
    }
  }
  wait
}

///|
/// 收起来的弹层窗口留几个等着再用，多出来的关掉。
fn SdlHost::trim_surfaces(self : SdlHost) -> Unit {
  let mut spare = self.surfaces.iter().filter(h => h.surface < 0).count()
  while spare > spare_surfaces {
    // 只关没有子窗口的，免得连带关掉正在显示的
    guard self.surfaces.search_by(h => {
        h.surface < 0 && !self.surfaces.iter().any(c => c.parent == h.id)
      })
      is Some(i) else {
      return
    }
    self.close_surface(self.surfaces[i])
    spare -= 1
  }
}

///|
/// 摆放并绘制一层。系统不能混合透明窗口时返回假。
fn SdlHost::present_surface(
  self : SdlHost,
  host : SdlSurface,
  surface : @ui.PopupSurface,
  origin_x : Float,
  origin_y : Float,
) -> Bool {
  let window = self.window
  let b = surface.bounds
  let size = host.size
  let (old_width, old_height) = (size[0], size[1])
  sdl_select(host.id)
  host.expose = false
  host.bounds = b
  let place = () => {
    sdl_surface_place(
      b.x - origin_x,
      b.y - origin_y,
      b.width,
      b.height,
      window.scale(),
      size,
    )
  }
  place()
  let show = host.surface != surface.id
  // Wayland 的窗口要先映射才能提交画面；其余平台先画好再显示，不会闪出上一次的内容
  let show_first = show && self.desktop.wayland
  if show_first {
    sdl_show()
    place()
  }
  let created = !host.renderer.is_ready()
  if host.renderer.acquire(() => create_sdl_renderer(size, transparent=true)) {
    if !created && (size[0] != old_width || size[1] != old_height) {
      host.renderer.attempt(renderer => {
        renderer.resize(physical_u32(size[0]), physical_u32(size[1]))
      })
      |> ignore
    }
    if host.renderer.attempt(renderer => renderer.is_transparent())
      is Some(false) {
      return false
    }
    host.renderer.present((renderer, recovering) => {
      renderer.draw(surface.scene, window.atlas(), clear_color)
      if recovering {
        renderer.check_frames(wait=true)
      }
    })
    |> ignore
  }
  if show {
    host.surface = surface.id
    if !show_first {
      sdl_show()
    }
  }
  true
}

///|
/// 事件发生在这个窗口的弹层上时，换算成窗口坐标再交给窗口。返回事件是不是这个窗口的弹层的。
fn SdlHost::dispatch_surface_event(
  self : SdlHost,
  kind : Int32,
  id : Int32,
) -> Bool {
  guard self.surfaces.search_by(s => s.id == id) is Some(i) else {
    return false
  }
  let surface = self.surfaces[i]
  if self.window.is_closing() || surface.surface < 0 {
    return true
  }
  match kind {
    // 合成器收走了弹层
    2 => self.window.dismiss_popups()
    3 => surface.expose = true
    // 弹层窗口不拿键盘焦点
    4 | 5 => ()
    7 => self.mouse_left()
    _ => {
      let coords = self.input.coords
      coords[0] += surface.bounds.x
      coords[1] += surface.bounds.y
      self.input.dispatch(kind, self.window)
    }
  }
  true
}

///|
/// 鼠标离开了窗口或它的一个弹层。移到同一个窗口的另一部分时不算离开。
fn SdlHost::mouse_left(self : SdlHost) -> Unit {
  let under = sdl_mouse_window()
  if under == self.id || self.surfaces.iter().any(s => s.id == under) {
    return
  }
  self.window.mouse_exited()
}

// ---- 桌面 ----

///|
fn SdlDesktop::sync_displays(self : SdlDesktop) -> Unit {
  self.displays = parse_displays(sdl_displays())
  self.app.set_displays(self.displays)
}

///|
/// 关闭一个窗口。SDL 销毁窗口时连同它的子窗口一起销毁，所以先关子窗口。
fn SdlDesktop::close(self : SdlDesktop, host : SdlHost) -> Unit {
  while self.hosts.search_by(h => {
          h.window.parent() is Some(parent) &&
          physical_equal(parent, host.window)
        })
        is Some(i) {
    self.close(self.hosts[i])
  }
  self.hosts.retain(h => h.id != host.id)
  host.close()
}

///|
/// 关闭所有要关的窗口。一个窗口关闭会带着它的子窗口，所以每次从头找。
fn SdlDesktop::close_windows(self : SdlDesktop) -> Unit {
  while self.hosts.search_by(h => h.window.is_closing()) is Some(i) {
    self.close(self.hosts[i])
  }
}

///|
/// Wayland 上命中测试同步问某一点能不能拖动窗口，见 `sdl_windows.h.inc` 的 `drag_area_hit`。
fn SdlDesktop::install_drag_area(self : SdlDesktop) -> Unit {
  sdl_install_drag_area((callback, id, x, y) => callback(id, x, y), (id, x, y) => {
    guard self.host_by_id(id) is Some(host) else { return 0 }
    if host.window.is_drag_area({
        x: Float::from_double(x),
        y: Float::from_double(y),
      }) {
      1
    } else {
      0
    }
  })
}
