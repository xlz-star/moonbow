// 应用目录：应用数据、缓存、文档和临时文件各放在哪里，相当于 Flutter 的
// path_provider。怎么选见 docs/storage.md。
//
// 每次调用都向系统查询，不缓存，目录不存在就建好再返回。界面启动前后都能用。
// mooncakes 上的目录包（justjavac/dirs、moonrockz/directories）只从环境变量推断桌面端
// 的位置，没有移动端，也不走系统接口（文档目录被重定向时会给错），所以自己写。

///|
/// 取不到应用目录的原因。
#derive(Eq, Debug)
pub(all) suberror PathError {
  /// 平台没有应用目录（浏览器）
  Unsupported
  /// 桌面端还没有应用标识，见 `set_app_id`
  MissingAppId
  /// 应用标识不能当目录名，规则见 `set_app_id`
  InvalidAppId(String)
  /// 系统没有给出目录，带上说明
  Unavailable(String)
  /// 目录不存在，也建不出来
  CreateFailed(path~ : String, reason~ : String)
}

///|
pub impl Show for PathError with fn output(self, logger) {
  logger.write_string(
    match self {
      Unsupported => "这个平台没有应用目录"
      MissingAppId =>
        "没有应用标识，无法确定应用目录：请在启动时调用 @paths.set_app_id(\"com.example.app\")，或用 --define MOONBOW_APP_ID=com.example.app 构建"
      InvalidAppId(id) =>
        "应用标识 \"\{id}\" 无效：只能用字母、数字、点、连字符和下划线，以字母或数字开头，不以点结尾，最多 100 个字符"
      Unavailable(reason) => reason
      CreateFailed(path~, reason~) => "无法创建目录 \{path}：\{reason}"
    },
  )
}

///|
// 浏览器端不区分种类，一律不支持
#warnings("-unused_constructor")
priv enum Kind {
  Data
  Cache
  Documents
  Temporary
}

///|
/// 应用在代码里设置的标识。
let explicit_app_id : Ref[String?] = Ref(None)

///|
/// 设置应用标识，例如 `com.example.notes`。桌面端的目录按它分开，要在第一次取目录
/// （包括 `@prefs.open`）之前设置，发布后不要再改，否则找不到以前的数据。移动端的目录
/// 本来就是应用私有的，不看这个标识。
///
/// 桌面端依次使用：这里设置的标识；构建时的常量 `MOONBOW_APP_ID`（`@appinfo.constant`，
/// 用 `--define` 传入）；macOS `.app` 包的 Bundle ID。都没有时取目录报 `MissingAppId`。
///
/// 标识只能包含字母、数字、点、连字符和下划线，以字母或数字开头，不以点结尾，最多
/// 100 个字符；不合规则时取目录报 `InvalidAppId`。
pub fn set_app_id(id : String) -> Unit {
  explicit_app_id.val = Some(id)
}

///|
/// 应用数据：用户不直接打开、需要一直保留的文件，例如数据库和设置。
///
/// iOS、macOS 是 `Library/Application Support`，Android 是 `getFilesDir`，鸿蒙是
/// `filesDir`，Windows 是 `%APPDATA%`，Linux 是 `$XDG_DATA_HOME`。桌面端再加一层应用标识。
pub fn data_dir() -> String raise PathError {
  directory(Data)
}

///|
/// 缓存：删掉后能重新得到的文件。系统空间不足时可能清理它，读取时要容忍文件不在。
///
/// iOS、macOS 是 `Library/Caches`，Android 是 `getCacheDir`，鸿蒙是 `cacheDir`，Windows
/// 是 `%LOCALAPPDATA%`，Linux 是 `$XDG_CACHE_HOME`。桌面端再加一层应用标识。
pub fn cache_dir() -> String raise PathError {
  directory(Cache)
}

///|
/// 文档：用户自己创建的内容。
///
/// 桌面端是用户的“文档”文件夹下以应用标识命名的目录，用户看得到；macOS 第一次访问时
/// 系统会征求用户同意。iOS 是 `Documents`，应用开启文件共享后用户能在“文件”里看到。
/// Android 和鸿蒙没有对应的公共目录，用应用数据目录下的 `documents`。
pub fn documents_dir() -> String raise PathError {
  directory(Documents)
}

///|
/// 临时文件：只在这次运行中使用，系统随时可能清理。应用自己用完也要删。
///
/// iOS、macOS、Windows 是系统的临时目录，Linux 是 `$TMPDIR` 或 `/tmp`，鸿蒙是 `tempDir`，
/// Android 是缓存目录下的 `tmp`。桌面端再加一层应用标识。
pub fn temp_dir() -> String raise PathError {
  directory(Temporary)
}
