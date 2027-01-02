# 更新日志

框架（`xlz-star/moonbow`）和命令行工具（`xlz-star/moonbow-cli`）分别编号，一起发布的写在同一节。日期是发布到 Mooncakes 的日期。0.5.0 之前的包名是 `xlz-star/gpui-mbt`。

## 框架 0.15.0、CLI 0.17.0（2027-01-02）

**升级前先看**

- 这是 1.0 之前的 minor 版本：第三方插件清单里的 `moonbow` 范围需要包含 `0.15.0`（例如 `>=0.15.0 <0.16.0`），否则构建时报范围不符。`moonbow_secure_storage` 0.7.1 的范围是 `>=0.14.0 <0.15.0`，需要发布兼容 0.15.0 的 0.8.0 并更新应用的 `moonbow.plugins.lock` 后才能升级框架；已发布的 0.7.1 不受影响。
- Windows 桌面新增 `@channel` 传输和原生 C 插件宿主（`include/moonbow/plugin.h`，ABI 版本 1）。没有 Windows 插件的桌面应用行为不变：`@channel` 仍返回 `unavailable`；macOS、Linux、Android、iOS、鸿蒙的通道实现和插件接口不变。
- Windows 插件清单的 `windows` 段从只有 `static_libs` 扩展为 `plugin`（入口 C 标识符）、`sources`（包内 `.c/.h` 目录）和 `static_libs`。旧清单 `windows: {}`（`http/winhttp`、`moonbow_secure_storage` 等）继续有效。

**新增**

- 框架：Windows 桌面插件宿主（`platform/windows_plugins.c`、`platform/windows_plugins.h.inc`、`platform/windows_plugins.mbt`）。`channel/channel_native.mbt` 在 `@host.WINDOWS` 经 `gpui_windows_channel_send` 发送，`run_sdl` 在首帧前初始化宿主并在每轮事件循环把回复/事件交给 `@channel.deliver`。支持 method/binary/stream、取消、错误码、宿主→MoonBit 消息；工作线程池默认 4 并发，阻塞的处理器不占用 UI 线程；回复/事件从任意线程提交，只在 UI 主线程下一轮事件循环交付；取消后丢弃迟到结果；退出时取消挂起请求、清空队列并回收线程。
- 框架：公开头 `include/moonbow/plugin.h`（`MoonbowPluginApi`、`MoonbowPluginRequest`、`moonbow_plugin_reply_ok/error/event/end`、`moonbow_plugin_is_cancelled`、`moonbow_plugin_send_message`、`MoonbowPluginEntry`）与 `include/moonbow/channel_codec.h`（与 `channel/codec.mbt` 一致的 C Value 编解码）；实现 `platform/channel_codec.c`，带与 MoonBit 共享的向量测试和错误/嵌套向量。
- 框架：`moonbow-plugin.json` 的 `windows.plugin/sources` 校验（C 标识符、入口定义存在、只收 `.c/.h`、包内路径、缺失入口报错）；`moonbow.plugins.lock` 记录 `sources.windows` 摘要与 `requires.windows`；`mb plugins`/`--check`/`--locked` 语义与移动端一致，并报告 Windows 宿主代码和源码目录。
- 框架：`scripts/lib/plugins-windows.cjs` 生成 `_build/moonbow/windows/GeneratedWindowsPlugins.c/.h`（按插件 id 排序、每个入口独立失败隔离、重复注册报错、每个插件独立静态 api 覆写 `plugin_id`、不执行插件脚本）；`scripts/lib/plugins.cjs`、`scripts/lib/desktop.cjs` 构建链与 CLI 把生成代码和插件 C 源用当前 MSVC/SDK 环境编译为目标文件并经 `_LINK_` 链接进 exe，include 路径含框架 `include/`、生成目录和插件源码目录；对象按内容摘要缓存；`mb build` debug/profile/release 均可用。
- 框架：最小 Windows 示例插件 `examples/windows_plugin_echo/`（异步应答、错误、取消、流事件/结束/错误、宿主→MoonBit 消息、退出清理）；`scripts/test/c/windows_plugins_test.c` 与 `scripts/test/c/codec_test.c`；Windows CI 工作流 `.github/workflows/windows.yml`（安装 MoonBit/MSVC/SDL3，运行框架/CLI/node/C 测试与示例应用 debug/profile/release 构建）。
- CLI：本地 Windows 插件构建集成（`desktop_plugins`/`desktop_env` 使用生成的 Windows 注册代码与目标文件）；`mb create` 新建应用使用框架 0.15.x；`mb plugins` 在 Windows 及 macOS/Linux 上生成 Windows 注册文件。

## 框架 0.14.4、CLI 0.16.0（2027-01-02）

**新增**

- 虚拟列表的增删、换位动画：`kit` 的虚拟列表 `v_virtual_list` 传 `key`（每一项一个稳定、互不相同的编号）就开了，插入的项淡入，删掉的项在原处淡出，其余的项滑到新位置。组件库的 `List` 用 `animate_items` 打开同样的效果。虚拟化不变：每帧仍只构建看得见的项，普通滚动不播动画，滚出视口的项立刻释放。
- CLI：`moonbow.json` 支持 `build`、`run` 默认值和 `variants` 命名变体，用 `--variant 名字` 选择；`mb config show` 显示最终生效的值和来源，`mb config check` 校验配置、变体、常量文件、版本号、`mobile_script`，以及已声明的资源、链接和桌面配置。新增 `--codesign`、`--no-simulator`、`--no-split-per-abi` 覆盖配置默认值。
- CLI：`build.output_dir`、变体里的 `build.output_dir` 和 `--output-dir` 指定最终产物的输出目录，优先级和其余配置一致（命令行 > 变体 > `build` 段 > 默认）。未设置时仍是原来的 `_build/...` 布局；相对路径相对应用根目录，不存在的目录会自动创建，不能指向应用根目录、它的上级目录、文件系统根目录或已有文件。桌面、Web、Android、iOS、OHOS 的最终产物和自定义 `mobile_script`（读 `MOONBOW_OUTPUT_DIR`）都按它放置，中间的编译文件仍在 `_build/` 下。
- CLI：`mb build` 所有目标结束时打印统一的构建总结：第一行是目标、构建模式和版本号（`✓ <目标> <模式> 构建完成，版本 <版本号>+<构建号>`），下面逐行列出产物路径和大小（目录递归求和，支持 B、KB、MB、GB），相对路径优先相对应用根目录显示，产物路径按规范化的绝对路径去重，自定义脚本通过 `MOONBOW_ARTIFACTS` 报告的产物同样纳入。找不到的产物标“未找到”，没有报告产物时明确写出来。`MOONBOW_ARTIFACTS` 仍是一行一个路径，构建脚本的输出、退出码和 `--analyze-size` 的结果格式不变。

