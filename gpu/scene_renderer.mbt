///|
/// 同 wgpu_mbt/c 的 queue_write_buffer。WebGPU 在调用返回前复制数据，
/// 之后可以立即复用数组。offset 和 size 均以字节为单位。
#borrow(data)
extern "C" fn queue_write_floats(
  queue : @wgpu_c.WGPUQueue,
  buffer : @wgpu_c.WGPUBuffer,
  offset : UInt64,
  data : FixedArray[Float],
  size : UInt64,
) -> Unit = "wgpuQueueWriteBuffer"

///|
/// 把暂存区里已编码的部分写入 `buffer` 开头。
fn write_instances(
  queue : @wgpu.Queue,
  buffer : @wgpu.Buffer,
  data : @encode.InstanceData,
) -> Unit {
  queue_write_floats(
    queue.raw_handle(),
    buffer.raw_handle(),
    0UL,
    data.data,
    data.pos.to_uint64() * 4UL,
  )
}

///|
/// 某一类图元的实例数据：一块 storage buffer 和引用它的绑定组。
/// 容量不够时按 2 倍扩容并重建绑定组。
priv struct InstanceBuffer {
  pipeline : @wgpu.RenderPipeline
  mut texture_layout : @wgpu.BindGroupLayout?
  layout : @wgpu.BindGroupLayout
  binding : UInt32
  stride : Int32
  mut capacity : Int32
  mut buffer : @wgpu.Buffer
  mut bind_group : @wgpu.BindGroup
}

///|
const INITIAL_INSTANCE_CAPACITY : Int32 = 16

///|
fn create_instance_storage(
  device : @wgpu.Device,
  globals : @wgpu.Buffer,
  layout : @wgpu.BindGroupLayout,
  binding : UInt32,
  size : Int32,
) -> (@wgpu.Buffer, @wgpu.BindGroup) {
  let buffer = device.create_buffer(
    size=size.to_uint64(),
    usage=@wgpu.BufferUsage::from_u64(
      @wgpu.BUFFER_USAGE_STORAGE | @wgpu.BUFFER_USAGE_COPY_DST,
    ),
  )
  let builder = @wgpu.BindGroupBuilder::new(max_entries=2UL)
  builder.add_buffer(0U, globals) |> ignore
  builder.add_buffer(binding, buffer) |> ignore
  (buffer, builder.finish(device, layout))
}

///|
fn SceneRenderer::prepare(
  self : SceneRenderer,
  existing : InstanceBuffer?,
  name : String,
  binding : UInt32,
  stride : Int32,
  count : Int32,
) -> InstanceBuffer raise {
  if existing is Some(instances) {
    return instances
  }
  let pipeline = create_pipeline(
    self.device,
    self.shader,
    self.format,
    "vs_" + name,
    "fs_" + name,
  )
  let layout = pipeline.get_bind_group_layout(0U)
  let mut capacity = INITIAL_INSTANCE_CAPACITY
  while capacity < count {
    capacity *= 2
  }
  let (buffer, bind_group) = create_instance_storage(
    self.device,
    self.globals,
    layout,
    binding,
    capacity * stride,
  )
  {
    pipeline,
    texture_layout: None,
    layout,
    binding,
    stride,
    capacity,
    buffer,
    bind_group,
  }
}

///|
fn InstanceBuffer::texture_layout(
  self : InstanceBuffer,
) -> @wgpu.BindGroupLayout {
  if self.texture_layout is Some(layout) {
    return layout
  }
  let layout = self.pipeline.get_bind_group_layout(1U)
  self.texture_layout = Some(layout)
  layout
}

///|
/// 上传 `count` 个实例的数据，必要时扩容。
fn InstanceBuffer::upload(
  self : InstanceBuffer,
  device : @wgpu.Device,
  queue : @wgpu.Queue,
  globals : @wgpu.Buffer,
  data : @encode.InstanceData,
  count : Int32,
) -> Unit {
  if count > self.capacity {
    let mut capacity = self.capacity
    while capacity < count {
      capacity = capacity * 2
    }
    self.bind_group.release()
    self.buffer.release()
    let (buffer, bind_group) = create_instance_storage(
      device,
      globals,
      self.layout,
      self.binding,
      capacity * self.stride,
    )
    self.capacity = capacity
    self.buffer = buffer
    self.bind_group = bind_group
  }
  write_instances(queue, self.buffer, data)
}

