// 浏览器：`localStorage` 是同步的，改动交出来时直接写完。

///|
/// 第一个字符是状态：`0` 没有这个键，`1` 后面是内容，`2` 后面是错误说明。
extern "wasm" fn js_storage_get(key : String) -> String = "moonbow" "storage_get"

///|
/// 写入，返回错误说明，成功时为空。
extern "wasm" fn js_storage_set(key : String, value : String) -> String = "moonbow" "storage_set"

///|
/// 把 `from` 的内容改存到 `to`，返回错误说明，成功时为空。
extern "wasm" fn js_storage_move(from : String, to : String) -> String = "moonbow" "storage_move"

///|
fn location(name : String) -> String {
  "moonbow.prefs.\{name}"
}

///|
priv struct Store {
  key : String
  /// 还没写进去的内容（超出配额等），下次写入时重试
  mut unsaved : String?
}

///|
fn Store::new(key : String) -> Store {
  { key, unsaved: None, }
}

///|
/// 没有这个键时返回 `None`。
fn Store::load(self : Store) -> String? raise PrefsError {
  let reply = js_storage_get(self.key)
  match reply[0] {
    '0' => None
    '1' => Some(reply[1:].to_owned())
    _ => raise Io(reply[1:].to_owned())
  }
}

///|
fn Store::back_up(self : Store) -> String raise PrefsError {
  let backup = "\{self.key}.corrupt"
  let error = js_storage_move(self.key, backup)
  if !error.is_empty() {
    raise Io(error)
  }
  backup
}

///|
fn Store::put(
  self : Store,
  _app : @ui.App,
  text : String,
  on_error : (PrefsError) -> Unit,
) -> Unit {
  self.unsaved = Some(text)
  self.write() catch {
    error => on_error(error)
  }
}

///|
fn Store::write(self : Store) -> Unit raise PrefsError {
  guard self.unsaved is Some(text) else { return }
  let error = js_storage_set(self.key, text)
  if !error.is_empty() {
    raise Io(error)
  }
  self.unsaved = None
}

///|
/// 和原生端一样在之后的更新里回调。
fn Store::flush(
  self : Store,
  app : @ui.App,
  done : (Result[Unit, PrefsError]) -> Unit,
) -> Unit {
  let result = try self.write() catch {
    error => Err(error)
  } noraise {
    _ => Ok(())
  }
  app.after(0.0, _ => done(result)) |> ignore
}
