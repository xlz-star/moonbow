// 锚定弹出层：测出子元素自己的尺寸，按锚点选边、对齐、翻到对侧、收进窗口，
// 再把子元素放到最终位置。弹出框、提示、下拉菜单、右键菜单都用它，一般放在
// `deferred` 里，画在最上层、不受祖先裁剪。
//
// 几何计算见 `positioner.mbt`。这里是元素本身：
//
// - 布局：子元素放在一个绝对定位的 flex 容器里按自己的内容定尺寸，不会被
//   锚点（比如一个小按钮）的宽度挤窄。
// - 默认锚点是父元素的边框盒：容器（`Div`）预绘制子元素时把自己的范围压进
//   `Window::parent_bounds`，推迟的元素登记时记下栈顶（见 `deferred.mbt`），所以
//   放在 `deferred` 里也锚在原位置的父元素上。
// - 预绘制：布局算完、尺寸已知时定位，子元素直接在最终位置预绘制，所以命中
//   区域、事件位置、绘制都跟着最终位置走，不需要平移。

///|
/// 锚点矩形从哪来。
priv enum AnchorSource {
  /// 父元素的边框盒（窗口根下的元素是整个窗口）
  Parent
  /// 指定的矩形，与元素所在的坐标系相同
  Given(@scene.Bounds)
  /// 每次预绘制时取：触发元素量出位置后弹出层跟着它
  Measured(() -> @scene.Bounds)
}

///|
/// 锚定的元素：把子元素当作弹出层，按锚点定位。
///
/// 两种定位方式：
///
/// - `Positioner::side`：放在锚点矩形的一侧（`placement`），沿这一侧按 `align`
///   对齐，相距 `offset`；放不下时翻到对侧，两侧都放不下选空间大的，最后收进
///   窗口。`ResolvedPosition::placement` 报告最终选了哪一侧。
/// - `Positioner::corner` / `Positioner::anchored`：弹出层的某个锚角贴在定位点
///   上（GPUI 的 `anchored()`），不翻侧，只按 `FitMode` 收进窗口。
///
/// 锚点矩形默认是父元素的边框盒（连边框一起），也可以用
/// `anchor_bounds` 指定，比如另一个元素量出来的位置。元素的坐标系与它所在位置
/// 的局部坐标相同：在 `Window::with_transform` 里时，窗口范围、边距都按局部
/// 坐标换算，弹出层跟着祖先的变换一起缩放、旋转。
///
/// 弹出层的位置按设备像素取整，文字边缘保持清晰。
pub struct Positioner {
  priv mut strategy : Strategy
  priv mut anchor : AnchorSource
  priv mut offset : Float
  priv mut margin : @scene.Edges
  priv mut boundary : @scene.Bounds?
  priv mut fit : FitMode
  priv mut direction : LayoutDirection?
  priv mut occlude : Bool
  priv mut match_anchor_width : Bool
  priv mut on_position : ((ResolvedPosition) -> Unit)?
  priv mut popup : PopupOptions?
  priv children : Array[AnyElement]
  /// 本帧装子元素的布局节点
  priv mut surface : LayoutId
  /// 本帧放进了哪一个弹层窗口（`Window::popups` 里的下标），在窗口里为 -1
  priv mut layer : Int32
}

///|
fn Positioner::make(strategy : Strategy) -> Positioner {
  {
    strategy,
    anchor: Parent,
    offset: 0.0,
    margin: @scene.Edges::all(4.0),
    boundary: None,
    fit: Snap,
    direction: None,
    occlude: false,
    match_anchor_width: false,
    on_position: None,
    popup: None,
    children: [],
    surface: LayoutId(-1),
    layer: -1,
  }
}

///|
/// 放在锚点矩形的一侧，放不下时翻到对侧。默认偏好上方、居中对齐、不留间距。
pub fn Positioner::side() -> Positioner {
  Positioner::make(Side(None, Center))
}

///|
/// 弹出层的 `anchor` 角贴在 `position`（元素所在坐标系）上，不翻到对侧，
/// 只收进窗口。与 GPUI 的 `anchored().anchor(..).position(..)` 相同。
pub fn Positioner::corner(anchor : Anchor, position : Point) -> Positioner {
  Positioner::make(Corner(anchor, Pinned(position)))
}

