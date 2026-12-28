// 共享元素：同一样东西从界面的一处换到另一处时，从旧位置飞到新位置（与 Flutter 的
// `Hero`、Compose 的 `sharedElement`、SwiftUI 的 `matchedGeometryEffect` 相同）。
//
// 预绘制时每个共享元素登记自己在窗口里的位置，整棵树预绘制完再和上一帧对照：同一个
// 标签换了地方，就从上一帧看得见的位置起飞。途中布局和命中区域都已经在新位置，只有
// 画面在路上：画到整棵树的上面，不受祖先裁剪。
//
// 页面转场（`kit` 的 `Navigation`）回放的是整页的录制，那里由录制带着每个共享元素
// 单独的图元，见 `Window::capture_paint`。

///|
/// 一个共享元素这一帧在哪里。
priv struct SharedPlace {
  /// 作用域加标签
  key : String
  /// 元素树里的位置：编号路径加调用处的源码位置
  place : String
  /// 窗口坐标（逻辑像素）
  bounds : @scene.Bounds
  radius : Float
  policy : Transition
  loc : SourceLoc
}

///|
/// 正在飞：从哪里、什么时候起飞。
priv struct SharedFlight {
  from : @scene.Bounds
  from_radius : Float
  started_at : Double
}

///|
/// 一个标签当前由哪个元素代表。
priv struct SharedActive {
  at : SharedPlace
  mut flight : SharedFlight?
}

///|
/// 窗口里所有共享元素的状态。
priv struct SharedElements {
  /// 标签的作用域：不同页面的同名标签由转场处理，不直接起飞
  mut scope : String
  /// 本帧登记的，按预绘制顺序
  places : Array[SharedPlace]
  mut active : Map[String, SharedActive]
  /// 上一帧窗口的宽、高和缩放
  mut viewport : (Float, Float, Float)
  /// 在途中的元素画在这里，整棵树画完后搬回窗口的场景
  overlay : @scene.Scene
  mut flying : Bool
  /// 正在录制的页面，见 `Window::capture_paint`
  mut capture : PaintCapture?
}

///|
fn SharedElements::new() -> SharedElements {
  {
    scope: "",
    places: [],
    active: Map([]),
    viewport: (0.0, 0.0, 0.0),
    overlay: @scene.Scene::new(),
    flying: false,
    capture: None,
  }
}

///|
fn SharedElements::begin_frame(self : SharedElements) -> Unit {
  self.places.clear()
  self.flying = false
}

///|
fn lerp_bounds(
  from : @scene.Bounds,
  to : @scene.Bounds,
  t : Float,
) -> @scene.Bounds {
  let at = (a : Float, b : Float) => a + (b - a) * t
  @scene.Bounds::new(
    at(from.x, to.x),
    at(from.y, to.y),
    at(from.width, to.width),
    at(from.height, to.height),
  )
}

///|
/// 此刻看得见的范围和圆角；第二项是还在不在飞。
fn SharedActive::visible(
  self : SharedActive,
  now : Double,
) -> (@scene.Bounds, Float, Bool) {
  let at = self.at
  guard self.flight is Some(flight) else {
    return (at.bounds, at.radius, false)
  }
  let (progress, status) = at.policy.progress(
    (now - flight.started_at).max(0.0),
    at.policy.duration,
  )
  if status == Finished {
    return (at.bounds, at.radius, false)
  }
  let t = at.policy.easing.sample(progress)
  (
    lerp_bounds(flight.from, at.bounds, t),
    flight.from_radius + (at.radius - flight.from_radius) * t,
    true,
  )
}

///|
/// 这一帧大小一下子变了四分之一以上。两种状态由同一个辅助函数画出来时，元素树里的
/// 位置相同，靠这个认出是换了一处；逐帧变化的动画和拖动改大小每帧变不了这么多。
fn resized(from : @scene.Bounds, to : @scene.Bounds) -> Bool {
  let much = (a : Float, b : Float) => (a - b).abs() > a.max(b) * 0.25
  much(from.width, to.width) || much(from.height, to.height)
}

