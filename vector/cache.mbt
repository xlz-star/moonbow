// 矢量图形的缓存。路径按方格分好线段（`cells.mbt`），由着色器算覆盖率；线段太密、放不进
// 实例缓冲的路径用 moon_zeno 画成覆盖率遮罩。SVG 用 Milky2018/svg 渲染后取 alpha 通道。
// 遮罩放进图集的单通道页，按单色精灵绘制（颜色在绘制时着色），和文字共用一条 GPU 管线。
// 放不进一页的遮罩切成小块，各画一个精灵。

///|
/// 光栅化结果。没有可见像素时 `tiles` 为空。
priv struct Raster {
  tiles : Array[RasterTile]
}

///|
/// 遮罩的一块：图集位置，以及左上角相对绘制原点的偏移（设备像素）。
priv struct RasterTile {
  tile : @scene.AtlasTile
  /// 放进图集时那一页的编号，见 `@scene.Atlas::use_tile`
  page_id : Int32
  left : Int32
  top : Int32
}

///|
let empty_raster : Raster = { tiles: [], }

///|
#derive(Eq, Hash)
priv struct PathKey {
  data : String
  style : PathStyle
  scale : UInt32
  detail : Detail
}

///|
priv struct CachedPath {
  /// 没有可见的部分时是 `None`
  mesh : @scene.PathMesh?
  /// 路径几何的精确包围盒（逻辑像素），第一次画渐变时才算
  mut geometry : @scene.Bounds?
  /// 上一次用到是第几帧，见 `@scene.Atlas::frame`
  mut used : Int32
}

///|
/// 路径遮罩的键。原点的小数部分按 1/4 像素分档，档位不同光栅化结果不同。
#derive(Eq, Hash)
priv struct MaskKey {
  data : String
  style : PathStyle
  scale : UInt32
  x_bin : Int32
  y_bin : Int32
}

///|
#derive(Eq, Hash)
priv struct SvgKey {
  source : String
  width : Int32
  height : Int32
}

///|
/// 矢量图形的缓存。缓存的图块属于某一个图集，一个图集配一个缓存。
///
/// 不再显示的路径会清掉，每帧形状都不同的路径（动画中的图表等）不会让缓存一直变大。
/// 路径遮罩和大的 SVG 放在图集可回收的页里；图标大小的 SVG 和字形放在一起，能和文字合成
/// 一批，但不回收，见 `ICON_SIZE`。
struct VectorCache {
  builder : CellBuilder
  paths : @hashmap.HashMap[PathKey, CachedPath]
  /// 缓存的路径大约占多少个浮点数，到 `prune_paths_at` 时清掉不再显示的
  mut path_floats : Int32
  mut prune_paths_at : Int32
  masks : @hashmap.HashMap[MaskKey, Raster]
  svgs : @hashmap.HashMap[SvgKey, Raster]
  /// 登记到这么多时清掉图块已经不在的
  mut prune_masks_at : Int32
  mut prune_svgs_at : Int32
}

///|
/// 宽高都不超过它（设备像素）的 SVG 算图标。
const ICON_SIZE : Int32 = 128

///|
const PRUNE_FLOOR : Int32 = 256

///|
/// 缓存的路径少于这么多个浮点数（4 MB）时不清理。
const PATH_FLOATS_FLOOR : Int32 = 1048576

///|
/// 遮罩的像素数上限（8192 x 8192）。
const MAX_MASK_PIXELS : Int64 = 67108864L

///|
pub fn VectorCache::new() -> VectorCache {
  {
    builder: CellBuilder::new(),
    paths: @hashmap.HashMap([]),
    path_floats: 0,
    prune_paths_at: PATH_FLOATS_FLOOR,
    masks: @hashmap.HashMap([]),
    svgs: @hashmap.HashMap([]),
    prune_masks_at: PRUNE_FLOOR,
    prune_svgs_at: PRUNE_FLOOR,
  }
}

///|
/// 图块都还在图集里，并记为这一帧用到。
fn Raster::reuse(self : Raster, atlas : @scene.Atlas) -> Bool {
  let mut live = true
  for t in self.tiles {
    live = atlas.use_tile(t.tile, t.page_id) && live
  }
  live
}