///|
/// 同 `corner`，定位点每次预绘制时由 `position` 给出：触发元素量出位置后，
/// 打开着的弹出层跟着它走。
pub fn Positioner::corner_with(
  anchor : Anchor,
  position : () -> Point,
) -> Positioner {
  Positioner::make(Corner(anchor, Tracking(position)))
}

///|
/// 弹出层的 `anchor` 角贴在锚点矩形的对边上：`TopLeft` 贴锚点的左下角，
/// `BottomRight` 贴右上角，`LeftCenter` 贴右边中点，依此类推（见
/// `anchor_position`），`offset` 是沿向外方向的间距。不翻到对侧，只收进窗口，
/// `fit(SwitchAnchor)` 时放不下会换到对侧的锚角。
pub fn Positioner::anchored(anchor : Anchor) -> Positioner {
  Positioner::make(Corner(anchor, OfAnchor))
}

///|
/// 偏好的一侧，只对 `Positioner::side` 有效；默认上方。
pub fn Positioner::placement(
  self : Positioner,
  placement : Placement,
) -> Positioner {
  if self.strategy is Side(_, align) {
    self.strategy = Side(Some(placement), align)
  }
  self
}

///|
/// 沿所在侧的对齐方式，只对 `Positioner::side` 有效；默认居中。
pub fn Positioner::align(self : Positioner, align : PopupAlign) -> Positioner {
  if self.strategy is Side(placement, _) {
    self.strategy = Side(placement, align)
  }
  self
}

///|
/// 弹出层和锚点之间的间距。侧边定位时放不放得下也把它算在内；`anchored`
/// 定位时是沿向外方向的间距；`corner` 的定位点已经给定，间距无效。
pub fn Positioner::offset(self : Positioner, offset : Float) -> Positioner {
  self.offset = offset
  self
}

///|
/// 更新 `corner` 的定位点，不用重新构造；对其它定位方式无效。
pub fn Positioner::position(self : Positioner, position : Point) -> Positioner {
  if self.strategy is Corner(anchor, Pinned(_)) {
    self.strategy = Corner(anchor, Pinned(position))
  }
  self
}

///|
/// 指定锚点矩形（元素所在的坐标系），代替默认的父元素范围。
pub fn Positioner::anchor_bounds(
  self : Positioner,
  bounds : @scene.Bounds,
) -> Positioner {
  self.anchor = Given(bounds)
  self
}

///|
/// 锚点矩形每次预绘制时由 `bounds` 给出：触发元素的位置在同一帧里量出后，
/// 弹出层跟着它走，不会晚一帧。开了 `match_anchor_width` 时宽度在布局阶段取，
/// 是上一次量出的值。
pub fn Positioner::anchor_bounds_with(
  self : Positioner,
  bounds : () -> @scene.Bounds,
) -> Positioner {
  self.anchor = Measured(bounds)
  self
}

///|
/// 弹出层和窗口边缘（或 `boundary`）之间至少留出的距离，默认 4。窗口边缘不含系统栏和
/// 软键盘盖住的部分，见 `Window::safe_bounds`。
pub fn Positioner::margin(self : Positioner, margin : Float) -> Positioner {
  self.margin = @scene.Edges::all(margin)
  self
}

///|
/// 四边分别指定边距。
pub fn Positioner::margin_edges(
  self : Positioner,
  margin : @scene.Edges,
) -> Positioner {
  self.margin = margin
  self
}

///|
/// 让弹出层收进 `boundary`（元素所在的坐标系）而不是整个窗口：翻侧和平移都
/// 按它的边。边界贴着窗口边的那一侧仍然保留窗口的边距。
pub fn Positioner::boundary(
  self : Positioner,
  boundary : @scene.Bounds,
) -> Positioner {
  self.boundary = Some(boundary)
  self
}

///|
/// 放不进窗口时的适配方式，只对角落定位有效，默认 `Snap`。
pub fn Positioner::fit(self : Positioner, fit : FitMode) -> Positioner {
  self.fit = fit
  self
}

