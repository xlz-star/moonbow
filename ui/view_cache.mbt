// 视图缓存（与 GPUI 的 `AnyView::cached` 相同）：没有变化的视图沿用上一帧的
// 绘制结果，不再调用 `render`，也不再布局、预绘制和绘制。
//
// 缓存视图在外层布局里是一个按给定样式定尺寸的叶子节点，内容在预绘制阶段
// 按这个尺寸单独布局（`layout_as_root`，每个缓存视图一棵布局树，跨帧保留）。
// 重画时录下它在预绘制和绘制阶段的全部输出；下一帧满足 `ViewCaches::reusable`
// 的条件时，原样重放这些输出。缓存视图可以嵌套：里面的视图重放时同样记进外层
// 的录制。

///|
/// 缓存视图能否沿用上一帧的结果，取决于这些外部条件是否和上一帧相同。
#derive(Eq)
priv struct ViewCacheKey {
  inert : Bool
  bounds : @scene.Bounds
  mask : @scene.ContentMask
  /// 继承到的文字样式
  text : ResolvedText
  opacity : Float
  scale : Float
  /// 外层的变换和变换后的裁剪：录下的图元和命中区域都带着它们
  transform : @scene.Transform
  clip : @scene.ContentMask
  /// 元素编号路径：按下状态和元素状态都按它记
  element_path : String
}

///|
/// 一个阶段（预绘制或绘制）开始时各处记录的位置，见 `Window::record_phase`。
priv struct PhaseMark {
  views : Int32
  states : Int32
  images : Int32
  frame_requests : Int32
  text : Int32
  hitboxes : Int32
  deferred : Int32
  inspect : Int32
  /// 阶段开始时无障碍条目和遮挡区域的数量
  a11y : (Int32, Int32)
  target : BackTarget?
  /// 阶段开始时登记过的共享元素数
  shared : Int32
  platform_views : Int32
  /// 阶段开始时场景里的图元数：原生视图录下的位置相对它
  scene : SceneCounts
}

///|
/// 一个阶段里录下的输出。
priv struct PhaseRecord {
  /// 渲染过的视图，包括里面的缓存视图沿用时记下的
  views : Array[Int32]
  /// 用到的元素状态的键
  states : Array[String]
  /// 用到的图片，包括还没加载完、场景里还没有的
  images : Array[ImageUse]
  /// 请求的最早的定时重绘时间
  frame_at : Double?
  text : @text.TextUsage
  hitboxes : Array[Hitbox]
  /// 登记过推迟绘制的元素：它们在整棵树之后才画，录不进来，所以不能沿用
  deferred : Bool
  /// 登记过共享元素：画在原处还是在途中要看这一帧，所以不能沿用
  shared : Bool
  /// 登记的检查记录，父记录在阶段之外的是 -1，见 `Window::record_inspect`
  inspect : Array[InspectRecord]
  /// 登记的无障碍条目；没人要语义时是 `None`，见 `accessibility_frame.mbt`
  a11y : A11ySlice?
  target : BackTarget?
  /// 绘制过的原生视图，场景里的位置相对阶段开始时的图元数
  platform_views : Array[PlatformViewEntry]
}

///|
/// 缓存视图上一次重画时录下的全部输出。
priv struct ViewCacheEntry {
  key : ViewCacheKey
  /// 内容的布局树，重画时接着用
  layout : LayoutRoot
  prepaint : PhaseRecord
  paint : PhaseRecord
  scene : @scene.SceneRecording
  listeners : Array[MouseListener]
  /// 视图里登记的悬停检查（`Window::on_hover_check`），沿用时和鼠标监听者一起重放
  hover_checks : Array[(Window, App) -> Unit]
  /// 键盘分发节点；父节点为 -1 表示开始绘制时的当前节点，否则是在这些节点
  /// 里的下标
  dispatch : Array[DispatchNode]
  /// 这个视图的 Tab 顺序登记，沿用时在所在的组里重放
  tab_stops : Array[TabStopOperation]
  input_handler : RegisteredInput?
  /// 里面的缓存视图：本视图沿用时，它们的录制也要留到下一帧
  nested : Array[Int32]
}

