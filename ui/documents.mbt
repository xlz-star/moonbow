///|
/// 文件对话框的结果。
#derive(Eq, Debug)
pub(all) enum FileSelection {
  Selected(Array[String])
  Cancelled
  /// 没有可用的系统对话框
  Unavailable
}

///|
/// 文件对话框的种类。
pub(all) enum FileDialog {
  OpenFile
  OpenFiles
  OpenFolder
  OpenFolders
  /// 参数是默认的文件名，或带目录的完整路径
  SaveFile(String)
}

///|
/// 对话框里的一种文件类型。
#derive(Eq, Debug)
pub(all) struct FileFilter {
  /// 给用户看的名字（`图片`）
  name : String
  /// 不带点的扩展名（`["png", "jpg"]`）；空数组表示所有文件
  extensions : Array[String]
}

///|
pub fn FileFilter::new(name : String, extensions : Array[String]) -> FileFilter {
  { name, extensions, }
}

///|
/// 打开一次文件对话框的参数，交给平台层。
pub(all) struct FileRequest {
  dialog : FileDialog
  /// 空串时用系统的默认标题
  title : String
  /// 能选的文件类型，第一种是默认的；空数组时不限。选文件夹时没有意义
  filters : Array[FileFilter]
  /// 打开时所在的目录（绝对路径）；空串时由系统决定，通常是上次用过的目录
  directory : String
}

///|
/// 保存对话框的默认文件名，不含目录；其他对话框是空串。
pub fn FileRequest::file_name(self : FileRequest) -> String {
  match self.dialog {
    SaveFile(name) =>
      match last_separator(name) {
        Some(i) => name[i + 1:].to_owned()
        None => name
      }
    _ => ""
  }
}

///|
/// 对话框打开时所在的目录：`directory`，没有给时取 `SaveFile` 里路径的目录；都没有时是空串。
pub fn FileRequest::start_directory(self : FileRequest) -> String {
  if self.directory.is_empty() &&
    self.dialog is SaveFile(name) &&
    last_separator(name) is Some(i) {
    // 根目录下的文件保留分隔符（`/a.txt`、`C:\a.txt`）
    return if i == 0 || name.get_char(i - 1) == Some(':') {
      name[:i + 1].to_owned()
    } else {
      name[:i].to_owned()
    }
  }
  self.directory
}

///|
/// 最后一个路径分隔符的位置。反斜杠只在 Windows 的完整路径（`C:\`、`\\server`）里算分隔符，
/// 别的系统上它可以是文件名的一部分。
fn last_separator(path : String) -> Int32? {
  let windows = path.get_char(1) == Some(':') || path.has_prefix("\\\\")
  for i = path.length() - 1; i >= 0; i = i - 1 {
    if path.get_char(i) is Some(c) && (c == '/' || (windows && c == '\\')) {
      return Some(i)
    }
  }
  None
}

///|
/// 系统文件对话框。
priv struct FileDialogs {
  choose : (FileRequest) -> FileSelection
  prompt : (FileRequest, Window, (FileSelection) -> Unit) -> () -> Unit
}

///|
/// 接入系统文件对话框，平台层调用：
/// - `choose` 阻塞到用户选完；
/// - `prompt` 打开附着在窗口上的对话框后立即返回，选完时在主线程调用一次参数里的函数；返回的
///   函数关掉还开着的对话框，之后再报告的结果作废。
pub fn App::set_file_dialogs(
  self : App,
  choose~ : (FileRequest) -> FileSelection,
  prompt~ : (FileRequest, Window, (FileSelection) -> Unit) -> () -> Unit,
) -> Unit {
  self.file_dialogs = Some({ choose, prompt, })
}

///|
/// 用一个函数代替系统的文件选择，参数是对话框种类和标题。`Window::prompt_files` 也用它，结果
/// 在下一轮事件里交付。要用到文件类型、目录等参数时用 `App::set_file_dialogs`。
pub fn App::set_file_picker(
  self : App,
  picker : (FileDialog, String) -> FileSelection,
) -> Unit {
  self.set_file_dialogs(
    choose=request => picker(request.dialog, request.title),
    prompt=(request, _, done) => {
      done(picker(request.dialog, request.title))
      () => ()
    },
  )
}