## 框架 0.14.3（2026-12-30）

**改进**

- `animated_list`：几项同时滑动时，挪得最远的画在最上面。以前按列表顺序叠放，把靠后的一行提到最前面时，它会被让位的各行盖住一会儿。

**修复**

- 动画在延迟期间不再每帧重画：延迟期间窗口不再为此唤醒，延迟结束后照常开始播放。`Transition::with_delay`、`Timing` 的延迟、`Sequence` 里靠延迟停留的步骤，以及悬停等状态样式的颜色过渡都是这样。

## 框架 0.14.2（2026-12-28）

**新增**

- `animated_list` 的 `moving`：给正在换位的项加样式，例如垫一层底色，免得没有底色的行互相穿过时文字叠在一起。滑动中的项现在画在停着的上面。
- `App::motion_time`：动画用的时间，自己按时间算动画时用它代替 `App::now`。`App::hold_motion` 给自己写的宿主用。

**修复**

- iOS：点按钮的同时弹出或收起键盘时，动画不再跳过开头一截。系统接口会占住主线程几十到几百毫秒，以前这段时间也算进了动画，第一次弹出键盘时动画几乎看不到。

## 框架 0.14.1（2026-12-28）

**修复**

- iOS：带工具栏的数字、小数键盘（`return_key` 是 `Done` 或 `Next`）收起后，画布和安全区回到原样。以前 `window.insets().ime.bottom` 停在工具栏的高度，应用会以为键盘还开着；没有打开 `edge_to_edge` 的应用，画布底部会少一条。
- iOS：这种键盘收起时，画面跟着动画平滑移动，不再中途跳到终点。

## 框架 0.14.0、CLI 0.15.0（2026-12-28）

**升级前先看**

- 动画的 `id` 从第一个参数挪到了末尾，并且可以不写，默认用调用处的源码位置。涉及 `Window::transition`、`transition_with_status`、`spring`、`animate_keyframes`，以及 `with_animation`、`with_animations`、`motion_reveal`、`Presence::new`、`Sequence::new`。原来的 `window.transition("knob", x, policy)` 改成 `window.transition(x, policy)`；在循环里或者 `id` 带着代数的，改成 `window.transition(x, policy, id="row-\{i}")`。漏改的编译时会报错。
- 清单里写着 `<0.14.0` 的第三方插件要换成适配的版本，否则构建时报版本范围不符。`moonbow_secure_storage` 用 0.6.0，`moonbow_webview` 用 0.2.0，接口不变。

**新增**

- `Div::transition`：悬停、按下、焦点等状态样式切换，以及 `render` 里换颜色时，背景、边框和文字颜色平滑变化。
- `animated_list`：增删、换位带动画的列表，照常改数组就行。
- `animate_size`：内容变多变少时，占的高度（和宽度）平滑变化。
- `shared_element`：同一样东西从一处飞到另一处。放在 `kit` 的 `Navigation` 的两个页面里时，跟着转场和侧滑返回一起走。
- 播完回调：`transition`、`spring`、`animate_keyframes`、`with_animation` 的 `on_finish`，以及 `Presence::on_finish`、`Sequence::on_finish`。
- `Window::spring` 的 `velocity`：拖动松手时接上手指的速度。`transition` 和 `spring` 的 `from`：第一次出现时从别的值出发。
- `Animation::repeat_synced` 让先后出现的循环动画节奏一致，`Animation::with_max_fps` 限制循环动画每秒重画的次数，与 GPUI 相同。
- 两个动画在同一帧里共用了一份状态时，打印一行提示和源码位置。
- `Window::capture_paint`、`replay_shared` 和 `with_shared_scope`：自己做页面转场时支持共享元素。
- CLI：`mb create` 新建的应用使用框架 0.14.x。

## 框架 0.13.2（2026-12-28）

**升级前先看**

