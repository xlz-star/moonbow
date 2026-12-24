// 桌面三个平台共用的一层：多格式剪贴板、文件对话框、拖到别的应用、键盘布局。原生实现在
// `macos_transfer.c`、`windows_io.h.inc`、`linux_io.h.inc`，函数和约定相同；说明见
// `docs/clipboard-and-files.md`。
//
// 约定：
// - `window` 在 macOS 上是内容视图的指针，在 Windows、Linux 上是 SDL 的窗口编号；
// - 要写进剪贴板或拖出去的内容先用 `io_item_reset`、`io_item_put` 逐项交给原生层；
// - 文件对话框、拖放的结果和布局变化从宿主事件队列来：`file_dialog`（对话框编号）、
//   `drag_out`（`copied`、`moved`、`cancelled`）、`drag_file_failed`（`序号\t原因`）、
//   `keyboard_layout`。

///|
extern "C" fn io_item_reset() = "gpui_io_item_reset"

///|
/// `kind`：0 文字，1 HTML，2 PNG，3 文件路径，4 自定义元数据，5 承诺的文件名，6 预览图。
/// `name` 是路径、文件名或格式名，以 0 结尾。
#borrow(name, data)
extern "C" fn io_item_put(kind : Int32, name : Bytes, data : Bytes) = "gpui_io_item_put"

///|
/// 把交给原生层的内容写进剪贴板，返回错误信息，成功时为空。
extern "C" fn io_clipboard_write() -> Bytes = "gpui_io_clipboard_write"

///|
/// 剪贴板里的格式，一行一个。
extern "C" fn io_clipboard_formats() -> Bytes = "gpui_io_clipboard_formats"

///|
/// 没有时为空；有时第一个字节之后是内容。
extern "C" fn io_clipboard_html() -> Bytes = "gpui_io_clipboard_html"

///|
#borrow(name)
extern "C" fn io_clipboard_custom(name : Bytes) -> Bytes = "gpui_io_clipboard_custom"

///|
/// 打开对话框并阻塞到选完，结果的格式见 `decode_dialog_result`。
#borrow(request)
extern "C" fn io_dialog_run(request : Bytes) -> Bytes = "gpui_io_dialog_run"

///|
/// 打开附着在窗口上的对话框，立即返回；打不开时返回 `false`。
#borrow(request)
extern "C" fn io_dialog_open(
  id : Int32,
  window : UInt64,
  request : Bytes,
) -> Bool = "gpui_io_dialog_open"

///|
extern "C" fn io_dialog_result(id : Int32) -> Bytes = "gpui_io_dialog_result"

///|
extern "C" fn io_dialog_close(id : Int32) = "gpui_io_dialog_close"

///|
/// 开始拖动交给原生层的内容，尺寸和热点是预览图的，逻辑像素。左键已经松开、系统不接受时返回
/// `false`。
extern "C" fn io_drag_start(
  window : UInt64,
  allow_move : Bool,
  width : Double,
  height : Double,
  hot_x : Double,
  hot_y : Double,
) -> Bool = "gpui_io_drag_start"

///|
/// 窗口要关闭了，放弃从它开始的拖动。
extern "C" fn io_drag_cancel(window : UInt64) = "gpui_io_drag_cancel"

///|
/// 接收方来取承诺的文件时，原生层在主线程同步调用 `callback`（参数是序号），返回 1 之前用
/// `io_promise_data` 交出内容。
#borrow(call_closure)
#owned(callback)
extern "C" fn io_install_promise(
  call_closure : FuncRef[((Int32) -> Int32, Int32) -> Int32],
  callback : (Int32) -> Int32,
) = "gpui_io_install_promise"

///|
#borrow(data)
extern "C" fn io_promise_data(data : Bytes) = "gpui_io_promise_data"

///|
/// Windows 的拖放阻塞主线程，期间每隔一会儿调用 `callback`，让窗口照常处理事件和重画。
#borrow(call_closure)
#owned(callback)
extern "C" fn io_install_turn(
  call_closure : FuncRef[(() -> Unit) -> Unit],
  callback : () -> Unit,
) = "gpui_io_install_turn"

///|
/// `标识\n显示名`，拿不到时为空。
extern "C" fn io_keyboard_layout() -> Bytes = "gpui_io_keyboard_layout"

///|
extern "C" fn io_observe_keyboard_layout() = "gpui_io_observe_keyboard_layout"

// ---- 内容 ----

///|
/// 写 HTML 时在前面加的编码声明：`text/html` 没有约定编码，不写时有的应用按 Latin-1 读。
/// Chrome 写剪贴板时也这样做。
let html_charset : String = "<meta charset=\"utf-8\">"

