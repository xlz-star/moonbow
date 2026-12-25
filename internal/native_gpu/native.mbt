///|
/// 原生层的上下文和纹理句柄，生命周期由 C 实现管理。
#external
priv type Context

///|
#external
priv type Texture

///|
extern "C" fn native_null() -> Texture = "gpui_native_null"

///|
#borrow(p)
extern "C" fn context_is_null(p : Context) -> Bool = "gpui_native_is_null"

///|
#borrow(p)
extern "C" fn texture_is_null(p : Texture) -> Bool = "gpui_native_is_null"

///|
/// `view` 是 NSView*、UIView*、HWND、ANativeWindow* 或 OHNativeWindow* 地址。
/// 为 0 时创建可读回的离屏目标，仅用于像素对照测试。
extern "C" fn native_new(view : UInt64, transparent : Bool) -> Context = "gpui_native_new"

///|
extern "C" fn native_release(ctx : Context) = "gpui_native_release"

///|
extern "C" fn native_resize(
  ctx : Context,
  width : UInt32,
  height : UInt32,
) -> Bool = "gpui_native_resize"

///|
extern "C" fn native_prepare(ctx : Context) -> Bool = "gpui_native_prepare"

///|
extern "C" fn android_record(ctx : Context) -> Bool = "gpui_android_record"

///|
/// 提交过的帧有没有失败：0 没有，0xffffffff 还在执行，其余是错误码。
extern "C" fn native_frame_status(ctx : Context, wait : Bool) -> UInt32 = "gpui_native_frame_status"

///|
#borrow(message)
extern "C" fn native_log(message : Bytes) = "gpui_native_log"

///|
extern "C" fn android_cover_shadow(
  ctx : Context,
  left : Int32,
  top : Int32,
  right : Int32,
  bottom : Int32,
) -> Unit = "gpui_android_cover_shadow"

