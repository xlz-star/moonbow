///|
/// 矩形图元：背景、边框、圆角。
#derive(Eq, Debug)
pub(all) struct Quad {
  bounds : Bounds
  /// 只有落在遮罩内的像素会被绘制。
  content_mask : ContentMask
  /// 填充：纯色或渐变；渐变在圆角矩形（`bounds`）内按局部坐标计算
  background : Background
  border_color : Rgba
  corner_radii : Corners
  corner_shape : CornerShape
  border_widths : Edges
  /// 局部坐标到窗口坐标的变换；`bounds` 和 `content_mask` 都在局部坐标里。
  /// 插入时取场景当前的变换，见 `Scene::set_transform`
  transform : Transform
  /// 变换之后再按窗口坐标裁剪
  clip : ContentMask
}

///|
pub fn Quad::new(
  bounds : Bounds,
  background~ : Background = Solid(transparent),
  border_color~ : Rgba = transparent,
  corner_radii~ : Corners = Corners::all(0.0),
  corner_shape~ : CornerShape = Circular,
  border_widths~ : Edges = Edges::all(0.0),
  content_mask~ : ContentMask = unmasked,
) -> Quad {
  {
    bounds,
    content_mask,
    background,
    border_color,
    corner_radii,
    corner_shape,
    border_widths,
    transform: Transform::identity(),
    clip: unmasked,
  }
}

///|
/// 用 `Background::Gradient` 填充的矩形，和普通矩形分开画：色标个数不定，普通矩形不
/// 为它多占地方。`Scene::insert_quad` 遇到这样的背景会自己放到这一类。
///
/// `gradient_bounds` 是渐变用的框，一般就是矩形自己；一段文字的下划线用整段文字的框，
/// 和字的颜色连得上。
#derive(Eq, Debug)
pub(all) struct GradientQuad {
  quad : Quad
  gradient_bounds : Bounds
}

///|
/// 阴影图元：对圆角矩形做高斯模糊，`blur_radius` 是高斯分布的 sigma。
#derive(Eq, Debug)
pub(all) struct Shadow {
  bounds : Bounds
  corner_radii : Corners
  corner_shape : CornerShape
  content_mask : ContentMask
  color : Rgba
  blur_radius : Float
  /// 同 `Quad::transform`
  transform : Transform
  /// 同 `Quad::clip`
  clip : ContentMask
}

///|
pub fn Shadow::new(
  bounds : Bounds,
  color : Rgba,
  blur_radius~ : Float = 0.0,
  corner_radii~ : Corners = Corners::all(0.0),
  corner_shape~ : CornerShape = Circular,
  content_mask~ : ContentMask = unmasked,
) -> Shadow {
  {
    bounds,
    corner_radii,
    corner_shape,
    content_mask,
    color,
    blur_radius,
    transform: Transform::identity(),
    clip: unmasked,
  }
}

///|
/// 阴影实际会画到的范围：模糊在 3 sigma 外可以忽略。
pub fn Shadow::visible_bounds(self : Shadow) -> Bounds {
  self.bounds.dilate(self.blur_radius * 3.0)
}

///|
/// 单色精灵：从图集取覆盖率，乘以 `color` 绘制（字形）。
/// `bounds` 与 `tile` 尺寸一致，按 1:1 纹素对齐采样；有变换时双线性采样。
#derive(Eq, Debug)
pub(all) struct MonochromeSprite {
  bounds : Bounds
  content_mask : ContentMask
  color : Rgba
  tile : AtlasTile
  /// 同 `Quad::transform`
  transform : Transform
  /// 同 `Quad::clip`
  clip : ContentMask
}

///|
pub fn MonochromeSprite::new(
  bounds : Bounds,
  color : Rgba,
  tile : AtlasTile,
  content_mask~ : ContentMask = unmasked,
) -> MonochromeSprite {
  {
    bounds,
    content_mask,
    color,
    tile,
    transform: Transform::identity(),
    clip: unmasked,
  }
}

///|
/// 路径精灵：和单色精灵一样按图集里的覆盖率绘制，但用背景（可以是渐变）着色，用于
/// 渐变文字，和太密、放不进 `PathPrimitive` 的路径。
///
/// `bounds` 是图集图块在局部坐标里的位置，与 `tile` 尺寸一致，按 1:1 纹素对齐采样；
/// 有变换时双线性采样。`gradient_bounds` 是渐变用的包围盒，渐变的 0% 和 100% 落在
/// 它的边上。
#derive(Eq, Debug)
pub(all) struct PathSprite {
  bounds : Bounds
  gradient_bounds : Bounds
  content_mask : ContentMask
  background : Background
  tile : AtlasTile
  /// 同 `Quad::transform`
  transform : Transform
  /// 同 `Quad::clip`
  clip : ContentMask
}

