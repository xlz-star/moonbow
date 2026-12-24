// 窗口的位置、大小和状态：当前值（`WindowGeometry`，宿主上报）、可以保存的还原区域
// （`WindowPlacement`），以及把保存的区域放回现在的显示器上。都是纯计算，不碰系统接口。

///|
/// 窗口状态。
#derive(Eq, Debug)
pub(all) enum WindowState {
  Normal
  Minimized
  Maximized
  Fullscreen
}

///|
/// 窗口此刻的位置、大小和状态，由宿主上报。
#derive(Eq, Debug)
pub(all) struct WindowGeometry {
  /// 外框（含标题栏）左上角，桌面坐标。Wayland 不告诉应用位置，是 `None`
  position : Point?
  /// 标题栏和边框的宽度，桌面坐标
  frame : @scene.Edges
  /// 内容区的宽高，逻辑像素
  width : Float
  height : Float
  /// 一个逻辑像素占多少桌面坐标，见 `DisplayInfo::unit`
  unit : Float
  state : WindowState
  /// 所在显示器的标识，见 `DisplayInfo::id`
  display : String?
}

///|
/// 外框的区域，桌面坐标。
pub fn WindowGeometry::outer_bounds(self : WindowGeometry) -> @scene.Bounds? {
  guard self.position is Some(p) else { return None }
  let f = self.frame
  Some(
    @scene.Bounds::new(
      p.x,
      p.y,
      self.width * self.unit + f.left + f.right,
      self.height * self.unit + f.top + f.bottom,
    ),
  )
}

///|
/// 内容区的区域，桌面坐标。
pub fn WindowGeometry::content_bounds(self : WindowGeometry) -> @scene.Bounds? {
  guard self.position is Some(p) else { return None }
  Some(
    @scene.Bounds::new(
      p.x + self.frame.left,
      p.y + self.frame.top,
      self.width * self.unit,
      self.height * self.unit,
    ),
  )
}

///|
/// 桌面坐标的区域换成窗口坐标（逻辑像素，原点是内容区左上角）。窗口缩放和显示器缩放不同时，
/// 按窗口的缩放换算：画面是按窗口的缩放画的。
fn WindowGeometry::to_window(
  self : WindowGeometry,
  area : @scene.Bounds,
) -> @scene.Bounds? {
  guard self.position is Some(p) && self.unit > 0.0 else { return None }
  let u = self.unit
  Some(
    @scene.Bounds::new(
      (area.x - p.x - self.frame.left) / u,
      (area.y - p.y - self.frame.top) / u,
      area.width / u,
      area.height / u,
    ),
  )
}

///|
/// 窗口贴住了可用区域的哪几条边（系统的分屏、拖到边上贴靠）。自绘标题栏的窗口据此去掉贴边
/// 一侧的圆角和阴影。
#derive(Eq, Debug)
pub(all) struct TiledEdges {
  top : Bool
  right : Bool
  bottom : Bool
  left : Bool
}

///|
/// 允许差 1 个单位：缩放后的尺寸会取整。
fn tiled_edges(outer : @scene.Bounds, work_area : @scene.Bounds) -> TiledEdges {
  let near = (a : Float, b : Float) => (a - b).abs() <= 1.0
  let top = near(outer.y, work_area.y)
  let bottom = near(outer.bottom(), work_area.bottom())
  let left = near(outer.x, work_area.x)
  let right = near(outer.right(), work_area.right())
  // 只碰到一条边是普通窗口恰好停在边上；贴靠的窗口至少占满一个方向
  if (top && bottom) || (left && right) {
    { top, right, bottom, left, }
  } else {
    { top: false, right: false, bottom: false, left: false, }
  }
}

///|
/// 保存时的显示器，恢复时用来判断它还在不在、变没变。
#derive(Eq, Debug)
pub(all) struct PlacementDisplay {
  id : String
  bounds : @scene.Bounds
  unit : Float
}