///|
/// 布局方向：从右到左时，侧边定位的水平 `PopupAlign::Start` / `End` 对调。
/// 默认跟随应用的布局方向（`LayoutDirection::global`），这里指定的优先。
/// 锚角不会自动对调，要用 `logical_anchor` 先换好。
pub fn Positioner::direction(
  self : Positioner,
  direction : LayoutDirection,
) -> Positioner {
  self.direction = Some(direction)
  self
}

///|
/// 挡住弹出层下面的鼠标：弹出层盖住的区域属于它，下面的元素不算悬停，也收不到
/// 冒泡的鼠标事件。默认不挡，因为挡住鼠标的提示会让触发它的元素失去悬停，
/// 提示随即消失。可交互的弹出层（弹出框、菜单、下拉）应该打开。
pub fn Positioner::occlude(self : Positioner) -> Positioner {
  self.occlude = true
  self
}

///|
/// 弹出层的宽度等于锚点的宽度（下拉菜单）。默认弹出层按内容定宽，不受锚点
/// 宽度限制。打开后子元素纵向排列，并拉伸到这个宽度。
pub fn Positioner::match_anchor_width(self : Positioner) -> Positioner {
  self.match_anchor_width = true
  self
}

///|
/// 定位好之后、子元素预绘制之前调用，参数是最终位置和选择的一侧。组件在这里
/// 记下弹出层的位置（滑入方向、箭头）。
pub fn Positioner::on_position(
  self : Positioner,
  callback : (ResolvedPosition) -> Unit,
) -> Positioner {
  self.on_position = Some(callback)
  self
}

///|
/// 放不进窗口时放进单独的弹层窗口，超出父窗口显示。只在应用打开了
/// `App::set_popup_windows`、平台也支持时起作用，而且要在 `deferred` 里；指定了
/// `boundary` 的弹出层始终留在边界里。
///
/// 弹出层放在窗口里要盖住锚点才放得下，或者根本放不下，才算放不进；从弹层窗口里再打开的
/// （子菜单）、会被别的弹层窗口挡住的，也放进弹层窗口。
///
/// - `on_dismiss`：窗口失去激活、最小化，或系统收走弹层窗口时调用，在里面关掉弹出层；
/// - `interactive`：接不接收鼠标，提示气泡这类只看不点的传 `false`。
pub fn Positioner::popup_window(
  self : Positioner,
  on_dismiss? : (Window, App) -> Unit,
  interactive~ : Bool = true,
) -> Positioner {
  self.popup = Some({ interactive, on_dismiss, })
  self
}

///|
pub fn[E : IntoElement] Positioner::child(
  self : Positioner,
  child : E,
) -> Positioner {
  self.children.push(child.into_any())
  self
}

///|
pub impl IntoElement for Positioner with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend Positioner with IntoElement::{into_any}

///|
pub impl ParentElement for Positioner with fn add_children(self, children) {
  self.children.append(children)
}

///|
/// 窗口范围换算到当前局部坐标。
fn Window::local_viewport(self : Window) -> @scene.Bounds {
  let (width, height) = self.viewport_size()
  self.to_local_bounds(@scene.Bounds::new(0.0, 0.0, width, height))
}

///|
/// 窗口坐标的矩形换算到当前局部坐标（`Window::with_transform` 里是逆变换后的包围盒）。
fn Window::to_local_bounds(
  self : Window,
  bounds : @scene.Bounds,
) -> @scene.Bounds {
  if self.transform.is_identity() {
    return bounds
  }
  match self.transform.inverse() {
    Some(inverse) => inverse.map_bounds(bounds)
    None => bounds
  }
}

///|
/// 取整到设备像素。
fn snap_to_device(value : Float, scale : Float) -> Float {
  (value * scale + 0.5).floor() / scale
}

