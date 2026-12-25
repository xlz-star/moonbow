// 原生视图嵌入（platform view）：在元素树里放一块由宿主平台创建的原生视图（地图、
// WebView、视频播放器、相机预览），布局、尺寸、圆角和普通元素一样。
//
// 框架每帧把可见的原生视图的位置、裁剪、层叠和不透明度整理成 `PlatformViewSync`
// 交给宿主（`Window::take_platform_view_sync`），宿主据此创建、更新和销毁原生视图，
// 触摸由 `Window::platform_view_at` 决定交给谁。协议见
// `docs/touch-and-platform-views.md`。
//
// 层叠方案：原生视图叠在 Moonbow 画布的上面，Moonbow 画在它上面的内容（弹层、
// 菜单、悬浮按钮）通过“挖空”盖住它。每个视图带一组 `covers`：这一帧在它之后绘制、
// 又和它相交的图元的包围盒（已合并），宿主把这些矩形从原生视图里挖掉，露出
// 下面画布上的内容。没有选 Flutter 的 hybrid composition（把画布按视图拆成多层，
// 每层一个 GPU 表面，Android 和鸿蒙的多表面同步和显存开销大），也没有选“在画布上
// 打洞、原生视图放下面”（要求渲染器支持透明画布和清除混合，三种图形后端都要改，
// 而且鸿蒙 XComponent 和 Android SurfaceView 的透明叠加限制很多）。代价：半透明的
// Moonbow 内容盖在原生视图上时，原生视图在该处被挖空，看到的是画布自己的背景，
// 而不是和原生画面混合。

///|
/// 宿主通知框架的原生视图事件，见 `Window::dispatch_platform_view_event`。
#derive(Eq, Debug)
pub(all) enum PlatformViewEvent {
  /// 原生视图已创建，通道可以通信了
  Created
  /// 原生视图创建失败：没有注册这个 `kind` 的工厂，或工厂抛出了错误
  Failed(String)
  /// 元素不再绘制，框架已经通知宿主销毁视图。由框架在这一帧画完时发出，不是宿主
  /// 的回调；用来释放和这个视图有关的资源，例如取消通道上的订阅
  Destroyed
}

///|
/// 新出现的原生视图：宿主用 `kind` 找到工厂，创建视图，并让它在 `channel`
/// 上收发消息。
#derive(Eq, Debug)
pub(all) struct PlatformViewCreate {
  id : String
  kind : String
  params : Json
  /// 这个实例专用的通道名，见 `platform_view_channel`
  channel : String
}

///|
/// 一个原生视图本帧的布局，坐标单位都是窗口的逻辑像素，原点在窗口左上角。
#derive(Eq, Debug)
pub(all) struct PlatformViewLayout {
  id : String
  /// 视图的位置和大小。元素有变换时是变换后的外接矩形。不含裁剪，可能超出窗口
  frame : @scene.Bounds
  /// 可见区域：`frame` 与祖先的裁剪、窗口的交集。宿主按它裁剪原生视图；空矩形
  /// 表示全部被裁掉
  clip : @scene.Bounds
  /// 裁剪带圆角：`clip` 是外接矩形，四个角按 `clip_radii` 再做圆角遮罩
  clip_rounded : Bool
  clip_radii : @scene.Corners
  /// 盖在视图上面的 Moonbow 内容，已经和 `clip` 求交并合并成少量矩形。宿主把它们
  /// 从原生视图里挖掉
  covers : Array[@scene.Bounds]
  /// 元素链上的不透明度（0 到 1）
  opacity : Float
  /// 宿主是否应显示这个视图：可见区域非空且不透明度大于 0
  visible : Bool
  /// 触摸由原生视图接收。为假时视图只显示，触摸留给 Moonbow（例如滚动列表里的
  /// 静态预览）
  interactive : Bool
  /// 本帧所有原生视图里的绘制顺序，0 在最下面。宿主按它排列兄弟视图的层叠
  z : Int32
  /// 元素带旋转或错切的变换：原生视图只能放在外接矩形里，不能随元素旋转
  rotated : Bool
}

