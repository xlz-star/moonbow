// 剪贴板：一次写入可以带几种格式，粘贴的一方按需取。文字的读写（`App::read_clipboard`、
// `App::write_clipboard`）在 `app.mbt`；这里是 HTML、图片、文件和应用自定义的元数据。
//
// 平台层用 `App::set_clipboard_backend` 接入系统剪贴板。只登记了 `App::set_clipboard` 的宿主
// 只能写文字，其余格式写入时报告 `Unsupported`。没有宿主时存在进程内，各种格式都支持。

///|
/// 剪贴板内容的格式。
#derive(Eq, Hash, Debug)
pub(all) enum ClipboardFormat {
  Text
  Html
  Image
  Files
  /// 应用自定义的元数据，参数是格式名；也包括其他应用放的、框架不认识的格式
  Custom(String)
}

///|
/// 要写进剪贴板或拖出去的图片。
pub(all) enum ClipboardImage {
  /// PNG 编码的字节
  Png(Bytes)
  /// 逐行紧密排列的 RGBA8 像素，非预乘
  Rgba(width~ : Int32, height~ : Int32, pixels~ : Bytes)
}

///|
/// PNG 字节；像素先编码，像素和尺寸对不上时出错。
fn ClipboardImage::to_png(self : ClipboardImage) -> Bytes raise {
  match self {
    Png(bytes) => bytes
    Rgba(width~, height~, pixels~) => @image.encode_png(width, height, pixels)
  }
}

///|
/// 一次写进剪贴板的内容，同一份内容的几种格式。
pub(all) struct ClipboardItem {
  /// 纯文字。带了 HTML 时也应该给，粘贴的一方可能只认纯文字
  text : String?
  /// HTML 片段（`<b>粗体</b>`），不用写 `<html>`、`<body>`
  html : String?
  image : ClipboardImage?
  /// 文件、文件夹的绝对路径
  files : Array[String]
  /// 应用自定义的元数据：格式名 -> 内容
  metadata : Map[String, Bytes]
}

///|
/// 元数据的格式名用反写的域名（`com.example.editor.nodes`），免得和别的应用重名；只能有
/// 字母、数字、`.`、`-`、`_`，否则中止。
pub fn ClipboardItem::new(
  text? : String,
  html? : String,
  image? : ClipboardImage,
  files~ : Array[String] = [],
  metadata~ : Map[String, Bytes] = Map([]),
) -> ClipboardItem {
  for name, _ in metadata {
    guard is_metadata_name(name) else {
      abort(
        "剪贴板元数据的格式名只能有字母、数字、`.`、`-`、`_`：\{name}",
      )
    }
  }
  { text, html, image, files, metadata, }
}

///|
fn is_metadata_name(name : String) -> Bool {
  !name.is_empty() &&
  name
  .iter()
  .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '.' | '-' | '_'))
}

///|
/// 内容里有哪些格式。
pub fn ClipboardItem::formats(self : ClipboardItem) -> Array[ClipboardFormat] {
  let formats : Array[ClipboardFormat] = []
  if self.text is Some(_) {
    formats.push(Text)
  }
  if self.html is Some(_) {
    formats.push(Html)
  }
  if self.image is Some(_) {
    formats.push(Image)
  }
  if !self.files.is_empty() {
    formats.push(Files)
  }
  for name, _ in self.metadata {
    formats.push(Custom(name))
  }
  formats
}

///|
/// 去掉 `supports` 不通过的格式。
fn ClipboardItem::keep(
  self : ClipboardItem,
  supports : (ClipboardFormat) -> Bool,
) -> ClipboardItem {
  let metadata = Map([])
  for name, data in self.metadata {
    if supports(Custom(name)) {
      metadata[name] = data
    }
  }
  {
    text: if supports(Text) {
      self.text
    } else {
      None
    },
    html: if supports(Html) {
      self.html
    } else {
      None
    },
    image: if supports(Image) {
      self.image
    } else {
      None
    },
    files: if supports(Files) {
      self.files
    } else {
      []
    },
    metadata,
  }
}

///|
/// 写剪贴板的结果。
#derive(Eq, Debug)
pub(all) enum ClipboardWrite {
  /// 全部格式都写进去了
  Written
  /// 写进去了，但这个平台不支持的几种格式没有写
  Partial(Array[ClipboardFormat])
  /// 一种格式也不支持（或内容是空的），剪贴板没有动
  Unsupported(Array[ClipboardFormat])
  /// 写入失败的原因：图片数据不对、系统拒绝，或者浏览器没有给权限
  Failed(String)
}

