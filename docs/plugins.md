# Moonbow 插件

适用于框架 0.15.x、CLI 0.17.x。接入应用时运行 `mb plugins`，审查并提交 `moonbow.plugins.lock`。在 CI 中用 `mb plugins --check` 校验，用 `mb build` 打包。`--locked` 也可用于调试构建。

## 1. 应用接入

以独立模块 `xlz-star/moonbow_secure_storage` 为例。在应用根目录运行 `moon add xlz-star/moonbow_secure_storage`，再把 `"xlz-star/moonbow_secure_storage" @storage` 加到使用它的 `moon.pkg` 的 `import` 块中。开发本地插件时也可以在 `moon.work` 里同时声明应用和插件目录。

```moonbit
let store = @storage.open(app, @storage.Options::new("com.example.reader"))
store.read("token", result => {
  match result {
    Ok(Some(_)) => println("已有登录信息")
    Ok(None) => println("需要登录")
    Err(_) => println("暂时无法读取登录信息")
  }
})
```

运行 `mb plugins` 后查看新增的权限、系统库和宿主代码。确认后把锁文件与依赖改动一起提交。`mb plugins --check` 只校验，适合放在 CI 构建前。`mb test` 会设置插件头文件和链接参数。

- 插件是普通的 mooncakes 包，在包目录里（和 `moon.pkg` 放在一起）放一份 `moonbow-plugin.json`。不写进 `moon.pkg`/`moon.mod`：依赖里的自定义键会在每个应用构建时报警告，非 `options` 的键直接报错（见 §3）。
- 由 mb 收集插件：从入口包出发，沿 `moon tree --package --json` 的 `source` 边求闭包，闭包里带清单的包就是插件。测试专用的导入不在 `source` 边上，自然排除，不需要 dev 依赖标记。
- 构建前生成 `_build/moonbow/plugins-<平台>.json`。注册代码和汇集的宿主源码都放在 `_build` 或宿主工程已忽略的目录中。
- 清单只声明插件的需求，mb 不运行清单提供的脚本。已有工程的迁移方式见第 5 节。
  - Android 的普通权限和 Maven 依赖由 mb 自动合并；
  - iOS entitlements、Info.plist 用途说明、鸿蒙 `module.json5` 权限这类需要应用提供文案或签名能力的项，mb 只做检查：缺了就报错，并给出要加的内容。
- 应用根目录新增 `moonbow.plugins.lock`，要提交到仓库。它记录每个插件的版本、清单和宿主源码的摘要，以及插件引入的权限、entitlements 和依赖。和锁文件不一致时，开发构建会更新它并打印差异；`--release` 和 `--locked` 构建直接失败。审查第三方插件就看这个文件的 diff。
- 三端宿主接口参考 Flutter 的 `FlutterPlugin` + `ActivityAware`，Activity 结果和权限请求由宿主分配 requestCode，回调按 requestCode 对应到发起的那次调用，不重蹈 Tauri #16122 的覆盖问题。
- 应用显式初始化插件。平台常量位于 `xlz-star/moonbow/host`，公开 C 头位于 `include/moonbow/`。
- 测试可使用通道替身或插件提供的内存实现，见第 8 节。

## 2. 对标方案

五个框架的模式基本相同：按包扫描清单，构建工具生成注册代码和构建片段，宿主运行时注册插件并分发生命周期。区别在三处：原生工程是长期维护还是每次重建，权限是悄悄并入还是由应用显式确认，Activity 结果怎么对应到调用。

| | Flutter | React Native | Expo Modules | Tauri v2 | Capacitor | KMP |
|---|---|---|---|---|---|---|
| 清单 | `pubspec.yaml` 的 `flutter.plugin.platforms` | `react-native.config.js`（可选）+ podspec | `expo-module.config.json` 显式列类名 | `build.rs` + `permissions/*.toml` | 无，正则扫注解 | Gradle 源集 |
| 中间产物 | `.flutter-plugins-dependencies`（JSON） | `autolinking.json` | `resolve` 输出 | `DEP_*` 环境变量 → 生成 gradle | `capacitor.plugins.json` + gradle 片段 | — |
| 注册 | 生成 `GeneratedPluginRegistrant`，每个插件各自 try/catch | 生成 `PackageList.java` | 生成 `ExpoModulesPackageList` | 运行时按名 | 运行时按类列表 | 编译期 expect/actual |
| 生命周期 | `ActivityAware` + 结果/权限监听器 | 无，手改 MainActivity | 完整，含 `OnActivityResult` 和 AppDelegate subscriber | `load`、`onNewIntent`、`@ActivityCallback` | `@ActivityCallback`/`@PermissionCallback` | 无 |
| OS 权限 | Manifest merger | Manifest merger | config plugin 任意改 | Manifest merger | Manifest merger | Manifest merger |
| iOS 依赖 | CocoaPods → SPM 迁移中 | CocoaPods | CocoaPods | SPM | SPM（8 起默认） | CocoaPods → SPM |
| 鸿蒙 | OHOS 分支：编成 har | 第三方 fork | 无 | 无 | 无 | 无 |

