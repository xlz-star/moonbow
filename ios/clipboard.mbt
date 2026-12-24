// iOS 的多格式剪贴板：文字、HTML、图片和自定义元数据；不能写文件。

///|
#borrow(kind, data)
extern "C" fn clipboard_put(kind : String, data : Bytes) = "gpui_ios_clipboard_put"

///|
extern "C" fn clipboard_commit() = "gpui_ios_clipboard_commit"

///|
extern "C" fn clipboard_types() -> String = "gpui_ios_clipboard_types"

///|
#borrow(kind)
extern "C" fn clipboard_data(kind : String) -> Bytes = "gpui_ios_clipboard_data"

///|
extern "C" fn clipboard_has_image() -> Bool = "gpui_ios_clipboard_has_image"

///|
fn read_data(kind : String) -> Bytes? {
  let raw = clipboard_data(kind)
  if raw.is_empty() {
    None
  } else {
    Some(raw[1:].to_owned())
  }
}

///|
/// HTML 前面的编码声明，见桌面端的 `desktop_io.mbt`。
let html_charset : String = "<meta charset=\"utf-8\">"

///|
fn install_clipboard(app : @ui.App) -> Unit {
  app.set_clipboard_media(image=() => read_data("public.png"))
  app.set_clipboard_backend({
    supports: format => !(format is Files),
    write: (item, done) => {
      if item.text is Some(text) {
        clipboard_put("public.utf8-plain-text", @utf8.encode(text))
      }
      if item.html is Some(html) {
        clipboard_put("public.html", @utf8.encode(html_charset + html))
      }
      if item.image is Some(Png(png)) {
        clipboard_put("public.png", png)
      }
      for name, data in item.metadata {
        clipboard_put(name, data)
      }
      clipboard_commit()
      done(None)
    },
    formats: () => {
      let formats : Array[@ui.ClipboardFormat] = []
      if app.clipboard_has_text() {
        formats.push(Text)
      }
      let types = clipboard_types()
        .split("\n")
        .map(t => t.to_owned())
        .to_array()
      if types.contains("public.html") {
        formats.push(Html)
      }
      if clipboard_has_image() {
        formats.push(Image)
      }
      for name in types {
        if !name.is_empty() &&
          !["public.", "com.apple.", "dyn."]
          .iter()
          .any(prefix => name.has_prefix(prefix)) {
          formats.push(Custom(name))
        }
      }
      formats
    },
    read_html: () => {
      read_data("public.html").map(data => {
        let html = @utf8.decode_lossy(data)
        html.strip_prefix(html_charset).unwrap_or(html[:]).to_owned()
      })
    },
    read_metadata: read_data,
  })
}
