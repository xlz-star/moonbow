# Moonbow CLI

用 `moonbow` 创建 MoonBit 跨平台应用，在本机或移动设备上预览界面，保存源码后热重载，再运行测试并打包。可选短命令 `mb` 提供相同的子命令和参数。

[框架与教程](https://github.com/xlz-star/moonbow) · [Mooncakes 框架包](https://mooncakes.io/docs/xlz-star/moonbow)

[安装和运行](#安装和运行) · [命令速查](#命令速查) · [开发期热重载](#开发期热重载) · [错误与恢复](#错误与恢复) · [打包](#打包) · [接入已有移动工程](#接入已有移动工程)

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

`moonbow create hello` 创建项目，也可在名称合法的空目录中运行 `moonbow create .`。目录名以英文字母开头，后面可用字母、数字、连字符和下划线。创建命令不会覆盖非空目录。`app/` 包含共享的计数器界面和测试，桌面入口在 `main/`，移动端入口在 `cmd/android/`、`cmd/ios/` 和 `cmd/ohos/`。

`doctor`、`devices` 和 `create` 可以在项目外使用。运行、构建、检查和维护命令需要在含 `moon.mod` 的应用根目录执行。用 `moonbow --help` 查看子命令，`moonbow run --help` 和 `moonbow build --help` 分别列出运行与打包参数。

| 命令 | 用途 |
|---|---|
| `moonbow doctor -d android` | 检查指定平台。省略 `-d` 时，缺少可选移动 SDK 不会导致桌面检查失败 |
| `moonbow devices` | 列出本机桌面、已启动的 iOS 模拟器和已连接的移动设备 |
| `moonbow run` | 启动默认目标。新项目使用本机桌面调试构建，加 `--release` 启用桌面发布构建 |
| `moonbow run --watch` | 启动开发会话，保存后热重载或增量构建。可简写为 `mb run -w` |
| `moonbow run -d ios` | 在已启动的 iOS 模拟器中运行 |
| `moonbow run -d android --device-id emulator-5554` | 选择 adb 设备，默认读取设备 ABI |
| `moonbow run -d ohos` | 在鸿蒙设备中安装并启动已签名应用 |
| `moonbow build apk` | 生成 Android APK。其他目标和输出路径见[打包](#打包) |
| `moonbow check` | 在本机检查 MoonBit 代码 |
| `moonbow test` | 运行应用的 native 测试 |
| `moonbow clean` | 清理应用的 `_build/`，保留 `.moonbow/` 下的 Android 调试密钥 |
| `moonbow upgrade` | 通过 `moon add --upgrade` 更新当前应用的 `xlz-star/moonbow` 依赖，CLI 版本保持不变 |

`run -d`（`--device`）选择平台，`--device-id` 选择具体的移动设备。`build` 在命令后直接写目标。`--abi` 只适用于 Android 和鸿蒙的 `run`、`build`，取值为 `arm64-v8a` 或 `x86_64`。

## 开发期热重载

CLI 0.7.0 支持直接修改 `Render`、`RenderOnce`、跨包调用的辅助函数和事件闭包。正常编写 MoonBit 即可，无需为热重载添加注解。只在信任的项目中使用 `--watch`，它与 `--release` 互斥。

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

路径相对于 `assets/`。`@mbwatch.resource` 返回解析后的 JSON 或包裹文本的 JSON 字符串，图片和字体可用 `@mbwatch.asset_bytes("logo.png")` 读取。资源改变后会清空解码缓存并请求重绘。

修改原生代码时会重新部署。要跨重启恢复，在挂载根实体后注册一个应用级保存函数，并在启动时读取同一会话的一次性快照。模板的计数器使用以下写法。复杂状态可在 JSON 中加入版本，恢复时按版本迁移。只保存页面、滚动偏移等可恢复的数据，避免写入凭据、敏感输入或原生句柄。

```moonbit
// @moonbow:dev let state = root.read(app)
// @moonbow:dev if @mbwatch.restore() is Number(n, ..) { state.count = n.to_int() }
// @moonbow:dev @mbwatch.checkpoint(() => Json::number(state.count.to_double()))
```

## 打包

| 命令 | 产物 |
|---|---|
| `moonbow build` | 当前桌面平台的 Release 可执行文件，路径由 `moon build` 输出 |
| `moonbow build apk` | `_build/android/<ABI>/android.apk`，原生库按 Release 构建，APK 使用调试签名 |
| `moonbow build ios` | `_build/ios/iphonesimulator/ios.app`，用于 ARM64 模拟器 |
| `moonbow build ipa` | `_build/ios/iphoneos/ios-unsigned.ipa` 或签名后的 `ios.ipa` |
| `moonbow build hap` | `_build/ohos/<ABI>/ohos/ohos-unsigned.hap` 或签名后的 `ohos-signed.hap` |

桌面只支持构建当前系统的程序。Android 和鸿蒙构建在 macOS 或 Linux 上执行，默认打包 `arm64-v8a`，可传 `--abi x86_64`。iOS 构建依赖 macOS 和 Xcode。移动端可用 `--device-id` 指定 `devices` 输出的设备标识，使用 `BUNDLE_ID` 覆盖默认的 `dev.moonbow.<项目名>`。

真机 IPA 需要同时设置 `IOS_SIGN_IDENTITY` 和指向描述文件的 `IOS_PROVISIONING_PROFILE`。未签名 IPA 不能直接安装。鸿蒙安装需要将 `OHOS_SIGNING_CONFIG` 指向私有签名配置文件，并确保 `BUNDLE_ID` 与 Profile 匹配。签名材料请放在项目以外。

具体 SDK、系统版本和签名要求见[框架快速开始](https://github.com/xlz-star/moonbow#快速开始)。

## 接入已有移动工程

应用根目录可放置 `moonbow.json`，各字段均可省略。没有桌面入口的项目可指定默认平台。显式传入的 `run -d` 或 `build` 目标优先，其次使用 `default_target`，未配置时使用 `desktop`。

```json
{
  "default_target": "android",
  "mobile_script": "scripts/moonbow.sh"
}
```

`mobile_script` 指向项目自己的移动构建脚本，适合需要 Gradle、Xcode 扩展或自定义鸿蒙宿主的应用。CLI 在应用根目录执行 `sh <脚本> <平台> <动作> <入口包>`。例如 `mb build apk` 传入 `android apk cmd/android`，`mb run -d ios` 传入 `ios run cmd/ios`。构建动作分别为 Android 的 `apk`、iOS 的 `simulator` 或 `ipa`、鸿蒙的 `hap`。运行时脚本还需安装并启动应用，脚本退出码会传给调用方。

`GPUI_ROOT` 指向本项目依赖的 Moonbow 源码，`GPUI_APP_ROOT` 指向应用目录。设备参数按平台传入 `ANDROID_SERIAL`、`SIMULATOR_UDID` 或 `HDC_TARGET`，架构通过 `ANDROID_ABI` 或 `OHOS_ABI` 传入。没有指定脚本时继续使用框架提供的打包流程。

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

开发会话中 `MOONBOW_WATCH=1`，`MOONBOW_PROJECT_ROOT` 指向源工程，`GPUI_APP_ROOT` 指向开发副本。移动脚本在副本内运行，需构建该副本，保留应用数据并启动新进程。`MOONBOW_REUSE_INPUTS=1` 表示外部源码和 `scripts/` 未变，脚本可以复用已有的外部库。切换设备、包名或外部目录后重新启动会话。
