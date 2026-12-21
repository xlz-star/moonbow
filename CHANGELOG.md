# 更新日志

## 框架 0.9.0、CLI 0.10.0

- 导航和底部面板支持 `spring`，松手后保持速度，短距离拖动也会平滑收尾。`duration` 控制默认弹簧的周期。
- 新增 `Div::liquid_glass`，可调整背景折射、模糊、表面色和光源位置。新增 `Div::on_touch` 和 `Window::dispatch_touch`，支持移动端落指反馈和横向拖选。已有工程需同步更新移动宿主并重新编译。
- 新增 `kit.Navigation` 和 `PageSnapshot`，支持双页转场、滑动返回、全屏面板和离场完成回调。底部 `Sheet` 可开启拖动关闭，业务拒绝关闭时回弹。
- iOS 支持边缘返回，Android 14 起支持预测性返回，旧版 Android 和鸿蒙支持系统返回。已有 Android 和鸿蒙工程请按[宿主接入说明](README.md#页面转场与交互式返回)更新。
- 桌面未被控件处理的 Escape 可关闭顶层面板或返回上一页。修复移动端导入 `kit` 时桌面进程依赖导致的构建失败。
- 优化液态玻璃的局部失效、背景缓存复用、零模糊路径、透明图元合批和文字图集增量更新，减少 Android GLES 上的整帧重绘。
- CLI 新建项目默认依赖 Moonbow 0.9.0。

## 框架 0.8.0、CLI 0.9.0

- 支持 Mooncakes 包通过 `moonbow-plugin.json` 声明宿主源码、系统库、权限和 Android 依赖。`mb plugins` 列出插件并生成注册代码，`mb plugins --check` 只校验锁文件。
- 请提交应用的 `moonbow.plugins.lock`。release 构建和 `--locked` 拒绝未确认的变化。已有移动工程按构建提示迁移，见[插件文档](docs/plugins.md)。
- 公开 `xlz-star/moonbow/host`、插件 C 头和通道测试替身。`mb run --watch` 支持本地工作区插件。
- 桌面 `mb run --watch` 读取项目版本和 `--define`。各平台、构建模式和开发会话分别保存常量和产物清单，避免并行构建时互相覆盖。
- HTTP 各平台实现改用插件清单。Android 的 Gradle 工程改为依赖 `:moonbow`，独立 APK 继续校验 jar 摘要。
- 独立模块 `xlz-star/moonbow_secure_storage` 0.1.0 支持六个平台的系统安全存储和隔离的内存测试存储。每个值最多 1024 个 UTF-8 字节，空字符串与缺失分开处理。

## 框架 0.7.1、CLI 0.8.2

- 修复：框架作为 Mooncakes 依赖（装在 `<应用>/.mooncakes/xlz-star/moonbow`）时，Android 打包找不到框架包声明的 Java 依赖（`android-deps.txt`），APK 里缺少 OkHttp，用到 `http/okhttp` 的应用联网失败。`mb build apk`、`appbundle` 和 `scripts/android.sh apk` 都受影响。
- 修复：用框架自带的 iOS 流程时，`mb run -d ios --watch` 链接失败（找不到 `moonbow_bind_render`）；自定义 `mobile_script` 在 iOS 热重载时 `MOONBOW_ROOT` 现在也指向带编译钩子的框架副本，和 `GPUI_ROOT` 一致。
- `mb create` 新建的应用依赖框架 0.7.1。

## CLI 0.8.1

- `mb build` 的桌面产物路径改为从 moon 的输出读取，用注册表的框架（不在工作区里）时也能列出产物。

## 框架 0.7.0、CLI 0.8.0

打包和发布对齐 Flutter，覆盖桌面、iOS、Android 和鸿蒙。

### 新增

- `appinfo` 包：`version()`、`build_number()`、`build_mode()`、`constant(name)`、`constants()`，由 mb 构建时写入。
- 版本号写在 `moonbow.json` 的 `"version": "x.y.z+N"`，`--build-name`、`--build-number` 覆盖，mb 写进 iOS（主程序和扩展一致）、Android、鸿蒙的工程。
- 所有 `build`、`run` 支持 `--debug`、`--profile`、`--release`；`build` 默认 release，`run` 默认 debug。
- 编译期常量 `--define 名字=值`、`--define-from-file`（`.json` 或 `.env`）。
- `mb build ipa` 改为 archive 加 `-exportArchive`：`--export-method`、`--export-options-plist`、`--no-codesign`；按导出方式为主程序和每个嵌入的扩展各找一个本机描述文件手动签名；`MOONBOW_XCODE_*` 透传 Xcode 构建设置；xcarchive 和 dSYM 保留。
- `mb build appbundle`（`aab`）、`--target-platform`、`--split-per-abi`；release 签名读 `android/key.properties`，没有时回落到 debug 证书并警告。
- 鸿蒙 `mb build app`；`hap` 和 `app` 按构建模式选 hvigor 的 buildMode。
- `mb create --platforms`（不给时交互勾选）和 `--org`；每个平台生成可提交的原生工程（`ios/` Xcode、`android/` Gradle、`ohos/` DevEco）。在已有应用里运行可以补上平台。
- `mobile_script` 收到和框架流程相同的一组 `MOONBOW_*` 环境变量，写进 `$MOONBOW_ARTIFACTS` 的产物由 mb 统一列出。

### 变更

- 移动端构建改用应用自己的原生工程，产物路径改为 `_build/<平台>/<类型>/<应用名>-<模式>.<扩展名>`，见 CLI 手册的“打包”。
- `--abi` 改为 `--target-platform`。
- `mobile_script` 不再收到 `BUNDLE_ID`、`ANDROID_SERIAL`、`SIMULATOR_UDID`、`HDC_TARGET`、`ANDROID_ABI`、`OHOS_ABI`，改用 `MOONBOW_DEVICE_ID`、`MOONBOW_ANDROID_ABIS`、`MOONBOW_OHOS_ABIS`；iOS 的构建动作 `simulator` 改为 `build`（加 `MOONBOW_IOS_SIMULATOR=1`）。
- `IOS_SIGN_IDENTITY`、`IOS_PROVISIONING_PROFILE` 不再使用，签名交给 Xcode 工程和导出选项。
- Xcode 和鸿蒙的工程模板移到 `templates/`。
