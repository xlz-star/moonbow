// 超出窗口的弹层。弹层仍然是父窗口元素树的一部分：同一次布局、同一份焦点和按键分发、同一棵
// 语义树，坐标也还是父窗口的窗口坐标，只是可以为负或者大于窗口尺寸。放不进窗口的 `Positioner`
// 在预绘制时登记一层 `PopupSurface`，绘制时把它的图元从窗口场景搬到这一层自己的场景里；宿主
// 给每一层开一个没有边框、不抢焦点的小窗口来呈现，收到的鼠标事件加上这一层的原点，照常交给
// 父窗口的 `dispatch_mouse_event`。
//
// 所以键盘导航、Esc、点外面关闭、多级子菜单、读屏都和画在窗口里时走同一条路径。

///|
/// 弹层窗口比弹层内容每边多出的范围（逻辑像素），给阴影和入场动画留位置。
let popup_surface_margin : Float = 32.0

///|
/// 要放进弹层窗口的一层，宿主每帧用 `Window::popup_surfaces` 读取。
pub struct PopupSurface {
  /// 同一个弹层在连续几帧里编号不变
  id : Int32
  priv key : String
  /// 弹层窗口的范围，父窗口的窗口坐标（逻辑像素），含阴影的留白，四边落在设备像素上
  mut bounds : @scene.Bounds
  /// 弹层内容的范围，不含留白
  mut content : @scene.Bounds
  /// 从哪一层里打开的（子菜单的父菜单），直接从窗口里打开的是 `None`
  mut owner : Int32?
  /// 接收鼠标。提示气泡不接收，鼠标落到它下面的窗口上
  mut interactive : Bool
  /// 这一层的图元，原点是 `bounds` 的左上角，设备像素
  scene : @scene.Scene
  priv mut on_dismiss : ((Window, App) -> Unit)?
}

///|
/// 窗口里超出窗口的弹层。
priv struct PopupSurfaces {
  /// 本帧的各层，从下到上
  mut list : Array[PopupSurface]
  /// 上一帧的，按 `key` 接着用
  mut previous : Array[PopupSurface]
  /// 正在预绘制的内容属于哪一层（`list` 的下标），在窗口里是 -1
  mut current : Int32
}

///|
fn PopupSurfaces::new() -> PopupSurfaces {
  { list: [], previous: [], current: -1, }
}

///|
fn PopupSurfaces::begin_frame(self : PopupSurfaces) -> Unit {
  let list = self.previous
  list.clear()
  self.previous = self.list
  self.list = list
  self.current = -1
}

///|
/// 有没有哪一层盖住 `bounds` 的一部分：后画的弹层要在它上面，也得放进弹层窗口。
fn PopupSurfaces::covers(self : PopupSurfaces, bounds : @scene.Bounds) -> Bool {
  self.list.iter().any(s => overlap_area(s.content, bounds) > 0.0)
}

///|
/// 弹层怎么放进弹层窗口，见 `Positioner::popup_window`。
priv struct PopupOptions {
  interactive : Bool
  on_dismiss : ((Window, App) -> Unit)?
}

///|
/// 当前要超出窗口显示的弹层，从下到上。宿主在 `render_root` 之后读取。
pub fn Window::popup_surfaces(self : Window) -> ArrayView[PopupSurface] {
  self.popups.list[:]
}

///|
/// 关掉所有超出窗口的弹层：窗口失去激活、最小化，或者系统收走了弹层窗口时。画在窗口里的弹层
/// 不受影响。
pub fn Window::dismiss_popups(self : Window) -> Unit {
  guard !self.popups.list.is_empty() else { return }
  let callbacks = []
  for i = self.popups.list.length() - 1; i >= 0; i = i - 1 {
    if self.popups.list[i].on_dismiss is Some(f) {
      callbacks.push(f)
    }
  }
  self.app.update(() => {
    for f in callbacks {
      f(self, self.app)
    }
    self.refresh()
  })
}

///|
/// 窗口挪动、显示器变化后重新给弹层定位：屏幕上剩下的地方变了。
fn Window::reposition_popups(self : Window) -> Unit {
  if !self.popups.list.is_empty() {
    self.refresh()
  }
}

///|
/// 锚点 `near` 所在显示器的可用区域，换算成窗口坐标（逻辑像素）。平台不告诉窗口位置时
/// （Wayland）是窗口四周各放宽一个屏幕，由系统把弹层推回屏幕里；没有显示器信息时就是窗口自己。
pub fn Window::screen_area(
  self : Window,
  near : @scene.Bounds,
) -> @scene.Bounds {
  let (width, height) = self.viewport_size()
  let viewport = @scene.Bounds::new(0.0, 0.0, width, height)
  guard self.geometry() is Some(geometry) else { return viewport }
  let displays = self.app.displays()
  match geometry.content_bounds() {
    Some(content) => {
      let x = content.x + (near.x + near.width / 2.0) * geometry.unit
      let y = content.y + (near.y + near.height / 2.0) * geometry.unit
      guard display_at(displays, x, y) is Some(display) &&
        geometry.to_window(display.work_area) is Some(area) else {
        return viewport
      }
      area
    }
    None => {
      guard self.display() is Some(display) else { return viewport }
      let w = display.bounds.width / display.unit
      let h = display.bounds.height / display.unit
      @scene.Bounds::new(-w, -h, width + w * 2.0, height + h * 2.0)
    }
  }
}

