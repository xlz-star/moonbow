# Moonbow CLI

用 `moonbow` 创建 MoonBit 跨平台应用，在本机或移动设备上预览界面，保存源码后热重载，再运行测试并打包。可选短命令 `mb` 提供相同的子命令和参数。

[框架与教程](https://github.com/xlz-star/moonbow) · [Mooncakes 框架包](https://mooncakes.io/docs/xlz-star/moonbow)

[安装和运行](#安装和运行) · [命令速查](#命令速查) · [开发期热重载](#开发期热重载) · [错误与恢复](#错误与恢复) · [打包](#打包) · [项目配置](#项目配置) · [接入已有移动工程](#接入已有移动工程)

## 安装和运行

安装新版 MoonBit 工具链、Node.js 和平台的 C 编译器。将 `~/.moon/bin` 加入 `PATH`。CLI 使用 Moon 的原生后端和 `moon tree --package --json`。

```sh
moon install xlz-star/moonbow-cli/cmd/moonbow
moonbow --version
moonbow doctor
moonbow create hello
cd hello
moonbow run --watch
```

看到计数器后修改 `app/counter.mbt`，保存时窗口会自动更新。按 `q` 退出。只运行一次用 `moonbow run`。如果 `mb` 没有被其他工具使用，可以单独安装短命令。

```sh
moon install xlz-star/moonbow-cli/cmd/mb
mb run -w
```

**升级 CLI** 时重新执行所用入口的 `moon install`，然后用 `moonbow --version` 或 `mb --version` 验证。两者分别安装。如果使用本地源码，在框架仓库根目录执行 `sh cli/install.sh`，它会保留已有的 `mb`。要从源码更新已安装的 Moonbow 短命令，在 `cli/` 下执行 `moon install ./cmd/mb`。

## 命令速查

`moonbow create hello` 创建项目，也可在名称合法的空目录中运行 `moonbow create .`。目录名以英文字母开头，后面可用字母、数字、连字符和下划线。创建命令不会覆盖非空目录。`app/` 包含共享的计数器界面和测试。

`--platforms` 选择要创建的平台（`desktop`、`ios`、`android`、`ohos`、`web`，逗号分隔）；不给时在终端里列出编号让你勾选，不是终端时只创建桌面端。每个平台生成 MoonBit 入口（桌面 `main/`，其他 `cmd/<平台>/`），移动端还有自己的原生工程：`ios/`（Xcode）、`android/`（Gradle）、`ohos/`（DevEco），和 Flutter 一样提交到仓库、可以随意修改。`--org com.acme` 设置应用标识的前缀。在已有应用里运行 `moonbow create --platforms android .` 补上缺的平台，已有的目录保留不动。

`doctor`、`devices` 和 `create` 可以在项目外使用。运行、构建、检查和维护命令需要在含 `moon.mod` 的应用根目录执行。用 `moonbow --help` 查看子命令，`moonbow run --help` 和 `moonbow build --help` 分别列出运行与打包参数。

| 命令 | 用途 |
|---|---|
| `moonbow doctor -d android` | 检查指定平台。省略 `-d` 时，缺少可选移动 SDK 不会导致桌面检查失败 |
| `moonbow devices` | 列出本机桌面、已启动的 iOS 模拟器和已连接的移动设备 |
| `moonbow run` | 启动默认目标，默认调试构建，`--profile`、`--release` 换模式 |
| `moonbow run --watch` | 启动开发会话，保存后热重载或增量构建。可简写为 `mb run -w` |
| `moonbow run -d ios` | 在已启动的 iOS 模拟器中运行 |
| `moonbow run -d android --device-id emulator-5554` | 选择 adb 设备，只编译设备的 ABI |
| `moonbow run -d ohos` | 在鸿蒙设备中安装并启动应用，真机需要签名，模拟器不需要 |
| `moonbow run -d web` | 构建网页并在本机起服务，默认端口 8000，用环境变量 `MOONBOW_WEB_PORT` 修改。不支持 `--watch` |
| `moonbow build apk` | 生成 Android APK。其他目标和输出路径见[打包](#打包) |
| `moonbow build apk --analyze-size` | 构建后列出各个包占的体积，见[分析体积](#分析体积) |
| `moonbow plugins` | 列出插件、原生依赖和权限，更新锁文件、移动端注册代码和 Windows `GeneratedWindowsPlugins.c/.h`。`--check` 只校验锁文件 |
| `moonbow gen-l10n` | 由 ARB 文件生成文案代码，配置写在 `l10n.yaml` 或 `moonbow.json` 的 `l10n`。`run --watch` 时自动重新生成，见[国际化](../docs/i18n.md#生成器mb-gen-l10n) |
| `moonbow check` | 在本机检查 MoonBit 代码 |
| `moonbow test` | 运行应用的 native 测试 |
| `moonbow clean` | 清理应用的 `_build/`，保留 `.moonbow/` 下的 Android 调试密钥；设置了 `build.output_dir` 时不会删除输出目录里的最终产物 |
| `moonbow config show` | 显示生效的构建、运行默认值和每个值的来源；加 `--variant 名字` 查看变体 |
| `moonbow config check` | 校验 `moonbow.json`、变体和常量文件，以及已声明的资源、链接和桌面配置 |
| `moonbow upgrade` | 通过 `moon add --upgrade` 更新当前应用的 `xlz-star/moonbow` 依赖，CLI 版本保持不变 |

`run -d`（`--device`）选择平台，`--device-id` 选择具体的移动设备。`build` 在命令后直接写目标。构建模式、版本号和编译期常量的选项 `run` 和 `build` 通用，见[打包](#打包)。

## 插件

框架 0.8.0 起，从应用入口的源码依赖中收集 `moonbow-plugin.json`。引入或升级插件后执行 `mb plugins`，审查并提交 `moonbow.plugins.lock`。`mb plugins --check` 在 CI 中检查整个应用，包括测试包。具体入口的构建只收集源码依赖。`mb build` 默认使用 release 模式，要求锁文件一致。开发构建会自动更新，传 `--locked` 可禁止更新。`mb test` 也会为原生插件设置头文件目录和链接参数。

`mb plugins` 在 macOS 和 Linux 上为已有移动工程生成宿主注册代码。第一次安装到设备仍要用 `mb build` 或 `mb run` 编译原生库。已有 Android 工程按提示在 Gradle 中引入 `:moonbow`，移除对框架 Java 目录的直接引用。iOS 的旧同步组路径由工具精确迁移。鸿蒙工程使用宿主插件时需要在 `EntryAbility` 注册并转发生命周期。Windows 桌面应用会生成 `_build/moonbow/windows/GeneratedWindowsPlugins.c/.h`，`mb build`/`mb run`/`mb test` 在当前 MSVC/SDK 环境把生成代码和插件 C 源编译为目标文件并用 `_LINK_` 链接进应用；没有 Windows 插件时宿主不启用。完整约定见[插件文档](../docs/plugins.md)。

本地插件可以放进应用的 `moon.work`。`mb run --watch` 会监听本地成员，函数体改动尝试热替换，清单、原生源码和类型变化会触发增量构建和重启。注册表依赖不参与监听。

## 开发期热重载

CLI 0.7.0 支持直接修改 `Render`、`RenderOnce`、跨包调用的辅助函数和事件闭包。正常编写 MoonBit 即可，无需为热重载添加注解。只在信任的项目中使用 `--watch`，它只能用 debug 模式，不能和 `--profile`、`--release` 同用。

### 启动开发会话

在应用根目录选择一条命令。`moonbow run --watch` 与 `mb run -w` 等效。

```sh
moonbow run -w -d desktop                         # 本机桌面
moonbow run -w -d android --device-id emulator-5554 # 换成 devices 列出的设备标识
moonbow run -w -d ios                             # 已启动的 iOS 模拟器
moonbow run -w -d ohos                            # 配置 OHOS_SIGNING_CONFIG 后运行
```

同一项目的每个平台同时只能运行一个会话。桌面使用本地文件，移动端通过 adb、iOS 模拟器容器或 hdc 传递更新，Android 和鸿蒙需要可调试的应用包。保持应用在前台。终端收到应用确认后才显示成功。CLI 会合并 160 毫秒内的连续保存，耗时从开始处理这一轮改动算起。

在运行命令的终端中直接按键。

| 按键 | 行为 |
|---|---|
| `r` | 重新加载当前源码，出错后可以重试 |
| `R` | 清除开发快照并重新部署，保留应用自己的持久数据 |
| `c` | 清屏 |
| `q` 或 `Ctrl+C` | 退出会话，关闭由 CLI 启动的桌面窗口 |

### 试改布局和事件

1. 在新建的计数器中点一次加号。保持窗口打开，编辑源项目的 `app/counter.mbt`。
2. 在 `render` 的按钮容器中交换 `.child(button(Decrement, cx))` 和 `.child(button(Reset, cx))` 的位置。保存后，重置按钮移到左边，计数仍为 1。
3. 把 `increment` 的 `count + 1` 改成 `count + 2`。保存后再点加号，计数变成 3。
4. 撤销这两处修改并保存，计数仍为 3。按 `q` 退出，运行 `moonbow test` 验证模板原有的步长。

第 2 步只需替换按钮容器中连续的三行 `.child(...)`，保留最后的逗号。

```moonbit
.child(button(Reset, cx))
.child(button(Decrement, cx))
.child(button(Increment, cx)),
```

### 哪些修改会重启

| 保存的改动 | 应用如何更新 | 状态 |
|---|---|---|
| 常见文案、颜色、字号、间距和开发资源 | 更新值并重绘 | 沿用当前进程和实体 |
| 可独立计算的简单函数，如计数器的 `increment` | CLI 自动选择可交给 QuickJS 执行的表达式 | 下次调用使用新逻辑 |
| 增删组件、条件布局、`RenderOnce`、辅助函数和点击回调 | 编译并装载兼容的原生 Render 模块 | 保留已有实体，重绘时生成新的事件回调 |
| 实体字段、顶层初始化、挂载过程、依赖、原生宿主或不兼容的签名 | 增量构建并重新部署 | 可用[开发快照](#资源和重启恢复)恢复已注册的状态 |

原生模块由 MoonBit C 后端和目标平台编译器生成。桌面需要 Clang 或 GCC，Windows 需要 `clang`。终端显示“Render 热重载完成”时，应用已在主线程切换模块。已有计时器等长期持有的闭包仍保留原来的捕获。旧模块保留到进程退出，长时间调试后可以按 `R` 释放。

CLI 在 `_build/moonbow-watch/<平台>/project/` 生成开发副本。需要时在副本中加入 `justjavac/quickjs`，用 MoonBit JS 后端编译简单表达式。请编辑源项目，副本会被覆盖。普通 `run` 和 `build` 不包含这些开发工具。`*_test.mbt` 和 `*_wbtest.mbt` 不参与热重载，修改测试后单独运行 `moonbow test`。

### 错误与恢复

可以把 `increment` 暂时改成 `count + missing_step`。保存后，应用窗口会显示 `E4021`、源文件和行列、未定义的标识符及相邻源码。多条错误可以滚动查看。错误页显示期间，点击不会触发原页面的按钮。改回 `count + 1` 并保存，错误页会自动关闭。撤销到上一次成功的版本同样有效。

| 现象 | 处理方式 |
|---|---|
| 首次构建失败，还没有窗口 | 在终端查看第一条错误。修复并保存后 CLI 会再次尝试启动 |
| 窗口显示编译、链接、模块加载或 QuickJS 执行错误 | 按提示修复后保存。环境问题解决后可按 `r` 重试当前源码 |
| 终端提示没有收到应用确认 | 把应用切回前台，检查设备标识和调试包名。进程已经退出时按 `R` 重新部署 |
| 提示找不到 `@ui.App::new()` | 在 `main/` 或 `cmd/<平台>/` 的入口中创建应用，按模板挂载根实体，并为开发副本保留 `mbwatch` 包名 |

原生崩溃或死循环可能使应用无法绘制错误页。这时请查看终端和设备日志，修复后按 `R` 重启。

### 资源和重启恢复

热替换界面和事件时无需改动源码结构。以下两个示例使用仅在开发期启用的代码。CLI 会在开发副本中启用 `// @moonbow:dev` 行和 `*.watch.mbt.in` 文件，并自动导入 `@mbwatch`。

在应用目录创建 `assets/labels.json`，写入 `{"title":"今日计数"}`。在 `render` 内、构造元素树之前加入下面两行，把 `.child("MOONBOW")` 换为 `.child(title)`。开发会话会随 JSON 的保存更新标题，普通构建使用默认值“计数器”。

```moonbit
let title = "计数器"
// @moonbow:dev let title = match @mbwatch.resource("labels.json") { { "title": String(s), .. } => s; _ => title }
```

路径相对于 `assets/`。`@mbwatch.resource` 返回解析后的 JSON 或包裹文本的 JSON 字符串，`@mbwatch.asset_bytes("logo.png")` 返回文件的原始内容。资源改变后会清空解码缓存并请求重绘。

`@mbwatch` 只在开发会话里有。正式构建也要用的图片、字体和数据，在 `moonbow.json` 里[声明](#资源和字体)后用 `@assets.load("logo.png")` 读取，资源名的规则相同，保存后同样立刻生效。

修改原生代码时会重新部署。要跨重启恢复，在挂载根实体后注册一个应用级保存函数，并在启动时读取同一会话的一次性快照。模板的计数器使用以下写法。复杂状态可在 JSON 中加入版本，恢复时按版本迁移。只保存页面、滚动偏移等可恢复的数据，避免写入凭据、敏感输入或原生句柄。

```moonbit
// @moonbow:dev let state = root.read(app)
// @moonbow:dev if @mbwatch.restore() is Number(n, ..) { state.count = n.to_int() }
// @moonbow:dev @mbwatch.checkpoint(() => Json::number(state.count.to_double()))
```

## 打包

打包流程对齐 Flutter：版本号写一次，各平台的工程由 mb 在构建前写入；构建模式、编译期常量在所有平台上一致；产物默认放在固定的 `_build/...` 路径下，可以用 `build.output_dir` 或 `--output-dir` 改输出根目录，构建结束时由统一总结列出。

| 命令 | 产物 |
|---|---|
| `moonbow build` | 当前系统的桌面应用：`_build/macos/<模式>/<名字>.app`，或 `_build/windows/<模式>/<应用名>/`、`_build/linux/<模式>/<应用名>/` 目录，见[发布桌面应用](../docs/desktop-release.md) |
| `moonbow build web` | `_build/web/<应用名>/` 静态网页目录，见 [Web 宿主](../docs/host-web.md) |
| `moonbow build apk` | `_build/android/apk/<应用名>-<模式>.apk`；`--split-per-abi` 时每个 ABI 一个 `<应用名>-<ABI>-<模式>.apk` |
| `moonbow build appbundle`（`aab`） | `_build/android/bundle/<应用名>-<模式>.aab` |
| `moonbow build ios` | `_build/ios/iphoneos/Runner.app`；`--simulator` 时在 `iphonesimulator/` |
| `moonbow build ipa` | `_build/ios/archive/Runner.xcarchive` 和 `_build/ios/ipa/<应用名>.ipa` |
| `moonbow build hap` | `_build/ohos/hap/<应用名>-<模式>.hap`，没有签名时文件名带 `-unsigned` |
| `moonbow build app` | `_build/ohos/app/<应用名>-<模式>.app`（上架华为应用市场用） |

表中的路径是默认输出目录 `_build` 下的布局，和以前完全一样。设置了输出目录后，把开头的 `_build` 换成输出目录，例如 `mb build --output-dir dist` 产出 `dist/macos/release/<名字>.app`。

桌面只支持构建当前系统的程序，三个系统的版本可以用 [GitHub Actions](../docs/desktop-release.md#用-github-actions-构建三个系统) 一起构建。Android、鸿蒙和 Web 构建在 macOS 或 Linux 上执行，iOS 构建依赖 macOS 和 Xcode。移动端构建用应用自己的 `ios/`、`android/`、`ohos/` 工程，没有时用 `moonbow create --platforms <平台> .` 生成。

### 输出目录与构建总结

最终产物的输出根目录（安装前缀）默认是应用根目录下的 `_build`。`build.output_dir`、变体里的 `build.output_dir` 和 `--output-dir` 可以修改它，优先级和其余配置一致：命令行 > 选中的变体 > `build` 段 > 内置默认。相对路径相对应用根目录，绝对路径原样使用；目录不存在时构建前自动创建，可以是指向别处的嵌套目录。输出目录不能是应用根目录、它的上级目录、文件系统根目录，也不能是已经存在的文件，这些情况和空路径、控制字符都会在 `mb config show`、`mb config check` 和构建前报错。`mb run` 不产出安装包，不接受 `--output-dir`，也不用 `build.output_dir`。

设置输出目录后只有最终产物换位置，中间文件（MoonBit 编译目录、Gradle/Xcode/hvigor 缓存、插件生成文件、`defines.json`、产物清单）仍然在 `_build/` 下：

| 目标 | 默认输出根目录 `_build` 下 | 设置 `output_dir` 后 |
|---|---|---|
| 桌面 | `<系统>/<模式>/<名字>.app` 或 `<系统>/<模式>/<应用名>/` | `<output_dir>/<系统>/<模式>/...` |
| Web | `web/<应用名>/` | `<output_dir>/web/<应用名>/` |
| APK / AAB | `android/apk/`、`android/bundle/` | `<output_dir>/android/apk/`、`<output_dir>/android/bundle/` |
| iOS 应用 | `ios/<sdk>/Runner.app` | `<output_dir>/ios/<sdk>/Runner.app` |
| IPA | `ios/archive/Runner.xcarchive`、`ios/ipa/<应用名>.ipa` | `<output_dir>/ios/archive/...`、`<output_dir>/ios/ipa/...` |
| HAP / 鸿蒙 APP | `ohos/hap/`、`ohos/app/` | `<output_dir>/ohos/hap/`、`<output_dir>/ohos/app/` |
| 自定义 `mobile_script` | 脚本自己决定，见 `MOONBOW_OUTPUT_DIR` | 脚本按 `MOONBOW_OUTPUT_DIR` 放置 |

`mb build` 成功结束时，所有目标都在标准输出末尾打印同一个格式的总结。第一行是目标、构建模式和版本号（`版本号+构建号`），下面每个产物一行，路径在应用根目录下时相对应用根目录显示，否则显示绝对路径：

```text
✓ android apk release 构建完成，版本 1.2.3+42
  dist/android/apk/demo-arm64-v8a-release.apk（3.5 MB）
  dist/android/apk/demo-x86_64-release.apk（3.6 MB）
```

- 大小：普通文件按实际字节，目录（`.app`、Web 目录）按目录内文件递归求和；按 B、KB、MB、GB 显示。
- 去重：按解析符号链接、折叠 `.` 和 `..` 后的绝对路径去重，只列第一次出现的位置。多个产物指向同一路径、自定义脚本重复报告同一文件都只出现一次。
- 目标名：桌面带当前系统，例如 `desktop（macos）`；移动端带动作，例如 `android apk`、`android appbundle`、`ios`、`ios ipa`、`ohos hap`、`ohos app`；Web 是 `web`。
- 产物路径已经不存在时标 `（未找到）`；脚本没有报告任何产物时打印 `（没有报告产物）`。
- 机器可读的约定不变：`MOONBOW_ARTIFACTS` 仍是一行一个路径；构建脚本自己的输出、退出码和 `--analyze-size` 的结果格式也不变。

### 版本号

在 `moonbow.json` 里写一次，格式和 pubspec 一样是 `版本号+构建号`：

```json
{ "version": "1.2.3+42" }
```

`--build-name 1.2.4`、`--build-number 43` 覆盖其中一半。没写 `version` 时用 `moon.mod` 的版本，构建号为 1。mb 在每次构建前写入：

| 平台 | 写到哪里 |
|---|---|
| iOS | `MARKETING_VERSION`、`CURRENT_PROJECT_VERSION`，作为 xcodebuild 的构建设置，主程序和所有扩展一致；同时写进 `ios/Config/Moonbow.xcconfig`，在 Xcode 里直接构建时沿用 |
| Android | `android/moonbow.properties` 的 `versionName`、`versionCode`（模板的 `build.gradle.kts` 读它）；`--split-per-abi` 时 versionCode 按 Flutter 的规则加上 ABI 编号（arm64 为 2000+N，x64 为 4000+N） |
| 鸿蒙 | `ohos/AppScope/app.json5` 的 `versionName`、`versionCode`，和 flutter-ohos 一样直接改工程文件 |
| MoonBit 代码 | `@appinfo.version()`、`@appinfo.build_number()` |

### 构建模式

`--debug`、`--profile`、`--release` 在所有 `build` 和 `run` 上通用。和 Flutter 一样，`build` 默认 release，`run` 默认 debug（Web 默认 profile，原因见 [Web 宿主](../docs/host-web.md#moonc-的-wasm-gc-调试构建缺陷)）。profile 和 release 一样优化编译，原生工程按 Release 配置构建，区别是 `@appinfo.build_mode()` 返回 `Profile`。`--watch` 只能用 debug。默认模式可以写在 `moonbow.json` 的 `build.mode` 或 `run.mode`，见[项目配置](#项目配置)。

### 编译期常量

对应 Flutter 的 `--dart-define`：

```sh
mb build ipa --define API_URL=https://api.example.com --define-from-file config/prod.json
```

`--define 名字=值` 可重复，只按第一个等号切分。`--define-from-file` 读 `.json`（对象，值是字符串、数字或布尔）或 `.env`（每行 `名字=值`，`#` 开头的是注释），也可重复；同名时后给的覆盖先给的，`--define` 覆盖文件。默认常量也可以写在 `moonbow.json` 的 `build`/`run` 段，见[项目配置](#项目配置)。代码里用 `@appinfo.constant("API_URL")` 读取，`@appinfo.constants()` 取全部。常量编进 MoonBit 的二进制，所有平台一致；不要放密钥。

### 资源和字体

`moonbow.json` 的 `assets` 列出要打包的目录或文件，`fonts` 声明字体族：

```json
{
  "assets": ["assets/", "data/cities.json"],
  "fonts": [{ "family": "Brand", "files": ["assets/fonts/brand.ttf"] }]
}
```

`run` 和 `build` 在所有平台、所有模式下都带上它们，并清掉不再声明的旧文件。代码里用 `@assets.load("logo.png")` 读取，`@assets.register_fonts(app)` 注册字体。路径不存在、跑出应用目录或同名冲突时，构建前就报错并指出是哪一条声明。Windows 和 Linux 的资源在可执行文件旁边的 `moonbow_assets/`，分发时要带上整个目录。倍率目录、各平台的位置和自定义构建脚本的接法见[应用资源和字体](../docs/assets.md)。

### 桌面应用的名字和图标

桌面应用没有原生工程，名字、标识和图标写在 `moonbow.json` 的 `desktop` 里，都可以省略：

```json
{
  "desktop": { "name": "我的笔记", "id": "com.example.notes", "icon": "icon.png" }
}
```

图标用边长至少 256 的正方形 PNG，macOS 和 Windows 需要的格式由 mb 生成。字段的含义、签名和各系统的运行要求见[发布桌面应用](../docs/desktop-release.md)。

### 链接

`moonbow.json` 的 `links` 声明能打开应用的自定义协议和域名：

```json
{
  "links": { "schemes": ["com.example.reader"], "domains": ["reader.example.com"] }
}
```

构建时写进各平台。iOS 的 `Info.plist`、entitlements 和鸿蒙的 `module.json5` 会改动，请一起提交，手写的内容保留。协议名不合法、重复、和系统协议冲突时，构建前就报错并指出是哪一条。桌面的 Windows、Linux 在可执行文件旁边生成 `moonbow_links/`，里面有注册脚本，分发时一起带上。代码里用 `App::on_open_link` 接收，见[链接](../docs/links.md)。

### ABI

`--target-platform` 和 Flutter 一样接受 `android-arm64`、`android-x64`（鸿蒙是 `ohos-arm64`、`ohos-x64`），也接受 `arm64-v8a`、`x86_64`，可以逗号分隔或重复。Android 的 `build` 默认两种都打，鸿蒙默认 arm64，`run` 只编译设备的 ABI。默认 ABI 也可以写在 `moonbow.json` 的 `target_platform`，只对 Android 和鸿蒙生效。

### 分析体积

`--analyze-size` 在构建后列出每个文件占多大，再把应用的二进制按 MoonBit 包和 C 目标文件展开，和 Flutter 的同名选项用法相同：

```sh
mb build apk --analyze-size --target-platform android-arm64
```

```text
demo-release.apk (total compressed)                                       3.5 MB
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  classes.dex                                                           107.6 KB
  lib/
    arm64-v8a/
      libmoonbow.so                                                       3.4 MB
        解压后的大小，按包和来源                                          3.4 MB
          xlz-star/moonbow/vendor/moon_swash                            427.2 KB
          xlz-star/moonbow/ui                                           360.7 KB
          C：xlz-star/moonbow/internal/native_gpu                       127.5 KB
          …
```

- 用于桌面、APK、AAB、iOS、IPA 和 HAP，不支持 Web 和鸿蒙的 `.app`。只能用于 release，一次一个 ABI：Android 默认打两种，要用 `--target-platform` 指定一种。
- 它只让链接器多写一份 map，不改变产物，也不影响不带这个选项的构建。
- 每一项都按二进制文件的实际字节算，加起来等于文件大小。`C：` 开头的是 C 代码和静态库，方括号里的是不属于某个包的部分，例如重定位表、栈展开表和符号表。小于 1000 字节的文件不列。
- 泛型函数算在定义它的包里，例如 `Map` 的代码都在 `moonbitlang/core/builtin`。Windows 的 C 代码只能看到库名，大小包含函数后面的对齐。
- 完整结果写成 JSON，路径在最后一行，细到每个函数，可以用 `dart devtools --appSizeBase=<文件>` 查看和对比两次构建。中间文件和结果默认放在 `_build/moonbow_size_<序号>/`，用 `--code-size-directory` 换目录。

### iOS 签名和导出

`mb build ipa` 先 `xcodebuild archive`，再 `-exportArchive`。xcarchive 保留在 `_build/ios/archive/`，dSYM 在里面；App Store 导出默认 `uploadSymbols`。

- `--export-method` 选导出方式：`app-store`（默认）、`ad-hoc`、`development`、`enterprise`，Xcode 15.4 起的新名字 `app-store-connect`、`release-testing`、`debugging` 也接受。
- mb 读出 scheme 里的应用和嵌入的扩展（Bundle ID 以主程序的 Bundle ID 加点开头的 target，例如 PacketTunnel），在本机装好的描述文件里为**每个** Bundle ID 找和导出方式相符、没过期、证书在钥匙串里的一个。都找到时改用手动签名：archive 时每个 target 用自己的描述文件，ExportOptions.plist 的 `provisioningProfiles` 覆盖所有 target。一个都没找到时按工程的签名设置自动签名（`MOONBOW_XCODE_*` 见下）。只找到一部分时报错并列出缺的 Bundle ID。生成的文件在 `_build/ios/signing/`。
- `--export-options-plist` 改用自己的导出选项，不能和 `--export-method` 同用。
- `--no-codesign` 不签名：`build ios` 出未签名的 .app，`build ipa` 只出 xcarchive。
- `MOONBOW_XCODE_<名字>=<值>` 形式的环境变量原样作为 Xcode 构建设置传给 xcodebuild，对应 Flutter 的 `FLUTTER_XCODE_*`，例如 `MOONBOW_XCODE_DEVELOPMENT_TEAM=ABCDE12345`。`MOONBOW_IOS_ALLOW_PROVISIONING_UPDATES=1` 让自动签名时导出加上 `-allowProvisioningUpdates`。

### Android 签名

和 Flutter 模板一样，release 和 profile 包用 `android/key.properties` 签名：

```properties
storeFile=/path/to/upload-keystore.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

没有这个文件时用 debug 证书签名，mb 会给出警告，这样的包不能上架。`key.properties` 和密钥已在 `android/.gitignore` 里。

### 鸿蒙签名

签名配置写在 `ohos/build-profile.json5` 的 `signingConfigs`（DevEco Studio 的“自动签名”就写在这里）。不想把材料放进工程时，把 `OHOS_SIGNING_CONFIG` 指向一份签名配置的 JSON 文件，mb 只把它写进临时副本。没有签名配置时产物未签名，只能安装到模拟器。

## 项目配置

应用根目录的 `moonbow.json` 可以保存默认的构建和运行参数，以及命名的变体。字段都可以省略。显式传入的命令行参数优先于选中的变体，变体优先于 `build`/`run` 段，最后是内置默认值；`default_target` 仍然可以作为目标的后备默认值。

```json
{
  "version": "1.2.3+42",
  "default_target": "desktop",
  "mobile_script": "scripts/moonbow.sh",
  "build": {
    "target": "android",
    "mode": "release",
    "target_platform": ["android-arm64", "android-x64"],
    "output_dir": "dist",
    "defines_from": ["config/common.json"],
    "defines": { "FEATURE_X": true }
  },
  "run": {
    "target": "ios",
    "mode": "debug",
    "device_id": "booted"
  },
  "variants": {
    "staging": {
      "build": {
        "target": "ipa",
        "mode": "profile",
        "export_method": "ad-hoc",
        "defines_from": ["config/common.json", "config/staging.json"]
      }
    },
    "android-arm64": {
      "build": {
        "target": "android",
        "target_platform": ["android-arm64"],
        "split_per_abi": true
      }
    }
  }
}
```

`build` 和 `run` 可用的字段：

| 字段 | 命令段 | 默认 | 含义 |
|---|---|---|---|
| `target` | `build`、`run` | `default_target` 或 `desktop` | `build` 可用 `desktop`、`web`、`apk`、`appbundle`、`aab`、`ios`、`ipa`、`android`、`ohos`、`hap`、`app`；`run` 可用 `desktop`、`web`、`ios`、`android`、`ohos` 等 |
| `mode` | `build`、`run` | `build` 为 `release`，`run` 为 `debug`（Web 的 `run` 为 `profile`） | `debug`、`profile` 或 `release` |
| `target_platform` | `build`、`run` | 无 | Android 或鸿蒙的 ABI，可与命令行一样写字符串或数组，例如 `"android-arm64"` 或 `["android-arm64", "android-x64"]` |
| `split_per_abi` | `build` | `false` | 每个 ABI 一个 APK |
| `simulator` | `build` | `false` | `build ios` 构建模拟器应用 |
| `codesign` | `build` | `true` | iOS 是否签名 |
| `export_method` | `build` | 未设置（iOS 默认 `app-store`） | `build ipa` 的导出方式 |
| `export_options_plist` | `build` | 未设置 | `build ipa` 的 `ExportOptions.plist`，和 `export_method` 互斥 |
| `output_dir` | `build` | `_build` | 最终产物的输出目录（安装前缀），相对应用根目录或绝对路径；规整后必须是目录，不能是应用根目录、上级目录或文件系统根目录 |
| `device_id` | `run` | 未设置 | 模拟器或设备标识 |
| `defines` | `build`、`run` | 空对象 | 编译期常量，值可以是字符串、数字或布尔 |
| `defines_from` | `build`、`run` | 空数组 | 编译期常量文件，支持 `.json` 和 `.env`，路径相对应用根目录，按顺序读取 |

`defines_from` 中的文件先按顺序读入，再由 `defines` 覆盖同名项；命令行 `--define-from-file` 和 `--define` 最后覆盖。同名常量以后写入的值为准。

平台专用字段只在对应的目标动作上生效：例如 `simulator`、`codesign`、`export_method` 只用于 iOS，`target_platform`、`split_per_abi` 只用于 Android 和鸿蒙。通过命令行切换目标时，不适用的配置默认值会被忽略；但显式传入不适用的命令行参数仍会报错。`--codesign`、`--no-simulator`、`--no-split-per-abi` 用来覆盖配置里为真的同名默认值。

`variants` 中的每个变体可以有 `build` 和 `run` 段，字段规则和上面的命令段相同。用 `--variant 名字` 选择变体，例如：

```sh
mb build --variant staging
mb run --variant ios
```

查看最终生效的默认值和来源：

```sh
mb config show --variant staging
```

输出的每一项都标明来自内置默认、`moonbow.json` 的哪个字段或某个变体；不适用于当前目标的平台字段标为“不适用”。`output_dir` 显示规整后的绝对路径和来源，不设置时是应用根目录下的 `_build`。`mb config check` 校验配置结构、变体、常量文件、`version` 格式、`mobile_script` 是否存在、`output_dir` 是否为合法可用的目录路径，以及已声明的 `assets`、`fonts`、`links`、`desktop` 和插件清单（含 Windows 段）；构建前运行它可以在不编译代码的情况下发现配置错误。

机器相关的路径、SDK 位置和签名凭据不要写进提交的 `moonbow.json`，继续使用环境变量或机器级设置。

## 接入已有移动工程

应用根目录可放置 `moonbow.json`，各字段均可省略。默认目标和构建参数可以写在[项目配置](#项目配置)里；没有桌面入口的项目也可以只设置 `default_target`。

```json
{
  "version": "1.2.3+42",
  "default_target": "android",
  "mobile_script": "scripts/moonbow.sh"
}
```

`mobile_script` 指向项目自己的移动构建脚本，适合工程结构和模板差别较大、需要先构建外部原生库的应用。CLI 在应用根目录执行 `sh <脚本> <平台> <动作> <入口包>`，例如 `mb build ipa` 传入 `ios ipa cmd/ios`。动作是 iOS 的 `run`、`build`、`ipa`，Android 的 `run`、`apk`、`appbundle`，鸿蒙的 `run`、`hap`、`app`。脚本退出码会传给调用方。

框架自带的流程（`$MOONBOW_ROOT/scripts/app/<平台>.sh <动作> <入口包>`）和自定义脚本收到同一组环境变量：

| 变量 | 含义 |
|---|---|
| `MOONBOW_PLATFORM`、`MOONBOW_ACTION`、`MOONBOW_ENTRY` | 平台、动作、入口包，和命令行参数一样 |
| `MOONBOW_APP_NAME` | 应用名（`moon.mod` 模块名的最后一段） |
| `MOONBOW_APP_ROOT` | 应用根目录（绝对路径）；旧名 `GPUI_APP_ROOT` |
| `MOONBOW_ROOT` | 应用实际依赖的 Moonbow 源码目录；旧名 `GPUI_ROOT` |
| `MOONBOW_BUILD_MODE` | `debug`、`profile` 或 `release` |
| `MOONBOW_BUILD_NAME`、`MOONBOW_BUILD_NUMBER` | 版本号和构建号（已合并 moonbow.json 和命令行） |
| `MOONBOW_DEFINES_FILE` | 编译期常量文件：按名字排序的 JSON 对象，值都是字符串 |
| `MOONBOW_OUTPUT_DIR` | 最终产物的输出根目录（绝对路径，默认 `_build`）；自定义脚本把最终产物放在这里，运行 `mb build` 时受 `build.output_dir`、变体和 `--output-dir` 影响 |
| `MOONBOW_ARTIFACTS` | 产物清单文件，一行一个路径（相对应用根目录或绝对路径），见下 |
| `MOONBOW_DEVICE_ID` | `--device-id` 的值，只在给了时设置 |
| `MOONBOW_ANDROID_ABIS` | Android：逗号分隔的 ABI，例如 `arm64-v8a,x86_64` |
| `MOONBOW_ANDROID_SPLIT_PER_ABI` | Android：`1` 或 `0` |
| `MOONBOW_OHOS_ABIS` | 鸿蒙：逗号分隔的 ABI |
| `MOONBOW_IOS_SIMULATOR` | iOS：`1` 构建模拟器应用 |
| `MOONBOW_IOS_CODESIGN` | iOS：`0` 不签名 |
| `MOONBOW_IOS_EXPORT_METHOD` | iOS：导出方式，默认 `app-store` |
| `MOONBOW_IOS_EXPORT_OPTIONS_PLIST` | iOS：`--export-options-plist` 的绝对路径，只在给了时设置 |
| `MOONBOW_XCODE_*` | 用户环境里的变量原样透传，要传给 xcodebuild 的设置去掉前缀 |

MoonBit 代码由框架的底层脚本编译：`$MOONBOW_ROOT/scripts/android.sh lib <入口包>`、`scripts/ohos.sh lib <入口包>`（`ANDROID_ABI`、`OHOS_ABI` 选 ABI）和 Xcode 工程里调用的 `scripts/ios-build-moon.sh`。它们读 `MOONBOW_BUILD_MODE`、`MOONBOW_BUILD_NAME`、`MOONBOW_BUILD_NUMBER`、`MOONBOW_DEFINES_FILE`，自定义脚本保留这几个变量调用它们，appinfo 就和框架自带的流程一致。iOS 的这几个变量要作为 xcodebuild 的构建设置传入（脚本阶段只看构建设置）。

**报告产物**：脚本每生成一个最终产物，就把它的绝对路径追加一行到 `$MOONBOW_ARTIFACTS`（`printf '%s\n' "$path" >> "$MOONBOW_ARTIFACTS"`）。脚本成功退出后，mb 把这些路径读进统一的构建总结，和自带流程的输出一样：列出目标、模式、版本，按规范化绝对路径去重，并显示每个产物的大小；路径可以写相对应用根目录的路径，找不到时标 `（未找到）`。框架脚本的写法见 `scripts/app/common.sh` 的 `report`。

使用自定义宿主时，在 `moonbow.json` 的 `watch` 中填写设备上安装的调试包名。可选的 `inputs` 用于监听独立构建的外部源码，键名使用大写字母开头、以 `_ROOT` 结尾的环境变量名。已设置的环境变量优先于配置中相对应用根目录的路径。

```json
{
  "mobile_script": "scripts/mobile.sh",
  "watch": {
    "android": "dev.example.counter.debug",
    "ios": "dev.example.counter",
    "ohos": "dev.example.counter",
    "inputs": { "ENGINE_ROOT": "../engine" }
  }
}
```

开发会话中 `MOONBOW_WATCH=1`，`MOONBOW_PROJECT_ROOT` 指向源工程，`MOONBOW_APP_ROOT`（旧名 `GPUI_APP_ROOT`）指向开发副本，`MOONBOW_BUILD_MODE` 是 `debug`。移动脚本在副本内运行，需构建该副本，保留应用数据并启动新进程。`MOONBOW_REUSE_INPUTS=1` 表示外部源码和 `scripts/` 未变，脚本可以复用已有的外部库。切换设备、包名或外部目录后重新启动会话。
