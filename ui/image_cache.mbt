// 图片的加载和缓存。每个窗口按 `ImageSource::cache_key` 各有一份登记：
//
// - 绘制期间只记下每张图片这一帧要显示成多大，画完一帧再统一决定（`end_image_frame`）：
//   缺像素的开始加载，不够清晰的重新解码，不再显示的取消加载；
// - 解码按显示尺寸进行，尺寸按减半取档。新的一份就绪之前接着画旧的；换下来的那份等
//   场景里不再有它才移出图集；
// - 随包资源的一个名字对应一份登记。窗口缩放变了要换变体、开发会话换了资源时，新的内容
//   解完之前接着画旧的，见 `ImageEntry::wanted`；
// - 所有窗口的图片共用 `App` 的字节上限，超出时按最近使用的先后淘汰。最近一帧用到的
//   从不淘汰：包括当帧画的、缓存视图沿用的，以及场景里还有的。

///|
/// 登记在图集里的一份图片。
priv struct ImageTexture {
  entry : ImageEntry
  /// 图集里的编号
  id : Int32
  data : @scene.ImageData
  /// 由原图减半几次得到
  level : Int32
  /// 属于第几次的内容，见 `ImageEntry::wanted`
  version : Int32
  /// 最近一次出现在场景里的那一帧
  mut used : Int64
}

///|
priv enum ImageLoad {
  /// 在下载或排队，调用它取消
  Download(() -> Unit)
  Decode(BackgroundTask)
}

///|
/// 一张图片在窗口里的状态。像素淘汰之后仍然留着原图尺寸，布局不会因此跳动。
priv struct ImageEntry {
  key : String
  /// 只在显示或加载期间持有，不拖住调用方的数据
  mut source : ImageSource?
  /// 原图的像素尺寸
  mut size : (Int32, Int32)?
  /// 一个逻辑像素对应几个原图像素，只有随包资源的高分辨率变体不是 1
  mut ratio : Float
  /// 随包资源选中的变体：名字和倍率；没有这个资源时是 `None`
  mut variant : (String, Float)?
  /// 选变体时的窗口缩放和资源版本（`@assets.revision`）
  mut variant_scale : Float
  mut variant_revision : Int32
  /// 来源的内容换过几次：换变体、换资源、文件变了
  mut wanted : Int32
  /// `size`、`ratio`、`texture`、`decoded` 是第几次的内容。落后于 `wanted` 时要重新加载，
  /// 期间接着用
  mut have : Int32
  /// 现在用来画的那一份
  mut texture : ImageTexture?
  /// 解完、还没画过的像素，和它由原图减半几次得到
  mut decoded : (@scene.ImageData, Int32)?
  /// 下载来的编码数据，放大后重新解码用；已经解到原尺寸就不留
  mut encoded : Bytes?
  mut load : ImageLoad?
  /// 一份像素也没有，而且加载失败
  mut error : String?
  /// 有像素可画，但是更清晰的那份加载不了，不再尝试
  mut stuck : Bool
  /// 开始等像素的时间（`App::now`）
  mut waiting : Double?
  /// 最近一次用到的那一帧，见 `WindowImages::frame`
  mut used : Int64
  /// 那一帧里最大的显示尺寸（设备像素）；只问过尺寸时是 `None`
  mut target : @image.Target?
  /// 从什么时候起显示得比解码的尺寸小得多
  mut oversized : Double?
  /// 在绘制之外由 `Window::image_size` 预先加载，没显示也不取消
  mut preload : Bool
  /// 已经被 `Window::release_image` 释放，旧的录制不能再把它带回来
  mut released : Bool
  /// `decoded` 和 `encoded` 记在 `ImageCache::bytes` 里的字节数
  mut counted : Int64
}

///|
fn ImageEntry::new(key : String) -> ImageEntry {
  {
    key,
    source: None,
    size: None,
    ratio: 1.0,
    variant: None,
    variant_scale: 0.0,
    variant_revision: 0,
    wanted: 0,
    have: 0,
    texture: None,
    decoded: None,
    encoded: None,
    load: None,
    error: None,
    stuck: false,
    waiting: None,
    used: -1L,
    target: None,
    oversized: None,
    preload: false,
    released: false,
    counted: 0L,
  }
}

