// 假的窗口系统：几台显示器，窗口有位置、大小和状态，`App::open_window` 真的开出窗口，`Window` 的窗口
// 操作真的生效。`Tester::set_displays` 之后才启用，之前窗口没有位置信息，和移动端、网页一样。

///|
/// 假窗口的标题栏高度，逻辑像素。
pub const TITLE_BAR : Float = 28.0

///|
priv struct FakeDesktop {
  mut displays : Array[@ui.DisplayInfo]
  positioned : Bool
}

///|
/// 一个窗口在假桌面上的样子。
priv struct FakeFrame {
  /// 外框左上角，桌面坐标；还没摆放时是 `None`
  mut position : @ui.Point?
  mut title_bar : Float
  mut state : @ui.WindowState
  /// 最大化、全屏之前的位置和大小
  mut restored : (@ui.Point, Float, Float)?
  mut minimum : (Float, Float)?
  mut maximum : (Float, Float)?
  mut resizable : Bool
  mut on_top : Bool
}

///|
fn FakeFrame::new() -> FakeFrame {
  {
    position: None,
    title_bar: TITLE_BAR,
    state: Normal,
    restored: None,
    minimum: None,
    maximum: None,
    resizable: true,
    on_top: false,
  }
}

///|
/// 一台假显示器。`x`、`y`、`width`、`height` 是桌面坐标，`top_bar` 是顶端菜单栏占掉的高度，
/// `unit` 是一个逻辑像素占多少桌面坐标：模拟 macOS 用默认的 1，模拟 Windows 传缩放倍数。
pub fn fake_display(
  id : String,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  scale~ : Float = 1.0,
  unit~ : Float = 1.0,
  top_bar~ : Float = 0.0,
  primary~ : Bool = false,
) -> @ui.DisplayInfo {
  {
    id,
    name: id,
    bounds: @scene.Bounds::new(x, y, width, height),
    work_area: @scene.Bounds::new(x, y + top_bar, width, height - top_bar),
    scale,
    unit,
    primary,
  }
}

///|
/// 模拟一个有这些显示器的桌面，画一帧。再次调用是插拔显示器或改分辨率：窗口像真机一样被挪到还在的
/// 显示器上。第一次调用时已经开着的窗口放在主显示器可用区域的左上角。
///
/// `positioned` 为假时模拟 Wayland：窗口不知道自己在哪，也不能移动。
pub fn Tester::set_displays(
  self : Tester,
  displays : Array[@ui.DisplayInfo],
  positioned~ : Bool = true,
) -> Unit {
  match self.env.desktop {
    Some(desktop) => desktop.displays = displays
    None => {
      self.env.desktop = Some({ displays, positioned, })
      let features : Array[@ui.WindowFeature] = [
        MultipleWindows,
        Resize,
        State,
        PopupWindows,
      ]
      if positioned {
        features.push(Position)
        features.push(AlwaysOnTop)
      }
      self.app.set_window_features(features)
    }
  }
  self.app.set_displays(displays)
  self.pump()
}

///|
/// 所有开着的窗口，按打开的顺序。`App::open_window` 开的窗口用它取得。
pub fn Tester::windows(self : Tester) -> Array[Tester] {
  self.env.windows.copy()
}

///|
/// 用户把窗口拖到 `(x, y)`（外框左上角，桌面坐标），画一帧。
pub fn Tester::move_window(self : Tester, x : Float, y : Float) -> Unit {
  self.native.position = Some({ x, y, })
  self.pump()
}

///|
/// 窗口是不是置顶。
pub fn Tester::is_on_top(self : Tester) -> Bool {
  self.native.on_top
}

///|
/// 用户能不能拖边缘改大小。
pub fn Tester::is_resizable(self : Tester) -> Bool {
  self.native.resizable
}

///|
/// 和 `bounds` 重叠最多的显示器，都不重叠时是第一台。
fn FakeDesktop::display_of(
  self : FakeDesktop,
  bounds : @scene.Bounds,
) -> @ui.DisplayInfo {
  let mut best = self.displays[0]
  let mut area : Float = 0.0
  for display in self.displays {
    let overlap = display.bounds.intersect(bounds)
    let size = overlap.width.max(0.0) * overlap.height.max(0.0)
    if size > area {
      best = display
      area = size
    }
  }
  best
}

///|
/// 处理窗口请求、关闭和窗口操作，上报位置，返回有没有做事。
fn Env::sync_desktop(self : Env) -> Bool {
  guard self.desktop is Some(desktop) && self.windows is [first, ..] else {
    return false
  }
  let mut worked = false
  while first.app.next_window_request() is Some(request) {
    first.open_requested(desktop, request)
    worked = true
  }
  // 关闭一个窗口会带着它的子窗口，所以每次从头找
  while self.windows.search_by(w => w.window.is_closing()) is Some(i) {
    let closing = self.windows.remove(i)
    let was_active = closing.window.is_active()
    closing.window.dispose()
    if was_active && self.windows.last() is Some(last) {
      last.make_active()
    }
    worked = true
  }
  for tester in self.windows {
    for command in tester.window.take_commands() {
      tester.run_command(desktop, command)
      worked = true
    }
    tester.place(desktop)
  }
  for tester in self.windows.copy() {
    if tester.window.take_activation_request() {
      tester.make_active()
      worked = true
    }
  }
  worked
}