///|
/// 打开文件对话框，**阻塞主线程**到用户选完，期间所有窗口都不重画；不想停住界面时用
/// `Window::prompt_files`。取消与缺少可用的系统对话框分别返回。
///
/// `directory` 是打开时所在的目录；保存时也可以把目录写在 `SaveFile` 的完整路径里。
/// `filters` 是能选的文件类型。
pub fn App::choose_files(
  self : App,
  dialog : FileDialog,
  title~ : String = "",
  filters~ : Array[FileFilter] = [],
  directory~ : String = "",
) -> FileSelection {
  match self.file_dialogs {
    Some(dialogs) => (dialogs.choose)({ dialog, title, filters, directory, })
    None => Unavailable
  }
}

///|
/// 一个打开着的文件对话框，由 `Window::prompt_files` 返回。
struct FilePrompt {
  window : Window
  mut on_result : ((FileSelection, Window, App) -> Unit)?
  /// 关掉系统对话框；`None` 表示还没打开完
  mut close : (() -> Unit)?
}

///|
/// 打开文件对话框，附着在这个窗口上（macOS 从标题栏滑出），立即返回。对话框开着时窗口照常
/// 重画，定时器和后台任务照常交付。
///
/// 用户选完后在主线程的一次更新里调用一次 `on_result`，不会在本函数返回之前调用。对话框开着
/// 时窗口关掉了，对话框跟着关闭，结果是 `Cancelled`。参数同 `App::choose_files`。
pub fn Window::prompt_files(
  self : Window,
  dialog : FileDialog,
  on_result : (FileSelection, Window, App) -> Unit,
  title~ : String = "",
  filters~ : Array[FileFilter] = [],
  directory~ : String = "",
) -> FilePrompt {
  let prompt : FilePrompt = {
    window: self,
    on_result: Some(on_result),
    close: None,
  }
  self.file_prompts.push(prompt)
  // 打开失败、测试里的假对话框会当场给出结果，留到下一轮事件再交付
  let done = (selection : FileSelection) => {
    if prompt.close is Some(_) {
      prompt.finish(selection)
    } else {
      self.app.after(0.0, _ => prompt.finish(selection)) |> ignore
    }
  }
  prompt.close = Some(
    match self.app.file_dialogs {
      Some(dialogs) if !self.disposed =>
        (dialogs.prompt)({ dialog, title, filters, directory, }, self, done)
      _ => {
        done(Unavailable)
        () => ()
      }
    },
  )
  prompt
}

///|
/// 对话框还没有结果。
pub fn FilePrompt::is_open(self : FilePrompt) -> Bool {
  self.on_result is Some(_)
}

///|
/// 关掉对话框，结果是 `Cancelled`，在返回之前交付；已经有结果时什么也不做。
pub fn FilePrompt::cancel(self : FilePrompt) -> Unit {
  guard self.is_open() else { return }
  if self.close is Some(close) {
    close()
  }
  self.finish(Cancelled)
}

///|
/// 交付结果，只有第一次有效。
fn FilePrompt::finish(self : FilePrompt, selection : FileSelection) -> Unit {
  guard self.on_result is Some(on_result) else { return }
  self.on_result = None
  let window = self.window
  window.file_prompts.retain(prompt => !physical_equal(prompt, self))
  window.app.update(() => on_result(selection, window, window.app))
}

///|
pub(all) enum SaveDecision {
  Save
  Discard
  Cancel
}

///|
/// 逐个处理未保存文档。保存失败、取消或弹出异步确认时返回 false。
/// 异步回调完成后重新检查当前文档列表，避免使用已经过期的标签页下标。
pub fn[T] can_leave_documents(
  documents : Array[T],
  dirty : (T) -> Bool,
  decide : (Int32, T) -> SaveDecision,
  save~ : (T) -> Bool = _ => false,
) -> Bool {
  for i, doc in documents {
    if dirty(doc) {
      match decide(i, doc) {
        Cancel => return false
        Discard => ()
        Save => if !save(doc) { return false }
      }
    }
  }
  true
}
