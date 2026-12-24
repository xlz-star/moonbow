///|
/// 图集中的一块区域，单位是纹素。
#derive(Eq, Debug)
pub(all) struct AtlasTile {
  /// 所在页的下标。
  page : Int32
  x : Int32
  y : Int32
  width : Int32
  height : Int32
}

///|
/// 一行“货架”：高度固定，从左往右依次放入不高于它的图块。
priv struct Shelf {
  y : Int32
  height : Int32
  mut next_x : Int32
}

///|
priv struct AtlasPage {
  /// 像素逐行紧密排列：单通道页每像素 1 字节（覆盖率），彩色页 4 字节（RGBA）。
  mut pixels : FixedArray[Byte]
  shelves : Array[Shelf]
  mut next_y : Int32
  /// 每次写入像素后加一，渲染器据此判断是否需要重新上传。
  mut version : Int32
  /// 图集内不重复的编号，见 `Atlas::page_id`
  id : Int32
  /// 可回收的页，见 `Atlas::insert_transient`
  transient : Bool
  /// 最近一次用到它的帧，只对可回收的页有意义
  mut used : Int32
}

///|
/// 图集使用方的索引，和它引用的图块具有相同的生命周期。
pub extenum AtlasCache

///|
/// 纹理图集，用来缓存字形等小图块。单通道页放覆盖率（普通字形），彩色页放
/// RGBA（sRGB 编码、非预乘，emoji 等），两组页各自编号。
///
/// 每页是 `page_size` x `page_size` 的正方形，用货架算法分配；一页放满后新开一页。
/// 图块之间留 1 纹素空隙，防止采样时串色。图集只在 CPU 侧保存像素，
/// GPU 纹理由渲染器按页版本号同步。
///
/// 单通道页分两种，共用一套页号：字形放的页一直保留；`insert_transient` 放的页不再
/// 显示之后整页清空重用，内容每帧都变的图形不会让图集一直变大。
///
/// 图片不放进图集页（尺寸任意、要按缩放采样），而是登记在这里，渲染器给每张
/// 图片建一张带 mipmap 的独立纹理，图片移除后释放，见 `image.mbt`。
struct Atlas {
  page_size : Int32
  pages : Array[AtlasPage]
  color_pages : Array[AtlasPage]
  caches : Array[(Ref[Unit], AtlasCache)]
  images : @hashmap.HashMap[Int32, ImageData]
  mut next_image : Int32
  mut next_page : Int32
  /// 正在画第几帧，见 `Atlas::finish_frame`
  mut frame : Int32
}

///|
/// 图块之间的空隙（纹素）。
const TILE_GAP : Int32 = 1

///|
/// 可回收的页不到这么多时先开新页，不清空旧页：在几个界面之间切换时，不必每次都
/// 重新光栅化。
const MIN_TRANSIENT_PAGES : Int32 = 4

///|
pub fn Atlas::new(page_size~ : Int32 = 1024) -> Atlas {
  {
    page_size,
    pages: [],
    color_pages: [],
    caches: [],
    images: @hashmap.HashMap([]),
    next_image: 0,
    next_page: 0,
    frame: 0,
  }
}

///|
/// 同一使用方给每个图集各建一份索引。以 `owner` 的引用身份区分使用方，
/// 只保存标识，不持有文本系统或窗口。
pub fn Atlas::cache(
  self : Atlas,
  owner : Ref[Unit],
  init : () -> AtlasCache,
) -> AtlasCache {
  for entry in self.caches {
    if physical_equal(entry.0, owner) {
      return entry.1
    }
  }
  let cache = init()
  self.caches.push((owner, cache))
  cache
}

///|
pub fn Atlas::page_size(self : Atlas) -> Int32 {
  self.page_size
}

///|
pub fn Atlas::page_count(self : Atlas) -> Int32 {
  self.pages.length()
}

///|
/// 第 `page` 页的版本号；内容每变化一次就加一。
pub fn Atlas::page_version(self : Atlas, page : Int32) -> Int32 {
  self.pages[page].version
}

///|
/// 第 `page` 页内容的编号。往页里追加图块时不变；整页清空重用后换成新的，之前记下的
/// 图块位置从此无效。
pub fn Atlas::page_id(self : Atlas, page : Int32) -> Int32 {
  self.pages[page].id
}

///|
/// 第 `page` 页像素的拷贝。
pub fn Atlas::page_pixels(self : Atlas, page : Int32) -> Bytes {
  self.pages[page].full_pixels(self.page_size * self.page_size)
}

///|
pub fn Atlas::color_page_count(self : Atlas) -> Int32 {
  self.color_pages.length()
}

///|
/// 第 `page` 个彩色页的版本号。
pub fn Atlas::color_page_version(self : Atlas, page : Int32) -> Int32 {
  self.color_pages[page].version
}

///|
/// 第 `page` 个彩色页像素（RGBA）的拷贝。
pub fn Atlas::color_page_pixels(self : Atlas, page : Int32) -> Bytes {
  self.color_pages[page].full_pixels(self.page_size * self.page_size * 4)
}

///|
/// 导出完整正方形页面时补齐未分配的空行，不改变图集本身。
fn AtlasPage::full_pixels(self : AtlasPage, len : Int32) -> Bytes {
  let pixels = self.pixels
  if pixels.length() == len {
    return Bytes::from_array(pixels[:])
  }
  Bytes::makei(len, i => if i < pixels.length() { pixels[i] } else { b'\x00' })
}