**采用**
- 每个平台有独立的 JSON 中间文件，内容不变时保留原文件，避免影响并行构建和增量缓存。
- 清单显式写主类名（Expo），注册代码在编译期引用每个类：主类不存在时编译失败，不会到运行时才发现缺插件（Capacitor 正则漏发现的教训）。
- 生成的注册代码里每个插件单独 try/catch（Flutter Android 模板）。Flutter OHOS 分支把所有插件放在同一个 try 里，一个插件出错，后面的插件都不注册，不照搬。
- ArkTS 没有可靠的反射，插件要自报名字（Flutter OHOS 的 `getUniqueClassName()`）。
- 生成文件写 `由 mb 生成，不要编辑` 并且每次全量覆盖（Capacitor）；可以用 `mb plugins` 单独生成，这样直接用 Gradle、Xcode、DevEco 构建时也能拿到上一次的结果（Tauri #13902 的教训：生成文件只在 CLI 里产生，直接用 gradlew 构建会失败）。
- 应用显式确认权限（Tauri capabilities 的思路，落到 OS 权限这一层）。
- 宿主统一分发生命周期，requestCode 由宿主分配（Expo、Flutter）。

**不采用**
- 联邦插件（`implements`/`default_package`）：解析规则复杂，Flutter 还要为历史兼容打补丁。Moonbow 一个包里就能放齐各平台实现，第三方要换实现时直接依赖另一个包即可。
- 构建期执行插件代码（Expo config plugins、Tauri `build.rs`）：等于让每个依赖在开发机上执行任意代码。moon 的 prebuild 也有同样的问题，而且 moon 已提示其 stdin 接口要移除，插件机制不建在它上面。
- CocoaPods：Trunk 已经只读。插件的 Swift 源码直接并进 Runner target 一起编译；需要远程 Swift 包时再生成一个本地聚合 SPM 包（第三阶段）。
- 鸿蒙的 har 两阶段构建（Flutter OHOS：临时改 `build-profile.json5`、两次 `ohpm install`）：慢且脆。插件的 `.ets` 和框架宿主一样复制进 entry 模块。
- 用 JSON5 解析再写回的方式改用户的 `oh-package.json5`/`module.json5`：会抹掉注释（Flutter `ohos_plugins_manager.dart:61`）。
- 用源码字符串嗅探能力（Flutter 判断 embedding 版本的方式）：能力由清单显式声明。
- 类 Pigeon 的代码生成作为第一阶段的必需组件：先把通道和生命周期做稳。

## 3. moon 的能力（实测，moon 0.1.20261126）

| 问题 | 结果 |
|---|---|
| 入口包的传递依赖 | `moon tree --package --json --target native` 输出全部包和边，带 `version: 3`。边上有 `kinds`（`source`、`blackbox-test` 等），从 `rel == "cmd/android"` 的节点沿 `source` 边求闭包即可。测试应用里 `cmd/android` 的闭包有 85 个包，包含 `http/okhttp`，不含测试依赖。注册表模块的节点只有 `source.kind: registry`，目录按 `<应用>/.mooncakes/<模块>/<rel>` 推出；本地工作区模块带 `source.path`。 |
| 闭包的粒度 | 按导入计算。`http/system` 导入了全部五个传输包，各插件只声明自己平台的内容。只要导入了 `http/system`，即使没有发起请求，Android 也会打包 OkHttp。 |
| `moon.pkg` 自定义字段 | 只有 `options(...)` 能写自定义键，而且每次构建都报 `Unknown configuration key`。依赖模块里的这个键同样会在应用构建时报警告（用工作区里的依赖模块实测）。写成其他顶层字段直接报错。 |
| `moon.mod` 自定义字段 | 同上：`options` 里的自定义键报警告，其他写法报解析错误。 |
| 发布后保留任意文件 | 保留。已发布的 0.7.1 里有 `http/okhttp/android-deps.txt`、`proguard-rules.pro` 和模板里的 `.json`。 |
| prebuild 能否给别的模块下发链接参数 | 不能：`Link config package name … cannot apply config to an external package`。 |
| 由 `MOON_CC` 包装追加链接参数 | macOS 桌面和三端交叉编译均通过编译器包装传入头文件路径和链接参数。Windows 用 MSVC 的 `#pragma comment(lib, ...)`。 |
| 按操作系统条件编译 MoonBit | 没有。`supported_targets` 只区分后端（native、wasm 等），不区分操作系统。 |

所以：
- 清单是包目录里的独立文件 `moonbow-plugin.json`；
- 依赖图用 `moon tree`，mb 检查 `version` 字段，不认识的版本直接报错，不去猜；
- 插件需要的系统库由清单声明，由 mb 的编译器包装追加（Windows 例外，见 §7）。

## 4. 清单格式

文件名 `moonbow-plugin.json`，放在插件的 MoonBit 包目录里，插件 id 就是这个包的完整名字（例如 `xlz-star/moonbow/http/okhttp`）。所有路径都相对包目录。

