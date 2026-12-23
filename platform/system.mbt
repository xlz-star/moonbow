///|
/// 以 0 结尾的 UTF-8，传给 C。
fn c_string(text : String) -> Bytes {
  let out = Buffer()
  out.write_bytesview(@utf8.encode(text))
  out.write_byte(b'\x00')
  out.to_bytes()
}

///|
extern "C" fn native_clipboard_png() -> Bytes = "gpui_mbt_clipboard_png"

///|
extern "C" fn native_clipboard_files() -> Bytes = "gpui_mbt_clipboard_files"

///|
extern "C" fn native_preferred_languages() -> Bytes = "gpui_mbt_preferred_languages"

///|
#borrow(title, body)
extern "C" fn native_notify(title : Bytes, body : Bytes) = "gpui_mbt_notify"

///|
#borrow(text)
extern "C" fn native_badge(text : Bytes) = "gpui_mbt_badge"

///|
extern "C" fn native_attention(critical : Int32) = "gpui_mbt_attention"

///|
/// 系统剪贴板里的 PNG。macOS 和 Windows 还会转换系统位图。必须在主线程调用。
pub fn clipboard_image() -> Bytes? {
  let png = native_clipboard_png()
  if png.length() == 0 {
    None
  } else {
    Some(png)
  }
}

///|
/// 系统剪贴板里的本地文件路径，没有时返回空数组。
/// 必须在主线程调用。
pub fn clipboard_files() -> Array[String] {
  decode_file_paths(native_clipboard_files())
}

///|
fn decode_file_paths(raw : Bytes) -> Array[String] {
  let paths = []
  let mut start = 0
  for i in 0..<raw.length() {
    if raw[i] == b'\x00' {
      if i > start {
        paths.push(@utf8.decode(raw[start:i]) catch { _ => "" })
      }
      start = i + 1
    }
  }
  paths.retain(path => !path.is_empty())
  paths
}

///|
/// 系统最优先的语言（`ar-EG`、`zh-Hans-CN` 这样的标签），读不到时为空字符串。
pub fn preferred_language() -> String {
  preferred_languages().get(0).unwrap_or("")
}

///|
/// 系统的全部语言偏好（从高到低，`zh-Hans-CN`、`en-US` 这样的标签），读不到时为空数组。
/// 交给 `@ui.App::set_system_locale_tags`。
pub fn preferred_languages() -> Array[String] {
  // `SDL_PREFERRED_LOCALES` 是 SDL 的覆盖开关，设了就照它
  if @host.LINUX && @env.get_env_var("SDL_PREFERRED_LOCALES") is None {
    return posix_preferred_languages(@env.get_env_var)
  }
  let text = @utf8.decode(native_preferred_languages()) catch { _ => "" }
  text
  .split("\n")
  .filter(tag => !tag.is_empty())
  .map(tag => tag.to_owned())
  .collect()
}

///|
/// Linux 的语言偏好按 gettext 的规则从环境变量取（`SDL_GetPreferredLocales` 只读
/// `LANG`、`LANGUAGE`，而且 `LANG` 在前）：消息的区域设置是 `LC_ALL`、`LC_MESSAGES`、
/// `LANG` 里第一个非空的；它不是 `C`、`POSIX` 时，`LANGUAGE`（冒号分隔，从高到低）
/// 排在它前面。
fn posix_preferred_languages(lookup : (String) -> String?) -> Array[String] {
  let mut messages = None
  for name in ["LC_ALL", "LC_MESSAGES", "LANG"] {
    if lookup(name) is Some(value) && !value.is_empty() {
      messages = @i18n.Locale::parse_system(value)
      break
    }
  }
  guard messages is Some(locale) else { return [] }
  let tags = lookup("LANGUAGE")
    .unwrap_or("")
    .split(":")
    .map(tag => tag.to_owned())
    .collect()
  tags.push(locale.to_tag())
  @i18n.locales_from_system(tags).map(locale => locale.to_tag())
}

///|
/// 发一条系统通知。Linux 依赖 notify-send。必须在主线程调用。
pub fn notify(title : String, body : String) -> Unit {
  native_notify(c_string(title), c_string(body))
}

///|
/// 设置 Dock 角标，Windows 和 Linux 在标题前显示。空串清除。必须在主线程调用。
pub fn set_dock_badge(text : String) -> Unit {
  native_badge(c_string(text))
}

///|
/// 请求系统提醒用户。`critical` 为真时持续提醒到窗口获得焦点。必须在主线程调用。
pub fn request_user_attention(critical~ : Bool = false) -> Unit {
  native_attention(if critical { 1 } else { 0 })
}
