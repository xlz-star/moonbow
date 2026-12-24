// 运行中控制窗口（移动、改大小、最大化……），窗口种类和父子关系。
//
// 控制方法只把命令排进队列，宿主在本轮事件处理完后用 `Window::take_commands` 取走执行：移动、
// 最大化会让系统同步发出尺寸变化，不能在更新实体的回调里重画。

///|
/// 弹层窗口贴在父窗口的哪里。
#derive(Eq, Debug)
pub(all) struct PopupAnchor {
  /// 锚点，父窗口的窗口坐标（逻辑像素）
  bounds : @scene.Bounds
  /// 放在锚点的哪一侧，屏幕上放不下时换到对侧
  placement : Placement
  align : PopupAlign
  /// 和锚点的间距
  offset : Float
}

///|
pub fn PopupAnchor::new(
  bounds : @scene.Bounds,
  placement~ : Placement = Bottom,
  align~ : PopupAlign = Start,
  offset~ : Float = 0.0,
) -> PopupAnchor {
  { bounds, placement, align, offset, }
}

///|
/// 窗口种类，`App::open_window` 的 `kind`。除 `Normal` 外都不出现在任务栏和程序坞里。
#derive(Eq, Debug)
pub(all) enum WindowKind {
  Normal
  /// 浮动面板：始终在普通窗口上面。`focusable` 为假时打开它、点它都不会抢走当前窗口的键盘
  /// 焦点，它也就收不到键盘输入
  Floating(focusable~ : Bool)
  /// 模态子窗口：跟随父窗口，打开期间父窗口不响应输入。必须给 `parent`
  Modal
  /// 弹层窗口：没有边框，不抢焦点，贴在父窗口的锚点旁并跟着它移动。键盘输入仍然给父窗口。
  /// 必须给 `parent`
  Popup(PopupAnchor)
}

///|
/// 窗口背景。
#derive(Eq, Debug)
pub(all) enum WindowBackdrop {
  Opaque
  /// 没画到的地方透出后面的窗口；底色（`background`）带透明度时按透明度混合
  Transparent
  /// 同 `Transparent`，后面的内容先由系统模糊：macOS 的毛玻璃、Windows 11 的亚克力。系统
  /// 不支持时等于 `Transparent`
  Blurred
  /// Windows 11 的云母，其余平台等于 `Blurred`
  Mica
}

///|
/// 交给宿主执行的窗口命令。
#derive(Eq, Debug)
pub(all) enum WindowCommand {
  /// 外框左上角，桌面坐标
  Move(Point)
  /// 内容区的宽高，逻辑像素
  Resize(Float, Float)
  MinimumSize((Float, Float)?)
  MaximumSize((Float, Float)?)
  Resizable(Bool)
  AlwaysOnTop(Bool)
  Minimize
  Maximize
  Fullscreen(Bool)
  /// 从最小化、最大化或全屏还原
  Restore
}

///|
/// 窗口种类和父子关系在 `Window` 里的记录。
priv struct WindowRelations {
  mut kind : WindowKind
  mut parent : Window?
  children : Array[Window]
  commands : Array[WindowCommand]
}

///|
fn WindowRelations::new() -> WindowRelations {
  { kind: Normal, parent: None, children: [], commands: [], }
}

///|
fn Window::send(
  self : Window,
  feature : WindowFeature,
  command : WindowCommand,
) -> Bool {
  guard self.app.supports(feature) && !self.closing else { return false }
  self.relations.commands.push(command)
  true
}

///|
/// 宿主取走排队的命令。
pub fn Window::take_commands(self : Window) -> Array[WindowCommand] {
  if self.relations.commands.is_empty() {
    return []
  }
  let commands = self.relations.commands.copy()
  self.relations.commands.clear()
  commands
}

///|
/// 把外框左上角移到 `position`（桌面坐标）。返回平台支不支持，以下几个方法都一样。
pub fn Window::move_to(self : Window, position : Point) -> Bool {
  self.send(Position, Move(position))
}

