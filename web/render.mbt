// 把一帧的 Scene 交给 JS 渲染器。图元编码、批次顺序和背景模糊的 pass 规划与原生后端
// 共用（`internal/gpu_encode`），这里只负责把结果送过边界：
//
// - 实例数据是 `shaders.mbt`（WGSL）里各个 struct 的布局，WebGPU 渲染器直接上传，
//   Canvas2D 渲染器按同一布局读出来画；
// - 图集页和图片按版本号增量同步；
// - 绘制命令就是 `draw_batches` 的批次序列。

///|
/// 实例数据的种类，和 `runtime/moonbow.js` 的 `KIND` 一致。
const KIND_QUAD : Int32 = 0

///|
const KIND_SHADOW : Int32 = 1

///|
const KIND_SPRITE : Int32 = 2

///|
const KIND_PATH_SPRITE : Int32 = 3

///|
const KIND_POLY_SPRITE : Int32 = 4

///|
const KIND_IMAGE : Int32 = 5

///|
/// 背景模糊的 GPU pass 实例（`BlurPass`）。
const KIND_BACKDROP : Int32 = 6

///|
/// 背景模糊图元的形状，只有 Canvas2D 渲染器用（它没有多 pass 的滤镜）。
const KIND_BACKDROP_SHAPE : Int32 = 7

///|
/// 多色标、径向和扫描渐变的矩形、精灵。`count` 是槽数，见 `@encode.GradientSlots`。
const KIND_GRADIENT_QUAD : Int32 = 8

///|
const KIND_GRADIENT_SPRITE : Int32 = 9

///|
/// 矢量路径。`count` 是槽数，见 `@encode.PathSlots`；Canvas2D 只收图元头，轮廓用
/// `js_gfx_path` 传，绘制时按第几条路径算。
const KIND_PATH : Int32 = 10

///|
const EFFECT_BEGIN_LAYER : Int32 = 0

///|
const EFFECT_END_LAYER : Int32 = 1

///|
const EFFECT_BACKDROP : Int32 = 2

///|
/// 渲染后端：1 是 WebGPU，2 是 Canvas2D。
const RENDERER_WEBGPU : Int32 = 1

///|
priv struct Gfx {
  renderer : Int32
  staging : @encode.InstanceData
  blur : @encode.BlurPlan
  gradients : @encode.GradientPlan
  paths : @encode.PathSlots
  /// 已经同步到 JS 的图集页版本
  mono_versions : Array[Int32]
  color_versions : Array[Int32]
  /// 已经上传的图片
  images : @hashset.HashSet[Int32]
}

///|
fn Gfx::new(renderer : Int32) -> Gfx {
  {
    renderer,
    staging: @encode.InstanceData::new(4),
    blur: @encode.BlurPlan::new(),
    gradients: @encode.GradientPlan::new(),
    paths: @encode.PathSlots::new(),
    mono_versions: [],
    color_versions: [],
    images: @hashset.HashSet([]),
  }
}

///|
/// 把 `staging` 里已编码的 `count` 个实例交给 JS。
fn Gfx::flush(self : Gfx, kind : Int32, count : Int32) -> Unit {
  js_gfx_instances(
    kind,
    count,
    @jsbridge.pack_floats(self.staging.data, self.staging.pos),
  )
}

///|
fn Gfx::sync_pages(self : Gfx, atlas : @scene.Atlas, color : Bool) -> Unit {
  let versions = if color { self.color_versions } else { self.mono_versions }
  let count = if color { atlas.color_page_count() } else { atlas.page_count() }
  for page in 0..<count {
    let current = if color {
      atlas.color_page_version(page)
    } else {
      atlas.page_version(page)
    }
    if page < versions.length() && versions[page] == current {
      continue
    }
    let (data, rows) = atlas.upload_pixels(page, color~)
    js_gfx_atlas_page(
      if color {
        1
      } else {
        0
      },
      page,
      atlas.page_size(),
      rows,
      @jsbridge.pack_bytes(data[:]),
    )
    if page < versions.length() {
      versions[page] = current
    } else {
      versions.push(current)
    }
  }
}

///|
/// 给新登记的图片上传全部 mip 层，释放已从图集移除的图片。
fn Gfx::sync_images(self : Gfx, atlas : @scene.Atlas) -> Unit {
  let live = atlas.image_ids()
  for id in live {
    if self.images.contains(id) {
      continue
    }
    guard atlas.image(id) is Some(image) else { continue }
    for level, pixels in image.levels {
      let (w, h) = @scene.mip_size(image.width, image.height, level)
      js_gfx_image_level(
        id,
        w,
        h,
        image.levels.length(),
        level,
        @jsbridge.pack_bytes(pixels[:]),
      )
    }
    self.images.insert(id)
  }
  if self.images.length() > live.length() {
    let alive = @hashset.HashSet::from_array(live)
    let removed = self.images.iter().filter(id => !alive.contains(id)).collect()
    for id in removed {
      js_gfx_image_remove(id)
      self.images.remove(id)
    }
  }
}

