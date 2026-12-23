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
}

///|
/// 解码缓存的键。
pub fn ImageSource::cache_key(self : ImageSource) -> String {
  match self {
    File(path) => "file:" + path
    Data(key~, ..) => "data:" + key
    Rgba(key~, ..) => "rgba:" + key
  }
}

///|
/// 图片在窗口里的状态。
priv enum ImageState {
  /// 在后台线程解码，`started` 是开始的时间（`App::now`）
  Loading(BackgroundTask, started~ : Double)
  /// 登记进了图集：编号和第 0 层的像素尺寸
  Loaded(id~ : Int32, width~ : Int32, height~ : Int32)
  /// 解不出来；记下原因，不再重试
  Failed(String)
}

///|
/// 加载超过这么久（毫秒）才显示 `Img::loading` 给的元素，避免很快就加载完的
/// 图片先闪一下加载提示（与 GPUI 的 `LOADING_DELAY` 相同）。
let loading_delay : Double = 200.0

///|
/// 图片的状态，第一次用到时开始加载。文件和编码数据交给后台线程解码
/// （1920x1280 的 JPEG 约 10 ms），解完后窗口重绘；`Rgba` 只做预乘和
/// mipmap，直接在当前线程完成。
fn Window::image_state(self : Window, source : ImageSource) -> ImageState {
  let key = source.cache_key()
  if self.images.get(key) is Some(state) {
    return state
  }
  let state = match source {
    Rgba(width~, height~, pixels~, ..) =>
      self.register_image(@image.from_rgba(width, height, pixels)) catch {
        @image.ImageError(reason~) => Failed(reason)
      }
    File(path) => self.decode_in_background(key, @image.decode_file_job(path))
    Data(bytes~, ..) =>
      self.decode_in_background(key, @image.decode_job(bytes[:]))
  }
  self.images.set(key, state)
  state
}

///|
fn Window::register_image(self : Window, data : @scene.ImageData) -> ImageState {
  Loaded(id=self.atlas.insert_image(data), width=data.width, height=data.height)
}

///|
fn Window::decode_in_background(
  self : Window,
  key : String,
  job : @background.Job,
) -> ImageState {
  let task = self.app.spawn_background(job, (job, _) => {
    let state = self.register_image(@image.take(job)) catch {
      @image.ImageError(reason~) => Failed(reason)
    }
    self.images.set(key, state)
    self.refresh()
  })
  Loading(task, started=self.app.now())
}

///|
/// 图片还在加载，并且已经超过 `loading_delay`。还没到时请求在到点时重绘。
fn Window::image_loading_long(self : Window, source : ImageSource) -> Bool {
  guard self.image_state(source) is Loading(_, started~) else { return false }
  let at = started + loading_delay
  if self.app.now() >= at {
    true
  } else {
    self.request_frame_at(at)
    false
  }
}

///|
/// 图片的像素尺寸，第一次调用时开始加载。还在加载或解不出来时返回 `None`，
/// 原因见 `image_error`。
pub fn Window::image_size(
  self : Window,
  source : ImageSource,
) -> (Int32, Int32)? {
  match self.image_state(source) {
    Loaded(width~, height~, ..) => Some((width, height))
    _ => None
  }
}

///|
/// 图片解码失败的原因；还没加载、正在加载或加载成功时返回 `None`。
pub fn Window::image_error(self : Window, source : ImageSource) -> String? {
  match self.images.get(source.cache_key()) {
    Some(Failed(reason)) => Some(reason)
    _ => None
  }
}

///|
/// 把整张图片缩放到 `bounds`（逻辑像素）画出来，受当前裁剪区域限制。还在
/// 加载或解不出来时什么也不画。
pub fn Window::paint_image(
  self : Window,
  source : ImageSource,
  bounds : @scene.Bounds,
) -> Unit {
  guard self.image_state(source) is Loaded(id~, ..) else { return }
  self.scene.insert_image(
    @scene.ImageSprite::new(
      self.device(bounds),
      id,
      content_mask=self.device_mask(),
    ),
  )
}

///|
/// 释放图片占用的内存和 GPU 纹理，还在后台解码的取消掉；之后再用到时重新
/// 加载。图片默认在窗口存活期间一直保留，不再显示的大图可以用它释放。
pub fn Window::release_image(self : Window, source : ImageSource) -> Unit {
  let key = source.cache_key()
  match self.images.get(key) {
    Some(Loading(task, ..)) => task.cancel()
    Some(Loaded(id~, ..)) => self.atlas.remove_image(id)
    _ => ()
  }
  self.images.remove(key)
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
  let iw = Float::from_int(width)
  let ih = Float::from_int(height)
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
/// 图片元素。没给尺寸时取图片的像素尺寸（按逻辑像素），只给宽或高时按宽高比
/// 算出另一边；摆放方式见 `ObjectFit`，默认 `Contain`（与 GPUI 一致）。
/// `shrink_to_fit` 让图片不超出父元素的宽度。
///
/// 文件和编码数据在后台线程解码。加载超过 200 ms 后显示 `loading` 给的元素，
/// 解不出来时（原因见 `Window::image_error`）显示 `fallback` 给的元素；没给或
/// 还没到时什么也不画：给了尺寸的占住尺寸，没给的按 0 算，加载完再撑开。
struct Img {
  source : ImageSource
  style : Style
  mut fit : ObjectFit
  mut size : (Int32, Int32)?
  mut loading : AnyElement?
  mut fallback : AnyElement?
  /// 本帧代替图片显示的元素
  mut placeholder : AnyElement?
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
    style: Style::new(),
    fit: Contain,
    size: None,
    loading: None,
    fallback: None,
    placeholder: None,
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
/// 解不出来时代替图片显示的元素，摆在图片元素里面。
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
  let size = window.image_size(self.source)
  self.size = size
  self.placeholder = match size {
    Some(_) => None
    None =>
      if window.image_error(self.source) is Some(_) {
        self.fallback
      } else if self.loading is Some(_) &&
        window.image_loading_long(self.source) {
        self.loading
      } else {
        None
      }
  }
  if self.placeholder is Some(child) {
    return window.request_layout(self.style, [child.request_layout(window)])
  }
  let shrink = self.shrink
  window.request_measured_layout(
    self.style,
    (known_width, known_height, available_width, _) => {
      match size {
        None => (known_width.unwrap_or(0.0), known_height.unwrap_or(0.0))
        Some((iw, ih)) => {
          let w = Float::from_int(iw)
          let h = Float::from_int(ih)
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
      self.source.cache_key() +
      (if shrink { "\u{1}s" } else { "" }) +
      (match size {
        Some((w, h)) => "\u{1}\{w}x\{h}"
        None => ""
      }),
  )
}

///|
pub impl Element for Img with fn prepaint(self, bounds, window) {
  if window.a11y_on {
    window.a11y_image(self.alt, self.decorative, bounds)
  }
  let index = if window.inspecting {
    window.inspect_record(Image, bounds, enter=true)
  } else {
    -1
  }
  if self.placeholder is Some(child) {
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
  guard self.size is Some((width, height)) else { return }
  window.with_content_mask(
    bounds,
    () => window.paint_image(self.source, self.fit.fit(bounds, width, height)),
    corner_radii=self.style.corner_radii,
    corner_shape=self.style.corner_shape,
  )
}
