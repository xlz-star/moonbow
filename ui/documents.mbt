///|
pub(all) enum FileSelection {
  Selected(Array[String])
  Cancelled
  Unavailable
}

///|
pub(all) enum FileDialog {
  OpenFile
  OpenFiles
  SaveFile(String)
}

///|
pub fn App::set_file_picker(
  self : App,
  picker : (FileDialog, String) -> FileSelection,
) -> Unit {
  self.file_picker = Some(picker)
}

///|
/// 保存时可传文件名或完整路径。取消与缺少可用的系统选择器分别返回。
pub fn App::choose_files(
  self : App,
  dialog : FileDialog,
  title~ : String = "",
) -> FileSelection {
  match self.file_picker {
    Some(picker) => picker(dialog, title)
    None => Unavailable
  }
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