///|
/// 背景模糊图元的形状，每个 36 个浮点数（9 个 vec4）：外框、圆角、内容遮罩及其圆角、
/// (sigma, 不透明度)、变换的线性部分、平移、窗口坐标下的裁剪及其圆角。
fn Gfx::upload_backdrop_shapes(
  self : Gfx,
  backdrops : ArrayView[@scene.BackdropBlur],
) -> Unit {
  let staging = self.staging
  staging.reset(backdrops.length(), 144)
  for b in backdrops {
    let r = b.corner_radii
    let m = b.content_mask
    let t = b.transform
    @encode.write_vec4(
      staging,
      b.bounds.x,
      b.bounds.y,
      b.bounds.width,
      b.bounds.height,
    )
    @encode.write_vec4(
      staging,
      r.top_left,
      r.top_right,
      r.bottom_right,
      r.bottom_left,
    )
    @encode.write_vec4(
      staging,
      m.bounds.x,
      m.bounds.y,
      m.bounds.width,
      m.bounds.height,
    )
    let mr = m.corner_radii
    @encode.write_vec4(
      staging,
      mr.top_left,
      mr.top_right,
      mr.bottom_right,
      mr.bottom_left,
    )
    @encode.write_vec4(staging, b.sigma, b.opacity, 0.0, 0.0)
    @encode.write_vec4(staging, t.a, t.b, t.c, t.d)
    @encode.write_vec4(staging, t.tx, t.ty, 0.0, 0.0)
    @encode.write_vec4(
      staging,
      b.clip.bounds.x,
      b.clip.bounds.y,
      b.clip.bounds.width,
      b.clip.bounds.height,
    )
    let cr = b.clip.corner_radii
    @encode.write_vec4(
      staging,
      cr.top_left,
      cr.top_right,
      cr.bottom_right,
      cr.bottom_left,
    )
  }
  self.flush(KIND_BACKDROP_SHAPE, backdrops.length())
}

///|
fn Gfx::upload_paths(
  self : Gfx,
  paths : ArrayView[@scene.PathPrimitive],
) -> Unit {
  if paths.is_empty() {
    return
  }
  if self.renderer == RENDERER_WEBGPU {
    self.flush(KIND_PATH, self.paths.encode(self.staging, paths))
    return
  }
  self.flush(KIND_PATH, @encode.encode_path_headers(self.staging, paths))
  let mut head = 0
  for path in paths {
    let outline = path.mesh.outline
    let b = path.bounds()
    js_gfx_path(
      outline.data,
      head,
      outline.scale.to_double(),
      outline.stroke.unwrap_or(-1.0).to_double(),
      outline.cap,
      outline.join,
      b.x.to_double(),
      b.y.to_double(),
      b.width.to_double(),
      b.height.to_double(),
    )
    head += @scene.path_header_slots(path.background)
  }
}

