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
extern "C" fn native_new(view : UInt64) -> Context = "gpui_native_new"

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
}

///|
/// Metal、D3D11 和 OpenGL ES 共享图元编码、图集和批次顺序。
/// 原生层管理设备及交换链，纹理由这里按图集身份和页版本管理。
/// 不依赖 wgpu 和任何窗口库，只需要平台的视图或窗口句柄。
struct Renderer {
  ctx : Context
  mut width : UInt32
  mut height : UInt32
  staging : @encode.InstanceData
  blur : @encode.BlurPlan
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
) -> Renderer raise {
  let ctx = native_new(handle)
  guard !context_is_null(ctx) else { fail("创建原生 GPU 渲染器失败") }
  let renderer : Renderer = {
    ctx,
    width: 0U,
    height: 0U,
    staging: @encode.InstanceData::new(0),
    blur: @encode.BlurPlan::new(),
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
pub fn Renderer::new(
  view : UInt64,
  width : UInt32,
  height : UInt32,
) -> Renderer raise {
  guard view != 0UL else {
    fail("原生 GPU 渲染器需要有效的视图句柄")
  }
  Renderer::create(view, width, height)
}

///|
/// 创建不依赖窗口的渲染器：画到可用 `Renderer::read_pixels` 读回的 RGBA8 纹理，
/// 供像素对照测试使用。
pub fn Renderer::offscreen(width : UInt32, height : UInt32) -> Renderer raise {
  Renderer::create(0UL, width, height)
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
      pages.push({ texture, version, })
    } else {
      self.backdrop = None
      native_drop_texture(pages[page].texture)
      pages[page] = { texture, version, }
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
  if items.is_empty() {
    return
  }
  let staging = self.staging
  staging.reset(items.length(), stride)
  encode(staging, items)
  guard native_instances(self.ctx, binding, staging.data, staging.pos) else {
    fail("创建 GPU 管线或实例缓冲失败，绑定号 \{binding}")
  }
}

///|
/// 在开始绘制之前准备好全部管线、实例和纹理，然后清屏、按场景顺序绘制并提交。
/// 取不到可绘制目标时抛出 `AcquireFailed`，呈现失败时抛出 `PresentFailed`。
pub fn Renderer::draw(
  self : Renderer,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  background : @scene.Rgba,
) -> Unit raise {
  if self.width == 0U || self.height == 0U {
    return
  }
  let ctx = self.ctx
  if !native_prepare(ctx) {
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
  // GLES 的上下文已由 native_prepare 绑定。命中时沿用上一帧的滤镜计划、
  // 第 7 个实例缓冲和根纹理，不能调用 native_begin 清掉根纹理。
  if !reuse {
    blur.prepare(scene, self.width, self.height)
    if blur.width == 0 {
      self.backdrop = None
    }
    if !blur.passes.is_empty() {
      self.upload_instances(
        7,
        @encode.BACKDROP_STRIDE,
        blur.passes[:],
        @encode.encode_backdrops,
      )
    }
    guard native_begin(
      ctx,
      background.r,
      background.g,
      background.b,
      background.a,
      blur.width,
      blur.height,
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
  @encode.draw_batches(scene, (kind, start, count) => {
    // 命中时跳过此前所有图元和特效，最后一个特效之后只绘制前景。
    match kind {
      BeginLayer | EndLayer(_) | BackdropBlur => {
        if drawing {
          for i in blur.offsets[start]..<blur.offsets[start + count] {
            let p = blur.passes[i]
            let dst = if p.target == 0 && blur.width == 0 {
              -1
            } else {
              p.target
            }
            native_filter(ctx, p.source, dst, p.width, p.height, i, p.load())
          }
        }
        if retain && start + count == blur.offsets.length() - 1 {
          present_root()
          drawing = true
        }
      }
      _ if !drawing => ()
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
    }
  })
  if blur.width > 0 && !retain {
    present_root()
  }
  let status = native_end(ctx)
  guard status == 0U else { raise PresentFailed(status) }
}
