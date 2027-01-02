# Web 宿主（浏览器后端）

同一套 `ui` / `kit` 应用代码编译成 WebAssembly，在浏览器里运行：WebGPU 渲染，没有 WebGPU 时回退到 Canvas2D。宿主包是 `web`，JS 运行时在 `web/runtime/`，构建脚本是 `scripts/web.sh`。

## 快速开始

```moonbit
fn main {
  let app = @ui.App::new()
  @web.run(app, (window, app) => {
    window.set_root(app.new_entity(Counter::new))
  })
}
```

`moon.pkg` 里把包声明成可执行包并打开 JS 字符串：

```
supported_targets = "wasm-gc"
pkgtype(kind: "executable")
options(
  link: { "wasm-gc": { "use-js-builtin-string": true, "imported-string-constants": "_" } },
)
```

构建和本地预览（产物是静态目录，`_build/web/<包名>/`）：

```sh
scripts/web.sh build examples/web_counter
scripts/web.sh serve examples/web_kit_gallery 8000   # 构建后在 127.0.0.1:8000 提供服务
```

示例：`examples/web_counter`（计数器，和 `examples/counter` 同一份视图）、`examples/web_kit_gallery`（组件库，复用 `examples/kit_gallery`）、`examples/web_lab`（文本框、多指手势、文件放下的验收页）。

## 用 mb 构建和运行

应用根目录下放一个 `cmd/web` 入口包（`moon.pkg` 写法同上，`main` 里调用 `@web.run`）：

```sh
mb build web              # release；产物在 _build/web/<应用名>/
mb build web --profile    # 优化并保留函数名
mb build web --output-dir dist   # 产物在 dist/web/<应用名>/；也可写在 moonbow.json 的 build.output_dir
mb run -d web             # 默认 profile，再在本机起服务（默认端口 8000）
mb run -d web --debug     # 调试构建；见“moonc 的 wasm-gc 调试构建缺陷”
```

`mb build web` 成功后打印统一总结，列出目标 `web`、模式、版本和网页目录的总大小（目录递归求和）。

Web 上的 `run` 默认 profile，不像其他平台默认 debug：当前 moonc 的 wasm-gc 调试构建遇到常见写法会崩溃（见下文），moonc 修好后可以改回。

新应用用 `mb create --platforms desktop,web <目录>`（交互时勾选 web 也可以），已有应用在根目录运行 `mb create --platforms web .`。生成 `cmd/web` 入口，并把 `app/moon.pkg` 的 `supported_targets = "native"` 改成 `"native+wasm-gc"`；Web 没有原生工程。需要框架 0.10.0、CLI 0.11.0 或更新的版本。

端口用环境变量 `MOONBOW_WEB_PORT`（0 为随机端口），字体用 `MOONBOW_WEB_CJK_FONT` 等。`moonbow.json` 的版本号和 `--define` 常量照常写进 `appinfo`。`--watch`、`--device-id` 和打包类选项（`--split-per-abi` 等）不适用于 Web，给了会报错。实际执行的脚本是框架里的 `scripts/app/web.sh`。

产物目录：`index.html`、`app.wasm`、`moonbow.js`、`gpu.js`、`canvas.js`、`glyphs.js`、`a11y.js`、`workers.js`、`worker.js`、`shaders.wgsl`（从 `gpu/shaders.mbt` 提取，原生后端和 Web 共用同一份 WGSL）、`fonts/`。`web/template/index.html` 是页面模板，可以换成自己的页面，只要有 `<canvas id="moonbow">` 并调用 `start({ wasm, canvas, renderer, fonts, shaders, accessibility })`。

脚本的环境变量：`WEB_PROFILE`（`release` 默认 / `debug`）、`MOONBOW_OUTPUT_DIR`（最终产物的输出根目录，默认 `_build`）、`MOONBOW_WEB_OUT`（覆盖网页目录，默认 `<MOONBOW_OUTPUT_DIR>/web/<包名>`）、`MOONBOW_WEB_TARGET_DIR`、`MOONBOW_WEB_MOON_FLAGS`（例如 `--no-strip` 保留函数名做性能分析）、`MOONBOW_WEB_FONT_DIR`、`MOONBOW_WEB_CJK_FONT`、`MOONBOW_WEB_MONO_FONT`。

## 浏览器要求

需要 WebAssembly GC 和 JS String Builtins：Chrome / Edge 130+、Firefox 134+、Safari 18.4+ 以上。WebGPU 可选（Chrome 113+、Safari 26+、Firefox 较新版本）。页面必须用 `Content-Type: application/wasm` 提供 wasm（`scripts/web.sh serve` 已处理）；剪贴板写入和 IME 需要安全上下文（`https` 或 `localhost`）。

## 后端选择：为什么是 wasm-gc

- 性能：文本塑形、布局、光栅化都在 MoonBit 里，wasm-gc 比 `js` 后端快得多（`js` 后端的 `Int64`、`UInt64` 是对象模拟）；
- 数据：`js` 后端的 `Bytes` 是 `Uint8Array`，跨边界更方便，但这套框架的热点是计算而不是跨边界；
- 代价：wasm-gc 的 GC 数组 JS 看不见内部，大块数据（实例数据、图集页、图片像素、字体）要打成字符串过边界：每个 UTF-16 码元装 16 位（`internal/jsbridge`），JS 用 `charCodeAt` 读，一次导入调用传完。码元允许任意值（包括单独的代理项），已验证原样传递。

## 包的拆分

