// 普通键值存储：主题、开关、上次打开的页面这类设置，相当于 Flutter 的
// shared_preferences。怎么选存储方式、多进程同时写时以谁为准，见 docs/storage.md。
//
// 打开时整份读进内存，之后读取都是同步的。改动先写内存，同一次更新里的多次改动合成一份
// 快照，更新结束时交给后台线程落盘：转入后台时数据已经在写线程手里，不依赖宿主的生命周期
// 通知；进程正常退出时等它写完（native.c）。

///|
/// 打开或写盘失败。
#derive(Debug)
pub(all) suberror PrefsError {
  /// 命名空间不合规则，见 `open`
  InvalidName(String)
  /// 取不到应用数据目录
  Location(@paths.PathError)
  /// 读写失败，带上系统的说明
  Io(String)
}

///|
pub impl Show for PrefsError with fn output(self, logger) {
  match self {
    InvalidName(name) =>
      logger.write_string(
        "设置的命名空间 \"\{name}\" 无效：只能用小写字母、数字、点、连字符和下划线，以字母或数字开头，最多 100 个字符",
      )
    Location(error) => logger.write_string("\{error}")
    Io(reason) => logger.write_string("读写设置失败：\{reason}")
  }
}

///|
#derive(Eq)
priv enum Value {
  Text(String)
  Flag(Bool)
  Integer(Int64)
  Number(Double)
  Texts(Array[String])
}

///|
/// 一个命名空间的设置。读取和修改都在内存里，立即生效；落盘在后台进行，见 `flush`。
/// 只能在主线程上使用。
struct Prefs {
  values : Map[String, Value]
  corrupted_backup : String?
  /// `memory()` 没有
  disk : Disk?
}

///|
/// 落盘的一侧。
priv struct Disk {
  store : Store
  mut app : @ui.App
  /// 内存里有还没交给 `store` 的改动
  mut stale : Bool
  mut on_error : (PrefsError) -> Unit
}

///|
/// 已经打开的命名空间，按存放位置记。同一个命名空间只有一份内存数据，两处分别打开时不会
/// 用各自的旧数据互相覆盖。
let opened : Map[String, Prefs] = Map([])

///|
/// 打开命名空间 `name`，把已有的设置读进内存；再次打开同一个返回同一份。设置存在应用数据
/// 目录的 `prefs.<name>.json`，浏览器里是 `localStorage` 的 `moonbow.prefs.<name>`。
/// 不加密，密码和令牌用 `moonbow_secure_storage`。
///
/// 名字只能用小写字母、数字、点、连字符和下划线，以字母或数字开头，最多 100 个字符。
/// 不接受大写，因为 macOS 和 Windows 的文件名不区分大小写。
///
/// 存储的内容损坏时改名留一份备份，从空的开始，见 `corrupted_backup`。读不出来（例如没有
/// 权限）时报错，不会当成空的，免得下次写入覆盖原来的数据。桌面端要先有应用标识，见
/// `@paths.set_app_id`。
pub fn open(
  app : @ui.App,
  name~ : String = "default",
) -> Prefs raise PrefsError {
  guard valid_name(name) else { raise InvalidName(name) }
  open_at(app, location(name))
}

///|
/// 只在内存里的设置，给测试用。每次调用互相独立，`flush` 同步回调。
pub fn memory() -> Prefs {
  { values: Map([]), corrupted_backup: None, disk: None, }
}

///|
fn valid_name(name : String) -> Bool {
  guard name.length() is (1..<=100) else { return false }
  for i, c in name {
    guard c is ('a'..<='z' | '0'..<='9') || (i > 0 && c is ('.' | '-' | '_')) else {
      return false
    }
  }
  true
}

///|
fn open_at(app : @ui.App, location : String) -> Prefs raise PrefsError {
  if opened.get(location) is Some(prefs) {
    if prefs.disk is Some(disk) {
      disk.app = app
    }
    return prefs
  }
  let store = Store::new(location)
  let (values, corrupted_backup) = match store.load() {
    None => (Map([]), None)
    Some(text) =>
      match decode(text) {
        Some(values) => (values, None)
        None => (Map([]), Some(store.back_up()))
      }
  }
  let prefs = {
    values,
    corrupted_backup,
    disk: Some({
      store,
      app,
      stale: false,
      on_error: error => println("Moonbow prefs: \{error}"),
    }),
  }
  opened[location] = prefs
  prefs
}

///|
/// 这次打开时发现内容损坏，返回备份的位置（文件路径，浏览器里是 `localStorage` 的键）；
/// 没有损坏时是 `None`。只保留最近一份备份。
pub fn Prefs::corrupted_backup(self : Prefs) -> String? {
  self.corrupted_backup
}