///|
/// 有像素可画。
fn ImageEntry::has_pixels(self : ImageEntry) -> Bool {
  self.texture is Some(_) || self.decoded is Some(_)
}

///|
/// 图片的自然尺寸（逻辑像素），还不知道时是 `None`。
fn ImageEntry::natural_size(self : ImageEntry) -> (Float, Float)? {
  self.size.map(size => {
    (Float::from_int(size.0) / self.ratio, Float::from_int(size.1) / self.ratio)
  })
}

///|
/// 手里最清晰的像素由原图减半几次得到。
fn ImageEntry::level(self : ImageEntry) -> Int32? {
  match (self.texture, self.decoded) {
    (Some(texture), Some((_, level))) => Some(texture.level.min(level))
    (Some(texture), None) => Some(texture.level)
    (None, Some((_, level))) => Some(level)
    (None, None) => None
  }
}

///|
fn ImageEntry::cancel_load(self : ImageEntry) -> Unit {
  match self.load {
    Some(Download(cancel)) => cancel()
    Some(Decode(task)) => task.cancel()
    None => ()
  }
  self.load = None
  self.preload = false
}

///|
/// 窗口里的图片。
priv struct WindowImages {
  entries : @hashmap.HashMap[String, ImageEntry]
  /// 图集里登记的全部图片，按编号
  textures : @hashmap.HashMap[Int32, ImageTexture]
  /// 换下来的旧图，场景里不再有它时移出图集
  retired : Array[ImageTexture]
  /// 这一帧、上一帧用到的图片
  mut active : Array[ImageEntry]
  mut previous : Array[ImageEntry]
  /// 最近一帧的编号，取自 `ImageCache::frame`
  mut frame : Int64
  /// 再前一帧的编号
  mut last_frame : Int64
  mut drawing : Bool
  /// 登记超过这么多张时，丢掉只剩尺寸的
  mut prune_at : Int32
}

///|
let image_prune_floor : Int32 = 4096

///|
fn WindowImages::new() -> WindowImages {
  {
    entries: @hashmap.HashMap([]),
    textures: @hashmap.HashMap([]),
    retired: [],
    active: [],
    previous: [],
    frame: 0L,
    last_frame: 0L,
    drawing: false,
    prune_at: image_prune_floor,
  }
}

///|
fn WindowImages::in_use(self : WindowImages, entry : ImageEntry) -> Bool {
  entry.used == self.frame ||
  (entry.texture is Some(texture) && texture.used == self.frame)
}

///|
/// 录制期间用到的一张图片，见 `Window::use_image`。
priv struct ImageUse {
  key : String
  source : ImageSource
  target : @image.Target?
}

///|
/// 应用里所有窗口共用的图片缓存状态。
priv struct ImageCache {
  mut limit : Int64
  /// 所有窗口的图片占的字节数：像素连同 mipmap，加上留着的编码数据
  mut bytes : Int64
  /// 每个窗口每画一帧加一，用来比较最近使用的先后
  mut frame : Int64
  mut fetcher : ImageFetcher?
  /// `Window::load_image`，第一次用到图片时由 `Window::use_image` 填上。每帧都执行的代码
  /// 只能通过它加载：直接调用的话，没有图片的应用也会链接整套解码器
  mut load : ((Window, ImageEntry) -> Unit)?
  /// 在下载和排队的地址，按请求的先后
  downloads : Map[String, ImageDownload]
  mut running : Int32
}

///|
fn ImageCache::new() -> ImageCache {
  {
    limit: 100L * 1024L * 1024L,
    bytes: 0L,
    frame: 0L,
    fetcher: None,
    load: None,
    downloads: {},
    running: 0,
  }
}

///|
/// 设置图片缓存的上限（字节），所有窗口合计，默认 100 MiB。算的是解码后的像素
/// 连同 mipmap，加上网络图片留着的编码数据；GPU 纹理另占同样多的显存，不算在内。
///
/// 超出时先淘汰最久没显示的图片，再次显示时重新加载。最近一帧还在显示的从不淘汰，
/// 所以屏幕上的图片本身就超过上限时会暂时超出。传 0 表示不显示就淘汰。
pub fn App::set_image_cache_limit(self : App, bytes : Int32) -> Unit {
  self.images.limit = bytes.max(0).to_int64()
  self.trim_images(self.images.limit)
}

