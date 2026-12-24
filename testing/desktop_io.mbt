// 假的系统剪贴板、异步文件对话框和系统拖放。

///|
/// 假剪贴板，存着最近一次写入的全部格式。
priv struct FakeClipboard {
  mut item : @ui.ClipboardItem
  mut supports : (@ui.ClipboardFormat) -> Bool
  /// 之后的写入都失败的原因
  mut error : String?
}

///|
fn FakeClipboard::new() -> FakeClipboard {
  { item: @ui.ClipboardItem::new(), supports: _ => true, error: None, }
}

///|
fn FakeClipboard::install(self : FakeClipboard, app : @ui.App) -> Unit {
  app.set_clipboard(() => self.item.text, text => {
    self.item = @ui.ClipboardItem::new(text~)
  })
  app.set_clipboard_media(
    image=() => {
      match self.item.image {
        Some(Png(bytes)) => Some(bytes)
        _ => None
      }
    },
    files=() => self.item.files,
  )
  app.set_clipboard_backend({
    supports: format => (self.supports)(format),
    write: (item, done) => {
      if self.error is None {
        self.item = item
      }
      done(self.error)
    },
    formats: () => self.item.formats(),
    read_html: () => self.item.html,
    read_metadata: name => self.item.metadata.get(name),
  })
}

///|
/// 假剪贴板里的内容，包括全部格式；图片是 PNG。
pub fn Tester::clipboard_item(self : Tester) -> @ui.ClipboardItem {
  self.clipboard.item
}

///|
/// 换掉假剪贴板的内容，模拟别的应用复制了几种格式。图片要给 `Png`。
pub fn Tester::set_clipboard_item(
  self : Tester,
  item : @ui.ClipboardItem,
) -> Unit {
  self.clipboard.item = item
}

///|
/// 模拟只支持一部分格式的平台（默认都支持），例如手机上 `format => format is Text`。
pub fn Tester::set_clipboard_support(
  self : Tester,
  supports : (@ui.ClipboardFormat) -> Bool,
) -> Unit {
  self.clipboard.supports = supports
}

///|
/// 之后写剪贴板都以 `error` 失败，剪贴板不动；`None` 恢复正常。
pub fn Tester::set_clipboard_error(self : Tester, error : String?) -> Unit {
  self.clipboard.error = error
}

// ---- 文件对话框 ----

///|
/// `Window::prompt_files` 打开的假对话框，一直开着，等测试回答。
pub struct FakeFilePrompt {
  request : @ui.FileRequest
  window : @ui.Window
  priv done : (@ui.FileSelection) -> Unit
  priv env : Env
}

///|
fn Env::open_file_prompt(
  self : Env,
  request : @ui.FileRequest,
  window : @ui.Window,
  done : (@ui.FileSelection) -> Unit,
) -> () -> Unit {
  let prompt : FakeFilePrompt = { request, window, done, env: self, }
  self.file_prompts.push(prompt)
  () => prompt.close()
}

///|
fn FakeFilePrompt::close(self : FakeFilePrompt) -> Unit {
  self.env.file_prompts.retain(prompt => !physical_equal(prompt, self))
}

///|
/// 开着的异步文件对话框（所有窗口的），按打开的顺序。被应用取消，或者窗口关闭而跟着关掉的
/// 不在里面。
pub fn Tester::file_prompts(self : Tester) -> Array[FakeFilePrompt] {
  self.env.file_prompts.copy()
}

///|
/// 用户在对话框里选完了：关掉它，把 `selection` 交给应用。已经关掉时什么也不做。
pub fn FakeFilePrompt::answer(
  self : FakeFilePrompt,
  selection : @ui.FileSelection,
) -> Unit {
  guard self.is_open() else { return }
  self.close()
  (self.done)(selection)
}

///|
/// 对话框还开着。
pub fn FakeFilePrompt::is_open(self : FakeFilePrompt) -> Bool {
  self.env.file_prompts.iter().any(prompt => physical_equal(prompt, self))
}

// ---- 拖到别的应用 ----

///|
/// 一次拖出窗口的拖动（`Div::drag_out`），测试扮演系统和接收方。
pub struct FakeDragOut {
  request : @ui.DragOutRequest
  /// 开始拖动的窗口
  source : @ui.Window
  /// 指针现在在这个应用的哪个窗口里
  priv mut inside : @ui.Window?
}

///|
/// 最近一次交给系统的拖动；还没有时为 `None`。先用 `Tester::start_gesture` 按下、移出窗口
/// 边缘。
pub fn Tester::drag_out(self : Tester) -> FakeDragOut? {
  self.env.drag_out
}

///|
/// 模拟不支持往外拖的平台。
pub fn Tester::refuse_drag_out(self : Tester) -> Unit {
  self.app.set_drag_out((request, _) => request.finish(Refused))
}

///|
/// 指针带着拖动的东西移到 `tester` 的窗口里的 `position`。
pub fn FakeDragOut::move_over(
  self : FakeDragOut,
  tester : Tester,
  position : @ui.Point,
) -> Unit {
  let window = tester.window
  if self.inside is Some(inside) && physical_equal(inside, window) {
    window.dispatch_file_drop(Pending(position~))
  } else {
    self.leave()
    self.inside = Some(window)
    window.dispatch_file_drop(Entered(paths=[], position~))
  }
  tester.pump()
}

///|
/// 指针离开这个应用的窗口。
pub fn FakeDragOut::leave(self : FakeDragOut) -> Unit {
  if self.inside is Some(window) {
    self.inside = None
    window.dispatch_file_drop(Exited)
  }
}

///|
/// 接收方来取第 `index` 个放下时才生成的文件；生成失败时为 `None`。
pub fn FakeDragOut::take_file(self : FakeDragOut, index : Int32) -> Bytes? {
  self.request.read_promise(index)
}

///|
/// 松手，结束拖动。指针在这个应用的窗口里时放在那里（先用 `move_over` 移过去）；在外面时
/// `result` 是接收方的反应。
pub fn FakeDragOut::drop(
  self : FakeDragOut,
  result : @ui.DragOutResult,
) -> Unit {
  if self.inside is Some(window) && window.mouse_position() is Some(position) {
    self.inside = None
    window.dispatch_file_drop(Submit(paths=[], position~))
  }
  self.request.finish(result)
}