///|
/// 宿主一次同步要做的事，按这个顺序执行：销毁、创建、更新参数、更新布局。
#derive(Eq, Debug)
pub(all) struct PlatformViewSync {
  /// 不再出现的视图的编号
  destroy : Array[String]
  create : Array[PlatformViewCreate]
  /// 参数变了的视图（编号、新参数）
  params : Array[(String, Json)]
  /// 位置、裁剪、层叠、可见性或不透明度变了的视图（新创建的视图总会带一份）
  layout : Array[PlatformViewLayout]
}

///|
/// 实例的通道名：应用和原生视图用它收发消息（`@channel.MethodChannel` 等），
/// 每个实例各有一个，不会串。
pub fn platform_view_channel(kind : String, id : String) -> String {
  "moonbow/platform_view/\{kind}/\{id}"
}

///|
fn rect_json(b : @scene.Bounds) -> Json {
  Json::array([
    Json::number(b.x.to_double()),
    Json::number(b.y.to_double()),
    Json::number(b.width.to_double()),
    Json::number(b.height.to_double()),
  ])
}

///|
fn PlatformViewLayout::to_json(self : PlatformViewLayout) -> Json {
  let radii = self.clip_radii
  Json::object({
    "id": Json::string(self.id),
    "frame": rect_json(self.frame),
    "clip": rect_json(self.clip),
    "clip_rounded": Json::boolean(self.clip_rounded),
    "clip_radii": Json::array([
      Json::number(radii.top_left.to_double()),
      Json::number(radii.top_right.to_double()),
      Json::number(radii.bottom_right.to_double()),
      Json::number(radii.bottom_left.to_double()),
    ]),
    "covers": Json::array(self.covers.map(rect_json)),
    "opacity": Json::number(self.opacity.to_double()),
    "visible": Json::boolean(self.visible),
    "interactive": Json::boolean(self.interactive),
    "z": Json::number(self.z.to_double()),
    "rotated": Json::boolean(self.rotated),
  })
}

///|
/// 编码成宿主容易解析的 JSON：
/// `{"destroy":[id],"create":[{"id","kind","params","channel"}],
///   "params":[{"id","params"}],"layout":[{"id","frame":[x,y,w,h],"clip":[x,y,w,h],
///   "clip_rounded","clip_radii":[左上,右上,右下,左下],"covers":[[x,y,w,h]],
///   "opacity","visible","interactive","z","rotated"}]}`
pub fn PlatformViewSync::to_json(self : PlatformViewSync) -> Json {
  Json::object({
    "destroy": Json::array(self.destroy.map(Json::string)),
    "create": Json::array(
      self.create.map(c => {
        Json::object({
          "id": Json::string(c.id),
          "kind": Json::string(c.kind),
          "params": c.params,
          "channel": Json::string(c.channel),
        })
      }),
    ),
    "params": Json::array(
      self.params.map(p => {
        Json::object({ "id": Json::string(p.0), "params": p.1 })
      }),
    ),
    "layout": Json::array(self.layout.map(l => l.to_json())),
  })
}

// ---- 窗口里的状态 ----

///|
/// 场景里各类图元已经有多少个：之后插入的图元就是画在它后面的。
priv struct SceneCounts {
  quads : Int32
  gradient_quads : Int32
  shadows : Int32
  backdrops : Int32
  sprites : Int32
  path_sprites : Int32
  gradient_sprites : Int32
  paths : Int32
  polychrome_sprites : Int32
  images : Int32
}

///|
fn SceneCounts::of(scene : @scene.Scene) -> SceneCounts {
  {
    quads: scene.quads().length(),
    gradient_quads: scene.gradient_quads().length(),
    shadows: scene.shadows().length(),
    backdrops: scene.backdrops().length(),
    sprites: scene.sprites().length(),
    path_sprites: scene.path_sprites().length(),
    gradient_sprites: scene.gradient_sprites().length(),
    paths: scene.paths().length(),
    polychrome_sprites: scene.polychrome_sprites().length(),
    images: scene.images().length(),
  }
}