///|
pub fn PathSprite::new(
  bounds : Bounds,
  gradient_bounds : Bounds,
  background : Background,
  tile : AtlasTile,
  content_mask~ : ContentMask = unmasked,
) -> PathSprite {
  {
    bounds,
    gradient_bounds,
    content_mask,
    background,
    tile,
    transform: Transform::identity(),
    clip: unmasked,
  }
}

///|
/// 彩色精灵：直接画出图集彩色页里的 RGBA 图像（emoji 等），不着色。
/// `bounds` 与 `tile` 尺寸一致，按 1:1 纹素对齐采样；有变换时双线性采样。
#derive(Eq, Debug)
pub(all) struct PolychromeSprite {
  bounds : Bounds
  content_mask : ContentMask
  tile : AtlasTile
  /// 不透明度（0 到 1），乘在图像的 alpha 上
  opacity : Float
  /// 同 `Quad::transform`
  transform : Transform
  /// 同 `Quad::clip`
  clip : ContentMask
}

///|
pub fn PolychromeSprite::new(
  bounds : Bounds,
  tile : AtlasTile,
  opacity~ : Float = 1.0,
  content_mask~ : ContentMask = unmasked,
) -> PolychromeSprite {
  {
    bounds,
    content_mask,
    tile,
    opacity,
    transform: Transform::identity(),
    clip: unmasked,
  }
}

///|
/// 圆角边缘的最大采样偏移、折射带宽度、反光强度、相对光源位置与表面色。
/// 前两个量在场景中使用设备像素，在 UI 中使用逻辑像素。
#derive(Eq, Debug)
pub(all) struct LiquidGlass {
  refraction : Float
  depth : Float
  highlight : Float
  light_x : Float
  light_y : Float
  tint : Rgba
}

///|
/// 在圆角范围内合成此前绘制的内容。sigma 使用设备像素，裁剪只限制写入区域。
#derive(Eq, Debug)
pub(all) struct BackdropBlur {
  bounds : Bounds
  corner_radii : Corners
  corner_shape : CornerShape
  color_matrix : ColorMatrix?
  glass : LiquidGlass?
  content_mask : ContentMask
  sigma : Float
  opacity : Float
  transform : Transform
  clip : ContentMask
}

///|
#derive(Eq, Debug)
pub(all) enum PrimitiveKind {
  Shadow
  BackdropBlur
  /// 图层边界，连续同类边界按批次长度重复执行。
  BeginLayer
  EndLayer(Float)
  Quad
  /// 参数是精灵所用的图集页；不同页的精灵不能合批。
  MonochromeSprite(Int32)
  /// 参数是路径精灵所用的图集页（单色页）；不同页的精灵不能合批，也不和
  /// 单色精灵合批。
  PathSprite(Int32)
  /// 多色标、径向、扫描渐变的矩形，见 `GradientQuad`。
  GradientQuad
  /// 用这些渐变着色的路径精灵，参数同 `PathSprite`。
  GradientSprite(Int32)
  /// 矢量路径，见 `PathPrimitive`。
  Path
  /// 参数是所用的图集彩色页。
  PolychromeSprite(Int32)
  /// 参数是图片编号；每张图片一张纹理，不同图片不能合批。
  Image(Int32)
}

///|
/// 一段连续的同类图元，对应一次 draw call。
/// `start` 和 `len` 是在该类图元数组里的下标范围。
#derive(Eq, Debug)
pub(all) struct PrimitiveBatch {
  kind : PrimitiveKind
  start : Int32
  len : Int32
}

///|
/// 一帧要绘制的全部图元，按插入顺序（即绘制顺序）排列。
///
/// 同类图元各自存在连续数组里便于整块上传 GPU；绘制顺序由批次记录，
/// 连续插入的同类图元合并为一批。
struct Scene {
  quads : Array[Quad]
  gradient_quads : Array[GradientQuad]
  shadows : Array[Shadow]
  backdrops : Array[BackdropBlur]
  sprites : Array[MonochromeSprite]
  path_sprites : Array[PathSprite]
  gradient_sprites : Array[PathSprite]
  paths : Array[PathPrimitive]
  polychrome_sprites : Array[PolychromeSprite]
  images : Array[ImageSprite]
  batches : Array[PrimitiveBatch]
  mut has_layers : Bool
  /// 最后一批尚未写入 len 的图元数。连续插入字形时不用逐字重建批次。
  mut pending : Int32
  /// 之后插入的图元整体乘上的不透明度，见 `Scene::set_opacity`
  mut opacity : Float
  /// 之后插入的图元的变换和变换后的裁剪，见 `Scene::set_transform`
  mut transform : Transform
  mut clip : ContentMask
}

