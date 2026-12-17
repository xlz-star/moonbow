///|
#borrow(title, name)
extern "C" fn macos_pick_files(
  title : Bytes,
  name : Bytes,
  save : Bool,
  multiple : Bool,
) -> Bytes = "gpui_mbt_macos_pick_files"

///|
fn choose_files(dialog : @ui.FileDialog, title : String) -> @ui.FileSelection {
  if @host.MACOS {
    let name = match dialog {
      SaveFile(name) => name
      _ => ""
    }
    let raw = macos_pick_files(
      c_string(title),
      c_string(name),
      dialog is SaveFile(_),
      dialog is OpenFiles,
    )
    if raw.is_empty() {
      return Cancelled
    }
    let paths = decode_file_paths(raw)
    return if paths.is_empty() { Unavailable } else { Selected(paths) }
  }
  match dialog {
    OpenFiles =>
      match @dialog.open_files(title=title[:]) {
        Ok({ selection: Selected(paths), .. }) => Selected(paths)
        Ok(_) => Cancelled
        Err(_) => Unavailable
      }
    _ => {
      let result = if dialog is SaveFile(name) {
        let file = @path.Path(name)
        let folder = file.dirname().to_string()
        if folder.is_empty() || folder == "." {
          @dialog.save_file(title=title[:], file_name=file.basename())
        } else {
          @dialog.save_file(
            title=title[:],
            directory=folder[:],
            file_name=file.basename(),
          )
        }
      } else {
        @dialog.open_file(title=title[:])
      }
      match result {
        Ok({ selection: Selected(path), .. }) => Selected([path])
        Ok(_) => Cancelled
        Err(_) => Unavailable
      }
    }
  }
}
