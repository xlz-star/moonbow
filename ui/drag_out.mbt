// 把窗口里的东西拖到别的应用。和应用内拖放（`drag_drop.mbt`）是同一次拖动：
//
// ```
// div()
//   .id("row")
//   .on_drag(file_drag, row, (row, _, _, app) => preview(row, app))
//   .drag_out(file_drag, (row, _, _) => Some(DragOut::new(files=[row.path])))
// ```
//
// 流程：
//
// 1. 元素按 `on_drag` 的规则开始拖动。指针越过窗口边缘时调用 `drag_out` 给的函数取内容，
//    交给宿主开始系统拖放（`App::set_drag_out` 登记的函数）；窗口里的预览收起，之后跟着
//    指针的是系统画的预览图。`immediately` 时一开始拖动就交给系统。
// 2. 指针回到这个应用的任何一个窗口时，宿主照系统拖进文件的方式送 `Entered`，应用内的拖动
//    恢复：`on_drag_move`、`drag_over`、`on_drop` 照常工作，载荷还是原来的值。再出去又停下。
// 3. 松手后宿主用 `DragOutRequest::finish` 报告结果。放在自己的窗口里按应用内放下处理，
//    结果是 `Returned`。
//
// 平台不支持时（没有登记宿主函数，或宿主报告 `Refused`）应用内的拖动照常继续，监听者收到一次
// `Unsupported`。

///|
/// 拖出去时才生成内容的文件。
pub(all) struct FilePromise {
  /// 文件名，不含目录；目标位置有同名文件时由接收方改名
  name : String
  /// 生成文件内容。放下之后接收方来取时在主线程调用，最多一次；期间界面停住，要花很久的导出
  /// 应该先在后台生成好文件，再按路径拖出。出错时目标位置不留下文件，监听者收到 `FileFailed`
  content : () -> Bytes raise
}

///|
pub fn FilePromise::new(
  name : String,
  content : () -> Bytes raise,
) -> FilePromise {
  { name, content, }
}

///|
/// 拖出去时跟着指针的预览图。
pub(all) struct DragImage {
  image : ClipboardImage
  /// 显示尺寸，逻辑像素
  width : Float
  height : Float
  /// 指针在图里的位置，逻辑像素
  hotspot : Point
}

///|
/// 拖出去的内容，同一份东西的几种格式，接收方挑自己认识的。
pub(all) struct DragOut {
  text : String?
  html : String?
  /// 位图数据，画图、文档类的应用接收；要在文件管理器里得到图片文件，用 `files` 或 `promises`
  image : ClipboardImage?
  /// 已有的文件、文件夹的绝对路径
  files : Array[String]
  /// 放下时才生成的文件
  promises : Array[FilePromise]
  /// 应用自定义的元数据，同 `ClipboardItem::metadata`
  metadata : Map[String, Bytes]
  /// 预览图；`None` 时用系统的默认样子
  preview : DragImage?
  /// 允许接收方移动文件（移动后原来的文件由接收方删除）；默认只能复制
  allow_move : Bool
}

///|
pub fn DragOut::new(
  text? : String,
  html? : String,
  image? : ClipboardImage,
  files~ : Array[String] = [],
  promises~ : Array[FilePromise] = [],
  metadata~ : Map[String, Bytes] = Map([]),
  preview? : DragImage,
  allow_move~ : Bool = false,
) -> DragOut {
  let item = ClipboardItem::new(text?, html?, image?, files~, metadata~)
  {
    text: item.text,
    html: item.html,
    image: item.image,
    files: item.files,
    promises,
    metadata: item.metadata,
    preview,
    allow_move,
  }
}

///|
/// 往外拖的进展，`Div::drag_out` 的监听者收到。除 `FileFailed` 外都是最后一个事件，一次拖动
/// 只有一个。
#derive(Eq, Debug)
pub(all) enum DragOutEvent {
  /// 接收方复制了内容
  Copied
  /// 接收方移动了内容
  Moved
  /// 没有放下（按了 Escape，或接收方不要），窗口关闭时也是
  Cancelled
  /// 拖回来放在自己的窗口里，已经按应用内拖放处理
  Returned
  /// 平台不支持往外拖，或者系统没有接受这次拖动；应用内的拖动照常继续
  Unsupported
  /// `FilePromise::content` 出错，参数是文件名和原因；可能在最后一个事件之前或之后
  FileFailed(name~ : String, message~ : String)
}

///|
/// 宿主报告的系统拖放的结果。
#derive(Eq, Debug)
pub(all) enum DragOutResult {
  Copied
  Moved
  Cancelled
  /// 系统没有开始这次拖放。左键还按着时回到应用内的拖动，已经松开时按取消算
  Refused
}