///|
/// 图片缓存现在占的字节数，算法见 `App::set_image_cache_limit`。
pub fn App::image_cache_bytes(self : App) -> Int64 {
  self.images.bytes
}

///|
/// 清掉所有没在显示的图片。移动端宿主收到系统的内存警告时调用。
pub fn App::clear_unused_images(self : App) -> Unit {
  self.trim_images(0L)
}

///|
/// 淘汰没在用的图片，直到不超过 `limit`；还不够时丢掉在用的图片留着的编码数据
/// （放大时重新下载）。正在绘制时还不知道哪些在用，等画完再做。
fn App::trim_images(self : App, limit : Int64) -> Unit {
  let cache = self.images
  if cache.bytes <= limit {
    return
  }
  if self.windows.iter().any(window => window.images.drawing) {
    self.after_update(() => self.trim_images(limit))
    return
  }
  let idle = []
  for window in self.windows {
    for entry in window.images.entries.values() {
      if (entry.texture is Some(_) || entry.counted > 0L) &&
        !window.images.in_use(entry) {
        let used = match entry.texture {
          Some(texture) => entry.used.max(texture.used)
          None => entry.used
        }
        idle.push((used, window, entry))
      }
    }
  }
  idle.sort_by((a, b) => a.0.compare(b.0))
  for item in idle {
    if cache.bytes <= limit {
      return
    }
    item.1.evict_image(item.2)
  }
  if cache.bytes <= limit {
    return
  }
  for window in self.windows {
    for entry in window.images.entries.values() {
      if entry.encoded is Some(_) && entry.has_pixels() {
        entry.encoded = None
        window.count_image(entry)
      }
    }
  }
}

///|
fn image_bytes(data : @scene.ImageData) -> Int64 {
  let mut bytes = 0L
  for level in data.levels {
    bytes += level.length().to_int64()
  }
  bytes
}

///|
/// `decoded`、`encoded` 变了之后更新字节数。
fn Window::count_image(self : Window, entry : ImageEntry) -> Unit {
  let decoded = match entry.decoded {
    Some((data, _)) => image_bytes(data)
    None => 0L
  }
  let encoded = match entry.encoded {
    Some(bytes) => bytes.length().to_int64()
    None => 0L
  }
  self.app.images.bytes += decoded + encoded - entry.counted
  entry.counted = decoded + encoded
}

///|
/// 把由原图减半 `base` 次得到的 `data` 再减到 `level` 次，登记进图集，换掉现在的
/// 那一份。各层直接取自 `data`，不复制。
fn Window::set_image_texture(
  self : Window,
  entry : ImageEntry,
  data : @scene.ImageData,
  base : Int32,
  level : Int32,
) -> Unit {
  let data = if level == base {
    data
  } else {
    let (width, height) = @scene.mip_size(data.width, data.height, level - base)
    { width, height, levels: data.levels[level - base:].to_owned(), }
  }
  if entry.texture is Some(old) {
    self.images.retired.push(old)
  }
  let texture = {
    entry,
    id: self.atlas.insert_image(data),
    data,
    level,
    version: entry.have,
    used: -1L,
  }
  self.images.textures.set(texture.id, texture)
  self.app.images.bytes += image_bytes(data)
  entry.texture = Some(texture)
}

///|
fn Window::drop_image_texture(self : Window, texture : ImageTexture) -> Unit {
  self.atlas.remove_image(texture.id)
  self.images.textures.remove(texture.id)
  self.app.images.bytes -= image_bytes(texture.data)
}

///|
/// 不再用现在的像素画。场景里还有的旧图等下一帧画完才移除。
fn Window::retire_image(self : Window, entry : ImageEntry) -> Unit {
  if entry.texture is Some(texture) {
    self.images.retired.push(texture)
    entry.texture = None
  }
  entry.decoded = None
  self.count_image(entry)
}