///|
/// 平移每个计数：缓存视图录下的相对位置，重放时换算成场景里的绝对位置。
fn SceneCounts::shift(
  self : SceneCounts,
  by : SceneCounts,
  sign : Int32,
) -> SceneCounts {
  {
    quads: self.quads + sign * by.quads,
    gradient_quads: self.gradient_quads + sign * by.gradient_quads,
    shadows: self.shadows + sign * by.shadows,
    backdrops: self.backdrops + sign * by.backdrops,
    sprites: self.sprites + sign * by.sprites,
    path_sprites: self.path_sprites + sign * by.path_sprites,
    gradient_sprites: self.gradient_sprites + sign * by.gradient_sprites,
    paths: self.paths + sign * by.paths,
    polychrome_sprites: self.polychrome_sprites + sign * by.polychrome_sprites,
    images: self.images + sign * by.images,
  }
}

///|
/// 一个原生视图在本帧绘制时登记的记录。
priv struct PlatformViewEntry {
  id : String
  kind : String
  params : Json
  params_text : String
  hitbox : Int32
  frame : @scene.Bounds
  clip : @scene.Bounds
  clip_radii : @scene.Corners
  opacity : Float
  interactive : Bool
  rotated : Bool
  listener : ((PlatformViewEvent, Window, App) -> Unit)?
  /// 绘制它的时候场景里已有的图元数
  scene : SceneCounts
}

///|
/// 宿主已经知道的某个视图的状态。
priv struct HostView {
  kind : String
  params_text : String
  layout : PlatformViewLayout
}

///|
priv struct PlatformViews {
  /// 本帧绘制时登记的，按绘制顺序
  entries : Array[PlatformViewEntry]
  /// 上一帧画完时算出的结果：去重、编号、挖空区域都已经定好
  mut latest : Array[PlatformViewLayout]
  latest_meta : @hashmap.HashMap[String, PlatformViewEntry]
  /// 宿主已经收到的状态
  host : @hashmap.HashMap[String, HostView]
}

///|
fn PlatformViews::new() -> PlatformViews {
  {
    entries: [],
    latest: [],
    latest_meta: @hashmap.HashMap([]),
    host: @hashmap.HashMap([]),
  }
}

///|
/// 原生视图元素，见 `platform_view`。它是 `Div` 的唯一子元素，撑满 `Div` 的内容区。
priv struct PlatformViewLeaf {
  kind : String
  id : String
  params : Json
  interactive : Bool
  listener : ((PlatformViewEvent, Window, App) -> Unit)?
  mut hitbox : HitboxId?
}

///|
/// 在元素树里放一块原生视图。`kind` 选宿主注册的工厂（例如 `"map"`、`"webview"`），
/// `id` 标识这个实例：同一窗口里要唯一，也是销毁、更新和通道名的依据；`params`
/// 是交给工厂的参数，变化时宿主收到更新而不会重建视图。
///
/// 返回的 `Div` 就是视图的容器：用它设置尺寸（`size`、`flex_1`、`w_full` 等必须给出
/// 不靠内容就能定下的尺寸）、内边距（原生视图只占内容区）、圆角和 `overflow_hidden`
/// （原生视图按它的圆角裁剪）、透明度，也可以像普通元素一样放进滚动容器和列表。
/// 视图只在元素出现的期间存在：元素不再绘制时销毁，滚出可见区域但仍然绘制时只是
/// 隐藏。
///
/// `interactive` 为假时视图只显示，触摸留给 Moonbow。`on_event` 接收宿主的创建
/// 结果。
pub fn platform_view(
  kind : String,
  id : String,
  params~ : Json = Json::null(),
  interactive~ : Bool = true,
  on_event? : (PlatformViewEvent, Window, App) -> Unit,
) -> Div {
  div()
  .id(id)
  .child(
    AnyElement::new(PlatformViewLeaf::{
      kind,
      id,
      params,
      interactive,
      listener: on_event,
      hitbox: None,
    }),
  )
}

///|
impl Element for PlatformViewLeaf with fn request_layout(_self, window) {
  window.request_layout(
    { ..Style::new(), width: Fraction(1.0), height: Fraction(1.0), },
    [],
  )
}

///|
impl Element for PlatformViewLeaf with fn prepaint(self, bounds, window) {
  if window.inert {
    self.hitbox = None
    return
  }
  // 挡住下面的元素，弹层的命中区域登记在它之后，所以在它上面
  self.hitbox = Some(window.insert_hitbox(bounds, occlude=true))
}

