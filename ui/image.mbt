///|
/// 图片来源。
pub(all) enum ImageSource {
  /// 图片文件的路径。
  File(String)
  /// 内存里的编码数据（PNG、JPEG 等）。`key` 标识这份数据：同一窗口里 key
  /// 相同的图片只解码一次。
  Data(key~ : String, bytes~ : Bytes)
  /// 程序生成的像素：`width` x `height`，逐行紧密排列的 RGBA8（sRGB 编码、
  /// 非预乘 alpha）。不需要解码，第一次用到时直接登记。`key` 的含义同 `Data`。
  Rgba(key~ : String, width~ : Int32, height~ : Int32, pixels~ : Bytes)
  /// 网络图片，由 `App::set_image_fetcher` 设置的下载器取回，一般用
  /// `ImageSource::url` 构造。只按地址区分：地址相同、请求头不同（例如换了令牌）的
  /// 算同一张图片。
  Url(url~ : String, headers~ : Array[(String, String)])
  /// 随应用打包的资源，按资源名区分，见 `ImageSource::asset`
  Asset(String)
}

///|
/// 随应用打包的图片，在 `moonbow.json` 的 `assets` 里声明。`name` 是资源名，例如
/// `icons/logo.png`。旁边有 `2.0x/logo.png` 这样的高分辨率版本时，按窗口的缩放选用，
/// 窗口移到缩放不同的显示器时跟着换；没给尺寸时各个版本在布局里一样大。
pub fn ImageSource::asset(name : String) -> ImageSource {
  Asset(name)
}

///|
/// 网络图片。`headers` 是下载时附带的请求头。
pub fn ImageSource::url(
  url : String,
  headers~ : Array[(String, String)] = [],
) -> ImageSource {
  Url(url~, headers~)
}

///|
/// 解码缓存的键。
pub fn ImageSource::cache_key(self : ImageSource) -> String {
  match self {
    File(path) => "file:" + path
    Data(key~, ..) => "data:" + key
    Rgba(key~, ..) => "rgba:" + key
    Url(url~, ..) => "url:" + url
    Asset(name) => "asset:" + name
  }
}

///|
/// 加载超过这么久（毫秒）才显示 `Img::loading` 给的元素，避免很快就加载完的
/// 图片先闪一下加载提示（与 GPUI 的 `LOADING_DELAY` 相同）。
let loading_delay : Double = 200.0

///|
/// 图片的自然尺寸：没给宽高时在布局里占多大（逻辑像素），和按多大解码无关。第一次
/// 调用时开始加载；还在加载或解不出来时返回 `None`，原因见 `image_error`。图片的像素
/// 被淘汰之后仍然知道尺寸。
///
/// 就是原图的像素尺寸，只有 `ImageSource::asset` 例外：像素尺寸除以选中版本的倍率，
/// 四舍五入到整数，所以换到别的缩放时不变。
///
/// 在绘制之外调用可以预先加载一张图片。
pub fn Window::image_size(
  self : Window,
  source : ImageSource,
) -> (Int32, Int32)? {
  self
  .load_image_size(source.cache_key(), source)
  .map(size => {
    let round = (length : Float) => length.round().to_int().max(1)
    (round(size.0), round(size.1))
  })
}

///|
/// 同 `Window::image_size`，不取整。
fn Window::load_image_size(
  self : Window,
  key : String,
  source : ImageSource,
) -> (Float, Float)? {
  if self.known_image_size(key, source) is Some(size) {
    return Some(size)
  }
  let displayed = self.images.entries.get(key) is Some(entry) &&
    entry.used == self.images.frame
  let entry = self.use_image(key, source, None)
  // 正在显示的只是问一下，照常在滚出去时取消
  if !self.images.drawing && !displayed && entry.error is None {
    entry.preload = true
    self.load_image(entry)
    self.app.start_image_downloads()
  }
  entry.natural_size()
}

///|
/// 图片加载失败的原因：下载不到、文件读不了、不是图片等。还没加载、正在加载或
/// 加载成功时返回 `None`。失败的图片不再显示之后忘掉原因，再次出现时重试；还在显示
/// 时用 `Window::release_image` 重试。
pub fn Window::image_error(self : Window, source : ImageSource) -> String? {
  let key = source.cache_key()
  guard self.images.entries.get(key) is Some(entry) &&
    entry.error is Some(reason) else {
    return None
  }
  // 问起它的界面还在显示这个失败，不能忘掉
  self.use_image(key, source, None) |> ignore
  Some(reason)
}