```json
{
  "moonbow": ">=0.15.0 <0.16.0",
  "android": {
    "plugin": "dev.moonbow.securestorage.SecureStoragePlugin",
    "sources": ["android"],
    "maven": [
      {
        "coordinate": "com.squareup.okhttp3:okhttp:4.12.0",
        "jars": [
          { "url": "https://repo1.maven.org/…/okhttp-4.12.0.jar", "sha256": "b1050081…" },
          { "url": "https://repo1.maven.org/…/okio-jvm-3.6.0.jar", "sha256": "67543f07…" }
        ]
      }
    ],
    "proguard": ["proguard-rules.pro"],
    "permissions": ["android.permission.INTERNET"],
    "manifest": "android/AndroidManifest.xml",
    "libs": ["log"]
  },
  "ios": {
    "plugin": "SecureStoragePlugin",
    "sources": ["ios"],
    "frameworks": ["Security"],
    "entitlements": ["keychain-access-groups"],
    "info_plist": ["NSFaceIDUsageDescription"],
    "hooks": ["open_url"]
  },
  "ohos": {
    "plugin": "SecureStoragePlugin",
    "sources": ["ohos"],
    "libs": ["asset_ndk.z"]
  },
  "macos": { "frameworks": ["Security"] },
  "linux": { "libs": [] },
  "windows": {}
}
```

Windows 桌面插件在 `windows` 段声明 C 宿主入口和源码目录（旧的 `windows: {}` 仍然有效，只参与静态库链接）：

```json
{
  "moonbow": ">=0.15.0 <0.16.0",
  "windows": {
    "plugin": "anyveil_engine_windows_register",
    "sources": ["windows"],
    "static_libs": ["native/winhttp.lib"]
  }
}
```

| 字段 | 含义 |
|---|---|
| `moonbow` | 必填，应用自己的包可以省略。兼容的框架版本范围，语法同 npm 的子集（`>=`、`<`、空格表示“且”）。框架自带的插件（`http/*`）不做比较，见 §9。 |
| `<平台>.plugin` | 宿主插件的主类/入口。没有这个字段就只参与原生构建，不进注册代码（相当于 Flutter 的 `ffiPlugin`）。Android 写完整类名；Swift、ArkTS 写类名，ArkTS 要求文件名是 `<类名>.ets`；Windows 写 C 入口函数名（见下文）。 |
| `<平台>.sources` | 宿主源码目录。Android 收 `.java`，iOS 收 `.swift`、`.m`、`.h`，鸿蒙收 `.ets`，Windows 收 `.c`、`.h`。 |
| `android.maven` | Gradle 工程用 `coordinate`，传递依赖由 Gradle 解析。独立 APK 模式只用 `jars`，每个 jar 都要写完整 SHA-256。可参考 [OkHttp 清单](../http/okhttp/moonbow-plugin.json)。 |
| `android.manifest` | 可选的 Manifest 片段，只允许 `<uses-permission>`、`<queries>` 和 `<application>` 里的 `<activity>`、`<service>`、`<receiver>`、`<provider>`。 |
| `android.permissions` | 普通权限的简写，等于写进 Manifest 片段。 |
| `libs`、`frameworks` | 链接参数：`-l<lib>`、`-framework <name>`。 |
| `static_libs` | 自带的静态库，路径相对包目录，可以指到同一模块的其他目录，`{target}` 换成 ABI 或 iOS 的 SDK 名。每个平台都能用，见[接入 C 库](native-libs.md)。 |
| `ios.entitlements`、`ios.info_plist` | 插件需要的 entitlement 键和 Info.plist 键。mb 只检查，不写入（见 §5.5）。 |
| `ios.hooks` | 插件需要应用转发的场景回调，例如 `open_url`。mb 检查 SceneDelegate 是否已经转发。 |
| `ohos.permissions` | 插件需要的权限。mb 检查 `module.json5` 里有没有声明，不写入。 |
| `ohos.sdk` | 需要 HMS 原生 SDK 时填 `"hms"`，例如 `http/rcp`。 |
| `windows.plugin` | Windows 桌面 C 插件的入口函数名，必须是 C 标识符（例如 `anyveil_engine_windows_register`）。不写时只参与静态库链接（旧 `windows: {}` 也继续有效）。 |
| `windows.sources` | Windows 宿主源码目录，只收 `.c` 和 `.h`，目录必须在包内。写了 `sources` 就必须写 `plugin`，反之亦然。 |
| `windows.static_libs` | Windows 静态库（`.lib`），和 `static_libs` 的路径规则相同。Windows 系统库在 C 源码里用 `#pragma comment(lib, "...")` 链接。 |

mb 对清单做的校验：未知字段报错（防止拼错后被静默忽略）；声明了 `plugin` 但找不到主类/入口文件时（Windows 是找不到 C 函数定义）报错；Windows `sources` 里的非 `.c/.h` 文件、越界路径报错；同一 Maven 坐标出现两个版本时报错，并列出分别是哪些插件引入的；两个插件的 Android 主类同名时报错。

## 5. 构建期流程