///|
/// 丢掉图片的像素和编码数据，只留原图尺寸。
fn Window::evict_image(self : Window, entry : ImageEntry) -> Unit {
  if entry.texture is Some(texture) {
    self.drop_image_texture(texture)
    entry.texture = None
  }
  entry.decoded = None
  entry.encoded = None
  entry.stuck = false
  entry.oversized = None
  self.count_image(entry)
  if entry.size is None && entry.load is None {
    self.images.entries.remove(entry.key)
  }
}

///|
/// 登记本帧用到了这张图片。`target` 是显示的尺寸，只问尺寸时是 `None`。第一次用到
/// 时建立登记；加载在画完这一帧时才开始，那时才知道它最大要显示成多大。
fn Window::use_image(
  self : Window,
  key : String,
  source : ImageSource,
  target : @image.Target?,
) -> ImageEntry {
  if self.app.images.load is None {
    self.app.images.load = Some((window, entry) => window.load_image(entry))
  }
  self.register_image(key, source, target)
}

///|
/// 同 `use_image`，给重放录制用：里面的图片录制时已经用过。
fn Window::register_image(
  self : Window,
  key : String,
  source : ImageSource,
  target : @image.Target?,
) -> ImageEntry {
  let images = self.images
  let entry = images.entries.get_or_init(key, () => ImageEntry::new(key))
  entry.source = Some(source)
  if source is Asset(name) {
    self.pick_variant(entry, name)
  }
  if entry.used != images.frame {
    entry.used = images.frame
    entry.target = None
    images.active.push(entry)
  }
  if source is Rgba(width~, height~, pixels~, ..) {
    if entry.size is None && entry.error is None {
      if rgba_matches(width, height, pixels) {
        entry.size = Some((width, height))
      } else {
        entry.error = Some("像素数据与尺寸不符：\{width}x\{height}")
      }
    }
  } else if entry.waiting is None && entry.error is None && !entry.has_pixels() {
    entry.waiting = Some(self.app.now())
  }
  entry.target = match (entry.target, target) {
    (Some(a), Some(b)) =>
      Some({
        width: a.width.max(b.width),
        height: a.height.max(b.height),
        cover: a.cover || b.cover,
      })
    (a, None) => a
    (None, b) => b
  }
  if images.drawing {
    self.caches.images.push({ key, source, target, })
  }
  entry
}

///|
/// 按窗口缩放选随包资源的变体。只查清单，不读文件；缩放和资源都没变时什么也不做。
fn Window::pick_variant(
  self : Window,
  entry : ImageEntry,
  name : String,
) -> Unit {
  let revision = @assets.revision()
  if entry.variant_scale == self.scale && entry.variant_revision == revision {
    return
  }
  // 新登记的 `variant_scale` 是 0
  let replaced = entry.variant_scale > 0.0 && entry.variant_revision != revision
  let variant = @assets.resolve(name, scale=self.scale)
  entry.variant_scale = self.scale
  entry.variant_revision = revision
  if !replaced && entry.variant == variant {
    return
  }
  entry.variant = variant
  entry.wanted += 1
  // 正在加载的是换之前的内容
  let preload = entry.preload
  entry.cancel_load()
  entry.preload = preload
  entry.error = None
  entry.stuck = false
  // 换了资源：正在显示的画到新图就绪为止，之前留着的旧图不再拿出来
  let images = self.images
  let shown = if images.drawing { images.last_frame } else { images.frame }
  if replaced && entry.used < shown {
    self.retire_image(entry)
  }
}

///|
fn rgba_matches(width : Int32, height : Int32, pixels : Bytes) -> Bool {
  width > 0 &&
  height > 0 &&
  pixels.length().to_int64() == width.to_int64() * height.to_int64() * 4L
}

///|
/// 自然尺寸，还不知道时是 `None`。不触发加载，也不算用到了图片。
fn Window::known_image_size(
  self : Window,
  key : String,
  source : ImageSource,
) -> (Float, Float)? {
  if self.images.entries.get(key) is Some(entry) {
    return entry.natural_size()
  }
  match source {
    Rgba(width~, height~, pixels~, ..) if rgba_matches(width, height, pixels) =>
      Some((Float::from_int(width), Float::from_int(height)))
    _ => None
  }
}