///|
fn put_item(item : @ui.ClipboardItem) -> Unit {
  io_item_reset()
  let none = c_string("")
  if item.text is Some(text) {
    io_item_put(0, none, @utf8.encode(text))
  }
  if item.html is Some(html) {
    io_item_put(
      1,
      none,
      if @host.WINDOWS {
        cf_html(html)
      } else {
        @utf8.encode(html_charset + html)
      },
    )
  }
  if item.image is Some(Png(png)) {
    io_item_put(2, none, png)
  }
  for path in item.files {
    io_item_put(3, c_string(path), b"")
  }
  for name, data in item.metadata {
    io_item_put(4, c_string(name), data)
  }
}

///|
/// Windows 的 `HTML Format`：UTF-8 的内容前面有一段说明各部分字节位置的头。
fn cf_html(fragment : String) -> Bytes {
  let before = "<html><body>\r\n<!--StartFragment-->"
  let after = "<!--EndFragment-->\r\n</body></html>"
  let number = (n : Int32) => n.to_string().pad_start(10, '0')
  let header = (start : Int32, open : Int32, close : Int32, end : Int32) => {
    "Version:0.9\r\nStartHTML:\{number(start)}\r\nEndHTML:\{number(end)}\r\n" +
    "StartFragment:\{number(open)}\r\nEndFragment:\{number(close)}\r\n"
  }
  // 数字都是定长的，头的长度和内容无关；头和两边的标签都是 ASCII，字节数就是长度
  let start = header(0, 0, 0, 0).length()
  let open = start + before.length()
  let close = open + @utf8.encode(fragment).length()
  @utf8.encode(
    header(start, open, close, close + after.length()) +
    before +
    fragment +
    after,
  )
}

///|
/// 取出 `HTML Format` 里的片段；头不完整时返回去掉头的全部内容。
fn cf_html_fragment(data : Bytes) -> String {
  let field = (name : String) => {
    let key = @utf8.encode(name + ":")
    guard find_bytes(data, key) is Some(at) else { return None }
    let mut n = 0
    let mut digits = 0
    for i in (at + key.length())..<data.length() {
      let c = data[i].to_int()
      if c < 48 || c > 57 || digits > 9 {
        break
      }
      n = n * 10 + c - 48
      digits += 1
    }
    if digits > 0 && n <= data.length() {
      Some(n)
    } else {
      None
    }
  }
  match (field("StartFragment"), field("EndFragment")) {
    (Some(start), Some(end)) if start <= end =>
      @utf8.decode_lossy(data[start:end])
    _ => {
      let start = find_bytes(data, b"<").unwrap_or(0)
      @utf8.decode_lossy(data[start:]).trim_end(chars="\u{0}").to_owned()
    }
  }
}

///|
fn find_bytes(data : Bytes, pattern : Bytes) -> Int32? {
  for i in 0..<=(data.length() - pattern.length()) {
    let mut j = 0
    while j < pattern.length() && data[i + j] == pattern[j] {
      j += 1
    }
    if j == pattern.length() {
      return Some(i)
    }
  }
  None
}

// ---- 剪贴板 ----

///|
/// 去掉表示“有内容”的第一个字节。
fn present(raw : Bytes) -> Bytes? {
  if raw.is_empty() {
    None
  } else {
    Some(raw[1:].to_owned())
  }
}