```mermaid
flowchart TD
  A[mb build / run / watch] --> B["moon tree --package --json"]
  B --> C[从入口包沿 source 边求闭包]
  C --> D[读闭包里的 moonbow-plugin.json]
  D --> E[校验：版本范围、字段、冲突、主类文件]
  E --> F[对照 moonbow.plugins.lock]
  F -->|一致| G[生成各平台插件清单]
  F -->|不一致：开发构建| H[更新锁文件并打印差异] --> G
  F -->|不一致：--release / --locked| X[失败]
  G --> I[各平台生成注册代码、合并源码目录]
  I --> J[编译器包装追加 libs/frameworks]
  J --> K[Gradle / javac / Xcode / hvigor]
```

收集器位于框架的 `scripts/lib/plugins.cjs`，生成 `_build/moonbow/plugins-<平台>.json`。各平台脚本使用同一框架版本的生成器。自定义 `mobile_script` 可将构建交给框架脚本。`mb plugins` 和 `mb plugins --check` 检查整个应用，包括测试依赖，具体构建只按入口的源码依赖选取插件。

### 5.1 Android

**Gradle 工程**（`mb build apk`、`appbundle`、`run`）

mb 生成一个库模块 `_build/android/moonbow/`，包含：
- 框架宿主 `android/host`；
- 所有插件的 Java 源码；
- 生成的 `dev/gpui/GeneratedPlugins.java` 和保留宿主类的 R8 规则；
- 合并后的插件 Manifest；
- `consumerProguardFiles`；
- `api(...)` 声明的 Maven 依赖。

应用模块改成 `implementation(project(":moonbow"))`。这样做的原因：
- Manifest 合并、混淆规则传递、传递依赖都交给 AGP 处理；
- 插件代码引用 `dev.gpui.*` 时能编译通过；
- 应用里的 Kotlin 代码照常调用这些类。

已有应用需要在根工程声明 `com.android.library`，在 `settings.gradle.kts` 中读取 `moonbow.properties` 的 `moonbow.module` 并引入 `:moonbow`。在 `app/build.gradle.kts` 删除直接引用宿主源码和逐个添加依赖的旧代码，改用 `implementation(project(":moonbow"))`。mb 检测旧写法并打印迁移代码，Gradle 文件由应用维护。

**独立 APK**（`scripts/android.sh`，javac + d8 + aapt2）
- 插件的 Java 源码和生成的注册类一起交给 javac；
- `jars` 按 sha256 下载后加入 classpath 和 d8；
- Manifest 片段由 mb 插到框架 Manifest 的 `</application>` 和 `</manifest>` 前面。这个 Manifest 本来就由 mb 管理，不是用户文件。

独立 APK 模式要求每个 Maven 坐标附带完整的 jar 列表和摘要。需要 AAR 或由 Gradle 解析依赖时使用 Gradle 工程。插件宿主源码目前只支持 Java，应用自己的 Gradle 模块可以使用 Kotlin。

**原生库**：Android 的最终链接经过 `mobile-moon-cc.sh`，mb 通过环境变量把清单里的 `libs` 传给它追加。

### 5.2 iOS

- mb 把框架的 `ios/swift`、各插件的 `ios` 源码和生成的 `GeneratedPlugins.swift` 汇集到 `_build/ios/host/`，通过 `Moonbow.xcconfig` 里的 `MOONBOW_IOS_HOST` 传给 Xcode。
- 汇集目录使用文件副本。生成器跳过内容未变的文件，删除已移除的插件源码。
- 现有工程只需要改 pbxproj 里这一个路径。mb 可以精确替换，替换前核对原文。
- 同步组路径为 `$(MOONBOW_IOS_HOST)`，插件和框架代码都编进 Runner 模块。
- `frameworks` 追加进 `gpui_moon.flags`：现在 Xcode 已经通过 `OTHER_LDFLAGS = @gpui_moon.flags` 读取这个响应文件。
- 已知限制：mb 汇集的 Swift 只编进 Runner。AnyVeil 的 DnsTunnel 这类扩展 target 要用插件能力时，需要应用自己把源码加到扩展里（AnyVeil 的 `EngineBridge.swift` 就是这样共享的）。第一版不处理扩展 target。

### 5.3 鸿蒙

- 插件 `.ets` 复制到 `entry/src/main/ets/gpui/plugins/<插件>/`，生成 `gpui/plugins/GeneratedPlugins.ets`。`gpui/` 目录本来就由 mb 每次 `rsync --delete` 覆盖，已被 git 和热重载监听排除，不需要新的忽略规则。
- `libs` 由 `mobile-moon-cc.sh` 追加。
- ohpm 依赖（第三方 har）放到第三阶段。第一版只支持系统 Kit，因为写入 `oh-package.json5` 就要改用户文件。

### 5.4 Windows

Windows 桌面应用（`main/` 入口）由 `mb build` / `mb run` / `mb test` 在编译前调用 `scripts/lib/plugins.cjs`，把结果写到 `_build/moonbow/plugins-windows.json`，并由 `scripts/lib/plugins-windows.cjs` 生成、编译：