///|
impl Element for PlatformViewLeaf with fn paint(self, bounds, window) {
  guard !window.inert && self.hitbox is Some(hitbox) else { return }
  let transform = window.transform
  let identity = transform.is_identity()
  let frame = if identity { bounds } else { transform.map_bounds(bounds) }
  let mask = window.content_mask()
  let visible_mask = if identity {
    mask.intersect(@scene.ContentMask::new(bounds))
  } else {
    @scene.ContentMask::new(transform.map_bounds(mask.bounds).intersect(frame))
  }
  let clip = visible_mask.bounds.intersect(window.clip.bounds)
  window.platform_views.entries.push({
    id: self.id,
    kind: self.kind,
    params: self.params,
    params_text: self.params.stringify(),
    hitbox: hitbox.0,
    frame,
    clip,
    clip_radii: visible_mask.corner_radii,
    opacity: window.scene.opacity(),
    interactive: self.interactive,
    rotated: !identity && !transform.is_axis_aligned(),
    listener: self.listener,
    scene: SceneCounts::of(window.scene),
  })
}

// ---- 每帧的结算 ----

///|
/// 一个图元在窗口里的可见矩形（设备像素）：局部矩形先和遮罩求交，经变换后
/// 再和变换后的裁剪求交。
fn visible_rect(
  bounds : @scene.Bounds,
  mask : @scene.ContentMask,
  transform : @scene.Transform,
  clip : @scene.ContentMask,
) -> @scene.Bounds {
  let inner = bounds.intersect(mask.bounds)
  if inner.is_empty() {
    return inner
  }
  if transform.is_identity() {
    inner.intersect(clip.bounds)
  } else {
    transform.map_bounds(inner).intersect(clip.bounds)
  }
}

///|
/// alpha 低于这个值的图元肉眼看不出来，不参与挖空。比它更高的半透明图元（例如
/// 0.1 的悬停底色）仍然挖空，见 `docs/touch-and-platform-views.md` 的取舍说明。
let cover_min_alpha : Float = 0.04

///|
/// 矩形只有边框可见时（背景透明），只挖边框那一圈的四条边，里面仍是下面的原生
/// 视图。`widths` 是四边的边框宽度，从 `bounds` 的外沿向里算，都在局部坐标里。
fn border_strips(
  bounds : @scene.Bounds,
  widths : @scene.Edges,
) -> Array[@scene.Bounds] {
  let height = bounds.height - widths.top - widths.bottom
  [
    @scene.Bounds::new(bounds.x, bounds.y, bounds.width, widths.top),
    @scene.Bounds::new(
      bounds.x,
      bounds.bottom() - widths.bottom,
      bounds.width,
      widths.bottom,
    ),
    @scene.Bounds::new(bounds.x, bounds.y + widths.top, widths.left, height),
    @scene.Bounds::new(
      bounds.right() - widths.right,
      bounds.y + widths.top,
      widths.right,
      height,
    ),
  ]
}

