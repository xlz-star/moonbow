# 更新日志

## 未发布

**升级前先看**

- `kit` 组件自带的文字改为跟随界面语言，不再总是中文。桌面和移动端启动时按系统语言选，没有对应语言时显示英语。要固定中文，调用 `app.set_locale(@i18n.Locale::of("zh"))`。
- `DatePicker::render`、`Resizable::split` 和 `kit/editor` 的 `Editor::element` 多了必填参数 `window~`。
- `KeyBinding` 和 `WindowOptions` 多了字段。直接写结构体字面量的代码请改用 `KeyBinding::new`、`WindowOptions::new`。
- 滚动条平时隐藏，滚动时淡入，停止 1 秒后淡出。要一直显示，调用 `app.set_scrollbar_visibility(Always)`。
- 按词移动、按词删除和双击选词时，连续的汉字按词典分词，不再一次一个字。
- 测试里的 `tap_target()` 不再单独报整个被可点祖先盖住的小元素。要逐个检查，传 `merge_ancestors=false`。
- 已有的移动工程要同步更新宿主文件并重新编译原生库，步骤见 [iOS](docs/host-ios.md#已有工程迁移)、[Android](docs/host-android.md#已有工程迁移) 和[鸿蒙](docs/host-ohos.md#迁移已有工程)的迁移说明。鸿蒙的 `compileSdkVersion` 至少是 API 20。

**新增**

- Web 后端：同一套界面编译成 WebAssembly 在浏览器里运行，用 `mb create --platforms web .` 加入已有应用，见 [Web 宿主](docs/host-web.md)。
- 读屏：接入各平台的读屏接口，`kit` 组件都带角色、名字和状态，自绘控件用 `a11y_` 开头的方法声明，见[无障碍](docs/accessibility.md)。Linux 和鸿蒙还没有在真实系统上运行过。
- 多语言：新增 `i18n` 包和 `mb gen-l10n`，由 ARB 文件生成文案代码，见[国际化](docs/i18n.md)。
- 桌面：系统菜单栏、托盘、带点击回调的通知和自绘标题栏，见 [macOS](docs/host-macos.md)、[Windows 和 Linux](docs/host-windows-linux.md)。
- 移动端：双指捏合、旋转、平移和轻点，长按选择文字。各平台可以用 `platform_view` 嵌入 WebView 等原生视图（Linux 和 Web 除外），见[触摸和原生视图](docs/touch-and-platform-views.md)。
- `kit` 新增二十多个组件：树、表单、命令面板、侧边栏、标题栏、工具栏、状态栏、面包屑、分页、头像、时间选择、取色器、评分、步骤条、描述列表、悬停卡片、轮播、图表、设置页、通知和停靠面板。
- 按键绑定支持 `cmd-k cmd-s` 这样的多键序列，可以用 `unbind` 取消单个绑定，见[键位表和文本编辑](docs/keymap-and-editing.md)。
- `TextInput` 新增 `style_fn`，外观随主题切换自动更新。
- 新增 `Window::set_background`，运行中更换窗口底色。手机状态栏和键盘后面的颜色可以跟着深浅色变。
- `testing` 可以按读屏的角色和名字找元素、模拟多指手势、对比截图、替换平台通道，见[测试补充](docs/testing-golden-channel.md)。

**修复**

- 鼠标直接离开窗口时，`Div::on_hover` 现在会收到 `false`。
- Android 和鸿蒙的最低图形要求从 OpenGL ES 3.1 降到 3.0。macOS 上的鸿蒙模拟器只支持 3.0，之前应用一启动就退出。
- 手机上弹出软键盘时，正在输入的框会滚到键盘上方，键盘开着转屏后也一样。用 Tab 或键盘的“下一项”切到看不见的输入框、在看不见的输入框里继续打字时也会滚过去。
- 轻点按钮时，原来的输入框先收到失去焦点的回调，再触发按钮的点击。之前顺序相反，表单重置后会又出现“此项必填”。
- 停靠面板在窄窗口里会收窄两侧，给中心留出位置。手机竖屏放不下两侧时，展开一侧会收起另一侧。
- 只设一边或几边边框时，没设的边不再多出一条浅线。没有背景色的元素，边框边缘在非整数缩放的屏幕上不再发黑。
- 停靠面板的标签栏放不下时可以横向滚动，并自动露出当前标签。之前多出来的标签和关闭按钮会被旁边的区域盖住，折叠按钮会被挤出停靠区。
- 读屏拿到的元素边界不再超出外层 `overflow_hidden` 容器看得见的范围。
- Android 13 及以后的彩色 emoji 不再是空白。这些系统的 emoji 字体换成了矢量格式（COLR v1），现在可以画了，Linux 上同格式的字体也一样。
- 键帽 emoji（如 1️⃣）在 Android 上不再拆成数字、方框和空键帽，在 Windows 上不再是黑白数字，在 iOS 和 macOS 上后面不再多出一个字宽的空白。字体没有的变体选择符不再画成方框。
- ⚠️、☀️、©️ 这类带 U+FE0F 的符号，以及 ✅、⚡、☕ 这类默认就是 emoji 的字符，都显示为彩色。不带 U+FE0F 的 ⚠、☀、↗ 显示为单色。之前画成哪种取决于字体里有没有黑白字形，还会随之前显示过的文字变化。
- Android 上页面里先出现过 ⚠ 这类单色符号时，国旗 emoji 不再变成虚线框里的两个字母。
- 汉字、假名和全角标点的写法跟随界面语言：日文、韩文、台湾和香港繁体各用当地的字形，其他语言用简体中文的字形。之前只按简体中文显示。
- macOS 上可以显示韩文，之前是方框。
- Linux 上 `monospace` 文字在一些发行版里被画成比例字体，现在是等宽的。
- Linux 和 Windows 上，界面字体没有的文字（如韩文、泰文）加粗现在有效。之前常规体和粗体分成两个字体文件时，一直画成常规体。
- 手机上长按输入框不再读取剪贴板内容。之前从别的应用复制后，长按一下 iOS 会弹窗问是否允许粘贴，Android 12 起会提示应用读了剪贴板。现在只在点“粘贴”时才读。
- 鸿蒙上从别的应用复制文字后，长按菜单里有“粘贴”了，点了会弹出系统的粘贴按钮。
- iOS 上弹出、收起软键盘和旋转屏幕时，画面不再有一瞬间被拉伸。
- iOS 上快捷键提示显示为 `⌘,` 这样的写法，不再是 `Win+,`。iPad 外接键盘时，组件里的主修饰键改为 Command（⌘回车、⌘A、⌘点击多选），之前要按 Control。
- Linux 上快捷键提示里的平台键写成 `Super`，和原生菜单一致，之前写成 `Win`。
- 触屏上点下拉框、弹出框、菜单、悬停卡片的外面只关闭它们，不再同时触发下面的按钮。鼠标点击不变。新增 `Window::consume_press`。
- 在弹出框或悬停卡片里打开下拉框、组合框、菜单，选一项后外层不再跟着关闭。按在从元素里打开的弹层上，不再调用它的 `Div::on_mouse_down_out`。
- 手机上正在输入时点按钮、开关、切换按钮、滑块、页签，软键盘不再收起。
- iOS 和鸿蒙上快速滑到头、画面停住以后，紧接着的点按马上有效。之前约两秒内的第一下会被当成“按停惯性”吞掉。自己写移动宿主的应用可以用新增的 `Window::dispatch_scroll` 判断内容还动不动。
- iOS 和鸿蒙上拖动后停住手指再抬起，列表停在原处，不再按停住之前的速度滑出去。底部面板和 iOS 的返回手势也一样，停住再松手时按位置决定去留。
- 变高列表（`list`）滚到底后，继续往下滚交给外层容器，和其他滚动容器一样。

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