///|
pub fn Scene::new() -> Scene {
  {
    quads: [],
    gradient_quads: [],
    shadows: [],
    backdrops: [],
    sprites: [],
    polychrome_sprites: [],
    path_sprites: [],
    gradient_sprites: [],
    paths: [],
    images: [],
    batches: [],
    has_layers: false,
    opacity: 1.0,
    transform: Transform::identity(),
    clip: unmasked,
    pending: 0,
  }
}

///|
/// 清空图元，保留已分配的容量供下一帧复用；不透明度恢复为 1，变换恢复为
/// 不变换。
pub fn Scene::clear(self : Scene) -> Unit {
  self.quads.clear()
  self.gradient_quads.clear()
  self.shadows.clear()
  self.backdrops.clear()
  self.sprites.clear()
  self.path_sprites.clear()
  self.gradient_sprites.clear()
  self.paths.clear()
  self.polychrome_sprites.clear()
  self.images.clear()
  self.batches.clear()
  self.has_layers = false
  self.pending = 0
  self.opacity = 1.0
  self.transform = Transform::identity()
  self.clip = unmasked
}

///|
pub fn Scene::has_layers(self : Scene) -> Bool {
  self.has_layers
}

///|
/// 在透明层上按原顺序绘制，再将结果一次性混合到父层。完全透明时仍执行
/// 回调以保留事件登记等副作用，沿用图元剔除路径。
pub fn Scene::with_group_opacity(
  self : Scene,
  opacity : Float,
  paint : () -> Unit,
) -> Unit {
  if opacity >= 1.0 || self.opacity <= 0.0 {
    return paint()
  }
  if opacity <= 0.0 {
    let outer = self.opacity
    self.opacity = 0.0
    paint()
    self.opacity = outer
    return
  }
  self.has_layers = true
  self.push_batch(BeginLayer, 0)
  paint()
  self.push_batch(EndLayer(opacity), 0)
}

///|
/// 之后插入的图元整体乘上的不透明度（0 到 1，超出的按边界算）。元素的
/// `opacity` 样式通过它生效；为 0 时图元直接丢弃。
pub fn Scene::set_opacity(self : Scene, opacity : Float) -> Unit {
  self.opacity = opacity.max(0.0).min(1.0)
}

///|
pub fn Scene::opacity(self : Scene) -> Float {
  self.opacity
}

///|
/// 之后插入的图元从局部坐标经 `transform` 变到窗口坐标，变换后再按窗口坐标
/// 的 `clip` 裁剪。图元自己的位置和遮罩都在局部坐标里，所以圆角、边框和
/// 遮罩在旋转、缩放后仍然精确。元素的 `transform` 样式通过它生效。
pub fn Scene::set_transform(
  self : Scene,
  transform : Transform,
  clip : ContentMask,
) -> Unit {
  self.transform = transform
  self.clip = clip
}

///|
pub fn Scene::transform(self : Scene) -> Transform {
  self.transform
}

///|
pub fn Scene::clip(self : Scene) -> ContentMask {
  self.clip
}

///|
/// 局部坐标下 `bounds` 的图元是否完全看不见：被自己的遮罩或变换后的裁剪裁掉。
fn Scene::culled(self : Scene, bounds : Bounds, mask : ContentMask) -> Bool {
  if self.opacity <= 0.0 {
    return true
  }
  if self.transform.is_identity() {
    // 两层裁剪在同一个坐标系里，无须为每个字形分配两个交集矩形。
    let m = mask.bounds
    let c = self.clip.bounds
    return bounds.right().min(m.right()).min(c.right()) <=
      bounds.x.max(m.x).max(c.x) ||
      bounds.bottom().min(m.bottom()).min(c.bottom()) <=
      bounds.y.max(m.y).max(c.y)
  }
  let visible = bounds.intersect(mask.bounds)
  visible.is_empty() ||
  self.transform.map_bounds(visible).intersect(self.clip.bounds).is_empty()
}

///|
/// 图元记下的变换和裁剪是否已经是场景当前的。
fn Scene::stamped(
  self : Scene,
  transform : Transform,
  clip : ContentMask,
) -> Bool {
  (physical_equal(transform, self.transform) || transform == self.transform) &&
  (physical_equal(clip, self.clip) || clip == self.clip)
}

