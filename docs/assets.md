# 应用资源和字体

图片、字体、文案、数据文件在 `moonbow.json` 里声明，`mb run`、`mb build` 把它们放进各平台的安装包，图片用 `@ui.ImageSource::asset` 显示，其他内容用 `xlz-star/moonbow/assets` 包同步读取。debug、profile、release 都一样。

## 快速开始

`mb create` 的新项目已经声明了 `assets/` 目录。放进图片和字体后：

```json
{
  "version": "1.0.0+1",
  "assets": ["assets/"],
  "fonts": [
    { "family": "Brand", "files": ["assets/fonts/brand-regular.ttf", "assets/fonts/brand-bold.ttf"] }
  ]
}
```

在 `moon.pkg` 里导入 `"xlz-star/moonbow/assets"`：

```moonbit
///|
pub fn mount(window : @ui.Window, app : @ui.App) -> Unit {
  @assets.register_fonts(app)
  window.set_root(app.new_entity(_ => Home::new()))
}

///|
fn title() -> @ui.Div {
  @ui.div()
  .flex_row()
  .font_family("Brand")
  // 2 倍屏上显示的是 assets/icons/2.0x/logo.png
  .child(@ui.img(@ui.ImageSource::asset("icons/logo.png")).size(40.0))
  .child(@assets.load_text("title.txt").unwrap_or(""))
}
```

只显示图片时不用导入 `assets` 包。图片的尺寸、加载失败和缓存见[图片](images.md)。

## 声明

| 字段 | 写法 |
| --- | --- |
| `assets` | 目录或文件的列表。目录连同子目录整个打包，跳过点开头的文件、`Thumbs.db` 和 `desktop.ini`；点开头的文件要打包就单独写出来 |
| `fonts` | 字体族的列表。`family` 是代码里用的名字，`files` 是 `.ttf`、`.otf` 或 `.ttc` 文件，不必再写进 `assets`。字重和斜体取自字体文件本身 |

路径都相对应用根目录，用 `/` 分隔。以下情况构建时报错，并指出是哪一条声明，有多处时一次列全：

- 路径不存在，或者大小写和磁盘上的不一致（在 macOS 上能找到，到 Linux 上构建就找不到了）；
- 绝对路径，`..` 跑出应用目录，或者符号链接指到了应用目录以外；
- 同名冲突：两个文件的资源名相同或只差大小写，一个资源的名字是另一个的目录，同一张图有两份相同倍率的文件，两条字体声明的 `family` 相同；
- 字体文件不是 `.ttf`、`.otf` 或 `.ttc`。WOFF 要先转换。

## 资源名

资源名相对 `assets/` 目录，和开发期的 `@mbwatch.asset_bytes`、`@mbwatch.resource` 是同一套规则。声明在 `assets/` 以外的文件用相对应用根目录的路径：

| 文件 | 资源名 |
| --- | --- |
| `assets/icons/logo.png` | `icons/logo.png` |
| `data/cities.json` | `data/cities.json` |

名字可以有中文和空格，统一按 Unicode 的 NFC 形式匹配。绝对路径、`..` 和反斜杠都不是资源名，读取时返回 `None`。

## 分辨率

同一张图的高分辨率版本放在旁边的倍率目录里，和 Flutter 一样：

```
assets/icons/logo.png        1 倍，40×40
assets/icons/2.0x/logo.png   2 倍，80×80
assets/icons/3.0x/logo.png   3 倍，120×120
```

代码里只写 `icons/logo.png`。`@ui.ImageSource::asset` 按窗口的缩放自动选，窗口换到别的显示器时跟着换。没给尺寸的图片按像素尺寸除以倍率布局，上面三份都占 40×40。

选择的规则：有正好的一档就用它；在两档之间时，缩放低于 2 取大的，否则取近的，一样近取小的；超出范围取两端。1 倍图可以不放。

自己读取内容时，把窗口的缩放系数（`Window::scale`）作为 `scale` 传给 `load`。在 `render` 里取这个值：第一帧之前窗口还不知道自己在哪块屏幕上，得到的总是 1。`resolve` 只选不读，返回选中的名字和倍率：

```moonbit
if @assets.resolve("icons/logo.png", scale=window.scale()) is Some((name, scale)) {
  // name 是 "icons/2.0x/logo.png"，scale 是 2；80 像素宽的图占 40 个逻辑像素
}
```

## 接口

