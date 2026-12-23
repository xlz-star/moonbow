///|
/// 当前运行的操作系统。字体文件在哪里、默认字体是什么、拿什么当回退字体都因
/// 系统而异；平台常量由 `build.js` 生成（见 `host`）。
#warnings("-unused_constructor")
priv enum HostOs {
  Apple
  Ios
  Android
  Ohos
  Win32
  Linux
}

///|
#warnings("-unused_value")
let current_os : HostOs = if @host.IOS {
  Ios
} else if @host.ANDROID {
  Android
} else if @host.OHOS {
  Ohos
} else if @host.MACOS {
  Apple
} else if @host.WINDOWS {
  Win32
} else {
  Linux
}

///|
/// moon_cosmic 回退字体时按系统挑候选族名（见它的 `FallbackProfile`）。
///
/// 直接对平台常量取值，不 `match current_os`：顶层 `let` 的枚举值再被 `match` 读取，
/// 会让 moonc 的 wasm-gc 调试构建在链接时崩溃（复现见 docs/host-web.md）。
fn host_fallback_profile() -> @cosmic.FallbackProfile {
  if @host.IOS || @host.MACOS {
    MacOS
  } else if @host.WINDOWS {
    Windows
  } else {
    Unix
  }
}

///|
/// 界面语言（BCP 47 标签）对应的汉字地区：`ja`、`ko`、`zh-HK`、`zh-TW`，其他语言按简体
/// 中文 `zh-CN`。
fn han_locale(tag : String) -> String {
  let parts = tag.to_lower().split("-").map(part => part.to_owned()).to_array()
  match parts[0] {
    "ja" => "ja"
    "ko" => "ko"
    "zh" | "yue" =>
      if parts.contains("hans") {
        "zh-CN"
      } else if parts.contains("hk") ||
        parts.contains("mo") ||
        (parts[0] == "yue" && !parts.contains("cn")) {
        "zh-HK"
      } else if parts.contains("hant") || parts.contains("tw") {
        "zh-TW"
      } else {
        "zh-CN"
      }
    _ => "zh-CN"
  }
}