///|
/// 编码并上传本帧的全部实例数据，随后规划背景模糊。
fn Gfx::upload(
  self : Gfx,
  scene : @scene.Scene,
  width : Int32,
  height : Int32,
) -> Unit {
  let staging = self.staging
  let quads = scene.quads()
  if !quads.is_empty() {
    staging.reset(quads.length(), @encode.QUAD_STRIDE)
    @encode.encode_quads(staging, quads)
    self.flush(KIND_QUAD, quads.length())
  }
  let shadows = scene.shadows()
  if !shadows.is_empty() {
    staging.reset(shadows.length(), @encode.SHADOW_STRIDE)
    @encode.encode_shadows(staging, shadows)
    self.flush(KIND_SHADOW, shadows.length())
  }
  let sprites = scene.sprites()
  if !sprites.is_empty() {
    staging.reset(sprites.length(), @encode.SPRITE_STRIDE)
    @encode.encode_sprites(staging, sprites)
    self.flush(KIND_SPRITE, sprites.length())
  }
  let path_sprites = scene.path_sprites()
  if !path_sprites.is_empty() {
    staging.reset(path_sprites.length(), @encode.PATH_SPRITE_STRIDE)
    @encode.encode_path_sprites(staging, path_sprites)
    self.flush(KIND_PATH_SPRITE, path_sprites.length())
  }
  let colors = scene.polychrome_sprites()
  if !colors.is_empty() {
    staging.reset(colors.length(), @encode.POLY_SPRITE_STRIDE)
    @encode.encode_poly_sprites(staging, colors)
    self.flush(KIND_POLY_SPRITE, colors.length())
  }
  let images = scene.images()
  if !images.is_empty() {
    staging.reset(images.length(), @encode.IMAGE_STRIDE)
    @encode.encode_images(staging, images)
    self.flush(KIND_IMAGE, images.length())
  }
  let gradients = self.gradients
  gradients.prepare(scene)
  let slots = gradients.quads.count()
  if slots > 0 {
    staging.reset(slots, @encode.GRADIENT_STRIDE)
    @encode.encode_gradient_quads(
      staging,
      gradients.quads,
      scene.gradient_quads(),
    )
    self.flush(KIND_GRADIENT_QUAD, slots)
  }
  let slots = gradients.sprites.count()
  if slots > 0 {
    staging.reset(slots, @encode.GRADIENT_STRIDE)
    @encode.encode_gradient_sprites(
      staging,
      gradients.sprites,
      scene.gradient_sprites(),
    )
    self.flush(KIND_GRADIENT_SPRITE, slots)
  }
  self.upload_paths(scene.paths())
  if self.renderer == RENDERER_WEBGPU {
    let blur = self.blur
    blur.prepare(
      scene,
      width.reinterpret_as_uint(),
      height.reinterpret_as_uint(),
    )
    let n = blur.passes.length()
    if n > 0 {
      staging.reset(n, @encode.BACKDROP_STRIDE)
      @encode.encode_backdrops(staging, blur.passes[:])
      self.flush(KIND_BACKDROP, n)
      let plan : FixedArray[Float] = FixedArray::make(n * 5, 0.0)
      for i, pass in blur.passes {
        plan[i * 5] = Float::from_int(pass.source)
        plan[i * 5 + 1] = Float::from_int(pass.target)
        plan[i * 5 + 2] = Float::from_int(pass.width)
        plan[i * 5 + 3] = Float::from_int(pass.height)
        plan[i * 5 + 4] = if pass.load() { 1.0 } else { 0.0 }
      }
      js_gfx_blur(
        blur.width,
        blur.height,
        blur.layers,
        n,
        @jsbridge.pack_floats(plan, n * 5),
      )
    }
  } else if scene.backdrops().length() > 0 {
    self.upload_backdrop_shapes(scene.backdrops())
  }
}

///|
/// 把一帧交给 JS 渲染器画出来。`width`、`height` 是设备像素。
fn Gfx::present(
  self : Gfx,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  width : Int32,
  height : Int32,
  background : @scene.Rgba,
) -> Unit {
  js_gfx_begin(
    width,
    height,
    background.r.to_double(),
    background.g.to_double(),
    background.b.to_double(),
    background.a.to_double(),
  )
  self.sync_pages(atlas, false)
  self.sync_pages(atlas, true)
  self.sync_images(atlas)
  self.upload(scene, width, height)
  let offsets = self.blur.offsets
  let gradients = self.gradients
  let mut backdrop = 0
  @encode.draw_batches(scene, (kind, start, count) => {
    match kind {
      Quad => js_gfx_draw(KIND_QUAD, 0, start, count)
      Shadow => js_gfx_draw(KIND_SHADOW, 0, start, count)
      MonochromeSprite(page) => js_gfx_draw(KIND_SPRITE, page, start, count)
      PathSprite(page) => js_gfx_draw(KIND_PATH_SPRITE, page, start, count)
      GradientQuad => {
        let (first, slots) = gradients.quads.range(start, count)
        js_gfx_draw(KIND_GRADIENT_QUAD, 0, first, slots)
      }
      GradientSprite(page) => {
        let (first, slots) = gradients.sprites.range(start, count)
        js_gfx_draw(KIND_GRADIENT_SPRITE, page, first, slots)
      }
      Path => {
        let (first, count) = if self.renderer == RENDERER_WEBGPU {
          self.paths.range(start, count)
        } else {
          (start, count)
        }
        if count > 0 {
          js_gfx_draw(KIND_PATH, 0, first, count)
        }
      }
      PolychromeSprite(page) =>
        js_gfx_draw(KIND_POLY_SPRITE, page, start, count)
      Image(id) => js_gfx_draw(KIND_IMAGE, id, start, count)
      BeginLayer | EndLayer(_) | BackdropBlur => {
        let (effect, opacity) = match kind {
          BeginLayer => (EFFECT_BEGIN_LAYER, 0.0)
          EndLayer(opacity) => (EFFECT_END_LAYER, opacity.to_double())
          _ => (EFFECT_BACKDROP, 0.0)
        }
        // GPU 后端按这批效果对应的滤镜 pass 切换渲染目标；Canvas2D 后端用不到。
        let (from, to) = if self.renderer == RENDERER_WEBGPU {
          (offsets[start], offsets[start + count])
        } else {
          (0, 0)
        }
        if effect == EFFECT_BACKDROP {
          js_gfx_effect(effect, backdrop, count, from, to, opacity)
          backdrop += count
        } else {
          js_gfx_effect(effect, start, count, from, to, opacity)
        }
      }
    }
  })
  js_gfx_end()
}