| 包 | 做法 |
| --- | --- |
| `host` | `target.mbt`（`build.js` 生成）只用于原生；`target_web.mbt` 固定 `WEB = true`、其余平台常量为 `false`，通过 `moon.pkg` 的 `targets` 选择。原生构建多了一个恒为 `false` 的 `WEB`。`command_native.mbt` / `command_web.mbt` 给出 `command_is_platform()`，`kit` 的快捷键和 `ui` 文本框的默认按键按它判断 |
| `background` | 原生是 C 线程池，Web 没有线程：`executor_web.mbt`、`stream_web.mbt` 在主线程协作式执行。`Job::new`（同步工作）、`Job::deferred`/`Job::finish`（等宿主异步完成，用于图片解码）；`Executor::deterministic` 行为不变 |
| `image` | 原生是 Wuffs（C）；Web 把编码数据或 URL 交给 `createImageBitmap`，非预乘 RGBA 回到 MoonBit 后在 `mip_web.mbt` 里做预乘和 mip 链（和 `native.c` 逐字节一致）。同步 `decode` 只支持 PNG（纯 MoonBit 解码器） |
| `text` | 系统字体发现、`map_file.c`、CoreText、鸿蒙字体都留在 `fonts_native.mbt` 等原生文件里；Web 没有可枚举的系统字体，`load_system_fonts` 返回 0，字体由宿主用 `TextSystem::load_font_family` 提供，缺的字素簇经 `set_glyph_provider` 交给浏览器画（见“字体”）。浏览器里关闭自动字形微调（见“性能”） |
| `vendor/moon_cosmic` | 补丁 `external_glyphs.mbt`：已加载字体都画不出的字素簇换成宿主字形，折行、双向重排、光标和选区仍走原流程。没有登记提供者时（原生端）不起作用 |
| `worker` | 工作端在浏览器里是 Web Worker，见[后台执行 MoonBit 代码](worker.md) |
| `http`、`websocket` | 核心包两端都能用，浏览器的收发在 `http/browser`（`fetch`，JS 在 `runtime/http.js`）和 `websocket/browser`（`runtime/websocket.js`）。`http/system`、`websocket/system` 按平台选择，差别见 [README](../README.md#http-请求) 和 [WebSocket](websocket.md) |
| `process` | 子进程仅原生；两端都有 `open(target)`：原生用系统打开命令，Web 用 `window.open`。`kit` 的链接打开改走 `@process.open` |
| `channel` | `send_native` 和 `@mobile.defer_reply` 在 `channel_native.mbt`；Web 没有原生宿主，请求不会发出 |
| `internal/gpu_encode`、`ui`、`kit`、`icons`、`highlight`、`markdown`、`testing`、`scene`、`i18n`、`vector` | 本身是纯 MoonBit，只需去掉 `supported_targets = "native"`（`testing` 里依赖展示应用的测试限定为原生） |
| `internal/jsbridge` | 新增：字节和浮点数打成字符串的纯 MoonBit 实现，所有后端可编译 |
| `web` | 新增：宿主 |

仍然只有原生的包：`gpu`、`platform`、`internal/native_gpu`、`internal/mobile`、`android`、`ios`、`ohos`、各平台的 HTTP 和 WebSocket 实现（`http/curl` 等）、`testing/golden`、`vendor/window`。

## 公共 API

- `@web.run(app, init, background? : Rgba)`：只能调用一次；`init` 里创建根视图。页面标题用 `window.set_title`。`@web.dropped_file_name(path)` 取放下文件的名字。
- `host`：新增 `WEB` 常量和 `command_is_platform()`。
- JS：`start(options)`（`moonbow.js`）。`renderer`：`auto`（默认）、`webgpu`、`canvas2d`，也可以用地址 `?renderer=canvas2d`；`fonts`：字体地址数组或清单 JSON（默认 `fonts/fonts.json`），第一个是默认字体，族名带 `Mono` 的是等宽字体；`assets`：应用资源的清单地址（默认 `moonbow_assets/manifest.json`），启动前取回全部资源，`false` 时不加载，见 [应用资源和字体](assets.md#web)；`accessibility`：`auto`、`true`、`false`，地址里 `?a11y=1` 等同 `true`。
- `start` 返回的宿主对象挂在 `globalThis.moonbow`：`stats`（帧耗时统计）、`rendererName`、`enableAccessibility()`。
- `text`：新增 `TextSystem::load_font_family`、`TextSystem::set_monospace_family`，仅 Web 有 `TextSystem::set_glyph_provider` 和 `GlyphImage`；`vendor/moon_cosmic`：`FontSystem::set_external_glyphs`、`ExternalGlyph`；`image`（仅 Web）：`finish_job`；`background`（仅 Web）：`Job::new`、`Job::deferred`、`Job::finish`、`Job::id`、`Stream::new/push/finish`。

## 渲染

`web/render.mbt` 复用原生后端的图元编码和批次顺序：`internal/gpu_encode` 把 Scene 编码成 WGSL 里各个 struct 的布局，`draw_batches` 给出批次序列，`BlurPlan` 规划背景模糊的 pass。MoonBit 把它们逐批交给 JS 渲染器。

- WebGPU（`gpu.js`）：同一份 `shaders.wgsl`、同样的管线、绑定、图集页和图片纹理同步、背景模糊的多 pass 切换，是 `gpu/scene_renderer.mbt` 的逐段移植。管线和着色器在启动时全部建一遍并校验，失败就回退到 Canvas2D（画布的 webgpu 上下文最后才取，不会占用画布）。
- Canvas2D（`canvas.js`）：读同一份实例数据，覆盖 Quad、圆角、边框、渐变、阴影、单色精灵（按颜色着色并缓存）、彩色精灵、路径（用浏览器自己的 `Path2D` 画，渐变先画形状再着色）、路径精灵（含渐变）、图片（按缩放选 mip 层）、图层不透明度和背景模糊。和着色器的差别：连续圆角按普通圆角画；渐变没有抖动，双色的 Oklab 线性渐变按 sRGB 插值，其余 Oklab 渐变分成小段近似；阴影和背景模糊用 `filter: blur()`，边缘和高斯积分有细微差别，背景模糊不支持颜色矩阵和液态玻璃，按普通模糊处理。Safari 的 Canvas2D 没有 `filter`，那里阴影用 `shadowBlur`，背景模糊缩小后在 CPU 上做盒式模糊，模糊面积大时更费时间。
- 出错后重建：WebGPU 设备丢失、绘制抛出异常时释放渲染器，在同一块画布上重建，并从 CPU 图集重新上传全部字形和图片。立即重建，再失败依次等 250 毫秒、1 秒，之后每 4 秒一次；重建后的第一帧由 GPU 执行完才重新计数。立即重建也失败时在控制台写一条 `Moonbow: 网页呈现失败：…`。页面主动调用 `device.destroy()` 不重建。

## 输入和系统集成

- 尺寸和像素比：`ResizeObserver` 加设备像素比变化监听，画布按设备像素分配。移动端软键盘只缩小 `visualViewport`：正在输入时，键盘上方还有至少 200 px，宿主就把画布收到这个高度，框架据此把输入框滚进可见区；不足 200 px（手机横屏）时不改布局，像浏览器对原生输入框那样把画布整体上移到露出光标。页面模板用 `env(safe-area-inset-*)` 让画布让开刘海和底部指示条，露出的部分用宿主写在根元素上的 `--moonbow-background`（应用的底色）。
- 鼠标：Pointer Events；滚轮：浏览器的 `deltaY` 取反，行模式按 20 像素；`Ctrl` + 滚轮不拦截缩放以外的默认行为。
- 键盘：按键名和 `docs/keymap-and-editing.md` 一致。快捷键的主修饰键跟随运行的系统（`navigator.platform`）：苹果系统上的浏览器用 Command，其余用 `Ctrl`，和对应的桌面应用相同。框架里按 `@host.command_is_platform()` 判断（原生端等于 `@host.MACOS`），应用自己的绑定也应该用它，不要用 `@host.MACOS`（浏览器里恒为 `false`）。`Kbd` 的符号随之选择。
- 输入法：隐藏的 `<textarea>`（触屏上的密码框换成 `<input type="password">`，移动端浏览器只对它出不带中文候选栏的密码键盘）。组字时每个 `input` 事件把预编辑文字和光标（输入框的选区）交给 `dispatch_ime_preedit`，`compositionend` 时 `dispatch_ime_commit`。候选框随 `Window::ime_cursor_bounds` 移动：组字期间固定在组字起点（框架行为，和桌面一致），提交后跟着光标走。`take_ime_reset` 时重建输入框焦点；软键盘的 `beforeinput`（插入、退格、换行）也转成相应事件。框架声明的键盘类型（数字、邮箱、网址、小数）写到 `inputmode`。输入框字号不小于 16 px，否则 iOS Safari 聚焦时会放大页面。
- 剪贴板：复制文字写 `navigator.clipboard.writeText`（失败时用 `execCommand('copy')`），几种格式一起写用 `navigator.clipboard.write`；粘贴在浏览器的 `paste` 事件里取到各种格式（只有图片和自定义格式要等异步读完），再合成一次 `Ctrl+V`。支持哪些格式见 `docs/clipboard-and-files.md`。
- 触摸和笔：每个触点先交给 `Window::dispatch_pointer`（多指手势、单指平移由框架识别）；框架没接管时宿主识别单指轻点、长按（500 毫秒）、滚动和惯性。惯性还在推进时按下只停住滚动：不算轻点和长按，软键盘不动，手指移动可以接着滚。内容到头、画面不再跟着动时（`Window::dispatch_scroll` 返回 `false`）惯性立刻结束，下一下轻点照常触发。
- 软键盘（触屏）：移动端浏览器只认用户手势里的 `focus()`，所以手指原地抬起（轻点、长按结束）时宿主在 `pointerup` 里画完一帧，马上决定弹出还是收起。手指按下时先用 `Window::text_input_contains` 和 `Window::clickable_contains` 记下落点：焦点换到了另一个输入框，或落点在正在输入的控件上（含内边距、选择手柄、编辑菜单）时弹出；落点能点时不改；空白处和静态文字收起。自己会拿走焦点的控件（开关、滑块、下拉框触发按钮等）按下后，键盘随焦点一起收起。收起后（点空白处、键盘上的“完成”）只有轻点或读屏操作能再弹出。滚动不收键盘。
- 拖放文件：浏览器没有文件路径。`Entered` 给对应个数的空路径，`Submit` 给每个文件一个 `blob:` 地址，百分号编码的文件名放在 `#` 后面，用 `@web.dropped_file_name` 取出（`ImageSource::File` 可以直接用这个地址加载图片）。文件对话框和拖到别的应用没有实现，分别返回 `Unavailable` 和 `Unsupported`。
- 系统偏好：`prefers-color-scheme`（`Window::set_appearance`，运行中切换也会更新）、`prefers-reduced-motion`、`prefers-reduced-transparency`、`navigator.languages`（`set_system_locale_tags`，`languagechange` 时更新）、浏览器设置里的字体大小（根元素的计算字号除以 16，交给 `set_system_text_scale`，变化时更新；页面自己给 `html` 设了 `font-size` 时也会算进去）。kit 应用要跟随运行中的深浅色切换，用 `@kit.Theme::follow_system(window)`；`sync_system_appearance` 只读一次。
- 地址和可见性：打开页面的地址、用户前进后退到的地址交给 `App::on_open_link`，应用用 `App::set_location` 写回地址栏，见[链接](links.md#web)；`visibilitychange`、焦点和 `pagehide` 合成应用的状态，见[生命周期](lifecycle.md)。
- 调度：按需。窗口变脏时 `requestAnimationFrame`，空闲时只用 `setTimeout` 等下一个定时器或动画，不跑空帧。
- 图片：`ImageSource::File(path)` 的 `path` 是相对页面的 URL；编码数据用 `createImageBitmap`，解码是异步的，完成后自动重绘。`ImageSource::url(地址)` 没设置下载器时也由浏览器取图，不能带请求头，见 [图片](images.md)。

## 无障碍

读屏用的 DOM 语义镜像在启用后才生成（构建语义树有开销）。`accessibility: "auto"` 时页面放一个读屏能找到的“启用无障碍支持”按钮（键盘 Tab 到它时可见），激活后订阅 `Window::observe_accessibility`，把 AccessKit 的 `TreeUpdate` JSON 交给 `a11y.js`：每个节点一个透明元素，带 `role`、`aria-*`、名字和位置，焦点同步到元素；公告走 `aria-live`。读屏对元素的操作转成 `{action, node, data}` 请求交给 `Window::perform_accessibility_action`。节点编号是 64 位整数，JS 里一律用十进制字符串，不丢精度。

角色按同名的 ARIA 角色写（`Splitter` → `separator`，`ScrollView` → `region`，`ProgressIndicator` → `progressbar`；没有对应角色但有名字的容器记作 `group`）。属性对应：

| 框架声明 | 镜像 DOM |
| --- | --- |
| `a11y_label`、`a11y_labelled_by` | `aria-label`、`aria-labelledby` |
| `a11y_description`、`a11y_hint` | `aria-description` |
| `a11y_described_by`、`a11y_controls` | `aria-describedby`、`aria-controls` |
| `a11y_value` | 元素文字；滑块、步进器、进度条、分隔条上是 `aria-valuetext` |
| `a11y_range` | `aria-valuenow`、`aria-valuemin`、`aria-valuemax` |
| `a11y_toggled`、`a11y_checked` | `aria-checked`（含 `mixed`）；按钮上是 `aria-pressed` |
| `a11y_selected`、`a11y_expanded` | `aria-selected`、`aria-expanded` |
| `a11y_current` | `aria-current`（`page`、`step`、`location`、`date`、`time`、`true`） |
| `a11y_has_popup`、`a11y_orientation`、`a11y_sort` | `aria-haspopup`、`aria-orientation`、`aria-sort` |
| `a11y_heading`、`a11y_level`、`a11y_position` | `aria-level`、`aria-posinset`、`aria-setsize` |
| `a11y_table_size`、`a11y_row_count`、`a11y_column_count` | `aria-rowcount`、`aria-colcount` |
| `a11y_cell`、`a11y_row_index`、`a11y_column_index`、`a11y_span` | `aria-rowindex`、`aria-colindex`（框架从 0 起，这里加 1）、`aria-rowspan`、`aria-colspan` |
| `a11y_invalid` | `aria-invalid`；错误说明用 `a11y_described_by` 关联 |
| `a11y_required`、`a11y_read_only`、`a11y_busy`、`a11y_disabled` | `aria-required`、`aria-readonly`、`aria-busy`、`aria-disabled` |
| `a11y_multiselectable`、`a11y_modal`、`a11y_hidden` | `aria-multiselectable`、`aria-modal`、`aria-hidden` |
| `a11y_live`、`a11y_live_atomic` | `aria-live`、`aria-atomic`；实时区域的名字同时写成元素文字，变化才会被播报 |

编辑文字时浏览器的焦点在输入法用的隐藏输入框上，读屏读的也是它。所以正在编辑的文本框的名字、状态、说明、内容和选区会同步到隐藏输入框（`role` 除外，密码框的内容是圆点）。主要用触摸操作的设备（`pointer: coarse`）上不同步内容和选区：软键盘会把已有的文字当成要改写的词；内容仍可从镜像元素读到。

动作对应：

| 动作 | Web 上怎么触发 |
| --- | --- |
| `Click`、`Focus` | 激活元素（`click` 事件、回车、空格）、元素获得焦点 |
| `Increment`、`Decrement` | `slider`、`spinbutton`、`scrollbar`、`separator` 上是方向键（浏览器把读屏的增减合成为方向键）。其他角色（轮播、分组）在节点里另放“增加”“减少”两个按钮（非中文浏览器是 Increase、Decrease） |
| 关闭 | 按 `Escape`，按键交给框架处理 |
| `Expand`、`Collapse`、`SetValue`、滚动、`CustomAction` | 读屏不能直接调用。可展开项靠点击和按键；文本框聚焦后经输入法的隐藏输入框打字 |

其他按键在镜像元素上原样交给框架（列表、页签里的方向键照常工作）。

## 字体和许可

`scripts/web.sh` 默认只打包 `NotoSans-Latin-wght.ttf`（SIL OFL 1.1，随 `Milky2018/moon_swash` 依赖发布，可以再分发，许可文本一并复制）。不要把系统字体（SF、苹方、微软雅黑等有版权限制的字体）打进仓库或发布产物。

随页面发布的字体没有的字素簇（中日韩文字、emoji、阿拉伯文、天城文、泰文、快捷键符号等）不需要配置：`web/runtime/glyphs.js` 在一张不挂到页面上的画布里用浏览器的 `system-ui` 量宽、光栅化。

- 按字素簇处理，ZWJ 组合和变体选择符整簇一个字形；每个簇（按字重、斜体）量一次、每个字号画一次，之后从缓存和图集取。覆盖率进单色图集，彩色字形进彩色图集，WebGPU 和 Canvas2D 相同。
- 彩色 emoji 按量宽时的字号画，再缩小到目标字号：苹果的彩色字形在小字号下比大字号宽，照实际字号画会盖住后面的字。
- 折行、双向重排、光标和选区仍由框架完成。
- 同一个汉字在简体、繁体、日文、韩文里写法不同。画布的 `lang` 跟应用语言走（`TextSystem::locale`：`zh-CN`、`zh-TW`、`zh-HK`、`ja`、`ko`，其他语言按 `zh-CN`，和原生端一致），不直接看浏览器语言。换语言后带着新语言重新量、画；原来的缓存留着，切回去直接用。
- 阿拉伯字母（U+0620–U+06FF）按连写规则画出词首、词中、词尾形，`لا` 合成连字。
- 限制：字形随用户的系统而不同；簇与簇之间没有字距调整和连字，上述范围之外的连写文字（叙利亚文、N'Ko、蒙古文等）会显示成独立形。

显式提供的字体优先。要让画面在各台机器上一致，用 `MOONBOW_WEB_CJK_FONT` 指定一个许可允许再分发的字体文件（Noto Sans CJK、思源黑体、文泉驿等，建议先子集化，完整的 CJK 字体有十几兆）；`MOONBOW_WEB_MONO_FONT` 指定等宽字体。子集化示例：

```sh
pip install fonttools brotli
pyftsubset SomeCJK.ttf --text-file=chars.txt --output-file=cjk-subset.ttf --layout-features='*' --no-hinting
MOONBOW_WEB_CJK_FONT=cjk-subset.ttf scripts/web.sh serve examples/web_kit_gallery
```

## 性能

- 加载后整个应用的字体一次加载；第一帧要塑形并光栅化用到的字形。
- 自动微调在加载字体时枚举整张字符映射表（`moon_skrifa` 的格式 4 查找是线性扫描，大字体上要几秒），所以 Web 和 Windows 一样关闭微调（`CACHE_KEY_FLAG_DISABLE_HINTING`）。
- 实测（Chrome 159 headless，Apple 芯片 10 核，WebGPU，release 构建，不带额外字体；机器上同时有其他编译任务）：
  - 计数器首帧中位约 19 毫秒（浏览器启动后第一次打开约 80–110 毫秒），20 个回退字形，量宽不到 1 毫秒、光栅化 4–15 毫秒。
  - 组件库首页（1180×1180）首帧中位约 170 毫秒：回退字形量 303 次（约 5–10 毫秒）、画 371 个（约 50–100 毫秒），共 8.7 万像素。负载高时首帧到过 700 毫秒以上。
  - 之后字形全部命中缓存；组件库有加载动画时约 2–3 毫秒一帧（Canvas2D 约 7 毫秒），见 `moonbow.stats` 的 `lastFrameMs`、`totalFrameMs`、`maxFrameMs`，回退字形的开销在 `moonbow.glyphs.stats`。

## moonc 的 wasm-gc 调试构建缺陷

`moonc v1.0.0-rc1+3c0520448`（`moon 0.1.20261126`）的 wasm-gc 调试构建在链接时崩溃（`Moonc.Basic_hash_int.Key_not_found(n)`）。最小复现（单文件包，`moon.pkg` 里只有 `options("is-main": true)`）：

```moonbit
enum E {
  A
  B
}

let x : E = A

fn main {
  match x {
    A => println("a")
    B => println("b")
  }
}
```

`moon build --target wasm-gc` 崩溃；加 `--release`，或换 `js`、`wasm`、`native` 后端都正常。也就是说，只要程序里有顶层 `let` 的枚举值被 `match` 读取就会触发。框架里原有的一处（`text/fonts.mbt` 的回退字体选择）已经改掉，三个示例可以调试构建。`mb run -d web` 因此默认 profile；显式 `--debug` 时应用代码里出现这种写法会失败，并提示改用 `--release` 或 `--profile`。`scripts/web.sh` 默认 release。

## 验收记录

环境：macOS 27.2（Apple 芯片），release 构建，Playwright 1.66.1。

| 引擎 | 版本 | 说明 |
| --- | --- | --- |
| Chrome | 159.0.8154.113 | 本机安装的正式版，headless，`--enable-unsafe-webgpu --use-angle=metal` |
| Firefox | 162.0.1 | Playwright 带的构建。headless 下拿不到 WebGPU 适配器，走 Canvas2D；WebGPU 路径用有界面模式另外看过 |
| WebKit | 27.2 | Playwright 带的 WebKit 构建，**不是正式版 Safari**：没有 Safari 的界面、设置和系统集成，结果不能代表某个已发布的 Safari |

鼠标、键盘、滚轮、单指轻点和放下文件用引擎自己的输入。下面标“合成”的是在页面里派发的事件，不经过引擎的输入处理：Firefox、WebKit 的输入法组字（按各自的事件顺序派发 composition / input 事件）、多指手势、单指滑动、拖放悬停（合成指针事件时把 `setPointerCapture` 换成空操作）。输入法组字在 Chrome 上用 CDP `Input.imeSetComposition`。读屏项用 `?a11y=1` 打开镜像，按 DOM 核对。这张表没有用真机和真实输入法，iOS 模拟器的结果见下一节。截图在 `docs/images/host-web/`。

| 项目 | 做法 | Chrome | Firefox | WebKit | 截图 |
| --- | --- | --- | --- | --- | --- |
| 启动 | 三个示例；探测 wasm-gc、JS String Builtins、`instantiateStreaming`、WebGPU | 通过，WebGPU | 通过；没有适配器时自动退回 Canvas2D | 通过，WebGPU | |
| 退回路径 | 脚本让 `navigator.gpu` 消失；让 `instantiateStreaming` 抛 `TypeError`（模拟） | 退回 Canvas2D；改为整份读取后启动 | 同左 | 同左 | |
| WebGPU 和 Canvas2D | 计数器、组件库首页，`?renderer=canvas2d` | 两种后端画面一致 | 两种后端画面一致（WebGPU 在有界面模式下看） | 两种后端画面一致 | `counter-webgpu.png`、`counter-canvas2d.png`、`gallery-webgpu.png`、`gallery-canvas2d.png` |
| 阴影和背景模糊 | 画廊的对话框、弹出框；临时验收页（三档模糊半径、带旋转和缩放的阴影、液态玻璃） | 通过 | 通过 | 通过；Canvas2D 不靠 `filter`，和 Chrome 有 `filter` 时看不出差别 | `engines-effects.png` |
| 画面和布局 | 画廊 16 页，402 和 1180 宽，对照截图并逐节点比较镜像元素的矩形（以 Chrome 为准） | 基准 | 布局一致，矩形最多差 2 像素 | 中文略窄，一般差 6 像素以内；402 宽的“弹层与提示”“菜单”两页各有一处折行不同 | `engines-gallery-402.png`、`engines-gallery-1180.png` |
| `mb create` + `mb run -d web` | `mb create --platforms desktop,web` 建应用（`moon.work` 指向本仓库），不设字体变量，点击两次 | 页面显示 2；桌面端 `moon test` 通过 | 未验证 | 未验证 | `mb-run-web.png` |
| 点击和按键 | 计数器点“加一”三次、“减一”一次，再按 `+`，两种后端 | 2，按键后 3；指针样式正确 | 同左 | 同左 | |
| 滚轮 | 画廊首页下滚 300，再上滚到头 | 通过 | 通过 | 通过 | |
| 任意汉字、emoji 和折行 | 生僻字、ZWJ 组合、国旗混排，设备像素比 1 和 3 | 通过，emoji 不盖住后面的字 | 同左 | 同左 | `engines-emoji.png`、`mb-run-web-text.png` |
| 从右到左文字 | 输入阿拉伯文（含 `لا`、ZWNJ）和希伯来文 | 连写形、连字和断开正确 | 同左 | 同左 | `fallback-rtl.png` |
| 输入法组字 | 组字 `nihao`、光标放在第 2 个字符，改为“你好”后提交；再组字后取消 | 通过（CDP）：预编辑带下划线，候选框停在组字起点，提交后跟随光标 | 通过（合成） | 通过（合成） | `ime-preedit.png`、`ime-committed.png` |
| 编辑和选区 | 中英文、emoji 输入，退格，Shift+Home，覆盖输入 | 通过 | 通过 | 通过 | `selection.png` |
| 剪贴板（Mac 浏览器） | Cmd+A/C/X/V，Ctrl+C 作对照；用同一浏览器的另一页读写 | 通过（授权 `clipboard-read`、`clipboard-write`）；Ctrl+C 不复制 | 通过（引擎不支持自动授权） | 通过（只能授权 `clipboard-read`） | `clipboard-paste.png` |
| 系统剪贴板 | 有界面模式：应用里复制后 `pbpaste`，`pbcopy` 后在应用里粘贴。headless 下浏览器用自己的剪贴板，碰不到系统的 | 通过 | 通过 | 通过 | |
| 剪贴板（`platform=Win32`） | Ctrl+A/C/X/Z；Mac 上的浏览器不为 Ctrl+V 发 `paste`，粘贴用合成事件 | 通过 | 通过 | 通过 | |
| 深浅色运行中切换 | 浅色 → 深色 → 浅色 | 主题、“深色主题”开关和输入框样式随之切换 | 同左 | 同左 | `theme-light.png`、`theme-dark-runtime.png` |
| 单指轻点 | 引擎的触摸事件 | 通过 | 通过 | 通过 | |
| 双指捏合、旋转、轻点（合成） | 间距 100 → 220 像素；旋转 60 度 | 缩放 2.2；角度 1.05 弧度；双指轻点识别 | 同左 | 同左 | `pinch.png` |
| 单指滑动（合成） | 组件库首页上滑后松手 | 跟手滚动，松手后惯性继续 | 同左 | 同左 | |
| 拖放文件 | Playwright `locator.drop()` 放下两个文件（含中文名）；悬停用合成事件 | 名字正确，放置区高亮 | 同左 | 同左 | `drag-over.png`、`drop.png` |
| 窗口缩放 | 1180×900 → 402×874 → 1180×900 → 700×500，设备像素比 2 | 画布、布局和读屏镜像尺寸跟着变 | 同左 | 同左 | |
| 读屏：引擎的无障碍树 | `Accessibility.getFullAXTree`，经树里的节点激活按钮和页签 | 点击计数 0 → 1，页签选中 | 未验证 | 未验证 | `a11y-activate.png` |
| 读屏：激活 | 镜像元素上回车、空格、`click` | 通过 | 通过 | 通过 | |
| 读屏：导航组件 | 画廊的侧栏、面包屑、分页、步骤条 | 当前项带 `aria-current=page` / `step` | 同左 | 同左 | |
| 读屏：属性和增减 | 临时页面逐项声明上表的属性；分组用“增加”“减少”按钮，滑块用方向键 | DOM 属性齐全，动作生效，焦点保持。`getFullAXTree` 返回里没有 `aria-current`、`posinset`、`sort`、`rowindex`，`valuetext` 为空（手写的原生元素也是如此），这几项只核对了 DOM | DOM 属性齐全，动作生效 | DOM 属性齐全，动作生效 | |
| 读屏：表单 | 画廊数据页，提交空表单，Tab 走一遍 | 名字、必填、无效和错误文字都在获得焦点的元素上，`document.activeElement` 和框架的焦点一致 | 同左 | 同左 | `a11y-form.png` |
| 读屏：编辑 | 开启读屏后输入 emoji、反向选择、组字和取消（合成）；编辑中途再开启；模拟触屏 | 内容和选区与框架一致，组字文字插在光标处；触屏上隐藏输入框不放内容 | 同左 | 同左 | |
| 读屏：密码框和剪贴板 | `examples/web_lab`，全选后复制、剪切、粘贴 | 密码框只有圆点，复制和剪切不改剪贴板，页面里没有原文；普通文本框正确 | 同左 | 同左 | |
| 读屏：元素位置 | 画廊的数据、表格、停靠面板、设置页，滚动前后逐个比较镜像元素和节点边界 | 偏差 0 像素 | 偏差 0 像素 | 偏差 0 像素 | |
| 软键盘焦点（触摸模拟） | `hasTouch` 下轻点输入框、空白处、按钮、密码框 | `focus()` 发生在 `pointerup` 处理期间；按钮不聚焦输入框，空白处移开焦点，密码框换成 `<input type="password">` | 同左 | 同左 | |
| 回车和删除只交一次 | 文本框里按 Enter、Backspace、Delete，记录交给框架的按键 | 各一次 | 同左 | 同左 | |

软键盘和安全区改完后，三个引擎重跑了启动、点击和按键、滚轮、编辑和选区、从右到左、输入法组字、剪贴板（应用内和 Win32）、深浅色、轻点、手势、滑动、拖放、缩放，以及读屏的激活、当前项、表单和元素位置，结果同上表；另看了 402、1180 宽的设置页和通知页。阴影和背景模糊、16 页布局对照、emoji、系统剪贴板、读屏的属性和编辑没有重跑。

之后软键盘的判断改用框架查询、横屏改为平移画布，三个引擎（版本同上表）又跑了一遍 `web_lab`：鼠标点击、打字、退格、全选复制粘贴、组字（合成）、窗口缩到 402×600、触摸轻点输入框和空白处，结果一致，没有页面错误。

### 轻点之后软键盘的去留

Chrome 159（`hasTouch`，CDP 触摸事件）和 iOS 模拟器里的 Safari 26.5 结果一致，键盘开着时轻点：

| 落点 | 键盘 | 说明 |
| --- | --- | --- |
| 输入框和它的内边距、长按选词、框架的编辑菜单、另一个输入框 | 保持 | |
| 复选框、未选中的单选框、数字框（`NumberInput`）的步进按钮 | 保持 | 能点，且不拿走焦点 |
| 页面空白、静态文字（含可选中的）、对话框里的空白和标签、禁用的复选框、已选中的单选框 | 收起 | 落点不算能点 |
| 开关、滑块、下拉框触发按钮、设置项的步进按钮、页签 | 收起 | 控件按下时自己拿走焦点 |

### 惯性滚动中的点按

Chrome 159（`hasTouch`，CDP 触摸事件，甩动的事件时间戳按 16 ms 等距给出），临时的长列表页和画廊：

| 做法 | 结果 |
| --- | --- |
| 滑动中轻点按钮，停住后再点 | 第一下只停住，第二下才触发 |
| 滑动中按住 0.8 秒 | 不触发长按 |
| 甩到底，画面停住 0.2 秒后轻点；在顶部往下甩后轻点 | 第一下就触发（惯性已结束） |
| 滑动中按下再拖 | 接着滚，不触发点击 |
| 画廊基础组件、表格、数据、下拉选择页滚到底后再甩 | 150 ms 内惯性结束 |
| 普通轻点、长按、惯性距离（拖 300 px 松手） | 和改之前一致（距离 1162 px） |
| 滚动过之后捏合 | 能识别（改之前滚过一次后捏合一直不起作用） |

### 控件上的手势

Chrome 159（`hasTouch`，CDP 触摸事件），画廊 402×874 和临时探针页：

| 做法 | 结果 |
| --- | --- |
| 从折线图、面积图上竖滑 160 px（横向偏 8 px） | 页面滚 160 px |
| 从横向轮播上竖滑 160 px（横向偏 8 px） | 页面滚到底（这页只能滚 92 px），轮播不换页 |
| 从轮播上左右横滑 200 px（竖向偏 10 px） | 换页，页面不动 |
| 从折线图上横滑 | 提示气泡跟手，页面不动 |
| 在竖向轮播上下滑（页面还能往回滚时） | 换轮播的页，页面不动 |
| 通知上竖滑、横滑 | 竖滑不划掉，横滑划掉 |
| 列表滚动 200 px 和 14 px 后不松手，落第二指张开 | 不启动捏合，不触发点击；抬起后再捏合能识别 |
| 输入框聚焦，滚到一半被第二指打断，之后 `visualViewport` 变矮到 420 px（改写属性模拟软键盘） | 输入框滚进可见区（y 580 → 371） |

### 应用语言和汉字字形

Chrome 159（WebGPU、Canvas2D）、Firefox 162、WebKit 27.2，临时探针页用 `App::set_locale` 切换：

| 做法 | 结果 |
| --- | --- |
| “直骨海角”在 `zh-CN`、`zh-TW`、`zh-HK`、`ja`、`ko` 间切换（64 px 和 16 px） | 五种字形两两不同；拉丁文那行不变 |
| 切回用过的语言 | 画面逐字节相同，不重新量宽、光栅化 |
| 语言不变时重画 10 帧 | 不新增量宽、光栅化 |
| 画廊首页改 `navigator.languages` 并发 `languagechange`（只在 Chrome）：`zh-TW`、`ja`、`ko` 再回 `zh-CN` | 汉字跟着换；回来后整页和最初逐字节相同 |

### iOS 模拟器里的 Safari

环境：专门新建的 iOS 26.5 模拟器（iPhone 17 和 iPad (A16)，一次开一台），移动版 Safari 26.5，简体中文拼音键盘。用 XCUITest 发系统级触摸和软键盘按键，页面状态由测试服务器注入的脚本读取。下表没有写 iPad 的项目都是在 iPhone 上做的。**不是真机。**

| 项目 | 做法 | 结果 | 截图 |
| --- | --- | --- | --- |
| 启动 | 画廊、`web_lab` | 通过；`navigator.gpu` 存在但拿不到适配器，退回 Canvas2D | |
| 点击和滚动 | 点按钮；上滑后松手 | 计数文字更新，不弹键盘；跟手滚动，松手后惯性继续 | |
| 捏合、旋转、双指轻点 | 横屏，手势区上系统级多指触摸；空白处再捏合一次 | 缩放 2.2、旋转 1.05 弧度、双指轻点识别；页面没有被 Safari 缩放（`visualViewport.scale` 一直是 1） | |
| 深浅色 | `simctl ui appearance` 切换 | 画廊随系统切换 | `ios-form.png` |
| 横竖屏、刘海和底部指示条 | 旋转设备 | 横屏时画布让开左右各 62 px 和底部 20 px；竖屏时安全区是 0（Safari 的工具栏占着） | `ios-landscape.png` |
| 软键盘弹出和收起 | 轻点和长按输入框，点空白处、按钮、开关，按键盘的“完成” | 轻点和长按选词时弹出；点空白处、“完成”收起，收起后不自己弹回；各类控件见上一节 | `ios-keyboard.png` |
| 键盘不挡输入框 | 画廊首页靠近屏幕底部的输入框 | 画布从 714 px 收到 376 px，输入框从 y=660 滚到 346；页面没有被 Safari 推走（`offsetTop`、`scrollY` 为 0）；键盘开着时能滚动 | `ios-keyboard.png` |
| 拼音组字、选词、退格、回车 | 软键盘打 `nihao` 后点候选词；组字中退格；回车 | 预编辑带下划线，选词后上屏，退格改预编辑；组字中回车把字母原样上屏，再按一次回车只交给框架一次 | `ios-keyboard.png` |
| 组字中途点别处 | 组字时点空白处、按“完成”、点同一个框的另一处 | 前两种键盘收起并保持收起（WebKit 结束组字时会把焦点拉回输入框，宿主再移开一次）；点框内时字母原样上屏，键盘不动 | |
| 密码框 | 从中文键盘的文字框直接点到密码框 | 换成系统密码键盘（西文，没有候选栏）；自动填充用合成的 `input` 事件模拟，整个换掉框里的内容 | `ios-keyboard.png` |
| 画廊数据页表单 | 拼音输入名字，再填邮箱、年龄，勾选条款，提交 | 显示“表单已提交” | `ios-form.png` |
| 聚焦“名字”后点“重置” | 同上页 | 没有出现“此项必填” | |
| 设置页、通知页 | 画廊第 13、14 页 | 设置页单栏；通知页打开时没有示例通知盖住按钮 | `ios-form.png` |
| 键盘开着转屏 | iPhone 上 `web_lab` 竖→横→竖；iPad 上画廊靠下的输入框横→竖→横 | 输入框一直看得见 | |
| iPad 靠下的输入框 | 横屏，画廊首页输入框滚到屏幕底部后轻点 | 画布收到 312 px，输入框滚到键盘上方 | |
| emoji 呈现 | 文本框里放 `⚠️ ❤️ 1️⃣ ©️` | `⚠️ ❤️ 1️⃣` 是彩色；`©️` 是黑色，系统画出来就是这样。Chrome 相同 | `ios-landscape-keyboard.png` |
| 长按菜单复制、粘贴 | 长按选词后复制，再在行尾长按后粘贴 | 粘贴成功，键盘不收。Chrome 相同，且剪贴板为空时没有“粘贴” | |

### 横屏弹键盘时网页剩多高

量的是 `visualViewport.height`（CSS px），对照页只有一个原生 `<textarea>`：

| 条件 | 键盘弹出前 | 原生页 | `web_lab` |
| --- | --- | --- | --- |
| iPhone，一个标签页 | 338 | 62 | 62 |
| iPhone，两个标签页（显示标签栏） | 292 | 16 | 16 |
| iPhone，隐藏工具栏 | 377 | 101 | 101 |
| iPhone，从主屏幕打开（`display: standalone`） | 402 | 126 | 126 |
| iPad (A16) | 734 | 312 | 312 |

Moonbow 页面和原生页剩下的高度一样，是 Safari 的限制。原生页上 Safari 把页面滚上去露出输入框；Moonbow 页面不能滚动，由宿主平移画布（截图 `ios-landscape-keyboard.png`）。iPad 竖屏是 1094 → 757。

手机横屏想多留些高度，可以让用户隐藏 Safari 工具栏或添加到主屏幕。iOS 26 默认把添加到主屏幕的网页作为网页 App 打开，不需要 manifest（[WebKit 说明](https://webkit.org/blog/17333/webkit-features-in-safari-26-0)）；这次量的页面带了 manifest。页面模板不带 manifest，需要自定名称和图标、或支持更早版本的应用自己加。

没有验证：正式版的 macOS Safari 和 Firefox；真机 iPhone 和 iPad（只在模拟器上验过，模拟器里没有 WebGPU 适配器）；iPad 的分屏和浮动键盘；不带 manifest 从主屏幕打开；惯性滚动中的点按和控件上的手势在 iOS、Android 浏览器和 Firefox、WebKit 上；按语言换字形在 iOS、Android、Windows、Linux 上（缺对应地区字体的系统看不出差别）；Windows、Linux、Android 上的浏览器，包括 Android Chrome 的软键盘；Safari 18.4–26.2 这类旧版本（退回路径只做了模拟）；Firefox、WebKit 引擎自己的无障碍树；真机触摸和笔；真实的滚轮和触控板；桌面系统输入法和候选窗；iOS 的密码自动填充（只做了模拟）、外接键盘和第三方键盘；屏幕阅读器实际朗读。

## 已知限制

- `ui`、`kit` 等依赖 `image` 的包不能直接用 `moon test --target wasm-gc` 跑：测试程序里没有 `moonbow` 导入，实例化失败。纯逻辑包（`scene`、`i18n`、`vector`、`background`、`image`、`channel`、`internal/jsbridge`、`web`、`vendor/moon_cosmic`）可以。
- 不能阻塞等待：`Executor::wait_next` 遇到还在等浏览器解码的任务、`Stream::wait_recv` 遇到空流会中止。窗口程序用 `App::poll_background` / `App::listen`。
- 不支持多窗口（`App::open_window`）、系统菜单、托盘、通知、原生视图（platform view）和文件选择对话框。
- 同步图片解码只支持 PNG；其他格式用 `ImageSource::Data` / `File`（异步，浏览器解码）。
- WebKit 的 `system-ui` 前进宽度随字号变化（汉字 100px 时 0.977em，14px 时 0.992em），量宽用 100px，所以 WebKit 上的中文行比 Chrome、Firefox 窄约 2%，个别地方折行位置不同。
- 手机横屏弹软键盘时，iOS Safari 的工具栏、键盘附件条和键盘几乎占满屏幕，网页只剩几十像素（开着标签栏时 16 px），原生输入框也一样。宿主只保证正在输入的那一行露出来，看不到周围的界面。