///|
/// 这一帧里画在原生视图之后、真正会盖住它的 Moonbow 内容，换算成逻辑像素并收进
/// `area`（视图的可见区域），再合并成不超过 `max_covers` 块。
///
/// 只算会画出可见像素的图元：
/// - 阴影不算：它是弹层周围一圈很淡的渐变，外扩到 3 倍模糊半径，算进来会把弹层
///   周围挖出一大圈；这一圈留给原生视图，触摸是否转交仍由命中区域决定
///   （`Window::platform_view_at`）
/// - alpha 低于 `cover_min_alpha` 的矩形、文字、图片、路径、背景模糊不算
/// - 背景透明、只有边框的矩形只算边框那四条边
/// - 圆角矩形用自身的外接矩形，不扣圆角
fn Window::collect_covers(
  self : Window,
  after : SceneCounts,
  area : @scene.Bounds,
) -> Array[@scene.Bounds] {
  let scene = self.scene
  let scale = self.scale
  let rects = []
  let add = (device : @scene.Bounds) => {
    if device.is_empty() {
      return
    }
    let logical = @scene.Bounds::new(
      device.x / scale,
      device.y / scale,
      device.width / scale,
      device.height / scale,
    ).intersect(area)
    if !logical.is_empty() {
      rects.push(logical)
    }
  }
  let add_quad = (q : @scene.Quad) => {
    let widths = q.border_widths
    if q.background.max_alpha() >= cover_min_alpha {
      add(visible_rect(q.bounds, q.content_mask, q.transform, q.clip))
    } else if q.border_color.a >= cover_min_alpha &&
      (
        widths.top > 0.0 ||
        widths.right > 0.0 ||
        widths.bottom > 0.0 ||
        widths.left > 0.0
      ) {
      for strip in border_strips(q.bounds, widths) {
        add(visible_rect(strip, q.content_mask, q.transform, q.clip))
      }
    }
  }
  for quad in scene.quads()[after.quads:] {
    add_quad(quad)
  }
  for gradient in scene.gradient_quads()[after.gradient_quads:] {
    add_quad(gradient.quad)
  }
  let backdrops = scene.backdrops()
  for i in after.backdrops..<backdrops.length() {
    let b = backdrops[i]
    if b.opacity >= cover_min_alpha {
      add(visible_rect(b.bounds, b.content_mask, b.transform, b.clip))
    }
  }
  let sprites = scene.sprites()
  for i in after.sprites..<sprites.length() {
    let s = sprites[i]
    if s.color.a >= cover_min_alpha {
      add(visible_rect(s.bounds, s.content_mask, s.transform, s.clip))
    }
  }
  for
    group in [
      scene.path_sprites()[after.path_sprites:],
      scene.gradient_sprites()[after.gradient_sprites:],
    ] {
    for s in group {
      if s.background.max_alpha() >= cover_min_alpha {
        add(visible_rect(s.bounds, s.content_mask, s.transform, s.clip))
      }
    }
  }
  for p in scene.paths()[after.paths:] {
    if p.background.max_alpha() >= cover_min_alpha {
      add(visible_rect(p.bounds(), p.content_mask, p.transform, p.clip))
    }
  }
  let polychrome = scene.polychrome_sprites()
  for i in after.polychrome_sprites..<polychrome.length() {
    let s = polychrome[i]
    if s.opacity >= cover_min_alpha {
      add(visible_rect(s.bounds, s.content_mask, s.transform, s.clip))
    }
  }
  let images = scene.images()
  for i in after.images..<images.length() {
    let s = images[i]
    if s.opacity >= cover_min_alpha {
      add(visible_rect(s.bounds, s.content_mask, s.transform, s.clip))
    }
  }
  merge_covers(rects, max_covers)
}

///|
/// 一个原生视图最多带这么多块挖空区域。
pub let max_covers : Int32 = 8

///|
fn union_bounds(a : @scene.Bounds, b : @scene.Bounds) -> @scene.Bounds {
  let x = a.x.min(b.x)
  let y = a.y.min(b.y)
  let right = a.right().max(b.right())
  let bottom = a.bottom().max(b.bottom())
  @scene.Bounds::new(x, y, right - x, bottom - y)
}

///|
/// 两个矩形相交或相距不到 1 像素。
fn touches(a : @scene.Bounds, b : @scene.Bounds) -> Bool {
  a.x <= b.right() + 1.0 &&
  b.x <= a.right() + 1.0 &&
  a.y <= b.bottom() + 1.0 &&
  b.y <= a.bottom() + 1.0
}

///|
fn area_of(b : @scene.Bounds) -> Float {
  b.width * b.height
}

///|
/// 挖空时的一块：外接矩形，和估计的实际覆盖面积（外接矩形里圈进来的空隙不算）。
priv struct CoverGroup {
  bounds : @scene.Bounds
  covered : Float
}

///|
fn CoverGroup::of(rect : @scene.Bounds) -> CoverGroup {
  { bounds: rect, covered: area_of(rect), }
}

///|
/// 空隙面积：外接矩形里没有被实际覆盖的部分。
fn CoverGroup::gap(self : CoverGroup) -> Float {
  (area_of(self.bounds) - self.covered).max(0.0)
}

///|
/// 合并两块。重叠部分只算一次；两块的外接矩形重叠会让估计的覆盖面积偏小，空隙
/// 因此偏大，只会更保守，不会漏挖。
fn CoverGroup::merge(a : CoverGroup, b : CoverGroup) -> CoverGroup {
  let bounds = union_bounds(a.bounds, b.bounds)
  let overlap = area_of(a.bounds.intersect(b.bounds))
  let covered = (a.covered + b.covered - overlap)
    .max(a.covered)
    .max(b.covered)
    .min(area_of(bounds))
  { bounds, covered, }
}