///|
/// 窗口里和视图缓存有关的状态。
priv struct ViewCaches {
  /// 下一帧不沿用任何缓存，全部重画（`Window::refresh`）
  mut refresh_all : Bool
  /// 下一帧之前 `notify` 过的视图
  mut notified : @hashset.HashSet[Int32]
  // ---- 本帧 ----
  mut frame_full : Bool
  mut frame_notified : @hashset.HashSet[Int32]
  mut frame_time : Double
  /// 上一帧画到的缓存视图，按视图实体编号
  mut entries : @hashmap.HashMap[Int32, ViewCacheEntry]
  /// 本帧画到的缓存视图；帧末替换 `entries`，某一帧没画到的就此丢弃
  mut next_entries : @hashmap.HashMap[Int32, ViewCacheEntry]
  /// 本帧重放的命中区域，见 `Window::redraw_stale_hover`
  replayed_hitboxes : Array[Int32]
  // ---- 本帧的记录，录制时按位置截取 ----
  views : Array[Int32]
  states : Array[String]
  images : Array[ImageUse]
  frame_requests : Array[Double]
  /// 存进 `next_entries` 的缓存视图，按存入顺序
  stored : Array[Int32]
}

///|
fn ViewCaches::new() -> ViewCaches {
  {
    refresh_all: true,
    notified: @hashset.HashSet([]),
    frame_full: true,
    frame_notified: @hashset.HashSet([]),
    frame_time: 0.0,
    entries: @hashmap.HashMap([]),
    next_entries: @hashmap.HashMap([]),
    replayed_hitboxes: [],
    views: [],
    states: [],
    images: [],
    frame_requests: [],
    stored: [],
  }
}

///|
/// 开始一帧：`full` 为真时（窗口尺寸或缩放变了）不沿用缓存。
fn ViewCaches::begin_frame(
  self : ViewCaches,
  now : Double,
  full : Bool,
) -> Unit {
  self.frame_full = self.refresh_all || full
  self.refresh_all = false
  // 绘制过程中的通知留给下一帧
  let notified = self.frame_notified
  notified.clear()
  self.frame_notified = self.notified
  self.notified = notified
  self.frame_time = now
  self.next_entries.clear()
  self.replayed_hitboxes.clear()
  self.views.clear()
  self.states.clear()
  self.images.clear()
  self.frame_requests.clear()
  self.stored.clear()
}

///|
fn ViewCaches::end_frame(self : ViewCaches) -> Unit {
  let entries = self.entries
  self.entries = self.next_entries
  self.next_entries = entries
}

///|
/// 把缓存视图本帧的录制留到下一帧。
fn ViewCaches::store(
  self : ViewCaches,
  id : Int32,
  entry : ViewCacheEntry,
) -> Unit {
  self.next_entries.set(id, entry)
  self.stored.push(id)
}

///|
/// 录下的缓存视图本帧能否沿用：没有整窗刷新，外部条件相同，里面的视图都没
/// 有 `notify`，请求的定时重绘也还没到时间，里面也没有推迟绘制的元素。
fn ViewCaches::reusable(
  self : ViewCaches,
  entry : ViewCacheEntry,
  key : ViewCacheKey,
) -> Bool {
  !self.frame_full &&
  entry.key == key &&
  self.still_valid(entry.prepaint) &&
  self.still_valid(entry.paint)
}

///|
fn ViewCaches::still_valid(self : ViewCaches, record : PhaseRecord) -> Bool {
  if record.deferred ||
    record.shared ||
    (record.frame_at is Some(at) && at <= self.frame_time) {
    return false
  }
  for id in record.views {
    if self.frame_notified.contains(id) {
      return false
    }
  }
  true
}

///|
/// 重放的命中区域本帧的悬停状态（`hovered`）和上一帧不同（布局变了，上层的
/// 东西挪开或盖上来）时，重放的悬停样式已经过时：所在的视图下一帧重画。
fn Window::redraw_stale_hover(self : Window, hovered : Array[Int32]) -> Unit {
  for id in self.caches.replayed_hitboxes {
    if self.hovered.contains(id) != hovered.contains(id) {
      self.redraw_view(self.hitbox_view(id))
    }
  }
}

///|
fn Window::phase_mark(self : Window) -> PhaseMark {
  {
    views: self.caches.views.length(),
    states: self.caches.states.length(),
    images: self.caches.images.length(),
    frame_requests: self.caches.frame_requests.length(),
    text: self.app.text_system.usage_mark(),
    hitboxes: self.hitboxes.length(),
    deferred: self.deferred_draws.length(),
    inspect: self.inspect_records.length(),
    a11y: self.a11y_mark(),
    target: self.gestures.target,
    shared: self.shared.places.length(),
    platform_views: self.platform_views.entries.length(),
    scene: SceneCounts::of(self.scene),
  }
}