///|
/// 清掉图块已经不在图集里的登记，返回下一次清理的数量。
fn[K] prune(
  rasters : @hashmap.HashMap[K, Raster],
  atlas : @scene.Atlas,
) -> Int32 {
  rasters.retain((_, raster) => {
    !raster.tiles.is_empty() &&
    raster.tiles.iter().all(t => atlas.page_id(t.tile.page) == t.page_id)
  })
  PRUNE_FLOOR.max(rasters.length() * 2)
}

///|
/// 子像素分档数。
const SUBPIXEL_BINS : Int32 = 4

///|
/// 把坐标拆成整数部分和小数部分的档位。
fn split_position(v : Float) -> (Int32, Int32) {
  let floor = v.floor()
  let bin = ((v - floor) * Float::from_int(SUBPIXEL_BINS)).round().to_int()
  if bin >= SUBPIXEL_BINS {
    (floor.to_int() + 1, 0)
  } else {
    (floor.to_int(), bin)
  }
}

///|
/// 这条缓存大约占多少个浮点数，字符串按 UTF-16 折算，再加上表项本身。
fn CachedPath::floats(self : CachedPath, key : PathKey) -> Int32 {
  key.data.length() / 2 +
  32 +
  (match self.mesh {
    Some(mesh) => mesh.slots.length() + mesh.offsets.length()
    None => 0
  })
}

///|
fn VectorCache::prune_paths(self : VectorCache, frame : Int32) -> Unit {
  let mut floats = 0
  self.paths.retain((key, path) => {
    // 缓存视图会原样重放上一帧的图元，上一帧用到的也留着
    let keep = path.used >= frame - 1
    if keep {
      floats += path.floats(key)
    }
    keep
  })
  self.path_floats = floats
  self.prune_paths_at = PATH_FLOATS_FLOOR.max(floats * 2)
}

///|
/// 把 `path` 按 `style` 画进 `scene`：路径原点位于设备像素 (`x`, `y`)，
/// `scale` 为缩放系数（设备像素 / 逻辑像素），`background` 是填充。渐变相对路径几何的
/// 精确包围盒（含描边，按 `x`、`y`、`scale` 换算）计算。
///
/// 曲线按场景当前的变换放大后的精细程度拆成线段，先设好变换再调用。
pub fn VectorCache::paint_path(
  self : VectorCache,
  path : Path,
  style : PathStyle,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  x : Float,
  y : Float,
  scale : Float,
  background : @scene.Background,
  content_mask~ : @scene.ContentMask = @scene.unmasked,
) -> Unit {
  guard !path.is_empty() else { return }
  let key = {
    data: path.to_svg(),
    style,
    scale: scale.reinterpret_as_uint(),
    detail: Detail::of(scene.transform()),
  }
  let frame = atlas.frame()
  let cached = match self.paths.get(key) {
    Some(cached) => {
      cached.used = frame
      cached
    }
    None => {
      let mesh = self.builder.build(key.data, style, scale, key.detail)
      let cached = { mesh, geometry: None, used: frame, }
      self.paths.set(key, cached)
      self.path_floats += cached.floats(key)
      if self.path_floats > self.prune_paths_at {
        self.prune_paths(frame)
      }
      cached
    }
  }
  guard cached.mesh is Some(mesh) else { return }
  let gradient_bounds = if background is Solid(_) {
    // 纯色用不到，不为它再算一遍几何
    { ..mesh.bounds, x: mesh.bounds.x + x, y: mesh.bounds.y + y, }
  } else {
    if cached.geometry is None {
      cached.geometry = path.geometry_bounds(style)
    }
    let g = cached.geometry.unwrap()
    @scene.Bounds::new(
      x + g.x * scale,
      y + g.y * scale,
      g.width * scale,
      g.height * scale,
    )
  }
  if mesh.fits(background) {
    scene.insert_path(
      @scene.PathPrimitive::new(
        mesh,
        x,
        y,
        background,
        gradient_bounds,
        content_mask~,
      ),
    )
  } else {
    self.paint_mask(
      key, scene, atlas, x, y, scale, background, gradient_bounds, content_mask,
    )
  }
}