///|
fn InstanceBuffer::release(self : InstanceBuffer) -> Unit {
  self.bind_group.release()
  self.buffer.release()
  self.layout.release()
  if self.texture_layout is Some(layout) {
    layout.release()
  }
  self.pipeline.release()
}

///|
fn create_pipeline(
  device : @wgpu.Device,
  shader : @wgpu.ShaderModule,
  format : @wgpu.TextureFormat,
  vs_entry : String,
  fs_entry : String,
) -> @wgpu.RenderPipeline raise {
  let builder = @wgpu.RenderPipelineDescBuilder::new(shader)
  defer builder.free()
  builder.set_entry_points(vs_entry, fs_entry)
  builder.set_color_target_format(format)
  builder.enable_alpha_blend()
  builder.set_topology_u32(@wgpu.PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP)
  builder.create_pipeline(device)
}

///|
/// 图集一页在 GPU 上的副本。`version` 落后于图集时整页重新上传。
///
/// 管线用自动布局，绑定组只能配创建它的那条管线的布局，所以单通道页给每条用到它的
/// 管线（单色精灵、路径精灵、渐变精灵）各留一个绑定组，指向同一张纹理。
priv struct AtlasTexture {
  texture : @wgpu.Texture
  view : @wgpu.TextureView
  height : UInt32
  bind_groups : FixedArray[@wgpu.BindGroup?]
  mut version : Int32
}

///|
/// `AtlasTexture::bind_groups` 里各条管线的位置。彩色页只有一条管线用，在第一个。
const SPRITE_GROUP : Int32 = 0

///|
const PATH_SPRITE_GROUP : Int32 = 1

///|
const GRADIENT_SPRITE_GROUP : Int32 = 2

///|
fn AtlasTexture::release(self : AtlasTexture) -> Unit {
  for group in self.bind_groups {
    if group is Some(group) {
      group.release()
    }
  }
  self.view.release()
  self.texture.release()
}

///|
fn AtlasTexture::binding(
  self : AtlasTexture,
  device : @wgpu.Device,
  instances : InstanceBuffer,
  pipeline~ : Int32 = SPRITE_GROUP,
) -> @wgpu.BindGroup {
  if self.bind_groups[pipeline] is Some(group) {
    return group
  }
  let builder = @wgpu.BindGroupBuilder::new(max_entries=1UL)
  builder.add_texture_view(0U, self.view) |> ignore
  let group = builder.finish(device, instances.texture_layout())
  self.bind_groups[pipeline] = Some(group)
  group
}

///|
/// 一张图片在 GPU 上的纹理（带全部 mip 层）和绑定组。
priv struct ImageTexture {
  texture : @wgpu.Texture
  view : @wgpu.TextureView
  bind_group : @wgpu.BindGroup
}

///|
fn ImageTexture::release(self : ImageTexture) -> Unit {
  self.bind_group.release()
  self.view.release()
  self.texture.release()
}

///|
/// 把 Scene 画到任意颜色目标上：管线、全局参数、各类图元的实例缓冲和图集纹理。
/// 窗口渲染和离屏渲染共用。
priv struct SceneRenderer {
  device : @wgpu.Device
  queue : @wgpu.Queue
  /// 全局参数 uniform：视口尺寸（设备像素）。
  globals : @wgpu.Buffer
  shader : @wgpu.ShaderModule
  format : @wgpu.TextureFormat
  // 图元第一次出现时才创建对应的管线、布局和实例缓冲。
  mut quads : InstanceBuffer?
  mut gradient_quads : InstanceBuffer?
  mut shadows : InstanceBuffer?
  mut backdrops : InstanceBuffer?
  blur : @encode.BlurPlan
  gradients : @encode.GradientPlan
  targets : Array[ImageTexture]
  layers : Array[ImageTexture]
  mut width : UInt32
  mut height : UInt32
  mut work_width : Int32
  mut work_height : Int32
  mut sprites : InstanceBuffer?
  mut path_sprites : InstanceBuffer?
  mut gradient_sprites : InstanceBuffer?
  mut paths : InstanceBuffer?
  path_slots : @encode.PathSlots
  mut poly_sprites : InstanceBuffer?
  mut images : InstanceBuffer?
  atlas_textures : Array[AtlasTexture]
  color_atlas_textures : Array[AtlasTexture]
  /// 三线性过滤、边缘钳制的采样器，所有图片共用
  mut image_sampler : @wgpu.Sampler?
  /// 按图集里的图片编号；图集移除图片后在下一次同步时释放
  image_textures : @hashmap.HashMap[Int32, ImageTexture]
  /// 编码实例数据的暂存区，跨帧复用。
  staging : @encode.InstanceData
}