///|
extern "C" fn android_damage(
  ctx : Context,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit = "gpui_android_damage"

///|
extern "C" fn android_glass(
  ctx : Context,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  start : Int32,
  count : Int32,
) -> Unit = "gpui_android_glass"

///|
#borrow(data)
extern "C" fn native_instances(
  ctx : Context,
  binding : Int32,
  data : FixedArray[Float],
  count : Int32,
) -> Bool = "gpui_native_instances"

///|
extern "C" fn native_texture(
  ctx : Context,
  width : Int32,
  height : Int32,
  channels : Int32,
  levels : Int32,
) -> Texture = "gpui_native_texture"

///|
#borrow(data)
extern "C" fn native_write(
  ctx : Context,
  texture : Texture,
  level : Int32,
  data : Bytes,
) -> Bool = "gpui_native_write"

///|
extern "C" fn native_drop_texture(texture : Texture) = "gpui_native_drop_texture"

///|
extern "C" fn native_begin(
  ctx : Context,
  r : Float,
  g : Float,
  b : Float,
  a : Float,
  blur_width : Int32,
  blur_height : Int32,
  layers : Int32,
) -> Bool = "gpui_native_begin"

///|
extern "C" fn native_draw(
  ctx : Context,
  binding : Int32,
  texture : Texture,
  start : Int32,
  count : Int32,
) = "gpui_native_draw"

///|
extern "C" fn native_filter(
  ctx : Context,
  source : Int32,
  target : Int32,
  width : Int32,
  height : Int32,
  index : Int32,
  load : Bool,
) = "gpui_native_filter"

///|
extern "C" fn native_end(ctx : Context) -> UInt32 = "gpui_native_end"

///|
extern "C" fn native_read(ctx : Context) -> Bytes = "gpui_native_read"

///|
/// 原生渲染器报告的错误；其他失败以 `Failure` 抛出。
#derive(Debug)
pub suberror NativeError {
  /// 取不到可绘制的目标，例如图层没有可用的 drawable。
  AcquireFailed
  /// 呈现帧失败，附带原生层的状态码或 Windows HRESULT。
  PresentFailed(UInt32)
}

///|
priv struct NativePage {
  texture : Texture
  version : Int32
  /// 见 `@scene.Atlas::page_id`，彩色页不回收，恒为 0
  id : Int32
}

///|
/// Metal、D3D11 和 OpenGL ES 共享图元编码、图集和批次顺序。
/// 原生层管理设备及交换链，纹理由这里按图集身份和页版本管理。
/// 不依赖 wgpu 和任何窗口库，只需要平台的视图或窗口句柄。
struct Renderer {
  ctx : Context
  /// 画面带透明度，见 `Renderer::new`
  transparent : Bool
  mut width : UInt32
  mut height : UInt32
  staging : @encode.InstanceData
  blur : @encode.BlurPlan
  gradients : @encode.GradientPlan
  paths : @encode.PathSlots
  mut backdrop : BackdropCache?
  mut atlas : @scene.Atlas?
  pages : Array[NativePage]
  colors : Array[NativePage]
  images : @hashmap.HashMap[Int32, Texture]
}

///|
fn Renderer::create(
  handle : UInt64,
  width : UInt32,
  height : UInt32,
  transparent : Bool,
) -> Renderer raise {
  let ctx = native_new(handle, transparent)
  guard !context_is_null(ctx) else { fail("创建原生 GPU 渲染器失败") }
  let renderer : Renderer = {
    ctx,
    transparent,
    width: 0U,
    height: 0U,
    staging: @encode.InstanceData::new(0),
    blur: @encode.BlurPlan::new(),
    gradients: @encode.GradientPlan::new(),
    paths: @encode.PathSlots::new(),
    backdrop: None,
    atlas: None,
    pages: [],
    colors: [],
    images: @hashmap.HashMap([]),
  }
  errdefer native_release(ctx)
  renderer.resize(width, height)
  renderer
}

///|
/// 创建呈现到平台视图或窗口的渲染器，绘制区为 `width` x `height` 物理像素。
///
/// `view` 是 macOS 的 NSView*、iOS 的 UIView*（普通视图，渲染器在其图层上加
/// CAMetalLayer 子图层）、Windows 的 HWND、Android 的 ANativeWindow* 或鸿蒙的 OHNativeWindow*。
/// 句柄不能为 0，必须在渲染器释放前有效。Apple 和移动平台须在主线程调用。
///
/// `transparent` 为真时底色和图元的透明度保留到系统合成，露出窗口后面的内容；窗口自己也要设成
/// 透明的。只有 macOS 和 Windows 支持，其余平台忽略。
pub fn Renderer::new(
  view : UInt64,
  width : UInt32,
  height : UInt32,
  transparent~ : Bool = false,
) -> Renderer raise {
  guard view != 0UL else {
    fail("原生 GPU 渲染器需要有效的视图句柄")
  }
  Renderer::create(view, width, height, transparent)
}

///|
/// 创建不依赖窗口的渲染器：画到可用 `Renderer::read_pixels` 读回的 RGBA8 纹理，
/// 供像素对照测试使用。
pub fn Renderer::offscreen(width : UInt32, height : UInt32) -> Renderer raise {
  Renderer::create(0UL, width, height, false)
}

///|
pub fn Renderer::is_transparent(self : Renderer) -> Bool {
  self.transparent
}

///|
/// 读回上一帧的离屏像素：逐行紧密排列的 RGBA 字节。只用于 `offscreen` 渲染器。
pub fn Renderer::read_pixels(self : Renderer) -> Bytes {
  native_read(self.ctx)
}

///|
/// 零尺寸时暂停绘制，恢复时重新同步图层的尺寸和缩放。
/// `width` 和 `height` 是物理像素，视图的缩放系数由原生层读取。
pub fn Renderer::resize(
  self : Renderer,
  width : UInt32,
  height : UInt32,
) -> Unit raise {
  if width != 0U && height != 0U && !native_resize(self.ctx, width, height) {
    fail("调整 GPU 绘制区失败")
  }
  if self.width != width || self.height != height {
    self.backdrop = None
  }
  self.width = width
  self.height = height
}

///|
fn Renderer::clear_textures(self : Renderer) -> Unit {
  self.backdrop = None
  for pages in [self.pages, self.colors] {
    for page in pages {
      native_drop_texture(page.texture)
    }
    pages.clear()
  }
  for texture in self.images.values() {
    native_drop_texture(texture)
  }
  self.images.clear()
  self.atlas = None
}

///|
/// 释放渲染器和图层，之后不能再使用该渲染器。
pub fn Renderer::release(self : Renderer) -> Unit {
  if @host.ANDROID {
    native_frame_status(self.ctx, true) |> ignore
  }
  self.clear_textures()
  native_release(self.ctx)
}

///|
fn Renderer::sync_pages(
  self : Renderer,
  atlas : @scene.Atlas,
  color~ : Bool,
) -> Unit raise {
  let pages = if color { self.colors } else { self.pages }
  let count = if color { atlas.color_page_count() } else { atlas.page_count() }
  for page in 0..<count {
    let version = if color {
      atlas.color_page_version(page)
    } else {
      atlas.page_version(page)
    }
    if page < pages.length() && pages[page].version == version {
      continue
    }
    let id = if color { 0 } else { atlas.page_id(page) }
    let (data, rows) = atlas.upload_pixels(page, color~)
    let texture = native_texture(
      self.ctx,
      atlas.page_size(),
      rows,
      if color {
        4
      } else {
        1
      },
      1,
    )
    guard !texture_is_null(texture) && native_write(self.ctx, texture, 0, data) else {
      native_drop_texture(texture)
      fail("上传 GPU 图集页失败")
    }
    if page == pages.length() {
      pages.push({ texture, version, id, })
    } else {
      // 同一页只追加图块，旧坐标、像素和透明间隔都不变。新增字形由图元比较覆盖；
      // 换 Atlas 时 clear_textures 仍会丢弃整个缓存。整页清空重用后，相同的图元
      // 可能对应别的像素，不能再沿用根纹理。
      if pages[page].id != id {
        self.backdrop = None
      }
      native_drop_texture(pages[page].texture)
      pages[page] = { texture, version, id, }
    }
  }
}

///|
fn Renderer::sync_images(
  self : Renderer,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
) -> Unit raise {
  if self.images.length() > 0 {
    let removed = self.images
      .keys()
      .filter(id => atlas.image(id) is None)
      .to_array()
    for id in removed {
      self.backdrop = None
      native_drop_texture(self.images.get(id).unwrap())
      self.images.remove(id)
    }
  }
  for sprite in scene.images() {
    let id = sprite.image
    if self.images.contains(id) {
      continue
    }
    guard atlas.image(id) is Some(image) else { continue }
    let texture = native_texture(
      self.ctx,
      image.width,
      image.height,
      4,
      image.levels.length(),
    )
    guard !texture_is_null(texture) else {
      fail("创建 GPU 图片纹理失败")
    }
    for level, pixels in image.levels {
      guard native_write(self.ctx, texture, level, pixels) else {
        native_drop_texture(texture)
        fail("GPU 图片纹理尺寸不匹配")
      }
    }
    self.images.set(id, texture)
    self.backdrop = None
  }
}

///|
fn[T] Renderer::upload_instances(
  self : Renderer,
  binding : Int32,
  stride : Int32,
  items : ArrayView[T],
  encode : (@encode.InstanceData, ArrayView[T]) -> Unit,
) -> Unit raise {
  self.upload(binding, stride, items.length(), out => encode(out, items))
}

///|
/// 上传 `count` 个 `stride` 字节的实例，由 `encode` 写进暂存区；没有实例时不上传。
fn Renderer::upload(
  self : Renderer,
  binding : Int32,
  stride : Int32,
  count : Int32,
  encode : (@encode.InstanceData) -> Unit,
) -> Unit raise {
  if count == 0 {
    return
  }
  let staging = self.staging
  staging.reset(count, stride)
  encode(staging)
  self.upload_staging(binding)
}

///|
fn Renderer::upload_staging(self : Renderer, binding : Int32) -> Unit raise {
  let staging = self.staging
  guard native_instances(self.ctx, binding, staging.data, staging.pos) else {
    fail("创建 GPU 管线或实例缓冲失败，绑定号 \{binding}")
  }
}

///|
/// 查询提交过的帧。GPU 执行失败、设备被移除时抛出错误，这时要释放渲染器重建。返回上一帧是不是
/// 已经结束，只有 Android 会返回 false：结束之前不能更换纹理、调整尺寸或复用录制区。`wait` 为真
/// 时等它们全部结束。
///
/// 窗口静止时也可能出错，渲染器随后调用 `waker.h` 登记的唤醒函数，宿主醒来后要查询一次。
pub fn Renderer::frame_ready(self : Renderer, wait~ : Bool) -> Bool raise {
  match native_frame_status(self.ctx, wait) {
    0U => true
    0xffffffffU => false
    status => {
      self.backdrop = None
      if status == 0xfffffffeU {
        raise AcquireFailed
      }
      raise PresentFailed(status)
    }
  }
}

///|
/// 写一行错误日志：iOS、macOS 是 NSLog，Android 是 logcat，鸿蒙是 hilog，Windows 是标准错误。
pub fn log(message : String) -> Unit {
  native_log(@utf8.encode(message + "\u0000"))
}

///|
// 首批图元完整覆盖视口时，直接用它清屏，省去整屏片元着色。裁剪边缘的
// 半透明像素、圆角、边框、渐变和变换仍走原管线。
fn root_fill(
  scene : @scene.Scene,
  width : UInt32,
  height : UInt32,
) -> @scene.Rgba? {
  let batches = scene.batches()
  guard !batches.is_empty() && batches[0].kind is Quad else { return None }
  let q = scene.quads()[0]
  guard q.background is Solid(color) &&
    color.a == 1.0 &&
    q.transform.is_identity() &&
    q.corner_radii == @scene.Corners::all(0.0) &&
    q.border_widths == @scene.Edges::all(0.0) &&
    q.content_mask.corner_radii == @scene.Corners::all(0.0) &&
    q.clip.corner_radii == @scene.Corners::all(0.0) else {
    return None
  }
  let b = q.bounds.intersect(q.content_mask.bounds).intersect(q.clip.bounds)
  if b.x <= 0.0 &&
    b.y <= 0.0 &&
    b.right() >= Float::from_uint(width) &&
    b.bottom() >= Float::from_uint(height) {
    Some(color)
  } else {
    None
  }
}

///|
// 圆弧与连续角都在距顶点约 0.293 倍半径处穿过对角线。保守地退半个
// 最大半径，并给抗锯齿留一个像素。局部遮罩和窗口裁剪也要各自退让。
fn solid_core(bounds : @scene.Bounds, radii : @scene.Corners) -> @scene.Bounds {
  let radius = radii.top_left
    .max(radii.top_right)
    .max(radii.bottom_left)
    .max(radii.bottom_right)
  bounds.dilate(-(radius * 0.5 + 1.0))
}

///|
fn shadow_cover(
  shadow : @scene.Shadow,
  quad : @scene.Quad,
  width : UInt32,
  height : UInt32,
) -> (Int32, Int32, Int32, Int32)? {
  guard quad.background is Solid(color) &&
    color.a == 1.0 &&
    quad.transform.is_identity() &&
    shadow.transform.is_identity() &&
    quad.border_widths == @scene.Edges::all(0.0) else {
    return None
  }
  let mask = quad.content_mask
  let clip = quad.clip
  let bounds = solid_core(quad.bounds, quad.corner_radii)
    .intersect(solid_core(mask.bounds, mask.corner_radii))
    .intersect(solid_core(clip.bounds, clip.corner_radii))
    .intersect(shadow.bounds)
  let left = bounds.x.max(0.0).ceil()
  let top = bounds.y.max(0.0).ceil()
  let right = bounds.right().min(Float::from_uint(width)).floor()
  let bottom = bounds.bottom().min(Float::from_uint(height)).floor()
  // 小面积遮挡省下的片元不足以抵消拆成四次绘制的成本。
  guard right > left &&
    bottom > top &&
    (right - left) * (bottom - top) >= 4096.0 else {
    return None
  }
  Some((left.to_int(), top.to_int(), right.to_int(), bottom.to_int()))
}

///|
fn premultiply(color : @scene.Rgba) -> @scene.Rgba {
  {
    r: color.r * color.a,
    g: color.g * color.a,
    b: color.b * color.a,
    a: color.a,
  }
}

///|
/// 在开始绘制之前准备好全部管线、实例和纹理，然后清屏、按场景顺序绘制并提交。
/// 取不到可绘制目标时抛出 `AcquireFailed`，呈现失败时抛出 `PresentFailed`。
/// Android 窗口可延迟到渲染线程提交，下一帧前用 `frame_ready` 接收结果。
pub fn Renderer::draw(
  self : Renderer,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  background : @scene.Rgba,
  defer_present~ : Bool = false,
) -> Unit raise {
  if self.width == 0U || self.height == 0U {
    return
  }
  // 图元按预乘透明度混合，底色也要预乘
  let background = if self.transparent {
    premultiply(background)
  } else {
    background
  }
  let ctx = self.ctx
  let prepared = if @host.ANDROID && defer_present {
    android_record(ctx)
  } else {
    native_prepare(ctx)
  }
  if !prepared {
    fail("准备 GPU 绘制失败")
  }
  self.upload_instances(
    1,
    @encode.QUAD_STRIDE,
    scene.quads(),
    @encode.encode_quads,
  )
  self.upload_instances(
    2,
    @encode.SHADOW_STRIDE,
    scene.shadows(),
    @encode.encode_shadows,
  )
  self.upload_instances(
    3,
    @encode.SPRITE_STRIDE,
    scene.sprites(),
    @encode.encode_sprites,
  )
  self.upload_instances(
    4,
    @encode.POLY_SPRITE_STRIDE,
    scene.polychrome_sprites(),
    @encode.encode_poly_sprites,
  )
  self.upload_instances(
    5,
    @encode.IMAGE_STRIDE,
    scene.images(),
    @encode.encode_images,
  )
  self.upload_instances(
    6,
    @encode.PATH_SPRITE_STRIDE,
    scene.path_sprites(),
    @encode.encode_path_sprites,
  )
  let gradients = self.gradients
  gradients.prepare(scene)
  let slots = gradients.quads
  self.upload(8, @encode.GRADIENT_STRIDE, slots.count(), out => {
    @encode.encode_gradient_quads(out, slots, scene.gradient_quads())
  })
  let slots = gradients.sprites
  self.upload(9, @encode.GRADIENT_STRIDE, slots.count(), out => {
    @encode.encode_gradient_sprites(out, slots, scene.gradient_sprites())
  })
  if self.paths.encode(self.staging, scene.paths()) > 0 {
    self.upload_staging(10)
  }
  let blur = self.blur
  if !(self.atlas is Some(prev) && physical_equal(prev, atlas)) {
    self.clear_textures()
    self.atlas = Some(atlas)
  }
  self.sync_pages(atlas, color=false)
  self.sync_pages(atlas, color=true)
  self.sync_images(scene, atlas)
  // Android 的不透明表面可以先呈现根纹理，再把不参与滤镜的前景直绘到窗口。
  // 缓存只在成功提交后生效，失败时根纹理可能已被部分覆盖。
  if !@host.ANDROID || background.a != 1.0 || scene.backdrops().is_empty() {
    self.backdrop = None
  } else if self.backdrop is None {
    self.backdrop = Some(BackdropCache::new(background))
  }
  errdefer {
    self.backdrop = None
  }
  let reuse = match self.backdrop {
    Some(cache) => cache.update(scene, background)
    None => false
  }
  // 命中时沿用上一帧的滤镜计划、第 7 个实例缓冲和根纹理，不能清掉根纹理。
  let fill = if @host.ANDROID && !reuse {
    root_fill(scene, self.width, self.height)
  } else {
    None
  }
  if !reuse {
    blur.prepare(scene, self.width, self.height)
    if blur.width == 0 {
      self.backdrop = None
    }
    let (work_width, work_height) = if self.backdrop is Some(cache) &&
      !scene.has_layers() {
      cache.prepare(blur, fill is Some(_))
    } else {
      (blur.width, blur.height)
    }
    if !blur.passes.is_empty() {
      self.upload_instances(
        7,
        @encode.BACKDROP_STRIDE,
        blur.passes[:],
        @encode.encode_backdrops,
      )
    }
    let clear = fill.unwrap_or(background)
    if @host.ANDROID {
      if self.backdrop is Some(cache) &&
        !scene.has_layers() &&
        !cache.damage.is_empty() &&
        cache.damage != blur.passes.last().unwrap().region {
        let d = cache.damage
        android_damage(
          ctx,
          d.x.to_int(),
          d.y.to_int(),
          d.width.to_int(),
          d.height.to_int(),
        )
      } else {
        android_damage(ctx, 0, 0, 0, 0)
      }
    }
    guard native_begin(
      ctx,
      clear.r,
      clear.g,
      clear.b,
      clear.a,
      work_width,
      work_height,
      blur.layers,
    ) else {
      raise AcquireFailed
    }
  }
  let retain = self.backdrop is Some(_)
  let none = native_null()
  fn present_root() {
    let i = blur.passes.length() - 1
    let p = blur.passes[i]
    native_filter(ctx, p.source, p.target, p.width, p.height, i, p.load())
  }

  let mut drawing = !reuse
  let mut previous_shadow = -1
  @encode.draw_batches(scene, (kind, start, count) => {
    // 只允许紧接着绘制的矩形遮挡上一批阴影。中间的滤镜可能需要读取阴影。
    if @host.ANDROID && defer_present && drawing {
      if previous_shadow >= 0 &&
        kind is Quad &&
        shadow_cover(
          scene.shadows()[previous_shadow],
          scene.quads()[start],
          self.width,
          self.height,
        )
        is Some((left, top, right, bottom)) {
        android_cover_shadow(ctx, left, top, right, bottom)
      }
      previous_shadow = if kind is Shadow { start } else { -1 }
    }
    // 命中时跳过此前所有图元和特效，最后一个特效之后只绘制前景。
    match kind {
      BeginLayer | EndLayer(_) | BackdropBlur => {
        if drawing {
          let mut j = start
          while j < start + count {
            let first = blur.offsets[j]
            let end = blur.offsets[j + 1]
            if @host.ANDROID &&
              first < end &&
              !scene.has_layers() &&
              self.backdrop is Some(cache) &&
              cache.samples[j].copy is Some(rect) {
              let n = if cache.samples[j].uniform {
                cache.copy_batch(blur, j, start + count)
              } else {
                1
              }
              android_glass(
                ctx,
                rect.x.to_int(),
                rect.y.to_int(),
                rect.width.to_int(),
                rect.height.to_int(),
                first,
                n,
              )
              j += n
            } else {
              for i in first..<end {
                let p = blur.passes[i]
                let dst = if p.target == 0 && blur.width == 0 {
                  -1
                } else {
                  p.target
                }
                native_filter(
                  ctx,
                  p.source,
                  dst,
                  p.width,
                  p.height,
                  i,
                  p.load(),
                )
              }
              j += 1
            }
          }
        }
        if retain && start + count == blur.offsets.length() - 1 {
          present_root()
          drawing = true
        }
      }
      _ if !drawing => ()
      Quad if start == 0 && fill is Some(_) =>
        if count > 1 {
          native_draw(ctx, 1, none, 1, count - 1)
        }
      Quad => native_draw(ctx, 1, none, start, count)
      Shadow => native_draw(ctx, 2, none, start, count)
      MonochromeSprite(page) =>
        native_draw(ctx, 3, self.pages[page].texture, start, count)
      PolychromeSprite(page) =>
        native_draw(ctx, 4, self.colors[page].texture, start, count)
      Image(id) =>
        if self.images.get(id) is Some(texture) {
          native_draw(ctx, 5, texture, start, count)
        }
      PathSprite(page) =>
        native_draw(ctx, 6, self.pages[page].texture, start, count)
      GradientQuad => {
        let (first, slots) = gradients.quads.range(start, count)
        native_draw(ctx, 8, none, first, slots)
      }
      GradientSprite(page) => {
        let (first, slots) = gradients.sprites.range(start, count)
        native_draw(ctx, 9, self.pages[page].texture, first, slots)
      }
      Path => {
        let (first, slots) = self.paths.range(start, count)
        if slots > 0 {
          native_draw(ctx, 10, none, first, slots)
        }
      }
    }
  })
  if blur.width > 0 && !retain {
    present_root()
  }
  let status = native_end(ctx)
  guard status == 0U else { raise PresentFailed(status) }
}