///|
/// 等像素超过了 `loading_delay`。还没到时请求在到点时重绘。
fn Window::image_waited_long(self : Window, entry : ImageEntry) -> Bool {
  guard entry.waiting is Some(since) else { return false }
  let at = since + loading_delay
  if self.app.now() >= at {
    true
  } else {
    self.request_frame_at(at)
    false
  }
}

///|
/// 局部坐标的 `bounds` 在当前裁剪区域里露出来了。还没有尺寸的方向按位置算：没给
/// 尺寸的图片加载之前宽高是 0。
fn Window::image_visible(self : Window, bounds : @scene.Bounds) -> Bool {
  let mask = self.content_mask().bounds
  let overlaps = (at : Float, length : Float, from : Float, extent : Float) => {
    if length > 0.0 {
      at < from + extent && at + length > from
    } else {
      at >= from && at <= from + extent
    }
  }
  overlaps(bounds.x, bounds.width, mask.x, mask.width) &&
  overlaps(bounds.y, bounds.height, mask.y, mask.height)
}

///|
/// 逻辑尺寸换成解码目标。外层变换放大时按放大后的算；缩小的不减，免得缩放动画
/// 途中反复换图。
fn Window::image_target(
  self : Window,
  width : Float,
  height : Float,
  cover : Bool,
) -> @image.Target {
  let t = self.transform
  let mut x = self.scale
  let mut y = self.scale
  if !t.is_identity() {
    x *= (t.a * t.a + t.b * t.b).sqrt().max(1.0)
    y *= (t.c * t.c + t.d * t.d).sqrt().max(1.0)
  }
  { width: width * x, height: height * y, cover, }
}

///|
/// 不知道要显示成多大时，按整张放进窗口解码。窗口还没画过时没有目标。
fn Window::image_fallback_target(self : Window) -> @image.Target? {
  let (width, height) = self.viewport_size()
  if width > 0.0 && height > 0.0 {
    Some({
      width: width * self.scale,
      height: height * self.scale,
      cover: false,
    })
  } else {
    None
  }
}

///|
/// 这一帧用到的尺寸最多允许原图减半几次。`margin` 是留的余量。
fn Window::image_level(
  self : Window,
  entry : ImageEntry,
  size : (Int32, Int32),
  margin~ : Float = 1.0,
) -> Int32 {
  let (width, height) = size
  let target = match entry.target {
    None => self.image_fallback_target()
    target => target
  }
  let level = match target {
    Some(target) =>
      {
        ..target,
        width: target.width * margin,
        height: target.height * margin,
      }.level(width, height)
    None => 0
  }
  level.max(texture_level(size))
}

///|
/// 原图至少减半几次才放得进一张纹理。
fn texture_level(size : (Int32, Int32)) -> Int32 {
  let mut level = 0
  while true {
    let (width, height) = @scene.mip_size(size.0, size.1, level)
    if width <= @image.MAX_TEXTURE_SIZE && height <= @image.MAX_TEXTURE_SIZE {
      break
    }
    level += 1
  }
  level
}

///|
/// 缺像素、或者像素不够清晰时开始加载，已经在加载的不重复。
fn Window::load_image(self : Window, entry : ImageEntry) -> Unit {
  guard entry.source is Some(source) &&
    entry.load is None &&
    entry.error is None &&
    !entry.stuck &&
    !entry.released else {
    return
  }
  // 内容换过之后手里的尺寸作不了数，和第一次加载一样
  let size = if entry.have == entry.wanted { entry.size } else { None }
  let (max_size, target) = match size {
    None =>
      (
        @image.MAX_TEXTURE_SIZE,
        match entry.target {
          None => self.image_fallback_target()
          target => target
        },
      )
    Some(size) => {
      // 只问过尺寸，不需要像素
      guard entry.target is Some(_) else { return }
      let level = self.image_level(entry, size)
      if entry.level() is Some(have) && have <= level {
        return
      }
      let (width, height) = @scene.mip_size(size.0, size.1, level)
      (width.max(height), None)
    }
  }
  let job = match source {
    // 像素在绘制时直接取用，见 `Window::image_texture`
    Rgba(..) => return
    File(path) => @image.decode_file_job(path, max_size~, target?)
    Data(bytes~, ..) => @image.decode_job(bytes[:], max_size~, target?)
    Url(url~, headers~) =>
      match entry.encoded {
        Some(bytes) => @image.decode_job(bytes[:], max_size~, target?)
        None =>
          if self.app.images.fetcher is Some(_) {
            return self.download_image(entry, { url, headers, })
          } else if @host.WEB && headers.is_empty() {
            // 浏览器自己会取图片
            @image.decode_file_job(url, max_size~, target?)
          } else {
            return self.image_failed(entry, no_image_fetcher)
          }
      }
    Asset(name) => {
      guard entry.variant is Some((file, _)) else {
        return self.image_failed(
          entry,
          "找不到随包资源 \{name}：检查 moonbow.json 的 assets 有没有声明它；资源名相对 assets/ 目录，区分大小写",
        )
      }
      guard @assets.load(file) is Some(bytes) else {
        return self.image_failed(
          entry,
          "随包资源 \{file} 声明过，但是读不出来，请重新构建应用",
        )
      }
      @image.decode_job(bytes[:], max_size~, target?)
    }
  }
  entry.load = Some(
    Decode(
      self.app.spawn_background(job, (job, _) => self.image_decoded(entry, job)),
    ),
  )
}