///|
/// `format` 必须是非 sRGB 格式：颜色按 sRGB 编码值直接写入和混合。
fn SceneRenderer::new(
  device : @wgpu.Device,
  format : @wgpu.TextureFormat,
) -> SceneRenderer {
  let shader = device.create_shader_module_wgsl(shaders_wgsl)
  let globals = device.create_buffer(
    size=16UL,
    usage=@wgpu.BufferUsage::from_u64(
      @wgpu.BUFFER_USAGE_UNIFORM | @wgpu.BUFFER_USAGE_COPY_DST,
    ),
  )
  {
    device,
    queue: device.queue(),
    globals,
    shader,
    format,
    quads: None,
    gradient_quads: None,
    shadows: None,
    backdrops: None,
    blur: @encode.BlurPlan::new(),
    gradients: @encode.GradientPlan::new(),
    targets: [],
    layers: [],
    width: 0U,
    height: 0U,
    work_width: 0,
    work_height: 0,
    sprites: None,
    path_sprites: None,
    gradient_sprites: None,
    paths: None,
    path_slots: @encode.PathSlots::new(),
    poly_sprites: None,
    images: None,
    atlas_textures: [],
    color_atlas_textures: [],
    image_sampler: None,
    image_textures: @hashmap.HashMap([]),
    staging: @encode.InstanceData::new(4),
  }
}

///|
/// 更新视口尺寸（设备像素）。
fn SceneRenderer::set_viewport(
  self : SceneRenderer,
  width : UInt32,
  height : UInt32,
) -> Unit {
  if self.width != width || self.height != height {
    self.release_targets()
    self.width = width
    self.height = height
  }
  let staging = self.staging
  staging.reset(1, 16)
  @encode.write_vec4(
    staging,
    Float::from_uint(width),
    Float::from_uint(height),
    0.0,
    0.0,
  )
  write_instances(self.queue, self.globals, staging)
}

///|
/// 为图集新增的页创建纹理，并重新上传内容变化过的页；单通道页和彩色页分开。
fn SceneRenderer::sync_atlas(
  self : SceneRenderer,
  atlas : @scene.Atlas,
) -> Unit {
  self.sync_pages(
    self.atlas_textures,
    atlas.page_size(),
    atlas.page_count(),
    page => atlas.page_version(page),
    page => atlas.upload_pixels(page, color=false),
    @wgpu.TEXTURE_FORMAT_R8_UNORM,
    1U,
  )
  self.sync_pages(
    self.color_atlas_textures,
    atlas.page_size(),
    atlas.color_page_count(),
    page => atlas.color_page_version(page),
    page => atlas.upload_pixels(page, color=true),
    @wgpu.TEXTURE_FORMAT_RGBA8_UNORM,
    4U,
  )
}