///|
/// 把整张图片缩放到 `bounds`（逻辑像素）画出来，受当前裁剪区域限制。还在
/// 加载或解不出来时什么也不画。在绘制阶段调用。
pub fn Window::paint_image(
  self : Window,
  source : ImageSource,
  bounds : @scene.Bounds,
) -> Unit {
  guard self.image_visible(bounds) else { return }
  let entry = self.use_image(
    source.cache_key(),
    source,
    Some(self.image_target(bounds.width, bounds.height, true)),
  )
  self.draw_image(entry, bounds)
}

///|
/// 释放图片占用的内存和 GPU 纹理，还在加载的取消掉；之后再用到时重新加载。加载
/// 失败的图片用它重试，会自动重绘。
///
/// 平时不需要调用：不再显示的图片超过缓存上限时自动淘汰，见
/// `App::set_image_cache_limit`。文件的内容变了、要重新读时用它。
pub fn Window::release_image(self : Window, source : ImageSource) -> Unit {
  guard self.images.entries.get(source.cache_key()) is Some(entry) else {
    return
  }
  let failed = entry.error is Some(_)
  self.forget_image(entry)
  self.app.start_image_downloads()
  if failed {
    self.refresh()
  }
}

///|
/// 图片在元素里的摆放方式（同 CSS `object-fit`）。
#derive(Eq, Debug)
pub(all) enum ObjectFit {
  /// 拉伸到元素大小，不保持宽高比。
  Fill
  /// 保持宽高比，整张图放进元素里，居中。
  Contain
  /// 保持宽高比，铺满元素，超出的部分裁掉，居中。
  Cover
  /// 和 `Contain` 一样，但不放大。
  ScaleDown
  /// 原尺寸，居中，超出的部分裁掉。
  None
}

///|
/// 图片按 `fit` 摆进 `bounds` 后的位置和大小。
pub fn ObjectFit::fit(
  self : ObjectFit,
  bounds : @scene.Bounds,
  width : Int32,
  height : Int32,
) -> @scene.Bounds {
  self.fit_natural(bounds, Float::from_int(width), Float::from_int(height))
}

///|
/// 同 `ObjectFit::fit`，自然尺寸可以不是整数。
fn ObjectFit::fit_natural(
  self : ObjectFit,
  bounds : @scene.Bounds,
  iw : Float,
  ih : Float,
) -> @scene.Bounds {
  guard iw > 0.0 && ih > 0.0 else { return bounds }
  let contain = (bounds.width / iw).min(bounds.height / ih)
  let scale : Float = match self {
    Fill => return bounds
    Contain => contain
    Cover => (bounds.width / iw).max(bounds.height / ih)
    ScaleDown => contain.min(1.0)
    None => 1.0
  }
  let w = iw * scale
  let h = ih * scale
  @scene.Bounds::new(
    bounds.x + (bounds.width - w) / 2.0,
    bounds.y + (bounds.height - h) / 2.0,
    w,
    h,
  )
}

///|
/// 图片元素。没给尺寸时取图片的自然尺寸（见 `Window::image_size`），只给宽或高时按宽高比
/// 算出另一边；摆放方式见 `ObjectFit`，默认 `Contain`（与 GPUI 一致）。
/// `shrink_to_fit` 让图片不超出父元素的宽度。
///
/// 文件和编码数据在后台线程按显示的尺寸解码，网络图片先下载。加载超过 200 ms 后
/// 显示 `loading` 给的元素，加载失败时（原因见 `Window::image_error`）显示
/// `fallback` 给的元素；没给或还没到时什么也不画：给了尺寸的占住尺寸，没给的按 0
/// 算，加载完再撑开。
///
/// 宽高都给了的图片滚进可视范围才加载，没加载完就滚出去的取消；没给全的要靠原图
/// 尺寸布局，进入布局就加载。
struct Img {
  source : ImageSource
  /// `source` 的缓存键
  key : String
  style : Style
  mut fit : ObjectFit
  /// 自然尺寸（逻辑像素），见 `Window::image_size`
  mut size : (Float, Float)?
  mut loading : AnyElement?
  mut fallback : AnyElement?
  /// 本帧代替图片显示的元素
  mut placeholder : AnyElement?
  /// `placeholder` 不参与布局：尺寸由已知的原图尺寸决定
  mut overlay : Bool
  /// 本帧看得见时的登记
  mut entry : ImageEntry?
  /// 宽度不超过可用宽度，见 `Img::shrink_to_fit`
  mut shrink : Bool
  /// 给读屏读的描述，见 `Img::alt`
  mut alt : String?
  /// 纯装饰，读屏跳过，见 `Img::decorative`
  mut decorative : Bool
}