///|
/// 可以保存的窗口区域：最大化、全屏时是还原之后的区域，另外记着状态。用 `encode` 存成
/// 字符串，下次启动用 `decode` 读出来交给 `platform.WindowOptions` 或 `App::open_window` 的
/// `placement`。
#derive(Eq, Debug)
pub(all) struct WindowPlacement {
  /// 外框左上角，桌面坐标；平台不告诉位置时是 `None`，恢复时只恢复大小
  position : Point?
  /// 内容区的宽高，逻辑像素
  width : Float
  height : Float
  /// 外框比内容区宽多少、高多少，桌面坐标
  frame_width : Float
  frame_height : Float
  /// `Normal`、`Maximized` 或 `Fullscreen`
  state : WindowState
  display : PlacementDisplay?
}

///|
fn state_name(state : WindowState) -> String {
  match state {
    Normal => "normal"
    Minimized => "minimized"
    Maximized => "maximized"
    Fullscreen => "fullscreen"
  }
}

///|
fn json_float(value : Float) -> Json {
  Json::number(value.to_double())
}

///|
/// 存成一行 JSON。
pub fn WindowPlacement::encode(self : WindowPlacement) -> String {
  let obj : Map[String, Json] = {
    "width": json_float(self.width),
    "height": json_float(self.height),
    "frame_width": json_float(self.frame_width),
    "frame_height": json_float(self.frame_height),
    "state": Json::string(state_name(self.state)),
  }
  if self.position is Some(p) {
    obj["x"] = json_float(p.x)
    obj["y"] = json_float(p.y)
  }
  if self.display is Some(d) {
    obj["display"] = Json::object({
      "id": Json::string(d.id),
      "x": json_float(d.bounds.x),
      "y": json_float(d.bounds.y),
      "width": json_float(d.bounds.width),
      "height": json_float(d.bounds.height),
      "unit": json_float(d.unit),
    })
  }
  Json::object(obj).stringify()
}

///|
fn field(obj : Map[String, Json], key : String) -> Float? {
  match obj.get(key) {
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() =>
      Some(Float::from_double(n))
    _ => None
  }
}

///|
/// 读出 `encode` 的结果。内容不完整或尺寸无效时返回 `None`，按没有保存过处理。
pub fn WindowPlacement::decode(text : String) -> WindowPlacement? {
  let json = @json.parse(text) catch { _ => return None }
  guard json is Object(obj) &&
    field(obj, "width") is Some(width) &&
    field(obj, "height") is Some(height) &&
    width > 0.0 &&
    height > 0.0 else {
    return None
  }
  let position : Point? = match (field(obj, "x"), field(obj, "y")) {
    (Some(x), Some(y)) => Some({ x, y, })
    _ => None
  }
  let display : PlacementDisplay? = if obj.get("display") is Some(Object(d)) &&
    d.get("id") is Some(String(id)) &&
    field(d, "x") is Some(x) &&
    field(d, "y") is Some(y) &&
    field(d, "width") is Some(w) &&
    field(d, "height") is Some(h) &&
    field(d, "unit") is Some(unit) &&
    unit > 0.0 {
    Some({ id, bounds: @scene.Bounds::new(x, y, w, h), unit, })
  } else {
    None
  }
  Some({
    position,
    width,
    height,
    frame_width: field(obj, "frame_width").unwrap_or(0.0).max(0.0),
    frame_height: field(obj, "frame_height").unwrap_or(0.0).max(0.0),
    state: match obj.get("state") {
      Some(String("maximized")) => Maximized
      Some(String("fullscreen")) => Fullscreen
      _ => Normal
    },
    display,
  })
}

///|
/// 窗口顶端这么高的一条（逻辑像素）算标题栏：恢复后至少要有一段落在可用区域里，否则拖不动。
let title_strip_height : Float = 28.0

///|
/// 标题栏至少露出这么宽（逻辑像素）才够得着。
let title_strip_width : Float = 100.0

///|
/// 标题栏露在各显示器可用区域里的部分够不够拖。
fn title_reachable(
  outer : @scene.Bounds,
  unit : Float,
  displays : Array[DisplayInfo],
) -> Bool {
  let strip = @scene.Bounds::new(
    outer.x,
    outer.y,
    outer.width,
    title_strip_height * unit,
  )
  let wanted = (title_strip_width * unit).min(outer.width)
  let mut visible : Float = 0.0
  let mut above = false
  for display in displays {
    let area = display.work_area
    let width = strip.right().min(area.right()) - strip.x.max(area.x)
    let height = strip.bottom().min(area.bottom()) - strip.y.max(area.y)
    if width > 0.0 && height >= strip.height * 0.5 {
      visible += width
      // 顶边伸到菜单栏或屏幕外面时标题栏按钮点不到
      above = above || strip.y < area.y - 1.0
    }
  }
  visible >= wanted && !above
}

