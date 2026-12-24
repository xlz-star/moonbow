// 矢量图形的光栅化：路径用 moon_zeno 画成覆盖率遮罩，SVG 用 Milky2018/svg
// 渲染后取 alpha 通道。遮罩放进图集的单通道页，按单色精灵绘制（颜色在绘制时
// 着色），和文字共用一条 GPU 管线。放不进一页的遮罩切成小块，各画一个精灵。

///|
/// 光栅化结果。没有可见像素时 `tiles` 为空。
priv struct Raster {
  tiles : Array[RasterTile]
  /// 整个遮罩相对绘制原点的位置（设备像素）
  bounds : @scene.Bounds
  /// 路径几何的精确包围盒（逻辑像素），第一次画渐变时才算
  mut geometry : @scene.Bounds?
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
let empty_raster : Raster = {
  tiles: [],
  bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
  geometry: None,
}

///|
/// 路径光栅化缓存的键。原点的小数部分按 1/4 像素分档，档位不同光栅化结果不同。
#derive(Eq, Hash)
priv struct PathKey {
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
/// 矢量图形的光栅化缓存。缓存的图块属于某一个图集，一个图集配一个缓存。
///
/// 路径放在图集可回收的页里，不再显示之后腾出来，每帧形状都不同的路径（动画中的
/// 图表等）不会让图集一直变大。图标大小的 SVG 和字形放在一起，能和文字合成一批，
/// 但不回收，见 `ICON_SIZE`。
struct VectorCache {
  paths : @hashmap.HashMap[PathKey, Raster]
  svgs : @hashmap.HashMap[SvgKey, Raster]
  /// 登记到这么多时清掉图块已经不在的
  mut prune_paths_at : Int32
  mut prune_svgs_at : Int32
}

///|
/// 宽高都不超过它（设备像素）的 SVG 算图标。
const ICON_SIZE : Int32 = 128

///|
const PRUNE_FLOOR : Int32 = 256

///|
/// 遮罩的像素数上限（8192 x 8192）。
const MAX_MASK_PIXELS : Int64 = 67108864L

///|
pub fn VectorCache::new() -> VectorCache {
  {
    paths: @hashmap.HashMap([]),
    svgs: @hashmap.HashMap([]),
    prune_paths_at: PRUNE_FLOOR,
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
/// 把 `path` 按 `style` 画进 `scene`：路径原点位于设备像素 (`x`, `y`)，
/// `scale` 为缩放系数（设备像素 / 逻辑像素），`background` 是填充：纯色画成单色
/// 精灵（和文字合批），渐变画成路径精灵，渐变相对路径几何的精确包围盒（含描边，
/// 按 `x`、`y`、`scale` 换算，不随光栅化取整）计算。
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
  let (ix, x_bin) = split_position(x)
  let (iy, y_bin) = split_position(y)
  let key = {
    data: path.to_svg(),
    style,
    scale: scale.reinterpret_as_uint(),
    x_bin,
    y_bin,
  }
  let raster = match self.paths.get(key) {
    Some(cached) if cached.reuse(atlas) => cached
    _ => {
      let raster = rasterize_path(atlas, key.data, style, scale, x_bin, y_bin)
      self.paths.set(key, raster)
      if self.paths.length() > self.prune_paths_at {
        self.prune_paths_at = prune(self.paths, atlas)
      }
      raster
    }
  }
  guard !raster.tiles.is_empty() else { return }
  match background {
    Solid(color) => insert_raster(scene, raster, ix, iy, color, content_mask)
    LinearGradient(..) | Gradient(_) => {
      if raster.geometry is None {
        raster.geometry = path.geometry_bounds(style)
      }
      // 几何包围盒按精确的浮点原点换算：光栅化把原点取整到 1/4 像素，渐变不跟着取整
      let gradient_bounds = match raster.geometry {
        Some(g) =>
          @scene.Bounds::new(
            x + g.x * scale,
            y + g.y * scale,
            g.width * scale,
            g.height * scale,
          )
        None =>
          {
            ..raster.bounds,
            x: raster.bounds.x + Float::from_int(ix),
            y: raster.bounds.y + Float::from_int(iy),
          }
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
  {
    tiles,
    bounds: @scene.Bounds::new(
      Float::from_int(left),
      Float::from_int(top),
      Float::from_int(width),
      Float::from_int(height),
    ),
    geometry: None,
  }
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