///|
/// 预绘制完之后对照上一帧：标签换了地方的起飞，还在原处的继续。同一个标签在几处时
/// 由最后登记的（最上层的）代表。
fn Window::resolve_shared_elements(self : Window) -> Unit {
  let shared = self.shared
  if shared.places.is_empty() && shared.active.is_empty() {
    return
  }
  let now = self.app.motion_time()
  let next : Map[String, SharedActive] = Map([])
  for at in shared.places {
    if next.get(at.key) is Some(other) && other.at.place == at.place {
      self.report_shared_motion(at.key + "#shared", at.loc)
    }
    next[at.key] = { at, flight: None, }
  }
  let still = self.app.reduce_motion()
  // 窗口自己变了大小（最大化、转屏）时，大小跟着变不算换地方
  let viewport_changed = shared.viewport != self.last_frame
  shared.viewport = self.last_frame
  for key, active in next {
    if active.at.policy.duration <= 0.0 || still {
      continue
    }
    if shared.active.get(key) is Some(previous) {
      active.flight = if previous.at.place == active.at.place &&
        (viewport_changed || !resized(previous.at.bounds, active.at.bounds)) {
        previous.flight
      } else {
        let (from, from_radius, _) = previous.visible(now)
        Some({ from, from_radius, started_at: now, })
      }
    }
  }
  shared.active = next
}

///|
/// 在途中的元素画到窗口场景的末尾，盖住整棵树和弹出层。
fn Window::paint_shared_flights(self : Window) -> Unit {
  let shared = self.shared
  if shared.flying {
    self.scene.replay(shared.overlay.record_since(@scene.Scene::new().mark()))
    shared.overlay.clear()
  }
}

///|
/// 期间登记的共享元素只和同一个 `scope` 里的同名标签配对。每个页面用一个，换页时
/// 同名的元素就不会自己起飞，而是跟着转场走。
pub fn Window::with_shared_scope(
  self : Window,
  scope : String,
  f : () -> Unit,
) -> Unit {
  let outer = self.shared.scope
  self.shared.scope = "\{outer}\{scope}/"
  f()
  self.shared.scope = outer
}

///|
priv struct SharedElement {
  tag : String
  child : AnyElement
  radius : Float
  policy : Transition
  loc : SourceLoc
  mut key : String
  mut place : String
}

///|
/// 共享元素：界面的两处各有一个标签相同的 `shared_element` 时，从一处换到另一处，它
/// 会从旧位置飞到新位置，大小跟着变，途中画在最上层。例如列表里的封面和详情页的大图：
///
/// ```
/// // 列表
/// @ui.shared_element("cover-\{item.id}", thumbnail(item), radius=8.0)
/// // 详情
/// @ui.shared_element("cover-\{item.id}", banner(item))
/// ```
///
/// 两处不同时出现也行（`if` 切换的两个界面），同时出现时飞向最上层的那个。放在 `kit`
/// 的 `Navigation` 的两个页面里时，跟着页面转场和侧滑返回一起走，不用另外设置。
///
/// 滚动、布局变化引起的移动照常直接跟上，不飞。两处由同一个辅助函数画出来时，大小
/// 差四分之一以上才认得出换了地方；大小差不多的，给外层元素不同的 `Div::id`。
///
/// 途中的内容等比放大到盖满当时的范围、多出的裁掉，所以两边图片的长宽比不同也不会
/// 变形。页面转场时两页的内容叠化，其余时候画终点那边的。`radius` 是这一处的圆角，
/// 途中从一处的圆角变到另一处的。
/// `transition` 用终点那边的；页面转场时由转场的弹簧决定。
///
/// 标签在一个页面里要唯一。减少动态效果时直接切换。含有共享元素的缓存视图每帧重画。
#callsite(autofill(loc))
pub fn[E : IntoElement] shared_element(
  tag : String,
  child : E,
  radius~ : Float = 0.0,
  transition~ : Transition = Transition::new(320.0).with_easing(EaseInOut),
  loc~ : SourceLoc,
) -> AnyElement {
  AnyElement::new(SharedElement::{
    tag,
    child: child.into_any(),
    radius,
    policy: transition,
    loc,
    key: "",
    place: "",
  })
}