- 生成 `_build/moonbow/windows/GeneratedWindowsPlugins.c/.h`：按插件 id 排序，每个插件拿到独立的静态 `MoonbowPluginApi` 副本（含自己的 `plugin_id`），入口调用用 MSVC 结构化异常包住，入口返回非零时记日志并跳过，不阻塞其他插件。
- 把生成文件和插件的 `.c`（以及 `.h` 依赖）用当前 MSVC/SDK 环境编译成 `_build/moonbow/windows/obj/<内容摘要>/*.obj`；摘要不变时复用目标文件。include 路径包含框架 `include/`、生成目录和所有插件 `sources` 目录。
- 目标文件经 `_LINK_` 和静态库一起链接进应用 exe。`mb build` 的 debug/profile/release 都可用；`mb plugins` 生成注册文件并报告 Windows 宿主代码和锁文件变化；`mb plugins --check`/`--locked` 与移动端语义一致。构建期不执行插件提供的任何脚本。
- 没有 `windows.plugin` 的插件（例如 `http/winhttp`、`moonbow_secure_storage` 的 `windows: {}`）不生成入口，也不启用宿主；没有 Windows 插件的应用在 Windows 上 `@channel` 仍然返回 `unavailable`。
- 示例插件在 `examples/windows_plugin_echo/`（异步应答、错误、取消、流事件、宿主→MoonBit 消息），它同时被 `scripts/test/c/windows_plugins_test.c` 和 Windows CI 编译/运行。

示例清单和 C 入口：

```json
{
  "moonbow": ">=0.15.0 <0.16.0",
  "windows": {
    "plugin": "moonbow_windows_example_plugin_register",
    "sources": ["windows"]
  }
}
```

```c
#include <moonbow/plugin.h>
#include <moonbow/channel_codec.h>

static void echo_handler(MoonbowPluginRequest *req, const char *action,
                         const uint8_t *data, int32_t len, void *user_data) {
  (void)action; (void)user_data;
  moonbow_plugin_reply_ok(req, data, len);  // 任意线程；框架在工作线程池调用
}

int32_t moonbow_windows_example_plugin_register(const MoonbowPluginApi *api) {
  if (!api || api->abi_version != MOONBOW_PLUGIN_ABI_VERSION) return -1;
  return api->register_handler(api->host, "moonbow.example/echo",
                               MOONBOW_PLUGIN_KIND_METHOD, echo_handler, NULL);
}
```

`include/moonbow/plugin.h` 的 ABI 版本为 1：`MoonbowPluginApi` 提供 `abi_version`、`plugin_id`、`host`、`register_handler`（binary=0 / method=1 / stream=2）和 `log`；请求侧提供 `moonbow_plugin_request_kind`、`moonbow_plugin_request_channel`、`moonbow_plugin_reply_ok`、`moonbow_plugin_reply_error`、`moonbow_plugin_reply_event`、`moonbow_plugin_reply_end`、`moonbow_plugin_is_cancelled`；`moonbow_plugin_send_message` 让插件主动调用 MoonBit 的 `MessageChannel::set_handler` 处理器。线程约定：

- 入口在第一个窗口创建前、UI 主线程调用一次，随后处理器在框架工作线程池（默认 4 个并发线程）运行；不要在处理器里调用 MoonBit。
- 回复、事件、结束可以从任意线程提交，只进入交付队列；宿主只在 UI 主线程下一轮事件循环（`run_sdl` 的 `windows_plugins_poll`）调用 `@channel.deliver`，不重入、不阻塞动画和输入。
- 取消后（`moonbow_plugin_is_cancelled` 返回 1；或请求已结束）句柄立即失效，迟到的回复/事件被宿主丢弃；宿主退出时取消挂起请求、清空队列并等工作线程结束。
- `include/moonbow/channel_codec.h` 提供与 `channel/codec.mbt` 完全一致的 C 侧 Value 编解码（null/bool/int/double/string/bytes/list/map，严格 LEB128、UTF-8、深度 128、重复键/尾部字节检查），`platform/channel_codec.c` 实现，带共享向量测试。
- Windows 宿主文件：`platform/windows_plugins.c`（MoonBit ABI 胶水）、`platform/windows_plugins.h.inc`（队列/线程/取消/交付）、`platform/windows_plugins.mbt`（绑定 `@channel.deliver`）；`channel/channel_native.mbt` 在 `@host.WINDOWS` 走 `gpui_windows_channel_send`，否则保持原来的移动端分支或 `unavailable`。

### 5.5 权限、entitlements 和锁文件

| 平台 | 项目 | mb 的处理 |
|---|---|---|
| Android | 普通权限、组件声明 | 自动合并，记入锁文件 |
| Android | 危险权限（运行时授权） | 自动合并，记入锁文件，构建报告里单独标出 |
| iOS | entitlements | 只检查。签名的描述文件里必须开通相应能力，自动写入也没用。缺失时报错，并给出要加进 `.entitlements` 的键 |
| iOS | Info.plist 用途说明 | 只检查。文案要由应用自己写 |
| 鸿蒙 | `module.json5` 权限 | 只检查。`reason` 要引用应用的字符串资源 |

`moonbow.plugins.lock` 示例：