///|
/// 合并之后挖空的面积比原来两块的并集多出来多少：合并后的外接矩形面积，减去
/// 两块外接矩形的面积再加回重叠部分。包含关系时为 0。
fn CoverGroup::growth(a : CoverGroup, b : CoverGroup) -> Float {
  let union = union_bounds(a.bounds, b.bounds)
  area_of(union) -
  area_of(a.bounds) -
  area_of(b.bounds) +
  area_of(a.bounds.intersect(b.bounds))
}

///|
/// 第一遍合并只并掉几乎不增加挖空面积的：一块在另一块里面（外接矩形不变），或
/// 者相邻并起来之后空隙不到五分之一（一个词里相邻的字形、紧挨着的色块）。
fn CoverGroup::cheap_to_merge(a : CoverGroup, b : CoverGroup) -> Bool {
  if !touches(a.bounds, b.bounds) {
    return false
  }
  if CoverGroup::growth(a, b) <= 0.5 {
    return true
  }
  let merged = CoverGroup::merge(a, b)
  merged.gap() <= area_of(merged.bounds) * 0.2
}

///|
/// 把矩形合并成不超过 `limit` 块。
///
/// 先把包含、紧挨的小矩形并掉（见 `CoverGroup::cheap_to_merge`）；还多就反复
/// 合并“合并后挖空面积增加最少”的两块（彼此最近、形状相配的先并），不会退化成
/// 整体的外接矩形。结果的每一块都是一些原矩形的外接矩形，所以覆盖范围只会比实际
/// 大，不会小，不会漏挖。
fn merge_covers(
  rects : Array[@scene.Bounds],
  limit : Int32,
) -> Array[@scene.Bounds] {
  let groups : Array[CoverGroup] = []
  for r in rects {
    let mut current = CoverGroup::of(r)
    let mut i = 0
    while i < groups.length() {
      if CoverGroup::cheap_to_merge(groups[i], current) {
        current = CoverGroup::merge(groups[i], current)
        ignore(groups.remove(i))
        // 并大了的矩形可能又碰到前面已经检查过的，重新从头检查
        i = 0
      } else {
        i += 1
      }
    }
    groups.push(current)
  }
  while groups.length() > limit.max(1) {
    let mut best_i = 0
    let mut best_j = 1
    let mut best_cost = 3.4e38F
    for i in 0..<groups.length() {
      for j in (i + 1)..<groups.length() {
        let cost = CoverGroup::growth(groups[i], groups[j])
        if cost < best_cost {
          best_cost = cost
          best_i = i
          best_j = j
        }
      }
    }
    groups[best_i] = CoverGroup::merge(groups[best_i], groups[best_j])
    ignore(groups.remove(best_j))
  }
  groups.map(g => g.bounds)
}

///|
/// 本帧画完：定出每个原生视图的最终布局。同一个编号出现多次时只认第一个。
fn Window::finish_platform_views(self : Window) -> Unit {
  let views = self.platform_views
  let (width, height, _) = self.last_frame
  let viewport = @scene.Bounds::new(0.0, 0.0, width, height)
  let layouts = []
  // 上一帧在、这一帧不在的视图：画完后通知它们的 `on_event`
  let previous = []
  for id, entry in views.latest_meta {
    previous.push((id, entry.listener))
  }
  views.latest_meta.clear()
  for entry in views.entries {
    if views.latest_meta.contains(entry.id) {
      continue
    }
    views.latest_meta.set(entry.id, entry)
    let clip = entry.clip.intersect(viewport)
    let radii = entry.clip_radii
    let rounded = radii.top_left > 0.0 ||
      radii.top_right > 0.0 ||
      radii.bottom_right > 0.0 ||
      radii.bottom_left > 0.0
    layouts.push({
      id: entry.id,
      frame: entry.frame,
      clip,
      clip_rounded: rounded && !clip.is_empty(),
      clip_radii: if rounded {
        radii
      } else {
        @scene.Corners::all(0.0)
      },
      covers: if clip.is_empty() {
        []
      } else {
        self.collect_covers(entry.scene, clip)
      },
      opacity: entry.opacity,
      visible: !clip.is_empty() && entry.opacity > 0.0,
      interactive: entry.interactive,
      z: layouts.length(),
      rotated: entry.rotated,
    })
  }
  views.latest = layouts
  for entry in previous {
    if !views.latest_meta.contains(entry.0) && entry.1 is Some(listener) {
      listener(Destroyed, self, self.app)
    }
  }
}