///|
/// 浏览器里只有带请求头的图片会遇到：不带的由浏览器直接取。
let no_image_fetcher : String = "没有图片下载器：启动时调用 http 包的 Client::serve_images（例如 @http_system.client(app).serve_images()），或者用 App::set_image_fetcher 设置自己的"

///|
fn Window::download_image(
  self : Window,
  entry : ImageEntry,
  request : ImageRequest,
) -> Unit {
  let cancel = self.app.queue_image_download(request, result => {
    entry.load = None
    match result {
      Ok(bytes) => {
        entry.encoded = Some(bytes)
        self.count_image(entry)
        self.load_image(entry)
      }
      Err(reason) => self.image_failed(entry, reason)
    }
  })
  entry.load = Some(Download(cancel))
}

///|
fn Window::image_decoded(
  self : Window,
  entry : ImageEntry,
  job : @background.Job,
) -> Unit {
  let size = @image.source_size(job)
  let data = @image.take(job) catch {
    @image.ImageError(reason~) => {
      entry.encoded = None
      self.count_image(entry)
      return self.image_failed(entry, reason)
    }
  }
  let mut level = 0
  while @scene.mip_size(size.0, size.1, level) != (data.width, data.height) {
    level += 1
  }
  entry.load = None
  entry.preload = false
  if entry.have == entry.wanted && entry.size is Some(old) && old != size {
    // 来源的内容变了：旧图的尺寸对不上，不再用
    entry.wanted += 1
  }
  if entry.have != entry.wanted {
    self.retire_image(entry)
    entry.have = entry.wanted
  }
  entry.size = Some(size)
  entry.ratio = match entry.variant {
    Some((_, ratio)) => ratio
    None => 1.0
  }
  if entry.level() is Some(have) && have <= level {
    entry.stuck = true
  } else {
    entry.decoded = Some((data, level))
    entry.waiting = None
  }
  if level <= texture_level(size) {
    entry.encoded = None
  }
  self.count_image(entry)
  self.refresh()
  self.app.trim_images(self.app.images.limit)
}

///|
/// 加载失败。只是换不成更清晰的一份时接着用现在的，否则记下原因。
fn Window::image_failed(
  self : Window,
  entry : ImageEntry,
  reason : String,
) -> Unit {
  entry.load = None
  entry.preload = false
  entry.waiting = None
  if entry.have != entry.wanted {
    self.retire_image(entry)
    entry.size = None
    entry.have = entry.wanted
  }
  if entry.has_pixels() {
    entry.stuck = true
  } else {
    entry.error = Some(reason)
    self.refresh()
  }
}