- 框架的公开接口没有变化。发布包里不再带 `examples/`，示例只放在 [GitHub 仓库](https://github.com/xlz-star/moonbow/tree/main/examples)里。直接导入 `xlz-star/moonbow/examples/...` 的代码，要把用到的示例复制到自己的项目里。

**改进**

- 发布包从 6.5 MB 减到 4.5 MB，文件从 1751 个减到 1060 个：示例、测试、开发工具和内置依赖里没用到的包都只放在仓库里。

## 框架 0.13.1（2026-12-26）

**升级前先看**

- 框架的公开接口没有变化。直接引用了示例包 `examples/showcase`、`examples/motion`、`examples/kit_gallery`、`examples/http_check` 的代码要改：界面改由 `mount_*` 打开，`bind_counter_keys`、`bind_todo_keys` 换成 `setup_counter`、`setup_todo`，`Todo::touch(cx)` 换成 `Todo::new(cx, touch=true, items=sample_items)`。

**新增**

- [moonbow skill](https://mooncakes.io/skills/xlz-star/moonbow)：教 AI 用 Moonbow 写界面、不开窗口测试和看画面、打包。源文件在 `skills/moonbow/`，用 `npx skills add xlz-star/moonbow` 安装，其他装法见 README 的“Moonbow CLI”。

**改进**

- 示例改用现在的写法：界面导出 `mount_*` 给各平台入口共用，控件和颜色用 `kit`，跟随系统的深浅色，多步流程用 `async`。`examples/snapshot` 输出 PNG，不再是 BMP。
- agent_chat：文件选择用框架的对话框，点系统通知切到对应的线程，图标按钮都有读屏名字。

**修复**

- 深色界面里看得见滚动条了：`Div` 和 `List` 的滑块按继承到的文字颜色选深浅，浅色文字用半透明的白，深色文字仍用半透明的黑。以前固定是黑色。
- `http/cupertino`、`websocket/cupertino` 不再调用 macOS 12 才有的 `NSURLSessionTask.delegate`，桌面应用的最低版本是 macOS 11.0。
- agent_chat：分支还没推送时直接创建 PR，只推送一次，不再反复推送。

## 框架 0.13.0、CLI 0.14.0（2026-12-25）

**升级前先看**

- 清单里写着 `<0.13.0` 的第三方插件要换成适配的版本，否则构建时报版本范围不符。`moonbow_secure_storage` 用 0.5.0，接口和已保存的数据不变。
- `Window::paint_path` 画出来的不再是精灵。测试里用 `window.scene().sprites()`、`path_sprites()` 找路径的，改用 `window.scene().paths()`，范围是 `path.bounds()`。
- `@scene.PrimitiveKind` 新增 `Path`，自己对它做完整匹配的代码要补上这一种。

**新增**

- 矢量路径改由 GPU 画：跟着元素的变换放大时边缘仍然清晰，位置可以是任意小数，每帧都变的图表和手写笔迹快很多（200 点的折线每帧的 CPU 开销从 1.4 毫秒降到 0.2 毫秒，1000 点的手写从 108 毫秒降到 2 毫秒）。写法不变。
- 独立插件 `moonbow_webview` 0.1.0：用系统自带的 WebView 显示网页，支持 iOS、macOS、Android、鸿蒙和 Windows，带跳转拦截、脚本调用、消息通道和 Cookie。
- CLI：`mb create` 新建的应用使用框架 0.13.x。

**修复**

- 曲线的边缘比原来准确。
- Windows：销毁原生视图时，视图自己的窗口过程能收到 `WM_DESTROY`。

## 框架 0.12.0、CLI 0.13.0（2026-12-25）

**升级前先看**

- 框架和 CLI 要一起升级，桌面打包两边都要新版。
- 清单里写着 `<0.12.0` 的第三方插件要换成适配的版本，否则构建时报版本范围不符。`moonbow_secure_storage` 用 0.4.0，接口和已保存的数据不变。
- 框架的原生库改名：Android 和鸿蒙的 `libgpui.so` 改为 `libmoonbow.so`，iOS 构建中间的 `libgpui_moon.a` 改为 `libmoonbow.a`。升级后第一次运行 `mb build`、`mb run` 或 `mb plugins` 时，会自动更新应用 `ohos/`、`ios/` 工程里的旧名字并列出改过的文件，请一起提交。升级后直接在 Xcode 里构建之前，也要先运行一次。
- 以下情况要自己改：
  - 自己复制了 Android 或鸿蒙宿主文件的工程，把宿主文件和库一起更新。
  - 自己管理的鸿蒙工程，`oh-package.json5` 的依赖名、`types/` 目录名和 `XComponent` 的 `libraryname` 都换成新名字。
  - 按文件名处理这个库的脚本，例如上传符号表。
- `mb build` 的桌面产物换了位置和形式：macOS 是 `_build/macos/<模式>/<名字>.app`，Windows 和 Linux 是 `_build/<系统>/<模式>/<应用名>/` 目录。以前的可执行文件仍在 `_build/native/` 里，但旁边不再放 `moonbow_assets/` 和 `moonbow_links/`，取用它的脚本要改成新位置。

**新增**

- `mb build` 产出能直接分发的桌面应用：macOS 的 `.app`，Windows 和 Linux 带齐 SDL3、资源和链接注册文件的目录，release 版去掉符号。Windows 的 release 版双击时不再多出控制台窗口。名字、标识和图标写在 `moonbow.json` 的 `desktop` 里，`mb create` 会按 `--org` 写好标识。签名和用 GitHub Actions 构建三个系统的方法见[发布桌面应用](docs/desktop-release.md)。
- `mb build --analyze-size`：构建后按文件、MoonBit 包和 C 目标文件列出产物的大小，结果同时写成 Dart DevTools 能打开的 JSON。用于桌面、APK、AAB、iOS、IPA 和 HAP 的 release 构建，见[分析体积](cli/README.md#分析体积)。

**修复**

- Linux 上的桌面应用可以链接了。0.11.0 到 0.11.2 报 `undefined reference to gpui_native_set_waker`。
- `mb build` 和 `mb run` 编译的 macOS 应用能在 macOS 11 及以上运行。以前最低版本等于构建电脑的系统版本，在旧一点的系统上打不开。需要别的下限时设 `MACOSX_DEPLOYMENT_TARGET`。升级后第一次构建会重新编译 C 代码。
- Android 接实体键盘时，焦点从内嵌的原生视图回到画布，整个画面不再罩一层灰。自己复制了宿主文件的工程要更新 `GPUIActivity.java`。

**改进**

- 没用到位图的应用不再带图片解码器，不用设置。arm64 的 release 库小约 440 KB（示例计数器从 3.98 MB 降到 3.53 MB）。用了 `img()`、`Window::paint_image`、`Window::image_size`，或者 `kit`、`markdown` 里显示图片的组件时照常链接，行为不变。文字里的彩色 emoji 在 Android 和 Linux 上是 PNG，解它的约 56 KB 代码始终保留。

## 框架 0.11.2、CLI 0.12.1（2026-12-25）

**新增**

- `http` 支持浏览器：`http/system` 在网页上用 `fetch` 收发，接口和原生平台相同，`Client::fetch`、`Client::serve_images` 也能用。不跟随重定向时读不到 3xx 响应，其他差别见 [HTTP 请求](README.md#http-请求)。`http/browser` 的 `client` 可以用 `credentials` 带上浏览器保存的 Cookie。
- 插件清单新增 `static_libs`：把自己编译的 C、Go、Rust 静态库链接进应用，各平台和 ABI 分开写，库更新后自动重新链接，见[接入 C 库](docs/native-libs.md)。应用自己的包里的清单可以不写 `moonbow` 版本范围。
- `App::reduce_transparency`：跟随系统的“降低透明度”设置，改变时重绘，`set_reduce_transparency` 由应用接管。半透明和玻璃效果要应用自己换成不透明的底色。自己复制了宿主文件的 Android 工程要更新 `GPUIActivity.java`。
- `android`、`ios`、`ohos` 的 `run` 新增 `edge_to_edge` 参数，默认关闭。打开后画面铺到状态栏、手势条和软键盘后面，应用用 `Window::insets` 读取被盖住的尺寸并留出位置，`Window::set_system_bars` 指定系统栏图标的深浅，见[铺满屏幕](docs/safe-area.md)。`kit` 的对话框、菜单、提示、通知和 `Sheet` 自动避开它们。自己复制了宿主文件的 Android 工程要更新 `GPUIActivity.java`，鸿蒙工程要更新 `GPUIController.ets` 和 `types/Index.d.ts`。
- `testing` 的 `Tester::set_insets` 模拟安全区和软键盘。

**修复**

- 宽或高超过 1023 个设备像素的路径和 SVG 现在画得出来。以前整条消失也不报错，高分屏上的 `Chart::area`、`Chart::line` 宽过约 511 就会遇到。
- 每帧形状都变的路径（实时图表、动画曲线）不再让内存一直增加。
- `mb create` 新建的项目使用本机注册表索引里同一个 minor 的最新框架版本，以前固定是发布 CLI 时的版本。
- 鸿蒙打包不再删除应用放在 `ohos/entry/libs/<ABI>/` 里的 `.so`，只替换框架自己的 `libgpui.so`。打包后核对这些库都在 HAP 或 `.app` 里，缺少时构建失败。以前建的工程如果要提交自带的 `.so`，把 `ohos/.gitignore` 里的 `entry/libs/` 改成 `entry/libs/*/libgpui.so`。

## 框架 0.11.1（2026-12-24）

**新增**

- `PullRefresh::top_inset`：内容从浮动标题栏下面滚过时，让指示器从标题栏下沿露出，见[滚动](docs/scrolling.md#下拉刷新)。

**修复**

- 鸿蒙上关掉“过渡动画”后，`App::reduce_motion()` 仍然是 `false`，动画照常播放。自己复制了鸿蒙宿主文件的工程要更新 `GPUIController.ets`。

## 框架 0.11.0、CLI 0.12.0（2026-12-24）

**升级前先看**

- 文字大小默认跟随系统设置，用户调过系统字号时已有应用的画面会变。自己已经按系统字号缩放过的应用要调用 `app.set_text_scale(1.0)`，否则会放大两次。
- `Window::text_style().style` 的字号和行高已经乘过文字缩放倍数，自绘控件不要再乘。逐个字段构造 `ResolvedText`、`TextRefinement` 的代码要补上新字段。
- `ImageSource` 多了 `Url` 和 `Asset`，对它的穷尽匹配要补上这两项。
- 图片不再一直留到窗口关闭。不显示的图片可能被淘汰，再次出现时重新加载；上限用 `App::set_image_cache_limit` 调整。
- `http` 的 `HttpError` 由 `enum` 改为 `suberror`，构造器不变。`testing` 的 `TesterError` 多了 `TaskFailed`，对它的穷尽匹配要补上这一项。
- `KitStrings` 多了 `pull_refresh`、`pull_refreshing`、`pull_refreshed`。逐个字段构造它的代码要补上，用 `..KitStrings::en()` 的不受影响。
- `list` 只响应竖向为主的滚动，和 `uniform_list` 一致。
- 宽高都给了的图片改为露出来才加载，没加载完就不再显示的会取消，本地文件也一样。要预加载，在绘制之外调用 `Window::image_size`。
- 加载失败的图片不再显示后会忘掉原因，再次出现时重试。
- 图集里的图片可能比原图小，原图尺寸用 `Window::image_size` 取。
- 绘制出错时窗口不再关闭，框架自动重建画面。`on_error` 每轮连续失败只调用一次，在立即重建也失败之后；要关窗口由应用自己处理。
- `gpu` 的 `RendererError` 多了 `DeviceLost`，对它的穷尽匹配要补上这一项。
- 已有的 Android 工程在 `AndroidManifest.xml` 的 `configChanges` 里加上 `fontScale`，否则用户改系统字号时会重建 Activity，见[迁移说明](docs/host-android.md#已有工程迁移)。
- 已有的鸿蒙工程要加 `configuration.json` 并在 `app.json5` 里引用，否则系统字号始终按标准大小算，见[迁移说明](docs/host-ohos.md#迁移已有工程)。
- 自己复制了 Android 或鸿蒙宿主文件的工程，要把宿主文件和 `libgpui.so` 一起更新。
- `Keystroke` 多了 `code` 字段，直接写结构体字面量的代码要补上 `code: None`。
- macOS 上按着 Shift 时，`Keystroke::key` 是不带 Shift 的键（`=` 而不是 `+`），打出的字符看 `key_char`。
- `FileDialog` 多了 `OpenFolder` 和 `OpenFolders`，对它的穷尽匹配要补上这两项。
- Linux 的文件对话框改用桌面门户和 `zenity`，不再支持 `kdialog`。
- `platform` 的 `WindowOptions` 多了字段。直接写结构体字面量的代码请改用 `WindowOptions::new`。
- 手机和网页上调用 `App::open_window` 会触发 `on_error`，以前没有任何反应。
- 有子窗口拒绝关闭时，父窗口的 `request_close` 返回 `false`。
- `Display` 多了 `Grid`，`Background` 多了 `Gradient`，`PrimitiveKind` 多了 `GradientQuad` 和 `GradientSprite`，对它们的穷尽匹配要补上。
- `Style` 多了字段，直接写结构体字面量的代码要补上。
- 自己读 `Scene` 图元的代码：多色标、径向和扫描渐变不在 `Scene::quads()`、`Scene::path_sprites()` 里，要读 `gradient_quads()` 和 `gradient_sprites()`。
- 输入法同时删除光标两边的文字，现在算一步撤销。
- 已有的 iOS 和鸿蒙工程要在 `SceneDelegate`、`EntryAbility` 里加转发代码，才能收到链接和恢复状态，见[生命周期](docs/lifecycle.md)。`moonbow.json` 声明了 `links` 却没有转发时，构建会报错。
- Android 子类覆写 `onStart`、`onStop`、`onSaveInstanceState`、`onNewIntent` 时要调用 `super`。声明了 `links` 时，启动界面的 `launchMode` 要能复用（模板是 `singleTask`）。
- iOS 插件的 `onOpenURL` 现在也会收到 Universal Links。
- 去掉 `@worker.spawn` 和 `Worker`。后台计算改用 `@worker.serve` 和 `@worker.Pool`，启动别的程序改用 `@process.spawn`，见[后台计算](docs/worker.md)。

**新增**

- 文字随系统字号缩放：Android、iOS、鸿蒙、Windows、Linux（Wayland）和 Web，运行中修改立即生效，`kit` 控件跟着长高。用 `Div::max_text_scale` 限制一块界面的倍数，自绘控件用 `Window::text_scale` 和 `kit.fit_text_height`，见[文字缩放](docs/text-scale.md)。
- `testing` 可以设置文字倍数，检查大字号下的布局。
- 手机滚动：下拉刷新 `PullRefresh`，可折叠标题栏和嵌套滚动 `NestedScroll`，侧滑操作 `SwipeActions`，虚拟网格 `uniform_grid`；`list` 和 `uniform_list` 支持吸顶分组标题，见[滚动](docs/scrolling.md)。
- `ListState::splice` 在列表中间增删项，正在看的内容不跳动。`ScrollBounce` 可以包住 `list`、网格和嵌套滚动。
- 用 `async fn` 写多步异步流程：`App::spawn` 和 `Context::spawn` 启动任务，`Client::fetch` 等待 HTTP 响应，支持取消、超时、全部等待和取最先完成的。实体释放后，它启动的任务自动取消，见[异步任务](docs/async.md)。
- `HttpError` 和 `ImageError` 可以直接转成说明文字。
- 界面测试结束时，有没结束的异步任务或没人接的错误会失败。
- 随应用打包图片、字体和数据文件：在 `moonbow.json` 的 `assets` 和 `fonts` 里声明，所有平台和构建模式都带上，声明有误时构建前报错。用新的 `assets` 包同步读取、按屏幕倍率选图、注册字体，见[应用资源和字体](docs/assets.md)。需要同时升级 CLI。
- `ImageSource::asset` 直接显示随包图片，按窗口缩放选用 `2.0x/` 等高分辨率版本，开发时保存图片后立即更新，见[图片](docs/images.md)。
- `mb create` 的新项目带 `assets/` 示例，iOS 工程带隐私清单 `PrivacyInfo.xcprivacy`。
- `TextSystem::load_font_family` 可以指定 `family`，和系统字体重名时用加载的字体。
- 网络图片 `ImageSource::url`，启动时用 `http` 包的 `Client::serve_images` 或 `App::set_image_fetcher` 接上下载器。相同地址只下载一次，最多同时下载 6 张，不再显示的自动取消，见[图片](docs/images.md)。
- 图片按显示尺寸解码，放大时在后台换成清晰的，期间接着显示旧的。
- 图片缓存有了上限，默认 100 MiB。移动端收到内存警告时清掉没在显示的图片。
- `paths` 包：应用数据、缓存、文档和临时目录，支持桌面和移动端，见[本地存储](docs/storage.md)。
- `prefs` 包：普通键值存储，自动落盘，支持多个命名空间，文件损坏时留备份并从空的开始，浏览器里写 `localStorage`。
- SQLite 可以用 `moonbitstack/moonsqlite`，接入步骤见[本地存储](docs/storage.md#sqlite)。
- `Window::record_paint` 和 `Window::replay_recording`：录下一段绘制结果，隔多少帧重放都不会丢图片。
- `Context::on_release`、`Context::observe_release` 和 `App::observe_release`：实体释放后回调一次，带上它最后的状态，用来断开连接、关闭文件等。
- 剪贴板可以一次写入文字、HTML、图片、文件和自定义数据，并能查询现有格式，见[剪贴板和文件](docs/clipboard-and-files.md)。
- 文件对话框支持选文件夹、限定文件类型和起始目录。`Window::prompt_files` 不阻塞界面，选完后回调。
- `Div::drag_out` 把文件、文字、图片拖到别的桌面应用，支持放下时才生成文件。
- 按键松开事件、捕获阶段的按键监听、键盘布局查询，以及按物理键位绑定快捷键（`cmd-[KeyZ]`），见[快捷键](docs/keymap-and-editing.md)。
- 桌面窗口可以保存和恢复位置，在运行中移动、缩放、置顶、最大化和全屏，并能枚举显示器，见[窗口](docs/windows.md)。
- 浮动面板、模态子窗口、弹层窗口，以及透明和模糊的窗口背景。
- `App::set_popup_windows` 打开后，菜单、选择框和提示可以超出窗口，默认关闭。
- Wayland 上可以拖动自绘标题栏。
- `testing` 可以模拟多台显示器和窗口移动。
- `websocket` 包：跨平台 WebSocket 客户端，支持子协议、请求头、心跳、消息上限、待发字节数和测试用的假连接，见 [WebSocket](docs/websocket.md)。
- 网格布局：固定、按比例、按内容和自动填充的行列，跨行跨列，从右往左时自动翻转，见[网格](docs/grid.md)。
- `Div::aspect_ratio` 和 `Img::aspect_ratio` 按宽高比算尺寸。
- `Div::line_clamp` 限制文字行数，省略号可以放在开头或中间，并能查询文字是否被截短，见[文字截短](docs/text-truncation.md)。
- 输入框格式化：最大长度、限定字符、手机号、银行卡、金额和自定义，见[输入格式化](docs/input-format.md)。
- 多色标线性渐变、径向渐变、扫描渐变和渐变文字，见[渐变](docs/gradients.md)。
- 应用级生命周期：`App::lifecycle` 查询、`App::observe_lifecycle` 观察前台、不活动、后台和即将结束，见[生命周期](docs/lifecycle.md)。
- 用链接打开应用：在 `moonbow.json` 的 `links` 里声明自定义协议和域名，构建时写进各平台工程，`App::on_open_link` 统一接收。Windows、Linux 上应用已在运行时转交给现有进程，网页可以用 `App::set_location` 改写地址栏，见[链接](docs/links.md)。需要同时升级 CLI。
- 状态恢复：应用被系统回收后重新打开时，恢复导航栈、滚动位置、输入框和自定义的值。
- `testing` 可以模拟生命周期变化、收到链接，以及保存后从头启动。
- 后台计算：`@worker.Pool` 在后台执行自己的 MoonBit 代码，不卡界面，支持 iOS、Android、鸿蒙、Web 和桌面，可以回报进度、取消、保留状态和开多个工作端，见[后台计算](docs/worker.md)。
- `testing` 可以用替身代替工作端，并模拟崩溃。
- `@process.spawn` 可以按帧读取二进制输出。

**修复**

- 消息流结束后，回调和它捕获的对象没有释放。
- 显卡驱动更新、设备丢失或绘制失败时，窗口关闭或应用退出。现在自动重建，应用状态、输入焦点和读屏内容都保留；连续失败时按 0.25、1、4 秒的间隔重试。
- Android 清单要求 OpenGL ES 3.1，实际只需要 3.0，应用商店会挡住只支持 3.0 的设备。模板已改，已有工程把 `glEsVersion` 改成 `0x00030000`。
- Android 的“无法显示应用界面”提示只在应用从未画出过画面时出现，期间继续重试，恢复后自动关闭。
- iOS、鸿蒙和 Android 默认滚动物理下，手指抬起后惯性仍按拖动算，拉出的边缘不能立即弹回。
- `list` 吞掉横向滚动，行里的横向滚动条收不到事件。
- 运行中改变文字倍数或行高时，`uniform_list`、网格、可折叠标题栏和展开的侧滑行保持原来的位置。
- 网页上，事件处理里设的定时器如果没有引起重绘，要等下一次重绘才触发。
- 开发会话里 `@mbwatch.asset_bytes` 读不到文字和 JSON 文件。
- iOS 模板缺少隐私清单，上架时可能被 App Store 拦下。已有工程把模板的 `PrivacyInfo.xcprivacy` 复制到 `ios/Runner/`，再按自己的用途补充，见[iOS 隐私清单](docs/storage.md#ios-隐私清单)。
- iOS 构建依赖 `moonbitlang/async` 的包（例如 `moonsqlite`）时，缺少 `sys/vnode.h`，编译失败。
- 鸿蒙上使用 HTTP 客户端会崩溃：没有签名的应用在创建客户端时，其他应用在发请求时。
- macOS 上要按 Shift 的符号快捷键（如 `cmd-+`）匹配不上。
- 俄语等布局下 `cmd-z` 这类快捷键不可用，或和 `cmd-shift-z` 混淆；Windows、Linux 上德语等布局的 `ctrl-/` 不可用。
- 浏览器里法语等布局按美式键位匹配快捷键，现在按实际字符匹配。

## 框架 0.10.0、CLI 0.11.0（2026-12-23）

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
- 读屏：接入各平台的读屏接口，`kit` 组件都带角色、名字和状态，自绘控件用 `a11y_` 开头的方法声明，见[无障碍](docs/accessibility.md)。Linux 只在 WSL 2 上验过，鸿蒙只在模拟器上验过。
- 多语言：新增 `i18n` 包和 `mb gen-l10n`，由 ARB 文件生成文案代码，见[国际化](docs/i18n.md)。
- CLI 新建项目默认依赖 Moonbow 0.10.0。
- 桌面：系统菜单栏、托盘、带点击回调的通知和自绘标题栏，见 [macOS](docs/host-macos.md)、[Windows 和 Linux](docs/host-windows-linux.md)。
- 移动端：双指捏合、旋转、平移和轻点，长按选择文字。各平台可以用 `platform_view` 嵌入 WebView 等原生视图（Linux 和 Web 除外），见[触摸和原生视图](docs/touch-and-platform-views.md)。
- `kit` 新增二十多个组件：树、表单、命令面板、侧边栏、标题栏、工具栏、状态栏、面包屑、分页、头像、时间选择、取色器、评分、步骤条、描述列表、悬停卡片、轮播、图表、设置页、通知和停靠面板。
- 按键绑定支持 `cmd-k cmd-s` 这样的多键序列，可以用 `unbind` 取消单个绑定，见[键位表和文本编辑](docs/keymap-and-editing.md)。
- `TextInput` 新增 `style_fn`，外观随主题切换自动更新。
- 新增 `Window::set_background`，运行中更换窗口底色。手机状态栏和键盘后面的颜色可以跟着深浅色变。
- `testing` 可以按读屏的角色和名字找元素、模拟多指手势、对比截图、替换平台通道，见[测试补充](docs/testing-golden-channel.md)。

**修复**

- 用到 `http/*` 的应用可以正常升级框架。0.9.0 自带的这些插件仍声明只兼容 0.8.x，构建时报“要求 Moonbow >=0.8.0 <0.9.0，当前是 0.9.0”。现在框架自带的插件不再比较版本范围。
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
- Android 上斜体文字不再画成正体。
- 天城文、泰米尔文、高棉文、阿拉伯文等写在同一段其他文字后面时，合字、连写和重排都正常（如 `a हिन्दी`）。之前只有单独成段时才对。
- 泰文和老挝文的元音、声调位置正确（如 `ที่นี่`、`น้ำ`）。之前声调会飘到字外或叠在一起。
- 天城文、古吉拉特文、孟加拉文等的 `र्` 不再丢失，后面的字也不再重复（如 `धर्म`）。
- 鸿蒙上天城文有合字和重排了（如 `हिन्दी`），古木基文的元音符号不再偏离字母（如 `ਅਤੇ`）。之前单独成段也不对。
- Android、Linux 和鸿蒙上，`⚠`、`↗`、`①` 这类符号用哪个字体不再取决于之前显示过什么。Linux 上的粗体符号改用同一族字体的粗体。
- 英文单词在希伯来文、阿拉伯文段落里出现过之后，再单独显示时不再倒序。英文段落里的希伯来文有一部分加粗时，词的次序不再变。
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

## 框架 0.9.0、CLI 0.10.0（2026-12-21）

- 导航和底部面板支持 `spring`，松手后保持速度，短距离拖动也会平滑收尾。`duration` 控制默认弹簧的周期。
- 新增 `Div::liquid_glass`，可调整背景折射、模糊、表面色和光源位置。新增 `Div::on_touch` 和 `Window::dispatch_touch`，支持移动端落指反馈和横向拖选。已有工程需同步更新移动宿主并重新编译。
- 新增 `kit.Navigation` 和 `PageSnapshot`，支持双页转场、滑动返回、全屏面板和离场完成回调。底部 `Sheet` 可开启拖动关闭，业务拒绝关闭时回弹。
- iOS 支持边缘返回，Android 14 起支持预测性返回，旧版 Android 和鸿蒙支持系统返回。已有 Android 和鸿蒙工程请按[宿主接入说明](README.md#页面转场与交互式返回)更新。
- 桌面未被控件处理的 Escape 可关闭顶层面板或返回上一页。修复移动端导入 `kit` 时桌面进程依赖导致的构建失败。
- 优化液态玻璃的局部失效、背景缓存复用、零模糊路径、透明图元合批和文字图集增量更新，减少 Android GLES 上的整帧重绘。
- CLI 新建项目默认依赖 Moonbow 0.9.0。

## 框架 0.8.0、CLI 0.9.0（2026-12-19）

- 支持 Mooncakes 包通过 `moonbow-plugin.json` 声明宿主源码、系统库、权限和 Android 依赖。`mb plugins` 列出插件并生成注册代码，`mb plugins --check` 只校验锁文件。
- 请提交应用的 `moonbow.plugins.lock`。release 构建和 `--locked` 拒绝未确认的变化。已有移动工程按构建提示迁移，见[插件文档](docs/plugins.md)。
- 公开 `xlz-star/moonbow/host`、插件 C 头和通道测试替身。`mb run --watch` 支持本地工作区插件。
- 桌面 `mb run --watch` 读取项目版本和 `--define`。各平台、构建模式和开发会话分别保存常量和产物清单，避免并行构建时互相覆盖。
- HTTP 各平台实现改用插件清单。Android 的 Gradle 工程改为依赖 `:moonbow`，独立 APK 继续校验 jar 摘要。
- 独立模块 `xlz-star/moonbow_secure_storage` 0.1.0 支持六个平台的系统安全存储和隔离的内存测试存储。每个值最多 1024 个 UTF-8 字节，空字符串与缺失分开处理。

## 框架 0.7.1、CLI 0.8.2（2026-12-19）

- 修复：框架作为 Mooncakes 依赖（装在 `<应用>/.mooncakes/xlz-star/moonbow`）时，Android 打包找不到框架包声明的 Java 依赖（`android-deps.txt`），APK 里缺少 OkHttp，用到 `http/okhttp` 的应用联网失败。`mb build apk`、`appbundle` 和 `scripts/android.sh apk` 都受影响。
- 修复：用框架自带的 iOS 流程时，`mb run -d ios --watch` 链接失败（找不到 `moonbow_bind_render`）；自定义 `mobile_script` 在 iOS 热重载时 `MOONBOW_ROOT` 现在也指向带编译钩子的框架副本，和 `GPUI_ROOT` 一致。
- `mb create` 新建的应用依赖框架 0.7.1。

## CLI 0.8.1（2026-12-19）

- `mb build` 的桌面产物路径改为从 moon 的输出读取，用注册表的框架（不在工作区里）时也能列出产物。

## 框架 0.7.0、CLI 0.8.0（2026-12-19）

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
- `testing` 可以用 `open_window` 测试多个窗口，也可以选择不加载字体。

### 变更

- 移动端构建改用应用自己的原生工程，产物路径改为 `_build/<平台>/<类型>/<应用名>-<模式>.<扩展名>`，见 CLI 手册的“打包”。
- `--abi` 改为 `--target-platform`。
- `mobile_script` 不再收到 `BUNDLE_ID`、`ANDROID_SERIAL`、`SIMULATOR_UDID`、`HDC_TARGET`、`ANDROID_ABI`、`OHOS_ABI`，改用 `MOONBOW_DEVICE_ID`、`MOONBOW_ANDROID_ABIS`、`MOONBOW_OHOS_ABIS`；iOS 的构建动作 `simulator` 改为 `build`（加 `MOONBOW_IOS_SIMULATOR=1`）。
- `IOS_SIGN_IDENTITY`、`IOS_PROVISIONING_PROFILE` 不再使用，签名交给 Xcode 工程和导出选项。
- Xcode 和鸿蒙的工程模板移到 `templates/`。

### 修复

- 标签栏选中的标签被禁用时，不再每一帧都请求重画。

## 框架 0.6.5（2026-12-19）

- 新增 `testing` 包，不开窗口测试界面：假时钟、按种子决定顺序的后台任务、方块测试字体和假平台。可以按 id、文字、种类查找元素，模拟点击（可带修饰键）、悬停、滚动、手势、按键和移动端输入法，支持元素树快照、点击区域和对比度检查。

## 框架 0.6.4（2026-12-18）

- 新增跨平台 HTTP 客户端 `http`。`http/system` 按平台选用 NSURLSession、OkHttp、鸿蒙 Remote Communication Kit、WinHTTP 或 libcurl，测试可以用 `Client::mock`。
- `scripts/android.sh` 打包独立 APK 时，按 `android-deps.txt` 下载 Java 依赖并校验摘要。

## 框架 0.6.3（2026-12-17）

- 修复：vivo 安全键盘冷启动后无法输入。系统为同一个输入框重复创建连接时，先前的连接仍然可用。
- 修复：Android 上切换输入框、自动填充或关闭编辑器后，旧的输入法连接不能再改动文字。

## 框架 0.6.2（2026-12-17）

- 修复：Android 上框架改写文字时不再断开输入法，只在切换输入框或组字区失效时重启输入。

## 框架 0.6.1（2026-12-17）

- 修复：Android 上安全键盘等系统窗口拿走焦点时，应用仍能接收输入并刷新画面。

## 框架 0.6.0（2026-12-17）

- 桌面支持多窗口（`App::open_window`）、系统文件选择（`App::choose_files`）和关闭前确认（`Window::on_close_requested`、`App::request_quit`）。
- 新增 `worker` 包，把 MoonBit 计算放进独立进程，按行交换请求和结果。
- `kit` 新增 `NumberInput`、`DatePicker`、`Resizable`、`Sheet`，以及文本和代码编辑器 `kit/editor`。
- macOS 按需加载字体和 Metal 着色器，文字图集只上传已使用的行。
- 修复：构建移动端时，编辑器的语言服务不再把平台常量改回桌面端。

## 框架 0.5.2（2026-12-16）

- 文档和注释统一使用 Moonbow 名称，没有功能变化。

## 框架 0.5.1、CLI 0.7.0（2026-12-15）

- `moonbow run --watch` 支持开发期热重载：直接替换 `Render`、事件处理和资源，不需要加注解，重建时恢复已登记的状态。出错时在窗口里提示。
- CLI 没有发布过 0.6。

## 框架 0.5.0、CLI 0.5.0（2026-12-15）

**升级前先看**

- 框架改名为 Moonbow，包名从 `xlz-star/gpui-mbt` 改为 `xlz-star/moonbow`。已有项目要同时修改 `moon.mod` 里的依赖和各个 `moon.pkg` 里的导入路径。

**新增**

- 命令行工具 `moonbow`，短命令 `mb`：创建项目、检查环境、列出设备、运行和打包。
- 绘制：连续圆角（`CornerShape`）、子树整体透明度（`Div::group_opacity`），`Div::backdrop_blur` 可以带颜色矩阵。
- 输入：密码框，邮箱、网址、数字和小数键盘，“下一项”“完成”等回车键样式，短信验证码提示。多行输入框可以按字体度量调整行高、预留行数、对齐占位符首行。
- 文字：`Window::set_text_baseline_rounding` 按逻辑像素取整行内基线。
- iOS 和鸿蒙把长按映射为右键点击。鸿蒙可以用系统的安全粘贴按钮。
- Android 可以继承 `GPUIActivity`，也可以用 `scroll_physics` 换成 Cupertino 式的拖动和惯性滚动。
- Android 把常规帧的 GLES 提交移出主线程，复用静态的模糊背景，跳过被遮住的阴影。

**修复**

- Android 改变窗口大小后不再沿用失效的绘图表面。图形初始化失败时给出提示并释放窗口。
- Android 起拖时只滚动超出系统触摸阈值的距离。
- 东亚文字可以在左括号、左引号前折行。单行输入框继承文字对齐方式。

## gpui-mbt 0.4.1（2026-12-13）

- 新增实时背景模糊 `Div::backdrop_blur`、字距 `Div::letter_spacing`，以及可以关闭布局取整的 `Window::set_layout_rounding`。
- 修正文字和布局的精度。

## gpui-mbt 0.4.0（2026-12-13）

- 实验性支持 iOS、Android 和 HarmonyOS NEXT：触摸、系统字体、输入法和按需绘制。
- 新增平台通道和原生缓冲区，用来和 Swift、Java、Kotlin、ArkTS、C 互相调用。

## gpui-mbt 0.3.0（2026-12-13）

- 实验性支持 Windows 和 Linux，窗口和输入使用 SDL3，Windows 用 Direct3D 11 绘制。macOS 窗口改用 Metal 绘制。
- 优化跨帧布局、文字测量和图元合批。

## gpui-mbt 0.2.0（2026-12-08）

- **升级前先看**：`div()` 默认改为块级布局，不再按纵向 flex 模拟。
- 新增组件库 `kit`，移植自 gpui-kit：浅色和深色主题、基础控件、弹出框、对话框、菜单、下拉选择、组合框、列表和数据表格，支持从右往左的布局。
- 新增动画：过渡、弹簧、关键帧、进出场和依次播放，跟随系统的“减少动态效果”。元素可以平移、缩放和旋转。
- 新增渐变背景、弹层定位、焦点陷阱和带类型的拖放。
- 块级、flex 和网格布局按 Taffy 0.15.0 重写。
- 滚动不再引起整窗重新布局，一万行表格每帧从 8-15 ms 降到 1.3-1.7 ms。

## gpui-mbt 0.1.0（2026-12-06）

首次发布，支持 macOS。

- 实体和视图、声明式元素树、Flexbox 布局、视图缓存和动画。
- 文字排版、彩色 emoji、从右到左文字，支持中文输入法的单行和多行输入框。
- 等高和不等高的虚拟列表、图片、SVG 图标和矢量路径。
- 按键绑定、焦点、文件拖放、剪贴板图片、系统通知和 Dock 角标。
- `markdown`、`highlight`、`process`、`background` 和 `icons` 包。