///|
fn SceneRenderer::sync_pages(
  self : SceneRenderer,
  textures : Array[AtlasTexture],
  page_size : Int32,
  page_count : Int32,
  version : (Int32) -> Int32,
  pixels : (Int32) -> (Bytes, Int32),
  format : UInt32,
  bytes_per_pixel : UInt32,
) -> Unit {
  let size = page_size.reinterpret_as_uint()
  for page in 0..<page_count {
    let current = version(page)
    if page < textures.length() && textures[page].version == current {
      continue
    }
    let (data, rows) = pixels(page)
    let height = rows.reinterpret_as_uint()
    if page == textures.length() || textures[page].height != height {
      let texture = self.device.create_texture_u32(
        size,
        height,
        1U,
        @wgpu.TextureUsage::from_u64(
          @wgpu.TEXTURE_USAGE_TEXTURE_BINDING | @wgpu.TEXTURE_USAGE_COPY_DST,
        ),
        @wgpu.TextureDimension::from_u32(@wgpu.TEXTURE_DIMENSION_2D),
        @wgpu.TextureFormat::from_u32(format),
      )
      let view = texture.create_view()
      let gpu : AtlasTexture = {
        texture,
        view,
        height,
        bind_groups: FixedArray::make(GRADIENT_SPRITE_GROUP + 1, None),
        version: current,
      }
      if page == textures.length() {
        textures.push(gpu)
      } else {
        textures[page].release()
        textures[page] = gpu
      }
    }
    let gpu = textures[page]
    self.queue.write_texture_2d_bytes_per_pixel(
      gpu.texture,
      size,
      height,
      bytes_per_pixel,
      data,
    )
    gpu.version = current
  }
}

///|
/// 给图集里新登记的图片建纹理并上传全部 mip 层，释放已从图集移除的图片的纹理。
fn SceneRenderer::sync_images(
  self : SceneRenderer,
  atlas : @scene.Atlas,
) -> Unit {
  let live = atlas.image_ids()
  for id in live {
    if self.image_textures.contains(id) {
      continue
    }
    guard atlas.image(id) is Some(image) else { continue }
    let texture = self.device.create_texture_u32(
      image.width.reinterpret_as_uint(),
      image.height.reinterpret_as_uint(),
      1U,
      @wgpu.TextureUsage::from_u64(
        @wgpu.TEXTURE_USAGE_TEXTURE_BINDING | @wgpu.TEXTURE_USAGE_COPY_DST,
      ),
      @wgpu.TextureDimension::from_u32(@wgpu.TEXTURE_DIMENSION_2D),
      @wgpu.TextureFormat::from_u32(@wgpu.TEXTURE_FORMAT_RGBA8_UNORM),
      mip_level_count=image.levels.length().reinterpret_as_uint(),
    )
    for level, pixels in image.levels {
      let (w, h) = @scene.mip_size(image.width, image.height, level)
      self.queue.write_texture_2d_bytes_per_pixel_mip_layer(
        texture,
        level.reinterpret_as_uint(),
        0U,
        w.reinterpret_as_uint(),
        h.reinterpret_as_uint(),
        4U,
        pixels,
      )
    }
    let view = texture.create_view()
    let sampler = self.sampler()
    let builder = @wgpu.BindGroupBuilder::new(max_entries=2UL)
    builder.add_texture_view(0U, view) |> ignore
    builder.add_sampler(1U, sampler) |> ignore
    let bind_group = builder.finish(
      self.device,
      self.images.unwrap().texture_layout(),
    )
    self.image_textures.set(id, { texture, view, bind_group, })
  }
  if self.image_textures.length() > live.length() {
    let removed = self.image_textures
      .keys()
      .filter(id => atlas.image(id) is None)
      .to_array()
    for id in removed {
      if self.image_textures.get(id) is Some(texture) {
        texture.release()
      }
      self.image_textures.remove(id)
    }
  }
}

///|
fn SceneRenderer::sampler(self : SceneRenderer) -> @wgpu.Sampler {
  if self.image_sampler is Some(sampler) {
    return sampler
  }
  let sampler = self.device.create_sampler_linear_clamp()
  self.image_sampler = Some(sampler)
  sampler
}

///|
fn SceneRenderer::release_targets(self : SceneRenderer) -> Unit {
  for texture in self.targets {
    texture.release()
  }
  self.targets.clear()
  for texture in self.layers {
    texture.release()
  }
  self.layers.clear()
}