///|
fn Tester::open_requested(
  self : Tester,
  desktop : FakeDesktop,
  request : @ui.WindowRequest,
) -> Unit {
  let window = request.create_window(self.app)
  let frame = FakeFrame::new()
  if request.kind is Popup(_) || request.titlebar is Custom {
    frame.title_bar = 0.0
  }
  frame.minimum = request.minimum
  frame.maximum = request.maximum
  frame.resizable = request.resizable
  frame.on_top = request.always_on_top || request.kind is Floating(_)
  let unit = desktop.displays[0].unit
  let initial = request.initial(desktop.displays, {
    position: None,
    frame: { left: 0.0, top: frame.title_bar * unit, right: 0.0, bottom: 0.0, },
    width: request.width,
    height: request.height,
    unit,
    state: Normal,
    display: Some(desktop.displays[0].id),
  })
  frame.position = initial.position
  let tester : Tester = {
    ..self,
    window,
    width: initial.width,
    height: initial.height,
    text_input: FakeTextInput::new(window),
    native: frame,
  }
  window.set_appearance(tester.appearance)
  window.set_inspect(true)
  tester.text_input.after_edit = () => tester.pump()
  self.env.windows.push(tester)
  if request.kind is (Normal | Modal | Floating(focusable=true)) {
    tester.make_active()
  } else {
    window.set_active(false)
  }
  tester.place(desktop)
  match initial.state {
    Normal => ()
    Minimized => tester.run_command(desktop, Minimize)
    Maximized => tester.run_command(desktop, Maximize)
    Fullscreen => tester.run_command(desktop, Fullscreen(true))
  }
  tester.place(desktop)
  self.app.update(() => (request.init)(window, self.app))
}

///|
/// 外框的区域，桌面坐标。
fn Tester::outer(
  self : Tester,
  position : @ui.Point,
  unit : Float,
) -> @scene.Bounds {
  @scene.Bounds::new(
    position.x,
    position.y,
    self.width * unit,
    (self.height + self.native.title_bar) * unit,
  )
}

///|
/// 把窗口放在显示器上，上报位置和状态。
fn Tester::place(self : Tester, desktop : FakeDesktop) -> Unit {
  let frame = self.native
  let primary = desktop.displays[0]
  if self.window.kind() is Popup(anchor) && self.window.parent() is Some(parent) {
    frame.position = parent.popup_window_position(
      anchor,
      self.width,
      self.height,
    )
  }
  let position : @ui.Point = match frame.position {
    Some(p) => p
    None => { x: primary.work_area.x, y: primary.work_area.y, }
  }
  let mut display = desktop.display_of(self.outer(position, primary.unit))
  let overlap = display.bounds.intersect(self.outer(position, display.unit))
  let position : @ui.Point = if overlap.width <= 0.0 || overlap.height <= 0.0 {
    // 所在的显示器拔掉了
    display = primary
    { x: primary.work_area.x, y: primary.work_area.y, }
  } else {
    position
  }
  frame.position = Some(position)
  match frame.state {
    Maximized => self.fill(display.work_area, display.unit, frame.title_bar)
    Fullscreen => self.fill(display.bounds, display.unit, 0.0)
    Normal | Minimized => ()
  }
  let at = frame.position
  self.window.set_geometry({
    position: if desktop.positioned {
      at
    } else {
      None
    },
    frame: {
      left: 0.0,
      top: if frame.state is Fullscreen {
        0.0
      } else {
        frame.title_bar * display.unit
      },
      right: 0.0,
      bottom: 0.0,
    },
    width: self.width,
    height: self.height,
    unit: display.unit,
    state: frame.state,
    display: Some(display.id),
  })
}

///|
fn Tester::fill(
  self : Tester,
  area : @scene.Bounds,
  unit : Float,
  title_bar : Float,
) -> Unit {
  self.native.position = Some({ x: area.x, y: area.y, })
  self.width = area.width / unit
  self.height = area.height / unit - title_bar
}

///|
fn Tester::run_command(
  self : Tester,
  desktop : FakeDesktop,
  command : @ui.WindowCommand,
) -> Unit {
  let frame = self.native
  match command {
    Move(position) => frame.position = Some(position)
    Resize(width, height) => {
      self.width = width
      self.height = height
      self.clamp_size()
    }
    MinimumSize(size) => {
      frame.minimum = size
      self.clamp_size()
    }
    MaximumSize(size) => {
      frame.maximum = size
      self.clamp_size()
    }
    Resizable(resizable) => frame.resizable = resizable
    AlwaysOnTop(on_top) => frame.on_top = on_top
    Minimize => frame.state = Minimized
    Maximize => self.enter(desktop, Maximized)
    Fullscreen(true) => self.enter(desktop, Fullscreen)
    Fullscreen(false) | Restore => {
      frame.state = Normal
      if frame.restored is Some((position, width, height)) {
        frame.restored = None
        frame.position = Some(position)
        self.width = width
        self.height = height
      }
    }
  }
}

///|
fn Tester::enter(
  self : Tester,
  desktop : FakeDesktop,
  state : @ui.WindowState,
) -> Unit {
  let frame = self.native
  if frame.restored is None {
    let area = desktop.displays[0].work_area
    let position = frame.position.unwrap_or({ x: area.x, y: area.y, })
    frame.restored = Some((position, self.width, self.height))
  }
  frame.state = state
}

///|
fn Tester::clamp_size(self : Tester) -> Unit {
  if self.native.minimum is Some((width, height)) {
    self.width = self.width.max(width)
    self.height = self.height.max(height)
  }
  if self.native.maximum is Some((width, height)) {
    self.width = self.width.min(width)
    self.height = self.height.min(height)
  }
}