///|
/// 把太密的路径画成遮罩：纯色画成单色精灵，渐变画成路径精灵。
fn VectorCache::paint_mask(
  self : VectorCache,
  path : PathKey,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  x : Float,
  y : Float,
  scale : Float,
  background : @scene.Background,
  gradient_bounds : @scene.Bounds,
  content_mask : @scene.ContentMask,
) -> Unit {
  let (ix, x_bin) = split_position(x)
  let (iy, y_bin) = split_position(y)
  let { data, style, .. } = path
  let key = { data, style, scale: path.scale, x_bin, y_bin, }
  let raster = match self.masks.get(key) {
    Some(cached) if cached.reuse(atlas) => cached
    _ => {
      let raster = rasterize_path(atlas, data, style, scale, x_bin, y_bin)
      self.masks.set(key, raster)
      if self.masks.length() > self.prune_masks_at {
        self.prune_masks_at = prune(self.masks, atlas)
      }
      raster
    }
  }
  if background is Solid(color) {
    insert_raster(scene, raster, ix, iy, color, content_mask)
    return
  }
  for t in raster.tiles {
    scene.insert_path_sprite(
      @scene.PathSprite::new(
        t.bounds(ix, iy),
        gradient_bounds,
        background,
        t.tile,
        content_mask~,
      ),
    )
  }
}

///|
/// 把 SVG 文档 `source` 缩放到 `bounds`（设备像素）画进 `scene`，按 alpha
/// 通道用 `color` 着色（与 GPUI 的 `svg()` 一样，图标颜色跟随文字颜色）。
pub fn VectorCache::paint_svg(
  self : VectorCache,
  source : String,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  bounds : @scene.Bounds,
  color : @scene.Rgba,
  content_mask~ : @scene.ContentMask = @scene.unmasked,
) -> Unit {
  let width = bounds.width.round().to_int()
  let height = bounds.height.round().to_int()
  guard width > 0 && height > 0 else { return }
  let key = { source, width, height, }
  let raster = match self.svgs.get(key) {
    Some(cached) if cached.reuse(atlas) => cached
    _ => {
      let raster = rasterize_svg(atlas, source, width, height)
      self.svgs.set(key, raster)
      if self.svgs.length() > self.prune_svgs_at {
        self.prune_svgs_at = prune(self.svgs, atlas)
      }
      raster
    }
  }
  insert_raster(
    scene,
    raster,
    bounds.x.round().to_int(),
    bounds.y.round().to_int(),
    color,
    content_mask,
  )
}

///|
fn RasterTile::bounds(self : RasterTile, x : Int32, y : Int32) -> @scene.Bounds {
  @scene.Bounds::new(
    Float::from_int(x + self.left),
    Float::from_int(y + self.top),
    Float::from_int(self.tile.width),
    Float::from_int(self.tile.height),
  )
}

///|
fn insert_raster(
  scene : @scene.Scene,
  raster : Raster,
  x : Int32,
  y : Int32,
  color : @scene.Rgba,
  content_mask : @scene.ContentMask,
) -> Unit {
  for t in raster.tiles {
    scene.insert_sprite(
      @scene.MonochromeSprite::new(t.bounds(x, y), color, t.tile, content_mask~),
    )
  }
}

///|
/// 把遮罩放进图集。`icon` 为真时和字形放在一起，不回收。
///
/// 放不进一页时切成小块，全透明的块不放。每块四周多带 1 像素相邻的内容（没有时是 0）：
/// 图形被缩放、旋转时按双线性取值，块与块之间才不会出现细缝。
fn insert_mask(
  atlas : @scene.Atlas,
  mask : BytesView,
  width : Int32,
  height : Int32,
  left : Int32,
  top : Int32,
  icon~ : Bool = false,
) -> Raster {
  let tiles = []
  let add = (tile : @scene.AtlasTile, left : Int32, top : Int32) => {
    tiles.push({ tile, page_id: atlas.page_id(tile.page), left, top, })
  }
  let page = atlas.page_size()
  if width < page && height < page {
    let tile = if icon {
      atlas.insert(width, height, mask)
    } else {
      atlas.insert_transient(width, height, mask)
    }
    if tile is Some(tile) {
      add(tile, left, top)
    }
  } else {
    // 连同多带的一圈和图块间隙，一行正好放四块
    let step = (page / 4 - 3).max(1)
    for y = 0; y < height; y = y + step {
      for x = 0; x < width; x = x + step {
        let w = step.min(width - x)
        let h = step.min(height - y)
        if mask_block(mask, width, height, x - 1, y - 1, w + 2, h + 2)
          is Some(block) &&
          atlas.insert_transient(w + 2, h + 2, block) is Some(t) {
          add(
            { ..t, x: t.x + 1, y: t.y + 1, width: w, height: h, },
            left + x,
            top + y,
          )
        }
      }
    }
  }
  { tiles, }
}