///|
impl Element for SharedElement with fn request_layout(self, window) {
  self.child.request_layout(window)
}

///|
impl Element for SharedElement with fn prepaint(self, bounds, window) {
  // 还没进场的页面只录制；超出窗口的弹层是另一个系统窗口，飞不过去
  if !window.inert && window.popups.current < 0 {
    self.key = window.shared.scope + self.tag
    self.place = "\{window.global_element_id()}@\{self.loc}"
    window.shared.places.push({
      key: self.key,
      place: self.place,
      bounds: window.transform.map_bounds(bounds),
      radius: self.radius,
      policy: self.policy,
      loc: self.loc,
    })
  }
  self.child.prepaint_offset(bounds, 0.0, 0.0, window)
}

///|
impl Element for SharedElement with fn paint(self, bounds, window) {
  let now = window.app.motion_time()
  if window.shared.active.get(self.key) is Some(active) &&
    active.flight is Some(_) {
    let (visible, radius, flying) = active.visible(now)
    if flying {
      window.request_animation_frame()
      // 同一个标签在几处时，途中只画一个
      if active.at.place == self.place {
        window.paint_flight(self.child, active.at.bounds, visible, radius)
      }
      return
    }
    active.flight = None
  }
  match window.shared.capture {
    Some(capture) =>
      capture.element(window, self.tag, bounds, self.radius, () => {
        self.child.paint(window)
      })
    None => self.child.paint(window)
  }
}

///|
/// 把画在 `home` 的内容等比缩放到盖满 `target` 并居中的变换；多出来的部分由调用方
/// 裁掉。
pub fn cover_transform(
  home : @scene.Bounds,
  target : @scene.Bounds,
) -> @scene.Transform {
  if home.width <= 0.0 || home.height <= 0.0 {
    return @scene.Transform::identity()
  }
  let scale = (target.width / home.width).max(target.height / home.height)
  @scene.Transform::translate(
    -(home.x + home.width / 2.0),
    -(home.y + home.height / 2.0),
  )
  .then(@scene.Transform::scale(scale, scale))
  .then(
    @scene.Transform::translate(
      target.x + target.width / 2.0,
      target.y + target.height / 2.0,
    ),
  )
}

///|
/// 把 `child`（布局在窗口坐标的 `home`）画到 `target`，放进最后才画的一层。不受祖先
/// 的裁剪和不透明度影响：详情页自己在淡入时，飞过去的封面仍然是实的。
fn Window::paint_flight(
  self : Window,
  child : AnyElement,
  home : @scene.Bounds,
  target : @scene.Bounds,
  radius : Float,
) -> Unit {
  let shared = self.shared
  let mark = self.scene.mark()
  let outer_transform = self.transform
  let outer_clip = self.clip
  let outer_opacity = self.scene.opacity()
  self.transform = outer_transform.then(cover_transform(home, target))
  self.clip = @scene.ContentMask::new(
    target,
    corner_radii=@scene.Corners::all(radius),
  )
  self.content_masks.push(
    if self.transform.is_identity() {
      self.clip
    } else {
      self.local_clip()
    },
  )
  self.sync_scene_transform()
  self.scene.set_opacity(1.0)
  child.paint(self)
  self.scene.set_opacity(outer_opacity)
  self.content_masks.pop() |> ignore
  self.transform = outer_transform
  self.clip = outer_clip
  self.sync_scene_transform()
  shared.flying = true
  self.scene.move_since(mark, shared.overlay, 0.0, 0.0)
}
