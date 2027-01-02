# Moonbow（月虹）

**Moonbow 是一个用 MoonBit 语言编写的 [GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui) 风格的跨平台 UI 框架。** 它借鉴 Zed 的实体和视图模型，用声明式元素树描述界面，由 GPU 加速绘制。支持 macOS，以及实验性的 Windows、Linux、[Android](#android)、[HarmonyOS NEXT](#harmonyos-next)、[iOS](#ios) 和 [Web](#web)。

[框架包](https://mooncakes.io/docs/xlz-star/moonbow) · [命令行工具](https://mooncakes.io/docs/xlz-star/moonbow-cli) · [GitHub](https://github.com/xlz-star/moonbow) · [更新日志](https://github.com/xlz-star/moonbow/blob/main/CHANGELOG.md)

```bash
moon install xlz-star/moonbow-cli/cmd/moonbow
moonbow create hello
cd hello
moonbow run --watch
```

保存 `app/counter.mbt` 即可预览修改。按 `q` 结束开发会话。只想启动一次时用 `moonbow run`。

从框架 0.8.0 和 CLI 0.9.0 起，带原生依赖的包可使用[插件系统](docs/plugins.md)。应用导入包后执行 `mb plugins` 查看权限、宿主代码和系统库，审查并提交 `moonbow.plugins.lock`。CI 可运行 `mb plugins --check`。开发时 `mb run` 自动更新锁文件，`--locked` 和发布构建要求锁文件一致。框架 0.15.0 起，Windows 桌面支持原生 C 插件和 `@channel` 传输（`include/moonbow/plugin.h`、`include/moonbow/channel_codec.h`，由 `mb build` 用 MSVC 编译链接），没有 Windows 插件的应用仍然返回 `unavailable`。

要链接自己编译的 C、Go、Rust 静态库，在插件清单里写 `static_libs`，各平台、各 ABI 一份，见[接入 C 库](docs/native-libs.md)。

安全存储是独立模块 `xlz-star/moonbow_secure_storage`。通过 `moon add xlz-star/moonbow_secure_storage` 添加依赖，按[接入示例](docs/plugins.md#1-应用接入)导入插件并打开存储。只需测试业务逻辑时可用 `@storage.memory()`。框架 0.15.x 需要兼容的 0.8.x（0.7.1 的清单范围是 `>=0.14.0 <0.15.0`，不包含 0.15.0，待发布兼容版本），0.14.x 用 0.7.x/0.6.x，0.13.x 用 0.5.x，0.12.x 用 0.4.x，0.11.x 用 0.3.x，0.10.x 用 0.2.x，0.8.x 用 0.1.0。

[快速开始](#快速开始) · [Moonbow CLI](#moonbow-cli) · [开发期热重载](#开发期热重载) · [教程](#教程) · [Android 原生互操作](#android-原生互操作) · [鸿蒙原生互操作](#鸿蒙原生互操作) · [iOS 原生互操作](#ios-原生互操作) · [移动端性能测评](#移动端性能测评) · [性能优化](#性能优化) · [目录](#目录)

## 与 GPUI 的性能对比

以下数据测自 Moonbow 更名前的版本，表中统一使用现名。

**内容不变、连续重绘时，Moonbow 在三个测试环境中构建场景的耗时都更低。** 每帧改变网格宽度时，Moonbow 在 macOS 和 Linux 上耗时较低，在 Windows 上构建英文、中文网格的耗时则分别比 GPUI 高 40.5% 和 45.5%。

每个平台都在同一台机器上运行 Moonbow 和 Rust GPUI 0.3.0 的 Release 构建。两边都在 800 × 620 逻辑像素的窗口中绘制 20 行 × 5 列的网格。请在同一平台内比较数据。

- **macOS** 使用 Apple M5，缩放 200%，Moonbow 使用 Metal。
- **Windows** 使用 RTX 3060 Laptop，缩放 125%，Moonbow 使用 Direct3D 11。
- **Linux** 在 WSL2 的 X11 窗口中运行，缩放 100%，使用 Lavapipe 软件渲染。这组结果无法代表独立显卡上的 Vulkan 性能。

### 构建一帧场景

下表计时从重建元素树到生成绘制指令，包括布局、文字处理和预绘制，不含 GPU 提交。单位为 **微秒（µs），越低越好**。每种操作先预热 24 帧，再取每轮的 P50（中位数），最后取 6 轮的中位数。

| 平台 | 文字 | 框架 | 连续重绘 | 改变网格宽度 | 更新文字 | 间隔重绘 |
|---|---|---|---:|---:|---:|---:|
| macOS | 英文 | Moonbow | 49.7 | 152.1 | 183.4 | 389.0 |
| macOS | 英文 | GPUI | 150.7 | 187.9 | 282.1 | 1036.5 |
| macOS | 中文 | Moonbow | 49.7 | 146.3 | 206.7 | 413.0 |
| macOS | 中文 | GPUI | 142.7 | 181.2 | 373.0 | 806.3 |
| Windows | 英文 | Moonbow | 168.1 | 463.2 | 431.3 | 349.9 |
| Windows | 英文 | GPUI | 250.8 | 329.7 | 516.2 | 329.5 |
| Windows | 中文 | Moonbow | 167.4 | 441.5 | 506.8 | 400.1 |
| Windows | 中文 | GPUI | 217.1 | 303.3 | 467.0 | 330.9 |
| Linux | 英文 | Moonbow | 72.6 | 266.1 | 215.0 | 157.2 |
| Linux | 英文 | GPUI | 235.5 | 310.9 | 404.1 | 373.8 |
| Linux | 中文 | Moonbow | 73.0 | 256.7 | 266.4 | 163.6 |
| Linux | 中文 | GPUI | 220.7 | 289.0 | 412.1 | 341.8 |

连续重绘保持内容和尺寸不变，每轮测 240 帧。改变宽度时，网格在 800 到 737 逻辑像素之间逐帧循环，测 180 帧。更新文字时，每帧替换末列的 20 个标签（如 `Item 100000` 或 `订单 100000`），测 120 帧。间隔重绘每次先等待 8 ms，测 48 帧，等待时间不计入结果。

### 分发体积、内存和窗口绘制

下表使用英文网格。启动耗时从进入 `main` 算到首个场景生成完毕。窗口测试按 60 Hz 调度，每帧更新末列，测量从重绘到提交返回的耗时，不含等待下一帧和屏幕显示的时间。Windows 上 Moonbow 的提交测试中位数较低，P95（第 95 百分位）较高。Linux 软件渲染环境中，GPUI 的这两项耗时都较低。

| 平台 | 框架 | 分发体积 (MB) | 内存 (MiB) | 首个场景就绪 (ms) | 重绘并提交 P50 (ms) | 重绘并提交 P95 (ms) |
|---|---|---:|---:|---:|---:|---:|
| macOS | Moonbow | 2.61 | 32.09 | 98.95 | 1.911 | 2.473 |
| macOS | GPUI | 8.34 | 35.80 | 100.85 | 2.439 | 2.690 |
| Windows | Moonbow | 5.52 | 53.18 | 239.86 | 0.814 | 1.266 |
| Windows | GPUI | 12.25 | 60.30 | 250.73 | 0.865 | 1.201 |
| Linux | Moonbow | 13.46 | 103.29 | 42.83 | 3.862 | 4.214 |
| Linux | GPUI | 27.15 | 118.80 | 71.30 | 3.255 | 3.712 |

分发体积按去符号后的程序和需随包分发的动态库合计，未压缩。Windows 的 Moonbow 包含 `SDL3.dll`。内存取窗口空闲时 3 轮的中位数，macOS 记录 `phys_footprint`，Windows 记录工作集，Linux 记录 RSS。启动耗时取 6 轮的中位数。重绘并提交每轮采集 48 帧，分别取 12 轮 P50 和 P95 的中位数。

**测试版本**　Windows 第一张表使用布局优化后的 Moonbow 和此前同机测得的 GPUI 数据，第二张表使用 D3D11 后端测试数据。macOS 和 Linux 的两张表均沿用布局优化前的同机对照结果。

## 移动端性能测评

三个应用都用 `moon 0.1.20261126` 按 Release 编译，运行同一份[基准](https://github.com/xlz-star/moonbow/blob/main/tools/mobile_bench/shared.mbt.in)。iOS 26.5（iPhone 17 Pro）和 Android 16（API 36）运行在同一台 Apple M5 的 ARM64 模拟器上。HarmonyOS 6.1.0（API 24）运行在华为 MatePad 11.5″S 灵动款真机上。硬件和运行环境不同，数据适合在同一环境下复测，不能据此比较系统快慢或推算实际帧率。

### 待办页构建一帧场景

使用基准自带的[触屏待办视图](https://github.com/xlz-star/moonbow/blob/main/tools/mobile_bench/todo.mbt.in)，固定逻辑视口为 402 × 780，缩放 3 倍。每项连续预热 24 帧，再测 500 帧。P50 是中位数，P99 是第 99 百分位，耗时越低越好。

| 操作 | iOS P50 (µs) | iOS P99 (µs) | Android P50 (µs) | Android P99 (µs) | 鸿蒙 P50 (µs) | 鸿蒙 P99 (µs) |
|---|---:|---:|---:|---:|---:|---:|
| 3 条待办，内容不变，强制整页重绘 | 29.791 | 35.292 | 37.833 | 474.167 | 110.938 | 192.187 |
| 3 条待办，每帧切换第一项的勾选状态 | 62.583 | 79.458 | 87.125 | 1083.083 | 311.458 | 527.604 |
| 200 条待办，每帧向下滚动 16 点，虚拟列表只构建可见行 | 76.041 | 150.959 | 113.084 | 1355.917 | 371.354 | 926.562 |

只计 `window.render_root` 在 CPU 上重建元素树、布局、预绘制和生成场景的时间。状态修改和滚动事件分发在计时前完成。基准检查每帧确实重绘，不计应用启动、首次加载字体、等待刷新、GPU 提交和屏幕显示。桌面测评用的是另一套网格负载，两张表不能直接比较。

### 移动端原生调用开销

**同步调用**每项连续执行 100 万次，用总耗时除以次数，包含循环开销。前两项把上次结果传给下一次调用。第三项在计时前创建好缓冲区，只读取长度，没有复制或扫描 1 MiB 内容。

| 操作 | iOS 平均耗时 (ns/次) | Android 平均耗时 (ns/次) | 鸿蒙平均耗时 (ns/次) |
|---|---:|---:|---:|
| Direct FFI 调 C，`Int32` 加一 | 0.475 | 0.517 | 1.298 |
| Direct FFI 调 Swift 导出的 C 函数，`Int32` 加一 | 0.472 | 不适用 | 不适用 |
| Native Buffer 借用 1 MiB 句柄并在 C 中读长度 | 0.940 | 0.996 | 2.563 |

**异步消息**由 MoonBit 发给 Swift、Java 或 ArkTS，宿主原样返回。一次只发一条，每项预热 20 次。计时从发起调用到进入 MoonBit 回调，包含消息传递、调度、数据复制及适用的编解码，不含测试数据准备和结果校验。

| 通道和单程载荷 | 往返次数 | iOS P50 (µs) | iOS P99 (µs) | Android P50 (µs) | Android P99 (µs) | 鸿蒙 P50 (µs) | 鸿蒙 P99 (µs) |
|---|---:|---:|---:|---:|---:|---:|---:|
| `MethodChannel`，一个 `Int64` | 1,000 | 2.417 | 3.167 | 2.750 | 8.583 | 36.979 | 88.542 |
| `send_binary`，8 B | 1,000 | 2.250 | 2.916 | 3.541 | 16.375 | 26.042 | 61.980 |
| `send_binary`，4 KiB | 500 | 2.667 | 4.750 | 3.583 | 12.625 | 30.208 | 82.812 |
| `send_binary`，1 MiB | 200 | 127.167 | 163.000 | 758.708 | 13784.459 | 830.729 | 1946.354 |

这次 Android 模拟器上，1 MiB 消息往返的 P99 达到了 13.8 ms。若 MoonBit 和原生 C 代码只需共享同一块只读数据，可用 [Native Buffer](#native-buffer) 传句柄。需要在 MoonBit 中处理全部字节时，还要计入读取和处理内容的时间。

### 复测移动端性能

三个移动端共用[测量代码](https://github.com/xlz-star/moonbow/blob/main/tools/mobile_bench/shared.mbt.in)，包含同样的待办、C 函数、原生缓冲区和消息往返。Swift 调用仅在 iOS 上测量。按对应平台的环境要求连接设备或启动模拟器，在仓库根目录选择命令。

鸿蒙基准通过 `GPUIBench` 标签输出 INFO 日志。若设备只记录警告及以上级别的日志，运行前用 `hdc shell hilog -b I -T GPUIBench` 临时开启该标签的 INFO 日志。测完后按原级别恢复，例如 `hdc shell hilog -b W -T GPUIBench`。连接多台设备时，给这两条 `hdc` 命令加上 `-t "$HDC_TARGET"`。

```bash
tools/mobile_bench/run.sh ios
tools/mobile_bench/run.sh android
tools/mobile_bench/run.sh ohos hap   # 构建鸿蒙基准应用
OHOS_SIGNING_CONFIG=/path/to/signing.json BUNDLE_ID=com.example.gpuibench tools/mobile_bench/run.sh ohos run
```

同时启动多台模拟器时，iOS 用 `SIMULATOR_UDID`，Android 用 `ANDROID_SERIAL`，鸿蒙用 `HDC_TARGET` 选择设备。iOS 的[脚本](https://github.com/xlz-star/moonbow/blob/main/tools/ios_bench/run.sh)创建临时 Xcode 工程，运行 Release 应用并在退出时卸载。Android 和鸿蒙的[脚本](https://github.com/xlz-star/moonbow/blob/main/tools/mobile_bench/run.sh)生成独立应用，运行后将设备日志保存在 `_build/mobile_bench/<android 或 ohos>/results.log`。鸿蒙签名要求见[快速开始](#harmonyos-next)。输出时间单位为纳秒，末尾的 `GPUI BENCH OK` 表示各项均完成且结果校验通过。跨设备比较时请同时记录型号、系统版本和模拟器架构。

## 框架概览

- 状态放在 `App` 管理的**实体**里；
- 视图每次重画都重新生成一棵**元素树**；
- 元素依次经过布局、预绘制、绘制三个阶段，写进**场景**；
- 场景按图元种类合批，macOS 和 iOS 窗口使用 Metal，Android 和鸿蒙使用 OpenGL ES，Windows 使用 Direct3D 11，浏览器使用 WebGPU（没有时回退到 Canvas2D），Linux 窗口和桌面离屏导出使用 wgpu。

下面的计数器用链式调用描述界面，点击按钮后通过 `cx.notify()` 请求重绘。

```moonbit
impl @ui.Render for Counter with fn render(self, _window, cx) {
  @ui.div()
  .flex_col()
  .items_center()
  .gap(16.0)
  .child(@ui.div().text_size(48.0).child("\{self.count}"))
  .child(
    @ui.div()
    .id("increment")
    .px(16.0)
    .py(8.0)
    .rounded(8.0)
    .bg(@scene.rgb(0x2563EBU))
    .hover(s => s.bg(@scene.rgb(0x1D4ED8U)))
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.count += 1
        cx.notify()
      }),
    )
    .child("加一"),
  )
  .into_any()
}
```

![showcase 示例：侧栏、统计卡片、虚拟列表、混排文字](https://raw.githubusercontent.com/xlz-star/moonbow/main/docs/images/showcase.png)

## 特性

- **声明式元素树**。`div` 支持链式样式，`chicle` 负责 Flexbox 布局。自定义元素可以分别实现布局、预绘制和绘制。
- **显式的状态管理**：实体加 `notify`，效果排队到最外层更新结束再处理，避免重入；支持观察、类型化事件和弱引用。
- **输入**：
  - 鼠标：命中测试分捕获和冒泡两个阶段，支持拖动和从访达拖入文件。
  - 键盘：动作加按上下文生效的按键绑定，支持 `cmd-k cmd-s` 这样先后按几组键的绑定，配合焦点和 Tab 切换。
  - 触摸：Android、鸿蒙和 iOS 提供轻点、单指惯性滚动、双指捏合和旋转、长按选择文字、系统键盘、输入法和文本剪贴板。
- **文字**：
  - 排版：塑形，按 UAX #14 折行，富文本，单行截短，双向文字，彩色 emoji。
  - 输入框：单行和多行，支持中文输入法的预编辑、撤销重做和剪贴板，按词移动和双击选词时中文按词典分词。
- **大界面**：等高和不等高两种虚拟列表、滚动、缓存视图（没变化的子树沿用上一帧的绘制结果）、定时器。
- **动画**：过渡、弹簧、关键帧、进出场、尺寸变化、列表增删换位、共享元素、页面转场和侧滑返回，跟随系统的“减少动态效果”。
- **图像**：
  - 图片：PNG、JPEG、GIF、BMP、WebP，在后台线程解码。
  - 矢量：SVG、矢量路径，以及 Lucide 图标。
- **内容**：可以边接收边追加的 Markdown，121 种语言的语法高亮。
- **系统集成**：
  - 子进程，输出在后台线程逐行读取，交回主线程处理。
  - 系统剪贴板（文字、图片、文件）、系统通知和点击回调、Dock 角标。
  - 桌面的菜单栏、托盘和自绘标题栏；在界面里嵌入 WebView 等原生视图，见[教程第 16 节](#16-系统能力读屏语言手势菜单栏和原生视图)。
  - [iOS 原生互操作](#ios-原生互操作)支持异步调用 Swift、直接调用 C ABI 函数和共享只读缓冲区。
- **读屏**：接入了各平台的读屏接口（VoiceOver、TalkBack、讲述人等都用它们），`kit` 的组件都带名字、角色和状态。没有读屏时不产生开销。
- **多语言**：跟随系统语言，复数、数字、日期、列表按 CLDR 规则格式化，用 ARB 文件生成类型安全的文案代码。
- **组件库**：`kit` 包移植自 [gpui-kit](https://github.com/longbridge/gpui-kit) 的主题和组件，有浅色、深色两套主题（可以跟随系统），支持从右往左的布局。组件包括按钮、开关按钮、复选框、单选组、开关、滑块、标签栏、弹出框、提示气泡、对话框、菜单（下拉、右键、菜单栏）、下拉选择、组合框、列表、树、数据表格、表单、命令面板、侧边栏、图表、设置页、通知、停靠面板、折叠面板、提示条、角标、标签、进度条等，都支持键盘操作。
- **可测试**：不开窗口也能完整地布局、绘制、分发事件，离屏渲染出像素。`testing` 包提供假时钟、确定性的后台任务和假平台，可以按 id、文字或读屏里的角色和名字找元素、模拟点击、多指手势和输入法、对比截图，测试结束时检查遗留的定时器和后台任务，见[教程第 14 节](#14-测试与离屏渲染)。

桌面端支持 macOS、Windows 和 Linux，使用同一套 `@platform.run` 接口。移动端使用 `@android.run`、`@ohos.run` 或 `@ios.run`，浏览器使用 `@web.run`。Windows、Linux、移动端和 Web 后端处于实验阶段。

## 目录

- [与 GPUI 的性能对比](#与-gpui-的性能对比)
- [移动端性能测评](#移动端性能测评)
- [框架概览](#框架概览)
- [特性](#特性)
- [快速开始](#快速开始)
  - [Moonbow CLI](#moonbow-cli)
  - [打包与发布](#打包与发布)
  - [开发期热重载](#开发期热重载)
  - [环境要求](#环境要求)
  - [Android](#android)
  - [HarmonyOS NEXT](#harmonyos-next)
  - [iOS 与 Swift 宿主](#ios)
  - [Web](#web)
- [核心概念](#核心概念)
- [教程](#教程)
  1. [计数器：状态和事件](#1-计数器状态和事件)
  2. [布局与样式](#2-布局与样式)
  3. [组件](#3-组件)
  4. [视图之间通信](#4-视图之间通信)
  5. [文本输入](#5-文本输入)
  6. [键盘：动作、按键绑定和焦点](#6-键盘动作按键绑定和焦点)
  7. [列表与滚动](#7-列表与滚动)
  8. [图片、图标与自定义绘制](#8-图片图标与自定义绘制)
  9. [动画与定时器](#9-动画与定时器)
  10. [弹出层](#10-弹出层)
  11. [子进程与后台任务](#11-子进程与后台任务)
  12. [Markdown 与代码高亮](#12-markdown-与代码高亮)
  13. [自定义元素](#13-自定义元素)
  14. [测试与离屏渲染](#14-测试与离屏渲染)
  15. [组件库：kit](#15-组件库kit)
  16. [系统能力：读屏、语言、手势、菜单栏和原生视图](#16-系统能力读屏语言手势菜单栏和原生视图)
- [Android 原生互操作](#android-原生互操作)
- [鸿蒙原生互操作](#鸿蒙原生互操作)
- [iOS 原生互操作](#ios-原生互操作)
  - [Platform Channel](#platform-channel)
  - [Direct FFI](#direct-ffi)
  - [Native Buffer](#native-buffer)
- [性能优化](#性能优化)
- [包一览](#包一览)
- [示例](#示例)
- [开发](#开发)
- [现状与路线](#现状与路线)
- [内置的补丁版依赖](#内置的补丁版依赖)

## 快速开始

### Moonbow CLI

CLI 由 MoonBit 编写，安装后可以在框架仓库外创建项目。需要支持 `moon install` 和 `moon tree --package --json` 的新版 MoonBit 工具链、Node.js 和下表中的平台依赖。

```bash
moon install xlz-star/moonbow-cli/cmd/moonbow
moonbow doctor
moonbow create my_app --platforms desktop,ios,android,ohos,web
cd my_app
moonbow run
```

`app/` 放共享界面和测试，`main/` 是桌面入口，`cmd/android`、`cmd/ios`、`cmd/ohos` 是移动入口，`cmd/web` 是浏览器入口，`ios/`、`android/`、`ohos/` 是各平台的原生工程（Xcode、Gradle、DevEco），和 Flutter 一样提交到仓库。`--platforms` 只选需要的平台，不给时交互勾选；之后可以在应用根目录运行 `moonbow create --platforms android .` 补上平台。默认通过 Mooncakes 解析 `xlz-star/moonbow`，也可以用 `moon.work` 指向本地框架。

`mb` 是可选的短命令，参数与 `moonbow` 相同。如果本机没有其他同名工具，可以用 `moon install xlz-star/moonbow-cli/cmd/mb` 安装。两个入口分别安装和更新。运行 `moonbow --version` 查看当前版本，运行 `moonbow run --help` 查看运行选项。

在含 `moon.mod` 的应用根目录执行下列命令。新项目默认运行本机桌面应用，已有移动工程可在 `moonbow.json` 中设置默认平台和构建脚本。

```bash
moonbow devices
moonbow run -d ios             # 已启动的 iOS 模拟器
moonbow run -d android         # 用 --device-id 选择指定设备
moonbow run -d ohos            # 真机需要签名，模拟器不需要
moonbow run -d web             # 构建后在本机起服务，默认端口 8000
moonbow build                  # 本机桌面应用，可以直接分发
moonbow build apk              # Android APK，--split-per-abi 每个 ABI 一个
moonbow build appbundle        # Android App Bundle（.aab）
moonbow build ios              # iOS .app，--simulator 构建模拟器版
moonbow build ipa              # iOS archive + 导出 IPA，--export-method 选导出方式
moonbow build hap              # HarmonyOS NEXT HAP
moonbow build app              # HarmonyOS NEXT 上架用的 .app
moonbow build web              # 静态网页目录
moonbow check
moonbow test
moonbow clean
moonbow upgrade                # 更新项目中的框架依赖
```

`moonbow upgrade` 只更新当前项目的框架依赖。更新命令行工具请重新执行对应的 `moon install`。设备选择、构建产物和已有移动工程的接入方式见 [CLI 手册](https://github.com/xlz-star/moonbow/tree/main/cli)。

**让 AI 写 Moonbow 应用**时，给它装上 [moonbow skill](https://mooncakes.io/skills/xlz-star/moonbow)：开发流程、容易写错的规则、不开窗口就能看到界面的办法，以及带测试的完整示例。接口和教程它直接查项目里装好的那份框架，版本不会错位。在应用根目录运行，两种装法任选一种：

```bash
npx skills add xlz-star/moonbow
```

需要 Node.js。它从 GitHub 上的本仓库取最新的 skill，按提示选择所用的工具（Claude Code、Codex、Cursor 等），装进各工具读取 skill 的目录；`-g` 装给当前用户的所有项目，更新用 `npx skills update moonbow`。

没有 Node.js 时用 MoonBit 自带的 `moonx` 从 Mooncakes 下载，目录换成所用工具读取 skill 的位置：

```bash
mkdir -p .claude/skills
moonx moonbit-community/skills download xlz-star/moonbow --extract .claude/skills/moonbow
```

### 打包与发布

打包对齐 Flutter 的体验，详细选项见 [CLI 手册的“打包”](https://github.com/xlz-star/moonbow/tree/main/cli#打包)：

- **版本号**写一次：`moonbow.json` 的 `"version": "1.2.3+42"`，`--build-name`、`--build-number` 覆盖。mb 在构建前写进 iOS（主程序和扩展一致）、Android、鸿蒙的工程。
- **构建模式**：所有 `build`、`run` 都支持 `--debug`、`--profile`、`--release`，`build` 默认 release，`run` 默认 debug。
- **项目默认配置**：`moonbow.json` 的 `build`、`run` 和 `variants` 可以保存默认目标、模式、平台选项和编译期常量；`--variant 名字` 选择变体，命令行参数仍然优先。`mb config show` 查看生效值和来源，`mb config check` 校验配置，见 [CLI 手册的项目配置](cli/README.md#项目配置)。
- **输出目录**：默认最终产物放在 `_build/` 下；`moonbow.json` 的 `build.output_dir`、变体或 `--output-dir` 可以改输出目录（相当于安装前缀），比如 `mb build --output-dir dist`。中间编译文件仍在 `_build/`，目录布局和路径规则见 [CLI 手册的输出目录与构建总结](cli/README.md#输出目录与构建总结)。
- **统一构建总结**：`mb build` 结束时统一打印目标、模式、版本、每个产物的路径和大小，重复路径只列一次；自定义 `mobile_script` 写进 `MOONBOW_ARTIFACTS` 的产物也会列入。
- **编译期常量**：`--define 名字=值`、`--define-from-file config.json`（或 `.env`），对应 `--dart-define`；也可以在 `moonbow.json` 的 `build`/`run` 段用 `defines`、`defines_from` 保存。
- **资源和字体**：`moonbow.json` 的 `"assets": ["assets/"]` 和 `"fonts"` 声明随应用打包的文件，代码用 `assets` 包读取，见[应用资源和字体](docs/assets.md)。
- **用链接打开应用**：`moonbow.json` 的 `"links"` 声明自定义协议和域名，构建时写进各平台工程，代码用 `App::on_open_link` 接收，见[链接](docs/links.md)。
- **iOS**：`build ipa` 做 archive 和 `-exportArchive`，按 `--export-method` 为主程序和每个扩展各找一个描述文件手动签名，或用 `--export-options-plist`；`MOONBOW_XCODE_*` 透传 Xcode 构建设置。
- **Android**：release 按 Flutter 模板的惯例读 `android/key.properties` 签名，没有时回落到 debug 证书并警告；`--target-platform android-arm64,android-x64`、`--split-per-abi`。
- **鸿蒙**：应用自带的 `.so` 放在 `ohos/entry/libs/<ABI>/`，构建时只替换框架自己的 `libmoonbow.so`。打包后核对这个目录里的 `.so` 都进了 HAP，缺少时构建失败。
- **自定义构建脚本**（`moonbow.json` 的 `mobile_script`）收到和框架流程相同的一组 `MOONBOW_*` 环境变量，把产物路径写进 `$MOONBOW_ARTIFACTS` 后由 mb 统一列出。

MoonBit 代码用 `xlz-star/moonbow/appinfo` 包读取这些值，相当于 Flutter 的 package_info 和 `String.fromEnvironment`：

```moonbit
///|
fn client_headers() -> Map[String, String] {
  {
    "X-Client-Version": "\{@appinfo.version()}+\{@appinfo.build_number()}",
    "X-Build-Mode": @appinfo.build_mode().to_string(), // debug、profile、release
  }
}

///|
let api_url : String = @appinfo.constant("API_URL").unwrap_or("https://api.example.com")
```

不经 mb 直接用 `moon` 构建时，版本是 `0.0.0+0`，模式是 `Debug`，没有常量。

### 开发期热重载

使用 Moonbow CLI 0.7.0 或更新版本。进入应用目录后，选择一个目标启动开发会话。

```bash
moonbow run --watch                        # 默认目标，短命令为 mb run -w
moonbow run -w -d android                  # 可加 --device-id 选择设备
moonbow run -w -d ios                      # 已启动的 iOS 模拟器
moonbow run -w -d ohos                     # 需要可调试的 HAP，真机还需要签名
```

**用计数器试一次。** 等待终端显示“应用已确认启动”，点一次加号，计数变成 1。打开 `app/counter.mbt`，把 `render` 中的 `.child("MOONBOW")` 改为 `.child("当前计数 \{self.count}")`，再把 `increment` 中的 `count + 1` 改成 `count + 2`，一起保存。数字上方会出现“当前计数 1”，再点加号会变成“当前计数 3”。练习结束后把步长改回 1，模板的单元测试按每次加 1 验证。

`Render`、`RenderOnce` 和事件回调无需注解。更换布局、增删控件或修改点击逻辑时，兼容的更新沿用当前进程和实体。改动实体字段、初始化或原生依赖会触发重新部署，只有注册过开发快照的状态能跨重启恢复。计数器模板已经注册了计数值。

应用启动后，编译错误会在窗口内显示文件、行列、错误码和源码片段。错误页可滚动，原页面暂停接收点击。修复并保存，或撤销到上次成功的代码，即可自动恢复。首次构建失败时请查看终端，保存后会再次尝试启动。

在终端按 `r` 重试，按 `R` 清除开发快照并重启，按 `c` 清屏，按 `q` 退出。普通 `run` 和 `build` 不包含热重载运行时。[完整开发指南](https://github.com/xlz-star/moonbow/tree/main/cli#开发期热重载)包含资源更新、快照示例和故障排查。

### 环境要求

桌面三个平台都需要新版 MoonBit native 工具链、Node.js 和系统 C 编译器。首次构建默认下载 wgpu-native v29.0.1.1。Windows 和 Linux 后端目前处于实验阶段。

| 平台 | 依赖 |
|---|---|
| macOS | Xcode 命令行工具，系统 AppKit 和 Metal |
| Windows x64 | Visual Studio 2022 的 C++ 桌面开发工具、含 `fxc.exe` 的 Windows SDK 和 [SDL3 VC 开发包](https://github.com/libsdl-org/SDL/releases) |
| Linux | glibc 2.29 及以上、GCC、SDL3 和 Fontconfig 开发包、Vulkan 驱动、X11 或 Wayland 会话。中文需要安装 CJK 字体 |

Windows 在 x64 Native Tools 命令行里构建。启动窗口时使用 D3D11 和 DXGI 翻转交换链。设置 `MBT_WGPU_LINK_MODE=dynamic` 后，只使用窗口绘制的应用分发时带上 `SDL3.dll` 即可，`mb build` 会把它放进[产物](docs/desktop-release.md)。使用 `render_offscreen` 或运行 GPU 测试时，还需解压 [wgpu-native Windows MSVC 开发包](https://github.com/gfx-rs/wgpu-native/releases/tag/v29.0.1.1)，并将 `MBT_WGPU_NATIVE_ROOT` 指向解压目录。

```bat
set "CC=cl"
set "SDL3_DIR=C:\deps\SDL3-3.4.22"
set "PATH=%SDL3_DIR%\lib\x64;%PATH%"
set "MBT_WGPU_LINK_MODE=dynamic"
moon run examples/todo --target native
```

Linux 例如在 Arch Linux 安装 `sdl3 fontconfig vulkan-icd-loader noto-fonts-cjk noto-fonts-emoji ttf-dejavu` 和显卡对应的 Vulkan 驱动。无硬件驱动时可用 `vulkan-swrast`，配 LLVM 22 时要求 Mesa 26.0.7 以上，更早的版本一画内容就会崩溃，见 [Windows 和 Linux 宿主](docs/host-windows-linux.md)。需要指定窗口系统时设置 `SDL_VIDEO_DRIVER=x11` 或 `SDL_VIDEO_DRIVER=wayland`。系统通知使用 `notify-send`，打开文件和网址使用 `xdg-open`。

Wayland 窗口优先使用 Mailbox 呈现最新帧，驱动不支持时自动回退到 FIFO。X11 窗口继续使用 FIFO。

### 运行自带示例

示例只在 GitHub 仓库里，不随 Mooncakes 的包发布。取下仓库，在仓库目录下运行：

```bash
git clone https://github.com/xlz-star/moonbow.git
cd moonbow
moon run examples/hello_window --target native   # 上面截图里的组件演示
moon run examples/counter --target native        # 计数器：鼠标、按键绑定、Tab 切换焦点
moon run examples/todo --target native           # 待办：输入框（支持拼音输入法）和列表
```

### Android

使用 Android 10（API 29）及以上、支持 OpenGL ES 3.0 的设备或模拟器。构建脚本支持 macOS 和 Linux，需要 MoonBit native 工具链、Node.js、JDK 17、`rsync`、`zip` 和 Android SDK。用 Android Studio 的 SDK Manager 安装 Platform 36、Build Tools 36.0.0、Platform Tools 和 NDK r28，设置 `ANDROID_HOME` 指向 SDK 目录。

如果模拟器用 `-gpu host` 画不出画面，请关闭模拟器，用 `emulator -avd <名称> -gpu swiftshader -no-snapshot-load` 重新启动。APK 的设备要求不会阻止 `adb` 侧载。启动后一直画不出画面时，`GPUIActivity` 显示系统提示并继续重试，恢复后自动关闭提示；点“确定”则关闭当前页面。用 `adb logcat -d | grep 'Moonbow GLES'` 查看失败步骤和驱动错误码。自行复制 Java 宿主的工程需同时更新 `GPUIActivity.java` 和 `libmoonbow.so`。

在仓库根目录执行以下命令。`run` 使用 `adb` 安装并启动示例，同时连接多台设备时用 `ANDROID_SERIAL` 指定设备。

```bash
scripts/android.sh run                           # 启动触屏待办
scripts/android.sh run examples/android_counter  # 启动计数器
scripts/android.sh apk                           # 只打包待办 APK
ANDROID_ABI=x86_64 scripts/android.sh run        # x86_64 模拟器
```

默认 ABI 是 `arm64-v8a`。APK 位于 `_build/android/<ABI>/<包名>.apk`，使用 Release 版 MoonBit 和本地调试签名。用 `ANDROID_NDK_HOME` 指定 NDK 目录，`ANDROID_BUILD_TOOLS` 指定 Build Tools 版本，`BUNDLE_ID` 覆盖应用 ID。

#### 在自己的应用中使用

以 [android_todo](https://github.com/xlz-star/moonbow/tree/main/examples/android_todo) 为例，可执行包在 `moon.pkg` 中导入 `xlz-star/moonbow/android`、`xlz-star/moonbow/ui` 和放界面代码的包（示例里是 `examples/showcase`）。`mount_todo(window, app)` 登记按键、跟随系统的深浅色、设置根视图，各平台的入口都调用它；换成自己应用的同类函数，就能复用桌面或 iOS 的业务代码。

```moonbit
///|
fn main {
  @android.run(@ui.App::new(), @showcase.mount_todo)
}
```

在独立 MoonBit 模块的 `moon.mod` 中依赖 `xlz-star/moonbow`。假设模块目录是 `../my-app`、入口包是 `main`，在框架仓库根目录使用 `GPUI_APP_ROOT` 指向它。脚本会建立工作区，用当前框架源码参与编译。

```bash
GPUI_APP_ROOT=../my-app BUNDLE_ID=com.example.myapp scripts/android.sh run main
GPUI_APP_ROOT=../my-app scripts/android.sh lib main
```

`lib` 只生成 `<应用目录>/_build/android/main/jniLibs/<ABI>/libmoonbow.so`。接入现有 Android Studio 工程时，将该 `jniLibs` 目录加入主源码集，复制 [Java 宿主](android/host/dev/gpui) 到 `src/main/java/dev/gpui/`，参照 [Manifest](android/host/AndroidManifest.xml) 配置设备要求、Activity、窗口和软键盘。保留 `dev.gpui.GPUIActivity` 类名及 JNI 方法名，发布签名和权限由应用工程管理。

应用可以直接继承 `dev.gpui.GPUIActivity`。在应用清单中把示例 Activity 名称换成子类的全限定名，保留 `singleTask` 和启动过滤器，把深链过滤器也放到该 Activity。`scripts/android.sh run` 会启动清单中的桌面入口。不要移动基类里的 JNI 声明。

只想接收链接时不用写子类，见[链接](docs/links.md)。需要读取其他启动参数时，在子类的 `onCreate(Bundle state)` 里先调用 `super.onCreate(state)`，首次启动时通过 `getIntent()` 读取。重建时用 `state == null` 区分首次启动，避免重复处理。热启动时覆写 `onNewIntent(Intent intent)`，先调用 `super.onNewIntent(intent)`，再调用 `setIntent(intent)` 更新 `getIntent()` 的返回值。两处都应校验外部数据。

`GPUIActivity` 在主线程启动 MoonBit，首次绘制前载入系统字体。`window.viewport_size()` 的单位为 dp，已扣除系统栏和软键盘；要让画面铺到它们后面，见[铺满屏幕](docs/safe-area.md)。`Choreographer` 按需调度。首帧、尺寸变化和系统要求的重绘同步呈现，日常帧由渲染线程上传实例并提交。上一帧未完成时主线程继续接收输入，下一帧按最新状态绘制。`SurfaceView` 的绘制表面销毁后释放 GPU 资源，同一进程内重建表面时保留实体状态。进程被系统回收后，用 `restorable` 登记过的导航、滚动位置和草稿会恢复，见[生命周期](docs/lifecycle.md)。

默认使用 Android 原生滚动。单指拖动超过系统触摸阈值时开始滚动，首次只滚动超出阈值的部分。抬手后是否继续滑动取决于 Android `VelocityTracker` 测得的速度，惯性距离由系统 `OverScroller` 计算。按住页面可以停止惯性滚动。

要让整个应用使用 Cupertino 风格的拖动和惯性，在 `@android.run` 中传入 `scroll_physics=Cupertino`。拖动沿起拖方向锁轴，超过 3.5 dp 后开始滚动。抬手时根据最近 100 毫秒的连续采样估速，位移超过 18 dp 且速度超过 100 dp/s 才开始滑行。相邻移动事件的时间戳相差超过 40 毫秒时，从后一个样本重新估速。收到最后一次移动后超过 40 毫秒才收到抬手，视为已停住。轻按可停住滑行，不会点到下面的按钮。

此模式下 `on_scroll_wheel` 在抬手时收到一次 `Ended`。惯性只交给刚才滚动的内容，到边界就停止，不触发下拉刷新和侧滑等手势。自定义滚动容器可在绘制时用 `window.on_content_scroll` 登记，消费位移后调用 `window.stop_propagation()`。边缘回弹仍由 `kit.ScrollBounce` 控制。已有工程需同步更新整个 `android/host/dev/gpui` 目录和 `libmoonbow.so`。

Android 当前支持单窗口。使用共享的 `ui`、`scene` 等包，避免导入桌面 `platform`、`gpu`、`process`。业务代码可以通过[平台通道、Direct FFI 和原生缓冲区](#android-原生互操作)接入系统能力。TalkBack、多指手势、长按选择文字、原生视图和系统语言的接入细节，以及已有工程要做的修改，见 [Android 宿主](docs/host-android.md)。

### HarmonyOS NEXT

目标为 HarmonyOS 6.0.1（API 21）起的手机和平板，要求 OpenGL ES 3.0。安装 MoonBit native、Node.js、`rsync` 和包含 Native SDK 的 DevEco Studio 或 HarmonyOS Command Line Tools。将 `DEVECO_SDK_HOME` 指向含 `default/` 的 SDK 目录，确保 `ohpm`、`hvigorw`、`hdc` 和 JDK 在 `PATH` 中。以下命令使用 macOS 或 Linux 的 shell。

```bash
scripts/ohos.sh hap                         # ARM64 触屏待办
scripts/ohos.sh hap examples/ohos_counter   # ARM64 计数器
OHOS_ABI=x86_64 scripts/ohos.sh hap         # x86_64 模拟器
scripts/ohos.sh lib                         # 仅编译 libmoonbow.so
```

每个包的产物都在 `_build/ohos/<ABI>/<包目录名>/`。`project/` 是生成的 DevEco 工程，`libmoonbow.so` 是用鸿蒙 NDK 编译的原生库。`hap` 默认输出 `*-unsigned.hap`。需要签名时，用 DevEco 打开生成的工程配置签名，或将 `OHOS_SIGNING_CONFIG` 指向一个私有 JSON 文件，内容是 DevEco `signingConfigs` 数组中的一个完整对象，证书、Profile 和密钥库使用绝对路径。`BUNDLE_ID` 必须匹配 Profile。签名材料请放在工程之外。

```bash
hdc list targets
OHOS_SIGNING_CONFIG=/path/to/signing.json BUNDLE_ID=com.example.todo scripts/ohos.sh run
```

`run` 会构建、通过 `hdc` 安装并启动 `EntryAbility`。多个连接用 `HDC_TARGET` 指定。模拟器的 ABI 要与 `OHOS_ABI` 一致。编译和打包只能验证接口及链接，部署后还需检查设备驱动、中文输入、旋转及前后台恢复。

计数器和待办使用 API 21 SDK 构建，支持 ARM64 和 x86_64。在 HarmonyOS 6.1.0（API 24）的华为 MatePad 11.5″S 灵动款上，已验证横屏下的 XComponent 呈现、中文显示与输入法选词、触摸勾选、长列表滚动和前后台恢复。屏幕旋转和剪贴板授权尚未在真机上验证。

#### 接入自己的鸿蒙应用

沿用独立 MoonBit 模块，在 `main/moon.pkg` 中导入 `xlz-star/moonbow/ohos`、`xlz-star/moonbow/ui` 和业务包。参考[计数器](https://github.com/xlz-star/moonbow/blob/main/examples/ohos_counter/main.mbt)或[待办](https://github.com/xlz-star/moonbow/blob/main/examples/ohos_todo/main.mbt)，使用 `@ohos.run(app, (window, app) => { ... })` 设置根视图。

```bash
GPUI_APP_ROOT=../my-app BUNDLE_ID=com.example.myapp scripts/ohos.sh hap main
GPUI_APP_ROOT=../my-app scripts/ohos.sh lib main
```

自行管理 DevEco 工程时，将 `libmoonbow.so` 放入 `entry/libs/<ABI>/`，将 [ArkTS 宿主](ohos/host)的 `.ets` 文件放入 `entry/src/main/ets/gpui/`，将 [types](ohos/host/types) 放入 `entry/src/main/cpp/types/libmoonbow/`。参照 [entry 模板](templates/ohos/entry)配置本地依赖、能力、页面及所需权限。在自己的源码中保存定制，脚本会重新生成 `project/` 下的模板文件。

当前每个进程使用一个窗口。ArkUI 按系统安全区和键盘实际高度调整 XComponent，`window.viewport_size()` 的单位是 vp。视图销毁时释放 EGL 和原生窗口，重建视图保留实体。静止页面停止请求帧，定时器、触摸或后台任务可唤醒。进程被系统回收后，用 `restorable` 登记过的状态会恢复，需要 API 14，见[生命周期](docs/lifecycle.md)。使用 `ui`、`scene` 和 `channel` 等共享包，避免引入桌面 `platform`、`gpu`、`process`。读屏、多指手势、原生视图和系统语言见[鸿蒙宿主](docs/host-ohos.md)，这几项还没有在设备上运行过。

### iOS

在 Apple Silicon Mac 上安装 MoonBit native 工具链、Node.js、完整 Xcode 和 iOS 模拟器。当前目标是 iOS 16 及以上的 arm64 iPhone 和 iPad。先在 Simulator 启动一台设备，然后在仓库根目录执行以下命令。

```bash
scripts/ios.sh run          # 构建、安装、启动待办示例
scripts/ios.sh run examples/ios_counter  # 在 iOS 上运行桌面示例共用的计数器视图
scripts/ios.sh simulator    # 只构建模拟器 .app
scripts/ios.sh device       # 交叉编译真机 .app，安装前需要签名和描述文件
```

模拟器和真机产物分别放在 `_build/ios/iphonesimulator/` 和 `_build/ios/iphoneos/`。同时启动多台模拟器时，用 `SIMULATOR_UDID` 指定设备。`BUNDLE_ID` 可以覆盖默认的应用标识符。

自己的应用可参照 `examples/ios_todo` 建立可执行包，运行 `scripts/ios.sh run examples/你的包名`。入口导入 `xlz-star/moonbow/ios`，用 `@ios.run(app, (window, app) => window.set_root(...))` 挂载与桌面共享的视图。宿主负责载入系统字体。`window.viewport_size()` 返回扣除安全区和底部键盘后的宽高，单位为点。待办示例使用 `uniform_list` 只构建可见行，可用高度不足 300 点时隐藏标题，宽屏时将列表居中。

iOS 上单指按住 500 毫秒会在按下位置发送一次右键按下和松开。可在 `.on_mouse_down(Right, ...)` 中打开自绘菜单。长按前移动超过 8 点会取消长按，滚动、按停惯性或抬手都不会误点菜单项。

iOS 使用单个 UIKit 场景和 Metal，支持轻点、单指惯性滚动、双指捏合和旋转、长按选择文字（带选择手柄、编辑菜单和放大镜）、系统文本输入和文本剪贴板。VoiceOver、原生视图、系统语言的接入细节和已有工程要做的修改见 [iOS 宿主](docs/host-ios.md)。桌面子进程功能不在此后端的支持范围内。应用使用 `ui`、`scene` 等共享包，避免导入桌面 `platform`、`gpu`、`process` 及依赖它们的包。

#### Swift 宿主与 Xcode 工程

需要 Swift、Objective-C、第三方 SDK 或 App Extension 时，用 Xcode 16 及以上版本打开独立的应用工程。在框架仓库根目录运行以下命令。生成器保留已有文件，遇到同名的 `moon.mod`、`moon.work`、`main` 或 `ios` 会拒绝创建。

```bash
scripts/create-ios.sh ../my-ios-app --bundle-id com.example.myapp --min-ios 16.0
open ../my-ios-app/ios/Runner.xcodeproj
```

选择 Runner 和一台 arm64 模拟器，按 ⌘R。示例用 MoonBit 绘制本机信息，Swift 读取设备信息和监听方向，点击“分享设备信息”会打开系统分享面板。应用自己的源文件、签名、最低系统版本和 Capabilities 都归应用工程管理。将 Swift、Objective-C 或 C 源文件加入 `ios/Runner/`，用 Xcode 添加 Swift Package 或独立扩展目标。真机运行需配置自己的 Bundle ID、Team 和所需权限。

`ios/Config/App.xcconfig` 管理最低版本、Bundle ID 和 `MOON_PROFILE`（默认 `release`，调试 MoonBit 时可改为 `debug`）。应用可以提高最低版本。框架的最低目标为 iOS 16，支持 arm64。支持高刷新率的 iPhone 可由系统调度至 120 Hz，空闲时暂停显示链接。

提交应用源码和 Xcode 工程时，保留生成器写入的忽略规则。`ios/Config/Local.xcconfig` 中的 `GPUI_ROOT` 是本机框架源码的绝对路径。换机器时重新配置这个文件，命令行单独传 `GPUI_ROOT` 不能让 Xcode 正确枚举 Swift 文件。命令行和编辑器还需要本机的 `moon.work`，内容为 `members = [".", "/path/to/moonbow"]`。升级框架时更新这份源码和 `moon.mod` 依赖版本，应用的原生文件和签名配置继续留在自己的工程里。

`main/` 是应用的 MoonBit 可执行包。Xcode 的 `Build MoonBit` 阶段把它和运行时编译成 `libmoonbow.a`，再和 Swift 源码一起链接进 Runner。Swift 负责应用和场景入口，MoonBit 入口仍调用 `@ios.run`，根视图在第一次显示时初始化。每个进程启动一次 MoonBit，保留根视图状态，同一时间显示一个 GPUI 页面。原有 `scripts/ios.sh` 独立入口仍可用，调用 Swift 通道时会得到 `unavailable`。

要和 UIKit 页面混用，可以在原生导航栈中打开 GPUI 页面。下面的 `registerNativeServices` 来自示例的 `ios/Runner/Native.swift`。

```swift
let engine = GPUIEngine.shared
let page = engine.makeViewController()
registerNativeServices(engine.messenger, root: page)
navigationController?.pushViewController(page, animated: true)
```

#### 应用自己的原生接口

示例工程用平台通道读取系统信息、监听方向和调起分享面板，用 Direct FFI 查询内存页大小，用 Native Buffer 读取硬件标识。接入自己的系统 API 或 SDK 时，可参照 [iOS 原生互操作](#ios-原生互操作)中的完整示例和[移动端性能测评](#移动端性能测评)。

### Web

同一套 `ui`、`kit` 界面编译成 WebAssembly，在浏览器里运行。需要 Chrome 或 Edge 130、Firefox 134、Safari 18.4 及以上，有 WebGPU 时用它绘制，没有时回退到 Canvas2D。在 macOS 或 Linux 上，从仓库根目录执行：

```bash
scripts/web.sh serve examples/web_kit_gallery 8000   # 构建并在 127.0.0.1:8000 提供服务
scripts/web.sh build examples/web_counter            # 只构建，产物在 _build/web/web_counter/
```

自己的应用用 `moonbow create --platforms web .` 加上 `cmd/web` 入口，再运行 `moonbow run -d web`。入口调用 `@web.run(app, (window, app) => window.set_root(...))`，共享界面的 `supported_targets` 要包含 `wasm-gc`。

中文和 emoji 默认用浏览器的系统字体，不用打包字体文件。输入法、剪贴板、触摸手势、拖放文件、系统深浅色和语言都已接上，读屏用一份隐藏的 ARIA 元素。不支持多窗口、系统菜单、托盘、通知、原生视图和文件选择对话框。后台计算用 Web Worker，见[后台计算](docs/worker.md)。只在 Chrome 上验收过，见 [Web 宿主](docs/host-web.md)。

### 新建自己的项目

Moonbow 发布在 [mooncakes](https://mooncakes.io/docs/xlz-star/moonbow) 上，模块名是 `xlz-star/moonbow`。新项目的目录结构：

```text
my-app/
├── moon.mod
└── main/
    ├── moon.pkg
    └── main.mbt
```

`my-app/moon.mod`。`import` 里的依赖也可以在项目目录下运行 `moon add xlz-star/moonbow` 加上：

```moonbit
name = "demo/my-app"

version = "0.1.0"

preferred_target = "native"

import {
  "xlz-star/moonbow@0.15.0",
}
```

`my-app/main/moon.pkg`：

```moonbit
import {
  "xlz-star/moonbow/platform",
  "xlz-star/moonbow/scene",
  "xlz-star/moonbow/ui",
}

supported_targets = "native"

pkgtype(kind: "executable")
```

`my-app/main/main.mbt`：

```moonbit
///|
/// 根视图：一段问候语。
struct Hello {
  name : String
}

///|
impl @ui.Render for Hello with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .flex_col()
  .items_center()
  .justify_center()
  .gap(8.0)
  .bg(@scene.rgb(0xF8FAFCU))
  .child(
    @ui.div()
    .text_size(28.0)
    .font_weight(700)
    .text_color(@scene.rgb(0x0F172AU))
    .child("你好，\{self.name}"),
  )
  .child(
    @ui.div()
    .text_color(@scene.rgb(0x64748BU))
    .child("这是 Moonbow 画出来的第一个窗口"),
  )
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="Hello",
    width=480.0,
    height=320.0,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(app.new_entity(_ => Hello::{ name: "MoonBit", }))
  })
}
```

运行：

```bash
cd my-app
moon run main --target native
```

窗口、布局和文字排版用到的三个库带着补丁，已经作为 Moonbow 自己的包一起发布，装上就能用，不需要额外配置，见[内置的补丁版依赖](#内置的补丁版依赖)。

想用还没发布的最新代码时，把仓库取到项目旁边，用工作区引用它：在 `my-app` 下新建 `moon.work`，写上 `members = [ ".", "../moonbow" ]`，`moon.mod` 不用改。

程序的骨架就是上面这几步：

1. 新建 `App`，并加载系统字体（不加载的话文字不会显示）。
2. 用 `@platform.run` 打开窗口，进入对应系统的事件循环。
3. 在回调里新建根视图的实体，交给 `window.set_root`。

## 核心概念

| 概念 | 说明 |
|---|---|
| `App` | 全局的状态容器：持有所有实体，以及按键绑定、剪贴板、定时器和后台任务 |
| `Entity[T]` | 实体句柄。状态 `T` 由 `App` 持有：用 `read(app)` 读，用 `update(app, (state, cx) => ...)` 改 |
| `Context[T]` | 更新实体时拿到的上下文。`notify`、`listener`、`handler`、`observe`、`subscribe`、`emit`、`after`、`listen`、`new_entity` 都在它上面 |
| `Render` | 有状态的视图：实体的类型实现 `render(self, window, cx) -> AnyElement`，每次重画都会调用 |
| `RenderOnce` | 无状态的组件：一个结构体渲染一次就丢弃，见[组件](#3-组件) |
| 元素 | 每帧新建的界面节点，`div`、文字、`img`、`svg`、`canvas`、列表都是元素。实现了 `IntoElement` 的值都能放进 `child`，`String` 也可以 |
| `Window` | 负责布局、绘制、命中测试、焦点和事件分发。`@platform.run` 把它接到真实窗口上；测试里可以直接 `Window::new(app)` |

### 一帧是怎么画出来的

```mermaid
flowchart LR
  A[输入事件<br/>定时器<br/>后台结果] --> B[在实体的更新里<br/>修改状态]
  B -->|cx.notify| C[窗口标脏]
  C --> D[Render::render<br/>生成元素树]
  D --> E[request_layout<br/>flexbox 布局]
  E --> F[prepaint<br/>定位、命中区域]
  F --> G[paint<br/>写入 Scene]
  G --> H[合批绘制到窗口或离屏纹理]
```

- 只有调用过 `notify` 的视图会重新 `render`。
- 悬停、按下和滚动只重画它们所在的视图。
- 用 `cached_view` 接入的子视图，没有变化时直接重放上一帧的绘制结果。

### 三条规则

1. **只在实体的更新里改状态。** 事件回调用 `cx.listener` 或 `cx.handler` 包一层，回调里拿到的 `this` 就是可变的状态；在实体外面改时用 `entity.update(app, ...)`。不要修改 `read` 读出来的值，那样改了也不会通知任何人。同一个实体的 `update` 不能嵌套，嵌套会直接中止程序。
2. **改完状态调用 `cx.notify()`。** 忘了调用的话，画面不会变。
3. **`render` 只描述界面。** 每一帧都可能调用它，所以不要在里面做 I/O 或重计算。耗时的事放进定时器、子进程或后台任务，结果回来以后再 `notify`。

## 教程

教程里的代码都可以照抄编译。用到哪个包，就在 `moon.pkg` 的 `import` 里加上，例如 `"xlz-star/moonbow/icons"`。

### 1. 计数器：状态和事件

视图的状态就是结构体的字段：

```moonbit
///|
/// 计数器：状态就是视图结构体自己的字段。
struct Counter {
  mut count : Int32
}

///|
impl @ui.Render for Counter with fn render(self, _window, cx) {
  @ui.div()
  .size_full()
  .flex_col()
  .items_center()
  .justify_center()
  .gap(16.0)
  .bg(@scene.rgb(0xF8FAFCU))
  .text_color(@scene.rgb(0x0F172AU))
  .child(@ui.div().text_size(48.0).font_weight(700).child("\{self.count}"))
  .child(
    @ui.div()
    .id("increment") // 要响应点击的元素必须有 id
    .px(16.0)
    .py(8.0)
    .rounded(8.0)
    .bg(@scene.rgb(0x2563EBU))
    .hover(s => s.bg(@scene.rgb(0x1D4ED8U)))
    .active(s => s.bg(@scene.rgb(0x1E40AFU)))
    .text_color(@scene.rgb(0xFFFFFFU))
    .cursor_pointer()
    .on_click(
      cx.listener((this, _event, _window, cx) => {
        this.count += 1
        cx.notify() // 状态变了：重画这个视图
      }),
    )
    .child("加一"),
  )
  .into_any()
}
```

把[快速开始](#新建自己的项目)里的根视图换成 `app.new_entity(_ => Counter::{ count: 0 })` 就能运行。

- `cx.listener(f)` 把 `f` 包装成元素能用的事件回调：事件到来时，在 `Counter` 的更新里调用 `f(this, event, window, cx)`。
- `id` 在同一个父元素下要唯一。点击、拖动这类跨帧的交互靠它识别元素：按下和松开可能发生在不同的帧里。
- `hover` 和 `active` 是交互状态下的外观覆盖，只能改底色和边框颜色。

常用事件：

| 方法 | 触发时机 |
|---|---|
| `on_click` | 左键在同一元素上按下又松开（需要 `id`）。`window.click_count()` 可以区分双击 |
| `on_touch(f, horizontal=true)` | 单指按压、横拖、松手或取消。需要稳定的 `id`，默认关闭横拖 |
| `on_mouse_down(button, f)` / `on_mouse_up(button, f)` | 指定按键按下或松开 |
| `on_mouse_move` / `on_scroll_wheel` | 鼠标移动、滚轮 |
| `on_mouse_down_out` | 鼠标在元素外面按下，常用来关闭弹出层 |
| `on_drag` | 按住拖动：`Start`、`Move`、`End`（需要 `id`） |
| `on_drop` | 从访达拖进来的文件放到元素上；`drag_over` 设置文件经过时的外观 |
| `on_key_down` / `on_action` / `capture_action` | 键盘，见[第 6 节](#6-键盘动作按键绑定和焦点) |

鼠标事件分两个阶段：捕获阶段按绘制顺序调用，冒泡阶段反过来。在回调里调用 `window.stop_propagation()` 可以停止传递；`occlude()` 让元素挡住下层，下层元素不算悬停，也收不到冒泡上来的鼠标事件。

移动端在落指时向 `on_touch((event, window, app) => ...)` 发送 `Down(point)`，适合立即显示按压反馈。`point` 用窗口逻辑坐标。轻点会先发 `Up(point)`，再走原有 `on_click`。滚动、长按菜单、侧滑返回、失焦或目标移除会发 `Cancel`，不会再补发 `Up`。

底栏可以在父容器设 `horizontal=true`，每个子项保留 `on_click`。越过系统拖动阈值后，横拖会取消子项按压，父容器至少收到一次 `Move(point)`，移出范围后仍能收到松手。只在收到过 `Move` 的 `Up` 里提交拖选。自动化可以用 `window.dispatch_touch(Down(point))` 等依次投递，首次 `Move` 的返回值表示是否已接管。该方法只分发触摸，测试普通点击可用 `tester.tap_at(point)`。

### 2. 布局与样式

尺寸单位是逻辑像素，数值都写成 `Float` 字面量（`16.0`）。颜色用 `@scene.rgb(0xRRGGBBU)` 或 `@scene.rgba(0xRRGGBBAAU)`，`.opacity(0.5)` 可以调透明度。

背景（`bg`，以及 `hover`、`active`、`focus`、`group_hover`、`drag_over` 里的 `bg`）既收纯色，也收渐变。两个色标的线性渐变用 `linear_gradient`，更多色标用 `linear_gradient_stops`，还有 `radial_gradient` 和 `sweep_gradient`，见[渐变](docs/gradients.md)。`linear_gradient` 的角度遵循 CSS 约定，0 度自下向上，顺时针增大，90 度自左向右。色标位置从 0 到 1，默认在 sRGB 编码值上插值，`.color_space(Oklab)` 改在 Oklab 里插值。

```moonbit nocheck
@ui.div().size(120.0).bg(
  @scene.linear_gradient(
    135.0,
    @scene.linear_color_stop(@scene.rgb(0x4F46E5U), 0.0),
    @scene.linear_color_stop(@scene.rgb(0x06B6D4U), 1.0),
  ).color_space(Oklab),
)
```

`div` 默认是块级布局：子元素从上往下排，每个都占满宽度。调用 `flex_row()` 或 `flex_col()` 以后才是 flex 布局。下面这张成员卡片用到了最常见的几种写法：

```moonbit
///|
/// 一张成员卡片：左边圆形头像，中间名字和角色，右边状态标签。
fn member_card(
  initial : String,
  name : String,
  role : String,
  online : Bool,
) -> @ui.Div {
  let (badge_bg, badge_fg, badge) = if online {
    (@scene.rgb(0xDCFCE7U), @scene.rgb(0x15803DU), "在线")
  } else {
    (@scene.rgb(0xF1F5F9U), @scene.rgb(0x64748BU), "离开")
  }
  @ui.div()
  .flex_row()
  .items_center()
  .gap(12.0)
  .p(16.0)
  .rounded(12.0)
  .bg(@scene.rgb(0xFFFFFFU))
  .border(1.0)
  .border_color(@scene.rgb(0xE2E8F0U))
  .shadow_sm()
  .child(
    // 头像定宽定高，flex_none 保证它不被挤压
    @ui.div()
    .size(40.0)
    .flex_none()
    .rounded(20.0)
    .flex_row()
    .items_center()
    .justify_center()
    .bg(@scene.rgb(0xDBEAFEU))
    .text_color(@scene.rgb(0x1D4ED8U))
    .font_weight(600)
    .child(initial),
  )
  .child(
    // 中间一列占满剩下的宽度；min_w(0.0) 让它能缩窄，长名字才会被截短
    @ui.div()
    .flex_1()
    .min_w(0.0)
    .flex_col()
    .child(@ui.div().font_weight(600).truncate().child(name))
    .child(
      @ui.div().text_size(12.0).text_color(@scene.rgb(0x64748BU)).child(role),
    ),
  )
  .child(
    @ui.div()
    .px(8.0)
    .py(2.0)
    .rounded(10.0)
    .bg(badge_bg)
    .text_size(12.0)
    .text_color(badge_fg)
    .child(badge),
  )
}
```

样式方法速查：

| 类别 | 方法 |
|---|---|
| 布局方式 | `flex_row`、`flex_col`、`flex_wrap`；`grid_cols`、`grid_rows`、`grid_cols_auto_fill`、`col_span` 等，见[网格](docs/grid.md)；`hidden()` 既不参与布局也不绘制 |
| 对齐 | `items_start` / `items_center` / `items_end` / `items_stretch`，`justify_start` / `justify_center` / `justify_end` / `justify_between` / `justify_around`，`self_center` |
| 伸缩 | `flex_1`、`flex_grow`、`flex_none` |
| 尺寸 | `w`、`h`、`size`、`w_full`、`h_full`、`size_full`、`w_relative` / `h_relative`（父元素的比例），`min_w`、`min_h`、`max_w`、`max_h`，`aspect_ratio`、`aspect_square` |
| 间距 | `p`、`px`、`py`、`pt`、`pr`、`pb`、`pl`，`m`、`mx`、`my`、`mt`、`mb`、`ml_auto`、`mx_auto`，`gap`、`gap_x`、`gap_y` |
| 定位 | `absolute()` 加上 `top`、`right`、`bottom`、`left`、`left_relative` / `right_relative`、`top_full` / `bottom_full`，相对父元素定位 |
| 外观 | `bg`，`backdrop_blur`，`liquid_glass`，`border`、`border_t` / `border_r` / `border_b` / `border_l`，`border_color`，`rounded`、`corner_radii`（超过短边一半时按一半画，给很大的值得到胶囊或正圆），`shadow_sm` / `shadow_md` / `shadow_lg`、`shadow`，`opacity`、`group_opacity` |
| 文字（子元素继承） | `text_size`、`text_color`、`text_gradient`、`font_weight`、`font_family`、`line_height`、`letter_spacing`、`italic`、`underline`、`line_through`，`truncate`、`line_clamp`、`text_ellipsis_start` / `text_ellipsis_middle`（见[文字截短](docs/text-truncation.md)） |
| 溢出 | `overflow_hidden`、`overflow_y_scroll(scroll)` |
| 交互状态 | `hover`、`active`、`focus`、`drag_over`：可以改 `bg`、`border_color` 和 `text_color`（文字颜色传给里面没自己设颜色的文字和图标）；`group(名字)` 加 `group_hover` / `group_active`，鼠标在组里任何位置都算；`on_hover` 在鼠标进出时回调 |
| 光标 | `cursor_pointer`、`cursor(...)` |

几个容易踩的地方：

- **边框颜色默认透明。** 只写 `border(1.0)` 什么也画不出来，要同时写 `border_color`。
- `opacity(0.5)` 让每个图元分别变成半透明。开关、卡片等有重叠内容的控件可以用 `group_opacity(0.5)`，先画好整个子树再淡出，白色滑块仍能遮住轨道。两者都保留布局和命中。整体透明度在 0 和 1 之间时，每个嵌套深度复用一张视口大小的透明纹理，组内背景滤镜只采样本组已画出的内容。
- **背景模糊需要透出底色。** 例如 `@ui.div().rounded(30.0).backdrop_blur(22.0).bg(@scene.rgba(0xffffffb3U))`。模糊从当前帧已画出的内容取样，结果只写入圆角和祖先裁剪的交集，之后再画填充、边框和子元素。若还要裁剪子元素，加上 `overflow_hidden()`。
- `@ui.div().rounded(999).liquid_glass(blur=4, refraction=10, depth=16, highlight=0.65, light_x=0.32, light_y=0.1, tint=@scene.rgba(0xffffff26U))` 从同层背景取样，在边缘折射并叠加色调和高光。前三项分别控制高斯标准差、最大偏移、边缘宽度，单位为逻辑像素。`blur=0` 仍有折射。光源位置相对元素左上角归一化，可按手指位置更新。适合底栏、滑块等小区域。避免再加不透明填充。
- `backdrop_blur(sigma)` 和 `shadow(..., blur=sigma)` 都使用逻辑像素表示的高斯标准差。前者传非正值时关闭。迁移 Flutter 的 `ImageFilter.blur` 可直接使用 sigma，`BoxShadow.blurRadius` 的正值需先换算成 `radius * 0.57735 + 0.5`。
- `rounded(13.0, shape=Continuous)` 和 `corner_radii(radii, shape=Continuous)` 选用连续圆角。背景、阴影、边框及 `overflow_hidden()` 的子元素裁剪使用同一轮廓。省略 `shape` 时沿用圆弧。
- `backdrop_blur(30.0, color_matrix=matrix)` 先变换背景颜色，再模糊。传 `0.0` 可只变换颜色。`@scene.ColorMatrix` 的 `r`、`g`、`b`、`a` 四行各为五元组，依次填写非预乘 RGBA 系数和偏移。与 Flutter `ColorFilter.matrix` 一样，偏移 `255.0` 表示增加一个完整通道值。
- **flex 子项的最小尺寸默认是内容的尺寸。** 想让中间一列能缩窄、让文字截短，或者让一个子项在内部滚动，要给它加 `min_w(0.0)` 或 `min_h(0.0)`。
- **文字在 flex 行里不会自己变窄。** 文字只在宽度已知或确定时折行，它的最小内容宽度就是排成一行的完整宽度。直接放在 `flex_row()` 里的文字、或者装着文字的容器，放不下时会伸到外面。想让它折行，给装它的容器加 `min_w(0.0)`（外层的 flex 子项也要能缩窄）。想截短成省略号用 `truncate()`，它带裁剪，所以能缩窄。纵向容器里的文字会被拉伸到容器宽度，照常按容器宽度折行。
- **块级容器里的子元素会占满整行。** 按钮想按内容定宽时，把它放进 `flex_row()` 的容器里。
- **`self_center()` 只对 flex 项起作用。** 块级容器里的子元素不受 `align_self` 影响（与 Taffy 相同），`div()` 默认就是块级，`list` 的每一项也单独布局在一个块级的根里。这样的子元素带了 `max_w` 想居中时用 `mx_auto()`。
- **文字样式会向下继承。** 在外层写一次 `text_color`，里面的文字都会用这个颜色。

### 3. 组件

界面可以按三种粒度拆分：

| 写法 | 适用场景 |
|---|---|
| 返回 `@ui.Div` 的普通函数 | 没有状态的片段，最简单，比如上面的 `member_card` |
| 实现 `RenderOnce` 的结构体，用 `@ui.component(...)` 放进树里 | 没有状态的组件，属性写成字段；渲染时还能拿到 `Window` 和 `App` |
| 实现 `Render` 的实体 | 有自己状态的视图，比如输入框、列表、面板 |

`RenderOnce` 组件的回调也写成字段，由使用它的视图传进来：

```moonbit
///|
/// 按钮组件：属性是结构体的字段，点击回调也是一个字段。
struct Button {
  id : String
  label : String
  primary : Bool
  on_click : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit
}

///|
impl @ui.RenderOnce for Button with fn render(self, _window, _app) {
  let button = @ui.div()
    .id(self.id)
    .px(14.0)
    .py(7.0)
    .rounded(8.0)
    .font_weight(600)
    .cursor_pointer()
    .on_click(self.on_click)
    .child(self.label)
  if self.primary {
    button
    .bg(@scene.rgb(0x2563EBU))
    .hover(s => s.bg(@scene.rgb(0x1D4ED8U)))
    .text_color(@scene.rgb(0xFFFFFFU))
    .into_any()
  } else {
    button
    .bg(@scene.rgb(0xFFFFFFU))
    .border(1.0)
    .border_color(@scene.rgb(0xCBD5E1U))
    .hover(s => s.bg(@scene.rgb(0xF8FAFCU)))
    .into_any()
  }
}

///|
/// 用到按钮组件的视图。
struct Dialog {
  mut answer : String
}

///|
impl @ui.Render for Dialog with fn render(self, _window, cx) {
  @ui.div()
  .size_full()
  .flex_col()
  .gap(16.0)
  .p(24.0)
  .child("保存修改吗？\{self.answer}")
  .child(
    @ui.div()
    .flex_row()
    .gap(8.0)
    .child(
      @ui.component(Button::{
        id: "cancel",
        label: "取消",
        primary: false,
        on_click: cx.listener((this, _, _, cx) => {
          this.answer = "已取消"
          cx.notify()
        }),
      }),
    )
    .child(
      @ui.component(Button::{
        id: "save",
        label: "保存",
        primary: true,
        on_click: cx.listener((this, _, _, cx) => {
          this.answer = "已保存"
          cx.notify()
        }),
      }),
    ),
  )
  .into_any()
}
```

有状态的子视图是另一个实体：父视图在字段里持有它的 `Entity`，渲染时直接 `.child(entity)`，或者写成 `@ui.view(entity)`。子视图 `notify` 的时候，只有它自己重新 `render`。

#### 缓存视图

如果一块界面很大、又不常变化（比如侧栏和设置面板），可以用 `cached_view` 接入：

```moonbit
.child(@ui.cached_view(self.sidebar, @ui.div().w(240.0).flex_none().style()))
```

只要这个视图没有 `notify`，并且位置、尺寸、继承来的样式都没变，就直接重放上一帧录下的图元、命中区域和事件监听，不再调用 `render`，也不再布局。

使用时要注意两点：

- 第二个参数必须不靠内容就能定出尺寸（定宽、`flex_1()` 等），视图的根元素一般用 `size_full()` 撑满。
- 没播完的动画会让所在的缓存视图每帧重画，所以不要把动画放在大块的缓存视图里。

### 4. 视图之间通信

有两种机制：

- **观察（observe）**：被观察的实体每次 `notify`，观察者都会收到回调。适合“对方变了，我跟着更新”。
- **事件（EventEmitter）**：发出类型化的事件，订阅者在自己的更新里处理。适合“发生了什么事”。

观察的例子：一个搜索框，观察输入框的变化来筛选列表。

```moonbit
///|
/// 带搜索框的列表：输入框是一个子实体，观察它就能拿到最新的文字。
struct Search {
  input : @ui.Entity[@ui.TextInput]
  items : Array[String]
  mut query : String
}

///|
fn Search::new(cx : @ui.Context[Search]) -> Search {
  let input = cx.new_entity(cx => {
    @ui.TextInput::new(cx, placeholder="搜索水果")
  })
  // 输入框的内容或光标一变就会 notify：在本实体的更新里重新筛选
  cx.observe(input, (this, input, cx) => {
    this.query = input.read(cx.app()).text().trim().to_owned()
    cx.notify()
  })
  |> ignore
  {
    input,
    items: ["苹果", "香蕉", "橙子", "葡萄", "菠萝"],
    query: "",
  }
}

///|
impl @ui.Render for Search with fn render(self, window, cx) {
  // 打开就能输入：还没有元素获得焦点时，把焦点交给输入框
  if window.focused_id() is None {
    self.input.read(cx.app()).focus_handle().focus(window)
  }
  let list = @ui.div().flex_col().gap(4.0)
  for item in self.items {
    if self.query.is_empty() || item.contains(self.query) {
      list.child(@ui.div().px(8.0).py(4.0).child(item)) |> ignore
    }
  }
  @ui.div()
  .size_full()
  .flex_col()
  .gap(12.0)
  .p(16.0)
  .child(self.input) // 子实体直接当子元素放进来
  .child(list)
  .into_any()
}
```

根视图用 `app.new_entity(Search::new)` 创建。

事件的例子：颜色选择器发出 `Picked`，设置页订阅它。

```moonbit
///|
/// 颜色选择器发出的事件。
enum PickerEvent {
  Picked(String)
}

///|
struct Picker {
  events : @ui.EventEmitter[PickerEvent]
  colors : Array[String]
}

///|
impl @ui.Render for Picker with fn render(self, _window, cx) {
  let row = @ui.div().flex_row().gap(8.0)
  for color in self.colors {
    row.child(
      @ui.div()
      .id(color)
      .px(10.0)
      .py(4.0)
      .rounded(6.0)
      .border(1.0)
      .border_color(@scene.rgb(0xCBD5E1U)) // 边框颜色默认透明，要显式给
      .cursor_pointer()
      .on_click(
        cx.listener((this, _, _, cx) => cx.emit(this.events, Picked(color))),
      )
      .child(color),
    )
    |> ignore
  }
  row.into_any()
}

///|
/// 父视图：持有选择器，订阅它的事件。
struct Settings {
  picker : @ui.Entity[Picker]
  mut theme : String
}

///|
fn Settings::new(cx : @ui.Context[Settings]) -> Settings {
  let picker = cx.new_entity(_ => Picker::{
    events: @ui.EventEmitter::new(),
    colors: ["蓝", "绿", "橙"],
  })
  cx.subscribe(picker.read(cx.app()).events, (this, event, cx) => {
    match event {
      Picked(color) => this.theme = color
    }
    cx.notify()
  })
  |> ignore
  { picker, theme: "蓝", }
}

///|
impl @ui.Render for Settings with fn render(self, _window, _cx) {
  @ui.div()
  .flex_col()
  .gap(12.0)
  .p(16.0)
  .child("当前主题：\{self.theme}")
  .child(self.picker)
  .into_any()
}
```

几个相关的细节：

- `observe` 和 `subscribe` 返回 `Subscription`。通过 `Context` 建立的订阅会在实体释放时自动取消，需要提前取消时调用 `unsubscribe()`。
- `notify` 和 `emit` 不会立刻调用回调，而是先排队，等最外层的更新结束后统一处理。所以回调里看到的状态是完整的，不会是改到一半的。
- 在异步回调里引用别的实体，用 `entity.downgrade()` 拿到弱引用，用的时候再 `upgrade()`，避免循环持有。`app.release(entity)` 可以主动释放实体。

### 5. 文本输入

`TextInput` 本身就是一个实体：

- 光标按字形簇移动，支持鼠标拖选、双击选词、三击全选。
- 撤销和重做。
- 剪贴板。
- 中文输入法的预编辑（带下划线的拼音）。

列表、下拉框和组合框使用 Cmd 加回车（macOS）或 Ctrl 加回车（Windows 和 Linux）触发次要确认。列表也支持按住相同的修饰键点击。

`App::new` 自动登记输入框快捷键。Windows 和 Linux 使用 Ctrl 配合 A、C、X、V、Z、Y，Ctrl 加左右键按词移动，Ctrl 加 Home 或 End 跳到全文首尾。macOS 使用下表的按键。

| 按键 | 作用 |
|---|---|
| `cmd-z`、`cmd-shift-z` | 撤销、重做 |
| `cmd-a`、`cmd-c`、`cmd-x`、`cmd-v` | 全选、复制、剪切、粘贴 |
| `alt-left`、`alt-right` | 按词移动光标，中文按词典分词 |
| `alt-backspace`、`cmd-backspace` | 删除一个词、删除到行首 |
| `shift-enter`、`alt-enter` | 多行输入框里换行 |

**回车不归输入框管。** 外层视图自己绑定回车，比如发送消息：

```moonbit
///|
/// 动作：有名字的命令，和具体按键无关。
let save : @ui.Action = @ui.action("editor::save")

///|
let send : @ui.Action = @ui.action("editor::send")

///|
/// 按键绑定：只在焦点位于 `key_context("Editor")` 的元素里时生效。
fn bind_editor_keys(app : @ui.App) -> Unit {
  app.bind_keys([
    @ui.KeyBinding::new("cmd-s", save, context="Editor"),
    @ui.KeyBinding::new("enter", send, context="Editor"),
  ])
}

///|
struct Editor {
  input : @ui.Entity[@ui.TextInput]
  sent : Array[String]
  mut saved : Int32
}

///|
fn Editor::new(cx : @ui.Context[Editor]) -> Editor {
  {
    input: cx.new_entity(cx => {
      @ui.TextInput::new(
        cx,
        placeholder="回车发送，Shift+回车换行",
        multiline=true,
        max_lines=6,
      )
    }),
    sent: [],
    saved: 0,
  }
}

///|
fn Editor::send(self : Editor, cx : @ui.Context[Editor]) -> Unit {
  let app = cx.app()
  let text = self.input.read(app).text().trim().to_owned()
  guard !text.is_empty() else { return }
  self.sent.push(text)
  self.input.update(app, (input, cx) => input.set_text("", cx))
  cx.notify()
}

///|
impl @ui.Render for Editor with fn render(self, window, cx) {
  if window.focused_id() is None {
    self.input.read(cx.app()).focus_handle().focus(window)
  }
  let history = @ui.div().flex_1().flex_col().gap(4.0)
  for text in self.sent {
    history.child(text) |> ignore
  }
  @ui.div()
  .size_full()
  .flex_col()
  .gap(12.0)
  .p(16.0)
  .key_context("Editor")
  .on_action(
    save,
    cx.handler((this, _window, cx) => {
      this.saved += 1
      cx.notify()
    }),
  )
  .on_action(send, cx.handler((this, _window, cx) => this.send(cx)))
  .child(history)
  .child(self.input)
  .child(
    @ui.div()
    .text_size(12.0)
    .text_color(@scene.rgb(0x64748BU))
    .child("已保存 \{self.saved} 次"),
  )
  .into_any()
}
```

在 `main` 里先调用 `bind_editor_keys(app)` 登记按键，再打开窗口。

- 单行输入框继承父元素的 `.text_left()`、`.text_center()` 和 `.text_right()`。数字字段可以用 `@ui.div().flex_1().min_w(0.0).text_right().child(input)` 占满行内剩余宽度。正文和占位符靠右，点击数字左侧的空白会把光标放到数字开头。文字放不下时，输入框会随光标水平滚动。
- `multiline=true` 时，输入框按宽度折行，高度随行数增加；超过 `max_lines` 行以后在框内滚动。
- 默认每行等高。用 `@ui.TextInput::new(cx, multiline=true, auto_line_height=true)` 可以让正文和占位符逐行适应回退字体。每行取最大上伸与最大下伸之和，四舍五入到逻辑像素，至少为父元素设置的行高。空行保留父元素的行高。用 `text_system.layout(text, style, auto_line_height=true)` 测量时，`layout.line_metrics(i)` 返回第 `i` 行的行顶和实际高度，行号从 0 开始。
- 需要预留编辑区时，在多行输入框上设置 `min_lines=8, max_lines=16`。最小高度按 8 行样式行高计算，正文或占位符可以把输入框撑高。占位符更高时，预留编辑区垂直居中，空光标和占位符一起下移，最多用到下内边距。不设置 `min_lines` 时保持顶部对齐。
- 中文占位符和拉丁正文使用不同字体时，可以为多行输入框设置 `align_placeholder_baseline=true`。编辑区在两者共用的高度内居中，占位符首行与空编辑区按字母基线对齐。开始输入后只有占位符首行参与测量。该选项默认关闭，可与 `auto_line_height=true` 一起使用。
- 外观用 `TextInputStyle` 定制，例如 `{ ..@ui.TextInputStyle::default(), corner_radius: 10.0 }`，在创建时传进去，或者之后调用 `set_style`。外观要跟着主题变时传函数 `style_fn=() => my_style()`（或调用 `set_style_fn`），每次重画时重新取。
- 边输入边限制或排版内容用 `formatters`，例如 `formatters=[@ui.InputFormatter::phone()]`。内置最大长度、限定字符、手机号、银行卡和金额，也可以自己写，见[输入格式化](docs/input-format.md)。
- `set_key_context` 给输入框本身再加一个按键上下文，适合让菜单的上下键在输入框里也能生效。

Android、iOS 和鸿蒙支持以下键盘选项。

```moonbit
let email = app.new_entity(cx => @ui.TextInput::new(cx, keyboard_type=Email, return_key=Next))
let address = app.new_entity(cx => @ui.TextInput::new(cx, keyboard_type=Url, return_key=Done))
let amount = app.new_entity(cx => @ui.TextInput::new(cx, keyboard_type=Decimal, return_key=Done))
let password = app.new_entity(cx => @ui.TextInput::new(cx, keyboard_type=Password, return_key=Done))
let feedback = app.new_entity(cx => @ui.TextInput::new(cx, multiline=true, return_key=Newline))
let code = app.new_entity(cx => @ui.TextInput::new(cx, keyboard_type=Number, return_key=Done, one_time_code=true))
```

`Next` 先分发 `enter`，未被处理时按 Tab 顺序移动焦点。`Newline` 在多行框直接换行，跳过表单的回车提交。单行框忽略 `Newline`。

`Url` 请求网址键盘，适合输入域名和链接。`Decimal` 请求带小数分隔符的数字键盘，分隔符取决于系统地区和输入法。两者都保留原始字符串，地址或数值格式由应用校验。

`Password` 始终使用单行输入。每个字素显示一个圆点，选区仍以原文的 UTF-16 偏移计数。可以粘贴，禁止复制和剪切，不保留撤销历史，不启用一次性码提示。应用仍可通过 `text()` 读取原文，避免将其写入日志或再次绘制。Android 在密码框聚焦期间为整个窗口启用截屏保护。iOS 使用系统安全输入。鸿蒙向输入法同步等长遮罩。

普通数字字段省略 `one_time_code`。一次性码提示使用 Android `smsOTPCode` 和 iOS `.oneTimeCode`，是否推荐取决于系统和自动填充服务。鸿蒙只接受一种键盘类型，数字验证码优先使用数字键盘。键盘布局不会过滤粘贴或硬件输入，要限制字符范围和长度，用上面的 `formatters`。

`return_key=Done` 在 iPhone 数字键盘上提供工具栏完成按钮，其他键盘使用系统完成键。完成时先分发 `enter`，未被处理时自动失焦。外层若用 `on_action` 消费回车，可在校验通过后调用 `window.blur()` 收键盘。默认回车保持原有分发方式。自绘编辑器可以在 `window.handle_input` 传 `keyboard`，类型为 `@ui.KeyboardOptions`。

### 6. 键盘：动作、按键绑定和焦点

上一节的 `Editor` 用到了键盘的全部机制：

- **动作（`Action`）**：一个有名字的命令，用 `@ui.action("editor::save")` 定义。
- **按键绑定**：用 `app.bind_keys` 把按键映射到动作，可以用 `context` 限定生效的范围。
- **按键上下文**：元素用 `.key_context("Editor")` 声明，可以写多个标识符和 `key=value` 键值对，用空白隔开（`"Editor mode=full"`）。绑定的 `context` 是一个谓词，焦点路径上各层元素的上下文满足它，绑定才生效。
- **处理动作**：元素用 `.on_action(action, cx.handler(...))` 处理动作。`cx.handler` 和 `cx.listener` 一样，只是回调没有事件参数。

按键描述的写法是 `修饰键-键名`，例如 `cmd-shift-z`：

- 修饰键：`ctrl`（或 `control`）、`alt`（或 `option`）、`shift`、`cmd`（或 `super`、`platform`）。
- 键名：小写字母和符号，以及 `enter`、`tab`、`escape`、`backspace`、`delete`、`space`、`left`、`right`、`up`、`down`、`home`、`end`、`pageup`、`pagedown`。
- 绑定也可以直接写输入出来的字符，比如 `+`，这时忽略 Shift。
- 用空白隔开几组按键，就是先后按下才触发的绑定，例如 `cmd-k cmd-s`。按下前几组后等 1 秒，没有等到后续按键就按普通按键处理。

按下一个键以后，按下面的顺序分发：

1. **找绑定。** 找出匹配这个键、并且 `context` 谓词在**焦点路径**（从获得焦点的元素到根元素的那一串元素）上满足的绑定。谓词生效的层数（从外往里数，第几层带上下文的元素）越深，绑定越优先；没写上下文的绑定算在最深处，所以优先级最高。同等时应用的绑定盖过框架自带的，来源相同则后登记的优先。
2. **分发动作。** 依次把这些动作交给焦点路径上第一个用 `on_action` 登记了它的元素，有元素处理就停下。在这之前，`capture_action` 从外向内先调用一遍，回调里调用 `window.stop_propagation()` 就把动作拦下了。agent_chat 就是用它在输入框处理粘贴之前，先检查剪贴板里有没有图片。
3. **兜底。** 如果没有元素处理，`on_key_down` 从焦点向外冒泡；然后 Tab / Shift+Tab 在可停靠的焦点之间切换；最后，可打印的字符交给获得焦点的输入框。

绑定的 `context` 支持 `Editor`（上下文里有这个标识符）、`mode == full`、`mode != full`（键值对）、`!Input`（取反）、`Select && !Input`、`Pane || Editor`、`Pane > Editor`（`Pane` 在 `Editor` 外面）和括号。优先级从高到低是 `!`、`==` `!=`、`&&`、`||`、`>`。写法不对时 `KeyBinding::new` 中止并给出原因，`KeyBinding::load` 返回错误。

要去掉某个绑定，登记 `KeyBinding::new("g g", @ui.unbind(某个动作))` 只取消这个动作，用 `@ui.no_action()` 则盖住这个键上的全部绑定。来源分级、等待时间和“正在等下一个键”的提示见[键位表和文本编辑](docs/keymap-and-editing.md)。

焦点由 `FocusHandle` 表示：

- 元素用 `track_focus(handle)` 和它关联，鼠标按下时获得焦点。
- `tab_stop(true)` 让它参与 Tab 切换，顺序就是绘制顺序。
- `focus(...)` 设置获得焦点时的外观。

```moonbit
///|
/// 焦点和 Tab：两个能用 Tab 切换的方块，获得焦点时描边变蓝。
struct Tiles {
  first : @ui.FocusHandle
  second : @ui.FocusHandle
}

///|
fn Tiles::new(cx : @ui.Context[Tiles]) -> Tiles {
  {
    first: cx.focus_handle().tab_stop(true),
    second: cx.focus_handle().tab_stop(true),
  }
}

///|
fn tile(label : String, focus : @ui.FocusHandle) -> @ui.Div {
  @ui.div()
  .size(80.0)
  .flex_row()
  .items_center()
  .justify_center()
  .rounded(8.0)
  .border(2.0)
  .border_color(@scene.rgb(0xE2E8F0U))
  .focus(s => s.border_color(@scene.rgb(0x2563EBU)))
  .track_focus(focus)
  .child(label)
}

///|
impl @ui.Render for Tiles with fn render(self, _window, _cx) {
  @ui.div()
  .flex_row()
  .gap(12.0)
  .p(16.0)
  .child(tile("一", self.first))
  .child(tile("二", self.second))
  .into_any()
}
```

还没有元素获得焦点时，按键只到根节点，带上下文的绑定都不会生效。所以像前面几个例子那样，在第一次 `render` 时把焦点交给合适的元素。

### 7. 列表与滚动

内容不多时，给容器加 `overflow_y_scroll`：

```moonbit
///|
/// 内容不多时，普通的 div 加 overflow_y_scroll 就能滚动。
fn notes(scroll : @ui.ScrollHandle, items : Array[String]) -> @ui.Div {
  let column = @ui.div()
    .flex_1()
    .min_h(0.0) // 不清零的话，flex 子项会被内容撑高，滚不起来
    .flex_col()
    .gap(8.0)
    .overflow_y_scroll(scroll)
  for item in items {
    column.child(item) |> ignore
  }
  column
}
```

`ScrollHandle` 保存滚动位置，必须放在视图的状态里跨帧保留，不能每帧新建。代码里可以用 `scroll_to`、`scroll_by` 控制滚动。

条目很多时用虚拟列表：每帧只构建看得见的那部分。

**等高的行用 `uniform_list`**，比如一万行日志：

```moonbit
///|
/// 一万行日志：每行一样高，用 uniform_list，每帧只构建看得见的几十行。
struct Logs {
  lines : Array[String]
  scroll : @ui.ScrollHandle
}

///|
impl @ui.Render for Logs with fn render(self, _window, _cx) {
  @ui.div().size_full().font_family("monospace").text_size(12.0)
  |> @ui.uniform_list(self.scroll, self.lines.length(), 20.0, (start, end) => {
    Array::makei(end - start, i => {
      @ui.div().px(8.0).child(self.lines[start + i])
    })
  })
}
```

容器里只放行，别的子元素放在列表外面。列表只占一个布局节点，滚动时在预绘制阶段挪动行的位置，不会引起重新布局。

**高度不一的条目用 `list`**。它按列表的宽度逐项测量高度，高度不用事先知道，也可以随时变化：

```moonbit
///|
/// 聊天记录：每条高度不一，用 list；Bottom 对齐时滚到底后跟着新消息走。
struct Messages {
  messages : Array[String]
  list : @ui.ListState
}

///|
fn Messages::new() -> Messages {
  { messages: [], list: @ui.ListState::new(0, alignment=Bottom), }
}

///|
fn Messages::push(
  self : Messages,
  text : String,
  cx : @ui.Context[Messages],
) -> Unit {
  self.messages.push(text)
  self.list.set_count(self.messages.length()) // 项数变了要告诉列表
  cx.notify()
}

///|
impl @ui.Render for Messages with fn render(self, _window, _cx) {
  @ui.list(self.list, @ui.div().size_full().style(), i => {
    @ui.div().px(16.0).py(8.0).child(self.messages[i])
  })
}
```

- `list` 的第二个参数决定列表本身占多大，必须不靠内容就能定出尺寸，比如 `div().flex_1().min_h(0.0).style()`。
- 在末尾增删条目时调用 `set_count`，已有的条目沿用测好的高度；内容整个换掉时调用 `reset`。
- `Bottom` 对齐的列表在滚到底以后会跟着新内容走，适合聊天和日志。
- `scroll_to_item` 和 `scroll_to_end` 用来跳转。
- `uniform_list` 和 `list` 只按可视范围构建行，没有增删、换位动画。条目上千还要增删动画时，用 `kit` 的[虚拟列表](#15-组件库kit)。

### 8. 图片、图标与自定义绘制

```moonbit
///|
/// 图片、图标、SVG 和画布。
fn media_row(photo : String) -> @ui.Div {
  @ui.div()
  .flex_row()
  .items_center()
  .gap(12.0)
  .child(
    // 图片在后台线程解码，解完之前显示 loading，解不出来显示 fallback
    @ui.img(File(photo))
    .size(64.0)
    .object_fit(Cover)
    .rounded(8.0)
    .loading(@ui.div().size(64.0).rounded(8.0).bg(@scene.rgb(0xE2E8F0U)))
    .fallback(@ui.div().size(64.0).child("无图")),
  )
  .child(@icons.icon(Plus).size(20.0).text_color(@scene.rgb(0x2563EBU)))
  .child(@ui.svg(star_svg).size(20.0).text_color(@scene.rgb(0xF59E0BU)))
  .child(sparkline([3.0, 5.0, 4.0, 7.0, 6.0, 9.0], @scene.rgb(0x16A34AU)))
}

///|
let star_svg : String =
  #|<svg viewBox="0 0 24 24"><path d="M12 2l3 7h7l-5.5 4.5L18.5 21 12 16.5 5.5 21l2-7.5L2 9h7z"/></svg>

///|
/// 折线图：在画布里用矢量路径描边。
fn sparkline(values : Array[Float], color : @scene.Rgba) -> @ui.Canvas {
  @ui.canvas((bounds, window) => {
    guard values.length() >= 2 else { return }
    let mut low = values[0]
    let mut high = values[0]
    for v in values {
      low = low.min(v)
      high = high.max(v)
    }
    let range = if high > low { high - low } else { 1.0 }
    let step = bounds.width / Float::from_int(values.length() - 1)
    let path = @vector.Path::new()
    for i, v in values {
      let x = step * Float::from_int(i)
      let y = bounds.height * (1.0 - (v - low) / range)
      if i == 0 {
        path.move_to(x, y) |> ignore
      } else {
        path.line_to(x, y) |> ignore
      }
    }
    window.paint_path(
      path,
      bounds.x,
      bounds.y,
      color,
      style=@vector.PathStyle::stroke(2.0),
    )
  })
  .w(72.0)
  .h(28.0)
}
```

这段代码需要导入 `xlz-star/moonbow/icons` 和 `xlz-star/moonbow/vector`。

**图片来源（`ImageSource`）**：

- `File(path)`：文件路径。
- `ImageSource::asset(名字)`：随应用打包的图片，按窗口缩放选用 `2.0x/` 等高分辨率版本，见[应用资源和字体](docs/assets.md)。
- `ImageSource::url(地址, headers=[...])`：网络图片。启动时先用 `http` 包的 `Client::serve_images` 接上下载器，例如 `@http_system.client(app).serve_images()`。
- `Data(key~, bytes~)`：内存里的编码数据。
- `Rgba(key~, width~, height~, pixels~)`：程序生成的像素，逐行紧密排列的 RGBA8。

同一窗口里 `key` 相同的算同一张图片。图片按显示尺寸在后台解码，缓存超过上限（默认 100 MiB，用 `app.set_image_cache_limit` 改）时淘汰最久没显示的，再次出现时重新加载，见[图片](docs/images.md)。

`object_fit` 可以取 `Fill`、`Contain`、`Cover`、`ScaleDown`、`None`；`shrink_to_fit()` 在图片比容器宽时按比例缩小，窄的不放大。

**图标和 SVG**：

- `@icons.icon(名字)` 是内置的 Lucide 图标，可用的名字见 `icons/pkg.generated.mbti`。
- `@ui.svg(源码)` 可以画任意 SVG。
- 两者都按 alpha 通道着色，颜色用 `text_color` 设置。图形按设备像素光栅化，并且有缓存；跟着元素的变换放大时会变糊，要放大的图形用 `paint_path` 画。

**画布**：`@ui.canvas` 在布局给定的 `bounds` 里自己画，可以用 `window` 上的这些方法：

- `paint_quad`、`paint_shadow`、`paint_backdrop_blur(bounds, sigma, corner_radii=..., color_matrix=...)` 和 `with_content_mask` 都支持 `corner_shape=Continuous`。
- `paint_path`（填充或描边；填充色可以是纯色或渐变，渐变相对路径的包围盒）、`paint_svg`、`paint_image`。路径由 GPU 画，跟着变换放大时边缘仍然清晰，每帧都变的图表和手写笔迹也可以直接画；
- `paint_text`、`paint_underline`（可以画波浪线）；
- `with_content_mask`（裁剪）、`with_opacity`（逐图元透明度）、`with_group_opacity`（整体透明度）。

### 9. 动画与定时器

按要做的事选：

| 要做的事 | 用什么 |
|---|---|
| 开关、选中条、进度这类跟着状态走的值 | `window.transition`；拖动和会连续换目标的用 `window.spring` |
| 悬停、按下、换主题时颜色渐变 | `Div::transition` |
| 出现时淡入，一直循环的加载提示 | `with_animation` |
| 弹层、提示条，消失时也要有动画 | `Presence` |
| 内容变多变少，高度平滑变化 | `animate_size` |
| 列表增删、换位 | `animated_list` |
| 上千项的列表增删、换位 | `kit` 的虚拟列表：`v_virtual_list` 传 `key` |
| 列表里的封面飞到详情页 | `shared_element` |
| 多段、依次、错开 | `animate_keyframes`、`Sequence`、`Stagger` |

#### 跟着状态走

在 `render` 里把目标值交给窗口，拿回这一帧该画的值。状态照常用普通字段，改了 `notify` 就行，不用管定时器和重绘：

```moonbit
///|
/// 开关：滑块位置和轨道颜色都跟着 `on` 过渡。
struct Switch {
  mut on : Bool
}

///|
impl @ui.Render for Switch with fn render(self, window, cx) {
  // 换目标时从当前值接着走；中途反向时，用时按已走的比例缩短
  let knob : Float = window.transition(
    if self.on { 22.0 } else { 2.0 },
    @ui.Transition::new(220.0),
  )
  let track : @scene.Rgba = window.transition(
    if self.on { @scene.rgb(0x2563EBU) } else { @scene.rgb(0xCBD5E1U) },
    @ui.Transition::new(220.0).with_easing(EaseInOut),
  )
  @ui.div()
  .id("switch")
  .w(48.0)
  .h(28.0)
  .rounded(14.0)
  .bg(track)
  .on_click(
    cx.listener((this, _, _, cx) => {
      this.on = !this.on
      cx.notify()
    }),
  )
  .child(
    @ui.div()
    .absolute()
    .top(2.0)
    .left(knob)
    .size(24.0)
    .rounded(12.0)
    .bg(@scene.rgb(0xFFFFFFU)),
  )
  .into_any()
}
```

- `window.transition(目标, Transition)`：类似 CSS transition，可以设延迟（可以为负）和缓动。`Easing` 支持 CSS 关键字、`cubic_bezier`、`steps` 和 `linear_stops`。
- `window.spring(目标, Spring)`：换目标时保留速度，被打断的弹簧会拐弯而不是重来。`with_damping` 小于 1 时会过冲。
- 拖动时用 `with_travel(false)` 让值紧跟手指，松手后换回来，并把手势 `End` 给的速度传给 `velocity`，弹簧就接着手指的速度走：`window.spring(目标, 弹簧.with_travel(!self.dragging), velocity=self.velocity)`。
- 第一次出现时直接取目标值。想从别的值出发，传 `from=0.0`。
- 能做动画的值要实现 `Animatable`（拆成若干 `Double` 分量）。`Float`、`Double`、`Point`、`Bounds`、`Rgba`、`MotionTransform` 已经实现。

#### 哪个动画是哪个

元素树每帧重建，框架靠编号认出上一帧的动画。**编号默认是调用处的源码位置，一般不用写。** 只有同一处代码在一帧里用到几次时才要区分：在循环里，或者同一个组件函数在一个父元素下调用了几次。传 `id` 参数，或者给外层元素不同的 `.id(...)`：

```moonbit
///|
/// 每一行各有一个进度条。
fn bars(window : @ui.Window, values : Array[Float]) -> @ui.Div {
  let column = @ui.div().flex_col().gap(4.0)
  for i, value in values {
    let width : Float = window.transition(
      value * 200.0,
      @ui.Transition::new(200.0),
      id="bar-\{i}",
    )
    column.child(@ui.div().w(width).h(6.0).bg(@scene.rgb(0x2563EBU)))
    |> ignore
  }
  column
}
```

- 忘了区分时，几个动画会共用一份状态，画面来回跳。框架发现后会打印一行 `Moonbow: 两个动画在同一帧里共用了一份状态`，带着源码位置。
- 编号的路径里带着父元素的 `id` 和视图的实体编号，同一种视图的几个实例互不干扰。
- 元素还在时每帧都要调用（看不见时也要），某一帧没调用，状态就丢了，下次从头开始。要在元素卸载后保留状态（例如虚拟列表里滚出去的行），用调用方自己持有的 `TransitionState`。
- 换一个 `id` 就是新的动画，重播就靠它：`id="toast-\{self.generation}"`。

#### 悬停渐变

`.hover(...)`、`.active(...)`、`.focus(...)` 默认立刻切换。加上 `.transition(...)`，背景、边框和文字颜色就平滑变化，`render` 里换了颜色时也一样：

```moonbit
///|
fn row(name : String) -> @ui.Div {
  @ui.div()
  .id(name)
  .p(8.0)
  .rounded(6.0)
  .hover(s => s.bg(@scene.rgb(0xF1F5F9U)))
  .transition(@ui.Transition::new(150.0).with_reduced_motion(Continue))
  .child(name)
}
```

只管纯色，渐变背景直接切换。在循环里时元素要有不同的 `id`。

#### 从头播到尾

`with_animation` 每帧按进度 `t`（0 到 1，已经过缓动）调用一次动画函数，画出它返回的元素：

```moonbit
///|
/// 提示条：显示两秒后自动消失，出现时淡入。
struct Toast {
  mut text : String?
  mut timer : @ui.Timer?
}

///|
fn Toast::show(self : Toast, text : String, cx : @ui.Context[Toast]) -> Unit {
  self.text = Some(text)
  // 连续显示时，取消上一个还没到点的定时器
  if self.timer is Some(timer) {
    timer.cancel()
  }
  self.timer = Some(
    cx.after(2000.0, (this, cx) => {
      this.text = None
      cx.notify()
    }),
  )
  cx.notify()
}

///|
impl @ui.Render for Toast with fn render(self, _window, _cx) {
  let root = @ui.div()
    .size_full()
    .flex_col()
    .justify_end()
    .items_center()
    .p(24.0)
  if self.text is Some(text) {
    root.child(
      @ui.div()
      .px(16.0)
      .py(8.0)
      .rounded(8.0)
      .bg(@scene.rgb(0x0F172AU))
      .text_color(@scene.rgb(0xFFFFFFU))
      .child(text)
      |> @ui.with_animation(
        @ui.Animation::new(250.0).with_easing(@ui.ease_out_quint),
        (toast, t) => toast.opacity(t),
      ),
    )
    |> ignore
  }
  root.into_any()
}

///|
/// 一直在呼吸的状态点。变化很慢，每秒画 30 次就够。
fn live_dot() -> @ui.AnyElement {
  @ui.div().size(8.0).rounded(4.0).bg(@scene.rgb(0x22C55EU))
  |> @ui.with_animation(
    @ui.Animation::new(1600.0)
    .repeat()
    .with_max_fps(30.0)
    .with_easing(@ui.pulsating_between(0.3, 1.0)),
    (dot, t) => dot.opacity(t),
  )
}
```

- `Animation::new(毫秒)` 默认只播一次，`repeat()` 改成循环播放。`repeat_synced()` 循环时取整个应用共用的时钟，先后出现的几个加载图标转得一样。
- `with_max_fps(30.0)` 限制它每秒让窗口重画几次。一直循环的动画会让窗口一直重画，变化慢的限到 30 左右能省不少电。
- 缓动函数有 `linear`、`quadratic`、`ease_in_out`、`ease_out_quint`、`bounce(...)`、`pulsating_between(min, max)`。
- `with_animations` 按顺序播放几段动画。
- 中途不能换终点，某一帧没画到它，下次出现时会从头播放。

#### 进场、退场和播完回调

- `Presence::new(在不在).with_transition(...).sample(window)`：退场动画播完才卸载。要先采样，再按 `should_render()` 决定画不画，用 `progress` 设不透明度、位移。
- `window.animate_keyframes(Keyframes, Timing)`：多段关键帧，`Timing` 设延迟、播放次数和方向。
- `Sequence::new(起点).with_step(目标, Transition)...sample(window)` 依次播放几步；`Stagger` 按下标算错开的延迟。
- 自己按时间算动画时（`canvas` 里的自绘），用 `app.motion_time()` 而不是 `app.now()`：手机上弹出、收起键盘会让画面停几十到几百毫秒，前者不算这段时间，动画不会跳过去一截。
- 播完要做点什么时：`transition`、`spring`、`animate_keyframes` 和 `with_animation` 传 `on_finish=cx.handler((this, window, cx) => ...)`，`Sequence` 用 `.on_finish(...)`；`Presence::on_finish` 多给一个在不在场，用 `cx.listener((this, present, window, cx) => ...)`。每次到达目标调用一次，中途换目标的不算，循环播放的不调用。

#### 尺寸和列表

内容变多变少时，用 `animate_size` 包住它，占的高度平滑变化，后面的元素跟着移动。增删、换位的列表用 `animated_list`，照常改数组就行：

```moonbit
///|
struct Todo {
  id : Int32
  title : String
}

///|
struct Todos {
  mut items : Array[Todo]
}

///|
impl @ui.Render for Todos with fn render(self, _window, cx) {
  @ui.animated_list(
    self.items,
    todo => "\{todo.id}", // 稳定的编号，不要用下标
    todo => {
      @ui.div()
      .id("row")
      .p(8.0)
      .on_click(
        cx.listener((this, _, _, cx) => {
          this.items = this.items.filter(other => other.id != todo.id)
          cx.notify()
        }),
      )
      .child(todo.title)
      .into_any()
    },
    container=@ui.div().flex_col().gap(4.0),
    effect=(item, t) => item.opacity(t).scale(0.95 + 0.05 * t),
  )
}
```

- 新来的项按 `effect` 出现，删掉的在原处消失（这期间点不到），其余的滑到新位置。`container` 换成横排、折行也可以。
- 换位时两项会互相穿过。每一项没有自己的底色时，文字会叠在一起，用 `moving` 给滑动中的项垫一层：`moving=(item, t) => item.bg(paper.opacity((t * 4.0).min(1.0)))`，乘 4 让底色一动就变实，否则起步和快停下时会透出下面的字。几项同时滑动时，挪得最远的画在最上面。`t` 是幅度，离开原位时升到 1，快到时落回 0，停着时不调用；也可以用它加阴影、放大一点。
- 画一项的函数只用传进来的那一项，不要再按下标取数据：退场中的项已经不在数组里了。
- 每一项每帧都会构建，适合几十到几百项。更长的列表用[虚拟列表](#7-列表与滚动)；`kit` 的虚拟列表传 `key` 也能增删、换位带动画，虚拟化不变，见[组件库](#15-组件库kit)。`ui` 的 `list` 和 `uniform_list` 没有增删动画。
- `animate_size` 包在有背景的卡片里面，卡片的底边才会跟着动。传 `width=true` 时宽度也过渡。
- `motion_reveal(进度, 内容)` 按自己给的进度展开，适合还要带动别的东西（箭头旋转）的折叠面板。

上千项的列表要增删动画，用 `kit` 的虚拟列表：给 `v_virtual_list` 传 `key`（每一项一个稳定编号）就开了，插入的项淡入，删掉的项在原处淡出，其余的项滑到新位置。普通滚动不播动画，滚出视口的项立刻释放。写法见[组件库](#15-组件库kit)。

#### 共享元素

两处放标签相同的 `shared_element`，从一处换到另一处时它就从旧位置飞到新位置，大小和圆角跟着变，途中画在最上层：

```moonbit
///|
/// 列表里的缩略图。
fn thumbnail(id : String, source : @ui.ImageSource) -> @ui.AnyElement {
  @ui.shared_element(
    "cover-\{id}",
    @ui.img(source).size(48.0).rounded(8.0),
    radius=8.0,
  )
}

///|
/// 详情页顶部的大图。
fn banner(id : String, source : @ui.ImageSource) -> @ui.AnyElement {
  @ui.shared_element("cover-\{id}", @ui.img(source).w_full().h(220.0))
}
```

- 放在 `kit` 的 `Navigation` 的两个页面里时，跟着页面转场和侧滑返回一起走，手指拖到哪就飞到哪，不用另外设置。
- 没有换页，只是 `if` 切换两种界面，或者详情盖在列表上面时也会飞，时长用 `transition` 设。
- 途中的内容等比放大到盖满当时的范围，两边长宽比不同也不变形。页面转场时两页的内容叠化，其余时候画终点那边的。
- 滚动引起的移动不会飞。两处由同一个辅助函数画出来、大小又差不多时，给外层元素不同的 `.id(...)`，否则认不出换了地方。
- 标签在一个页面里要唯一。飞不到另一个系统窗口（超出窗口的弹层）里去。

#### 减少动态效果

- `app.reduce_motion()` 跟随系统的“减少动态效果”设置，启动时和窗口回到前台时读取。打开时位移类动画直接到终点；`with_animation` 只播一次的停在终点，循环的停在起点；用 `Transition::with_reduced_motion(Continue)` 的淡入淡出照常播放。应用自己调用过 `set_reduce_motion` 后，就不再跟随系统。
- `app.reduce_transparency()` 跟随系统的“降低透明度”设置，改变时重绘，用 `set_reduce_transparency` 自己接管。为真时把 `backdrop_blur`、`liquid_glass` 换成不透明的底色，框架不会自动换。对应的系统设置：macOS 和 iOS“降低透明度”（iOS 打开“增强对比度”也算）、Android“高对比度文字”、Windows 关掉“透明效果”、浏览器 `prefers-reduced-transparency`；Linux 和鸿蒙没有应用能读到的设置，总是 `false`。

#### 变换

`translate`、`scale`、`rotate`、`transform` 以元素中心为原点做平移、缩放、旋转，只影响绘制和鼠标命中，不影响布局。旋转后的命中区域按实际形状判断，鼠标事件的位置会换回元素自己的坐标。`motion_transform(MotionTransform)` 一次套上平移、旋转、缩放和不透明度，配合 `transition` 或 `spring` 做组合动画。完整的演示见 `examples/motion`。

#### 页面转场与交互式返回

在应用状态里创建一次 `nav : @kit.Navigation[Route] = @kit.Navigation::new("main")`。路由需要实现 `Eq`。`stack` 从根页排到当前页，每项用稳定的路由标识，表单草稿等可变数据单独保存。渲染时传入当前栈。

```moonbit
nav.render(
  window, stack,
  route => page(route).into_any(),
  (w, app) => try_pop(w, app),
  interactive=!has_modal && !has_unsaved_edits,
  handle_back=has_modal || has_unsaved_edits || stack.length() > 1,
  sheet=route => route is Compose,
  sheet_handle_height=88,
  on_released=route => release_resources(route),
)
```

- `try_pop` 沿用应用自己的返回逻辑。允许时同步出栈并返回 `true`，拒绝、仅关闭弹层或等待确认时返回 `false`。两种结果都消费系统返回。根页需要系统接手时令 `handle_back=false`。返回按钮也能调用 `window.dispatch_back(Invoked)`。
- 桌面单按 Escape 时先匹配按键绑定，再沿焦点路径分发。两者都未处理时，哪怕没有焦点，也会触发最上层的返回处理器。控件已消费 Escape 时用 `window.stop_propagation()`，只想阻止默认返回时用 `window.prevent_default()`。带修饰键和按住重复的 Escape 不触发默认返回。
- 默认只在栈深大于一时接管返回。`interactive=false` 禁用手势预览，普通返回仍走守卫。取消不会调用守卫。iOS 从起始边缘 20 点内向屏内拖动，RTL 镜像。松手速度达到每秒一屏时按方向决定，否则以半屏为界。Android 14 起采用系统返回进度及最终决定。编辑器有焦点时不开始拖拽预览。
- `Navigation::render` 和 `Sheet::new` 在拖动时直接使用手势位移，松手后沿用速度。默认弹簧周期 `duration=480` 毫秒，阻尼比 `0.9`，实际结束时间随速度和距离变化。传 `spring=@ui.Spring::new(480).with_damping(0.92).config()` 可自定义物理参数。`duration=0` 或系统减少动态效果时直接结束动画。
- 栈尾增加时新页推入，出栈时旧页滑出。只对业务栈顶调用 `page`，被覆盖的页面保留上次绘制的图元。转场期间回放不登记输入。直接恢复多层栈时，若上一级没有画过，返回时跳过转场，普通返回仍然可用。
- 加载数据等业务操作放在路由变更处。切页时清理上一帧已登记的焦点，可以提前为新页设置独立的 `FocusHandle`，首个可交互帧再启用输入法。`on_released` 在离场完成后执行，同层替换时当帧释放。
- `sheet` 选中的全屏页面从底部进入，默认从顶部 56 个逻辑像素内下拉关闭。`sheet_handle_height` 可以覆盖留白和标题栏。普通底部面板先调用 `let panel = @kit.Sheet::new(window, "menu", open)`，在 `panel.visible` 时调用 `panel.render(card, dismiss, draggable=true, handle_height=48)`。拖动区外照常滚动。遮罩、系统返回和下拉关闭共用 `dismiss`，若业务保持 `open` 则回弹。减少动态效果时跳过位移动画。
- 自定义弹层可以保存 `@kit.PageSnapshot::new()`，使用 `snapshot.capture(child)` 录制，离场时用 `snapshot.replay(x=0, y=0.1)` 在同一窗口的等大容器里重画。位移按宽高比例计，回放没有输入监听。需要遮挡底层点击时给父容器加 `occlude()`。窗口级 `deferred` 弹层要单独处理。

升级已有宿主时，iOS 重新编译即可。Android 工程使用 compileSdk 34 或更高，在 `<application>` 上启用 `android:enableOnBackInvokedCallback="true"`。继承 `GPUIActivity` 时移除重复注册的返回回调和返回键拦截。鸿蒙 `Index.ets` 页面添加 `onBackPress(): boolean { return this.controller.back() }`。三端都要重新构建原生宿主和 MoonBit 库。

**定时器**：

- `cx.after(毫秒, 回调)` 到点后在本实体的更新里调用回调，实体已经释放的话就不调用。
- 它返回 `Timer`，可以 `cancel()`。
- 光标闪烁这类定时重绘由框架自己安排，空闲时不会占用 CPU。

### 10. 弹出层

下拉菜单、右键菜单和提示框要画在其它元素上面，并且不能被祖先元素裁剪。用 `deferred` 包住它就行：它的位置仍然按布局计算，但是等整棵树画完以后才画，命中区域也在最上层。

```moonbit
///|
/// 下拉菜单：菜单用 deferred 画在最上层，点菜单外面时关闭。
struct Menu {
  mut open : Bool
  mut picked : String
}

///|
impl @ui.Render for Menu with fn render(self, _window, cx) {
  let anchor = @ui.div() // 菜单相对它定位
  .child(
    @ui.div()
    .id("menu-button")
    .px(12.0)
    .py(6.0)
    .rounded(6.0)
    .border(1.0)
    .border_color(@scene.rgb(0xCBD5E1U))
    .cursor_pointer()
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.open = !this.open
        cx.notify()
      }),
    )
    .child("排序：\{self.picked}"),
  )
  if self.open {
    let menu = @ui.div()
      .absolute()
      .top(36.0)
      .left(0.0)
      .w(160.0)
      .flex_col()
      .p(4.0)
      .rounded(8.0)
      .bg(@scene.rgb(0xFFFFFFU))
      .shadow_md()
      .occlude() // 挡住下层：鼠标在菜单上时，下面的元素不算悬停
      .on_mouse_down_out(
        cx.listener((this, _, window, cx) => {
          this.open = false
          window.stop_propagation() // 这次按下只用来关菜单
          cx.notify()
        }),
      )
    for option in ["名称", "时间", "大小"] {
      menu.child(
        @ui.div()
        .id(option)
        .px(8.0)
        .py(6.0)
        .rounded(4.0)
        .hover(s => s.bg(@scene.rgb(0xF1F5F9U)))
        .on_click(
          cx.listener((this, _, _, cx) => {
            this.picked = option
            this.open = false
            cx.notify()
          }),
        )
        .child(option),
      )
      |> ignore
    }
    anchor.child(@ui.deferred(menu)) |> ignore
  }
  // 横向 flex 里按钮按内容定宽；块级容器里它会占满整行
  @ui.div()
  .size_full()
  .flex_row()
  .items_start()
  .p(16.0)
  .child(anchor)
  .into_any()
}
```

`on_mouse_down_out` 里的 `stop_propagation()` 很重要：没有它的话，点击打开菜单的按钮时，菜单会先被关掉，然后又被这次点击重新打开。

**按锚点定位**：弹出层的位置不想自己算（放在哪一侧、放不下翻到对侧、不超出窗口）时，把 `@ui.Positioner` 放进 `deferred`。它的锚点默认是父元素的范围（连边框一起），弹出层按自己内容的尺寸排布，不会被窄锚点挤窄：

```moonbit
///|
/// 放在按钮下方、左对齐；下方放不下翻到上方，再放不下就沿窗口边收回来。
let popup = @ui.Positioner::side()
  .placement(Bottom) // 偏好的一侧，默认上方
  .align(Start) // 沿这一侧：Start / Center / End
  .offset(6.0) // 和锚点之间的间距
  .margin(8.0) // 离窗口边至少 8 像素，默认 4
  .occlude() // 可交互的弹出层挡住下面的鼠标；提示不要挡
  .on_position(pos => {
    // pos.side() 是最终放在锚点的哪一侧，滑入方向和箭头朝向都看它；
    // pos.arrow(6.0, radius=8.0) 给出箭头的位置
    ignore(pos)
  })
  .child(menu)
anchor.child(@ui.deferred(popup))
```

- `Positioner::anchored(锚角)` 让弹出层的某个角贴在锚点的对边上，默认只把它移回窗口内。使用 `FitMode::SwitchAnchor` 时，空间不足会切换到对侧的锚角。
- `Positioner::corner(锚角, 位置)`：弹出层的某个角贴在给定的点上，右键菜单用。
- `match_anchor_width()`：弹出层和锚点同宽（下拉框）；`anchor_bounds(..)` / `boundary(..)`：另指定锚点、限制在某个范围内。
- 从右到左的界面里，`Start` / `End` 跟着应用的布局方向对调。
- 弹出层的位置按设备像素取整；放在缓存视图、`Window::with_transform`、缩放里都照常工作，点击落在最终位置上。
- `Window::viewport_size()` 是窗口的逻辑尺寸。

**焦点陷阱**：对话框、侧边栏这类浮层里，希望 Tab / Shift-Tab 只在里面循环，用 `Div::focus_trap`：

```moonbit
///|
/// 对话框：打开时焦点移到“确定”上，Tab 只在里面转，关闭后焦点回到打开它的按钮。
@ui.div()
.flex_col()
.focus_trap(self.dialog_focus, initial_focus=self.ok_focus)
.child(@ui.div().track_focus(self.name_focus) /* 其它可聚焦的元素 */)
.child(@ui.div().track_focus(self.ok_focus))
```

- 容器的句柄要跨帧保持不变（存在视图里，或用 `Window::use_focus_handle(id)`）；里面的元素用 `FocusHandle::tab_stop(true)` 登记成停靠点，Tab 才会停在上面。
- 陷阱出现的那一帧，焦点移进去：`initial_focus` 优先，否则第一个停靠点；焦点已经在里面时不动（`auto_focus=false` 可关闭）。
- 陷阱消失时，焦点在里面的话还给出现时的那个元素（`restore_focus=false` 可关闭）。
- 嵌套时焦点所在的最内层陷阱接管 Tab；里面 `deferred` 的下拉菜单也算在里面。

### 11. 子进程与后台任务

MoonBit 代码默认都在主线程上运行。需要等待的事情交给后台线程，结果再回到主线程。

**子进程**：`@process.spawn` 启动程序，标准输出和标准错误在后台线程上按行读取，每一行在主线程的一次更新里交给回调：

```moonbit
///|
/// 运行一个命令，把输出逐行显示出来。
struct Runner {
  cwd : String
  lines : Array[String]
}

///|
fn Runner::run(
  self : Runner,
  program : String,
  args : Array[String],
  cx : @ui.Context[Runner],
) -> Unit {
  let child = @process.spawn(program, args, cwd=self.cwd) catch {
    @process.ProcessError(message) => {
      self.lines.push("启动失败：\{message}")
      cx.notify()
      return
    }
  }
  child.close_stdin() // 不需要往标准输入写东西
  // 子进程的输出在后台线程上读，每一行在主线程的一次更新里交给回调
  cx.listen(
    child.stdout(),
    (this, line, cx) => {
      this.lines.push(@utf8.decode_lossy(line))
      cx.notify()
    },
    on_finished=(this, code, cx) => {
      this.lines.push("退出状态 \{code}")
      cx.notify()
    },
  )
}

///|
impl @ui.Render for Runner with fn render(self, _window, _cx) {
  let column = @ui.div().size_full().flex_col().p(12.0).font_family("monospace")
  for line in self.lines {
    column.child(line) |> ignore
  }
  column.into_any()
}
```

这段代码需要导入 `xlz-star/moonbow/process` 和 `moonbitlang/core/encoding/utf8`。

- `@process.program_available(name)` 可以在启动前检查程序是否可用。程序名没有路径时按 `PATH` 查找。Windows 使用分号分隔目录，按 `.com`、`.exe`、`.bat`、`.cmd` 的顺序补扩展名。批处理参数不能包含双引号、百分号或换行。macOS 从访达打开的程序拿不到 shell 里配置的 `PATH`，agent_chat 的 `main.mbt` 演示了怎么从登录 shell 取。
- `write_line` 往标准输入写一行。写入在后台线程进行，不会阻塞界面，可以用来跑行协议，比如 JSON-RPC。
- `kill()` 在 macOS 和 Linux 向进程组发送 SIGTERM，Windows 终止作业对象。系统不允许分配作业对象时只能终止直接子进程。
- 结束码：正常退出时是退出码，被信号终止时是 128 加信号编号。

**后台任务**：`cx.spawn_background(job, 回调)` 把任务交给 C 线程池，完成后在主线程调用回调；返回的 `BackgroundTask` 可以 `cancel()`。

- 任务必须由 C 代码创建，工作线程上不执行 MoonBit 代码。内置的任务有图片解码（`@image.decode_file_job` 等），`img` 元素在内部用的就是它。
- 解析大 JSON、搜索、排序这类自己写的 MoonBit 计算，用 `@worker.serve` 登记处理函数，再用 `@worker.Pool` 在后台执行，支持进度和取消，需要导入 `xlz-star/moonbow/worker`。桌面用独立进程，手机用线程，浏览器用 Web Worker，写法相同，见[后台计算](docs/worker.md)。

**多窗口与文件选择**：桌面端的窗口共用一个 `App` 和事件循环，最后一个窗口关闭后 `@platform.run` 返回。

```moonbit
///|
fn open_documents(
  app : @ui.App,
  root : (String, @ui.Window, @ui.App) -> Unit,
) -> Unit {
  match app.choose_files(OpenFiles, title="打开文档") {
    Selected(paths) =>
      for path in paths {
        app.open_window((window, app) => root(path, window, app), title=path)
      }
    Cancelled => ()
    Unavailable => println("没有可用的系统文件选择器")
  }
}
```

- `choose_files` 在选择结束前阻塞主线程。`window.prompt_files` 参数相同，但立即返回，对话框开着时窗口照常重画，选完后回调。
- 两者都支持 `OpenFile`、`OpenFiles`、`OpenFolder`、`OpenFolders` 和 `SaveFile(文件名或完整路径)`，可以限定文件类型和起始目录。Linux 依次用桌面门户和 zenity。
- 剪贴板的 HTML、图片、文件和自定义数据，以及把内容拖到别的应用，见[剪贴板和文件](docs/clipboard-and-files.md)。
- 保存和恢复窗口位置、多台显示器、置顶和全屏、模态子窗口、浮动面板，以及让菜单超出窗口，见[窗口](docs/windows.md)。
- `window.on_close_requested` 返回 `false` 可以拦下关闭。`app.request_quit()` 会先询问所有窗口，有一个拒绝就全部保留。未保存的文档可以交给 `@ui.can_leave_documents` 逐个确认。
- `window.on_closed` 里释放该窗口独占的实体和定时器。

### 12. Markdown 与代码高亮

`@markdown.Markdown` 适合流式到来的文本。每次追加时，已经定型的块不再解析，只重新解析末尾还没写完的那一块：

```moonbit
///|
/// 流式到来的回答：文字一段段追加，只重新解析还没写完的最后一块。
struct Answer {
  doc : @markdown.Markdown
}

///|
fn Answer::receive(
  self : Answer,
  chunk : String,
  cx : @ui.Context[Answer],
) -> Unit {
  self.doc.append(chunk)
  cx.notify()
}

///|
impl @ui.Render for Answer with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .p(16.0)
  .child(self.doc.render(@markdown.MarkdownStyle::default()))
  .into_any()
}
```

支持标题、段落里的富文本、列表、任务列表、带复制按钮的高亮代码块、引用、表格和图片。

`render` 还有这些可选参数：

- `on_link`：点击链接时调用。
- `syntax`：代码块的配色。
- `base_dir`：相对路径图片的基准目录；`resolve_image`：自己决定网络图片等的来源。
- `is_file_ref` 和 `on_file_ref`：把行内代码里的文件名变成可点击的链接。

文档很长时，用 `item_count()` 和 `render_item(i, ...)` 配合虚拟列表 `list`，每帧只渲染看得见的块。

代码高亮用 `@highlight`：

```moonbit
///|
/// 一段代码按文件名认出语言后上色；不认识的语言原样显示。
fn code_view(path : String, source : String) -> @ui.Div {
  let block = @ui.div().p(12.0).font_family("monospace").text_size(13.0)
  let highlighter = match @highlight.language_for_path(path) {
    Some(language) => @highlight.Highlighter::new(language, source)
    None => None
  }
  match highlighter {
    Some(h) => block.child(h.styled_text(@highlight.Theme::light()))
    None => block.child(source)
  }
}
```

- `Highlighter` 是惰性的：只计算到被请求的那一行，并且缓存结果。长文件配合 `uniform_list` 逐行调用 `styled_line(i, theme)`。
- `language_for_fence` 从 Markdown 代码块的围栏信息识别语言。
- 配色有 `Theme::dark()`（GitHub Dark）和 `Theme::light()`，也可以用 `Theme::new` 自定义。

### 13. 自定义元素

内置元素不够用时，可以自己实现 `Element` trait，对应一帧里的三个阶段：

```moonbit
///|
/// 自定义元素：固定大小的色块，自己登记布局、自己画。
struct Swatch {
  color : @scene.Rgba
  size : Float
}

///|
impl @ui.Element for Swatch with fn request_layout(self, window) {
  // 第一阶段：告诉布局引擎自己要多大（叶子节点，没有子节点）
  let style = @ui.Style::new()
  style.width = Px(self.size)
  style.height = Px(self.size)
  window.request_layout(style, [])
}

///|
impl @ui.Element for Swatch with fn prepaint(_self, _bounds, _window) {
  // 第二阶段：位置已经算好；有子元素、命中区域时在这里安排，色块不需要
  ()
}

///|
impl @ui.Element for Swatch with fn paint(self, bounds, window) {
  // 第三阶段：往场景里写图元，bounds 是布局算出的位置和大小
  window.paint_quad(
    bounds,
    background=self.color,
    corner_radii=@scene.Corners::all(self.size / 4.0),
  )
}

///|
impl @ui.IntoElement for Swatch with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
fn palette() -> @ui.Div {
  @ui.div()
  .flex_row()
  .gap(8.0)
  .child(Swatch::{ color: @scene.rgb(0xEF4444U), size: 24.0, })
  .child(Swatch::{ color: @scene.rgb(0x22C55EU), size: 24.0, })
  .child(Swatch::{ color: @scene.rgb(0x3B82F6U), size: 24.0, })
}
```

三个阶段各自的职责：

| 阶段 | 做什么 |
|---|---|
| `request_layout` | 登记布局节点。子元素先登记：对每个子元素调用 `AnyElement::request_layout`，把拿到的 `LayoutId` 交给 `window.request_layout(style, children)`。尺寸由内容决定的叶子节点（比如文字）用 `request_measured_layout`，并给一个 `key` 缓存测量结果 |
| `prepaint` | 布局已经算好。在这里调用 `AnyElement::prepaint_at(x, y, window)` 安排子元素的位置，计算滚动偏移，用 `insert_hitbox` 登记命中区域 |
| `paint` | 用 `window.paint_*` 写图元，对子元素调用 `AnyElement::paint`。要响应鼠标时用 `window.on_mouse_event` 登记监听，用 `is_hovered(hitbox)` 判断悬停 |

元素本身是可变对象，阶段之间要传递的状态直接存在字段里。框架里的 `uniform_list`、`list`、`StyledText` 都是这样实现的，源码在 `ui/` 下，可以参考。

**单独布局一棵子树。** 在 `prepaint` 里对子元素调用 `AnyElement::layout_as_root(root, 宽, 高, window)`，再用 `prepaint_at` 把它放到任意位置。`root`（`LayoutRoot`）保存独立的布局树，内容和约束没变时可以跨帧复用。挪动这棵子树的位置不会引起外层重新布局。`LayoutRoots[K]` 按键（比如行号）保存一组，某一帧没用到的会被清掉。虚拟列表用 `Div::lazy_children` 让容器只占一个布局节点，在预绘制时才构建看得见的子元素，各自单独布局。

### 14. 测试与离屏渲染

`testing` 包在没有窗口的情况下运行应用：找元素、点击、输入、推进时间，再断言视图的状态或界面上的内容。它的运行时参照 GPUI 的 `TestAppContext`，写法参照 Flutter 的 `WidgetTester`。

教程里的结构体都是包内私有的，测试要写在同一个包的白盒测试文件（`*_wbtest.mbt`）里，在包的 `moon.pkg` 里按白盒测试导入（黑盒测试文件 `*_test.mbt` 用的是 `for "test"`，两种都有时各写一段）：

```moonbit
import {
  "xlz-star/moonbow/testing",
} for "wbtest"
```

例如：

```moonbit
///|
test "点“加一”两次，计数变成 2" {
  @testing.run(t => {
    let counter = t.mount(_ => Counter::{ count: 0 })
    t.tap(@testing.by_id("increment")) // 按 id 找
    t.tap(@testing.by_text("加一")) // 按文字找
    assert_eq(t.read(counter).count, 2)
    t.expect_one(@testing.by_text("2"))
  })
}

///|
test "回车发出输入框里的文字，Cmd+S 记一次保存" {
  @testing.run(setup=bind_editor_keys, t => {
    let editor = t.mount(Editor::new) // 第一帧把焦点交给输入框
    t.type_text("你好") // 和输入法提交文字走同一条路
    t.press("enter cmd-s")
    assert_eq(t.read(editor).sent, ["你好"])
    assert_eq(t.read(editor).saved, 1)
  })
}

///|
test "提示条两秒后消失" {
  @testing.run(t => {
    let toast = t.mount(_ => Toast::{ text: None, timer: None })
    t.update(toast, (toast, cx) => toast.show("已保存", cx))
    t.pump(ms=1000.0) // 时钟只在测试推进时前进
    t.expect_one(@testing.by_text("已保存"))
    t.pump(ms=1500.0)
    t.expect_none(@testing.by_text("已保存"))
  })
}
```

每个测试有自己的应用，默认开一个窗口，测试之间互不影响：

- 时钟从 0 开始，只在 `pump`、`pump_and_settle` 时前进。
- 后台任务不开线程，在 `run_until_parked` 里按种子决定的顺序在当前线程上执行。
- 默认使用方块测试字体（每个字都是 1em 宽的方块），排版结果和本机字体无关，各平台一致；`fonts=System` 改用系统字体。
- 剪贴板、文件选择和桌面通知都是假的，测试可以读到写入和发出的内容。输入框光标不闪烁，所以动画能停下来。
- 测试结束时如果还有定时器、帧请求、后台任务或消息流没完成，测试失败并列出剩下的工作。确实需要一直运行的（比如转圈的加载动画），调用 `t.allow_pending()`。

| 需要 | 用法 |
|---|---|
| 挂视图、读改状态 | `t.mount(构造函数)`、`t.read(entity)`、`t.update(entity, f)` |
| 找元素 | `by_id`、`by_text`、`by_kind(Input)`、`by_view(entity)`、`focused()`、`by_predicate`；组合用 `.descendant(of=)`、`.ancestor(of=)`、`.first()`、`.last()`、`.at(n)`、`.visible()` |
| 断言 | `expect_one`、`expect_none`、`exists`、`count`、`one`（取元素和它的祖先）、`all` |
| 点击和手势 | `tap`、`double_tap`、`long_press`、`hover`、`drag`、`scroll`、`scroll_until_visible`（虚拟列表里还没建出来的行也能滚到）；`start_gesture` 分步按下、移动、松开 |
| 键盘和文字 | `press("cmd-a backspace")`、`type_text`、`enter_text(输入框, 文字)`、`dispatch_action` |
| 移动端输入法 | `t.text_input()` 模拟原生编辑器：`compose` 组字、`commit` 提交、`delete_surrounding`、`key` 按软键盘的键；`log()` 是框架同步给原生编辑器的每一次状态 |
| 时间 | `pump(ms=)` 推进时钟并画一帧；`pump_and_settle()` 一直推进到动画和定时器都结束，超过时限报错并说明还有什么在动 |
| 窗口 | `resize`、`set_appearance(Dark)`、`set_direction(Rtl)`、`set_insets(safe_area=..., keyboard=...)`；`run` 和 `variants` 的 `input=Touch` 按触屏方式交付输入（轻点一下，没有悬停） |
| 多个窗口 | `let other = t.open_window(width=, height=)` 在同一个应用里再开一个窗口，返回操作它的 `Tester`，挂视图、找元素、点击都只作用在那个窗口；时钟、后台任务和假平台共用，从任何一个窗口 `pump` 都推进所有窗口，测试结束时一起检查、释放。新开的窗口是活动窗口，`activate()` 换活动窗口，`close_window()` 关掉一个窗口 |
| 假平台 | `clipboard()`、`clipboard_item()`、`notifications()`、`set_file_picker_result(Selected([...]))`、`file_prompts()`、`drag_out()` |
| 快照 | `inspect(t.dump(), content=...)` 把元素树写成文本，`moon test --update` 更新 |
| 多指手势 | `pinch`、`rotate`、`two_finger_pan`、`two_finger_tap`；`start_touches` 分步移动每根手指 |
| 读屏 | `by_role(Button, name="保存")` 按读屏里的角色和名字找，`semantic` 取节点，`semantic_tap`、`semantic_increment`、`semantic_set_value` 执行读屏动作，`announcements()` 是播报过的内容；`expect_accessible()` 检查能操作的元素都有名字、图片都有描述 |
| 点击区域和对比度 | `expect_guideline(tap_target())` 检查点击区域不小于 44x44，`expect_guideline(text_contrast())` 检查文字对比度不低于 4.5 |
| 截图对比 | `testing/golden` 包的 `@golden.expect_matches(t, "名字.png")`，用 `UPDATE_GOLDENS=1` 更新基准图，见[测试补充](docs/testing-golden-channel.md) |
| 平台通道 | `@channel.mock_method`、`mock_events` 登记替身，不连原生宿主也能测 |

出错信息尽量能直接定位问题：找不到时列出界面上带 id 或文字的元素（最多 12 个），找到多个时列出全部，被弹层挡住时报出挡住它的元素。要断言"这里应该点不到"，可以捕获 `@testing.TesterError` 再做模式匹配。

两个用来找竞态和环境差异的工具：

```moonbit
///|
test "换十种后台任务的完成顺序都对" {
  // 失败时报出种子；用 SEED=7 moon test ... 只重跑那一个
  @testing.run(iterations=10, t => {
    ...
  })
}

///|
test "浅色和深色、鼠标和触屏下都能加一" {
  let results = @testing.variants(
    appearance=[Light, Dark],
    input=[Mouse, Touch],
    t => {
      let counter = t.mount(_ => Counter::{ count: 0 })
      t.tap(@testing.by_id("increment"))
      t.read(counter).count
    },
  )
  assert_true(results.iter().all(r => r.1 == 1))
}
```

`testing` 建立在下面这些更底层的接口上，需要时也可以直接用：`Window::new(app)` 创建不接平台层的窗口，照样布局、绘制、分发事件；`window.dispatch_mouse_event`、`dispatch_key_down`、`dispatch_ime_commit` 注入输入；`app.set_clock` 换时钟；`app.set_deterministic_background(种子)` 让后台任务在当前线程执行；`window.set_inspect(true)` 之后 `window.inspect()` 返回元素树。

要看画出来的像素，用 `window.scene()` 里的图元（`quads()` 等），或者 `@gpu.render_offscreen(scene, atlas, 背景色, 宽, 高)` 得到 RGBA 像素。完整例子见 `examples/snapshot`：它渲染一个视图并写成 PNG 文件。这个仓库里的界面改动都是这样截图核对的，不用打开窗口。

### 15. 组件库：kit

`kit` 包移植自 [gpui-kit](https://github.com/longbridge/gpui-kit)（Longbridge 的 GPUI 组件库，shadcn/ui 风格）的主题和组件，外观、配色、动画、键盘操作和各状态下的颜色都与它一致，gpui-kit 里这些组件的测试也一并移植成了 MoonBit 测试。简单的组件是 `RenderOnce`：在 `render` 里按当前状态构建，选中、开关、数值这些状态存在调用方的视图里，回调里改完再 `notify`，和前面手写的组件一样；下拉选择、列表、表格、菜单这类有内部状态的组件和 gpui-kit 一样，由一个状态实体（`SelectState`、`ListState`、`TableState`、`PopupMenu`）加每帧构建的元素组成。

`moon run examples/kit_window --target native` 打开展示页，标题栏中间的标签栏切换二十二页演示：基础组件、标签与滑块、弹层与提示、对话框、菜单、下拉选择、组合框、表格、导航、数据、输入与选择、轮播、图表、设置页、通知、停靠面板、手机滚动、剪贴板与文件、窗口、WebSocket、生命周期与链接、后台计算。

![组件库展示页：按钮、表单控件、角标和标签、提示条、标签栏、折叠面板](https://raw.githubusercontent.com/xlz-star/moonbow/main/docs/images/kit.png)

`moon.pkg` 里导入 `"xlz-star/moonbow/kit"`：

```moonbit
///|
/// 设置页：开关、单选组、滑块和按钮的状态都存在视图里。
struct Settings {
  mut notifications : Bool
  mut plan : Int
  mut volume : Double
  mut saved : Int
}

///|
impl @ui.Render for Settings with fn render(self, _window, cx) {
  let theme = @kit.Theme::global() // 当前主题：颜色、字号、圆角
  @kit.v_flex()
  .size_full()
  .p(24.0)
  .gap(16.0)
  .bg(theme.colors.background)
  .text_color(theme.colors.foreground)
  .text_size(@kit.rem(0.875))
  .child(
    @kit.Switch::new("notifications")
    .label("推送通知")
    .checked(self.notifications)
    .on_click(
      cx.listener((this, on : Bool, _, cx) => {
        this.notifications = on
        cx.notify()
      }),
    ),
  )
  .child(
    @kit.RadioGroup::new("plan")
    .children([
      @kit.Radio::new("free").label("免费版"),
      @kit.Radio::new("pro").label("专业版"),
    ])
    .selected_index(Some(self.plan))
    .on_change(
      cx.listener((this, index : Int, _, cx) => {
        this.plan = index
        cx.notify()
      }),
    ),
  )
  .child(
    @kit.Slider::new("volume")
    .value(self.volume)
    .step(5.0)
    .on_change(
      cx.listener((this, value : Double, _, cx) => {
        this.volume = value
        cx.notify()
      }),
    ),
  )
  .child(
    @kit.h_flex()
    .gap(8.0)
    .child(@kit.Button::new("cancel").label("取消").ghost())
    .child(
      @kit.Button::new("save")
      .label("保存（\{self.saved}）")
      .primary()
      .tooltip("保存到本机")
      .on_click(
        cx.handler((this, _, cx) => {
          this.saved += 1
          cx.notify()
        }),
      ),
    ),
  )
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  @kit.setup(app) // 登记组件的按键：回车、空格、方向键
  let options = @platform.WindowOptions::new(
    title="设置",
    width=420.0,
    height=320.0,
  )
  @platform.run(app, options, (window, app) => {
    @kit.Theme::follow_system(window) |> ignore // 跟随系统的浅色、深色外观
    window.set_root(
      app.new_entity(_ => Settings::{
        notifications: true,
        plan: 0,
        volume: 40.0,
        saved: 0,
      }),
    )
  })
}
```

用法要点：

- **启动时调用一次 `@kit.setup(app)`**，登记各组件的按键：按钮、复选框、单选框、开关的回车和空格，单选组、滑块、标签栏的方向键，菜单、下拉选择、列表、表格、对话框、弹出框的导航、确认和 Esc。不调用时组件照常显示、响应鼠标，只是不能用键盘操作。
- **有交互的组件都要给 `id`**，同一个父元素下不能重复。焦点、提示气泡的计时、弹出框的开关、开关滑块的动画都按它跨帧保存。
- **焦点环只在用键盘切到控件时画**（与 CSS 的 `:focus-visible` 相同），鼠标点击不画。焦点环画在控件外面 3 像素，裁剪内容的祖先会把它切掉，要给它留出空间。
- **对话框要有根层**：把应用的根视图包进 `Root` 再交给窗口（`window.set_root(app.new_entity(_ => @kit.Root::from_view(view)))`），之后用 `@kit.open_dialog`、`@kit.open_alert_dialog` 打开。对话框画在根层上，打开时焦点移到里面的第一个控件，Tab 只在最上面一层里循环，Esc 关闭最上面一层，关闭后焦点回到打开它的控件。
- **弹层**（弹出框、菜单、下拉选择、提示气泡）画在所有元素上面，按触发元素定位，碰到窗口边缘时翻到另一侧并收进窗口。菜单项的快捷键提示按焦点处实际生效的按键绑定显示。
- **布局方向是全局的**：`@ui.LayoutDirection::set_global(Rtl, app)` 把整个应用改成从右往左，组件的排列、方向键、子菜单和弹层的方向、表格的固定列跟着镜像；`@platform.run` 启动时按系统最优先的语言设置（阿拉伯语、希伯来语等），应用自己设置过的不覆盖。
- **主题一个应用一套**：`Theme::global()` 读当前主题，`Theme::change(Dark, app)` 切换，`Theme::follow_system(window)` 跟随系统外观；改字号、圆角等非颜色字段后调用 `Theme::refresh(app)` 重画。界面没有画到的地方（手机状态栏和键盘后面、改窗口尺寸时露出的边）是窗口底色，在根视图的 `render` 里调用 `window.set_background(Theme::global().colors.background)`，它就跟着主题变。
- **改颜色用 `Theme::update`**：主题把颜色存了两份，`theme.colors` 是纯色，`theme.tokens` 是组件画底色用的令牌（`ThemeToken`：代表色加可以是渐变的背景）。`Theme::update(app, theme => { theme.colors.primary = ... })` 改完让两份重新一致并重画；在 `colors` 上改过的颜色会换掉对应令牌里的渐变，只在令牌上改的把代表色写回 `colors`。
- **自定义主题**：`ThemeConfig::new(名字, 模式, 颜色表)` 后 `apply_config`。颜色表的键和值的写法与 gpui-kit 的主题文件相同（`"primary.background": "blue-600"`、`"#3b82f6"`、`"neutral-200/60"`），没给的颜色按 gpui-kit 的规则从基础色推出来，例如按钮的主色取 `primary`、悬停色取它加深后的颜色。底色类的键还可以写渐变，如 `"primary.background": "linear-gradient(90deg, blue-500, violet-500)"`（角度写 `135deg` 或 `to right`，色标可以带百分比）：主要按钮、开关、进度条、Folder 标签这些按令牌画底色的组件就画出渐变，而 `theme.colors.primary` 仍是纯色（渐变起点色标的颜色），文字、边框用它。
- **尺寸**：`rem(n)` 按主题的基准字号（默认 16）换算；组件的 `xsmall()`、`small()`、`large()` 对应 gpui-kit 的四档尺寸。多数组件有 `refine`，在组件自己的样式之后再追加样式（如 `w_full`）。
- **滚到头回弹**：数据表格、`List` 和下拉框、组合框里的列表在触控板拖过上下边缘时把内容拉出一点，松手沿弹簧回到原位；惯性滚动撞到边缘时抛出去再回来，和 macOS 自己的滚动区域一样（gpui-kit 的 `ScrollBounce`）。macOS 上默认开，系统的“减少动态效果”关掉位移；普通鼠标滚轮和平滑滚动的鼠标只滚动。用 `DataTable::scroll_bounce(false)`、`List::scroll_bounce(false)`、`Select::scroll_bounce(false)` 关掉：照常滚动，到头把滚轮交给外层。自己的滚动区域要回弹时用 `ScrollBounce::new(id, scroll_handle, 元素)` 包住它，`scroll_handle` 是那个区域的滚动句柄；位移只在预绘制时加上，回弹的每一帧都不重新布局。拖多远跟多少、多快回来由 `ScrollBounceMotion` 定，用 `ScrollBounce::motion` 换。
- **输入框**用 `@ui.TextInput`（输入法、撤销、选词都在它里面），外观用 `@ui.TextInput::new(cx, style_fn=() => @kit.input_style())`，切换主题时自动跟着换。`style=@kit.input_style()` 取的是创建那一刻的颜色，之后不变。
- **组件自带的文字跟随界面语言**，内置英语、简体中文和繁体中文，其他语言显示英语。整体替换或只改几条用 `@kit.KitStrings::set_table`，见[国际化](docs/i18n.md)。
- **读屏**：组件自带角色和状态，名字取自标签文字。只有图标的按钮要给 `a11y_label` 或提示文字，表单控件放进 `FormField`，名字、必填和错误就会读在控件上。

对话框和下拉菜单的写法：

```moonbit
///|
let rename : @ui.Action = @ui.action("files::Rename")

///|
let delete : @ui.Action = @ui.action("files::Delete")

///|
/// “更多”按钮点开下拉菜单；“删除”先弹出警示对话框确认。
fn file_actions() -> @ui.Div {
  @kit.h_flex()
  .gap(8.0)
  .child(
    @kit.Button::new("more")
    .label("更多")
    .outline()
    .dropdown_menu((menu, _, _) => {
      menu.menu("重命名", rename).separator().menu("删除", delete)
    }),
  )
  .child(
    @kit.Button::new("delete")
    .label("删除")
    .danger()
    .on_click((window, _) => {
      @kit.open_alert_dialog(window, (alert, _, _) => {
        alert
        .title("删除这个文件？")
        .description("删除后不能恢复。")
        .on_ok((_, _, _) => {
          // 在这里真正删除；返回 true 关闭对话框
          true
        })
      })
      |> ignore
    }),
  )
}
```

菜单项触发的是动作：用 `on_action(delete, ...)` 在焦点所在的视图上处理，和按键绑定走同一条路径。

| 组件 | 说明 |
|---|---|
| `Button`、`ButtonGroup`、`Toggle`、`ToggleGroup`、`DropdownButton` | 10 种样式，描边，四档尺寸，图标按钮，禁用、选中、加载中、展开状态，下拉箭头和下拉菜单，提示文字（可带快捷键、富内容、位置和延迟）；按钮组单选或多选；开关按钮和开关按钮组；分体下拉按钮 |
| `Checkbox`、`Radio`、`RadioGroup`、`Switch` | 选中、半选、禁用，标签和说明；单选组横排或竖排，方向键换选中项并跳过禁用项；开关滑块按弹簧动画移动 |
| `Slider` | 横向、竖向，单值或范围，对数刻度，点击、拖动、方向键、翻页键调整，松开或按键后“提交” |
| `TabBar`、`Tab` | Tab、Outline、Pill、Segmented、Underline、Folder 六种样式，选中标记用弹簧滑到新标签；前缀后缀、可关闭、最大宽度；放不下时横向滚动，右边的菜单按钮列出全部标签；每个标签的右键菜单 |
| `Popover`、`Tooltip`、`with_tooltip` | 弹出框：八种锚点、箭头、受控、嵌套、右键打开，入场和退场动画，焦点移进内容、关闭后还回去；提示气泡：停留后显示，从一个移到另一个时不再等待并滑过去，可带快捷键和 Markdown |
| `Dialog`、`AlertDialog`、`Root` | 对话框：标题、说明、正文、底栏，宽度，背景点击和键盘开关，四种入场方式，可以叠加；警示对话框：确认、危险操作、异步确认 |
| `PopupMenu`、`DropdownMenu`、`ContextMenu`、`AppMenuBar` | 菜单项、图标、勾选、禁用、危险色、分组标题、分隔线、链接、自定义元素、子菜单，键盘导航，快捷键提示，可滚动；按钮下拉菜单、右键菜单（Shift+F10 也能打开）、应用菜单栏 |
| `Select`、`Combobox`、`List` | 下拉选择：搜索并高亮匹配、分组、一万项的虚拟滚动、自定义行、可清除；组合框：单选、多选、标签式触发框、底部区域；列表：分区头尾、键盘和鼠标选中、搜索、加载中 |
| `DataTable`、`Table` | 数据表格：固定列、排序和多列排序、拖动调宽和换位、双击适应宽度、行 / 列 / 单元格选择、冻结行、横竖两个方向的虚拟滚动、自定义滚动条、加载中和加载更多、分组表头、右键菜单；`Table` 是按内容排的静态表格 |
| `Accordion` | 单开或多开，带边框或不带，每项可以有图标、禁用，展开按弹簧动画 |
| `Alert`、`Label`、`Badge`、`Tag`、`Kbd`、`Separator` | 提示条（五种语气、四档尺寸、横幅、Markdown 正文、可关闭）；标签文字（次要文字、遮罩、高亮匹配）；角标；标签（含 Tailwind 色系和自定义颜色）；快捷键提示（按 macOS、Windows、Linux 的写法，也能按动作查出当前绑定）；分隔线（实线、虚线、横竖、带文字） |
| `Progress`、`Skeleton`、`Spinner` | 进度条（含不确定进度），骨架屏，加载转圈 |
| `NumberInput` | 给已有的 `TextInput` 加上减号、加号和上下方向键步进。组件只发出步长，上下界由调用方处理 |
| `DatePicker` | 受控月历：选中日、今天、相邻月份、每周起始日，可自定义星期标题和单元格装饰 |
| `Resizable` | 可拖动的双栏，支持左右和上下排列、最小尺寸 |
| `Navigation`、`PageSnapshot` | [页面转场、交互式返回和绘制回放](#页面转场与交互式返回) |
| `Sheet` | 底部弹出面板，支持拖动、甩动关闭、回弹和可中断的进出场动画 |
| `kit/editor` 的 `Editor` | 多行文本编辑：行号、软换行、语法高亮、输入法、撤销重做、查找替换。文本模型来自 `xlz-star/editing` |
| `Tree`、`Form`、`Command` | 树：懒加载、多选、虚拟滚动；表单：校验规则、提交时定位到第一个错误；命令面板：模糊搜索、分组，见[组件文档一](docs/kit-components-a.md) |
| `Sidebar`、`TitleBar`、`Toolbar`、`StatusBar`、`Breadcrumb`、`Pagination`、`Avatar` | 应用外壳和导航，见[组件文档一](docs/kit-components-a.md) |
| `TimeField`、`TimePicker`、`ColorPicker`、`Rating` | 分段输入时间、取色面板、评分，见[组件文档二](docs/kit-components-b.md) |
| `Stepper`、`DescriptionList`、`HoverCard`、`Carousel` | 步骤条、描述列表、悬停卡片、轮播，见[组件文档二](docs/kit-components-b.md) |
| `Chart`、`PieChart`、`Settings`、`Notification`、`DockArea` | 折线、面积、柱状、饼图和环图；设置页；应用内通知；可拖动和保存布局的停靠面板，见[组件文档三](docs/kit-components-c.md) |

和 gpui-kit 的差别：

- 弹出框和右键菜单碰到窗口边缘时默认翻到另一侧；gpui-kit 只把它平移进窗口，要和它一样时用 `Popover::flip(false)`、`ContextMenu::fit(Snap)`。
- 没有移植 gpui-kit 完整的 Input，用 `@ui.TextInput`。

#### 进阶：接自己的数据、自己组合

上面的组件开箱即用。要接自己的数据、换掉外观或者拼出新的组件时，用下面这些接口。完整的签名见 `kit/pkg.generated.mbti` 和 `kit/editor/pkg.generated.mbti`。除 `NumberInput`、`DatePicker`、`Resizable`、`Sheet` 和 `Editor` 外，每个组件在 `examples/kit_gallery` 里都有用法。

**接自己的数据**。列表、下拉选择、表格这类有内部状态的组件，由一个状态实体加每帧构建的元素组成，数据交给委托：

| 组件 | 状态实体 | 数据从哪来 | 状态实体的 `events()` |
|---|---|---|---|
| `List` | `ListState[D]` | 实现 `ListDelegate`。必须写 `items_count`、`render_item`（返回 `ListRow::new(ListItem::new(id).child(...))`）、`set_selected_index`；分区头尾、搜索（`perform_search`）、确认、取消、加载中、加载更多都有默认实现，按需覆盖 | `ListEvent`：`Select`、`Confirm`、`Cancel` |
| `Select`、`Combobox` | `SelectState[V]`、`ComboboxState[V]` | `SearchableListDelegate[V]`。现成的有 `SearchableVec::new(项).delegate()` 和分组的 `SearchableGroups::new(组).delegate()`；数据放在别处时用 `SearchableListDelegate::new(items_count~, item~, position~)` 接上。每一项是 `SearchableItem::new(值, 标题)`，`with_render` 自定义这一行，`with_matches` 自定义搜索匹配，`disabled` 禁用。换一批数据用 `set_items` | `SelectEvent::Confirm(V?)`；`ComboboxEvent`：`Change`、`Confirm` |
| `DataTable` | `TableState[D]` | 实现 `TableDelegate`。必须写 `columns_count`、`rows_count`、`column`（`Column::new(键, 标题)`，再设宽度、对齐、`sortable`、`fixed_left` 等）、`render_td`；排序、调宽、换位、右键菜单、分组表头、加载更多按需覆盖。数据变了调用 `TableState::refresh` | `TableEvent`：选中行、列、单元格，双击，列宽变化，换位，右键 |

下面的例子用下拉框选产地，表格跟着筛选，点“单价”表头的图标排序：

```moonbit
///|
/// 一行数据。
struct Fruit {
  name : String
  origin : String
  price : Int
}

///|
let fruits : Array[Fruit] = [
  { name: "苹果", origin: "山东", price: 7, },
  { name: "哈密瓜", origin: "新疆", price: 4, },
  { name: "葡萄", origin: "新疆", price: 12, },
  { name: "芒果", origin: "海南", price: 10, },
  { name: "椰子", origin: "海南", price: 8, },
]

///|
/// 表格的委托：有几列几行、每格画什么、怎么排序，都由它决定。
struct FruitTable {
  columns : Array[@kit.Column]
  mut rows : Array[Fruit]
  mut origin : String
  mut sort : @kit.ColumnSort
}

///|
fn FruitTable::new() -> FruitTable {
  {
    columns: [
      @kit.Column::new("name", "名称").width(120.0),
      @kit.Column::new("origin", "产地").width(100.0),
      @kit.Column::new("price", "单价").width(100.0).text_right().sortable(),
    ],
    rows: fruits,
    origin: "全部",
    sort: Default,
  }
}

///|
/// 按产地筛选、按单价排序，重新算出要显示的行。
fn FruitTable::apply(self : FruitTable) -> Unit {
  self.rows = fruits.filter(f => {
    self.origin == "全部" || f.origin == self.origin
  })
  match self.sort {
    Ascending => self.rows.sort_by((a, b) => a.price.compare(b.price))
    Descending => self.rows.sort_by((a, b) => b.price.compare(a.price))
    Default => ()
  }
}

///|
impl @kit.TableDelegate for FruitTable with fn columns_count(self, _) {
  self.columns.length()
}

///|
impl @kit.TableDelegate for FruitTable with fn rows_count(self, _) {
  self.rows.length()
}

///|
impl @kit.TableDelegate for FruitTable with fn column(self, col, _) {
  self.columns[col]
}

///|
impl @kit.TableDelegate for FruitTable with fn render_td(self, row, col, _, _) {
  let fruit = self.rows[row]
  let text = match self.columns[col].key {
    "name" => fruit.name
    "origin" => fruit.origin
    _ => "¥ \{fruit.price}"
  }
  @ui.div().child(text).into_any()
}

///|
/// 点了表头的排序图标：记下排序方向（表头的图标跟着变），把行重新排好。
impl @kit.TableDelegate for FruitTable with fn perform_sort(
  self,
  col,
  sort,
  _,
  _,
) {
  self.columns[col].sort = Some(sort)
  self.sort = sort
  self.apply()
}

///|
/// 上面一个下拉框选产地，下面的表格跟着筛选。
struct Inventory {
  origin : @ui.Entity[@kit.SelectState[String]]
  table : @ui.Entity[@kit.TableState[FruitTable]]
}

///|
fn Inventory::new(
  window : @ui.Window,
  cx : @ui.Context[Inventory],
) -> Inventory {
  let items = @kit.SearchableItem::of_strings([
    "全部", "山东", "新疆", "海南",
  ])
  let origin = cx.new_entity(c => {
    @kit.SelectState::new(
      @kit.SearchableVec::new(items).delegate(),
      Some(@kit.IndexPath::new(0)), // 一开始选中第 0 项
      window,
      c,
    )
  })
  let table = cx.new_entity(c => @kit.TableState::new(FruitTable::new(), c))
  // 选好产地后改委托里的数据，再让表格刷新
  cx.subscribe(origin.read(cx.app()).events(), (this, event, cx) => {
    let Confirm(value) = event
    this.table.update(cx.app(), (state, table_cx) => {
      let delegate = state.delegate()
      delegate.origin = value.unwrap_or("全部")
      delegate.apply()
      state.refresh(table_cx)
    })
    cx.notify()
  })
  |> ignore
  { origin, table, }
}

///|
impl @ui.Render for Inventory with fn render(self, _window, _cx) {
  let theme = @kit.Theme::global()
  @kit.v_flex()
  .size_full()
  .p(16.0)
  .gap(12.0)
  .bg(theme.colors.background)
  .text_color(theme.colors.foreground)
  .text_size(@kit.rem(0.875))
  .child(@kit.Select::new(self.origin).w(160.0))
  .child(
    // 表格在自己里面滚动，要给它确定的高度：这里占满剩下的空间
    @ui.div()
    .flex_1()
    .min_h(0.0)
    .child(@kit.DataTable::new(self.table).stripe(true)),
  )
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  @kit.setup(app)
  let options = @platform.WindowOptions::new(
    title="库存",
    width=480.0,
    height=360.0,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(app.new_entity(cx => Inventory::new(window, cx)))
  })
}
```

- 委托方法拿到的 `cx` 是列表或表格自己的上下文；在外面用 `state.delegate()` 取回委托。委托是结构体，改它的 `mut` 字段就是改表格里的数据，改完调用 `refresh`。
- `DataTable` 在自己里面滚动，必须有确定的高度；行数不够填满时，下面画空白的条纹行。

**静态表格**。`Table` 按内容排，不滚动，也没有委托，用零件拼出来；`TableCell::col_span(n)` 跨列。更底层、没有样式的语义表格根是 `BaseTable`。

```moonbit
///|
/// 按内容排的静态表格：表头、表体、表尾。
fn invoices() -> @ui.AnyElement {
  @kit.Table::new()
  .small()
  .child(
    @kit.TableHeader::new().child(
      @kit.TableRow::new()
      .child(@kit.TableHead::new().child("发票"))
      .child(@kit.TableHead::new().text_right().child("金额")),
    ),
  )
  .child(
    @kit.TableBody::new()
    .child(
      @kit.TableRow::new()
      .child(@kit.TableCell::new().child("INV-001"))
      .child(@kit.TableCell::new().text_right().child("¥ 250.00")),
    )
    .child(
      @kit.TableRow::new()
      .child(@kit.TableCell::new().child("INV-002"))
      .child(@kit.TableCell::new().text_right().child("¥ 150.00")),
    ),
  )
  .child(
    @kit.TableFooter::new().child(
      @kit.TableRow::new()
      .child(@kit.TableCell::new().child("合计"))
      .child(@kit.TableCell::new().text_right().child("¥ 400.00")),
    ),
  )
  .into_any()
}
```

**对话框**。

- `Dialog::new(app).trigger(元素)` 直接放进元素树：它渲染成这个元素，点它才打开（仍然需要根层）。这时 `title`、`child` 设的内容不显示，内容用 `content` 给。
- `open_dialog`、`open_alert_dialog` 返回 `DialogId`。`close_dialog(window)` 关最上面一层，`close_dialog_by_id(window, id)` 关指定的一层（下面埋着的也行），`close_all_dialogs(window)` 全部关掉，`has_active_dialog(window)` 查有没有打开着的。传给它们的 `build` 每帧调用一次，要便宜：输入框实体这类持久的东西在打开前建好。
- `on_ok`、`on_cancel` 返回 `false` 时对话框保持打开，可以等异步操作完成后再关。
- 外观完全自己画时用无样式的 `BaseDialog::new(app)`（警示对话框是 `BaseAlertDialog`）。它只管焦点陷阱、Esc 和回车、点背景关闭和回调顺序，直接放进元素树：`.popup(DialogPopup::new().child(...))` 给弹出内容（默认在窗口中央），`.backdrop(...)` 给背景。开关状态放在 `DialogHandle::new(初始是否打开)` 里，存在视图上跨帧复用：
  - `DialogTrigger::new(元素).handle(handle)` 点击打开；
  - `handle.open(window, app)`、`handle.close(window, app)` 在代码里开关；
  - `on_open_change` 收到开关和原因（`DialogChangeReason`：触发元素、背景、取消、确认、代码调用）。

  `DialogTitle`、`DialogDescription`、`DialogHeader`、`DialogFooter`、`DialogClose` 以及 `AlertDialog` 开头的同名零件是配套的。

**虚拟列表**。`v_virtual_list(容器, handle, 高度数组, (start, end) => 元素数组)` 把容器变成纵向滚动的虚拟列表，每帧只构建看得见的项 [start, end)。`List` 和下拉列表都建在它上面。

- 高度数组交出去以后不要原地修改，高度变了就换一个新数组。容器里只放项，`gap_y` 是项之间的间距。
- `VirtualListHandle::new()` 存在视图上：`offset()`、`max_offset()` 读位置；`scroll_to(偏移)`、`scroll_to_item(下标, Top 或 Center)`、`scroll_to_bottom()` 滚动，下一帧生效。
- `sizing=Infer` 时按内容定高，容器的 `max_h` 照常生效。

**虚拟列表的增删、换位动画**。给 `v_virtual_list` 传 `key`（每一项一个稳定、互不相同的编号）就开了：插入的项淡入，删掉的项在原处淡出，其余的项滑到新位置。虚拟化不变，每帧仍只构建看得见的项。

```moonbit
///|
/// 一条待办。
struct Todo {
  id : Int32
  title : String
}

///|
/// 待办列表：上千条也能增删、换位带动画。
struct Todos {
  todos : Array[Todo]
  mut sizes : Array[Float]
  scroll : @kit.VirtualListHandle
}

///|
impl @ui.Render for Todos with fn render(self, _window, _cx) {
  @kit.v_virtual_list(
    @ui.div().flex_1().min_h(0.0),
    self.scroll,
    self.sizes,
    (start, end) => {
      Array::makei(end - start, i => {
        @ui.div()
        .px(12.0)
        .py(8.0)
        .child(self.todos[start + i].title)
        .into_any()
      })
    },
    key=i => "todo-\{self.todos[i].id}",
  )
}
```

组件库的 `List` 用同一个效果，入口是 `animate_items`：

```moonbit
///|
/// 组件库的列表：每一行给一个稳定编号，增删、换位带动画。
/// 委托 `TaskDelegate` 按 `ListDelegate` 实现，给出每一行的内容。
struct TaskList {
  list : @ui.Entity[@kit.ListState[TaskDelegate]]
  /// 与列表里的行同顺序，每一行的稳定编号
  row_ids : Array[String]
}

///|
impl @ui.Render for TaskList with fn render(self, _window, _cx) {
  @ui.component(@kit.List::new(self.list).animate_items(path => self.row_ids[path.row]))
}
```

- 两个入口：底层 `v_virtual_list` 自己画行，行高和样式都自己定；高层 `List::animate_items` 给组件库的 `List` 用，分区、搜索、加载中都有。
- `v_virtual_list` 的 `key` 接收下标，`List` 的 `key` 接收 `IndexPath`。用它从数据里取稳定的业务 ID，别直接用下标。多个分区的行也要有互不重复的 ID，分区头尾由组件处理。
- 只在视口附近取 ID。跨帧都在构建范围内的项可以从旧位置滑到新位置，远处的项没有保留旧位置。
- 不传 `key` 就没有动画，行为和以前一样。
- `transition` 是出现、消失和移动共用的时长和缓动，默认 250 毫秒；`effect` 按进度给出现、消失中的项加效果，默认只改不透明度；`moving` 给正在滑动的项加效果，幅度离开原位时升到 1，快到时落回 0。
- 纯滚动不播放增删动画。行离开视口和预取范围时释放动画状态。
- 删掉的项在退场期间点不到、读屏也读不到：旧元素即刻卸载，只留下淡出的画面。行高变化、窗口大小变化不算增删。
- 高层入口在列表从空变非空时让新项淡入，删光到空时让旧行退场完再显示空状态。
- 换位时两项会互相穿过，自己没有底色时文字会叠在一起，用 `moving` 给滑动中的项垫一层，和 `animated_list` 一样。

**弹层与提示**。

- `Popup::new(id, 触发元素).content(内容)`：没有外观的锚定弹层，内容画在最上层，不给 `content` 时只有触发元素。开关、外观、动画由调用方管，`anchor`、`offset`、`fit` 定位置。
- 自己做的弹层要登记：打开时 `register_popup(window)`，每帧画出来时 `token.touch()`，关闭时 `token.close()`。组件库的弹层靠这份登记判断按下的位置是不是落在里层的弹层上；不登记的话，点它会把外层的弹出框、菜单关掉。
- 外观：`popover_style(div)` 是弹出框、菜单、下拉列表共用的外观，`popover_shadow`、`raised_shadow`、`toast_shadow` 是几档阴影，`focus_ring(div, radius=...)` 是统一的焦点外观（边框染色，外面再画一圈）。
- `dropdown_popup(id, 面板)` 把面板放到触发框下面并播入场动画，下拉框、组合框都用它；`id` 每次打开都要从头播。`menu_popup` 另外记住第一次定位时选的一侧。
- `context_menu(元素, id, 构造菜单)` 给任意元素加右键菜单，每次打开都重新构造。
- 提示：
  - `with_tooltip(元素, id, 文字, window)` 只有文字。
  - `with_tooltip_content(元素, id, Tooltip, window, placement=..., show_delay=...)` 可以显示动作绑定的快捷键（`Tooltip::new(文字).action(动作)`）、Markdown（`Tooltip::rich`）或任意元素（`Tooltip::element`）。
  - `with_managed_tooltip` 每次显示时才构造内容。
  - 全局延迟用 `TooltipDefaults::new().with_show_delay(毫秒).install(app)` 改，`hide_tooltip(window)` 立刻收起所有提示。
- `ScrollableMask::vertical_wheel(scroll_handle)` 叠在横向滚动的元素上，让普通鼠标的竖向滚轮也能拨动它，应用菜单栏就是这样做的。

**颜色**（写法和主题文件相同）。

- `parse_color` 认 `#rgb` 到 `#rrggbbaa`、Tailwind 色名（可以带 `/不透明度`，如 `neutral-200/60`）、`white`、`black`、`transparent`；`parse_background` 另外认 `linear-gradient(...)`；`parse_theme_color` 取底色的代表色（渐变取起点色标）。
- `hsla(h, s, l, a)`、`to_hsl(color)` 的分量都是 0 到 1；`lighten`、`darken` 把亮度乘以 `1 ± factor`；`blend(below, above)` 把 `above` 叠到 `below` 上；`mix_oklab(a, b, factor)` 同 CSS 的 `color-mix(in oklab, ...)`。
- `highlight_matches(文字, 搜索词)` 把匹配的段落（不分大小写）用主题的高亮色画出来，自定义可搜索列表的行时用得上。

**按键**。`setup` 一次登记所有组件的按键绑定；列表、下拉选择、组合框、表格的绑定也可以单独取出（`list_bindings()`、`select_bindings()`、`combobox_bindings()`、`table_bindings()`，返回 `Array[@ui.KeyBinding]`），用来查看或自己登记。

### 16. 系统能力：读屏、语言、手势、菜单栏和原生视图

这些能力的接口都在 `ui` 包里，同一份代码在各平台上翻译成系统自己的功能：

| | macOS | Windows | Linux | iOS | Android | 鸿蒙 | Web |
|---|---|---|---|---|---|---|---|
| 读屏 | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| 跟随系统语言 | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| 双指捏合 | 触控板 | 无 | 仅 Wayland | ✓ | ✓ | ✓ | ✓ |
| 菜单栏 | 系统菜单栏 | 窗口菜单 | 用 `kit` 的 `AppMenuBar` | 无 | 无 | 无 | 用 `AppMenuBar` |
| 托盘、通知点击回调 | ✓ | ✓ | ✓ | 无 | 无 | 无 | 无 |
| 嵌入原生视图 | ✓ | ✓ | 无 | ✓ | ✓ | ✓ | 无 |

Linux 一列在 WSL 2 的 Arch 上验过（X11 和嵌套的 Weston），GNOME、KDE 没有测；鸿蒙一列只在模拟器上验过。各平台的验收记录见 [macOS](docs/host-macos.md)、[Windows 和 Linux](docs/host-windows-linux.md)、[iOS](docs/host-ios.md)、[Android](docs/host-android.md)、[鸿蒙](docs/host-ohos.md)、[Web](docs/host-web.md)。

**读屏和手势。** 按钮、文字、输入框和 `kit` 组件不用另外声明。自己画的控件用 `a11y_` 开头的方法说明它是什么、叫什么、能做什么：

```moonbit
///|
/// 一张可以双指缩放的照片，读屏里是一个有名字、能调节的元素。
struct Photo {
  mut zoom : Float
}

///|
impl @ui.Render for Photo with fn render(self, _window, cx) {
  @ui.div()
  .id("photo")
  .size(200.0 * self.zoom)
  .bg(@scene.rgb(0x2563EBU))
  .a11y_role(Slider)
  .a11y_label("照片缩放")
  .a11y_range(self.zoom.to_double() * 100.0, min=100.0, max=400.0, step=25.0)
  .a11y_on_increment(
    cx.handler((this, _, cx) => this.set_zoom(this.zoom + 0.25, cx)),
  )
  .a11y_on_decrement(
    cx.handler((this, _, cx) => this.set_zoom(this.zoom - 0.25, cx)),
  )
  .on_pinch(
    cx.listener((this, event : @ui.PinchEvent, _, cx) => {
      if event is Update(step~, ..) {
        this.set_zoom(this.zoom * step, cx)
      }
    }),
  )
  .into_any()
}

///|
fn Photo::set_zoom(
  self : Photo,
  zoom : Float,
  cx : @ui.Context[Photo],
) -> Unit {
  self.zoom = zoom.clamp(min=1.0, max=4.0)
  cx.notify()
}
```

测试里可以像读屏用户那样操作它：

```moonbit
///|
test "照片可以用读屏和双指放大" {
  @testing.run(t => {
    let photo = t.mount(_ => Photo::{ zoom: 1.0 })
    let slider = @testing.by_role(Slider, name="照片缩放")
    t.semantic_increment(slider)
    assert_eq(t.semantic(slider).node.numeric_value(), Some(125.0))
    t.pinch(@testing.by_id("photo"), from=80.0, to=160.0)
    assert_true(t.read(photo).zoom > 2.0)
    t.expect_accessible() // 能操作的元素都有名字
  })
}
```

全部声明、角色对照和组件接入步骤见[无障碍](docs/accessibility.md)。旋转、双指平移、双指轻点和让普通文字可选择（`@ui.text("...").selectable()`）见[触摸和原生视图](docs/touch-and-platform-views.md)。

**语言。** 应用声明支持哪些语言，框架按系统偏好选一个，`kit` 组件的文字和布局方向跟着变：

```moonbit
///|
fn languages(app : @ui.App) -> Unit {
  app.set_supported_locales([@i18n.Locale::of("zh"), @i18n.Locale::of("en")])
  app.set_locale(@i18n.Locale::of("zh")) // 用户在设置里选；reset_locale 重新跟随系统
}
```

应用自己的文案写在 ARB 文件里，`mb gen-l10n` 生成带类型的方法，`mb run --watch` 时改了自动重新生成。写法和格式化接口见[国际化](docs/i18n.md)。

**菜单栏和托盘。** 菜单项触发动作，和按键绑定、`on_action` 走同一条路径，快捷键取自绑定，焦点处没有人处理这个动作时菜单项自动变灰：

```moonbit
///|
let new_file : @ui.Action = @ui.action("file::new")

///|
/// 在打开窗口前调用一次。
fn setup_shell(app : @ui.App) -> Unit {
  app.bind_keys([@ui.KeyBinding::new("cmd-n", new_file)])
  app.set_menu_bar([
    @ui.MenuItem::app_menu(),
    @ui.MenuItem::menu("文件", [
      @ui.MenuItem::item("新建", action=new_file), // 快捷键取自上面的绑定
    ]),
    @ui.MenuItem::edit_menu(title="编辑"),
    @ui.MenuItem::window_menu(title="窗口"),
  ])
  app.set_tray(
    @ui.Tray::new(Text("月"), tooltip="我的应用", menu=[
      @ui.MenuItem::item("新建", action=new_file),
      @ui.MenuItem::separator(),
      @ui.MenuItem::standard(Quit),
    ]),
  )
}
```

自绘标题栏用 `WindowOptions::new(titlebar=Custom)` 加 `kit.TitleBar`。带点击回调的通知用 `app.post_notification(@ui.Notification::new(标题, 正文, on_click=app => ...))`。完整例子是 `examples/macos_host` 和 `examples/desktop_host`。

**原生视图。** `platform_view` 在界面里留出一块位置，系统的 WebView、地图、播放器盖在上面，跟着滚动、裁剪圆角，弹层会正确地盖住它：

```moonbit
///|
fn help_page() -> @ui.Div {
  @ui.platform_view("webview", "help", params={ "url": "https://example.com" })
  .w_full()
  .h(320.0)
  .rounded(12.0)
}
```

`"webview"` 是种类，由应用在原生一侧登记工厂，框架不预先登记任何视图。`examples/macos_host`、`examples/ios_embed`、`examples/android_embed`、`examples/ohos_embed` 各登记了一个 WebView，可以照抄。

要显示网页，用现成的插件 `xlz-star/moonbow_webview`：支持 iOS、macOS、Android、鸿蒙和 Windows，带跳转拦截、脚本调用、消息通道和 Cookie。

## HTTP 请求

`http` 的设计和 Dart 的 `package:http` 一样：
- `Client` 负责各端一致的规则：校验请求、补默认 User-Agent、限制正文大小和总时长、在主线程交付结果。
- 收发交给可替换的 `Transport`，各平台用系统自带的网络栈。
- 框架不缓存，不保存 Cookie 和凭据，也不记录 URL、请求头或正文。Cookie 由调用方自己管理。

```moonbit
// moon.pkg 里导入 "xlz-star/moonbow/http" 和 "xlz-star/moonbow/http/system" @http_system
let client = @http_system.client(app) // 一般整个应用共用一个，持有连接池
let task = client.send(
  @http.Request::new(
    "https://example.com/api/items",
    verb="PATCH",
    headers=[("Content-Type", "application/json"), ("Cookie", session)],
    body=@utf8.encode("{\"done\":true}"),
    timeout_ms=12000, // 默认 12 秒，连接、发送、收完正文的总时长
    max_bytes=1048576, // 默认 16 MiB，超出时中止，结果是 TooLarge
  ),
  result => match result {
    Ok(response) => {
      // 非 2xx 也是 Ok；同名头逐条保留
      let cookies = response.header_values("set-cookie")
      ...
    }
    Err(Timeout) => ...
    Err(_) => ...
  },
)
task.cancel() // 中止传输，之后不再回调
client.close() // 进行中的请求得到 Canceled
```

**统一的规则**

| 项目 | 规则 |
|---|---|
| URL | 只接受 `http`、`https`，不能带用户信息（`user@host`）。只能是可见 ASCII，其他字符先做百分号编码；`#` 之后的部分不发送 |
| 方法 | `GET`、`POST`、`PUT`、`PATCH`、`DELETE`、`HEAD`。`GET`、`HEAD` 不能带正文，`DELETE` 可以；`POST`、`PUT`、`PATCH` 正文为空时发送 0 字节正文 |
| 请求头 | 名字必须是 RFC 9110 的 token，值只能是可见 ASCII、空格和制表符。不能设置 `Host`、`Content-Length`、`Transfer-Encoding`、`Connection`、`Keep-Alive`、`Upgrade`、`TE`、`Trailer`、`Expect`、`Accept-Encoding` 和 `Proxy-*`。不合法的请求不会发出，结果是 `InvalidRequest` |
| User-Agent | 调用方没有设置时补 `<应用名>/<版本> (<系统> <版本>)`，只含可见 ASCII，不会用平台网络栈的默认值（`okhttp/x.y`、`Dalvik`、`CFNetwork`） |
| 压缩 | 一律请求不压缩的正文（`Accept-Encoding: identity`），`max_bytes` 按实际收到的字节计数 |
| 重定向 | 默认不跟随，直接返回 3xx 响应本身；`follow_redirects=true` 时跟随 |
| 错误 | `Timeout` 超时，`Tls` 证书或握手失败，`Unavailable` 域名解析、连接失败或连接中断，`TooLarge` 正文过大，`Canceled` 被取消或客户端已关闭 |

**各平台的实现**

| 平台 | 包 | 网络栈 | 说明 |
|---|---|---|---|
| macOS、iOS | `http/cupertino` | NSURLSession（临时会话） | 系统会把同名响应头合并：`Set-Cookie` 拆回逐条，其他头按名字排序 |
| Android | `http/okhttp` | OkHttp 4.12，C 经由 JNI 调用 | 见下文 |
| 鸿蒙 | `http/rcp` | HMS Remote Communication Kit 的 C 接口（API 13 起） | C 接口取不到版本号，默认 User-Agent 里的版本是 `0`。在模拟器上测过 GET 和图片下载，上传、取消和证书错误还没有在设备上测过 |
| Windows | `http/winhttp` | WinHTTP | 使用系统的证书和代理设置 |
| Linux | `http/curl` | 运行时加载的 libcurl（`libcurl.so.4`） | 不在链接时依赖 libcurl，没有安装时请求都得到 `Unavailable` |
| 浏览器 | `http/browser` | `fetch` | 见下文 |

`@http_system.client(app)` 按平台选一个实现。桌面的命令行程序没有应用信息，默认 User-Agent 用可执行文件名，版本是 `0`。

**浏览器的差别**

- 受跨域规则限制：访问别的源时，对方要用 `Access-Control-Allow-*` 响应头允许。
- 不跟随重定向时读不到 3xx 响应，结果是 `Unavailable`，控制台里有说明。接口会重定向时设 `follow_redirects=true`。
- 连不上、证书错误和跨域被拒绝都是 `Unavailable`，浏览器不告诉网页原因，要看开发者工具。
- 不补默认 User-Agent。`Cookie`、`Origin`、`Referer` 等由浏览器管理的请求头设了也不会发送，响应里看不到 `Set-Cookie`。
- 压缩由浏览器协商和解开，`max_bytes` 按解开后的字节计数。
- 默认不带浏览器保存的 Cookie，和其他平台一致。登录状态放在 Cookie 里的网站用 `@browser.client(app, credentials=SameOrigin)`，跨域也要带时用 `Include`。

**网络权限和原生依赖**

- Android 收集到 `http/okhttp` 时自动合并 `android.permission.INTERNET`。访问明文 `http://` 还需由应用配置网络安全策略。
- 鸿蒙的 `http/rcp` 需要 HMS SDK 和 `ohos.permission.INTERNET`，新模板已有此权限。旧工程在 `module.json5` 的 `requestPermissions` 里声明。
- `mb build apk` 和 `mb build appbundle` 通过 Gradle 的 `:moonbow` 库引入 OkHttp 和混淆规则。单独调用 `scripts/android.sh lib` 只生成原生库，自建 Gradle 工程需自行添加依赖和[混淆规则](http/okhttp/proguard-rules.pro)。
- `scripts/android.sh apk` 和 `run` 按[插件清单](http/okhttp/moonbow-plugin.json)下载并校验 OkHttp 4.12.0、Okio 3.6.0 和 Kotlin 标准库 1.9.10 的 SHA-256，再编进 dex。
- `@okhttp.available()` 可以检查 OkHttp 是否可用。找不到时请求都得到 `Unavailable`，logcat 里有一条 `Moonbow` 错误。

**测试**
- `@http.Client::mock(app, handler)` 不联网，由 `handler` 根据校验过的请求给出结果，校验、正文上限和时限与真实客户端相同。
- 也可以实现 `@http.Transport` 换成别的网络栈。
- [examples/http_check](https://github.com/xlz-star/moonbow/tree/main/examples/http_check) 逐项检查各端行为是否一致，浏览器做不到的几项不检查，配合 [tools/http_check/server.ts](https://github.com/xlz-star/moonbow/blob/main/tools/http_check/server.ts) 使用：

```bash
deno run --allow-net tools/http_check/server.ts 8787 &
moon run examples/http_check/cli --target native
adb reverse tcp:8787 tcp:8787 && scripts/android.sh run examples/android_http_check   # 清单要允许 INTERNET 和明文 http
scripts/ios.sh run examples/ios_http_check
scripts/web.sh serve examples/web_http_check
```

**已验证的范围**（0.6.4）：上面的 22 项检查在 macOS、iOS 模拟器、Android 模拟器（独立 APK，以及 Gradle 集成的 debug 包和开启 R8 的 release 包）、Windows 11（MSVC、WinHTTP）、Linux（WSL2 上的 Arch，系统 libcurl）全部通过。鸿蒙只做了交叉编译和链接检查，没有在设备上运行。浏览器的 19 项在 Chrome 159 和 WebKit 27.2 上全部通过（0.11.2）。

## Android 原生互操作

Android 和 iOS 的 MoonBit 入口分别是 `@android` 和 `@ios`，共用同一套通道类型和二进制协议。绘制、触摸、键盘和光标同步直接调用 JNI。只有业务主动发送的消息才经过通道编码。

### 调用 Java 或 Kotlin

在[独立应用](#在自己的应用中使用)里，复制框架的 [AndroidManifest.xml](android/host/AndroidManifest.xml) 到 `android/app/src/main/AndroidManifest.xml`，给 `<application>` 加上 `android:name="demo.DeviceApp"`。新建 `android/app/src/main/java/demo/DeviceApp.java`。

```java
package demo;

import android.app.Application;
import android.os.Build;
import dev.gpui.GPUIMessenger;
import java.util.concurrent.CompletableFuture;

public final class DeviceApp extends Application {
    @Override public void onCreate() {
        super.onCreate();
        GPUIMessenger bus = GPUIMessenger.shared();
        bus.setMethodHandler("system", (method, arguments) -> {
            if (!method.equals("version")) {
                throw new GPUIMessenger.ChannelError("not_implemented", method);
            }
            return CompletableFuture.completedFuture(Build.VERSION.RELEASE);
        });
    }
}
```

在 MoonBit 入口包里定义以下函数，在 `@android.run` 的初始化回调中调用 `read_version()`。

```moonbit
///|
fn read_version() -> Unit {
  @android.MethodChannel("system").invoke("version", result => {
    match result {
      Ok(String(version)) => println("Android \{version}")
      Err(error) => println(error.code)
      _ => println("系统版本格式有误")
    }
  }) |> ignore
}
```

`scripts/android.sh run` 会同时编译上述 Java 目录和框架宿主。脚本只处理 Java 17 和无需额外资源的 Manifest。使用 Kotlin、AndroidX 或自定义资源时，按[接入说明](#在自己的应用中使用)在 Android Studio 工程中引入 `libmoonbow.so` 和宿主源码，用 Gradle 构建。开启 R8 时保留两个 JNI 类及其成员，规则为 `-keep class dev.gpui.GPUIActivity { *; }` 和 `-keep class dev.gpui.GPUIMessenger { *; }`。

| MoonBit 调用 | Java / Kotlin 对应接口 | 生命周期 |
|---|---|---|
| `MethodChannel::invoke` | `setMethodHandler` | 一次异步结果，`ChannelError` 保留错误码 |
| `MessageChannel::send`、`set_handler` | `setMessageHandler`、`send` | 双向结构化消息 |
| `send_binary`、`set_binary_handler` | `setBinaryHandler`、`sendBinary` | 双向原始字节，跨 JNI 时复制 |
| `EventChannel::listen` | `setStreamHandler` | 用 `sink.emit` 发布，`end` 或 `error` 结束。监听函数返回解除监听的 `Runnable` |

在主线程注册处理器，传 `null` 注销。处理器在主线程调用，耗时操作交给后台线程，返回 `CompletableFuture`。回复和事件回到主线程交付。`ChannelTask::cancel()` 丢弃迟到的结果。应用失活时释放正在监听的事件源，恢复后重新订阅。消息入口与进程同寿命，避免长期持有 Activity。

`Value` 支持 `null`、布尔、64 位整数、双精度浮点、字符串、字节、列表和字符串键的映射。Java 收到的数字为 `Long` 和 `Double`，字节为 `byte[]`。提交给异步接口的容器和字节数组在交付前应保持不变。

### 直接调用 NDK 和共享原生内存

在入口包的 `moon.pkg` 加上 `options("native-stub": ["device.c"])`，在同目录创建 `device.c`。例如直接读取设备的内存页大小，并将一段只读数据交给 MoonBit。

```c
#include <unistd.h>
#include <stdlib.h>
#include "GPUIBufferMoonBit.h"

int32_t device_page_size(void) { return (int32_t)sysconf(_SC_PAGESIZE); }

gpui_buffer_object_t device_bytes(void) {
    static const char data[] = "Android";
    GPUIBuffer *buffer = gpui_buffer_create_external(data, sizeof(data) - 1, NULL, NULL);
    if (!buffer) abort();
    return gpui_buffer_wrap(buffer);
}
```

```moonbit
///|
extern "C" fn page_size() -> Int32 = "device_page_size"

///|
extern "C" fn device_bytes() -> @android.Buffer = "device_bytes"
```

`page_size()` 同步执行。`device_bytes().slice(0L, 3L)` 共享底层数据，`to_bytes()` 才复制内容。本例的数据具有静态生命周期。接管动态分配的内存时要提供释放回调，引用和线程规则见 [Native Buffer](#native-buffer)。NDK 编译脚本已加入 [C 头文件](ios/buffer/GPUIBufferMoonBit.h)的搜索路径。

## 鸿蒙原生互操作

鸿蒙、Android 和 iOS 使用同一套 `@channel` 协议。绘制、触摸、IME 和快捷键直接进入宿主回调。业务代码可导入 `xlz-star/moonbow/channel`，也可使用 `@ohos` 转出的同名类型。

### 调用 ArkTS 系统能力

[默认服务](templates/ohos/entry/src/main/ets/Services.ets)注册了 `system` 通道的 `version` 方法。应用可在自己的 MoonBit 模块中提供 `ohos/Services.ets` 替换它。脚本将文件放到 `entry/src/main/ets/`，在页面创建前调用 `registerServices`。

```ts
import { deviceInfo } from '@kit.BasicServicesKit'
import { ChannelError, GPUIMessenger } from './gpui/GPUIMessenger'
import { ChannelValue } from './gpui/GPUICodec'

export function registerServices(bus: GPUIMessenger): void {
  bus.setMethodHandler('system', async (method: string, value: ChannelValue): Promise<ChannelValue> => {
    if (method === 'version') return deviceInfo.osFullName
    throw new ChannelError('not_implemented', method)
  })
}
```

在 `@ohos.run` 的初始化回调或界面事件中发起调用。需要取消时保留返回的 `ChannelTask` 并调用 `cancel()`。

```moonbit
@ohos.MethodChannel("system").invoke("version", result => {
  match result {
    Ok(String(version)) => println(version)
    Ok(_) => println("系统版本类型不符")
    Err(error) => println(error.message)
  }
}) |> ignore
```

`bigint` 对应 `Int64`，`number` 对应 `Double`。其余值包括 `null`、布尔值、字符串、`Uint8Array`、数组和字符串键的 `Map`。[GPUIMessenger](ohos/host/GPUIMessenger.ets) 的 `setMessageHandler`、`setBinaryHandler` 分别处理结构化值和字节。ArkTS 可用 `send`、`sendBinary` 主动调用 MoonBit 注册的处理器。`setStreamHandler` 对应 `EventChannel.listen`，处理器返回停止操作。退到后台停止生产，回前台恢复尚未取消的订阅。异步处理器可通过第三个参数 `Cancellation.onCancel` 停止底层工作。

### 直接调用 C 和共享缓冲区

入口包的 `native-stub` 可以直接链接鸿蒙 NDK。沿用[直接调用 NDK 和共享原生内存](#直接调用-ndk-和共享原生内存)的 C 接口，把 MoonBit 返回类型改成 `@ohos.Buffer`。`GPUIBufferMoonBit.h` 已加入搜索路径。只读切片共享内存，交给工作线程前用 `gpui_buffer_unwrap_retain` 保留原生引用，用完调用 `gpui_buffer_release`。ArkTS 的 `Uint8Array` 消息跨运行时复制，吞吐量测试见[移动端性能测评](#移动端性能测评)。

### 输入与剪贴板

鸿蒙触屏单指按住 500 毫秒会在按下位置触发一次右键按下和松开。可用 `.on_mouse_down(Right, ...)` 或 `@kit.context_menu` 打开自绘菜单，抬手不会再点击菜单项。移动超过 8 vp 时改为滚动。取消触摸、增加触点、切到后台或按下停止惯性滚动时不会触发长按。自管工程需要同时更新 ArkTS 宿主和 `libmoonbow.so`。

自绘输入框通过 IME Kit 处理中文预编辑、选区和光标位置。[鸿蒙待办示例](https://github.com/xlz-star/moonbow/blob/main/examples/ohos_todo/main.mbt)在输入框旁提供“粘贴”入口。点开后，用户再点一次系统 `PasteButton`，宿主在授权成功的点击回调内读取文本。此路径不需要 `ohos.permission.READ_PASTEBOARD`，也不会发起常驻读取授权申请。

```moonbit
// 在菜单点击回调中传入原输入框实体。默认替换预编辑区或选区，可单独撤销。
@ohos.request_paste(window, input) |> ignore
```

需要先过滤内容时，传 `on_text=text => { ... }` 接管原文，框架不会自动插入。输入框可以尚未聚焦，但必须仍在窗口里。拒绝、取消、内容为空或等待期间焦点、选区、文本发生变化时都不会插入或调用 `on_text`。页面退出时可对返回的 `Some(task)` 调用 `task.cancel()`。自管 DevEco 工程需同步更新 `ohos/host/` 下全部 `.ets` 文件。

`app.read_clipboard()` 和原有快捷键走直接读取路径。模板为这条路径声明了 `ohos.permission.READ_PASTEBOARD`，跨应用直接读取受[华为权限说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-Guides/get-pastedata-permission-guidelines)限制。仅需用户主动粘贴的自管工程可使用系统按钮，保持原有权限清单。

## iOS 原生互操作

在[生成的 Xcode 工程](#swift-宿主与-xcode-工程)里，MoonBit 负责视图和应用状态，Swift 负责 UIKit、系统 API 和第三方 SDK。平台通道和 Direct FFI 决定**怎样调用**原生代码。Native Buffer 决定**怎样共享数据**，可以作为 Direct FFI 的参数或返回值。

| 需求 | 选择 | 调用和内存开销 |
|---|---|---|
| 请求权限、调起分享面板、订阅设备方向 | [Platform Channel](#platform-channel) | 异步回调或事件流。结构化消息要编解码，原始字节跨异步边界也要复制 |
| 高频调用耗时很短的函数，如读取一个数值、执行小段计算 | [Direct FFI](#direct-ffi) | 同步调用 C ABI，基础类型直接传值。调用线程会等到函数返回 |
| 让多个使用者读取同一份图片、文件映射或解码结果 | [Native Buffer](#native-buffer) | 通过 FFI 传只读句柄，切片共享存储。最后一份引用释放时才回收底层资源 |

例如，图片选择器可以通过平台通道报告完成或取消。若图片已由原生端持有，应用可让完成消息只携带资源 ID，再通过 FFI 按 ID 取得 `@ios.Buffer`。资源 ID 与缓冲区的对应关系由应用管理。`@ios.Value` 里的 `Bytes` 会传输字节内容，不能直接装入原生句柄。

**绘制和输入独立于业务通道。** UIKit 直接把触摸、滚动和文本编辑交给 MoonBit。窗口需要重绘时，`window.render_root` 生成场景，再由 Metal 绘制。普通帧不会逐个把控件发给 Swift。业务回调在主线程更新实体并调用 `cx.notify()`，由下一帧显示结果。各条路径的实测见[移动端性能测评](#移动端性能测评)。

### Platform Channel

下面给生成的应用增加一个读取系统版本的接口。在 `ios/Runner/Native.swift` 的 `registerNativeServices` 函数内注册方法。通道名 `system` 和方法名 `version` 需要与 MoonBit 一致。

```swift
messenger.setMethodHandler("system") { method, _ in
    guard method == "version" else { throw GPUIChannelError("not_implemented", method) }
    return .string(UIDevice.current.systemVersion)
}
```

把下面的函数放进 `main/main.mbt`，在 `DeviceInfo::new` 中调用 `request_version() |> ignore` 就能在控制台看到结果。若要在页面退出时取消请求，保存返回的 `ChannelTask` 并调用 `cancel()`。

```moonbit
///|
fn request_version() -> @ios.ChannelTask {
  @ios.MethodChannel("system").invoke("version", result => {
    match result {
      Ok(String(version)) => println(version)
      Err(error) => println(error.code)
      _ => println("版本格式有误")
    }
  })
}
```

Swift 处理函数在 `@MainActor` 上运行，支持 `await`。耗时计算应放在工作线程。取消后 MoonBit 丢弃迟到的结果，Swift 任务协作式取消。已经启动的系统操作需要由服务自行处理。更新视图时可仿照[模板中的 `DeviceInfo::new`](scripts/ios-template/main/main.mbt.in)，先用弱引用确认实体仍在，再调用 `update` 和 `cx.notify()`。

| 用途 | MoonBit | Swift |
|---|---|---|
| 请求和异步响应 | `MethodChannel.invoke` | `setMethodHandler` |
| 结构化双向消息 | `MessageChannel.send`、`set_handler` | `setMessageHandler`、`send` |
| 原始字节消息 | `send_binary`、`set_binary_handler` | `setBinaryHandler`、`sendBinary` |
| 持续事件 | `EventChannel.listen` | `setStreamHandler` |

结构化消息用二进制编码，支持空值、布尔、64 位有符号整数、双精度浮点、字符串、字节、列表和字符串键字典。`MessageChannel` 与原始字节消息共享同一组消息名。Swift 主动发消息前，先启动引擎并在 MoonBit 侧登记处理函数。处理函数同步产生回复，传 `None` 注销。错误通过 `code` 和 `message` 传递，未注册的通道返回 `not_implemented`，未连接 Swift 宿主时返回 `unavailable`。

页面失活时，Swift 停止事件源。重新激活时，仍有效的订阅会按原参数重建。[方向监听示例](scripts/ios-template/ios/Runner/Native.swift) 用 `onTermination` 移除观察者，在订阅开始时发送当前方向。`GPUIEvents.latest` 只保留排队中的最新值。要批量发送可使用 `.list`，按消费速度取值可使用 `GPUIEvents(unfolding:)`。

### Direct FFI

MoonBit 可以按符号名直接调用链接到 Runner 的 C 函数，也可以调用 Swift 导出的 C ABI 函数。下面是[基准工程](https://github.com/xlz-star/moonbow/tree/main/tools/ios_bench)里的两个整数运算。两端都使用有符号 32 位整数。

在 `main/direct.mbt` 中声明外部符号。

```moonbit
///|
extern "C" fn increment_c(value : Int32) -> Int32 = "bench_c_increment"

///|
extern "C" fn increment_swift(value : Int32) -> Int32 = "bench_swift_increment"
```

在 `ios/Runner/Direct.c` 中实现第一个符号。

```c
#include <stdint.h>

int32_t bench_c_increment(int32_t value) {
    return value + 1;
}
```

在 `ios/Runner/Native.swift` 的文件顶层导出第二个符号。

```swift
@_cdecl("bench_swift_increment")
public func benchSwiftIncrement(_ value: Int32) -> Int32 { value &+ 1 }
```

在 `DeviceInfo::new` 中调用 `println(increment_swift(increment_c(40)))` 会输出 `42`。两个函数都在调用线程同步执行，省去消息编码、方法查找和异步调度。实际应用可参考模板里读取系统页大小的 [`page_size()`](scripts/ios-template/main/direct.mbt.in)。若函数可能等待网络、磁盘或用户操作，使用异步接口，避免阻塞界面。

### Native Buffer

模板中的 [`app_machine`](scripts/ios-template/ios/Runner/Direct.c) 展示了如何让 MoonBit 只看到一段原生内存，同时保留整块分配的所有权。以下 C 函数和 `machine()` 声明已在生成的应用中，无需重复添加。

```c
#include "buffer/GPUIBufferMoonBit.h"
#include <stdlib.h>
#include <string.h>
#include <sys/utsname.h>

static void release_info(void *context, const void *bytes, size_t length) {
    free(context);
}

gpui_buffer_object_t app_machine(void) {
    struct utsname *info = malloc(sizeof(*info));
    if (!info) abort();
    size_t size = uname(info) == 0 ? strlen(info->machine) : 0;
    GPUIBuffer *buffer = gpui_buffer_create_external(info->machine, size, release_info, info);
    if (!buffer) abort();
    return gpui_buffer_wrap(buffer);
}
```

`info->machine` 是只读字节的起点，`info` 是释放时交还给 `free` 的原始地址。`gpui_buffer_create_external` 接管这块内存，创建失败也会调用释放回调。`gpui_buffer_wrap` 再把一份原生引用交给 MoonBit，C 端不要重复释放。

下面在 `main/direct.mbt` 中增加 `machine_prefix()`。它先取前三个字节的共享视图，最后只复制这三个字节。系统查询失败时模板返回空缓冲区，长度不足时 `slice` 返回 `None`。

```moonbit
///|
extern "C" fn machine() -> @ios.Buffer = "app_machine"

///|
fn machine_prefix() -> Bytes? {
  guard machine().slice(0L, 3L) is Some(prefix) else { return None }
  prefix.to_bytes()
}
```

- **共享与复制**。`length()` 和 `slice(offset, length)` 不复制内容，偏移和长度用 `Int64` 表示。切片会保留原存储。`Buffer::from_bytes` 复制输入，`read_bytes` 复制指定范围，`to_bytes` 复制全部内容。超出 `Bytes` 长度上限时 `to_bytes` 返回 `None`。
- **同步借用**。在 MoonBit 的 `extern "C"` 声明前写 `#borrow(source)`，C 函数在调用期间用 `gpui_buffer_unwrap(source)` 读取原生指针。不要释放或保存这个借来的指针。可对照[基准中的 `bench_length`](https://github.com/xlz-star/moonbow/blob/main/tools/ios_bench/ios/Runner/Direct.c)。
- **跨线程持有**。在 MoonBit 所在线程调用 `gpui_buffer_unwrap_retain` 取得独立的 `GPUIBuffer *` 引用。工作线程只使用原生指针，完成后调用 `gpui_buffer_release`，或把这份引用交给 Swift 的 [`GPUINativeBuffer(adopting:)`](ios/swift/Buffer.swift) 管理。最后一份引用可能在任意线程释放，释放回调必须线程安全，不能访问 MoonBit 对象。

## 性能优化

### 按需重绘与视图缓存

改变实体状态后，对该实体调用 `cx.notify()`。例如侧栏不动、编辑区持续输入时，可以把侧栏放进 `cached_view`。框架会记录它的绘制指令和鼠标命中区域。只要视图及其依赖没有变化，位置、裁剪、缩放和继承的文字样式等条件也保持一致，下一帧就能重放记录，跳过这棵子树的 `render`、布局和绘制。

频繁更新的动画适合放在缓存子树外。图片解码和子进程读取可以交给后台线程，数据就绪后再通知相关视图。

### 跨帧复用布局树

视图重画时会生成新的元素树，窗口保留上次的布局树。节点顺序、父子关系和键都没变时，框架直接沿用原来的对应关系。结构变化时，有 `id` 的节点按编号路径匹配，其余节点按同一父节点下的相对顺序匹配。给可排序的行指定稳定的 `id`，可以让布局缓存跟着行移动。

布局样式、子节点或文字测量条件变化时，框架让该节点和祖先的缓存失效。重新布局时，约束仍然相同的子树可以沿用已有尺寸和相对位置。例如鼠标悬停只改变背景色时，整棵树都可以沿用上次的布局结果。

### 文字测量与字形缓存

横向 Flexbox 容器里只有一个普通文字子项时，如果尺寸和对齐条件允许，布局引擎可以直接用文字的固有尺寸定位。列宽变化时，测量和预绘制共用同一套折行判断。已有排版仍然适用时直接复用，需要重新折行或计算省略号位置时再按新宽度排版。

排版结果记录字形及其位置。绘制时，框架从纹理图集取出已光栅化的字形。相同字形在不同子像素位置需要重新光栅化时，还能复用字体轮廓。

### 虚拟列表与滚动

等高行用 `uniform_list`，行高随内容变化时用 `list`。两者都按可视范围构建行。`list` 在同一帧内测量可见行并确定位置，用顶端行号和行内偏移记录滚动位置。上方的消息折叠或展开时，正在阅读的内容可以留在原处。

自定义滚动或拖动时，把位置偏移留到 `prepaint` 阶段，用 `prepaint_at` 放置已排好版的子树。这样，移动内容时无需逐帧修改 `top`、`left` 或 `margin` 等布局样式。

### 图元合批与纹理上传

矢量路径由 GPU 画。CPU 把轮廓拆成线段，按 16 像素的方格分好，着色器再算每个像素被盖住的面积，不占图集。分好的方格按路径内容、样式和缩放缓存，只换位置或颜色时不用重算，不再显示后清掉。某一格里线段太密时，这条路径改由 CPU 画成遮罩。

遮罩和较大的 SVG 放在单独的图集页里，不再显示就整页清空重用，图集不会一直变大。放不进一页的切成小块，全透明的块不占空间。

场景先剔除不透明度为零或完全落在裁剪区域外的图元，再按绘制顺序合并相邻、可以一起绘制的图元。圆角矩形和阴影由着色器计算覆盖率。Metal 和 D3D11 后端复用实例数据缓冲区，按页跟踪字形图集的版本，只上传新增或变化的页。Windows 在构建时预编译着色器，macOS 通过 Metal 图层直接显示窗口内容。

### 在应用中测量

用 `--release` 运行[基准示例](#示例)。设置环境变量 `GPUI_MBT_TRACE_LATENCY=1` 后，程序会每 30 次输入报告从输入到生成绘制指令、到 `present` 返回的延迟。屏幕合成和刷新还需要额外时间。

## 包一览

| 包 | 内容 |
|---|---|
| `ui` | `App`、实体、上下文和效果队列；元素（`div`、`text`、`styled_text`、`svg`、`canvas`、`img`、`view`、`component`、`deferred`、`cached_view`、`motion_reveal`、`platform_view`）；样式（含渐变背景、横向滚动、文字对齐和不折行）和变换、组悬停、动画（过渡、弹簧、关键帧、进出场、尺寸、列表增删、共享元素、减少动态效果）、虚拟列表、定时器；输入事件、多指手势、带类型的拖放、焦点（含 `:focus-visible`、焦点事件、焦点陷阱）、按 id 跨帧保存的状态、动作和按键绑定（上下文谓词、多键序列、来源优先级、`NoAction`、`unbind`、向外传递）；弹层定位 `Positioner`；读屏语义和公告；界面语言、全局布局方向和逻辑样式；系统外观；菜单栏、托盘和通知的数据模型；`TextInput`；`Window` |
| `kit` | 组件库：gpui-kit 的主题（配色令牌、浅色和深色、跟随系统）和组件，见[教程第 15 节](#15-组件库kit) |
| `kit/editor` | 纯文本和代码编辑器，共用文本、选区、输入法、撤销和查找替换逻辑 |
| `i18n` | 语言区域和匹配、复数规则，数字、日期、相对时间和列表的格式化，不依赖界面，见[国际化](docs/i18n.md) |
| `scene` | 几何、颜色、仿射变换、图元（矩形、阴影、背景模糊、单色和彩色精灵、图片）、按绘制顺序合批、字形图集和图片登记 |
| `text` | 字体加载、塑形、富文本、折行、排版缓存、光标和偏移的换算、区间范围、下划线和删除线、字形光栅化 |
| `markdown` | 可追加的 Markdown 文档（用 `moonbitstack/moonmd` 解析），渲染成元素树 |
| `highlight` | 121 种语言的语法高亮（用 `bobzhang/codemirror-lang`），语言识别、深浅两套配色、惰性的 `Highlighter` |
| `icons` | Lucide 图标子集，以 SVG 字符串内嵌 |
| `vector` | 路径构造器，把路径的轮廓按方格分好交给 GPU 画，把 SVG 光栅化进图集，两者都有缓存（用 `moon_zeno`、`Milky2018/svg`） |
| `image` | 用 Wuffs 解码 PNG、JPEG、GIF、BMP、WebP，生成预乘 alpha 的 RGBA 和多级纹理，可以作为后台任务运行 |
| `background` | C 线程池和消息流，结果在主线程交付 |
| `process` | 子进程：后台写标准输入，按行读标准输出和标准错误 |
| `worker` | 在后台执行自己的 MoonBit 代码：按名字登记处理函数，进度、取消、多个工作端，支持桌面、手机和浏览器，见[后台计算](docs/worker.md) |
| `gpu` | macOS 窗口使用 `MetalRenderer`，`Renderer` 在 Windows 使用 D3D11，其他平台使用 wgpu。`render_offscreen` 使用 wgpu。各后端共用图元编码、合批顺序和着色器源码 |
| `platform` | AppKit 和 SDL3 事件循环，多窗口、输入和输入法、候选窗定位、系统剪贴板、文件选择、读屏、菜单栏、托盘、通知、自绘标题栏、原生视图、按需重绘 |
| `ios` | UIKit 场景、Metal 窗口、触控、系统键盘与输入法、安全区和键盘避让、[平台通道与原生缓冲区](#ios-原生互操作) |
| `android` | Android Activity、OpenGL ES 3.0、触控、系统键盘与输入法、剪贴板、窗口避让、[平台通道与原生缓冲区](#android-原生互操作) |
| `ohos` | HarmonyOS NEXT 的 ArkUI 宿主、XComponent、OpenGL ES 3.0、输入法、[ArkTS 通道与原生缓冲区](#鸿蒙原生互操作) |
| `web` | 浏览器宿主：WebGPU 和 Canvas2D 绘制、输入法、剪贴板、触摸、拖放、ARIA 读屏镜像，见 [Web](#web) |
| `host` | 编译时就能判断的平台常量（`IOS`、`ANDROID`、`OHOS`、`MACOS`、`WEB` 等） |
| `channel` | Android、鸿蒙、iOS 和 Windows 桌面（0.15.0 起，需 Windows 插件宿主）共用的 `MethodChannel`、`MessageChannel`、`EventChannel`、二进制消息和取消操作。跨平台业务包可直接导入 `xlz-star/moonbow/channel` |
| `http` | HTTP 客户端：请求、响应、校验、默认 User-Agent、可替换的 `Transport`、测试用的 `Client::mock`，见 [HTTP 请求](#http-请求) |
| `http/system`、`http/cupertino`、`http/okhttp`、`http/rcp`、`http/winhttp`、`http/curl`、`http/browser` | 各平台的 HTTP 实现，`http/system` 按平台选择 |
| `websocket` | WebSocket 客户端：子协议、请求头、心跳、消息上限、待发字节数、测试用的 `Client::mock`，见 [WebSocket](docs/websocket.md) |
| `websocket/system`、`websocket/cupertino`、`websocket/okhttp`、`websocket/netstack`、`websocket/winhttp`、`websocket/curl`、`websocket/browser` | 各平台的 WebSocket 实现，`websocket/system` 按平台选择 |
| `paths` | 应用数据、缓存、文档和临时目录，支持桌面和移动端，见[本地存储](docs/storage.md) |
| `prefs` | 普通键值存储，自动落盘，见[本地存储](docs/storage.md#键值存储-prefs)。密码和令牌用 `moonbow_secure_storage` |
| `assets` | 读取随应用打包的图片、字体和数据文件，按屏幕倍率选图，见[应用资源和字体](docs/assets.md) |
| `testing` | 界面测试：假时钟、确定性的后台任务、方块测试字体、假平台；找元素、点击、多指手势、按键、模拟移动端输入法、按读屏语义查找和操作；同一个应用里开多个窗口；多种子、多变体运行，元素树快照，点击区域和对比度检查，见[教程第 14 节](#14-测试与离屏渲染) |
| `testing/golden` | 截图对比，只能在桌面上的测试里用，见[测试补充](docs/testing-golden-channel.md) |
| `appinfo` | 应用的版本号、构建号、构建模式和编译期常量，由 mb 构建时写入，见[打包与发布](#打包与发布) |

`vendor/` 下是带补丁的第三方库，见[内置的补丁版依赖](#内置的补丁版依赖)。

修改 `gpu/shaders.mbt` 后，用 `cargo run --locked --manifest-path tools/metal_shaders/Cargo.toml` 从 WGSL 重新生成 `internal/native_gpu/` 中的 Metal 和 OpenGL ES 着色器头文件，以及 `gpu/d3d11.hlsl`。Windows 构建时用 SDK 的 `fxc.exe` 预编译着色器并嵌入程序。构建应用无需安装 Rust。

## 示例

源码在 [examples/](https://github.com/xlz-star/moonbow/tree/main/examples)，不随 Mooncakes 的包发布，[取下仓库](#运行自带示例)后运行。

| 示例 | 内容 | 运行 |
|---|---|---|
| `hello_window` | 组件演示：侧栏、统计卡片、虚拟列表、混排文字、缓存视图 | `moon run examples/hello_window --target native` |
| `counter` | 计数器：鼠标、按键绑定、Tab 切换焦点 | `moon run examples/counter --target native` |
| `todo` | 待办：输入框（支持拼音输入法）、列表、按钮 | `moon run examples/todo --target native` |
| `android_counter` | 与桌面和 iOS 共用的计数器 | `scripts/android.sh run examples/android_counter` |
| `android_todo` | 触屏待办、系统输入法、勾选和虚拟列表 | `scripts/android.sh run` |
| `ohos_counter` | 鸿蒙计数器、触摸和物理键盘 | `scripts/ohos.sh hap examples/ohos_counter` |
| `ohos_todo` | 鸿蒙触屏待办、系统输入法和虚拟列表 | `scripts/ohos.sh hap` |
| `ios_counter` | 与桌面计数器共享视图，轻点按钮加一、减一或清零 | `scripts/ios.sh run examples/ios_counter` |
| `ios_todo` | iPhone、iPad 上的待办，轻点输入框唤起键盘，轻点空白处收起 | `scripts/ios.sh run` |
| `ios_bench` | iOS 模拟器 Release 下的[待办场景构建与原生调用测评](#移动端性能测评) | `sh tools/ios_bench/run.sh` |
| `platform_input` | 拖放文件、剪贴板图片、通知、Dock 角标、窗口前台状态 | `moon run examples/platform_input --target native` |
| `motion_window` | 动画演示：弹簧、过渡、进出场、关键帧、依次播放、错开延迟、展开、变换、悬停渐变、尺寸、增删换位、共享元素 | `moon run examples/motion_window --target native` |
| `kit_window` | 组件库展示页：二十二页演示，标题栏中间的标签栏切换，右上角切换浅色、深色主题 | `moon run examples/kit_window --target native` |
| `web_kit_gallery`、`android_kit_gallery` | 同一份组件库展示页，在浏览器和 Android 上运行 | `scripts/web.sh serve examples/web_kit_gallery 8000`、`scripts/android.sh run examples/android_kit_gallery` |
| `web_counter`、`web_lab` | 浏览器里的计数器；文本框、密码框、多指手势和拖放文件的验收页 | `scripts/web.sh serve examples/web_counter 8000` |
| `macos_host`、`desktop_host` | 读屏、菜单栏、托盘、通知、自绘标题栏、原生视图和触控板手势，前者只在 macOS 上运行 | `moon run examples/desktop_host --target native` |
| `ios_embed`、`android_embed`、`ohos_embed` | 移动端的双指手势、文字选择和 WebView | `scripts/ios.sh run examples/ios_embed`、`scripts/android.sh run examples/android_embed`、`scripts/ohos.sh hap examples/ohos_embed` |
| `snapshot` | 离屏渲染一个视图并写成 PNG，视图名加 `-dark` 换成深色；`motion` 用假时钟画出动画进行到某一毫秒的样子；`kit`（加 `-rtl` 从右往左）是组件库展示页，`kit/7` 截第 7 页的整页，`kit-interact` 经由真实输入打开弹出框、显示提示气泡和焦点环 | `moon run examples/snapshot --target native -- out.png 2 todo` |
| `agent_chat` | 完整的应用：和 ACP agent 对话的桌面客户端，详见下文 | `moon run examples/agent_chat --target native -- [目录...]` |
| `frame_bench`、`text_bench`、`highlight_bench`、`table_bench` | 每帧重建、文字排版、语法高亮和表格滚动的基准测试 | `moon run examples/frame_bench --target native --release` |

`examples/showcase` 是 `hello_window`、`counter`、`todo` 和手机、网页入口共用的视图代码：每个示例导出一个 `mount_*(window, app)`，各平台的 `main` 只调用它。读起来比 agent_chat 简单，适合作为第一份参考。

**agent_chat** 是这个框架目前最大的应用，参考 T3 Code 和 Orca 的界面：

- **agent**：以子进程运行 omp、Claude Code、Codex 或 OpenCode，通过 ACP 对话，每个线程可以选用不同的 agent。
- **线程**：按项目文件夹分组，可以为每个线程开独立的 git worktree；支持分叉和旁聊，可以重命名、归档、置顶。macOS 用 Cmd+K 搜索，Windows 和 Linux 用 Ctrl+K。新建线程、切换面板和提交等快捷键也相应使用 Cmd 或 Ctrl。
- **对话**：可折叠的工作过程、工具调用详情、插话，以及编辑旧消息后回退重发。
- **改动**：改动面板带语法高亮和词级 diff，可以给 diff 加批注，可以提交、推送、开 PR。
- **系统集成**：附件（粘贴、拖放、系统文件选择框）；系统通知，点通知切到对应的线程（macOS 上要用打包的 `.app`）；重启后自动恢复线程。

Windows 下用系统 PowerShell 浏览非 Git 目录。工作树、快照和差异预览需要 Git for Windows，默认查找 `%ProgramFiles%\Git\bin\sh.exe`，自定义安装时把 `sh.exe` 加入 `PATH`。Linux 下选择文件需要桌面门户或 `zenity`。各平台都从 `PATH` 查找已安装的 agent，Windows 可以直接使用 npm 安装的 `.cmd` 命令。

`scripts/bundle-agent-chat.sh` 把它打包成 `dist/Agent Chat.app`。macOS 窗口程序在链接时会移除未使用的代码。打包脚本还会在签名前去掉应用副本里的符号，调试时用 `_build` 里的原始可执行文件。

## 开发

```bash
moon check --target native                          # 类型检查
moon test --target native -p xlz-star/moonbow/ui   # 跑一个包的测试
moon test --target native                           # 全部测试
node --test scripts/test/*.test.cjs                 # 构建脚本的测试
moon info && moon fmt                               # 更新 .mbti 接口文件并格式化
```

- 构建出的可执行文件在 `_build/native/<debug|release>/build/examples/` 下。
- 改公开接口后，跑一遍 `moon info`，再看各包 `pkg.generated.mbti` 的 diff，确认对外接口的变化符合预期。
- 代码按 `///|` 分块，注释和界面文字用中文。约定见 [AGENTS.md](https://github.com/xlz-star/moonbow/blob/main/AGENTS.md)。
- 用户能感知的改动随代码写进 [CHANGELOG.md](https://github.com/xlz-star/moonbow/blob/main/CHANGELOG.md) 的“未发布”一节。

### 发布新版本

框架和 CLI 分别编号，1.0 之前有破坏性变更就升 minor 版本。版本号、CHANGELOG 和 README 在同一个提交里更新。

1. **版本号**：框架改 `moon.mod`，CLI 改 `cli/moon.mod` 和 `cli/cli.mbt` 的 `VERSION`。`cli/create.mbt` 的 `FRAMEWORK_VERSION` 是起始代码对应的框架版本，新建项目用本机注册表索引里同一个 minor 的最新补丁版，所以只发框架补丁时不用重发 CLI；框架升 minor 时要改它并发布 CLI。改完在仓库根目录运行 `mb plugins`，更新 `moonbow.plugins.lock`。
2. **CHANGELOG.md**：把“未发布”改成“框架 x.y.z、CLI x.y.z（日期）”。用 `git diff <上次发版的提交> -- '*.mbti'` 查看公开接口的变化，破坏性变更都要写进“升级前先看”。
3. **README.md**：核对依赖示例里的版本号、支持的平台、特性、包一览、示例和限制。`docs/` 里“适用于框架”的版本和插件的版本范围示例一起改，CLI 命令有变化时更新 `cli/README.md`。
4. **查漏**：用 `rg -F '旧版本号'` 搜一遍。
5. **检查**：跑上面的类型检查和测试，再在根目录和 `cli/` 下各跑一次 `moon publish --dry-run`。根目录的 `.moonignore` 决定哪些文件进包：示例、测试、`tools/` 等使用者用不到的都不进，框架的包不能依赖它们。在 `cli/` 下发布时这些规则同样生效，所以不能排除 `cli/`。改了 `.moonignore`、`build.js` 或 `scripts/` 后，把 `_build/publish/` 里打好的包解压到一个新应用的 `.mooncakes/xlz-star/moonbow`，各平台跑一遍 `mb build`：`moon publish` 的检查不链接，也不运行脚本。
6. **skill**：框架升 minor，或 `skills/moonbow/` 里写到的接口、命令有变化时，更新它和开头写的适用版本。`references/` 里的示例放进 `mb create` 新建的应用，`mb test` 要能通过。版本号和框架用同一个 minor，已发布的版本不能覆盖。
7. **发布**：提交并推送，先发框架，再发 CLI，最后发 skill。第一次发布前用 `moon login` 登录 mooncakes。

```bash
moon publish
(cd cli && moon publish)
moonx moonbit-community/skills --moon-home ~/.moon publish skills/moonbow --version x.y.z
```

## 现状与路线

已完成的里程碑、验收记录和已知风险都在 [docs/TODO.md](https://github.com/xlz-star/moonbow/blob/main/docs/TODO.md)。

目前的范围和限制：

- Windows 和 Linux 使用 SDL3 的文本输入和预编辑事件，候选窗由系统输入法负责。角标显示在窗口标题里。Linux 剪贴板图片使用 `image/png`，文件使用 `text/uri-list`。Windows 还支持系统位图和资源管理器复制的文件。
- Windows 关闭 TrueType 指令微调，避免同一段中文在不同窗口中出现字形尺寸变化。仍然支持水平子像素定位。
- `letter_spacing` 指定逻辑像素字距，支持负值。未指定时沿用字体的自动字距，设为 0 可取消自动字距。可变字体按选定的字重、光学字号和斜体绘制。
- 孟加拉文、泰卢固文、卡纳达文、僧伽罗文等文字的个别合字和 HarfBuzz 不同，清单见 [docs/TODO.md](https://github.com/xlz-star/moonbow/blob/main/docs/TODO.md#已知缺陷)。
- 窗口默认按逻辑像素取整。高密度屏幕上如需保留文字宽度、小数行高或绘制单个设备像素的分隔线，可调用 `window.set_layout_rounding(false)`，再用 `1.0 / window.scale()` 设置线高。字形横向保留四分之一像素精度，纵向按最终基线和字形偏移就近对齐到设备像素。
- 需要按逻辑像素对齐文字基线时，调用 `window.set_text_baseline_rounding(true)`。它先将字体高度取整，再平分剩余行距，把基线相对每行顶部的距离取整。文字和装饰线共用这条基线。该选项默认关闭，独立于布局取整，保留小数行高、滚动位置和输入框选区。直接调用 `text_system.paint` 时可传 `round_baseline=true`。
- 移动端和 Web 只支持单窗口。各平台系统能力的支持情况见[教程第 16 节](#16-系统能力读屏语言手势菜单栏和原生视图)的表。代码编辑器没有补全、折叠和多光标。
- `background` 线程池里的任务只能用 C 写。后台跑 MoonBit 代码用 `worker`，工作端里不能用 `ui`，也不能用 `moonbitlang/async` 的事件循环。
- `vendor/` 下带着四个库的补丁版，上游发新版本时要重新比对补丁，见[内置的补丁版依赖](#内置的补丁版依赖)。

## 内置的补丁版依赖

窗口、布局和文字排版依赖的四个库带有本地补丁，放在 `vendor/` 下，随 Moonbow 一起发布。`moon_swash` 只内置了塑形需要的包，光栅化仍使用 mooncakes 上的版本。

| 目录 | 来源 | 许可 |
|---|---|---|
| `vendor/chicle` | [`Milky2018/chicle`](https://github.com/moonbit-community/chicle) 0.6.5，flexbox 布局 | Apache-2.0 |
| `vendor/window` | [`Milky2018/window`](https://github.com/moonbit-community/window) 0.6.2，winit 的 MoonBit 移植，macOS 窗口和事件循环 | Apache-2.0 |
| `vendor/moon_cosmic` | [`Milky2018/moon_cosmic`](https://github.com/moonbit-community/moon_cosmic) 0.3.10，cosmic-text 的移植，塑形和排版 | Apache-2.0 |
| `vendor/moon_swash` | [`Milky2018/moon_swash`](https://github.com/moonbit-community/moon_swash) 0.1.16，字体解析和文字塑形 | Apache-2.0 |
| `vendor/wuffs` | [Wuffs](https://github.com/google/wuffs) v0.4 单文件 C 发布版，没有修改 | Apache-2.0 或 MIT |

### 改了什么

**chicle** 的 flex、块级、网格、叶子和根布局移植自 Taffy 0.15.0。其余改动在 `tree/` 下的 `compute_mod.mbt`、`compute_layout_store.mbt`、`compute_common_content_size.mbt`、`compute_common_margin.mbt`、`tree_cache.mbt`、`tree_layout.mbt`、`tree_node.mbt`。回归测试在 `tests/regression/`。和 Taffy 逐节点比较的一致性测试在 `tests/taffy_conformance/`，用例和期望值由 `tools/taffy_conformance/conformance.sh suite` 生成。

- flex 布局（`tree/compute_flexbox*.mbt`）、叶子（`compute_leaf.mbt`）和根的布局（`compute_mod.mbt` 的 `compute_root_layout`）对应 `compute/flexbox.rs`、`compute/leaf.rs`、`compute/oof.rs`、`compute/mod.rs`。百分比按父节点的尺寸（`parent_size`）解析，和可用空间（折行宽度）分开。求内容尺寸时不看节点自己的尺寸样式。绝对定位的子项由包含块按 Taffy 的规则排。根的外边距进根的位置，块级的根宽度自动时占满可用宽度。缓存除了已知尺寸和可用空间，还按父节点的尺寸、已知尺寸是否确定、求法和请求的轴区分。
- 网格布局（`tree/compute_grid_*.mbt`）移植自 Taffy 0.15.0 的 `compute/grid/`，支持显式和隐式网格、自动放置、轨道尺寸（间距当作轨道）、宽度不确定时 `fr` 轨道按内容伸展、对齐、绝对定位的子项。百分比按网格区域解析。求内容尺寸时不看容器自己的 `size`。按基线对齐的子项按一次完整布局的返回值取基线。暂不支持命名网格线和 `calc()`。
- 容器节点缓存子树的测量结果。每个节点最多保留 32 条尺寸记录，让 flex 试探多种宽度时能分别复用对应的测量结果。
- 每个有子节点的节点排完都记下自己的基线，缓存里也跟着存取。原先只记父节点按基线对齐的那一层，更深处的基线是从子树里当时的位置算的；尺寸请求命中缓存时子树没有重排，算出来的是上一次的。回归测试是 `tests/regression/cache_reuse_random_test.mbt`：随机生成 1499 棵树、每棵改 7 轮，一直带着缓存的树和按同样操作新建的树每个节点的布局都相同。
- 节点的位置相对父节点存放（和 taffy 相同），每个节点都缓存整次布局的结果：没被标脏、已知尺寸和可用空间也和上次一样的节点，下次直接沿用，不再进子树，放在哪里、有几个子节点都一样。原先只有位于布局原点、最多一个子节点的容器能沿用，父元素一重排，别的子树都跟着重排。沿用只在子节点还是那一次排出来的样子时成立：子树被尺寸请求重排过就作废，完整布局排完再存一条。
- 容器的缓存键必须和请求完全相同。原先已知尺寸等于缓存量出来的尺寸、或者某一维的尺寸给定时，就不比较可用空间；对容器这样沿用出来的布局和重新排一遍的不一样（子节点拿到的可用空间变了），现在都重新排。测量叶子的尺寸缓存仍按 taffy 的这两条放宽：测量函数给了已知尺寸就照此返回，另一维只取决于已知尺寸，所以量出来的尺寸再当已知尺寸量一次结果不变。隐藏节点（`display: none`）的位置是相对父节点的 (0, 0)。
- 对齐基线时读的子节点基线跟着尺寸缓存走：尺寸请求命中缓存时子树没有重排，从子节点手里的位置算出来的基线不是这一次的。回归测试有 `tree/final_layout_cache_wbtest.mbt`、`tests/regression/final_layout_cache_descendants_test.mbt` 和 `ui/layout_keyed_test.mbt`（没变的子树挪动前后的位置和命中区域）。
- 块级布局重写成 Taffy 0.15.0 的算法（`compute/block.rs`、`compute/oof.rs`，不含浮动），改了 `tree/` 下的 `compute_block.mbt`、`compute_block_absolute.mbt`、`compute_block_helpers.mbt`，`compute_leaf.mbt`、`compute_mod.mbt`、`tree_cache.mbt`、`tree_layout.mbt` 各有几行跟着改。外边距按 CSS 的规则折叠：相邻兄弟之间的，没有内边距和边框、高度自适应的父元素和它第一个、最后一个子元素的；高度为 0 的空块可以被折叠穿过去；最小高度撑起整个高度时，底部外边距留在里面。横向自动外边距平分剩余空间，百分比按父节点的内容盒算，滚动容器给滚动条留位置，`align_content` 把整叠子元素整体挪动，`gap`、`align_items`、`justify_content` 不起作用。绝对定位的子元素按 Taffy 的规则算：没给 `inset` 时在静态位置（前一个元素之后，连同它的底部外边距），两边的 `inset` 都给了才撑满。原先块级的内容宽度按 0 算、外边距不折叠、绝对定位的子元素一律贴父元素原点，`ui` 只好把块级当成“纵向 flex + 子元素不收缩”交给 chicle；现在 `div()` 直接用块级布局。缓存键里加了“子元素的外边距能不能和本节点一起折叠”（Taffy 的 `vertical_margins_are_collapsible`），块级的结果取决于它。回归测试是 `tests/regression/block_taffy_test.mbt`：321 棵树（块级放在 flex 行、纵向容器里，嵌套，折叠，百分比，滚动条，绝对定位，文字，按内容定尺寸的根……）逐个节点和 Taffy 0.15.0（关掉取整）的输出对照，`ui/block_layout_test.mbt` 是界面上看得见的几条。
- 最终布局的缓存在原地更新时，底部外边距里能和别的元素折叠的负值没跟着更新：容器的宽度变了以后它报给父元素的折叠外边距跟着变，之后父元素重新排版、容器沿用缓存的最终布局时拿到的是旧值，下一个兄弟元素的位置就错了。回归测试是 `tests/regression/final_layout_cache_collapsed_margin_test.mbt`。
- 缓存条目直接引用当次的布局输入。查找叶子的尺寸缓存时先比散列，再逐项比较。节点保留按宽度解析出的内边距、边框和外边距，样式对象和基数每一位都相同时直接沿用。完整布局和最终布局复用每一位都没变的尺寸和四边对象，最终布局的遍历无需为每个节点分配对象。
- 横向 flex 中，单个普通文本子项的最小和最大内容宽度相同。尺寸不受其他样式约束、无需拉伸或基线对齐时，可以直接用固有尺寸计算它的位置。

**window**：改了 `macos/` 下的 `view.mbt`、`native_appkit_window.m`、`observer.mbt`、`ffi.mbt`、`native_appkit_observers.m`。

- `unmarkText` 按原样提交还在预编辑的文字。原先它发出一个空的预编辑，和取消组字分不清，客户端只能把正在输入的文字删掉。
- 事件循环的定时唤醒补回了 winit 的 `CFRunLoopTimer`。原先设定唤醒时间时只是立刻唤醒一次，空闲窗口里请求的定时重绘不会按时发生，光标闪烁和图片的加载提示都受影响。
- 滚轮事件的手势阶段只看手指的 `phase`（`native_appkit_window.m`）。手指离开触控板以后的惯性滚动不带阶段，滚动回弹据此区分惯性和手指的拖动。
- 视图通过 `updateLayer` 接收重绘请求，画面由 Metal 子图层提供，AppKit 可以省去 `drawRect:` 用的整窗位图。
- 其余文件的差异只是派生语法换成了当前工具链的 `#derive(...)` 写法。上游的 `examples/` 没有带进来；`macos` 包的系统框架链接参数原来由上游模块的 `build.js` 给出，现在由本仓库根目录的 `build.js` 给出。

**moon_cosmic** 使用下面的排版与字体补丁。

- `Attrs::optical_size` 一路传到 `LayoutGlyph` 和 `CacheKey`，塑形和光栅化都按它设置可变字体的 `opsz` 轴。小字号的 SF 因此和 CoreText 排出来一样宽。斜体文字同样设置 `ital` 轴，Android 的 Roboto 把斜体放在这个轴上。
- 折行在 UAX #14 断点处切词。连续的汉字可以逐字折行。拉丁字母或数字后面接全角左括号时，`TTL（秒）` 可以在 `（` 前折行，`TTL(秒)` 里的半角圆括号仍跟着前面的单词。
- 塑形片段在样式变化处切开，富文本里的粗体、等宽部分才会用上自己的字体和字重。天城文、泰文、阿拉伯文等按文种切开，混排时也用各自的塑形规则。
- 塑形缓存区分双向级别和行方向。`FontSystem::set_char_font` 给单个字符指定系统挑的字体，不受已加载字体的影响。
- 同一字形在不同子像素位置光栅化时复用轮廓。字体回退会缓存本地化的字体族名，缺字的源文本范围一一对应时直接替换字形。
- 测试读取 `LineBreakTest.txt` 的相对路径跟着目录调整了。

**moon_swash** 内置根包、`internal` 和 `shape`。可变字体按归一化坐标缓存区域权重和字形宽度，每种字体最多保留八组坐标。相同字体、脚本和坐标下复用 OpenType 查找工作区。塑形规则改了下面几处，结果与 HarfBuzz 一致：

- 嵌套查找不再改掉外层的范围，一段文字里的每一处上下文替换都生效。
- 标记叠标记时不跨过基字。
- 字体里的空锚点不再当成有效锚点，标记留在原处。
- 泰文、老挝文的 SARA AM 拆开，小圈排在声调下面。
- 重写印度系文字的音节重排，`धर्म` 的 reph 不再丢失。
- 老挝文、西非书面文、瓦伊文、彝文的 OpenType 标签改成末尾带空格的写法。

### 目录调整

内置的包沿用上游目录结构，去掉独立的 `moon.mod`，把 `src/` 下的包挪到各自目录的顶层。包路径为 `xlz-star/moonbow/vendor/<库名>/...`，各目录保留了上游的 `LICENSE`。

这些包是 Moonbow 的内部实现，不算对外接口，之后的版本里可能调整。

### 跟进上游

上游发布新版本时，把新版和这里的副本对比（排除 `.mbti`），重新打上补丁，再跑 `vendor/` 下各包和 `ui`、`text` 的测试。chicle 的补丁带回归测试（`vendor/chicle/tests/regression`）。某个补丁进了上游的正式版以后，就可以删掉对应的副本，改回依赖注册表。

## 许可

Apache-2.0，见 [LICENSE](https://github.com/xlz-star/moonbow/blob/main/LICENSE)。第三方代码：

- `vendor/chicle`、`vendor/window`、`vendor/moon_cosmic`、`vendor/moon_swash`：Apache-2.0，各自目录里有上游的 `LICENSE`。
- `vendor/wuffs`：Apache-2.0 或 MIT 双许可。
- `icons/` 里内嵌的 Lucide 图标：ISC 许可（`icons/LICENSE`）。
- `ui` 里的动画（`easing.mbt`、`timing.mbt`、`motion.mbt`、`motion_lifecycle.mbt`、`motion_reveal.mbt`）移植自 [gpui-kit](https://github.com/longbridge/gpui-kit) 的 `gpui-base`（Apache-2.0，Longbridge），弹簧的解析解移植自 [gpui-ce](https://github.com/gpui-ce/gpui-ce) 的 `spring.rs`（Apache-2.0）。
- `kit` 移植自 gpui-kit 的 `gpui-component`（Apache-2.0，Longbridge）；默认主题和 Tailwind 调色板由它的 `default-theme.json`、`default-colors.json` 生成。
- `kit/editor` 的部分实现来自 mdp（MIT，Eric Hamiter）和 GPUI Notepad（MIT，Ashutosh Swamy）的移植版，许可见 `kit/editor/LICENSE-mdp` 和 `kit/editor/LICENSE-notepad`。
