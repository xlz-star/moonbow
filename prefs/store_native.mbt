///|
/// 一个设置文件在 C 端的句柄，和进程同寿命：退出时要用它写完最后的改动。
#external
priv type RawStore

///|
#borrow(path)
extern "C" fn store_new(path : Bytes) -> RawStore = "moonbow_prefs_store_new"

///|
/// 读整个文件。`error[0]` 是系统错误码，0 是成功，-1 是文件不存在。
#borrow(error)
extern "C" fn store_read(store : RawStore, error : FixedArray[Int32]) -> Bytes = "moonbow_prefs_read"

///|
/// 把文件改名为 `.corrupt`，替换以前的备份。返回系统错误码。
extern "C" fn store_back_up(store : RawStore) -> Int32 = "moonbow_prefs_back_up"

///|
/// 换掉待写的快照。返回真时没有排队中的写盘任务，要提交一个。
#borrow(data)
extern "C" fn store_put(store : RawStore, data : Bytes) -> Bool = "moonbow_prefs_put"

///|
/// 写盘任务：写下执行那一刻最新的快照，没有待写的就什么也不做。
extern "C" fn store_job(store : RawStore) -> @background.Job = "moonbow_prefs_job"

///|
#borrow(job)
extern "C" fn job_error(job : @background.Job) -> Int32 = "moonbow_prefs_job_error"

///|
extern "C" fn native_error_text(error : Int32) -> Bytes = "moonbow_prefs_error_text"

///|
fn location(name : String) -> String raise PrefsError {
  let dir = @paths.data_dir() catch { error => raise Location(error) }
  "\{dir}/prefs.\{name}.json"
}

///|
fn system_error(error : Int32, path : String) -> PrefsError {
  Io("\{path}：\{@utf8.decode_lossy(native_error_text(error))}")
}

///|
priv struct Store {
  path : String
  raw : RawStore
}

///|
fn Store::new(path : String) -> Store {
  { path, raw: store_new(@utf8.encode(path)), }
}

///|
/// 文件不存在时返回 `None`。
fn Store::load(self : Store) -> String? raise PrefsError {
  let error = FixedArray::make(1, 0)
  let data = store_read(self.raw, error)
  match error[0] {
    // 不是合法的 UTF-8 时按空内容交给 `decode`，它会判为损坏
    0 => Some(@utf8.decode(data) catch { _ => "" })
    -1 => None
    code => raise system_error(code, self.path)
  }
}

///|
fn Store::back_up(self : Store) -> String raise PrefsError {
  let error = store_back_up(self.raw)
  if error != 0 {
    raise system_error(error, self.path)
  }
  "\{self.path}.corrupt"
}

///|
fn Store::put(
  self : Store,
  app : @ui.App,
  text : String,
  on_error : (PrefsError) -> Unit,
) -> Unit {
  if store_put(self.raw, @utf8.encode(text)) {
    self.submit(app, result => if result is Err(error) { on_error(error) })
  }
}

///|
fn Store::flush(
  self : Store,
  app : @ui.App,
  done : (Result[Unit, PrefsError]) -> Unit,
) -> Unit {
  self.submit(app, done)
}

///|
fn Store::submit(
  self : Store,
  app : @ui.App,
  done : (Result[Unit, PrefsError]) -> Unit,
) -> Unit {
  app.spawn_background(store_job(self.raw), (job, _) => {
    let error = job_error(job)
    done(if error == 0 { Ok(()) } else { Err(system_error(error, self.path)) })
  })
  |> ignore
}