///|
/// 画这张图片用的图集编号，还没有像素时是 `None`。刚解完的像素这时才登记：本帧各处
/// 要显示的尺寸在预绘制阶段已经登记，直接取够最大那一处用的一份。
fn Window::image_texture(self : Window, entry : ImageEntry) -> Int32? {
  guard entry.size is Some(size) && !entry.released else { return None }
  let level = self.image_level(entry, size)
  if entry.source is Some(Rgba(width~, height~, pixels~, ..)) &&
    !(entry.level() is Some(have) && have <= level) {
    let (w, h) = @scene.mip_size(width, height, level)
    let data = @image.from_rgba(width, height, pixels, max_size=w.max(h)) catch {
      @image.ImageError(reason~) => {
        self.image_failed(entry, reason)
        return None
      }
    }
    entry.decoded = Some((data, level))
    self.count_image(entry)
  }
  if entry.decoded is Some((data, base)) &&
    !(entry.texture is Some(texture) && texture.level <= level.max(base)) {
    self.set_image_texture(entry, data, base, level.max(base))
  }
  entry.texture.map(texture => texture.id)
}

///|
/// 把整张图片画到 `bounds`（逻辑像素）。图片已经由 `use_image` 登记过。
fn Window::draw_image(
  self : Window,
  entry : ImageEntry,
  bounds : @scene.Bounds,
) -> Unit {
  guard self.image_texture(entry) is Some(id) else { return }
  self.scene.insert_image(
    @scene.ImageSprite::new(
      self.device(bounds),
      id,
      content_mask=self.device_mask(),
    ),
  )
}

///|
/// 显示得小了这么久（毫秒）才换成小图，免得动画和来回拖动窗口时反复解码。
let image_shrink_delay : Double = 1000.0

///|
/// 画完一帧后整理一张用到的图片：画过的不再留着解码结果；一直显示得比解码的尺寸
/// 小得多时，丢掉用不到的几层。
fn Window::fit_image(self : Window, entry : ImageEntry) -> Unit {
  guard entry.texture is Some(texture) &&
    entry.size is Some(size) &&
    entry.target is Some(_) else {
    return
  }
  if entry.decoded is Some(_) && texture.level <= self.image_level(entry, size) {
    entry.decoded = None
    self.count_image(entry)
  }
  // 留四分之一的余量：在两档之间来回变化时不换
  let level = self.image_level(entry, size, margin=1.25)
  if level <= texture.level {
    entry.oversized = None
    return
  }
  let now = self.app.now()
  match entry.oversized {
    None => {
      entry.oversized = Some(now)
      self.request_frame_at(now + image_shrink_delay)
    }
    Some(since) if now < since + image_shrink_delay =>
      self.request_frame_at(since + image_shrink_delay)
    Some(_) => {
      entry.oversized = None
      self.set_image_texture(entry, texture.data, texture.level, level)
      self.refresh()
    }
  }
}

///|
fn Window::begin_image_frame(self : Window) -> Unit {
  let images = self.images
  let cache = self.app.images
  cache.frame += 1L
  images.last_frame = images.frame
  images.frame = cache.frame
  let previous = images.previous
  previous.clear()
  images.previous = images.active
  images.active = previous
  images.drawing = true
}

///|
/// 通过 `ImageCache::load` 开始加载。登记过图片时它一定有值。
fn Window::start_image_load(self : Window, entry : ImageEntry) -> Unit {
  if self.app.images.load is Some(load) {
    load(self, entry)
  }
}

///|
fn Window::end_image_frame(self : Window) -> Unit {
  let images = self.images
  images.drawing = false
  // 重放的录制（缓存视图、页面快照）不经过 `use_image`，按场景里实际有的算
  let used = (scene : @scene.Scene) => {
    for sprite in scene.images() {
      if images.textures.get(sprite.image) is Some(texture) {
        texture.used = images.frame
      }
    }
  }
  used(self.scene)
  for surface in self.popups.list {
    used(surface.scene)
  }
  for entry in images.previous {
    if entry.used == images.frame || entry.released {
      continue
    }
    if entry.preload {
      images.active.push(entry)
      self.start_image_load(entry)
      continue
    }
    // 不再显示：取消加载，忘掉失败，下次出现时重试
    entry.cancel_load()
    entry.source = None
    entry.waiting = None
    entry.error = None
    entry.stuck = false
    entry.oversized = None
    if entry.size is None && !entry.has_pixels() && entry.encoded is None {
      images.entries.remove(entry.key)
    }
  }
  for entry in images.active {
    if entry.used == images.frame && !entry.released {
      self.fit_image(entry)
      self.start_image_load(entry)
    }
  }
  images.retired.retain(texture => {
    if texture.used == images.frame {
      true
    } else {
      self.drop_image_texture(texture)
      false
    }
  })
  self.prune_images()
  self.app.start_image_downloads()
  self.app.trim_images(self.app.images.limit)
}