///|
/// 把保存的区域放回现在的显示器上，结果一定在可见范围内：
///
/// - 原来的显示器还在、没有变化：原样返回，包括用户特意拖出去一部分的窗口，只要标题栏还
///   够得着；
/// - 显示器挪了位置、换了分辨率或缩放：跟着它挪，再整个收进可用区域，放不下就缩小；
/// - 显示器不在了：放到和原来的区域重叠最多的那台，都不重叠时放到主显示器，同样收进可用区域。
///
/// `App::open_window` 的 `placement` 会自动调用它；自己处理保存的区域时才需要直接用。没有
/// 显示器信息时位置是 `None`，由系统决定。
pub fn WindowPlacement::fit_to(
  self : WindowPlacement,
  displays : Array[DisplayInfo],
) -> WindowPlacement {
  let same = match self.display {
    Some(saved) =>
      displays.search_by(d => d.id == saved.id).map(i => (displays[i], saved))
    None => None
  }
  let old_unit = match self.display {
    Some(saved) => saved.unit
    None => 1.0
  }
  let outer_at = (p : Point, unit : Float) => {
    let ratio = unit / old_unit
    @scene.Bounds::new(
      p.x,
      p.y,
      self.width * unit + self.frame_width * ratio,
      self.height * unit + self.frame_height * ratio,
    )
  }
  if self.position is Some(p) &&
    same is Some((display, saved)) &&
    display.bounds == saved.bounds &&
    display.unit == saved.unit &&
    title_reachable(outer_at(p, display.unit), display.unit, displays) {
    return self
  }
  let target = match same {
    Some((display, _)) => Some(display)
    None =>
      match self.position {
        Some(p) =>
          match display_overlapping(displays, outer_at(p, old_unit)) {
            Some(display) => Some(display)
            None => primary_of(displays)
          }
        None => primary_of(displays)
      }
  }
  guard target is Some(display) else { return { ..self, position: None, } }
  let unit = display.unit
  let ratio = unit / old_unit
  let area = display.work_area
  let frame_width = self.frame_width * ratio
  let frame_height = self.frame_height * ratio
  let width = self.width.min((area.width - frame_width) / unit).max(1.0)
  let height = self.height.min((area.height - frame_height) / unit).max(1.0)
  let outer_width = width * unit + frame_width
  let outer_height = height * unit + frame_height
  // 相对原显示器左上角的位置保持不变；原来的位置就在这台上时不用换算
  let origin : Point? = match (self.position, self.display) {
    (Some(p), Some(saved)) =>
      if saved.id != display.id &&
        display_overlapping([display], outer_at(p, old_unit)) is Some(_) {
        Some(p)
      } else {
        Some({
          x: display.bounds.x + (p.x - saved.bounds.x) * ratio,
          y: display.bounds.y + (p.y - saved.bounds.y) * ratio,
        })
      }
    (position, _) => position
  }
  {
    position: origin.map(
      // 放不下时左上角优先，标题栏总是可见
      p => {
        x: p.x.min(area.right() - outer_width).max(area.x),
        y: p.y.min(area.bottom() - outer_height).max(area.y),
      },
    ),
    width,
    height,
    frame_width,
    frame_height,
    state: self.state,
    display: Some({ id: display.id, bounds: display.bounds, unit, }),
  }
}

///|
/// 外框 `width` x `height`（桌面坐标）在 `around` 中间、并收进 `area` 时的左上角。
fn centered_in(
  around : @scene.Bounds,
  area : @scene.Bounds,
  width : Float,
  height : Float,
) -> Point {
  let x = around.x + (around.width - width) / 2.0
  let y = around.y + (around.height - height) / 2.0
  {
    x: x.min(area.right() - width).max(area.x),
    y: y.min(area.bottom() - height).max(area.y),
  }
}

// ---- 窗口上的查询 ----