```json
{
  "version": 1,
  "plugins": {
    "xlz-star/moonbow_secure_storage": {
      "module_version": "0.1.0",
      "manifest": "sha256:…",
      "sources": { "android": "sha256:…" },
      "requires": {
        "android": { "plugin": "dev.moonbow.securestorage.SecureStoragePlugin", "proguard": ["proguard-rules.pro"] },
        "ios": { "frameworks": ["Security", "CoreFoundation"] },
        "ohos": { "libs": ["asset_ndk.z"] }
      }
    }
  }
}
```

插件升级或新增插件时，开发构建会打印类似 “xlz-star/foo 0.2.0 新增 Android 权限 CAMERA、宿主源码有变化” 的差异，并更新锁文件；发版构建发现不一致就失败。`mb plugins` 列出当前所有插件以及它们引入的东西。

### 5.6 热重载（`mb run --watch`）

- 插件的宿主源码或清单变化、插件增删（`moon.mod` 变化），都按现有的“非 `.mbt` 文件变化”处理：保存状态，增量原生构建，重启后恢复状态。不支持热替换宿主代码，这一点和 Flutter 一致。
- `moon.work` 引入的本地模块自动加入监听。框架本身不在监听范围。
- 注册表里的插件在会话期间不会变，不监听。
- 插件 MoonBit 代码的改动按普通 `.mbt` 处理，可以热重载。

## 6. 各平台宿主接口

框架的 Java 包名仍是 `dev.gpui`，本设计不改。

### Android

插件实现 [`dev.gpui.GPUIPlugin`](../android/host/dev/gpui/GPUIPlugin.java)，在 `onAttach(GPUIPlugin.Binding binding)` 中取得 `applicationContext()` 和 `messenger()`。宿主在第一次启动 MoonBit 之前完成注册。

需要界面的插件还要实现 `GPUIPlugin.ActivityAware`。`onActivityAttached` 收到 `GPUIPlugin.ActivityBinding`，`onActivityDetached` 后释放对 Activity 的引用。配置变化时会重新附加。

| `ActivityBinding` 方法 | 用途 |
|---|---|
| `activity()` | 取得当前 Activity |
| `startActivityForResult(intent, callback)` | 启动界面，结果交给这次调用的 `ActivityResult` |
| `requestPermissions(permissions, callback)` | 请求运行时权限，结果交给这次调用的 `PermissionResult` |
| `addOnNewIntentListener`、`addOnResumeListener`、`addOnPauseListener` | 监听当前 Activity 的事件，分离时自动移除 |

- `GPUIActivity` 继承的是 `android.app.Activity`，不是 `ComponentActivity`，所以用不了 AndroidX 的 `registerForActivityResult`。宿主自己实现 requestCode 表：从固定区间（例如 `0x4D00` 起）分配，`onActivityResult`、`onRequestPermissionsResult` 按表找到回调，找不到的再交给子类。
- AnyVeil 的 `MainActivity` 继承 `GPUIActivity`，覆写 `onNewIntent` 时调用了 `super`，接入后不需要改。
- `VpnConsentActivity` 这种“启动另一个 Activity 再拿结果”的场景，可以直接用 `startActivityForResult`。

### iOS

```swift
@MainActor
protocol GPUIPlugin: AnyObject {
    init(registrar: GPUIPluginRegistrar) throws
}

@MainActor
final class GPUIPluginRegistrar {
    let messenger: GPUIMessenger
    let id: String
    var viewController: UIViewController? { get }
    func onOpenURL(_ handler: @escaping (URL) -> Bool)
    func onForeground(_ handler: @escaping () -> Void)
    func onBackground(_ handler: @escaping () -> Void)
}
```

- `GPUIEngine` 在启动 MoonBit 前调用生成类的 `register(_:)`。自定义 SceneDelegate 或 `GPUIViewController` 子类的应用沿用这个注册入口。
- 只有声明了 `hooks: ["open_url"]` 的插件需要应用转发链接：`scene(_:willConnectTo:options:)` 里调用 `GPUIEngine.shared.connect(session, connectionOptions)`，`scene(_:openURLContexts:)` 和 `scene(_:continue:)` 里调用 `GPUIEngine.shared.open(…)`，它先交给插件，插件没处理的交给 MoonBit 的 `App::on_open_link`（见[链接](links.md)）。以前的 `GPUIEngine.shared.plugins.open(contexts)` 只交给插件，仍然能用。mb 检查应用的 Swift 源码里有没有其中一种，没有就报错并给出代码。

### 鸿蒙

```ts
export interface GPUIPlugin {
  readonly name: string            // 插件自报，ArkTS 没有可靠的类名反射
  onAttach(binding: GPUIPluginBinding): void
  onDetach?(): void
}

export interface GPUIPluginBinding {
  readonly messenger: GPUIMessenger
  readonly context: common.UIAbilityContext
  onNewWant(listener: (want: Want) => boolean): void
  onForeground(listener: () => void): void
  onBackground(listener: () => void): void
}
```

- 鸿蒙的权限请求和 `startAbilityForResult` 都返回 Promise，不需要宿主转发结果，这一点和 Flutter OHOS 的结论一致。
- 模板的 `EntryAbility` 要在 `onCreate` 里调用 `GPUIPlugins.attach(this.context)`，并转发 `onNewWant`。现有应用缺这几行时，只有在用到鸿蒙宿主插件的情况下 mb 才报错并给出代码。