///|
/// 交换链只保证支持渲染附件。有模糊时才将帧画进可采样纹理。
fn SceneRenderer::prepare_blur(
  self : SceneRenderer,
  scene : @scene.Scene,
) -> Unit raise {
  let blur = self.blur
  blur.prepare(scene, self.width, self.height)
  let n = blur.passes.length()
  guard n > 0 else { return }
  let buf = self.prepare(
    self.backdrops,
    "backdrop",
    7U,
    @encode.BACKDROP_STRIDE,
    n,
  )
  self.backdrops = Some(buf)
  self.staging.reset(n, buf.stride)
  @encode.encode_backdrops(self.staging, blur.passes[:])
  buf.upload(self.device, self.queue, self.globals, self.staging, n)
  while self.layers.length() < blur.layers {
    self.layers.push(self.new_target(buf, self.width, self.height))
  }
  if blur.width == 0 {
    return
  }
  if self.targets.is_empty() {
    self.targets.push(self.new_target(buf, self.width, self.height))
  } else if self.work_width >= blur.width && self.work_height >= blur.height {
    return
  } else {
    // 扩大模糊工作区时，保留分辨率未变的根纹理和图层。
    self.targets.pop().unwrap().release()
    self.targets.pop().unwrap().release()
  }
  self.work_width = blur.width
  self.work_height = blur.height
  for _ in 0..<2 {
    self.targets.push(
      self.new_target(
        buf,
        blur.width.reinterpret_as_uint(),
        blur.height.reinterpret_as_uint(),
      ),
    )
  }
}

///|
fn SceneRenderer::new_target(
  self : SceneRenderer,
  buf : InstanceBuffer,
  width : UInt32,
  height : UInt32,
) -> ImageTexture {
  let texture = self.device.create_texture_u32(
    width,
    height,
    1U,
    @wgpu.TextureUsage::from_u64(
      @wgpu.TEXTURE_USAGE_TEXTURE_BINDING |
      @wgpu.TEXTURE_USAGE_RENDER_ATTACHMENT,
    ),
    @wgpu.TextureDimension::from_u32(@wgpu.TEXTURE_DIMENSION_2D),
    self.format,
  )
  let view = texture.create_view()
  let builder = @wgpu.BindGroupBuilder::new(max_entries=2UL)
  builder.add_texture_view(0U, view) |> ignore
  builder.add_sampler(1U, self.sampler()) |> ignore
  let bind_group = builder.finish(self.device, buf.texture_layout())
  { texture, view, bind_group, }
}

///|
fn SceneRenderer::attachment(
  self : SceneRenderer,
  index : Int32,
) -> ImageTexture {
  if index >= 3 {
    self.layers[index - 3]
  } else {
    self.targets[index]
  }
}