///|
/// 后台落盘失败时在主线程调用 `callback`，默认打印到标准输出。改动仍在内存里，下一次
/// 修改、`flush` 或正常退出时重试。
pub fn Prefs::on_write_error(
  self : Prefs,
  callback : (PrefsError) -> Unit,
) -> Unit {
  if self.disk is Some(disk) {
    disk.on_error = callback
  }
}

///|
/// 没有这个键，或存的不是字符串时返回 `None`。其他类型的读取相同。
pub fn Prefs::get_string(self : Prefs, key : String) -> String? {
  if self.values.get(key) is Some(Text(value)) {
    Some(value)
  } else {
    None
  }
}

///|
pub fn Prefs::get_bool(self : Prefs, key : String) -> Bool? {
  if self.values.get(key) is Some(Flag(value)) {
    Some(value)
  } else {
    None
  }
}

///|
pub fn Prefs::get_int(self : Prefs, key : String) -> Int64? {
  if self.values.get(key) is Some(Integer(value)) {
    Some(value)
  } else {
    None
  }
}

///|
/// 用 `set_int` 存的整数不会当成浮点数返回。
pub fn Prefs::get_double(self : Prefs, key : String) -> Double? {
  if self.values.get(key) is Some(Number(value)) {
    Some(value)
  } else {
    None
  }
}

///|
/// 返回的是副本，修改它不影响存储。
pub fn Prefs::get_string_list(self : Prefs, key : String) -> Array[String]? {
  if self.values.get(key) is Some(Texts(value)) {
    Some(value.copy())
  } else {
    None
  }
}

///|
/// 写入并覆盖原来的值，原来是别的类型也可以。键和值可以是任意文字。
pub fn Prefs::set_string(self : Prefs, key : String, value : String) -> Unit {
  self.set(key, Text(value))
}

///|
pub fn Prefs::set_bool(self : Prefs, key : String, value : Bool) -> Unit {
  self.set(key, Flag(value))
}

///|
/// 64 位整数，不丢精度。
pub fn Prefs::set_int(self : Prefs, key : String, value : Int64) -> Unit {
  self.set(key, Integer(value))
}

///|
pub fn Prefs::set_double(self : Prefs, key : String, value : Double) -> Unit {
  self.set(key, Number(value))
}

///|
pub fn Prefs::set_string_list(
  self : Prefs,
  key : String,
  value : Array[String],
) -> Unit {
  self.set(key, Texts(value.copy()))
}

///|
fn Prefs::set(self : Prefs, key : String, value : Value) -> Unit {
  // 界面每次重绘都可能写同样的值，不为它落盘
  if self.values.get(key) != Some(value) {
    self.values[key] = value
    self.changed()
  }
}

///|
/// 删除不存在的键没有效果。
pub fn Prefs::remove(self : Prefs, key : String) -> Unit {
  if self.values.contains(key) {
    self.values.remove(key)
    self.changed()
  }
}

///|
/// 删除这个命名空间的全部键，不影响其他命名空间。
pub fn Prefs::clear(self : Prefs) -> Unit {
  if !self.values.is_empty() {
    self.values.clear()
    self.changed()
  }
}

///|
/// 全部键，按第一次写入的顺序。
pub fn Prefs::keys(self : Prefs) -> Array[String] {
  self.values.keys().collect()
}

///|
pub fn Prefs::contains(self : Prefs, key : String) -> Bool {
  self.values.contains(key)
}

///|
/// 此前的改动全部落盘后在主线程调用 `done`，写不进去时带上原因。平时不用调用，改动会
/// 自动落盘；马上要做不能回头的事（例如重启应用）时用它确认。
pub fn Prefs::flush(
  self : Prefs,
  done : (Result[Unit, PrefsError]) -> Unit,
) -> Unit {
  match self.disk {
    None => done(Ok(()))
    Some(disk) => {
      self.save(disk)
      disk.store.flush(disk.app, done)
    }
  }
}

///|
/// 有改动：当前更新结束时交出一份快照，更新里的后续改动都算在内。
fn Prefs::changed(self : Prefs) -> Unit {
  guard self.disk is Some(disk) && !disk.stale else { return }
  disk.stale = true
  disk.app.after_update(() => self.save(disk))
}

///|
fn Prefs::save(self : Prefs, disk : Disk) -> Unit {
  // `flush` 可能已经提前交出去了
  guard disk.stale else { return }
  disk.stale = false
  disk.store.put(disk.app, encode(self.values), error => (disk.on_error)(error))
}