///|
/// 录下从 `mark` 到现在这个阶段的输出。
fn Window::record_phase(self : Window, mark : PhaseMark) -> PhaseRecord {
  let requests = self.caches.frame_requests
  let mut frame_at : Double? = None
  for i in mark.frame_requests..<requests.length() {
    frame_at = match frame_at {
      Some(at) if at <= requests[i] => Some(at)
      _ => Some(requests[i])
    }
  }
  {
    views: self.caches.views[mark.views:].to_owned(),
    states: self.caches.states[mark.states:].to_owned(),
    images: self.caches.images[mark.images:].to_owned(),
    frame_at,
    text: self.app.text_system.usage_since(mark.text),
    hitboxes: self.hitboxes[mark.hitboxes:].to_owned(),
    deferred: self.deferred_draws.length() > mark.deferred,
    shared: self.shared.places.length() > mark.shared,
    inspect: self.record_inspect(mark.inspect),
    a11y: if self.a11y_on {
      Some(self.a11y_slice(mark.a11y))
    } else {
      None
    },
    target: if physical_equal(mark.target, self.gestures.target) {
      None
    } else {
      self.gestures.target
    },
    platform_views: self.platform_views.entries[mark.platform_views:].map(e => {
      ..e,
      scene: e.scene.shift(mark.scene, -1),
    }),
  }
}

///|
/// 重放一个阶段的输出，同样记进本帧的记录（外层的缓存视图录制时要用）。
fn Window::replay_phase(self : Window, record : PhaseRecord) -> Unit {
  if record.target is Some(_) {
    self.gestures.target = record.target
  }
  for id in record.views {
    self.record_view(id)
  }
  // 元素状态和其它状态一样，某一帧没用到就丢弃；沿用的视图里的（已经播完
  // 的动画、停下的弹簧等）要接着保留
  for key in record.states {
    if !self.next_element_states.contains(key) &&
      self.element_states.get(key) is Some(state) {
      self.next_element_states.set(key, state)
    }
    self.caches.states.push(key)
  }
  for image in record.images {
    self.register_image(image.key, image.source, image.target) |> ignore
  }
  if record.frame_at is Some(at) {
    self.request_frame_at(at)
  }
  self.app.text_system.retain_usage(record.text)
  for hitbox in record.hitboxes {
    self.hitboxes.push(hitbox)
    self.caches.replayed_hitboxes.push(hitbox.id)
  }
  let base = SceneCounts::of(self.scene)
  for entry in record.platform_views {
    self.platform_views.entries.push({
      ..entry,
      scene: entry.scene.shift(base, 1),
    })
  }
  if !record.inspect.is_empty() {
    self.replay_inspect(record.inspect)
  }
  if record.a11y is Some(slice) {
    self.a11y_replay(slice)
  }
}

///|
/// 重放绘制阶段的输出。
fn Window::replay_paint(self : Window, entry : ViewCacheEntry) -> Unit {
  self.replay_phase(entry.paint)
  self.scene.replay(entry.scene)
  for listener in entry.listeners {
    self.mouse_listeners.push(listener)
  }
  for check in entry.hover_checks {
    self.hover_checks.push(check)
  }
  let anchor = self.dispatch_current
  let base = self.next_dispatch_nodes.length()
  for node in entry.dispatch {
    self.next_dispatch_nodes.push({
      ..node,
      parent: if node.parent < 0 {
        anchor
      } else {
        base + node.parent
      },
    })
  }
  self.tab_stops.replay(entry.tab_stops)
  if entry.input_handler is Some(_) {
    self.next_input_handler = entry.input_handler
  }
  // 里面的缓存视图本帧没有元素，录制照样留到下一帧
  for id in entry.nested {
    if self.caches.entries.get(id) is Some(nested) {
      self.caches.store(id, nested)
    }
  }
}

///|
/// 缓存视图元素，见 `cached_view`。
priv struct CachedView {
  view_id : Int32
  view : () -> AnyElement
  style : Style
  /// 本帧沿用的录制
  mut reused : ViewCacheEntry?
  /// 本帧重画的内容，以及外部条件、布局树和预绘制阶段的录制
  mut rendered : (AnyElement, ViewCacheKey, LayoutRoot, PhaseRecord)?
}

