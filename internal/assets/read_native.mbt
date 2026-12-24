// 原生端：资源在安装包里，或者在可执行文件旁边，见 native.c。

///|
/// `path` 是相对 moonbow_assets 的路径，以 0 结尾。读到时把 `found` 置 1。
#borrow(path, found)
extern "C" fn read_file(path : Bytes, found : FixedArray[Int32]) -> Bytes = "gpui_assets_read"

///|
fn read_packaged(path : String) -> Bytes? {
  let found : FixedArray[Int32] = [0]
  let data = read_file(@utf8.encode(path + "\u{0}"), found)
  if found[0] == 1 {
    Some(data)
  } else {
    None
  }
}

///|
fn packaged_manifest() -> String? {
  guard read_packaged("manifest.json") is Some(data) else { return None }
  Some(@utf8.decode_lossy(data))
}