///|
/// 把内容区改成 `width` x `height` 逻辑像素。
pub fn Window::resize_to(self : Window, width : Float, height : Float) -> Bool {
  self.send(Resize, Resize(width, height))
}

///|
/// 内容区的最小尺寸（宽, 高，逻辑像素），`None` 取消限制。
pub fn Window::set_minimum_size(self : Window, size : (Float, Float)?) -> Bool {
  self.send(Resize, MinimumSize(size))
}

///|
/// 内容区的最大尺寸（宽, 高，逻辑像素），`None` 取消限制。
pub fn Window::set_maximum_size(self : Window, size : (Float, Float)?) -> Bool {
  self.send(Resize, MaximumSize(size))
}

///|
/// 用户能不能拖边缘改大小。
pub fn Window::set_resizable(self : Window, resizable : Bool) -> Bool {
  self.send(Resize, Resizable(resizable))
}

///|
/// 是否始终在普通窗口上面。
pub fn Window::set_always_on_top(self : Window, on_top : Bool) -> Bool {
  self.send(AlwaysOnTop, AlwaysOnTop(on_top))
}

///|
pub fn Window::minimize(self : Window) -> Bool {
  self.send(State, Minimize)
}

///|
/// 最大化；macOS 上是缩放（绿色按钮按住 Option 的效果）。
pub fn Window::maximize(self : Window) -> Bool {
  self.send(State, Maximize)
}

///|
/// 进入或退出全屏。
pub fn Window::set_fullscreen(self : Window, fullscreen : Bool) -> Bool {
  self.send(State, Fullscreen(fullscreen))
}

///|
/// 从最小化、最大化或全屏还原成普通窗口。
pub fn Window::restore(self : Window) -> Bool {
  self.send(State, Restore)
}

///|
/// 把窗口带到前台并交给它键盘焦点；上面有模态子窗口时激活那个子窗口。
pub fn Window::activate(self : Window) -> Unit {
  match self.modal_child() {
    Some(child) => child.raise_window = true
    None => self.raise_window = true
  }
}

// ---- 父子关系 ----

///|
pub fn Window::kind(self : Window) -> WindowKind {
  self.relations.kind
}

///|
/// 打开它时给的父窗口。
pub fn Window::parent(self : Window) -> Window? {
  self.relations.parent
}

///|
/// 还开着的子窗口，按打开的顺序。
pub fn Window::children(self : Window) -> Array[Window] {
  self.relations.children.filter(w => !w.closing)
}

///|
/// 挡着这个窗口的模态子窗口：有几层时是最里面的那个。
pub fn Window::modal_child(self : Window) -> Window? {
  let children = self.relations.children
  for i = children.length() - 1; i >= 0; i = i - 1 {
    let child = children[i]
    if child.relations.kind is Modal && !child.closing {
      return Some(child.modal_child().unwrap_or(child))
    }
  }
  None
}

///|
/// 有模态子窗口开着，不响应输入。
pub fn Window::is_blocked(self : Window) -> Bool {
  self.modal_child() is Some(_)
}

///|
/// 从这个窗口往下的整棵树，子窗口在父窗口前面，后打开的在前。
fn Window::family(self : Window, out : Array[Window]) -> Unit {
  let children = self.relations.children
  for i = children.length() - 1; i >= 0; i = i - 1 {
    children[i].family(out)
  }
  out.push(self)
}

///|
/// 登记父窗口和种类。模态子窗口打开时父窗口放下手头的输入。
fn Window::adopt(self : Window, kind : WindowKind, parent : Window?) -> Unit {
  self.relations.kind = kind
  self.relations.parent = parent
  guard parent is Some(parent) else { return }
  parent.relations.children.push(self)
  if kind is Modal {
    parent.app.update(() => {
      parent.dismiss_popups()
      parent.cancel_touch()
      parent.cancel_pointers()
      parent.cancel_gestures(parent.gestures.target)
      parent.release_presses()
      parent.pending_drag.clear()
      parent.mouse_exited()
    })
  }
}