### Windows

Windows 的宿主接口是 C ABI（§5.4，`include/moonbow/plugin.h`）。入口在首帧前由生成的 `GeneratedWindowsPlugins.c` 调用；`MoonbowPluginApi`、`MoonbowPluginRequest` 和 `moonbow_plugin_*` 函数就是插件能依赖的全部接口。Windows 插件不需要声明 MoonBit 包依赖，只要把包放进应用入口的 `source` 导入闭包（`main/moon.pkg` 导入它），让 `mb plugins` 收集到清单并把 C 源编译进应用。

测试 Windows 插件：`node --test scripts/test/*.test.cjs` 覆盖清单/锁/生成器/构建命令，`scripts/test/c/windows_plugins_test.c` 用同一份宿主核心（本机 `MOONBOW_PLUGINS_PORTABLE` 用 pthread；Windows CI 用 Win32）编译并运行示例插件。Windows CI 还会对示例应用运行 `mb plugins --check` 和 debug/profile/release 的 `mb build`。

## 7. MoonBit 侧约定

```
secure_storage/              对外 API：SecureStorage、Options、open(app, options)
secure_storage/native.c      各平台实现，按 #if 分段
secure_storage/moonbow-plugin.json
secure_storage/android/…     宿主源码（只有需要时才有）
```

规则：
1. **按平台选择用常量**。导入 `xlz-star/moonbow/host` 后读取 `IOS`、`ANDROID`、`OHOS`、`MACOS`、`WINDOWS`、`LINUX`。
2. **每个 extern 在所有平台都要有 C 定义**。moon 没有按操作系统的条件编译，`if @host.ANDROID` 分支里引用的符号在 iOS 上照样要链接得到。`native.c` 用 `#if defined(__ANDROID__)`、`TARGET_OS_IPHONE`、`__OHOS__` 等分段，非目标平台返回“不可用”。这就是 `http/*` 现在的写法，这里把它写成规则。无用的代码由 `--gc-sections`、`-dead_strip` 去掉。
3. **公开 C 头**位于 `include/moonbow/`。使用 `#include <moonbow/jni.h>`、`#include <moonbow/GPUI.h>` 或 `#include <moonbow/background.h>`，构建时由 mb 设置头文件路径。
   将各平台实现分别写入 `.c` 文件并逐个列入 `native-stub`，在文件内用平台宏选择实现。仅修改被 `#include` 的 `.inc` 或头文件时，Moon 的增量构建可能复用旧对象。
4. **Windows** 的系统库在 C 里写 `#pragma comment(lib, "advapi32")`。桌面 Windows 用 MSVC，mb 在那里没有编译器包装。Windows 插件 C 源放进清单的 `windows.sources`（只允许 `.c/.h`），入口函数写进 `windows.plugin`；插件头文件用 `<moonbow/plugin.h>` 和 `<moonbow/channel_codec.h>`，由 mb 自动把框架 `include/`、生成目录和插件源码目录加入 include 路径。
5. **不自动初始化**。应用显式调用 `@secure_storage.open(app, …)`，和 `@system.client(app)` 一样。
6. **通道名加插件前缀**：`<模块名>/<通道>`，例如 `xlz-star/moonbow_secure_storage/store`。
7. **只用通道、没有 C 的插件**（例如把 AnyVeil 的 `anyveil.engine` 做成插件）不需要 `native-stub`，只写 MoonBit 和宿主源码。

在桌面上直接 `moon test` 插件包时，没有 mb 的编译器包装，用到系统库的 FFI 测试会链接失败。这类测试用 `mb test` 跑；纯 MoonBit 的逻辑放在不带 C 的包里，用 `moon test` 照常测试。

## 8. 测试支持

在 `@testing.run` 的测试体或 `setup` 中安装通道替身。调用后用 `t.pump()` 推进到下一轮事件，再断言回复。`@testing.run` 和 `@testing.variants` 会在每轮结束时移除替身、取消待交付请求和事件订阅。手动创建 `Tester` 时调用 `finish()` 完成清理。

```moonbit
@testing.run(t => {
  @channel.mock_method("demo/echo", (_, value) => Ok(value))
  let received = Ref(false)
  @channel.MethodChannel("demo/echo").invoke("say", arguments=String("hi"), reply => {
    received.val = reply is Ok(@channel.String("hi"))
  }) |> ignore
  t.pump()
  assert_true(received.val)
})
```

消息、二进制和事件通道分别用 `mock_message`、`mock_binary` 和 `mock_stream`。事件源收到参数、事件发送函数和结束函数，返回取消订阅的函数。`unmock(name)` 可提前移除指定替身。安全存储也提供 `@storage.memory()`，每个实例独立，回调同步执行。

## 9. 版本兼容

