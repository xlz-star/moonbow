// 应用的版本、构建模式和编译期常量，相当于 Flutter 的 package_info 和
// `String.fromEnvironment`。值由 mb 构建时写入（见 README 的“打包与发布”）：
// 版本来自 moonbow.json 的 `version` 或 `--build-name`、`--build-number`，常量来自
// `--define`、`--define-from-file`。不经 mb 直接用 moon 构建时版本是 0.0.0+0，
// 模式是 Debug，没有常量。

///|
#derive(Eq, Debug)
pub(all) enum BuildMode {
  Debug
  Profile
  Release
}

///|
/// 输出 `debug`、`profile` 或 `release`，和 `--debug` 等选项的写法一致。
pub impl Show for BuildMode with fn output(self, logger) {
  logger.write_string(
    match self {
      Debug => "debug"
      Profile => "profile"
      Release => "release"
    },
  )
}

///|
pub fn build_mode() -> BuildMode {
  generated_mode
}

///|
/// 版本号（`x.y.z+N` 里的 `x.y.z`），iOS 的 CFBundleShortVersionString、Android 的
/// versionName、鸿蒙的 versionName。
pub fn version() -> String {
  generated_version
}

///|
/// 构建号（`x.y.z+N` 里的 `N`），iOS 的 CFBundleVersion、Android 和鸿蒙的 versionCode。
pub fn build_number() -> String {
  generated_build_number
}

///|
/// 编译期常量 `name` 的值（`--define name=值`），没有定义时是 `None`。
pub fn constant(name : String) -> String? {
  generated_constants.get(name)
}

///|
/// 全部编译期常量（副本）。
pub fn constants() -> Map[String, String] {
  generated_constants.copy()
}