///|
pub fn img(source : ImageSource) -> Img {
  {
    source,
    key: source.cache_key(),
    style: Style::new(),
    fit: Contain,
    size: None,
    loading: None,
    fallback: None,
    placeholder: None,
    overlay: false,
    entry: None,
    shrink: false,
    alt: None,
    decorative: false,
  }
}

///|
/// 图片的描述，读屏读它；图片放在按钮、链接里时它成为外层的名字的一部分。
/// 没有描述又不是装饰的图片会被无障碍检查（`testing` 的
/// `image_descriptions`）报告。
pub fn Img::alt(self : Img, description : String) -> Img {
  self.alt = Some(description)
  self
}

///|
/// 标记为纯装饰：读屏跳过，语义树里没有它。
pub fn Img::decorative(self : Img) -> Img {
  self.decorative = true
  self
}

///|
/// 加载超过 200 ms 后代替图片显示的元素，摆在图片元素里面。很快就加载完的
/// 图片不会先闪一下加载提示。
pub fn[E : IntoElement] Img::loading(self : Img, element : E) -> Img {
  self.loading = Some(element.into_any())
  self
}

///|
/// 加载失败时代替图片显示的元素，摆在图片元素里面。
pub fn[E : IntoElement] Img::fallback(self : Img, element : E) -> Img {
  self.fallback = Some(element.into_any())
  self
}

///|
pub fn Img::size(self : Img, size : Float) -> Img {
  self.style.width = Px(size)
  self.style.height = Px(size)
  self
}

///|
pub fn Img::w(self : Img, width : Float) -> Img {
  self.style.width = Px(width)
  self
}

///|
pub fn Img::h(self : Img, height : Float) -> Img {
  self.style.height = Px(height)
  self
}

///|
/// 宽度不超过父元素：自然尺寸比可用宽度宽时，按宽高比缩小到刚好放下；窄的图片
/// 保持原尺寸，不放大。图片靠父元素的起始边摆放，不被拉伸（相当于 CSS 的
/// `max-width: 100%`）。没给 `w`、`h` 时才有意义。
pub fn Img::shrink_to_fit(self : Img) -> Img {
  self.shrink = true
  self.style.align_self = Some(Start)
  self
}

///|
/// 宽度占满父元素。
pub fn Img::w_full(self : Img) -> Img {
  self.style.width = Fraction(1.0)
  self
}

///|
/// 宽除以高，代替原图的宽高比；配合 `w`、`h` 或 `w_full` 中的一边使用，加载前就占住
/// 位置，滚进可视范围才加载。图片在里面怎么摆放见 `object_fit`。
pub fn Img::aspect_ratio(self : Img, ratio : Float) -> Img {
  self.style.aspect_ratio = Some(ratio)
  self
}

///|
/// 不随 flex 容器伸缩。
pub fn Img::flex_none(self : Img) -> Img {
  self.style.flex_grow = 0.0
  self.style.flex_shrink = 0.0
  self
}

///|
/// 圆角：图片（包括 `Cover` 超出元素的部分）裁剪到元素的圆角矩形以内。
pub fn Img::rounded(
  self : Img,
  radius : Float,
  shape~ : @scene.CornerShape = Circular,
) -> Img {
  self.style.corner_radii = @scene.Corners::all(radius)
  self.style.corner_shape = shape
  self
}

///|
pub fn Img::object_fit(self : Img, fit : ObjectFit) -> Img {
  self.fit = fit
  self
}

///|
pub impl IntoElement for Img with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend Img with IntoElement::{into_any}