///|
/// 窗口位置和状态在 `Window` 里的记录。
priv struct WindowPlacementState {
  mut current : WindowGeometry?
  /// 最近一次处在普通状态时的样子，最大化、全屏期间保持不变
  mut normal : WindowGeometry?
  /// 最小化之前的状态，保存时用它：没有人想让应用下次启动时是最小化的
  mut restore_state : WindowState
  observers : Array[(Int32, (WindowGeometry, Window, App) -> Unit)]
}

///|
fn WindowPlacementState::new() -> WindowPlacementState {
  { current: None, normal: None, restore_state: Normal, observers: [], }
}

///|
/// 窗口现在的位置、大小和状态。平台没有这个信息时（移动端、网页）是 `None`。
pub fn Window::geometry(self : Window) -> WindowGeometry? {
  self.placement_state.current
}

///|
/// 窗口状态；平台没有这个信息时是 `Normal`。
pub fn Window::state(self : Window) -> WindowState {
  match self.placement_state.current {
    Some(geometry) => geometry.state
    None => Normal
  }
}

///|
/// 窗口所在的显示器：跨两台时由系统决定算哪一台。
pub fn Window::display(self : Window) -> DisplayInfo? {
  let displays = self.app.displays()
  match self.placement_state.current {
    Some({ display: Some(id), .. }) =>
      displays.search_by(d => d.id == id).map(i => displays[i])
    // 没有显示器接口的平台只有一台
    _ => if displays is [only] { Some(only) } else { None }
  }
}

///|
/// 窗口贴住了可用区域的哪几条边。平台不告诉窗口位置时（Wayland）是 `None`。
pub fn Window::tiled_edges(self : Window) -> TiledEdges? {
  guard self.placement_state.current is Some(geometry) &&
    geometry.outer_bounds() is Some(outer) &&
    self.display() is Some(display) else {
    return None
  }
  Some(tiled_edges(outer, display.work_area))
}

///|
/// 可以保存的区域：最大化、全屏、最小化时是还原之后的区域。窗口还没显示，或者平台没有这个
/// 信息时是 `None`。
pub fn Window::placement(self : Window) -> WindowPlacement? {
  let st = self.placement_state
  guard st.current is Some(current) else { return None }
  let normal = st.normal.unwrap_or(current)
  let displays = self.app.displays()
  let find = (id : String?) => {
    match id {
      Some(id) => displays.search_by(d => d.id == id).map(i => displays[i])
      None => None
    }
  }
  let mut position = normal.position
  let mut display = find(normal.display)
  // 最大化之后又挪到了别的显示器：下次在那台上打开
  if find(current.display) is Some(now) &&
    display is Some(before) &&
    now.id != before.id {
    position = position.map(p => {
      x: now.bounds.x + (p.x - before.bounds.x),
      y: now.bounds.y + (p.y - before.bounds.y),
    })
    display = Some(now)
  }
  let f = normal.frame
  Some({
    position,
    width: normal.width,
    height: normal.height,
    frame_width: f.left + f.right,
    frame_height: f.top + f.bottom,
    state: if current.state is Minimized {
      st.restore_state
    } else {
      current.state
    },
    display: display.map(d => PlacementDisplay::{
      id: d.id,
      bounds: d.bounds,
      unit: d.unit,
    }),
  })
}

///|
/// 窗口移动、改大小、换显示器、最大化、最小化、进出全屏后调用 `f`。拖动期间会连续调用；
/// 用 `prefs` 保存时不用自己合并，见 `docs/windows.md` 的例子。
pub fn Window::observe_geometry(
  self : Window,
  f : (WindowGeometry, Window, App) -> Unit,
) -> Subscription {
  let key = self.app.next_id()
  let observers = self.placement_state.observers
  observers.push((key, f))
  { cancel: Some(() => observers.retain(entry => entry.0 != key)), }
}

///|
/// 宿主每轮事件循环上报一次，没有变化时什么也不做。
pub fn Window::set_geometry(self : Window, geometry : WindowGeometry) -> Unit {
  let st = self.placement_state
  guard st.current != Some(geometry) else { return }
  st.current = Some(geometry)
  match geometry.state {
    Normal => {
      st.normal = Some(geometry)
      st.restore_state = Normal
    }
    Minimized => self.dismiss_popups()
    state => st.restore_state = state
  }
  self.reposition_popups()
  self.app.update(() => {
    for entry in st.observers.copy() {
      (entry.1)(geometry, self, self.app)
    }
  })
}