| 函数 | 作用 |
| --- | --- |
| `load(name, scale? = 1.0) -> Bytes?` | 同步读取。没有声明过时返回 `None`。每次都重新读，反复用的内容自己保存 |
| `load_text(name) -> String?` | 按 UTF-8 读文字，去掉 BOM。不是 UTF-8 时返回 `None` |
| `resolve(name, scale? = 1.0) -> (String, Float)?` | 选出变体，返回名字和倍率 |
| `register_fonts(app)` | 把声明的字体注册到 `app.text_system()`。启动时调用一次 |
| `revision() -> Int32` | 资源换过几次，只在开发会话里变化。自己缓存读出来的内容时用它判断要不要重新读，`ImageSource::asset` 的图片不用管 |
| `install(manifest, read)` | 改由 `read` 提供资源，开发会话用它，测试也可以用 |

注册后的字体按 `family` 使用，字体自带的族名也仍然可用。和系统字体重名时用声明的。`monospace` 表示系统的等宽字体，不能用作 `family`。

在 `main` 或挂载根视图时开始读取资源，不要放在顶层 `let` 里：开发会话要到创建 `@ui.App` 时才接管资源。

`moon test` 和 `mb test` 不打包应用，读不到声明的资源。测试里用 `install` 放进要用的内容：

```moonbit
@assets.install(
  { "version": 1, "files": { "title.txt": "title.txt" }, "fonts": [] },
  _ => Some(b"hello"),
)
```

## 打包到哪里

资源放在名为 `moonbow_assets` 的目录里，每次构建都和声明同步，不再声明的文件会清掉。

| 平台 | 位置 | 已有工程要改什么 |
| --- | --- | --- |
| Android | APK、AAB 的 `assets/`，由 mb 生成的 `:moonbow` 模块带入 | 不用改 |
| iOS | 应用包根目录，由工程的“Build MoonBit”阶段放入，之后由 Xcode 签名 | 不用改 |
| 鸿蒙 | `entry` 模块的 `rawfile/` | 不用改。`ohos/.gitignore` 里没有 `entry/src/main/resources/rawfile/moonbow_assets/` 时会提示加上 |
| macOS | 可执行文件旁边；`scripts/app/macos.sh` 做成 `.app` 时放进 `Contents/Resources` | |
| Windows、Linux | 可执行文件旁边，分发时一起带上 | |
| Web | 静态目录里 | |

`moonbow_assets/manifest.json` 是清单，记录资源名对应的文件。名字只有普通 ASCII 字符的放在 `files/` 下，路径和资源名一样；其余的（中文、空格、下划线或点开头的目录、`.gz` 等）放在 `named/` 下，用资源名的摘要命名。各平台的打包工具会丢掉或改动这类名字，例如 Android 会忽略下划线开头的目录、把 `.gz` 解压改名。要核对某个资源在不在包里，先看清单。

直接用 `moon run` 启动的桌面程序不经过 mb，旁边没有资源，`load` 返回 `None`。

### Web

浏览器不能同步读文件，所以页面在启动 wasm 之前取回声明的全部资源，下载量计入首屏时间。大文件和不一定用到的内容不要声明，自己按需请求。

任何一个资源取不到，应用都不会启动，页面上显示是哪个文件、什么原因。自己写页面时，`start({ assets: "地址/manifest.json" })` 指定清单的位置，`assets: false` 不加载；清单返回 404 时按没有资源处理。

### 自定义构建脚本

`mobile_script` 调用框架的 `scripts/app/<平台>.sh` 时不用另外处理。自己打包时，把资源同步到安装包对应的位置，目录名必须是 `moonbow_assets`：

```sh
node "$MOONBOW_ROOT/scripts/lib/assets.cjs" sync "$MOONBOW_APP_ROOT" <目标目录>/moonbow_assets
```

iOS 的 MoonBit 代码编进静态库 target 时，这个 target 没有资源目录，构建会给出警告和资源所在的位置，要自己在签名之前复制到应用包的根目录。编进嵌入的 framework 时放在 framework 里，读取时按代码所在的位置找。

## 开发期

`mb run --watch` 时保存资源立刻生效，不重新构建，也不丢状态。字体在启动时注册，换了字体文件会自动重启应用，按[开发快照](../cli/README.md#资源和重启恢复)恢复状态。声明写错时终端和应用窗口显示原因，改好保存后继续。

只有声明过的资源能用 `@assets` 读到，和正式构建一致。`@mbwatch.asset_bytes` 能读 `assets/` 下的全部文件，但只在开发会话里有。