- 清单的 `moonbow` 字段必填，应用自己的包除外。mb 用应用实际解析到的框架版本去比对，不满足时报错，并列出插件名、要求的范围和实际版本。
- 1.0 之前，minor 版本变化就算破坏性变更：宿主插件接口改动时同步提升框架的 minor 版本。第三方插件一般写 `>=0.15.0 <0.16.0`，框架升到下一个 minor 时由插件作者确认兼容后再放宽。0.15.0 的 Windows 插件宿主要求插件清单范围包含 0.15.0；`moonbow_secure_storage` 0.7.1 的范围是 `>=0.14.0 <0.15.0`，需要发布兼容 0.15.0 的新版本（0.8.0，范围 `>=0.15.0 <0.16.0`）并更新应用的锁文件。
- 框架自带的插件（本仓库 `http/*`，插件包属于 `xlz-star/moonbow` 模块本身）和框架同包发布，装进应用的版本必然就是应用解析到的框架版本，所以 mb 不比较它们的范围，升版时也不会因此报错；`mb plugins` 对它们显示“框架自带”。它们的清单仍要写一个合法范围，约定写成 `>=<首次随框架发布的 minor> <1.0.0`（当前是 `>=0.9.0 <1.0.0`），只是说明起始版本，不参与判断。
- 宿主模板升级不影响插件：插件只依赖 `dev.gpui.*`、`GPUIPluginRegistrar` 和 `GPUIPluginBinding` 这几个接口，生成的部分每次都重新生成。需要应用工程配合的地方（Gradle 模块、同步组路径、EntryAbility 转发、open_url 转发）由 mb 检测，缺了就报错并给出要加的代码。
- 不提供跳过版本检查的开关。本地开发插件时可以用 `moon.work` 指向框架源码。

## 10. 安全

- 第三方插件能把任意 Java、Swift、ArkTS 或 Windows C 代码编进应用，并申请权限和 entitlements。插件系统挡不住恶意插件（MoonBit 代码本身也能做同样的事），能做的是让变化**可见**：
  - 锁文件记录宿主源码摘要，以及插件引入的权限、entitlements、依赖。插件升级时，代码评审能看到具体变了什么。
  - `--release` 和 `--locked` 构建要求锁文件一致。
  - 构建报告单独列出危险权限和 entitlements。
  - Windows 插件清单只允许 `plugin`/`sources`/`static_libs`，源码只收 `.c/.h`，路径必须在包内，入口必须在 `.c` 里有定义；`mb plugins` 列出 Windows 宿主代码和源码目录，`moonbow.plugins.lock` 记录 `sources.windows` 摘要与 `requires.windows`。
- mb 不执行插件提供的脚本。依赖模块自带的 moon prebuild 也会在构建时执行，这是 moon 本身的机制，mb 管不了，但 `mb plugins` 会列出带 prebuild 的依赖模块。
- jar 一律校验 sha256。

## 11. 内置传输包和独立插件

五个 HTTP 传输包和五个 [WebSocket](websocket.md) 传输包都使用插件清单；Windows 最小 C 插件示例见 `examples/windows_plugin_echo/`。Android 的 Maven 坐标、独立 APK 的 jar 摘要和混淆规则见 [OkHttp 清单](../http/okhttp/moonbow-plugin.json)。鸿蒙 RCP 通过 `sdk` 选择 HMS SDK，Windows 用 MSVC 指令链接 WinHTTP。鸿蒙的 WebSocket 由插件自带的 ArkTS 类实现，`EntryAbility` 要接入 `GPUIPlugins`。

`xlz-star/moonbow_secure_storage` 独立发布。只在应用导入该模块时才引入下列后端。

| 平台 | 实现 | 是否需要宿主代码 |
|---|---|---|
| iOS、macOS | Keychain `SecItem*`，C 直接调用；可选 accessibility（默认 `AfterFirstUnlockThisDeviceOnly`）和 access group | 否 |
| Android | AndroidKeyStore 的 AES-GCM 密钥加密，写入 `noBackupFilesDir`，用一个 Java 类实现，经由 JNI 调用。不依赖已弃用的 EncryptedSharedPreferences | 是，这一步正好验证 Android 宿主源码路径 |
| 鸿蒙 | Asset Store Kit 的 C 接口（OpenHarmony sysroot 里的 `asset_api.h`、`libasset_ndk.z.so`） | 否 |
| Windows | Credential Manager `CredWriteW`/`CredReadW` | 否 |
| Linux | libsecret，用 dlopen 加载，没装时返回“不可用” | 否 |

存储格式使用带版本号的命名空间。服务名和键各为 1 至 100 个 UTF-8 字节，值最多 1024 个 UTF-8 字节，超限返回 `ValueTooLarge` 并保留原值。`read` 以 `Ok(None)` 表示缺失，以 `Ok(Some(""))` 表示空字符串，`delete` 可以重复调用。

`xlz-star/moonbow_webview` 也独立发布，用各平台系统自带的 WebView。macOS、iOS 和 Windows 是 C 直接调用，Android 是一个 Java 类，鸿蒙是一个 ArkTS 类，后两者走消息通道。它可以当作“原生视图 + 消息通道”的完整例子。

当前版本不生成类型化通道代码，不管理远程 Swift 包、ohpm 依赖和 iOS 扩展 target。