///|
fn Scene::flush_batch(self : Scene) -> Unit {
  if self.pending > 0 {
    let i = self.batches.length() - 1
    let last = self.batches[i]
    self.batches[i] = { ..last, len: last.len + self.pending, }
    self.pending = 0
  }
}

///|
fn Scene::push_run(
  self : Scene,
  kind : PrimitiveKind,
  start : Int32,
  len : Int32,
) -> Unit {
  let batches = self.batches
  if !batches.is_empty() && batches[batches.length() - 1].kind == kind {
    self.pending += len
  } else {
    self.flush_batch()
    batches.push({ kind, start, len, })
  }
}

///|
fn Scene::push_batch(self : Scene, kind : PrimitiveKind, index : Int32) -> Unit {
  self.push_run(kind, index, 1)
}

///|
/// 追加一个矩形，颜色乘上当前不透明度、记下当前变换；完全看不见的直接丢弃。多色标、
/// 径向和扫描渐变的矩形放进 `gradient_quads`。
pub fn Scene::insert_quad(self : Scene, quad : Quad) -> Unit {
  if quad.background is Gradient(_) {
    return self.insert_gradient_quad(quad, quad.bounds)
  }
  if self.culled(quad.bounds, quad.content_mask) {
    return
  }
  self.push_batch(Quad, self.quads.length())
  self.quads.push(self.stamp_quad(quad))
}

///|
/// 夹住圆角，颜色乘上当前不透明度，记下当前变换；本来就符合时不复制。
fn Scene::stamp_quad(self : Scene, quad : Quad) -> Quad {
  let radii = quad.corner_radii.clamp_to(quad.bounds)
  if self.opacity < 1.0 ||
    !self.stamped(quad.transform, quad.clip) ||
    !physical_equal(radii, quad.corner_radii) {
    {
      ..quad,
      corner_radii: radii,
      background: quad.background.opacity(self.opacity),
      border_color: quad.border_color.opacity(self.opacity),
      transform: self.transform,
      clip: self.clip,
    }
  } else {
    quad
  }
}

///|
/// 追加一个矩形，它的渐变相对 `gradient_bounds` 而不是自己的框计算，见
/// `GradientQuad`；其余同 `insert_quad`。背景是哪种渐变都可以。
pub fn Scene::insert_gradient_quad(
  self : Scene,
  quad : Quad,
  gradient_bounds : Bounds,
) -> Unit {
  if self.culled(quad.bounds, quad.content_mask) {
    return
  }
  self.push_batch(GradientQuad, self.gradient_quads.length())
  self.gradient_quads.push({ quad: self.stamp_quad(quad), gradient_bounds, })
}

///|
/// 按插入顺序取当前背景。相邻的模糊也必须依次取样。
pub fn Scene::insert_backdrop_blur(
  self : Scene,
  bounds : Bounds,
  sigma : Float,
  corner_radii~ : Corners = Corners::all(0.0),
  corner_shape~ : CornerShape = Circular,
  color_matrix? : ColorMatrix,
  glass? : LiquidGlass,
  content_mask~ : ContentMask = unmasked,
) -> Unit {
  if (sigma <= 0.0 && color_matrix is None && glass is None) ||
    !sigma.is_finite() ||
    self.culled(bounds, content_mask) {
    return
  }
  self.push_batch(BackdropBlur, self.backdrops.length())
  self.backdrops.push({
    bounds,
    corner_radii: corner_radii.clamp_to(bounds),
    corner_shape,
    color_matrix,
    glass,
    content_mask,
    sigma: sigma.max(0.0),
    opacity: self.opacity,
    transform: self.transform,
    clip: self.clip,
  })
}

///|
pub fn Scene::backdrops(self : Scene) -> ArrayView[BackdropBlur] {
  self.backdrops[:]
}

///|
/// 追加一个阴影，颜色乘上当前不透明度、记下当前变换；完全看不见的直接丢弃。
pub fn Scene::insert_shadow(self : Scene, shadow : Shadow) -> Unit {
  if self.culled(shadow.visible_bounds(), shadow.content_mask) {
    return
  }
  self.push_batch(Shadow, self.shadows.length())
  let radii = shadow.corner_radii.clamp_to(shadow.bounds)
  self.shadows.push(
    if self.opacity < 1.0 ||
      !self.stamped(shadow.transform, shadow.clip) ||
      !physical_equal(radii, shadow.corner_radii) {
      {
        ..shadow,
        corner_radii: radii,
        color: shadow.color.opacity(self.opacity),
        transform: self.transform,
        clip: self.clip,
      }
    } else {
      shadow
    },
  )
}