///|
/// 取出遮罩里从 (`x`, `y`) 开始的 `w` x `h`，超出遮罩的部分是 0；全是 0 时返回 `None`。
fn mask_block(
  mask : BytesView,
  width : Int32,
  height : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bytes? {
  let x0 = x.max(0)
  let x1 = (x + w).min(width)
  let y0 = y.max(0)
  let y1 = (y + h).min(height)
  let mut empty = true
  for row = y0; row < y1 && empty; row = row + 1 {
    for i in (row * width + x0)..<(row * width + x1) {
      if mask[i] != 0 {
        empty = false
        break
      }
    }
  }
  guard !empty else { return None }
  let out : FixedArray[Byte] = FixedArray::make(w * h, 0)
  for row in y0..<y1 {
    out.blit_from_bytesview(
      (row - y) * w + x0 - x,
      mask[row * width + x0:row * width + x1],
    )
  }
  Some(Bytes::from_array(out[:]))
}

///|
fn zeno_style(style : PathStyle) -> @zeno.Style {
  match style {
    Fill(NonZero) => Fill(NonZero)
    Fill(EvenOdd) => Fill(EvenOdd)
    Stroke(width~, cap~, join~) =>
      Stroke(
        @zeno.Stroke::Stroke(width.to_double())
        .cap(
          match cap {
            Butt => Butt
            Round => Round
            Square => Square
          },
        )
        .join(
          match join {
            Miter => Miter
            Round => Round
            Bevel => Bevel
          },
        ),
      )
  }
}

///|
/// 按设备像素光栅化路径；描边宽度随缩放一起放大。
fn rasterize_path(
  atlas : @scene.Atlas,
  data : String,
  style : PathStyle,
  scale : Float,
  x_bin : Int32,
  y_bin : Int32,
) -> Raster {
  let s = scale.to_double()
  let bins = SUBPIXEL_BINS.to_double()
  let transform = @zeno.Transform::scale(s, s).then_translate(
    x_bin.to_double() / bins,
    y_bin.to_double() / bins,
  )
  let mut width = 0
  let mut height = 0
  let mask = @zeno.Mask(data)
    .style(zeno_style(style))
    .transform(Some(transform))
    .inspect((_, w, h) => {
      width = w.reinterpret_as_int()
      height = h.reinterpret_as_int()
    })
  guard width > 0 && height > 0 else { return empty_raster }
  if width.to_int64() * height.to_int64() > MAX_MASK_PIXELS {
    println(
      "Moonbow: 路径有 \{width} x \{height} 像素，太大，没有画出来",
    )
    return empty_raster
  }
  let (mask, placement) = mask.render()
  insert_mask(
    atlas,
    Bytes::from_array(mask[:]),
    width,
    height,
    placement.left,
    placement.top,
  )
}

///|
/// 渲染 SVG 并取 alpha 通道作为遮罩。解析失败或完全透明时没有图块。
fn rasterize_svg(
  atlas : @scene.Atlas,
  source : String,
  width : Int32,
  height : Int32,
) -> Raster {
  guard @svg.render_svg_to_image(source, width, height) is Some(image) else {
    return empty_raster
  }
  let mask = Bytes::makei(width * height, i => {
    image.get_pixel(i % width, i / width).a.to_byte()
  })
  guard mask.iter().any(a => a != 0) else { return empty_raster }
  insert_mask(
    atlas,
    mask,
    width,
    height,
    0,
    0,
    icon=width <= ICON_SIZE && height <= ICON_SIZE,
  )
}