///|
/// 元素上 `Div::drag_out` 的设置，拖动开始后跟着 `AnyDrag`。
priv struct DragOutSource {
  key : Int32
  content : (Window, App) -> DragOut?
  on_event : (DragOutEvent, Window, App) -> Unit
  immediately : Bool
  /// `ClipboardImage::to_png`。从这里取，没用 `Div::drag_out` 的应用就不会链接 PNG 编码器
  to_png : (ClipboardImage) -> Bytes raise
}

///|
/// 正在进行的系统拖放。
priv struct DragOutSession {
  /// 应用内的拖动：指针在自己的窗口外时先收在这里
  drag : AnyDrag
  /// 开始拖动的窗口
  window : Window
  on_event : (DragOutEvent, Window, App) -> Unit
  /// 已经在自己的窗口里放下
  mut returned : Bool
  /// 系统还没开始拖放，左键就已经松开
  mut released : Bool
}

///|
/// 一次系统拖放的内容，交给宿主。
pub struct DragOutRequest {
  /// 除文件承诺外的内容，图片一定是 `Png`
  item : ClipboardItem
  /// 放下时才生成的文件的名字，内容用 `DragOutRequest::read_promise` 取
  promises : Array[String]
  /// 预览图，图片一定是 `Png`
  preview : DragImage?
  allow_move : Bool
  priv app : App
  priv session : DragOutSession
  /// 还没生成过的内容，取过之后是 `None`
  priv contents : Array[(() -> Bytes raise)?]
}

///|
/// 让 `on_drag` 的拖动可以拖到别的应用。`kind` 和 `on_drag` 的相同，一个元素只能调用一次。
///
/// 指针越过窗口边缘时调用 `content` 取要拖出去的内容，返回 `None` 时留在窗口里。
/// `immediately` 为真时一开始拖动就交给系统：窗口最大化、全屏，或者被别的窗口盖住一部分时，
/// 指针到不了自己的窗口边缘，用它才拖得出去；代价是窗口里不画 `on_drag` 的预览视图，全程用
/// `DragOut::preview`。
///
/// 结果由 `on_event` 收到。在自己的窗口里放下时和没有 `drag_out` 一样，仍由 `on_drop` 处理。
pub fn[T] Div::drag_out(
  self : Div,
  kind : DragType[T],
  content : (T, Window, App) -> DragOut?,
  on_event~ : (DragOutEvent, Window, App) -> Unit = (_, _, _) => (),
  immediately~ : Bool = false,
) -> Div {
  let dnd = self.dnd()
  if dnd.out is Some(_) {
    abort("同一个元素上不能调用两次 drag_out")
  }
  dnd.out = Some({
    key: kind.id,
    content: (window, app) => {
      match kind.value {
        Some(value) => content(value, window, app)
        None => None
      }
    },
    on_event,
    immediately,
    to_png: image => image.to_png(),
  })
  self
}

///|
/// 接入系统拖放，平台层调用。`start` 开始一次系统拖放，结束时调用 `DragOutRequest::finish`；
/// 开始不了时用 `Refused` 结束。`start` 在分发鼠标事件的更新里调用，不能在里面阻塞。
pub fn App::set_drag_out(
  self : App,
  start : (DragOutRequest, Window) -> Unit,
) -> Unit {
  self.drag_out_start = Some(start)
}

///|
/// 这个平台能不能把东西拖到别的应用。
pub fn App::can_drag_out(self : App) -> Bool {
  self.drag_out_start is Some(_)
}

///|
/// 应用内的拖动刚开始，或者指针移动到 `position`：该交给系统时交出去。
fn Window::update_drag_out(
  self : Window,
  position : Point,
  starting~ : Bool = false,
) -> Unit {
  let app = self.app
  guard app.active_drag is Some(drag) &&
    drag.out is Some(out) &&
    app.drag_out is None else {
    return
  }
  if !(starting && out.immediately) {
    let (width, height) = self.viewport_size()
    if position.x >= 0.0 &&
      position.y >= 0.0 &&
      position.x < width &&
      position.y < height {
      return
    }
  }
  guard app.drag_out_start is Some(start) else {
    drag.out = None
    (out.on_event)(Unsupported, self, app)
    return
  }
  guard (out.content)(self, app) is Some(content) else {
    // 这次没有能拖出去的内容，不再每次移动都问
    drag.out = None
    return
  }
  let (image, preview) = (
    content.image.map(image => Png((out.to_png)(image))),
    content.preview.map(preview => {
      ..preview,
      image: Png((out.to_png)(preview.image)),
    }),
  ) catch {
    e => {
      println("Moonbow: 拖出的图片无效：\{e}")
      drag.out = None
      (out.on_event)(Unsupported, self, app)
      return
    }
  }
  let session : DragOutSession = {
    drag,
    window: self,
    on_event: out.on_event,
    returned: false,
    released: false,
  }
  app.active_drag = None
  app.drag_out = Some(session)
  self.mouse_exited()
  self.refresh()
  start(
    {
      item: {
        text: content.text,
        html: content.html,
        image,
        files: content.files,
        metadata: content.metadata,
      },
      promises: content.promises.map(promise => promise.name),
      preview,
      allow_move: content.allow_move,
      app,
      session,
      contents: content.promises.map(promise => Some(promise.content)),
    },
    self,
  )
}