///|
pub impl Element for Img with fn request_layout(self, window) {
  // 布局要用原图尺寸；宽高都定了的（或者给了一边和宽高比）等到看得见时才加载
  let sized = match (self.style.width, self.style.height) {
    (Auto, Auto) => false
    (Auto, _) | (_, Auto) => self.style.aspect_ratio is Some(_)
    _ => true
  }
  let size = if sized && !(self.source is Rgba(..)) {
    window.known_image_size(self.key, self.source)
  } else {
    window.load_image_size(self.key, self.source)
  }
  self.size = size
  self.entry = None
  self.placeholder = match window.images.entries.get(self.key) {
    Some(entry) if entry.error is Some(_) => self.fallback
    Some(entry) if self.loading is Some(_) &&
      !entry.has_pixels() &&
      window.image_waited_long(entry) => self.loading
    _ => None
  }
  self.overlay = size is Some(_) && !sized
  if self.placeholder is Some(child) && !self.overlay {
    return window.request_layout(self.style, [child.request_layout(window)])
  }
  let shrink = self.shrink
  let ratio = self.style.aspect_ratio
  window.request_measured_layout(
    self.style,
    (known_width, known_height, available_width, _) => {
      match size {
        None => (known_width.unwrap_or(0.0), known_height.unwrap_or(0.0))
        Some((w, natural)) => {
          let h = match ratio {
            Some(ratio) => w / ratio
            None => natural
          }
          match (known_width, known_height) {
            (Some(kw), Some(kh)) => (kw, kh)
            (Some(kw), None) => (kw, kw * h / w)
            (None, Some(kh)) => (kh * w / h, kh)
            (None, None) =>
              if !shrink {
                (w, h)
              } else {
                match available_width {
                  Definite(aw) if aw < w => (aw, aw * h / w)
                  // 最小内容宽度按 0 算，图片才能在 flex 行里缩窄
                  MinContent => (0.0, 0.0)
                  _ => (w, h)
                }
              }
          }
        }
      }
    },
    // 加载完成后尺寸变了，测量结果不能沿用
    key="img\u{1}" +
      self.key +
      (if shrink { "\u{1}s" } else { "" }) +
      (match ratio {
        Some(ratio) => "\u{1}r\{ratio}"
        None => ""
      }) +
      (match size {
        Some((w, h)) => "\u{1}\{w}x\{h}"
        None => ""
      }),
  )
}

///|
/// 按 `bounds` 摆放时要多大的像素；还没有布局尺寸时是 `None`。
fn Img::target(
  self : Img,
  bounds : @scene.Bounds,
  window : Window,
) -> @image.Target? {
  let { width, height, .. } = bounds
  if width <= 0.0 && height <= 0.0 {
    return None
  }
  match (self.size, self.fit) {
    (Some((w, h)), _) => {
      let fitted = self.fit.fit_natural(bounds, w, h)
      Some(window.image_target(fitted.width, fitted.height, true))
    }
    // 按原尺寸摆放，元素的大小说明不了什么：不减半
    (None, None) => Some({ width: 1.0e9, height: 1.0e9, cover: true, })
    (None, fit) => {
      let cover = fit is (Fill | Cover) || width <= 0.0 || height <= 0.0
      Some(window.image_target(width, height, cover))
    }
  }
}

///|
pub impl Element for Img with fn prepaint(self, bounds, window) {
  if window.image_visible(bounds) {
    let entry = window.use_image(
      self.key,
      self.source,
      self.target(bounds, window),
    )
    self.entry = Some(entry)
    if self.loading is Some(_) && self.placeholder is None {
      window.image_waited_long(entry) |> ignore
    }
  }
  if window.a11y_on {
    window.a11y_image(self.alt, self.decorative, bounds)
  }
  let index = if window.inspecting {
    window.inspect_record(Image, bounds, enter=true)
  } else {
    -1
  }
  if self.placeholder is Some(child) {
    if self.overlay {
      child.layout_as_root(
        LayoutRoot::new(),
        Definite(bounds.width),
        Definite(bounds.height),
        window,
      )
      |> ignore
    }
    child.prepaint_at(bounds.x, bounds.y, window)
  }
  if index >= 0 {
    window.inspect_exit(index)
  }
}

///|
pub impl Element for Img with fn paint(self, bounds, window) {
  if self.placeholder is Some(child) {
    child.paint(window)
    return
  }
  guard self.size is Some((width, height)) && self.entry is Some(entry) else {
    return
  }
  window.with_content_mask(
    bounds,
    () => window.draw_image(entry, self.fit.fit_natural(bounds, width, height)),
    corner_radii=self.style.corner_radii,
    corner_shape=self.style.corner_shape,
  )
}