///|
/// 创建本帧要用的管线，再编码实例数据。窗口在申请交换链纹理前完成这一步，
/// 管线创建失败时不占用 drawable，也不会留下未结束的 render pass。
fn SceneRenderer::upload(
  self : SceneRenderer,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
) -> Unit raise {
  let staging = self.staging
  let quads = scene.quads()
  if !quads.is_empty() {
    let buf = self.prepare(
      self.quads,
      "quad",
      1U,
      @encode.QUAD_STRIDE,
      quads.length(),
    )
    self.quads = Some(buf)
    staging.reset(quads.length(), buf.stride)
    @encode.encode_quads(staging, quads)
    buf.upload(self.device, self.queue, self.globals, staging, quads.length())
  }
  let shadows = scene.shadows()
  if !shadows.is_empty() {
    let buf = self.prepare(
      self.shadows,
      "shadow",
      2U,
      @encode.SHADOW_STRIDE,
      shadows.length(),
    )
    self.shadows = Some(buf)
    staging.reset(shadows.length(), buf.stride)
    @encode.encode_shadows(staging, shadows)
    buf.upload(self.device, self.queue, self.globals, staging, shadows.length())
  }
  let sprites = scene.sprites()
  if !sprites.is_empty() {
    let buf = self.prepare(
      self.sprites,
      "sprite",
      3U,
      @encode.SPRITE_STRIDE,
      sprites.length(),
    )
    self.sprites = Some(buf)
    staging.reset(sprites.length(), buf.stride)
    @encode.encode_sprites(staging, sprites)
    buf.upload(self.device, self.queue, self.globals, staging, sprites.length())
  }
  let paths = scene.path_sprites()
  if !paths.is_empty() {
    let buf = self.prepare(
      self.path_sprites,
      "path_sprite",
      6U,
      @encode.PATH_SPRITE_STRIDE,
      paths.length(),
    )
    self.path_sprites = Some(buf)
    staging.reset(paths.length(), buf.stride)
    @encode.encode_path_sprites(staging, paths)
    buf.upload(self.device, self.queue, self.globals, staging, paths.length())
  }
  let colors = scene.polychrome_sprites()
  if !colors.is_empty() {
    let buf = self.prepare(
      self.poly_sprites,
      "poly_sprite",
      4U,
      @encode.POLY_SPRITE_STRIDE,
      colors.length(),
    )
    self.poly_sprites = Some(buf)
    staging.reset(colors.length(), buf.stride)
    @encode.encode_poly_sprites(staging, colors)
    buf.upload(self.device, self.queue, self.globals, staging, colors.length())
  }
  let images = scene.images()
  if !images.is_empty() {
    let buf = self.prepare(
      self.images,
      "image",
      5U,
      @encode.IMAGE_STRIDE,
      images.length(),
    )
    self.images = Some(buf)
    staging.reset(images.length(), buf.stride)
    @encode.encode_images(staging, images)
    buf.upload(self.device, self.queue, self.globals, staging, images.length())
  }
  let gradients = self.gradients
  gradients.prepare(scene)
  let slots = gradients.quads.count()
  if slots > 0 {
    let buf = self.prepare(
      self.gradient_quads,
      "gradient_quad",
      8U,
      @encode.GRADIENT_STRIDE,
      slots,
    )
    self.gradient_quads = Some(buf)
    staging.reset(slots, buf.stride)
    @encode.encode_gradient_quads(
      staging,
      gradients.quads,
      scene.gradient_quads(),
    )
    buf.upload(self.device, self.queue, self.globals, staging, slots)
  }
  let slots = gradients.sprites.count()
  if slots > 0 {
    let buf = self.prepare(
      self.gradient_sprites,
      "gradient_sprite",
      9U,
      @encode.GRADIENT_STRIDE,
      slots,
    )
    self.gradient_sprites = Some(buf)
    staging.reset(slots, buf.stride)
    @encode.encode_gradient_sprites(
      staging,
      gradients.sprites,
      scene.gradient_sprites(),
    )
    buf.upload(self.device, self.queue, self.globals, staging, slots)
  }
  let slots = self.path_slots.encode(staging, scene.paths())
  if slots > 0 {
    let buf = self.prepare(self.paths, "path", 10U, @encode.PATH_STRIDE, slots)
    self.paths = Some(buf)
    buf.upload(self.device, self.queue, self.globals, staging, slots)
  }
  self.prepare_blur(scene)
  self.sync_atlas(atlas)
  if !images.is_empty() || self.image_textures.length() > 0 {
    self.sync_images(atlas)
  }
}

///|
fn InstanceBuffer::bind(self : InstanceBuffer, pass : @wgpu.RenderPass) -> Unit {
  pass.set_pipeline(self.pipeline)
  pass.set_bind_group0(self.bind_group)
}

///|
let no_dynamic_offsets : Array[UInt32] = []

///|
fn SceneRenderer::filter_pass(
  self : SceneRenderer,
  encoder : @wgpu.CommandEncoder,
  target : @wgpu.TextureView,
  index : Int32,
) -> @wgpu.RenderPass {
  let p = self.blur.passes[index]
  let dest = if p.target < 0 || (p.target == 0 && self.blur.width == 0) {
    target
  } else {
    self.attachment(p.target).view
  }
  let pass = if p.load() {
    encoder.begin_render_pass_color_load(dest)
  } else {
    encoder.begin_render_pass_color_clear(dest, 0.0, 0.0, 0.0, 0.0)
  }
  pass.set_viewport(
    0.0,
    0.0,
    Float::from_int(p.width),
    Float::from_int(p.height),
    0.0,
    1.0,
  )
  if p.source < 0 {
    return pass
  }
  self.backdrops.unwrap().bind(pass)
  pass.set_bind_group(
    1U,
    self.attachment(p.source).bind_group,
    no_dynamic_offsets,
  )
  draw_instances(pass, index, 1)
  pass
}