///|
fn decode_formats(raw : Bytes) -> Array[@ui.ClipboardFormat] {
  let formats : Array[@ui.ClipboardFormat] = []
  for line in @utf8.decode_lossy(raw).split("\n") {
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
fn read_clipboard_html() -> String? {
  present(io_clipboard_html()).map(data => {
    if @host.WINDOWS {
      return cf_html_fragment(data)
    }
    // 有的 X11 应用给 UTF-16 的 HTML，以字节序标记开头
    let html = if data is [0xFF, 0xFE, .. rest] {
      @utf16.decode_lossy(rest, endianness=Little)
    } else {
      @utf8.decode_lossy(data)
    }
    html.strip_prefix(html_charset).unwrap_or(html[:]).to_owned()
  })
}

///|
fn clipboard_backend() -> @ui.ClipboardBackend {
  {
    supports: _ => true,
    write: (item, done) => {
      put_item(item)
      let error = @utf8.decode_lossy(io_clipboard_write())
      done(if error.is_empty() { None } else { Some(error) })
    },
    formats: () => decode_formats(io_clipboard_formats()),
    read_html: read_clipboard_html,
    read_metadata: name => present(io_clipboard_custom(c_string(name))),
  }
}

// ---- 文件对话框 ----

///|
fn dialog_json(request : @ui.FileRequest) -> Bytes {
  let kind = match request.dialog {
    OpenFile => "open"
    OpenFiles => "open_many"
    OpenFolder => "folder"
    OpenFolders => "folders"
    SaveFile(_) => "save"
  }
  let filters = request.filters.map(filter => {
    Json::object({
      "name": Json::string(filter.name),
      "extensions": Json::array(filter.extensions.map(Json::string)),
    })
  })
  c_string(
    Json::object({
      "kind": Json::string(kind),
      "title": Json::string(request.title),
      "directory": Json::string(request.start_directory()),
      "name": Json::string(request.file_name()),
      "filters": Json::array(filters),
    }).stringify(),
  )
}

///|
/// 第一个字节 0 取消、1 选中、其余不可用；选中时后面是以 0 结尾的各个路径。
fn decode_dialog_result(raw : Bytes) -> @ui.FileSelection {
  match raw.get(0) {
    Some(0) => Cancelled
    Some(1) => {
      let paths = decode_file_paths(raw[1:].to_owned())
      if paths.is_empty() {
        Unavailable
      } else {
        Selected(paths)
      }
    }
    _ => Unavailable
  }
}

// ---- 接到应用 ----

///|
/// 桌面宿主和原生层之间的状态：等结果的文件对话框，和正在进行的拖放。
priv struct DesktopIo {
  app : @ui.App
  mut next_dialog : Int32
  dialogs : Map[Int32, (@ui.FileSelection) -> Unit]
  mut drag : @ui.DragOutRequest?
}

///|
/// 登记剪贴板、文件对话框、拖放和键盘布局。`window_of` 给出窗口在原生层的编号；`start_drag`
/// 决定什么时候开始系统拖放：macOS 当场开始，Windows 的拖放会阻塞，要推迟到本轮事件之后。
fn DesktopIo::install(
  app : @ui.App,
  window_of~ : (@ui.Window) -> UInt64?,
  start_drag~ : (() -> Unit) -> Unit,
) -> DesktopIo {
  let io : DesktopIo = { app, next_dialog: 0, dialogs: Map([]), drag: None, }
  app.set_clipboard_backend(clipboard_backend())
  app.set_file_dialogs(
    choose=request => decode_dialog_result(io_dialog_run(dialog_json(request))),
    prompt=(request, window, done) => {
      io.next_dialog += 1
      let id = io.next_dialog
      guard window_of(window) is Some(native) &&
        io_dialog_open(id, native, dialog_json(request)) else {
        done(Unavailable)
        return () => ()
      }
      io.dialogs[id] = done
      () => {
        if io.dialogs.contains(id) {
          io.dialogs.remove(id)
          io_dialog_close(id)
        }
      }
    },
  )
  app.set_drag_out((request, window) => {
    guard window_of(window) is Some(native) else {
      request.finish(Refused)
      return
    }
    start_drag(() => io.start_drag(request, native))
  })
  io_install_promise((callback, index) => callback(index), index => {
    match io.drag {
      Some(request) if request.read_promise(index) is Some(data) => {
        io_promise_data(data)
        1
      }
      _ => 0
    }
  })
  io.refresh_layout()
  io_observe_keyboard_layout()
  io
}

///|
fn DesktopIo::start_drag(
  self : DesktopIo,
  request : @ui.DragOutRequest,
  window : UInt64,
) -> Unit {
  // 等待开始期间已经结束（窗口关了）
  guard request.is_active() else { return }
  put_item(request.item)
  for name in request.promises {
    io_item_put(5, c_string(name), b"")
  }
  let mut size = (0.0, 0.0)
  let mut hotspot = (0.0, 0.0)
  if request.preview is Some(preview) && preview.image is Png(png) {
    io_item_put(6, c_string(""), png)
    size = (preview.width.to_double(), preview.height.to_double())
    hotspot = (preview.hotspot.x.to_double(), preview.hotspot.y.to_double())
  }
  // 接收方可能在拖动结束之后才来取文件，留到下一次拖动
  self.drag = Some(request)
  if !io_drag_start(
      window,
      request.allow_move,
      size.0,
      size.1,
      hotspot.0,
      hotspot.1,
    ) {
    request.finish(Refused)
  }
}

///|
fn DesktopIo::refresh_layout(self : DesktopIo) -> Unit {
  let text = @utf8.decode_lossy(io_keyboard_layout())
  self.app.set_keyboard_layout(
    if text.is_empty() {
      None
    } else {
      let (id, name) = split_event(text)
      Some({ id, name, })
    },
  )
}

///|
/// 处理宿主事件队列里属于这一层的事件，返回是不是。
fn DesktopIo::handle(self : DesktopIo, kind : String, payload : String) -> Bool {
  match kind {
    "file_dialog" =>
      if parse_decimal(payload) is Some(id) {
        let id = id.to_int()
        let selection = decode_dialog_result(io_dialog_result(id))
        if self.dialogs.get(id) is Some(done) {
          self.dialogs.remove(id)
          done(selection)
        }
      }
    "drag_out" =>
      if self.drag is Some(request) {
        request.finish(
          match payload {
            "copied" => Copied
            "moved" => Moved
            _ => Cancelled
          },
        )
      }
    "drag_file_failed" =>
      if self.drag is Some(request) &&
        payload.find("\t") is Some(i) &&
        parse_decimal(payload[:i].to_owned()) is Some(index) {
        request.report_failure(index.to_int(), payload[i + 1:].to_owned())
      }
    "keyboard_layout" => self.refresh_layout()
    _ => return false
  }
  true
}