///|
pub impl Element for Positioner with fn request_layout(self, window) {
  // 父元素的边框宽度：先取下来，再压入本元素的（弹出层本身没有边框父元素）
  let border = match window.parent_borders.last() {
    Some(border) => border
    None => @scene.Edges::all(0.0)
  }
  let ids = []
  window.parent_borders.push(@scene.Edges::all(0.0))
  for child in self.children {
    ids.push(child.request_layout(window))
  }
  window.parent_borders.pop() |> ignore
  let (width, inset) = if self.match_anchor_width {
    match self.anchor {
      // 绝对定位的左右都给定时，宽度是父元素的内边距盒向两侧各扩出边框宽度，
      // 正好是边框盒
      Parent =>
        (
          Auto,
          {
            ..Sides::all(Auto),
            left: Px(-border.left),
            right: Px(-border.right),
          },
        )
      Given(bounds) => (Px(bounds.width), Sides::all(Auto))
      Measured(f) => (Px(f().width), Sides::all(Auto))
    }
  } else {
    (Auto, Sides::all(Auto))
  }
  // 弹出层按内容定尺寸：绝对定位的 flex 容器，宽高都不给
  self.surface = window.request_layout(
    {
      ..Style::new(),
      position: Absolute,
      display: Flex,
      flex_direction: if self.match_anchor_width {
        Column
      } else {
        Row
      },
      width,
      inset,
    },
    ids,
  )
  self.surface
}

///|
pub impl Element for Positioner with fn prepaint(self, _bounds, window) {
  let size = window.layout(self.surface)
  let anchor = match self.anchor {
    Parent =>
      match window.parent_bounds.last() {
        Some(parent) => parent
        None => window.local_viewport()
      }
    Given(given) => given
    Measured(f) => f()
  }
  let direction = match self.direction {
    Some(direction) => direction
    None => LayoutDirection::global(window.app)
  }
  let place = (limits : Limits) => {
    match self.strategy {
      Corner(corner, at) =>
        resolve_corner(
          corner,
          at,
          anchor,
          size.width,
          size.height,
          self.offset,
          limits,
          self.fit,
        )
      Side(placement, align) =>
        resolve_side(
          anchor,
          placement,
          align,
          size.width,
          size.height,
          self.offset,
          limits,
          direction,
        )
    }
  }
  let limits = Limits::new(
    window.to_local_bounds(window.safe_bounds()),
    self.margin,
    self.boundary,
  )
  let in_window = place(limits)
  let popup = match self.popup {
    Some(options) if self.boundary is None &&
      window.deferred_current >= 0 &&
      window.app.popup_windows() &&
      (
        window.popups.current >= 0 ||
        !popup_fits(self.strategy, in_window, self.offset, limits, self.fit) ||
        window.popups.covers(window.to_window_bounds(in_window.bounds))
      ) => Some(options)
    _ => None
  }
  let resolved = if popup is Some(_) {
    // 屏幕上的可用区域代替窗口
    let near = match self.strategy {
      Corner(corner, at) => {
        let p = at.point(corner, anchor, self.offset)
        @scene.Bounds::new(p.x, p.y, 0.0, 0.0)
      }
      Side(_, _) => anchor
    }
    let area = window.screen_area(window.to_window_bounds(near))
    let area = match window.transform.inverse() {
      Some(inverse) if !window.transform.is_identity() =>
        inverse.map_bounds(area)
      _ => area
    }
    place(Limits::new(area, self.margin, None))
  } else {
    in_window
  }
  let scale = window.scale
  let at = resolved.bounds
  let resolved = {
    ..resolved,
    bounds: @scene.Bounds::new(
      snap_to_device(at.x, scale),
      snap_to_device(at.y, scale),
      at.width,
      at.height,
    ),
  }
  if self.on_position is Some(callback) {
    callback(resolved)
  }
  self.layer = match popup {
    Some(options) =>
      window.open_popup(options, window.to_window_bounds(resolved.bounds))
    None => -1
  }
  window.in_popup(self.layer, () => {
    // 先于子元素登记：挡住弹出层下面的，但不挡子元素自己
    if self.occlude {
      window.insert_hitbox(resolved.bounds, occlude=true) |> ignore
    }
    // 弹出层里的容器以它为父元素
    window.parent_bounds.push(resolved.bounds)
    for child in self.children {
      child.prepaint_at(resolved.bounds.x, resolved.bounds.y, window)
    }
    window.parent_bounds.pop() |> ignore
  })
}

///|
pub impl Element for Positioner with fn paint(self, _bounds, window) {
  window.paint_in_popup(self.layer, () => {
    for child in self.children {
      child.paint(window)
    }
  })
}