///|
/// 窗口释放时解除关系：还开着的子窗口跟着关，父窗口不再被挡住。
fn Window::orphan(self : Window) -> Unit {
  let relations = self.relations
  for child in relations.children {
    child.closing = true
    child.relations.parent = None
  }
  relations.children.clear()
  relations.commands.clear()
  if relations.parent is Some(parent) {
    parent.relations.children.retain(w => !physical_equal(w, self))
    relations.parent = None
    if relations.kind is Modal && !parent.closing {
      parent.activate()
    }
  }
}

// ---- 打开时的位置 ----

///|
/// 打开窗口时放在哪里，`WindowRequest::initial` 的结果。
pub struct InitialPlacement {
  /// 外框左上角，桌面坐标；`None` 由系统决定
  position : Point?
  /// 内容区的宽高，逻辑像素
  width : Float
  height : Float
  state : WindowState
}

///|
/// 按请求里的保存区域、位置、显示器和窗口种类，算出打开时放在哪里。`created` 是窗口刚创建时的
/// 样子，用它的标题栏和边框；宿主在创建窗口之后、显示之前调用。
pub fn WindowRequest::initial(
  self : WindowRequest,
  displays : Array[DisplayInfo],
  created : WindowGeometry,
) -> InitialPlacement {
  if self.placement is Some(saved) {
    let fitted = saved.fit_to(displays)
    return {
      position: fitted.position,
      width: fitted.width,
      height: fitted.height,
      state: fitted.state,
    }
  }
  let (width, height) = (self.width, self.height)
  let find = (id : String) => {
    displays.search_by(d => d.id == id).map(i => displays[i])
  }
  // 窗口可能要移到缩放不同的显示器上，边框也按那里的缩放算
  let outer = (unit : Float) => {
    let ratio = unit / created.unit
    let f = created.frame
    (
      width * unit + (f.left + f.right) * ratio,
      height * unit + (f.top + f.bottom) * ratio,
    )
  }
  let position : Point? = match self.position {
    Some(position) => Some(position)
    None =>
      match (self.kind, self.parent, self.display) {
        (Popup(anchor), Some(parent), _) =>
          parent.popup_window_position(anchor, width, height)
        (_, _, Some(id)) if find(id) is Some(display) => {
          let (w, h) = outer(display.unit)
          Some(centered_in(display.work_area, display.work_area, w, h))
        }
        (Modal, Some(parent), _) =>
          if parent.geometry() is Some(geometry) &&
            geometry.outer_bounds() is Some(around) &&
            parent.display() is Some(display) {
            let (w, h) = outer(geometry.unit)
            Some(centered_in(around, display.work_area, w, h))
          } else {
            None
          }
        _ => None
      }
  }
  { position, width, height, state: self.state, }
}

///|
/// 弹层窗口（`width` x `height` 逻辑像素）的左上角，桌面坐标。平台不告诉窗口位置时是 `None`。
pub fn Window::popup_window_position(
  self : Window,
  anchor : PopupAnchor,
  width : Float,
  height : Float,
) -> Point? {
  guard self.geometry() is Some(geometry) &&
    geometry.content_bounds() is Some(content) else {
    return None
  }
  let bounds = self.place_popup_window(anchor, width, height)
  Some({
    x: content.x + bounds.x * geometry.unit,
    y: content.y + bounds.y * geometry.unit,
  })
}

///|
/// 弹层窗口在父窗口坐标里的位置（逻辑像素），收进锚点所在显示器的可用区域。
pub fn Window::place_popup_window(
  self : Window,
  anchor : PopupAnchor,
  width : Float,
  height : Float,
) -> @scene.Bounds {
  resolve_side(
    anchor.bounds,
    Some(anchor.placement),
    anchor.align,
    width,
    height,
    anchor.offset,
    Limits::new(self.screen_area(anchor.bounds), @scene.Edges::all(0.0), None),
    LayoutDirection::global(self.app),
  ).bounds
}