// ---- 宿主接口 ----

///|
/// 最近一帧里所有原生视图的布局，按绘制顺序（即 `z`）。
pub fn Window::platform_view_layouts(
  self : Window,
) -> Array[PlatformViewLayout] {
  self.platform_views.latest.copy()
}

///|
/// 宿主要执行的变化：和宿主上次收到的状态比较，没有变化时返回 `None`。每一帧画完、
/// 提交画面之前调用。调用后框架认为宿主已经应用了这些变化。
pub fn Window::take_platform_view_sync(self : Window) -> PlatformViewSync? {
  let views = self.platform_views
  let destroy = []
  let create = []
  let params = []
  let layout = []
  let mut alive = 0
  for l in views.latest {
    guard views.latest_meta.get(l.id) is Some(entry) else { continue }
    alive += 1
    match views.host.get(l.id) {
      None => {
        create.push({
          id: l.id,
          kind: entry.kind,
          params: entry.params,
          channel: platform_view_channel(entry.kind, l.id),
        })
        layout.push(l)
      }
      Some(known) =>
        if known.kind != entry.kind {
          // 同一个编号换了 kind：销毁重建
          destroy.push(l.id)
          create.push({
            id: l.id,
            kind: entry.kind,
            params: entry.params,
            channel: platform_view_channel(entry.kind, l.id),
          })
          layout.push(l)
        } else {
          if known.params_text != entry.params_text {
            params.push((l.id, entry.params))
          }
          if known.layout != l {
            layout.push(l)
          }
        }
    }
  }
  for id, _ in views.host {
    if !views.latest_meta.contains(id) {
      destroy.push(id)
    }
  }
  if destroy.is_empty() &&
    create.is_empty() &&
    params.is_empty() &&
    layout.is_empty() {
    return None
  }
  destroy.sort()
  views.host.clear()
  for l in views.latest {
    if views.latest_meta.get(l.id) is Some(entry) {
      views.host.set(l.id, {
        kind: entry.kind,
        params_text: entry.params_text,
        layout: l,
      })
    }
  }
  ignore(alive)
  Some({ destroy, create, params, layout, })
}

///|
/// 宿主丢掉了全部原生视图（原生窗口被销毁重建、进程恢复）：之后的同步把当前
/// 所有视图当作新视图重新创建。
pub fn Window::reset_platform_views(self : Window) -> Unit {
  self.platform_views.host.clear()
}

///|
/// 触摸落在 `position`（窗口逻辑像素）时，应该交给哪个原生视图：返回它的编号。
/// 点在 Moonbow 的命中区域里（弹层、菜单、悬浮按钮盖在视图上面）、在挖空区域
/// 里，或者视图不接收触摸（`interactive` 为假）、被裁掉了，返回 `None`，触摸
/// 留给 Moonbow。
/// 宿主在命中测试时调用，只有返回编号才把触摸交给对应的原生视图。
pub fn Window::platform_view_at(self : Window, position : Point) -> String? {
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let box = self.hitboxes[i]
    if !box.contains(position) {
      continue
    }
    for l in self.platform_views.latest {
      if self.platform_views.latest_meta.get(l.id) is Some(entry) &&
        entry.hitbox == box.id {
        // 被挖空的地方看到的是 Moonbow 的内容，触摸也留给 Moonbow
        let covered = l.covers.any(c => c.contains(position.x, position.y))
        return if l.interactive && l.visible && !covered {
          Some(l.id)
        } else {
          None
        }
      }
    }
    // 最上层是别的命中区域：Moonbow 盖住了原生视图
    return None
  }
  None
}

///|
/// 宿主报告原生视图的事件，交给 `platform_view` 的 `on_event`。
pub fn Window::dispatch_platform_view_event(
  self : Window,
  id : String,
  event : PlatformViewEvent,
) -> Unit {
  if self.platform_views.latest_meta.get(id) is Some({ listener: Some(f), .. }) {
    self.app.update(() => f(event, self, self.app))
  }
}