///|
/// 系统剪贴板的接口，平台层实现，用 `App::set_clipboard_backend` 登记。都在主线程调用。
pub(all) struct ClipboardBackend {
  /// 能不能写这种格式
  supports : (ClipboardFormat) -> Bool
  /// 换掉剪贴板的内容。只会收到 `supports` 通过的格式，图片一定是 `Png`。写完调用一次
  /// 参数里的函数，可以晚些再调用；失败时给出原因
  write : (ClipboardItem, (String?) -> Unit) -> Unit
  /// 剪贴板里现在有哪些格式，不读内容
  formats : () -> Array[ClipboardFormat]
  read_html : () -> String?
  read_metadata : (String) -> Bytes?
}

///|
/// 没有宿主时的剪贴板：内容存在进程里。
priv struct MemoryClipboard {
  mut item : ClipboardItem
}

///|
fn MemoryClipboard::new() -> MemoryClipboard {
  { item: ClipboardItem::new(), }
}

///|
fn MemoryClipboard::backend(self : MemoryClipboard) -> ClipboardBackend {
  {
    supports: _ => true,
    write: (item, done) => {
      self.item = item
      done(None)
    },
    formats: () => self.item.formats(),
    read_html: () => self.item.html,
    read_metadata: name => self.item.metadata.get(name),
  }
}

///|
fn MemoryClipboard::png(self : MemoryClipboard) -> Bytes? {
  match self.item.image {
    Some(Png(bytes)) => Some(bytes)
    _ => None
  }
}

///|
/// 只能写文字的剪贴板：宿主只登记了 `App::set_clipboard` 时用它。
fn text_only_backend(app : App) -> ClipboardBackend {
  {
    supports: format => format is Text,
    write: (item, done) => {
      if item.text is Some(text) {
        app.write_clipboard(text)
      }
      done(None)
    },
    formats: () => {
      let formats : Array[ClipboardFormat] = []
      if app.clipboard_has_text() {
        formats.push(Text)
      }
      if app.read_clipboard_image() is Some(_) {
        formats.push(Image)
      }
      if !app.read_clipboard_files().is_empty() {
        formats.push(Files)
      }
      formats
    },
    read_html: () => None,
    read_metadata: _ => None,
  }
}

///|
/// 接入系统剪贴板的多格式读写，平台层在 `App::set_clipboard` 之后调用（它会换回只能写文字的
/// 剪贴板）。文字、图片和文件的读取仍由 `App::set_clipboard`、`App::set_clipboard_media` 登记。
pub fn App::set_clipboard_backend(
  self : App,
  backend : ClipboardBackend,
) -> Unit {
  self.clipboard_backend = Some(backend)
}

///|
fn App::clipboard_backend(self : App) -> ClipboardBackend {
  match self.clipboard_backend {
    Some(backend) => backend
    None => text_only_backend(self)
  }
}

///|
/// 这个平台能不能把 `format` 写进剪贴板。
pub fn App::can_write_clipboard(self : App, format : ClipboardFormat) -> Bool {
  (self.clipboard_backend().supports)(format)
}

///|
/// 剪贴板里现在有哪些格式，不读内容，不会触发系统的提示和授权。
pub fn App::clipboard_formats(self : App) -> Array[ClipboardFormat] {
  (self.clipboard_backend().formats)()
}

///|
/// 用 `item` 换掉剪贴板的内容，几种格式一起写。平台不支持的格式跳过，写进去的照常可用。
///
/// 结果交给 `on_done`，在当前更新结束后调用；浏览器要等用户授权，会晚一些。应用退出后内容
/// 仍在剪贴板里（Linux 上要有剪贴板管理器，见 `docs/clipboard-and-files.md`）。
pub fn App::write_clipboard_item(
  self : App,
  item : ClipboardItem,
  on_done~ : (ClipboardWrite, App) -> Unit = (_, _) => (),
) -> Unit {
  let finish = (result : ClipboardWrite) => {
    self.after_update(() => on_done(result, self))
  }
  let backend = self.clipboard_backend()
  let skipped = item.formats().filter(f => !(backend.supports)(f))
  let kept = item.keep(backend.supports)
  if kept.formats().is_empty() {
    finish(Unsupported(skipped))
    return
  }
  let png = kept.image.map(image => image.to_png()) catch {
    e => {
      finish(Failed(e.to_string()))
      return
    }
  }
  (backend.write)({ ..kept, image: png.map(bytes => Png(bytes)), }, error => {
    finish(
      match error {
        Some(message) => Failed(message)
        None => if skipped.is_empty() { Written } else { Partial(skipped) }
      },
    )
  })
}

///|
/// 读剪贴板里的 HTML 片段；没有时返回 `None`。来自别的应用的内容不可信，不要直接执行里面的
/// 脚本。
pub fn App::read_clipboard_html(self : App) -> String? {
  (self.clipboard_backend().read_html)()
}

///|
/// 读剪贴板里名为 `format` 的自定义元数据；没有时返回 `None`。
pub fn App::read_clipboard_metadata(self : App, format : String) -> Bytes? {
  (self.clipboard_backend().read_metadata)(format)
}