///|
/// 生成第 `index` 个承诺的文件的内容，接收方来取时由宿主在主线程调用。出错时返回 `None`，
/// 监听者收到 `FileFailed`；每个文件只生成一次，再取也返回 `None`。
pub fn DragOutRequest::read_promise(
  self : DragOutRequest,
  index : Int32,
) -> Bytes? {
  guard self.contents.get(index) is Some(Some(content)) else { return None }
  self.contents[index] = None
  self.app.update(() => {
    Some(content()) catch {
      e => {
        (self.session.on_event)(
          FileFailed(name=self.promises[index], message=e.to_string()),
          self.session.window,
          self.app,
        )
        None
      }
    }
  })
}

///|
/// 内容生成好了，但写到目标位置时失败，宿主在主线程调用。
pub fn DragOutRequest::report_failure(
  self : DragOutRequest,
  index : Int32,
  message : String,
) -> Unit {
  guard self.promises.get(index) is Some(name) else { return }
  self.app.update(() => {
    (self.session.on_event)(
      FileFailed(name~, message~),
      self.session.window,
      self.app,
    )
  })
}

///|
/// 这次拖动还没有结果。
pub fn DragOutRequest::is_active(self : DragOutRequest) -> Bool {
  self.app.drag_out is Some(current) && physical_equal(current, self.session)
}

///|
/// 系统拖放结束，宿主在主线程调用，只有第一次有效。
pub fn DragOutRequest::finish(
  self : DragOutRequest,
  result : DragOutResult,
) -> Unit {
  let app = self.app
  let session = self.session
  guard self.is_active() else { return }
  app.update(() => {
    app.drag_out = None
    let event : DragOutEvent = if result is Refused && !session.released {
      // 按键还按着，回到应用内的拖动
      session.drag.out = None
      app.active_drag = Some(session.drag)
      session.window.refresh()
      Unsupported
    } else {
      session.end_drag()
      if session.returned {
        Returned
      } else {
        match result {
          Moved => Moved
          Copied => Copied
          _ => Cancelled
        }
      }
    }
    (session.on_event)(event, session.window, app)
  })
}

///|
/// 交给系统的拖动还没开始就松开了左键，鼠标松开时调用：系统会拒绝开始，不能再恢复应用内的
/// 拖动。
fn App::release_drag_out(self : App) -> Unit {
  if self.drag_out is Some(session) {
    session.released = true
  }
}

///|
/// 应用内的拖动结束：放下的元素没有取走载荷时清理它。
fn DragOutSession::end_drag(self : DragOutSession) -> Unit {
  let app = self.window.app
  if app.active_drag is Some(drag) && physical_equal(drag, self.drag) {
    app.active_drag = None
  }
  // 载荷已经交给放下的元素时，清理过一次，再清理无害
  if !self.returned {
    (self.drag.clear)()
  }
  app.refresh_windows()
}

///|
/// 开始拖动的窗口关闭了：还在进行的系统拖放按取消算，宿主之后报告的结果作废。
fn App::abandon_drag_out(self : App, window : Window) -> Unit {
  guard self.drag_out is Some(session) && physical_equal(session.window, window) else {
    return
  }
  self.drag_out = None
  session.end_drag()
  self.update(() => (session.on_event)(Cancelled, window, self))
}

///|
/// 系统拖放回到自己的窗口里时，用应用内的拖动代替系统拖进来的文件。返回 `false` 表示这是从
/// 别处拖来的，按普通的文件拖放处理。
fn Window::return_drag_out(self : Window, event : FileDropEvent) -> Bool {
  let app = self.app
  guard app.drag_out is Some(session) else { return false }
  match event {
    Entered(position~, ..) | Pending(position~) => {
      if app.active_drag is None && !session.returned {
        app.active_drag = Some(session.drag)
      }
      self.dispatch_mouse_event(Move({ position, modifiers: self.modifiers, }))
    }
    Submit(position~, ..) => {
      if app.active_drag is None && !session.returned {
        app.active_drag = Some(session.drag)
      }
      session.returned = true
      // 松开时结束拖动、清理载荷，见 `dispatch_mouse_event`
      self.dispatch_mouse_event(
        Up({ button: Left, position, modifiers: self.modifiers, }),
      )
      self.refresh()
    }
    Exited => {
      if app.active_drag is Some(drag) && physical_equal(drag, session.drag) {
        app.active_drag = None
      }
      self.mouse_exited()
      self.refresh()
    }
  }
  true
}