///|
impl Element for CachedView with fn request_layout(self, window) {
  window.request_layout(self.style, [])
}

///|
impl Element for CachedView with fn prepaint(self, bounds, window) {
  let key : ViewCacheKey = {
    inert: window.inert,
    bounds,
    mask: window.content_mask(),
    text: window.text_style(),
    opacity: window.scene.opacity(),
    transform: window.transform,
    clip: window.clip,
    scale: window.scale,
    element_path: window.global_element_id(),
  }
  let previous = window.caches.entries.get(self.view_id)
  if previous is Some(entry) && window.caches.reusable(entry, key) {
    self.reused = Some(entry)
    window.replay_phase(entry.prepaint)
    return
  }
  let root = match previous {
    Some(entry) => entry.layout
    None => LayoutRoot::new()
  }
  let mark = window.phase_mark()
  // 内容按本元素的尺寸单独布局
  let child = (self.view)()
  child.layout_as_root(
    root,
    Definite(bounds.width),
    Definite(bounds.height),
    window,
  )
  |> ignore
  child.prepaint_at(bounds.x, bounds.y, window)
  self.rendered = Some((child, key, root, window.record_phase(mark)))
}

///|
impl Element for CachedView with fn paint(self, _bounds, window) {
  if self.reused is Some(entry) {
    window.replay_paint(entry)
    window.caches.store(self.view_id, entry)
    return
  }
  guard self.rendered is Some((child, key, layout, prepaint)) else { return }
  let mark = window.phase_mark()
  let scene_mark = window.scene.mark()
  let listeners = window.mouse_listeners.length()
  let hover_checks = window.hover_checks.length()
  let dispatch = window.next_dispatch_nodes.length()
  let tab_stops = window.tab_stops.paint_index()
  let input_handler = window.next_input_handler
  let stored = window.caches.stored.length()
  child.paint(window)
  let nodes = []
  for i in dispatch..<window.next_dispatch_nodes.length() {
    let node = window.next_dispatch_nodes[i]
    nodes.push({
      ..node,
      parent: if node.parent < dispatch {
        -1
      } else {
        node.parent - dispatch
      },
    })
  }
  window.caches.store(self.view_id, {
    key,
    layout,
    prepaint,
    paint: window.record_phase(mark),
    scene: window.scene.record_since(scene_mark),
    listeners: window.mouse_listeners[listeners:].to_owned(),
    hover_checks: window.hover_checks[hover_checks:].to_owned(),
    dispatch: nodes,
    tab_stops: window.tab_stops.history[tab_stops:].to_owned(),
    input_handler: if physical_equal(window.next_input_handler, input_handler) {
      None
    } else {
      window.next_input_handler
    },
    nested: window.caches.stored[stored:].to_owned(),
  })
}

///|
/// 把视图实体接入元素树，没有变化时沿用上一帧的绘制结果，不再调用 `render`，
/// 也不再布局和绘制（与 GPUI 的 `AnyView::cached` 相同）。
///
/// `style` 决定视图在父元素里占多大，例如 `div().flex_1().style()`。视图的内容
/// 按这个尺寸单独布局，所以 `style` 必须不靠内容就能定出尺寸；内容的根元素
/// 一般用 `size_full()` 撑满。
///
/// 下面这些都没变时，直接重放上一帧录下的输出（图元、命中区域、鼠标和键盘
/// 监听等）：视图和它里面渲染过的视图都没有 `notify`，里面的悬停、按下和滚动
/// 状态也没变（这些只让所在的视图重画）；窗口没有 `refresh`（焦点变化和改尺寸
/// 会触发）；里面请求的定时重绘还没到时间；位置和尺寸、裁剪区域、继承的文字
/// 样式、不透明度、缩放和元素编号路径都和上一帧相同。
///
/// 没播完的动画每帧都请求重绘，所在的缓存视图因此每帧重画：动画不要放在
/// 大块的缓存视图里。
pub fn[V : Render] cached_view(entity : Entity[V], style : Style) -> AnyElement {
  AnyElement::new(CachedView::{
    view_id: entity.id,
    view: () => view(entity),
    style,
    reused: None,
    rendered: None,
  })
}
