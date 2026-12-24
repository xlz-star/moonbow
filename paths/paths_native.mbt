///|
/// 系统给出的目录（UTF-8），取不到时为空。`kind`：0 应用数据、1 缓存、2 文档、3 临时。
extern "C" fn native_base(kind : Int32) -> Bytes = "moonbow_paths_base"

///|
/// `.app` 包的 Bundle ID，只有 Apple 平台有。
extern "C" fn native_bundle_id() -> Bytes = "moonbow_paths_bundle_id"

///|
/// 建目录，连同缺少的上级，权限只给当前用户；已经存在也算成功。`owned` 为真时还要求
/// 目录属于当前用户、别人不能读写。返回系统错误码，0 是成功。
#borrow(path)
extern "C" fn native_make_dir(path : Bytes, owned : Bool) -> Int32 = "moonbow_paths_make_dir"

///|
extern "C" fn native_error_text(error : Int32) -> Bytes = "moonbow_paths_error_text"

///|
extern "C" fn native_uid() -> Int32 = "moonbow_paths_uid"

///|
fn directory(kind : Kind) -> String raise PathError {
  if @host.LINUX {
    let app_id = resolve_app_id("")
    let path = xdg_dir(
      kind,
      app_id,
      native_uid(),
      name => @env.get_env_var(name),
      path => @fs.read_file_to_string(path) catch { _ => "" },
    )
    // /tmp 是所有用户共用的，别人可能抢先建好同名目录
    make_dir(path, owned=kind is Temporary)
    return path
  }
  let path = match kind {
    _ if @host.MACOS || @host.WINDOWS => {
      let app_id = resolve_app_id(@utf8.decode_lossy(native_bundle_id()))
      "\{base_dir(kind)}/\{app_id}"
    }
    // Android 和鸿蒙没有应用私有的文档目录，Android 也没有单独的临时目录
    Documents if @host.ANDROID || @host.OHOS => "\{base_dir(Data)}/documents"
    Temporary if @host.ANDROID => "\{base_dir(Cache)}/tmp"
    _ => base_dir(kind)
  }
  make_dir(path)
  path
}

///|
fn base_dir(kind : Kind) -> String raise PathError {
  if @host.ANDROID && !@jni.ready() {
    raise Unavailable(
      "Android 应用类加载器没有初始化，取不到应用目录",
    )
  }
  let (code, name) = match kind {
    Data => (0, "应用数据")
    Cache => (1, "缓存")
    Documents => (2, "文档")
    Temporary => (3, "临时")
  }
  let path = @utf8.decode_lossy(native_base(code))
  if path.is_empty() {
    raise Unavailable(
      if @host.OHOS {
        "鸿蒙宿主没有传入\{name}目录：请把 entry/src/main/ets/gpui 更新到当前框架的宿主文件，GPUIController 要在 native.start 之前调用 native.directories"
      } else {
        "系统没有给出\{name}目录"
      },
    )
  }
  @host.slashes(path).trim_end(chars="/").to_owned()
}

///|
fn make_dir(path : String, owned~ : Bool = false) -> Unit raise PathError {
  let error = native_make_dir(@utf8.encode(path), owned)
  if error != 0 {
    raise CreateFailed(
      path~,
      reason=@utf8.decode_lossy(native_error_text(error)),
    )
  }
}

///|
/// 按 `set_app_id` 说明的顺序取应用标识。`bundle_id` 是系统记录的标识，没有时为空。
fn resolve_app_id(bundle_id : String) -> String raise PathError {
  let id = if explicit_app_id.val is Some(id) {
    id
  } else if @appinfo.constant("MOONBOW_APP_ID") is Some(id) {
    id
  } else if !bundle_id.is_empty() {
    bundle_id
  } else {
    raise MissingAppId
  }
  guard valid_app_id(id) else { raise InvalidAppId(id) }
  id
}

///|
fn valid_app_id(id : String) -> Bool {
  guard id.length() is (1..<=100) && !id.has_suffix(".") else { return false }
  for i, c in id {
    guard c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9') ||
      (i > 0 && c is ('.' | '-' | '_')) else {
      return false
    }
  }
  true
}