///|
fn SceneRenderer::encode(
  self : SceneRenderer,
  encoder : @wgpu.CommandEncoder,
  target : @wgpu.TextureView,
  scene : @scene.Scene,
  background : @scene.Rgba,
) -> Unit {
  let blur = self.blur
  let active = blur.width > 0
  let mut pass = encoder.begin_render_pass_color_clear(
    if active {
      self.targets[0].view
    } else {
      target
    },
    background.r,
    background.g,
    background.b,
    background.a,
  )
  @encode.draw_batches(scene, (kind, start, count) => {
    match kind {
      Quad => self.quads.unwrap().bind(pass)
      Shadow => self.shadows.unwrap().bind(pass)
      BeginLayer | EndLayer(_) | BackdropBlur => {
        for i in blur.offsets[start]..<blur.offsets[start + count] {
          pass.end()
          pass.release()
          pass = self.filter_pass(encoder, target, i)
        }
        return
      }
      MonochromeSprite(page) => self.bind_sprite(pass, page)
      PathSprite(page) => {
        let buf = self.path_sprites.unwrap()
        buf.bind(pass)
        pass.set_bind_group(
          1U,
          self.atlas_textures[page].binding(
            self.device,
            buf,
            pipeline=PATH_SPRITE_GROUP,
          ),
          no_dynamic_offsets,
        )
      }
      GradientQuad => {
        self.gradient_quads.unwrap().bind(pass)
        let (first, slots) = self.gradients.quads.range(start, count)
        draw_instances(pass, first, slots)
        return
      }
      GradientSprite(page) => {
        let buf = self.gradient_sprites.unwrap()
        buf.bind(pass)
        pass.set_bind_group(
          1U,
          self.atlas_textures[page].binding(
            self.device,
            buf,
            pipeline=GRADIENT_SPRITE_GROUP,
          ),
          no_dynamic_offsets,
        )
        let (first, slots) = self.gradients.sprites.range(start, count)
        draw_instances(pass, first, slots)
        return
      }
      Path => {
        let (first, slots) = self.path_slots.range(start, count)
        if slots > 0 {
          self.paths.unwrap().bind(pass)
          draw_instances(pass, first, slots)
        }
        return
      }
      PolychromeSprite(page) => {
        let buf = self.poly_sprites.unwrap()
        buf.bind(pass)
        pass.set_bind_group(
          1U,
          self.color_atlas_textures[page].binding(self.device, buf),
          no_dynamic_offsets,
        )
      }
      Image(id) => {
        guard self.image_textures.get(id) is Some(texture) else { return }
        self.images.unwrap().bind(pass)
        pass.set_bind_group(1U, texture.bind_group, no_dynamic_offsets)
      }
    }
    draw_instances(pass, start, count)
  })
  pass.end()
  pass.release()
  if active {
    let present = self.filter_pass(encoder, target, blur.passes.length() - 1)
    present.end()
    present.release()
  }
}

///|
fn SceneRenderer::bind_sprite(
  self : SceneRenderer,
  pass : @wgpu.RenderPass,
  page : Int32,
) -> Unit {
  let buf = self.sprites.unwrap()
  buf.bind(pass)
  pass.set_bind_group(
    1U,
    self.atlas_textures[page].binding(self.device, buf),
    no_dynamic_offsets,
  )
}

///|
fn draw_instances(
  pass : @wgpu.RenderPass,
  start : Int32,
  count : Int32,
) -> Unit {
  pass.draw(4U, count.reinterpret_as_uint(), 0U, start.reinterpret_as_uint())
}

///|
fn SceneRenderer::release(self : SceneRenderer) -> Unit {
  self.release_targets()
  for texture in self.atlas_textures {
    texture.release()
  }
  for texture in self.color_atlas_textures {
    texture.release()
  }
  for texture in self.image_textures.values() {
    texture.release()
  }
  if self.image_sampler is Some(sampler) {
    sampler.release()
  }
  for
    buf in [
      self.quads,
      self.shadows,
      self.backdrops,
      self.sprites,
      self.path_sprites,
      self.gradient_quads,
      self.gradient_sprites,
      self.paths,
      self.poly_sprites,
      self.images,
    ] {
    if buf is Some(buf) {
      buf.release()
    }
  }
  self.shader.release()
  self.globals.release()
  self.queue.release()
}
