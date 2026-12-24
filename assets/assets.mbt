// 打进安装包的图片、字体和数据文件。在 moonbow.json 的 `assets`、`fonts` 里声明，各平台构建时
// 随应用打包，这里同步读取。用法和各平台的位置见 docs/assets.md。

///|
pub using @bundle {install, load, load_text, resolve, revision}

///|
/// 注册 moonbow.json 的 `fonts` 声明的字体，之后 `.font_family("<family>")` 就能用。同一族的
/// 多个文件按各自的字重和斜体选用；和系统字体重名时用声明的。
///
/// 在应用启动时调用一次，放在创建根视图的地方即可，不要放进 `render`。
pub fn register_fonts(app : @ui.App) -> Unit {
  let text = app.text_system()
  for font in @bundle.fonts() {
    for file in font.files {
      let loaded = match load(file) {
        Some(data) => text.load_font_family(data, family=font.family) is Some(_)
        None => false
      }
      if !loaded {
        println(
          "Moonbow: 字体 \{font.family} 的 \{file} 读不出来，文件可能已损坏",
        )
      }
    }
  }
}
