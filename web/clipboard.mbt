// 浏览器里的多格式剪贴板，JS 一侧在 `runtime/moonbow.js`。写入用异步剪贴板接口，结果由
// `EV_CLIPBOARD_DONE` 送回。网页不能随时读系统剪贴板：读到的是最近一次粘贴（粘贴事件）带来的
// 内容，或者这个页面自己写进去的。

///|
/// `kind`：0 文字，1 HTML，2 PNG，3 文件，4 自定义元数据（`name` 是格式名）。
extern "wasm" fn js_clipboard_can_write(kind : Int32, name : String) -> Int32 = "moonbow" "clipboard_can_write"

///|
/// 攒一种要写的格式。文字和 HTML 直接传，`length` 不用；PNG 和元数据是 `@jsbridge.pack_bytes`
/// 打包的字节。
extern "wasm" fn js_clipboard_put(
  kind : Int32,
  name : String,
  data : String,
  length : Int32,
) = "moonbow" "clipboard_put"

///|
extern "wasm" fn js_clipboard_commit(token : Int32) = "moonbow" "clipboard_commit"

///|
/// 一行一个：`text`、`html`、`image`、`files`、`custom:格式名`。
extern "wasm" fn js_clipboard_formats() -> String = "moonbow" "clipboard_formats"

///|
extern "wasm" fn js_clipboard_html() -> String = "moonbow" "clipboard_html"

///|
/// 粘贴的文件的 `blob:` 地址，一行一个，写法同拖进来的文件，见 `dropped_file_name`。
extern "wasm" fn js_clipboard_files() -> String = "moonbow" "clipboard_files"

///|
/// PNG 的字节数，没有图片时是 0。
extern "wasm" fn js_clipboard_image_length() -> Int32 = "moonbow" "clipboard_image_length"

///|
extern "wasm" fn js_clipboard_image() -> String = "moonbow" "clipboard_image"

///|
/// 元数据的字节数，没有时是 -1。
extern "wasm" fn js_clipboard_custom_length(name : String) -> Int32 = "moonbow" "clipboard_custom_length"

///|
extern "wasm" fn js_clipboard_custom(name : String) -> String = "moonbow" "clipboard_custom"

///|
/// 还没有结果的写入：编号 -> 完成后调用的函数。
let clipboard_writes : Map[Int32, (String?) -> Unit] = Map([])

///|
let clipboard_token : Ref[Int32] = Ref(0)

///|
fn format_kind(format : @ui.ClipboardFormat) -> (Int32, String) {
  match format {
    Text => (0, "")
    Html => (1, "")
    Image => (2, "")
    Files => (3, "")
    Custom(name) => (4, name)
  }
}

///|
fn parse_formats(text : String) -> Array[@ui.ClipboardFormat] {
  let formats : Array[@ui.ClipboardFormat] = []
  for line in text.split("\n") {
    match line {
      "text" => formats.push(Text)
      "html" => formats.push(Html)
      "image" => formats.push(Image)
      "files" => formats.push(Files)
      [.. "custom:", .. name] => formats.push(Custom(name.to_owned()))
      _ => ()
    }
  }
  formats
}

///|
fn write_clipboard(item : @ui.ClipboardItem, done : (String?) -> Unit) -> Unit {
  if item.text is Some(text) {
    js_clipboard_put(0, "", text, 0)
  }
  if item.html is Some(html) {
    js_clipboard_put(1, "", html, 0)
  }
  if item.image is Some(Png(png)) {
    js_clipboard_put(2, "", @jsbridge.pack_bytes(png), png.length())
  }
  for name, data in item.metadata {
    js_clipboard_put(4, name, @jsbridge.pack_bytes(data), data.length())
  }
  clipboard_token.val += 1
  clipboard_writes[clipboard_token.val] = done
  js_clipboard_commit(clipboard_token.val)
}

///|
fn finish_clipboard_write(token : Int32, error : String) -> Unit {
  guard clipboard_writes.get(token) is Some(done) else { return }
  clipboard_writes.remove(token)
  done(if error.is_empty() { None } else { Some(error) })
}

///|
fn install_clipboard(app : @ui.App) -> Unit {
  app.set_clipboard_media(
    image=() => {
      let length = js_clipboard_image_length()
      if length == 0 {
        None
      } else {
        Some(@jsbridge.unpack_bytes(js_clipboard_image(), length))
      }
    },
    files=() => {
      let text = js_clipboard_files()
      if text.is_empty() {
        []
      } else {
        text.split("\n").map(path => path.to_owned()).collect()
      }
    },
  )
  app.set_clipboard_backend({
    supports: format => {
      let (kind, name) = format_kind(format)
      js_clipboard_can_write(kind, name) != 0
    },
    write: write_clipboard,
    formats: () => parse_formats(js_clipboard_formats()),
    read_html: () => {
      if parse_formats(js_clipboard_formats()).contains(Html) {
        Some(js_clipboard_html())
      } else {
        None
      }
    },
    read_metadata: name => {
      let length = js_clipboard_custom_length(name)
      if length < 0 {
        None
      } else {
        Some(@jsbridge.unpack_bytes(js_clipboard_custom(name), length))
      }
    },
  })
}