///|
/// 供 GPU 上传的紧密排列像素和纹理高度。行宽始终是 `page_size`，最后一个
/// 图块下面也保留空行，双线性采样不会把末行的颜色延伸到图块外。
pub fn Atlas::upload_pixels(
  self : Atlas,
  page : Int32,
  color~ : Bool,
) -> (Bytes, Int32) {
  let data = if color { self.color_pages[page] } else { self.pages[page] }
  let stride = if color { self.page_size * 4 } else { self.page_size }
  // GPU 只需要有货架的行。next_y 已经包含最后一行透明间隔。
  (Bytes::from_array(data.pixels[:data.next_y * stride]), data.next_y)
}

///|
fn Atlas::new_page(
  self : Atlas,
  bytes_per_pixel : Int32,
  height : Int32,
  transient : Bool,
) -> AtlasPage {
  let id = self.next_page
  self.next_page += 1
  {
    pixels: FixedArray::make(
      self.page_size * (height + TILE_GAP) * bytes_per_pixel,
      b'\x00',
    ),
    shelves: [],
    next_y: 0,
    version: 0,
    id,
    transient,
    used: self.frame,
  }
}

///|
/// 在本页里找位置：优先放进高度相近（不超过 1.5 倍）的已有货架，否则开新货架。
fn AtlasPage::allocate(
  self : AtlasPage,
  page_size : Int32,
  width : Int32,
  height : Int32,
) -> (Int32, Int32)? {
  let w = width + TILE_GAP
  let h = height + TILE_GAP
  for shelf in self.shelves {
    if h <= shelf.height &&
      h * 3 >= shelf.height * 2 &&
      shelf.next_x + w <= page_size {
      let x = shelf.next_x
      shelf.next_x = x + w
      return Some((x, shelf.y))
    }
  }
  if self.next_y + h > page_size || w > page_size {
    return None
  }
  let y = self.next_y
  self.shelves.push({ y, height: h, next_x: w, })
  self.next_y = y + h
  Some((0, y))
}

///|
/// 放入 `width` x `height` 的覆盖率图像（`data` 逐行紧密排列）。
/// 图块比整页还大时返回 `None`。
pub fn Atlas::insert(
  self : Atlas,
  width : Int32,
  height : Int32,
  data : BytesView,
) -> AtlasTile? {
  self.insert_into(self.pages, 1, width, height, data)
}

///|
/// 同 `insert`，但放进可回收的页：一整页连续两帧没有显示之后，内容可能被清空，换成
/// 别的图块。使用方要记下 `page_id`，每次画之前用 `use_tile` 确认图块还在。
pub fn Atlas::insert_transient(
  self : Atlas,
  width : Int32,
  height : Int32,
  data : BytesView,
) -> AtlasTile? {
  self.insert_into(self.pages, 1, width, height, data, transient=true)
}

///|
/// 放入 `width` x `height` 的 RGBA 图像（每像素 4 字节，逐行紧密排列），
/// 返回的图块位于彩色页。
pub fn Atlas::insert_color(
  self : Atlas,
  width : Int32,
  height : Int32,
  data : BytesView,
) -> AtlasTile? {
  self.insert_into(self.color_pages, 4, width, height, data)
}

///|
fn Atlas::insert_into(
  self : Atlas,
  pages : Array[AtlasPage],
  bytes_per_pixel : Int32,
  width : Int32,
  height : Int32,
  data : BytesView,
  transient~ : Bool = false,
) -> AtlasTile? {
  let page_size = self.page_size
  if width <= 0 ||
    height <= 0 ||
    width + TILE_GAP > page_size ||
    height + TILE_GAP > page_size {
    return None
  }
  let mut found : (Int32, Int32, Int32)? = None
  for i, page in pages {
    if page.transient == transient &&
      page.allocate(page_size, width, height) is Some((x, y)) {
      found = Some((i, x, y))
      break
    }
  }
  let (index, x, y) = match found {
    Some(slot) => slot
    None => {
      let page = self.new_page(bytes_per_pixel, height, transient)
      let index = if transient {
        self.place_page(page)
      } else {
        pages.push(page)
        pages.length() - 1
      }
      // 新页一定放得下：尺寸已在开头检查过
      guard page.allocate(page_size, width, height) is Some((x, y)) else {
        return None
      }
      (index, x, y)
    }
  }
  let page = pages[index]
  page.used = self.frame
  // 货架在纵向按需扩容，原有图块的坐标和页号不动。
  let stride = page_size * bytes_per_pixel
  let required = page.next_y * stride
  if required > page.pixels.length() {
    let len = (page.pixels.length() * 2).max(required).min(page_size * stride)
    let pixels = FixedArray::make(len, b'\x00')
    page.pixels.blit_to(pixels, len=page.pixels.length())
    page.pixels = pixels
  }
  let row_bytes = width * bytes_per_pixel
  for row in 0..<height {
    let dst = ((y + row) * page_size + x) * bytes_per_pixel
    let src = row * row_bytes
    page.pixels.blit_from_bytesview(dst, data[src:src + row_bytes])
  }
  page.version += 1
  Some({ page: index, x, y, width, height, })
}