///|
/// 追加一个单色精灵，颜色乘上当前不透明度、记下当前变换；完全看不见的直接
/// 丢弃。
pub fn Scene::insert_sprite(self : Scene, sprite : MonochromeSprite) -> Unit {
  if self.culled(sprite.bounds, sprite.content_mask) {
    return
  }
  self.push_batch(MonochromeSprite(sprite.tile.page), self.sprites.length())
  self.sprites.push(
    if self.opacity < 1.0 || !self.stamped(sprite.transform, sprite.clip) {
      {
        ..sprite,
        color: sprite.color.opacity(self.opacity),
        transform: self.transform,
        clip: self.clip,
      }
    } else {
      sprite
    },
  )
}

///|
/// 追加一个路径精灵，背景的不透明度乘上当前不透明度、记下当前变换；完全看不见
/// 的直接丢弃。用多色标、径向和扫描渐变着色的放进 `gradient_sprites`。
pub fn Scene::insert_path_sprite(self : Scene, sprite : PathSprite) -> Unit {
  if self.culled(sprite.bounds, sprite.content_mask) {
    return
  }
  let page = sprite.tile.page
  let sprites = if sprite.background is Gradient(_) {
    self.push_batch(GradientSprite(page), self.gradient_sprites.length())
    self.gradient_sprites
  } else {
    self.push_batch(PathSprite(page), self.path_sprites.length())
    self.path_sprites
  }
  sprites.push(
    if self.opacity < 1.0 || !self.stamped(sprite.transform, sprite.clip) {
      {
        ..sprite,
        background: sprite.background.opacity(self.opacity),
        transform: self.transform,
        clip: self.clip,
      }
    } else {
      sprite
    },
  )
}

///|
/// 追加一个彩色精灵，不透明度乘上当前不透明度、记下当前变换；完全看不见的
/// 直接丢弃。
pub fn Scene::insert_polychrome_sprite(
  self : Scene,
  sprite : PolychromeSprite,
) -> Unit {
  if self.culled(sprite.bounds, sprite.content_mask) {
    return
  }
  self.push_batch(
    PolychromeSprite(sprite.tile.page),
    self.polychrome_sprites.length(),
  )
  self.polychrome_sprites.push(
    if self.opacity < 1.0 || !self.stamped(sprite.transform, sprite.clip) {
      {
        ..sprite,
        opacity: sprite.opacity * self.opacity,
        transform: self.transform,
        clip: self.clip,
      }
    } else {
      sprite
    },
  )
}

///|
/// 纯色和两个色标的线性渐变填充的矩形；其余渐变的在 `gradient_quads`。
pub fn Scene::quads(self : Scene) -> ArrayView[Quad] {
  self.quads[:]
}

///|
pub fn Scene::gradient_quads(self : Scene) -> ArrayView[GradientQuad] {
  self.gradient_quads[:]
}

///|
pub fn Scene::shadows(self : Scene) -> ArrayView[Shadow] {
  self.shadows[:]
}

///|
pub fn Scene::sprites(self : Scene) -> ArrayView[MonochromeSprite] {
  self.sprites[:]
}

///|
/// 用两个色标的线性渐变着色的路径精灵；其余渐变的在 `gradient_sprites`。
pub fn Scene::path_sprites(self : Scene) -> ArrayView[PathSprite] {
  self.path_sprites[:]
}

///|
pub fn Scene::gradient_sprites(self : Scene) -> ArrayView[PathSprite] {
  self.gradient_sprites[:]
}

///|
pub fn Scene::polychrome_sprites(self : Scene) -> ArrayView[PolychromeSprite] {
  self.polychrome_sprites[:]
}

///|
/// 追加一张图片，不透明度乘上当前不透明度、记下当前变换；完全看不见的直接
/// 丢弃。
pub fn Scene::insert_image(self : Scene, image : ImageSprite) -> Unit {
  if self.culled(image.bounds, image.content_mask) {
    return
  }
  self.push_batch(Image(image.image), self.images.length())
  self.images.push(
    if self.opacity < 1.0 || !self.stamped(image.transform, image.clip) {
      {
        ..image,
        opacity: image.opacity * self.opacity,
        transform: self.transform,
        clip: self.clip,
      }
    } else {
      image
    },
  )
}

///|
pub fn Scene::images(self : Scene) -> ArrayView[ImageSprite] {
  self.images[:]
}

///|
/// 按绘制顺序排列的批次。
pub fn Scene::batches(self : Scene) -> ArrayView[PrimitiveBatch] {
  self.flush_batch()
  self.batches[:]
}