///|
/// 弹层可以占用的范围（窗口坐标）：弹层能超出窗口时是 `near` 所在屏幕的可用区域，否则是
/// 窗口。自己算弹层大小、决定往哪边展开的控件用它代替 `viewport_size`。
pub fn Window::overlay_area(
  self : Window,
  near : @scene.Bounds,
) -> @scene.Bounds {
  if self.app.popup_windows() {
    self.screen_area(near)
  } else {
    let (width, height) = self.viewport_size()
    @scene.Bounds::new(0.0, 0.0, width, height)
  }
}

///|
/// 登记一层，返回它在 `popups.list` 里的下标。`bounds` 是弹层内容的范围，窗口坐标。
fn Window::open_popup(
  self : Window,
  options : PopupOptions,
  bounds : @scene.Bounds,
) -> Int32 {
  let popups = self.popups
  let path = self.global_element_id()
  let key = "\{path}#\{popups.list.iter().filter(s => s.key.has_prefix(path + "#")).count()}"
  let s = self.scale
  let padded = bounds.dilate(popup_surface_margin)
  let left = (padded.x * s).floor() / s
  let top = (padded.y * s).floor() / s
  let right = (padded.right() * s).ceil() / s
  let bottom = (padded.bottom() * s).ceil() / s
  let area = @scene.Bounds::new(left, top, right - left, bottom - top)
  let owner = if popups.current >= 0 {
    Some(popups.list[popups.current].id)
  } else {
    None
  }
  let surface = match popups.previous.search_by(old => old.key == key) {
    Some(i) => {
      let surface = popups.previous.remove(i)
      surface.bounds = area
      surface.content = bounds
      surface.owner = owner
      surface.interactive = options.interactive
      surface.on_dismiss = options.on_dismiss
      surface.scene.clear()
      surface
    }
    None =>
      {
        id: self.app.next_id(),
        key,
        bounds: area,
        content: bounds,
        owner,
        interactive: options.interactive,
        scene: @scene.Scene::new(),
        on_dismiss: options.on_dismiss,
      }
  }
  popups.list.push(surface)
  popups.list.length() - 1
}

///|
/// 在第 `index` 层里预绘制或绘制：裁剪范围从窗口换成这一层，里面再推迟的元素也算这一层的。
/// `index` 为 -1 时就在窗口里。
fn Window::in_popup(self : Window, index : Int32, f : () -> Unit) -> Unit {
  guard index >= 0 else { return f() }
  let outer = self.popups.current
  let outer_clip = self.clip
  let mask = @scene.ContentMask::new(self.popups.list[index].bounds)
  self.popups.current = index
  self.clip = mask
  self.content_masks.push(
    if self.transform.is_identity() {
      mask
    } else {
      self.local_clip()
    },
  )
  self.sync_scene_transform()
  f()
  self.content_masks.pop() |> ignore
  self.clip = outer_clip
  self.popups.current = outer
  self.sync_scene_transform()
}

///|
/// 同 `in_popup`，再把 `f` 画出的图元搬到这一层自己的场景里。
fn Window::paint_in_popup(self : Window, index : Int32, f : () -> Unit) -> Unit {
  guard index >= 0 else { return f() }
  let mark = self.scene.mark()
  self.in_popup(index, f)
  let surface = self.popups.list[index]
  self.scene.move_since(
    mark,
    surface.scene,
    -(surface.bounds.x * self.scale).round(),
    -(surface.bounds.y * self.scale).round(),
  )
}

// ---- 定位 ----

///|
/// 放下时弹层在锚点的哪一侧、那一侧放不放得下。
fn side_has_room(
  side : Placement,
  anchor : @scene.Bounds,
  bounds : @scene.Bounds,
  offset : Float,
  limits : Limits,
) -> Bool {
  // 取整和缩放会差出不到半个像素
  let eps : Float = 0.5
  match side {
    Top => anchor.y - offset - bounds.height >= limits.top - eps
    Bottom => anchor.bottom() + offset + bounds.height <= limits.bottom + eps
    Left => anchor.x - offset - bounds.width >= limits.left - eps
    Right => anchor.right() + offset + bounds.width <= limits.right + eps
  }
}

///|
/// 弹层放不放得进 `limits`：放得下，而且没有为了收进去而盖住锚点。沿锚点边的方向平移不算
/// 放不下。
fn popup_fits(
  strategy : Strategy,
  resolved : ResolvedPosition,
  offset : Float,
  limits : Limits,
  fit : FitMode,
) -> Bool {
  let eps : Float = 0.5
  let b = resolved.bounds
  if b.width > limits.right - limits.left + eps ||
    b.height > limits.bottom - limits.top + eps {
    return false
  }
  match strategy {
    Side(_, _) | Corner(_, OfAnchor) =>
      side_has_room(resolved.side(), resolved.anchor, b, offset, limits)
    Corner(corner, at) => {
      let used = resolved.anchor_corner.unwrap_or(corner)
      let p : Point = { x: resolved.anchor.x, y: resolved.anchor.y, }
      let wanted = bounds_from_anchor(used, p.x, p.y, b.width, b.height)
      let dx = (wanted.x - b.x).abs()
      let dy = (wanted.y - b.y).abs()
      match (at, fit) {
        // 指定了只平移：平移进来就算放得下
        (Pinned(_), Snap) => true
        // 跟着触发元素走的是子菜单，挂在菜单项旁边，上下挪不会盖住它
        (Tracking(_), Snap) => dx <= eps
        _ => dx <= eps && dy <= eps
      }
    }
  }
}