///|
/// 只剩尺寸的登记很小，但长信息流里会一直增加：太多时丢掉这一帧没用到的。
fn Window::prune_images(self : Window) -> Unit {
  let images = self.images
  if images.entries.length() <= images.prune_at {
    return
  }
  let stale = images.entries
    .values()
    .filter(entry => {
      entry.used != images.frame &&
      entry.load is None &&
      entry.encoded is None &&
      !entry.has_pixels()
    })
    .to_array()
  for entry in stale {
    entry.released = true
    images.entries.remove(entry.key)
  }
  images.prune_at = image_prune_floor.max(images.entries.length() * 2)
}

///|
/// 丢掉窗口里一张图片的全部东西，包括场景里还有的旧图。
fn Window::forget_image(self : Window, entry : ImageEntry) -> Unit {
  entry.cancel_load()
  self.evict_image(entry)
  self.images.retired.retain(texture => {
    if physical_equal(texture.entry, entry) {
      self.drop_image_texture(texture)
      false
    } else {
      true
    }
  })
  entry.source = None
  entry.released = true
  self.images.entries.remove(entry.key)
}

///|
/// 窗口关闭时释放它的全部图片，取消没下完的。
fn Window::dispose_images(self : Window) -> Unit {
  for entry in self.images.entries.values().to_array() {
    self.forget_image(entry)
  }
  // 只有页面快照还引用的旧图
  for texture in self.images.textures.values().to_array() {
    self.drop_image_texture(texture)
  }
  self.images.retired.clear()
  self.images.active.clear()
  self.images.previous.clear()
  self.app.start_image_downloads()
}

///|
/// 换了下载器：之前下载失败的在下一帧重试。
fn Window::retry_downloads(self : Window) -> Unit {
  let mut found = false
  for entry in self.images.entries.values() {
    if entry.error is Some(_) && entry.source is Some(Url(..)) {
      entry.error = None
      found = true
    }
  }
  if found {
    self.refresh()
  }
}

///|
/// 一段绘制结果，连同里面用到的图片和矢量图形，见 `Window::record_paint`。
struct PaintRecording {
  scene : @scene.SceneRecording
  images : Array[ImageTexture]
  pages : @scene.RecordedPages
}

///|
/// 录下 `mark`（`Window::scene` 的 `Scene::mark`）之后画的图元，可以隔任意多帧再用
/// `Window::replay_recording` 重放。录制持有其中图片和矢量图形的像素：即使期间它们被
/// 淘汰，重放时也不会变成空白。只在同一个窗口里有效。
pub fn Window::record_paint(
  self : Window,
  mark : @scene.SceneMark,
) -> PaintRecording {
  let scene = self.scene.record_since(mark)
  let images = []
  for sprite in scene.images() {
    if self.images.textures.get(sprite.image) is Some(texture) {
      images.push(texture)
    }
  }
  { scene, images, pages: self.atlas.recorded_pages(scene), }
}

///|
/// 把 `Window::record_paint` 录下的图元画进当前场景，见 `@scene.Scene::replay`。
pub fn Window::replay_recording(
  self : Window,
  recording : PaintRecording,
) -> Unit {
  let images = self.images
  for texture in recording.images {
    if images.textures.contains(texture.id) {
      continue
    }
    self.atlas.restore_image(texture.id, texture.data)
    images.textures.set(texture.id, texture)
    self.app.images.bytes += image_bytes(texture.data)
    // 页面重新显示时接着用，不必重新加载
    let entry = texture.entry
    if !entry.released &&
      entry.texture is None &&
      texture.version == entry.wanted {
      entry.texture = Some(texture)
      entry.error = None
      entry.waiting = None
    } else {
      images.retired.push(texture)
    }
  }
  self.atlas.restore_pages(recording.pages, recording.scene)
  self.scene.replay(recording.scene)
}
