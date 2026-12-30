# Moonbow 待办事项

参考 Zed 的 GPUI 早期版本，用 MoonBit 实现跨平台 UI 框架。macOS 使用 AppKit，Windows 和 Linux 使用 SDL3，iOS、Android、鸿蒙和浏览器各有自己的宿主。

还没做的看[已知缺陷](#已知缺陷)和[其余待做](#其余待做)，前面是已完成部分的记录。

目标应用是一个够用的、T3 Code 式的 agent 聊天客户端（`examples/agent_chat`），框架
功能按它的需要取舍。

## 参考版本

| 提交 | 日期 | 用途 |
|---|---|---|
| [`b2efec982`](https://github.com/zed-industries/zed/tree/b2efec982/crates/gpui) | 2024-01-03 | 整体骨架：app、entity_map、element、div、taffy、scene、text_system、key_dispatch、keymap；只有 macOS，代码最少 |
| `4700d3372`（#9012） | 2024-03-11 | 用 hitbox 取代 z-index（修闪烁和命中测试） |
| `6a7761e62`（#10979） | 2024-04-25 | Element 三阶段定型：`request_layout` / `prepaint` / `paint` |

骨架读 `b2efec982`，Element trait 按 `6a7761e62` 的三阶段写。

## 已定的选择

- 窗口、事件、输入法使用 `Milky2018/window` 的 macOS 后端和 SDL3 的 Win32、X11、Wayland 后端，共用 `Milky2018/windowing` 句柄。
- macOS 窗口使用 Metal，Windows 窗口使用 D3D11，Linux 窗口和离屏绘制使用 `Milky2018/wgpu_mbt`（wgpu-native v29）。
- 响应式：照 GPUI 的 Entity + `notify` 自己写，不用 signal 库
- `gpu` 包只依赖 `windowing` 的句柄 trait，不直接依赖窗口库，方便以后换成 `wzzc-dev/window` 或自写后端

## 依赖选型

| 层 | 包 | 说明 |
|---|---|---|
| 窗口 / 事件 / IME | `Milky2018/window` 0.6.2 | macOS 已实现 NSTextInputClient：`setMarkedText` → `Ime::Preedit`，`insertText` → `Ime::Commit`。打过补丁的副本放在 `vendor/window`（`unmarkText` 按原样提交预编辑文字，见 M5；定时唤醒补回 `CFRunLoopTimer`，见“后台线程”） |
| GPU | Metal、D3D11、`Milky2018/wgpu_mbt` 0.16.2 | macOS 正式，Linux / Windows 实验性 |
| 布局 | `Milky2018/chicle` 0.6.5 | 同一作者在 moon_taffy 之后的版本，API 相同。moon_taffy 0.5.3 在当前工具链上编译不过（`impl` 方法不能再直接当方法调用）。打过补丁的副本放在 `vendor/chicle`，作为本模块的包使用，不再依赖注册表版本（见 M4；尺寸不确定的 flex 容器给子项的可用空间不超过自己的最大尺寸，带 `max_w` 的气泡里文字才会折行并撑高气泡） |
| 文本 | `Milky2018/moon_cosmic` 0.3.10 | cosmic-text 移植：塑形、换行、BiDi、光栅缓存、编辑器原语。打过补丁的副本放在 `vendor/moon_cosmic`（`Attrs::optical_size` 设置 `opsz` 轴；折行在 UAX #14 断点处切词，见 M2；塑形片段在样式变化处切开，富文本里的粗体、等宽部分才用得上自己的字体和字重；`load_font_data` 可以指定族名，应用声明的字体按这个名字选用） |
| Markdown | `moonbitstack/moonmd` 0.2.1 | CommonMark 0.31.2 + GFM，没有依赖，按块给出语法树。流式时自己判断哪些块已经定型（只看完整的行，和它的 `Stream` 规则相同），只重新解析末尾：30 KB 的回复每次追加 40 字，累计约 12 ms（每次整篇重新解析约 330 ms）。`moonbit-community/cmark` 也可用；`mizchi/markdown` 依赖十几个包 |
| 语法高亮 | `bobzhang/codemirror-lang` 0.1.1 | 121 种 CodeMirror 语言模式，`tokenize(语言名, 源码)` 按行给出 UTF-16 区间和样式名；只依赖标准库，全部模式使 native 可执行文件增大约 3.5 MB。`bobzhang/pygments` 体积 13.8 MB，没用。`highlight` 包把样式名收敛成 `Token` 枚举，配上深浅两套配色（GitHub Dark / Light） |
| 字形簇 | `moonbit-community/unicode-segmentation` | 光标按字形簇移动 |
| 剪贴板 | `moonbit-community/clipboard`、SDL3 和系统 API | macOS 文字走 `pbcopy` / `pbpaste`，Windows 和 Linux 文字走 SDL3 |
| 矢量路径 | `Milky2018/moon_zeno` 0.1.6 | zeno 移植：SVG 路径语法、填充 / 描边轮廓、变换，太密的路径也用它光栅化成遮罩 |
| SVG | `Milky2018/svg` 0.6.0 | SVG 解析和软件渲染；图标取 alpha 通道当遮罩 |
| 图片解码 | Wuffs v0.4（单文件 C 库，放在 `vendor/wuffs`） | PNG、JPEG、GIF、BMP、WebP，在后台线程上解码。mooncakes 上没有图片解码的 C 绑定；纯 MoonBit 的解码器不能放到后台线程（MoonBit 的引用计数不是原子操作），所以自己绑。Wuffs 由内存安全的语言生成，解码器实例之间不共享状态。`moonbitstack/moonimage` 只在测试里用来编码测试图片 |
| 子进程 | 自己写（`process` 包） | mooncakes 上的子进程包要么同步阻塞读，要么依赖 `moonbitlang/async` 自己的事件循环，和主线程上的 AppKit 事件循环没法共存 |
| 无障碍 | `Milky2018/moon_accesskit` | 只用它的数据模型，各平台的读屏接口自己接，见[无障碍](accessibility.md) |

## 里程碑

### M0 窗口 + wgpu 清屏 ✅

- [x] 工程骨架：`moon.mod`、`gpu` 包、`examples/hello_window`
- [x] `Renderer`：创建 surface / adapter / device，配置交换链，清屏并呈现
- [x] 改尺寸、缩放变化时同步 CAMetalLayer 并重配交换链
- [x] 交换链过期 / 丢失时重配并重试一次；最小化（尺寸为 0）时跳过绘制
- [x] 实机运行截图确认：800×600 和脚本改成 500×350 后都整块填满
- [x] 拖动窗口边框改尺寸（computer use 后台拖动，逐张截图检查）：原先放大时新尺寸要等下一轮事件循环才画，会露出黑边；改成在改尺寸回调里当场重画，图层底色设为窗口背景色，修复后多次拖动未再出现黑边
- 左键切换背景色的演示已在 M1 中被 Scene 演示画面取代，不再验证

### M1 Scene + Quad / Shadow 管线 ✅

- [x] `scene` 包：`Bounds` / `Corners` / `Edges` / `Rgba`，`Quad`、`Shadow`，按插入顺序记录绘制顺序，连续同类图元合为一批
- [x] 被内容遮罩完全裁掉或尺寸为 0 的图元在插入时丢弃
- [x] Quad 图元：背景、圆角（四角可不同）、边框（四边可不同，内角半径自动收缩），WGSL SDF + 半像素抗锯齿
- [x] Shadow 图元：圆角矩形高斯模糊（4 样本积分近似），sigma 为 0 时退化为实心圆角矩形
- [x] content mask 裁剪（片元着色器按遮罩矩形丢弃）
- [x] 颜色约定：RGB 为 sRGB 编码值、alpha 非预乘，交换链用非 sRGB 格式，混合在 sRGB 空间进行（与 CSS / GPUI 一致）
- [x] 实例数据放 storage buffer，每类图元一块，容量不足时按 2 倍扩容
- [x] 离屏渲染 `render_offscreen` + `examples/snapshot`（导出 BMP），不依赖屏幕即可截图
- [x] 验收：离屏截图中圆角、边框、阴影、叠放顺序、遮罩裁剪、半透明混合均正确；像素测试覆盖颜色原值输出、遮罩裁剪和 sRGB 空间混合
- [x] 在真实窗口里看演示画面（computer use 截图）

### M2 文本 ✅

- [x] `text` 包接入 `moon_cosmic`：字体加载、塑形、按字符回退字体（拉丁用 SF，汉字回退到苹方）
- [x] macOS 系统字体发现：`SFNS.ttf` + 在 `AssetsV2` 下搜索苹方，找不到时退回冬青黑体 / 华文黑体
- [x] 折行用 moon_cosmic（`Wrap::WordOrGlyph`）：断点取 UAX #14，汉字间可断、标点避头尾，超长单词按字形断开。
  移植版原先只在空白处切词，连续汉字整串挪行；`vendor/moon_cosmic` 补丁让折行在 UAX #14 断点处切词，和上游 cosmic-text 一致（应提给上游）
- [x] 塑形和排版分两级缓存，按帧轮换（`FrameCache`，每帧末调用 `finish_frame`）；只改宽度时复用塑形结果
- [x] 单通道字形图集（`scene.Atlas`）：货架分配、多页、页版本号，渲染器整页同步到 R8 纹理
- [x] `MonochromeSprite` 图元 + 精灵管线：字形按设备像素光栅化（1/4 像素水平子像素定位），`textureLoad` 1:1 取值，支持内容遮罩
- [x] 验收：离屏截图中中英混排、粗体、自动换行、遮罩裁剪正确；测试覆盖折行规则、缓存复用与淘汰、图集分配、GPU 文字渲染与裁剪
- [x] 基准（`examples/text_bench`，release，约 1 万字形 / 8700 个可见字形，300 行）：

| 项目 | 耗时 |
|---|---|
| 加载系统字体（SF + 苹方，25 个字体） | 约 25 ms |
| 首次排版（含字体回退等缓存预热） | 约 70 ms |
| 换一段新文本排版（塑形 + 折行） | 约 50 ms |
| 只改宽度重新折行（复用塑形） | 约 0.85 ms（改用 moon_cosmic 折行前 0.3 ms） |
| 命中缓存的排版 | 0.01 ms |
| 首次绘制（光栅化进图集） | 约 8 ms |
| 再次绘制（字形已在图集中） | 约 0.9 ms |

- [x] 彩色 emoji：`PolychromeSprite` 图元 + 彩色精灵管线，图集增加 RGBA 页（sRGB 编码、非预乘）；Apple Color Emoji（sbix，约 190 MB）只在已加载的字体都没有这个字形、或者带 U+FE0F 时才加载（“★”“v”这类有文字字形的字符不触发，debug 约 90 ms）；肤色修饰、国旗、ZWJ 序列由塑形合成；真实窗口粘贴验证
  - moon_swash 把 sbix 位图左下角原点的 `originOffsetY` 当成了顶边，emoji 会画到基线下面；文字层对彩色位图按 `top + height` 换算（应提给上游）
- [x] 字体文件只读内存映射（`text/map_file.c`），当作 MoonBit 的 `Bytes` 用：映射的是干净的文件页，只有读到的部分才调入，系统需要时可以丢弃，不算进进程占用（苹方 78 MB、彩色 emoji 192 MB 原先整份读进堆）。映射失败时退回普通读取
- [x] 从右到左文字：段落方向和行内混排按 UAX #9 由 moon_cosmic 处理，字形按显示顺序给出
  - 光标位置和点击定位按字形的 bidi level 判断逻辑起点（奇数 level 起点在右边），两者互逆
  - 从右到左的段落贴容器右边缘（有折行宽度时取折行宽度）
  - 希伯来文（SF Hebrew）、阿拉伯文（SF Arabic）字体和 emoji 一样，文本里第一次用到时才加载
  - 展示页说明卡片加了中文嵌希伯来文、阿拉伯文折行两个示例，离屏截图验证
- [x] 小字号偏紧：已核实是两个原因叠加。SF 是可变字体，`opsz` 轴默认取 28，小字号时字形应当更宽；另外 CoreText 会按 `trak` 表随字号调整字距，我们原先两样都没做，12px 时宽度窄约 13%。现在的做法：
  - `vendor/moon_cosmic` 补丁：`Attrs::optical_size` 一路传到 `LayoutGlyph` 和 `CacheKey`，塑形和光栅化都按它设置 `opsz`（应提给上游）
  - `text/tracking.mbt` 解析默认字体的 `trak` 表，按字号插值得到字间距
  - 用 "The quick brown fox…" 在 12/13/17/28 px 下和 CoreText 对比，宽度一致（252.36 / 270.12 / 338.95 / 530.46）

### M3 Element + div + 布局 ✅

- [x] `ui` 包：`Element` trait 三阶段 `request_layout` / `prepaint` / `paint`，元素是可变对象，阶段间状态存在字段里
- [x] `AnyElement`、`IntoElement`（`Div`、`Text`、`String`）、`ParentElement`、`Render`（`view`）、`RenderOnce`（`component`）
- [x] `Window`：每帧新建布局树，驱动三阶段；文字样式沿元素树继承；裁剪区域栈；逻辑像素 → 设备像素
- [x] 接入 `chicle`；文字叶子通过测量回调参与布局（最小内容宽度原先是在每个断点都折行，现在和 GPUI 一样等于完整宽度，见“文字测量和 GPUI 对齐”）
- [x] `div` 和样式 builder：flex 行 / 列、对齐与分布、gap、尺寸、内外边距、绝对定位、背景、边框、圆角、多层阴影、`overflow_hidden`、`overflow_y_scroll(ScrollHandle)`
- [x] `text` 元素：单一样式，按最终宽度自动换行
- [x] 演示画面改成元素树（侧栏、按钮组件、统计卡片、可滚动列表、文字卡片）
- [x] 验收：13 个布局测试覆盖横纵 flex、三层嵌套、绝对定位、缩放换算、阴影、裁剪、滚动范围与剔除、文字换行撑高、颜色继承、视图；离屏截图正确
- 绕开的 chicle 问题（都记在代码注释里）：
  - 块级布局测内容宽度时把可用宽度当成确定的 0，flex 行里的块级元素会被压成最窄 → 原先块级按“纵向 flex + 子元素不收缩”交给 chicle、没有外边距折叠；已改成真正的块级布局，见“和 Taffy 0.15.0 对齐”
  - 纵向 flex 带内边距时，列间距被算进内容宽度 → 不换行容器只传主轴间距
  - 纵向 flex 里子项的左右 `auto` 外边距不生效（只在主轴上用 `ml_auto`）
  - `Layout.content_size` 为 0 → 滚动内容高度由子元素布局自己算
- [x] 裁剪跟随圆角：内容遮罩是圆角矩形（`scene.ContentMask`），着色器按 SDF 算覆盖率并抗锯齿；`overflow_hidden` 的圆角容器用边框内沿的圆角裁剪。嵌套遮罩求交时只保留与交集角重合的圆角
- [x] 滚轮驱动滚动（M4）
- [x] 滚动条：叠在内容上方的覆盖式滑块，长度按可视比例；拖动滑块滚动（拖出容器也跟随，不触发下面内容的点击）；真实窗口里拖动验证
- [x] 滚动条只在滚动时出现，淡入淡出；系统设为“总是显示”时常显。滑块的深浅跟着继承到的文字颜色（0.13.1），见[滚动条淡入淡出](keymap-and-editing.md#6-滚动条淡入淡出)

### M4 状态 + 事件 ✅

- [x] `App`、`Entity[T]`、`Context[T]`、`WeakEntity[T]`；更新期间实体被借出，重入同一实体会中止
- [x] `notify` / `observe` / `emit`（`EventEmitter`）/ `subscribe`，最外层 update 结束时统一处理效果队列；同一实体的多次通知合并
- [x] 只有渲染过的视图通知后窗口才变脏；不脏且尺寸、缩放不变时跳过整帧
- [x] hitbox 命中测试（`occlude` 挡住下层，裁剪区域外不命中）；鼠标 down / up / click / move / wheel、悬停，捕获和冒泡两个阶段，`stop_propagation`
- [x] 点击按元素编号跨帧对应：按下后重绘，松开时仍能对上
- [x] `hover` / `active` / `focus` 状态样式，`cursor_pointer`
- [x] 滚轮：最内层还能滚动的容器消费事件，滚到底交给外层
- [x] `FocusHandle`、`track_focus`、按下时聚焦最内层可聚焦元素、Tab / Shift-Tab 按绘制顺序切换
- [x] `on_key_down` 沿焦点路径冒泡；action + 代码内 keymap（`KeyBinding`，带 `key_context`），上下文越靠近焦点越优先；`+` 这类按输入字符匹配的按键忽略 Shift
- [x] `platform` 包：`Milky2018/window` 的 macOS 事件循环转成框架事件，窗口变脏时请求重绘
- [x] 验收：计数器 demo（`examples/counter`）支持点击、`+` / `-` / `R`、Tab 切换按钮后回车或空格触发；18 个状态与事件测试 + 3 个计数器测试；计数器和演示画面的离屏截图正确，两个窗口程序能正常启动并保持运行
- [x] 每帧重建开销（`examples/frame_bench`，release，演示画面约 200 个元素、529 个字形）：

| 项目 | 耗时 |
|---|---|
| 第一帧（含文字排版和光栅化） | 约 65 ms |
| 重建一帧（文字命中缓存，布局没变） | 约 0.23 ms（debug 0.39 ms；保留布局树前 2.7 ms，修尺寸缓存抖动前 9.8 ms，最初 90 ms） |
| 每帧改窗口宽度（每帧宽度不同，整树重新布局） | 约 1.1 ms（debug 2.3 ms） |
| 没有变化的帧 | 跳过，0 ms |

- chicle 补丁（`vendor/chicle`，带回归测试，准备提给上游）：
  - 有子节点的节点没有尺寸缓存，flex 每测一次子元素尺寸都把整棵子树完整布局一遍 → 加容器尺寸缓存
  - flex 求子元素内容尺寸时用的是完整布局而不是尺寸请求，父元素只在求尺寸时也把子元素完整排一遍 → 改成尺寸请求，并把 run mode 传到最终排版阶段
  - 交叉轴拉伸的测量叶子在容器宽度还没定时就被按可用宽度测量，`items_center` 下块级文字元素被拉满整行、文字偏到左边 → 只在交叉轴尺寸确定时才按拉伸宽度测量
  - 尺寸缓存按约束类别分 9 个槽、每槽一条，一次布局里 flex 对同一节点试探的多种宽度落进同一槽互相覆盖（演示画面 221 个节点 18623 次尺寸请求、测量叶子 6114 次）→ 每个节点改成最多 32 条的有界列表，尺寸请求降到 4582 次、测量 1011 次
  - 交叉轴拉伸只对测量叶子按拉伸后的尺寸去量，容器子项仍按最大内容宽度量：纵向容器里的一行（图标 + 文字）文字不会被压窄，测出的行高偏小 → 容器子项同样按拉伸尺寸量
  - 伸缩改变了子项主轴尺寸后没有按最终尺寸重求交叉轴尺寸（CSS Flexbox §9.4）：文字被压窄折成两行，行高仍是一行的 → 容器主轴尺寸确定时重测，交叉轴是 auto 的容器随之撑大。求最小内容尺寸时不重测，否则 `flex_1` 的文字被伸到几个像素宽、一字一行，高度经由尺寸请求一路传到最终布局（展示页的活动列表每行撑到 688 高）
- [x] 真实窗口逐帧计时（临时埋点，60 Hz 屏幕）：一帧的 CPU 时间几乎全在 chicle 布局，构建元素树、预绘制、绘制合计不到 0.5 ms，GPU 编码和提交不到 0.2 ms；待办画面布局 0.2–0.4 ms，满 60 fps
- [x] 在真实窗口里点一遍（computer use）：计数器的后台点击、`+` / `-` / `R`、Tab 后回车 / 空格；展示页滚轮滚动
- [x] 跨帧保留布局树（`ui/layout_nodes.mbt`）：本帧第 i 个布局节点沿用上一帧第 i 个 chicle 节点，只把变了的样式、子节点、测量键写回去，没变的节点保留 chicle 缓存
  - 比较的是 `LayoutStyle`（只含布局属性），悬停、按下这类只改颜色的帧不让布局失效
  - 测量叶子带缓存键（文字为内容 + 文字样式），键不变时沿用上一帧的测量结果；不给键时每帧重测
  - chicle 不复用已删除节点的槽位：删除的节点超过 1024 且多于存活节点时整棵树重建
  - 插入元素后同一位置往后的节点都会错位，只能靠样式比较各自失效；需要按元素编号对应时再改
- [x] 输入延迟（`GPUI_MBT_TRACE_LATENCY=1` 打印，统计从输入事件让窗口变脏到这一帧 `present` 返回；computer use 每组 60–90 次输入）：

| 场景 | 修复前 p50 / p95 | 修复后 p50 / p95 |
|---|---|---|
| 展示页滚轮（release） | 0.7 / 0.9 ms | — |
| 计数器按键，无输入法（release） | 0.7 / 0.8 ms | — |
| 待办按键，拼音输入法组字（release） | 6.5 / 14.1 ms | 0.5 / 0.6 ms |

  - 输入法事件在 keyDown 的 `interpretKeyEvents` 里送来，之后 AppKit 没有及时回到绘制阶段（日志里的 `IMKCFRunLoopWakeUpReliable` 错误），按 `setNeedsDisplay` 等重绘平均多等半帧；改成输入法事件让窗口变脏时当场重绘
  - 统计止于交给系统合成器；真正上屏还要等下一次垂直同步（60 Hz 下再加 0–16.7 ms），这部分没有测

### M5 文本输入 ✅

- [x] `text`：`TextLayout::position_for_index` / `index_for_position`，光标位置和文本偏移（UTF-16）互换，支持多行和连字
- [x] 单行 `TextInput` 实体：光标、选区（可反向）、按字形簇（`unicode-segmentation`）左右移动和删除，Home / End / Cmd-方向键，Shift 扩选，Cmd-A；内容超宽时横向滚动，光标保持可见；占位文字
- [x] 鼠标：点击定位、拖动扩选（移出输入框也跟随）、Shift 点击扩选
- [x] 复制、剪切、粘贴：`App` 带可替换的剪贴板（默认进程内），平台层换成系统剪贴板（`moonbit-community/clipboard`，macOS 走 `pbcopy` / `pbpaste`）；粘贴的换行变成空格
- [x] `InputHandler`：获得焦点的输入元素在绘制时登记，按 GPUI / macOS marked text 的方式工作——预编辑文字写进内容并标成预编辑区（带下划线），提交时替换；没被按键绑定消费的可打印字符也经由它插入
- [x] `platform`：转发 `Ime::Preedit` / `Ime::Commit`（预编辑选区从 UTF-8 字节偏移换成 UTF-16），有焦点输入框时开启输入法、失去焦点时关闭，光标矩形变化时上报给输入法摆放候选框
- [x] 输入框默认按键在 `App::new` 里登记到 `TextInput` 上下文，后登记的同名绑定优先
- [x] 验收：待办 demo（`examples/todo`：输入框 + 添加按钮 + 可勾选、可删除的列表，回车添加）；12 个新测试覆盖偏移换算、编辑、剪贴板、预编辑与提交、候选框位置、鼠标定位与拖选、失焦、横向滚动和待办流程；离屏截图（`snapshot ... todo`）经由真实输入路径生成；真实窗口截图确认待办窗口正常显示、输入框打开即获得焦点
- [x] 在真实窗口里用系统拼音输入法输入（computer use 后台按键）：`ni hao` 显示为带下划线的预编辑，空格选词得到“你好”，回车添加；勾选、删除、粘贴、Cmd-A / Cmd-X / Cmd-V、方向键加退格均正常
- [x] 定时重绘：`App` 带可替换的时钟（平台层用 CFAbsoluteTime，测试用假时钟），元素绘制时 `Window::request_frame_at` 请求下一帧，平台层按它设置 `ControlFlow::WaitUntil`
- [x] 光标闪烁：编辑、移动或获得焦点后先亮 0.5 秒，之后亮灭交替；真实窗口里无输入时也会闪
- [x] 双击选词、三击全选（`Window::click_count`，500 ms、4 像素内算连击）；词按 UAX #29 切分
- [x] Option-方向键按词移动 / 扩选，Option-退格 / Option-Delete 删词，Cmd-退格删到开头
- [x] 撤销 / 重做（Cmd-Z / Cmd-Shift-Z）：连续输入、连续删除各合并成一步（间隔 1 秒内且位置相接），一次输入法组字一步，粘贴单独一步
- [x] 修按键匹配：按输入字符匹配原先忽略 Shift，平台层的 Cmd-Z（带 `key_char = "z"`）会被 `cmd-shift-z` 截走；现在只有 Shift 打出的符号（`=` 打出 `+`）才忽略 Shift
- [x] 中文按词移动、删除和双击选词：连续的汉字按词典切词，其余按 UAX #29
- [x] 输入法 `DeleteSurrounding`：按 UTF-8 字节换算 UTF-16 范围删掉光标前后的文字，选区保留（`InputHandler` 新增 `text` / `selected_range`）；编辑范围在选区外时选区平移或不动，不再被折叠
- [x] `unmarkText`：窗口库原先转成空预编辑，和取消组字分不清，只能删掉文字；`vendor/window` 的补丁让它带上预编辑文字，按“清空预编辑 + 提交”发出
- [x] 组字时点击输入框或失去焦点：按原样接受预编辑文字，并让平台层关一下输入法结束这次组字（`Window::reset_ime`）；没有预编辑区时的空预编辑不再删除选区
- [x] 输入框外观可定制：`TextInputStyle`（内边距、圆角、边框、焦点描边、背景、文字 / 占位 / 选区 / 光标颜色），`TextInput::new(style=...)` 或 `set_style`

### MVP 之后：矢量图形 ✅

- [x] `vector` 包：`Path` 构建器（`move_to` / `line_to` / `quad_to` / `cubic_to` / `arc_to` / `circle`，或 `Path::from_svg`），`PathStyle` 填充或描边（端点、拐角）
- [x] 路径由 GPU 画：moon_zeno 生成填充或描边的轮廓，CPU 拆成线段、按 16 像素的方格分好，着色器对每个像素算它那一格的线段盖住的面积。放大时仍然清晰，每帧都变也不占图集
  - 按路径内容 + 样式 + 缩放缓存分好的格子，换位置和颜色不用重算；不再显示后清掉
  - 一格里线段太密、放不进实例缓冲（每次绑定 64 个槽）时退回 CPU 光栅化的遮罩
  - `examples/path_bench` 量 CPU 开销，2 倍缩放、每帧都变（原来是 CPU 光栅化）：

    | 图形 | 原来 | 现在 |
    |---|---|---|
    | 折线 200 点 | 1415 us | 195 us |
    | 面积图 200 点 | 673 us | 110 us |
    | 饼图扇形 | 64 us | 6 us |
    | 手写 1000 点 | 107660 us | 2000 us |
- [x] SVG 用 Milky2018/svg 光栅化，结果放进单色字形图集，按单色精灵着色绘制，和文字共用 GPU 管线。大的放在可回收的页里，不再显示后整页重用；128 像素以内的和字形放在一起，不回收（0.11.2）
  - SVG 按 alpha 着色（与 GPUI 一致），镂空只能靠不画，不能靠白色填充遮住
- [x] 元素：`svg(source)`（颜色默认继承文字颜色）、`canvas(paint)`（绘制回调里直接输出图元）；`Window::paint_path` / `paint_svg` / `paint_underline`（可画波浪线）
- [x] 文字装饰：`TextStyle` 加 `underline` / `strikethrough`，`Div::underline()` / `line_through()` 由子孙继承；位置和粗细取自字体，回退字体拆开的相邻区段合成一条线
- [x] 展示页：侧栏图标、统计卡片折线、装饰线示例，离屏截图验证

### MVP 之后：图片 ✅

- [x] `image` 包：Wuffs 在 C 里解码成 RGBA8、转预乘 alpha、2x2 盒式滤波生成 mipmap 链；一边超过 4096 的图片从 mip 链里第一个不超限的层开始用
- [x] GPU：新图元 `ImageSprite`，每张图片一张独立纹理（不受 1024 图集页限制），按原分辨率上传一次，三线性采样缩放；着色器采样后还原预乘颜色，半透明边缘没有暗边
  - 解码耗时（1920x1280 的 JPEG）：Wuffs 约 10 ms，原先的 moonimage 在 release 下约 75 ms；CPU 缩放一次约 35 ms，所以改尺寸交给 GPU，不重新缩放
  - 读文件和解码都在后台线程上进行，主线程不等待（见“后台线程”）
- [x] 元素 `img(source)`：`ImageSource::File` / `Data(key~, bytes~)`；没给尺寸取像素尺寸，只给一边按宽高比算另一边；`object_fit`（Fill / Contain / Cover / ScaleDown / None，默认 Contain）；`rounded` 用圆角内容遮罩裁剪
  - 窗口按来源缓存解码结果，解码失败也记下原因（`Window::image_error`），不每帧重试；默认在窗口存活期间一直保留，`Window::release_image` 释放内存和纹理，还在解码的会被取消
  - 加载超过 200 ms 才显示 `loading` 给的元素（与 GPUI 的 `LOADING_DELAY` 相同），很快就加载完的图片不会先闪一下加载提示；解不出来显示 `fallback` 给的元素；`ImageSource::Rgba` 不经过解码，当帧就能画
- [x] 展示页标题栏加圆形头像（程序生成的渐变图编码成 PNG 再解码），离屏截图验证

### MVP 之后：后台线程 ✅

- [x] `background` 包：C 写的任务线程池（CPU 核数减一，1 到 4 个线程），任务队列、取消和结果通道都在 C 里
  - 工作线程上只跑纯 C 函数，不碰 MoonBit 对象：MoonBit 的引用计数不是原子操作，官方还没有多线程方案。输入在创建任务时复制进 C 内存，结果由主线程取回后再转成 MoonBit 对象
  - 其他包的 C 代码通过 `background.h` 的 `gpui_bg_job_new` 创建任务，并提供取结果的函数（例如 `@image.take`）
- [x] `App::spawn_background` / `Context::spawn_background`：任务完成后在主线程的一次更新里调用回调；`BackgroundTask::cancel` 取消任务，实体已经释放时丢弃结果
  - 窗口程序里，工作线程通过 CFRunLoopSource 唤醒主线程，平台层在事件循环空闲前用 `poll_background` 交付结果；离屏渲染和测试用 `wait_background` 等待
- [x] 验收
  - 压力测试：多个工作线程同时解码，每张图都和同步解码的结果相同
  - ThreadSanitizer：`background`、`image` 的测试在 TSan 下没有报告；故意去掉一处加锁后 TSan 能报出数据竞争，说明插桩确实生效。编译参数要写在 `moon.pkg` 的 `options(link: { "native": { ... } })` 里（`stub-cc-flags`、`cc-flags`、`cc-link-flags`），写在顶层会被忽略
  - 实机窗口：连续加载、释放 200 张图片用时约 3.3 s，每次交付都靠唤醒；去掉唤醒后，4 s 内连 25 张都没加载完
- [x] `vendor/window` 的定时唤醒：移植版把 winit 的 `CFRunLoopTimer` 换成了“设定时间时立刻唤醒一次”，空闲窗口里 `request_frame_at` 请求的重绘不会按时发生，`img` 的加载提示和光标闪烁都受影响。补回 timer 后，每 500 ms 请求一帧的探针在 10、515、1020、1524 ms 各画了一帧，之后进程保持空闲

### MVP 之后：动画 ✅

- [x] `with_animation(element, id, Animation, animator)` / `with_animations`（几段依次播放），与 GPUI 相同：每帧按进度 `t`（0 到 1，经过缓动）调用 `animator` 生成元素
  - `Animation::new(毫秒)`，`repeat()` 循环，`with_easing` 设缓动；缓动函数 `linear` / `quadratic` / `ease_in_out` / `ease_out_quint` / `bounce` / `pulsating_between`
  - 开始时间按全局元素编号（父元素的 `id` 路径 + 动画 `id`）跨帧记住；某一帧没画到就丢掉，下次出现从头播放。为此 `Div::request_layout` 也压编号栈，子元素在布局阶段就能拿到完整路径
  - 没播完时每帧调用 `Window::request_animation_frame`，播完不再请求，窗口回到空闲
- [x] 不透明度：`Div::opacity`，作用于元素本身、阴影和子元素，嵌套时相乘，不影响布局和命中
  - `Scene::set_opacity` 在插入图元时乘到颜色的 alpha 上，为 0 时直接丢弃图元；彩色精灵和图片加 `opacity` 字段，GPU 实例各多一个 `vec4`
- [x] 展示页：标题旁的“实时同步”标记，绿点按呼吸节奏明暗变化（循环动画 + 不透明度）
- [x] 验收
  - 离屏、时钟由测试控制：t = 0 / 400 / 800 ms 时绿点 alpha 为 0.3 / 0.65 / 1，像素和 sRGB 空间混合算出的值一致，截图里能看到明暗变化
  - 实机窗口 60 或 120 帧/秒（随显示器和窗口状态变化）。稳态 CPU（启动 5 s 后取 10 s 内各线程 CPU 时间之差）多次测量在 24% 到 38% 之间（release，主线程 20% 到 30%）；只有一个呼吸点的最小视图约 13%（主线程约 6%）；没有动画时为 0
  - 主线程不在等待的时间（`sample` 采样）：`render_root`（建树、布局、预绘制、绘制）约 45%，CoreAnimation 取 drawable（`-[CAMetalLayer nextDrawable]`，系统代码）约 37%，wgpu 结束编码、提交和场景编码上传约 15%，AppKit 事件分发约 3%
  - 真实窗口里 `render_root` 每帧约 1.6 ms，热循环（frame_bench 连续重画）只要 0.22 ms。两边逻辑完全相同，布局节点都没有改动；离屏连续重画、每帧前睡 8 ms 也会慢到约 1.8 ms，所以差距来自帧之间的睡眠：醒来时缓存和 CPU 频率都是冷的。frame_bench 因此加了按 120 帧/秒节奏测的一项
  - 原先记的“约 37%”是启动后 4 s 读的 `ps %cpu`（从进程启动算起的衰减平均，混进了启动开销）；之后改成的“元素树每帧只占 0.22 ms”用的是热循环的数字，同样不对
  - 加了 view 缓存后（见“view 缓存”），展示页动画时同样的测法降到约 24%（主线程约 17%）

### MVP 之后：虚拟列表 ✅

- [x] `uniform_list(container, scroll, item_count, item_height, render)`，与 GPUI 的 `uniform_list` 相同：等高的行，每帧只调用 `render(start, end)` 构建滚到可见范围里的行
  - 现在的做法（见“表格和列表的滚动性能”）：容器只登记一个布局节点，高度是 `行数 x 行高` 加内边距；预绘制时按裁剪区域和滚动偏移算出看得见的行，每行单独布局（`layout_as_root`，按行号跨帧保留），按 `内容顶边 + 行号 x 行高 - 偏移` 放置。滚动不改任何布局样式
  - 容器里只能放行，别的子元素放在列表外面
- [x] 展示页“最近活动”改成虚拟列表。下面的验收用的是 1 万行；之后改成 200 行：1 万行时内容高约 58 万 px，滑块按比例每滚约 34 行才移动 1 px，看起来像不跟着滚
- [x] 验收
  - 测试：只构建可见范围里的行、滚动后的行位置和滚动范围、边框和内边距下的位置、`max_h` 限高、没有行时不调用 `render`
  - 离屏：经真实的滚轮事件路径滚到底，最后一行（第 10000 行）正好贴着列表底边，不需要补画
  - frame_bench（release）：列表从 20 行变成 1 万行后，重建一帧 0.27 → 0.22 ms，整树重新布局 1.34 → 1.02 ms

### MVP 之后：view 缓存 ✅

- [x] `cached_view(entity, style)`，与 GPUI 的 `AnyView::cached` 相同：视图没有变化时不再调用 `render`，也不再布局、预绘制和绘制，直接重放上一帧录下的输出
  - 缓存视图在外层布局里是一个按 `style` 定尺寸的叶子节点，内容按这个尺寸单独布局（`layout_as_root`）：`style` 必须不靠内容就能定出尺寸，内容根元素一般用 `size_full()`。每个缓存视图有自己跨帧保留的布局树
  - 沿用条件：视图和它里面渲染过的视图都没有 `notify`；没有整窗刷新；里面请求的定时重绘没到时间；位置尺寸、裁剪区域、继承的文字样式、不透明度、缩放和元素编号路径都和上一帧相同
  - 录制和重放：场景图元（`Scene::mark` / `record_since` / `replay`，重放时不再乘不透明度）、命中区域、鼠标监听、键盘分发节点（父节点按相对位置重接）、Tab 停靠点、输入处理器、渲染过的视图、动画状态、定时重绘请求，以及用到的文字排版（`TextSystem::retain_usage`，否则两帧后被回收，下次重画要重新塑形）
  - 命中区域编号改成跨帧递增：重放的监听者拿着旧编号，仍能对上重放的命中区域
  - `refresh()` 是整窗重画（焦点变化、改尺寸、图片解完）；`notify` 和定时重绘只让相关的缓存视图失效。悬停、按下、滚动原先也走 `refresh()`，后来改成只让所在的视图失效（见 Agent 聊天的“资源占用”）。缓存视图嵌套时，外层沿用时把里面的录制一起留到下一帧
  - 布局变化让重放的命中区域悬停状态改变时（上层的东西盖上来或挪开），重放的悬停样式会旧一帧，下一帧让所在的视图重画纠正
  - `Div` 的预绘制阶段也乘上不透明度，缓存视图在预绘制时就能拿到绘制时的不透明度
- [x] 展示页拆成侧栏、统计卡片、最近活动、笔记四个缓存视图，标题栏的呼吸点留在根视图里；统计卡片那一行按原来的内容高度写死为 117 px
- [x] 验收
  - 测试：沿用时不再 `render`、图元和点击照常；自己或里面的视图 `notify` 后重画；整窗刷新、改窗口尺寸、位置变化时重画；定时重绘没到时沿用并重新请求、到时重画；动画播放时每帧重画、播完后沿用且状态不丢；Tab、焦点路径和动作走重放的分发树；外层不透明度变化时重画；遮挡导致悬停过时后下一帧整窗重画；嵌套缓存视图；场景录制重放的批次合并和不透明度；文字排版的使用记录
  - 离屏：拆分前后七张白底卡片的位置尺寸完全一致，截图一致；经真实滚轮事件把缓存视图里的活动列表滚到底，一帧画出第 10000 行
  - frame_bench（release，改动前后的版本在同一时段交替各跑两轮）：全部重画 0.22 → 0.23 ms（连续）、1.5 → 1.5 ms（按 120 帧/秒节奏），录制开销在噪声范围内；只重画根视图 0.11 ms（连续）、约 0.26 ms（按节奏）；整树重新布局 1.25 → 0.9 ms
  - 实机窗口（同样交替各两轮）：动画展示页稳态 CPU 37% → 24%，主线程 30% → 17.5%

### MVP 之后：消息流和子进程 ✅

- [x] `@background.Stream`：C 线程不断推送消息，主线程按顺序取走；每条消息都唤醒主线程事件循环，`App::listen` / `Context::listen` 在事件循环空闲前交付，流结束时带上结束码
- [x] `process` 包：`posix_spawnp` 启动子进程，标准输入、输出、错误各接一根管道；一个 C 线程用 poll 同时读输出和错误，按行推进两个消息流，子进程退出后以退出状态结束
  - 子进程自成进程组，`kill` 连同它启动的进程一起结束；读线程先用 `waitid(WNOWAIT)` 等到退出、记下“已退出”再回收，pid 被复用后不会发错信号
  - `Child` 被释放时只关闭标准输入，不结束子进程。MoonBit 在最后一次使用后就释放对象，调用方常常只留着输出流；一开始做成释放就结束子进程，测试里的子进程都被提前杀掉了
- [x] 验收：消息流和子进程的单测（按行、最后一行没有换行、20 万字节的一行、标准输入 UTF-8、工作目录、启动失败、kill、释放后关闭标准输入）；`background`、`process` 的测试在 ThreadSanitizer 下没有报告
- [x] 写标准输入不阻塞：第一次写入时启动写线程，`write` 把数据复制进队列就返回，写线程按顺序写进管道；`close_stdin` 和对象释放都等队列写完再关。写失败（子进程退出、管道断开）记下错误，之后的写入报错。验收：子进程等标记文件出现才开始读，主线程先写 1.2 MB（远超 64 KB 的管道缓冲区）再建标记文件，三行按顺序完整读到

### MVP 之后：平台输入（剪贴板图片和文件、拖放、通知）✅

- [x] 剪贴板图片和文件：`App::read_clipboard_image`（统一成 PNG 字节：已是 PNG 的原样返回，TIFF、JPEG 等按剪贴板声明的顺序转成 PNG）、`App::read_clipboard_files`（访达里复制的文件路径）；平台层在 `macos_native.c` 里用 NSPasteboard 读（`moonbit-community/clipboard` 只有文字），经 `App::set_clipboard_media` 注入，测试里可以换成假的
- [x] 拖放文件：窗口库已有 `DragEntered` / `DragMoved` / `DragDropped` / `DragLeft`（`draggingUpdated` 带位置，不用补窗口库）；`Window::dispatch_file_drop(FileDropEvent)` 分发，位置同时更新 `mouse_position` 和悬停；`Div::on_drop` 只交给鼠标下最内层登记了回调的元素；`Div::drag_over` 是拖文件经过时的样式，拖文件期间 `hover` 不生效；`Window::dragged_files` 给“松开以添加”之类的提示用；缓存视图重放放下回调
- [x] 窗口前台状态：`Window::is_active` / `set_active` / `observe_active`，平台层按 `Focused` 事件更新，创建时取 `has_focus`
- [x] 系统通知、Dock 角标和跳动：`@platform.notify` / `set_dock_badge` / `request_user_attention`，经 `App::set_desktop` 注入后可用 `App::show_notification` / `set_dock_badge` / `request_attention` 调用，测试里默认什么也不做
  - 通知用 `osascript` 发，标题和正文作为脚本参数传入，不用转义；通知显示在“脚本编辑器”名下。没做 `UNUserNotificationCenter`：它要签名的 .app 和授权弹窗，这里无法验证
- [x] 验收（`examples/platform_input`）：真实窗口里在后台点按钮读剪贴板，PNG / TIFF / JPEG 都读成 300x200 的 PNG，两个文件（含中文文件名）的路径、纯文字时没有图片；角标设置和清除经程序坞的辅助功能属性确认；切到别的应用后窗口显示“不在前台”、通知和跳动照常触发，切回来恢复；`usernoted` 日志里能看到 `osascript` 的通知连接
  - 拖放：没有用真实指针从访达拖（后台的 computer use 做不了跨应用拖动，也不该抢用户的指针）。用注入的动态库给窗口发假的 `NSDraggingInfo`（走窗口的 `draggingEntered:` 等入口，经窗口代理进窗口库），截图确认：文件进入后提示变成“松开以放下 2 个文件”、移进放置区高亮、放下后列出两个路径和位置 (380, 150)、再进入再离开后恢复

### 动画移植：gpui-kit Base Motion 和变换 ✅

- [x] 按 id 跨帧保存的元素状态（`element_state.mbt`）：原来动画专用的两张表推广成通用的，过渡、弹簧、关键帧、进出场、依次播放、展开都存在这里；缓存视图沿用时重放状态的键
- [x] 视图在元素编号路径里加一段实体编号（同 GPUI 的 `ElementId::View`），同一种视图的几个实例的按下、动画状态不再混在一起
- [x] 移植 `gpui_base::motion`：`Easing`（CSS 关键字、`cubic-bezier`、`steps`、`linear()`）、`Timing`、`Window::transition` / `TransitionState`（CSS 式反向缩短）、`Window::spring`（gpui-ce 的解析解，保留速度）、`Keyframes` / `Discrete`、`Presence`、`Sequence`、`Stagger`、`motion_reveal`。MoonBit 没有 `Any`，可动画的值通过 `Animatable` 拆成 `Double` 分量存储，弹簧按分量求解
- [x] 减少动态效果：`App::reduce_motion`，平台层启动和窗口回到前台时读 `accessibilityDisplayShouldReduceMotion`；原有的 `with_animation` 也遵守（只播一次的停在终点，循环的停在起点）
- [x] 仿射变换：图元带局部到窗口的变换和变换后的裁剪，着色器在局部坐标里算圆角、边框和遮罩（抗锯齿带按屏幕像素宽），变换后的精灵按预乘颜色双线性插值；`Window::with_transform` 让命中区域按变换后的形状命中、鼠标监听收到局部坐标、输入法候选窗位置跟着变换；推迟绘制的元素保留原位置的变换；缓存视图的条件里加上外层变换
- [x] `Div::translate` / `scale` / `rotate` / `transform` / `motion_transform`，以元素中心为原点，不影响布局
- [x] 测试：移植 gpui-kit 的缓动、时间轴、过渡、关键帧、进出场、依次播放、弹簧测试，另加多分量弹簧、元素状态丢弃、视图实例隔离、`with_animation` 减少动态效果；变换的几何、离屏像素（平移缩放、旋转抗锯齿、窗口裁剪、遮罩随旋转、精灵双线性）、命中测试和事件坐标
- [x] 验收（`examples/motion`）：离屏用假时钟截取“全部演示”后 0、120、400、1400 毫秒的画面，各面板的中间状态正确；真实窗口里旋转卡片后，点旋转后的形状内、原矩形外的位置计数加一，点原矩形转走的角不计数

### 动画补齐：尺寸、列表、共享元素 ✅

0.14.0 发布，用法见 [README](../README.md#9-动画与定时器)。

- [x] 编号可以不写，默认用调用处的源码位置（上面两节里的 `id` 参数都挪到了末尾）；两处动画在同一帧里共用状态时打印源码位置
- [x] 播完回调 `on_finish`、弹簧的初速度 `velocity`、起始值 `from`、`repeat_synced`、`with_max_fps`
- [x] `Div::transition`：状态样式切换和换颜色时，背景、边框、文字颜色平滑变化
- [x] `animate_size`、`animated_list`、`shared_element`，后者跟着 `kit` 的 `Navigation` 的转场和侧滑返回走
- [x] 验收：假时钟测试各阶段的位置、不透明度和裁剪；iOS 模拟器连拍、浏览器里点击看过转场，Android 和鸿蒙只构建过

### 组件库移植：gpui-kit 主题和基础组件 ✅

- [x] `ui` 补的基础能力
  - 状态样式（`hover` 等）可以改文字颜色，传给里面继承颜色的文字和图标；组悬停、组按下（`group` / `group_hover` / `group_active`）；`on_hover`
  - 按 id 跨帧保存的任意状态（`KeyedState` + `use_keyed_state`）和焦点句柄（`use_focus_handle`）
  - `:focus-visible`：`FocusHandle::is_focus_visible`，获得焦点并且最近一次输入来自键盘
  - 系统外观：`Window::appearance` / `observe_appearance`，平台层开窗时读、`ThemeChanged` 时更新
  - `top_full`、按比例的宽高和位置（`w_relative`、`left_relative` 等）
- [x] 圆角不超过短边的一半（与 CSS、GPUI 相同）：矩形、阴影、内容遮罩在场景里夹住。原先给 9999 的圆角（`radius_full`）时整个图元画不出来
- [x] 主题：140 个配色令牌和推导规则、Tailwind 调色板、默认浅色和深色主题由脚本从 gpui-kit 的 `schema.rs`、`default-theme.json`、`default-colors.json` 生成；颜色运算（HSL、Oklab 混合、加深变浅）和颜色写法解析（`#rgb` 到 `#rrggbbaa`、`neutral-200`、`neutral-200/60`）；`Theme::change` / `follow_system`
- [x] 组件：Button / ButtonGroup、Checkbox、Radio / RadioGroup、Switch、Slider、TabBar、Popover、提示气泡、Accordion、Alert、Badge、Tag、Kbd、Separator、Progress、Skeleton、Spinner；尺寸（`Size`、`rem`）、焦点环、弹层 / 通知 / 凸起控件的阴影；`kit::setup` 登记键盘操作；`input_style` 给 `TextInput` 套主题
  - 弹出框“点外面关闭”要排除按在触发元素上的那一下，否则先关再被切换打开。`is_group_hovered` 只在绘制阶段有效，事件里拿不到，所以改成绘制时记下触发元素的范围
- [x] chicle 补丁：伸缩后重求交叉轴尺寸改成变小时也更新；折行容器求尺寸时不再按整个容器的交叉轴尺寸拉伸测量子项。原先展示页里“小标题 + 折行的一行控件”被撑得很高，每个标签和容器一样高
- [x] 验收
  - 测试：颜色解析，默认主题的基础色和推导，快捷键写法；按钮的回车 / 空格，禁用按钮不进 Tab、挡住点击；半选复选框的下一个状态，开关的空格；单选组方向键跳过禁用项、到头绕回、焦点跟着走；滑块方向键按步长并夹在范围内，点击和拖动按位置取值；按钮组单选 / 多选；弹出框点触发元素切换、点外面关闭；圆角封顶；折行容器的高度
  - 离屏截图（`snapshot ... kit / kit-dark / kit-interact`）：浅色、深色展示页；经真实输入路径打开的弹出框、提示气泡、键盘焦点环
  - agent_chat 用改动前、后的 chicle 和场景代码离屏渲染同一段对话（含右面板打开的窄布局），像素完全一致
  - 真实窗口（computer use 后台操作）：按系统外观以深色打开；点按钮计数、勾选复选框（“全选”随之从半选变成选中）、开关、点滑块取值都生效；右上角开关切到浅色主题，各控件状态保留
- 和 gpui-kit 的差别（第一批）：背景只有纯色；弹出框和提示气泡不按窗口边缘翻转；标签栏的选中标记不滑动；滑块只有横向单值；没有移植对话框、菜单、下拉选择、表格等。都在下面的第二批里补上

### 组件库移植第二批：完整移植，不做简化 ✅

- [x] `ui` 补的框架能力（都按 GPUI 的语义移植，附 GPUI 的测试）
  - 渐变背景（sRGB / Oklab 线性渐变，矩形和路径都能用，路径按精确几何范围算）
  - 弹层定位 `Positioner`（八个锚点、翻转、收进窗口、箭头）、`Div::focus_trap`、`deferred` 优先级、`Window::viewport_size`
  - 焦点事件（`on_focus` / `on_blur` / `on_focus_in` / `on_focus_out` / `on_focus_lost`、`focus_lost_restore_target`）、`Window::propagate`、`NoAction`、按动作反查绑定、键盘分发树双缓冲（渲染期按上一帧查）
  - 按键上下文：`KeyContext`（含 `key=value`）和谓词（`!`、`==`、`!=`、`&&`、`||`、`>`、括号），没有上下文的绑定按 GPUI 排在最深一层
  - 带类型的拖放（`DragType[T]` 代替 `TypeId`）：`on_drag` / `on_drag_move` / `drag_over` / `group_drag_over` / `on_drop` / `can_drop`，系统文件是 `ExternalPaths` 类型的拖动
  - 全局布局方向和逻辑样式（`ps` / `pe`、`ms` / `me`、`inset_s` / `inset_e`、`flex_row_dir` 等），`@platform.run` 按系统语言设置
  - 横向滚动（`overflow_x_scroll` / `overflow_scroll`、`ScrollHandle` 的 x 轴）
  - 文字：`text_left` / `text_center` / `text_right`、`whitespace_nowrap`、`text_ellipsis`；推迟绘制按原位置继承文字样式
  - `TextInput`：`set_placeholder`、从右往左时方向键按视觉移动、光标到边和无事可做时按键向外传（与 gpui-kit 的 `cx.propagate()` 相同）
  - Tab 顺序（GPUI 的 `TabStopMap`：按分组路径、`tab_index`、绘制顺序）：`FocusHandle::tab_index`、`Div::tab_index` / `tab_stop` / `tab_group`，焦点陷阱和缓存视图都按它；`Window::prevent_default`（鼠标按下不取焦点、不显示按下样式）
  - chicle 补丁：百分比 `flex-basis` 在主轴尺寸不确定的容器里按内容算
- [x] 组件：Popover、Tooltip、Alert、Kbd、Label；TabBar 六种样式（滑动标记、溢出菜单、右键菜单）；Slider（竖向、范围、对数）；Dialog、AlertDialog、Root；PopupMenu、DropdownMenu、ContextMenu、AppMenuBar；Select、Combobox、List；DataTable、Table；基础控件对照参考补齐（Accordion、Checkbox、Radio、Switch、Progress、Badge、Tag、Separator、Spinner、Button / ButtonGroup），新增 Toggle / ToggleGroup、DropdownButton
- [x] 展示页分八页（`kit_gallery_root` 带根层），离屏截图支持 `kit/<页号>` 截整页
- [x] 验收：gpui-kit 里这些组件和 `base` 的测试移植成 MoonBit 测试，鼠标、键盘都走真实的输入路径；各页浅色、深色、从右往左的离屏截图
- 和 gpui-kit 的差别
  - 弹出框和右键菜单碰到窗口边缘默认翻到另一侧（gpui-kit 只平移进窗口），`Popover::flip(false)`、`ContextMenu::fit(Snap)` 和它一致
  - 没有无障碍树：组件上的角色、标签、选中状态存着但没人用
  - MoonBit 没有析构：弹层登记按帧失效，代替 gpui-kit 里随 drop 注销
  - 滚轮事件没有触摸阶段、没有行和像素之分：`ScrollableMask` 每个事件按主导轴判断，而不是按整个手势
  - 系统文件放下时以平台送来的路径为准（GPUI 的放下事件不带路径，用拖进时的）
  - 多行 `TextInput` 按回车交给外层、Shift+回车换行（gpui-kit 的输入框只有 `submit_on_enter` 时才这样）

### 表格和列表的滚动性能 ✅

- 原因：chicle 只有布局根能沿用上一帧的布局结果（`can_use_node_layout_cache` 要求最多一个子节点、原点在 0），窗口的元素树共用一棵布局树，任何节点的布局样式一变就整树重排。表格滚动时改行容器的 `top` 和单元格的 `left`，于是每滚一帧都重排整个窗口；采样显示滚动时 99% 的帧时间在 chicle 布局里
- [x] `ui`：`AnyElement::layout_as_root` 加 `LayoutRoot` / `LayoutRoots[K]`（与 GPUI 的 `layout_as_root` 相同：一棵子树单独布局，布局树跨帧保留）；列表、缓存视图、`motion_reveal` 原来各自换布局树，都改用它；布局树没有任何变化时不调用 chicle
- [x] `uniform_list` 按 GPUI 重写：容器只登记一个布局节点，预绘制时构建看得见的行，每行单独布局，按滚动偏移放置；`Div::lazy_children` 是同一个钩子（GPUI 的 `Interactivity::prepaint(content_size, f)`）
- [x] kit：`v_virtual_list` 按 gpui-kit 的 `virtual_list.rs` 重写；表格的表体改用 `uniform_list`，每行看得见的可滚动单元格合成一个布局叶子，预绘制时逐格单独布局、按横向偏移放置（gpui-kit 的 `TableRowCells`）；回弹在预绘制时平移
- [x] 验收
  - 测试：用计数的测量叶子证明，滚不到一行时整个窗口没有任何测量，滚过一行只测新露出来的那一行；横向跨过列边界只测新露出来的那一列；冻结行、固定列不受滚动影响
  - 离屏：表格页（浅色、深色、从右往左）、组合框页和改动前逐像素一致；showcase 逐像素一致；下拉选择页只有两个列表的滚动条滑块不同（分区尾部的占位，见下）
  - table_bench（release，ms / 帧）：

    | 场景 | 改动前 | 改动后 |
    |---|---|---|
    | 单独一张表格（一万行、30 列）：整页刷新 | 1.2 | 1.17 |
    | 纵向滚轮，每帧 2 / 8 / 40 / 400 像素 | 8.28 / 8.66 / 11.53 / 14.57 | 1.25 / 1.32 / 1.66 / 5.73 |
    | 横向滚轮，每帧 8 像素 | 11.03 | 1.35 |
    | 展示页表格页：整页刷新 / 第一帧 | 4.32 / 413 | 2.8 / 76 |
    | 一万行表格滚 40 像素 / 主表格滚 8 像素 / 主表格横向 8 像素 | 23.9 / 40.06 / 12.72 | 4.35 / 2.95 / 1.35 |
    | 一万项的下拉选择弹出列表，每帧 2 / 8 / 40 / 400 像素 | 0.63 / 1.59 / 3.29 / 3.46 | 0.16 / 0.16 / 0.22 / 0.96 |

  - 每帧滚 400 像素还要约 5.7 ms：每帧露出约 12 行新内容，要逐格布局、测量文字
  - 展示页一万行表格滚动比整页刷新慢约 1.5 ms：表格上方的说明文字（“可见行 a–b”）每次滚动都变，引起整页重排
- [x] 布局节点按元素编号跨帧对应：有 `id` 的元素按编号路径的哈希认回上一帧的节点，没有编号的按同一个父节点里的位置认。原先按整帧的登记顺序对应，插入或删掉一个元素，后面所有节点都被当成变了，文字全部重新测量，chicle 的尺寸缓存也作废；现在只有插入处到根的那条路径重新计算。编号的序列和上一帧相同时（大多数帧）按顺序直接配对，不查哈希表；同一帧里编号重复时第一个按编号认，其余按位置认
  - chicle 补丁：位于原点、只有一个子节点的容器缓存的整次布局结果，只在子树还是那一次排出来的样子时才沿用（子树在别处排过、或按别的约束量过尺寸后作废）。按编号对应以后挪动的子树不再标脏，更容易碰到这个原有的错误
  - 测试：插入和删除（有编号、没编号）、有编号的兄弟换顺序、移到别的父节点下、一个父节点里插入不影响另一个父节点、编号重复时和新建窗口的布局结果一致，以及 `LayoutRoot` 和缓存视图里的同样情形；chicle 的两个回归测试
  - 离屏：showcase、todo、motion、组件库 8 页、深色、从右往左、kit-interact 和改动前逐像素一致
  - table_bench（release，ms / 帧，括号里是每帧的文字测量次数）：表格页切换加载中 6.48 → 4.97（205 → 21）；展开折叠面板 2.07 → 1.92（28 → 0.7）；打开弹出框 2.53 → 2.26（44 → 0）；滚动和整页刷新不变。没有变化的帧上，对应节点约 30–50 µs（表格页 2670 个节点、309 棵布局树）
- 和 gpui-kit 的差别
  - 表头的叶子行和表体一样逐格放置；gpui-kit 用宽度随滚动变化的占位块，在 chicle 能缓存子树之前，占位块的宽度一变就要整窗重排
  - 表格的 Shift+滚轮由表格自己转成横向（gpui-kit 交给平台），滚到头时不再交给外层
  - 回弹见下一节（gpui-kit 的 `ScrollBounce`）
  - 列表的分区尾部按第 0 个分区量出的高度占位，没有尾部的分区也占（与 gpui-kit 相同）

### 滚到头回弹（gpui-kit 的 `ScrollBounce`）✅

- [x] kit：移植 `scroll_bounce.rs`、`overscroll.rs`。触控板拖过边缘时按 tracking 曲线拉出（桌面 0.075，最多 36 px），松手沿弹簧回到 0（响应 502.655 ms）；惯性滚动撞边抛出去再回来；逻辑上的滚动偏移始终夹紧，位移只在预绘制时加上（`AnyElement::prepaint_offset`），回弹的帧不重新布局。触屏参数 `ScrollBounceMotion::touch()`，默认按 `enabled_by_default`（macOS 开），系统“减少动态效果”时不位移
- [x] 接到数据表格（替换原来超出部分乘 0.3 的橡皮筋）、`List`、`v_virtual_list`、下拉选择和组合框的列表；`DataTable::scroll_bounce`、`List::scroll_bounce`、`Select::scroll_bounce` 关掉
- [x] 框架：滚轮事件带 `precise`（触控板 / 按行）和 `touch_phase`（Started / Moved / Ended，与 GPUI 相同：macOS 上取消和惯性滚动都是 Moved）；`vendor/window` 补丁让阶段只取手指的 `phase`。`Window::current_view` / `redraw_view` 让遮罩、回弹只重画所在的视图
- [x] `ScrollableMask` 与 gpui-kit 对齐：`vertical_wheel` 只接按行的滚动；触控板按一次手势锁轴，斜着扫不会中途换轴
- [x] 验收：引擎 15 个测试、`ScrollBounce` 10 个（拉伸曲线和上限、弹簧回到 0 不越过、拖动中反向、惯性撞边只抛一次、按行滚动不拉伸、嵌套、关掉后到头交给外层、减少动态效果、回弹中不重新测量）、列表 / 下拉选择 / 表格各自的回弹；37 个离屏画面和改动前逐像素一致
- [x] table_bench 新增“滚过头回弹”：拉伸的帧约 1.2 ms，松手后 44 帧（约 700 ms）回到 0，每帧 1.2–1.3 ms，和普通重画相同；其余场景不变
- 和 gpui-kit 的差别
  - 关掉回弹的区域照常滚动，到头把滚轮交给外层（gpui-kit 留着）；没有 `ScrollKey` / `paint_scroll_claim`，单独的 `v_virtual_list` 到头也交给外层
  - 计时都用 app 的时钟（gpui-kit 不走滚轮的模式用真实时间）
  - 锁轴的手势间隔 28 ms 取自 gpui-kit `component/src/carousel/state.rs` 的 `SCROLL_EVENT_SEPARATION`
- 没做的：没在真实窗口里用触控板试手感（离屏只能发合成的事件）

### chicle 的节点布局缓存 ✅

- [x] 节点位置相对父节点存（和 Taffy 相同）：没被标脏、请求和上次完整布局相同的节点直接沿用，不再进子树，放在哪里、有几个子节点都一样。原先位置是绝对坐标，只有位于原点、最多一个子节点的容器能沿用，父元素一重排，别的子树都跟着重排。取整按绝对坐标取整每条边、再减去父节点取整后的位置，像素和原先相同
- [x] 缓存的键：容器精确比较。原先的三条放宽（已知尺寸等于缓存量出的尺寸算相同、某一维已知时不比较可用空间、数值近似相等）在随机差分测试里让沿用出来的布局和新建的树不一样（例如网格容器按量出的宽度再排一遍，子项位置不同）。测量叶子保留 Taffy 的前两条，测量函数的约定保证结果不变
- [x] 尺寸请求、隐藏布局重排子树前清掉整次布局的缓存，完整布局排完再存；父节点读的子节点基线跟着尺寸缓存走
- [x] 验收：chicle 1836 个测试（新增 `tree/final_layout_cache_wbtest.mbt`），`ui/layout_keyed_test.mbt` 加窗口树和 `LayoutRoot` 里挪动没变的子树；随机差分测试 1499 个种子（flex / block / grid 混合，改样式、换父节点）：沿用和新建只剩 17 处不一致，都在 3 个种子里、改动前原样就有（见“其余待做”的百分比尺寸）；37 个离屏画面、agent_chat 截图逐像素一致
- [x] table_bench（release，ms / 帧，和改动前交替各两轮）：一万行表格滚 40 像素 4.27 → 3.5；切换加载中 4.1 → 3.4；开关条纹 3.6 → 2.8；折叠面板 1.9 → 1.23；弹出框 2.15 → 1.23；表格页整页刷新 2.8 → 2.6；其余滚动不变
- 没做的：frame_bench“只重画根视图”0.11 → 0.13 ms、“每帧改窗口宽度”多约 0.02 ms（每次完整布局都要存一条缓存）；一万行表格滚动仍比整页刷新慢约 0.9 ms：外层内容尺寸一变，子节点拿到的可用空间就变，精确比较下要重排

### 文字测量和 GPUI 对齐 ✅

- [x] 宽度不确定（min-content、max-content）时文字不折行，截短也只在宽度已知或确定时生效（GPUI `elements/text.rs`）：flex 行里文字的最小内容宽度等于完整宽度，容器要加 `min_w(0.0)`（GPUI 的 `min_w_0()`）、`overflow_hidden` 或确定的宽度才会被压窄、折行。`TextInput` 多行同样
- [x] chicle 补丁：flex 子项最终布局给测量叶子传最终的主轴尺寸（和 Taffy 相同）。原先尺寸没变时传“未知”加容器宽度，放不下又缩不窄的文字按容器宽折成几行，行高却还是一行；现在最终布局命中尺寸缓存，文字测量次数约减半（单表滚 8 像素每 200 帧 1100 → 550，切换加载中 4177 → 约 2750）
- [x] 列表、虚拟列表量样本行改回 gpui-kit 的 min-content
- [x] kit 组件逐层对照 gpui-kit 源码：button 补内容容器（`w_full().min_w(0.0).overflow_hidden().whitespace_nowrap()`）；checkbox、radio 的标签照 gpui-kit；select、combobox 内层补 `whitespace_nowrap()`；表头去掉多出的一层；表格行、横向滚动区、dialog、tag、tabs 滚动区、app_menu_bar 菜单项删掉多余的 `min_w(0.0)` / `flex_none()`
- [x] 自己的示例（showcase、motion、组件库表单、agent_chat 消息气泡）加 `min_w(0.0)`，画面不变
- [x] 验收：37 个离屏画面、agent_chat 18 张截图逐像素一致；缩到 0.8 倍只有单选组一个标签从 3 行变 2 行（gpui-kit `radio.rs:261` 的 `w_full()`），缩到 0.6 倍 showcase 和组件库的表头按 GPUI 的行为溢出、不再折行；测试覆盖最小内容宽度等于完整宽度、flex 行里不加 `min_w(0.0)` 溢出加了折行、截短只在宽度确定时生效
- 和 gpui-kit 的差别
  - 图标上多了 `flex_none()`（accordion、select、combobox、spinner）：图标定尺寸，结果相同
  - button 的内容容器原先用 `w_full()`，已改回 gpui-kit 的 `size_full()`（见下一节的百分比尺寸）
  - `Popup`、`DropdownMenu` 的根原先多了 `.flex().flex_none()`，已改回 gpui-kit 的块级 `div().id(id)`（GPUI 的 `div()` 默认 `Display::Block`，gpui-pre 0.3.15 `style.rs:774`）：放在纵向容器里时触发元素占满一行，和 gpui-kit 在 GPUI 下相同；展示页里嵌套弹出框的里层照 gpui-kit 的 story 放进横排。用 Taffy 0.15.0（gpui-pre 0.3.15 锁定的版本）跑同样的树核对过：块级容器放在 flex 行里宽度按内容、放在纵向容器里撑满，两种情况和 `ui` 的结果相同（`ui/layout_test.mbt`）

### chicle 的百分比尺寸 ✅

- [x] 百分比按父节点的尺寸解析（Taffy 的 `parent_size`），不再按上一层传下来的可用空间：父节点在这一维的尺寸由内容决定时百分比当作 auto；单行容器里被拉伸的子项按拉伸后的尺寸算。原先折行容器里落在第二行的子项按整个容器的可用高度算，button 内容容器用 `size_full()` 时没有固定高度的“链接”“文字”按钮会变高 12 px；量尺寸和最终排版算出的百分比也不一样
- [x] 两处缓存修复：量自动最小尺寸时临时清掉主轴尺寸量出的结果不再进尺寸缓存；每个有子节点的节点都记自己的基线并随缓存存取
- [x] 验收：随机差分测试收进 chicle（`tests/regression/cache_reuse_random_test.mbt`，1499 个种子、每个改 7 轮），带缓存的树和新建的树改前有 3 个种子不同（139、803、1013），改后全部相同；`percent_in_indefinite_parent_test.mbt` 4 个；button 改回 `size_full()` 后 37 个离屏画面、agent_chat 截图逐像素不变

### 和 Taffy 0.15.0 对齐

GPUI 用 Taffy 0.15.0（`gpui-pre` 0.3.15 锁定的版本和 feature 列表），关掉 Taffy 的取整、布局后自己按设备像素取整。对齐的范围是 GPUI 的 `LayoutStyle::to_taffy` 能表达的样式；内容尺寸（`content_size`）不在内：GPUI 的 `div` 按子元素的边界自己算（`div.rs:2092`），`ui` 也不读。

- [x] 差分测试：`tools/taffy_conformance`（按种子生成 GPUI 能表达的随机布局树，Taffy 算期望值，逐节点比较不取整的位置和尺寸，带缩小、归类工具）；chicle 测试包 `tests/taffy_conformance` 收 300 个用例，不一致的用例记成快照，目标是空列表
- [x] 块级：按 Taffy 的 `block.rs`、`oof.rs` 重写（外边距折叠、水平 `auto` 外边距、百分比、第一基线、绝对定位子元素的静态位置）；`ui` 的 `div()` 改用真正的块级布局，不再按“纵向 flex + 子元素不收缩”模拟。和 GPUI 一样，块级 `div` 上的 `gap`、`items_*`、`justify_*`、`self_*`、`flex_1` 不起作用；`ui` 补了 `mx_auto`
  - kit 空表格的占位按 gpui-kit 改成 `div().size_full()`；agent_chat 的对话列由 `self_center` 改成 `mx_auto`
  - 验收：块级对比用例 328 棵和 Taffy 逐节点相同；37 个离屏画面逐像素不变；agent_chat 三组剧本 31 张截图 30 张逐字节相同，折行的用户气泡宽 598 → 600（Taffy 的结果：块级子元素带 `max_w` 时宽度取上限，原先的 598 只有块级当 flex 时才有）；差分测试快照 214 → 168 个不一致的用例，没有新增；table_bench、frame_bench 不变或略快
- [x] flex、叶子、根布局：按 Taffy 的 `flexbox.rs`、`leaf.rs`、`oof.rs`、`compute/mod.rs` 整体移植。百分比按父节点的尺寸（`parent_size`）解析，和可用空间（折行宽度）分开；测量叶子先扣内边距和边框；`hidden` 也算滚动容器（自动最小尺寸是 0，只看主轴那一维）；flex 里的绝对定位子元素按包含块排，尺寸下限是内边距加边框；根的外边距算进根的位置、宽度自动的块级根占满可用宽度；不换行 flex 的交叉轴间距不算进内容尺寸，`ui/style.mbt` 原样传 `gap`
  - 验收：位置和尺寸与 Taffy 不一致的随机用例（每组 2000 个）：只含块级 270 → 79、只含 flex 1263 → 102、混合 1180 → 821（剩下的主要在网格）；快照 168 → 122 个不一致的用例，新增的 2 个只含网格容器（s1-264、s1-295，旧网格代码遇上新叶子）；37 个离屏画面里 9 个变化，逐个用 Taffy 核对过都是向 Taffy 靠拢：showcase 列里被压缩的定高卡片 54.98 → 54（Taffy 54）、kit 列表搜索头高 28.47 → 28.57（Taffy 28.57）、从右往左的标签栏带负外边距 x -4 → 0（Taffy 0）；agent_chat 三组剧本 31 张截图逐字节相同
  - 代价：整树重新布局变慢，frame_bench“每帧改窗口宽度” 0.58–0.64 → 0.73–0.75 ms，table_bench 折叠面板、弹出框 1.10 → 1.18 ms，其余不变。采样显示文字测量次数没变，多出来的是 chicle 里按 Taffy 的算法多量几次子元素尺寸、多分配临时结构（`compute_child_layout` 自身、块级、`fx_determine_flex_base_size`、缓存查找）
- [x] 网格：按 Taffy 的 `compute/grid/` 整体移植（显式和隐式网格、自动放置、轨道尺寸、宽度不确定时 `fr` 按内容伸展、对齐、绝对定位的子项），百分比按网格区域解析。合并时修了两处：按基线对齐的子项照 Taffy 做一次完整布局、取返回值里的高度和基线（原先只求尺寸、再从节点上读，命中缓存时读到别的请求留下的布局，带缓存的树和新建的树在种子 164、1008 上不同）；求内容尺寸时不看网格自己的 `size`（Taffy `grid/mod.rs:124`）
  - 验收：位置和尺寸与 Taffy 不一致的随机用例（每组 2000 个）：只含网格 1277 → 2、只含块级 79 → 24、只含 flex 102 → 47、混合 821 → 38；快照 122 → 5 个不一致的用例，没有新增；`ui` 没有网格，37 个离屏画面逐像素不变，table_bench、frame_bench 不变
- [x] 移植后剩下的不一致（逐类缩小到最小的树，对照 Taffy 源码改）：flex 父节点给的已知尺寸不再用内边距加边框托底，只托底样式定出的尺寸；flex 里按上下限夹可用空间时只夹确定的值（`AvailableSpace::maybe_clamp`），最大内容不再变成上限；块级流内子元素的可用高度总是最大内容、宽度是去掉横向外边距的内容宽度；块级容器的第一基线取子元素布局报上来的基线（flex 容器只要第一行有子项就有）、含 `position: relative` 的偏移；块级 `align_content` 的 `space-around`、`space-evenly` 放不下时从起点排；块级里绝对定位的子元素先按宽高比补最小尺寸、再用内边距加边框托底，宽度撑满后宽高比定出了高度就不再撑高度。删掉了已经恒为 0 的相对偏移补偿
  - 验收：快照 5 → 0 个不一致的用例（目标达成）；位置或尺寸和 Taffy 不一致的随机用例：混合种子 3、4（各 3000 个）68、76 → 1、0，种子 1 下只含块级 24 → 0、只含 flex 47 → 2、只含网格 2 → 0（各 2000 个）；改完后混合 4 x 3000、块级、flex、网格各 2 x 2000 共 2.4 万个里剩 3 个；37 个离屏画面逐像素不变，agent_chat 三组剧本 31 张截图逐字节相同
  - 剩下的 3 个（缩小后 5 类）不是移植错误：Taffy 用 f32，chicle 用 f64，数学上正好落在阈值上的比较（这一行文字放不放得下、flex 项进不进这一行）两边舍到相反的一侧。例如 `331 * 0.4` 在 f32 下是 132.40001，伸展后文字可用宽度 Taffy 得 126.999985、chicle 得 127.00000000000003，正好 127 宽的一行文字 Taffy 折行、chicle 不折。把文字宽度挪开 0.01 或换个百分比，两边就一致。要消掉只能整个换成 f32，不做；新种子 7、8（混合各 3000 个）全部一致
- [x] 移植的开销：结果不变，只减分配和重复计算。缓存条目直接引用布局输入，测量缓存先比散列；内边距、边框、外边距按节点记下，样式对象和基数相同时沿用；叶子、flex、块级的中间尺寸改成按轴算的数，去掉每个节点的临时闭包、数组和元组；最终布局每一位都没变时沿用原来的对象，遍历栈不再按节点分配
  - 验收：frame_bench“每帧改窗口宽度” 0.74–0.75 → 0.6 ms，table_bench 折叠面板 1.19 → 1.1 ms、弹出框 1.2–1.21 → 1.09 ms，其余场景不变或略快（和 9650f20 交替各跑两轮）；随机差分每个种子的输出逐字相同，另把 3.4 万个用例每个节点的原始输出和改动前逐个比较，没有一处不同；快照 0/300；37 个离屏画面逐像素不变，agent_chat 三组剧本 31 张截图逐字节相同
  - 采样（整树重排的循环）：chicle 占比 55% → 40%，块级 121 → 50、叶子 130 → 39、`compute_child_layout` 226 → 138 个样本；剩下最大的一项是文字测量。还能做的：flex 项的四个中间尺寸仍是不可变的 `Size`，每次更新分配一个（每项每趟约 8 个）

### Agent 聊天（`examples/agent_chat`）

agent 作为子进程运行，通过 ACP（Agent Client Protocol：标准输入输出上的 JSON-RPC 2.0，一行一条消息）对话。omp（`omp --mode acp`）和 OpenCode（`opencode acp`）原生支持 ACP；Claude Code、Codex 经 npm 上的适配器（`npx -y @agentclientprotocol/claude-agent-acp`、`@agentclientprotocol/codex-acp`）连接。每个线程可以挑一个。

界面和功能对标 [T3 Code](https://github.com/pingdotgg/t3code) 和 [Orca](https://github.com/stablyai/orca)，只取“够用”的部分。走 T3 Code 的路线：以线程为中心，新建线程时可选放进独立 worktree（Orca 以 worktree 为中心，概念更多）。两家共同的界面：

- 深色三栏：左侧栏是线程列表（项目标签、标题、分支、状态：运行中 / 要审批 / 完成 / 多久前），中间是对话，右侧是可开关的面板（Diff、文件等）
- 对话：用户消息是右对齐的气泡；每轮先是一行可折叠的“Worked for 2m 14s ›”，收着思考和工具调用（展开看命令和输出），下面是 Markdown 渲染的最终回答；一轮结束有改动汇总卡（“3 changed files +71 −2 · Open diff”）；审批卡带 Allow once / Allow session / Decline
- 输入框：圆角卡片，多行；底行是附件、权限胶囊、模型胶囊、圆形发送 / 停止按钮；回复中再发的消息排队

P0（这一轮的范围）：

框架：
- [x] 弹出层：置顶绘制（`deferred`，画在整棵树之后，不受祖先裁剪，命中区域在最上层，按键冒泡回原位置的祖先），`on_mouse_down_out` 点外面关闭；用于模型 / 权限下拉和菜单
  - 缓存视图里有推迟绘制的元素时，那一帧的录制不沿用（弹出层打开期间所在的缓存视图每帧重画）
- [x] 可拖动的分隔条：`on_drag`（按下开始，移出元素也收到移动，拖动期间光标保持，别的元素收不到事件），光标加了 `ResizeColumn` / `ResizeRow`
- [x] 图标集：`icons` 包，Lucide 1.88.0（ISC 许可）里挑的 42 个图标，`icon(PanelLeft)`；SVG 原样取自 Lucide 仓库的 `icons/` 目录
- [x] 行高不一的虚拟列表：`list(state, style, render)`，与 GPUI 的 `list` 相同，每帧只构建、布局看得见的项
  - 每项按列表宽度单独布局（`layout_as_root`，各用一棵跨帧保留的布局树，画过的项留到下一帧，排版缓存照常命中），先量高度再定位置，同一帧就能排对
  - 滚动位置记成“可视区域顶边落在第几项、离它顶边多远”：上面的项变高（展开、改宽度、流式变长）不会把看着的内容挤走；没画过的项按测过的平均高度估计，只用来画滚动条
  - `ListAlignment::Bottom`：内容不满一屏时贴着底边，滚到最后时跟着新内容走，往上滚就停下，滚回最后又跟着
- [x] 悬停、按下、滚动只让所在的视图重画（与 GPUI 一致）：命中区域、按下的元素、滚轮和滚动条监听都记下绘制它们的视图（`Window::current_view`，推迟绘制的元素记原位置的），状态变了只让这个视图和包含它的缓存视图失效；不在任何视图里、或者上一帧没渲染过时退回整窗重画。焦点变化仍整窗重画（GPUI 也是），别的视图常按焦点改外观
- [x] 定时器 `App::after` / `Context::after`：到点后由 `poll_background` 在主线程调用；平台层按最早的定时器设置事件循环的唤醒时间
- [x] 富文本：`styled_text` 一段里按区间覆盖颜色、字重、斜体、字体族、删除线，行内代码带圆角底色，区间可以响应点击（链接）；`text` 包支持分段样式（`TextRun`）和分段颜色，等宽用 SF Mono，斜体字体第一次用到时才加载
  - 中文没有斜体字形（苹方不带斜体），斜体只对拉丁文字生效
- [x] Markdown 渲染：`markdown` 包，段落、标题、列表（嵌套、有序、任务列表）、代码块（等宽、复制按钮）、引用、表格（按列对齐）、分隔线、脚注；可以不断追加，流式时只重新解析末尾，已定型的块排版命中缓存
  - 代码块按围栏里的语言着色（`highlight` 包，121 种语言，别名 `ts`、`sh`、`yml`、`mbt` 等；不认识的保持原样），高亮结果按代码块缓存，流式追加时已定型的代码块不重算；配色跟着代码块的底色选深色或浅色。基准（`examples/highlight_bench`，release）：1 万行源码整篇高亮 MoonBit 21 ms、TypeScript 16 ms、Python 9 ms；`Highlighter` 按需只算到要看的行，前 60 行约 0.2 到 0.5 ms，之后命中缓存，跳到第 5000 行约 4 到 8 ms
  - 图片 `![alt](地址)` 单独占行显示：绝对路径、`file://`、相对 `base_dir` 的本地文件直接显示，`http(s)` 等由调用方的 `resolve_image` 钩子给出图片来源；宽度不超过容器、保持宽高比、不放大（`Img::shrink_to_fit`），一行里的几张图片（徽章）排在一起，图片外面的链接点图片走链接；认不出来、加载中、解码失败时显示 alt 文字的链接。HTML 块里只有 `<img>` 时也显示成图片，只有注释的 HTML 块不显示
  - 行内代码是文件名时可点开（`is_file_ref` / `on_file_ref`，链接样式、悬停变色、手形光标，`StyledText::hover_color`）；普通链接仍走 `on_link`
  - 整篇文档放进虚拟列表：`item_count()` + `render_item(i, ...)`，每个顶层的块一项，超过 60 行的代码块切成每 60 行一项。离屏测量（release，760x1000、缩放 2，441 块、含一个 1200 行的代码块）：代码块作为一项时列表每帧约 5.4 ms，切开后约 0.3 到 0.5 ms；整篇不虚拟化时每帧约 10 到 15 ms
- [x] 多行输入框：`TextInput::new(multiline=true, max_lines=10)`，随内容增高，超过最多行数后在框内滚动；回车由外层的按键绑定决定（聊天里发送），Shift+回车、Option+回车换行，上下键按视觉行移动并记住横向位置，Cmd+上 / 下到全文首尾
  - 按键分发改成按优先级依次试匹配的绑定，优先的动作没人注册时轮到下一个（与 GPUI 一致）；`key_context` 可以写多个上下文，用空格隔开
  - `Div::bottom_full`：底边贴着父元素顶边，弹出层放在锚点上方
- [x] 单行截短：`Div::truncate()`（与 GPUI 相同，由子孙文字继承），只排第一行，超宽时截短并加省略号；截断点按字形簇的逻辑顺序累加前进宽度求出（`TextSystem::layout_truncated`），最小内容宽度只剩省略号，flex 行里配合 `min_w(0.0)` 能缩窄。富文本不截短

应用：
- [x] 跑通 ACP（见下）
- [x] 深色色板和三栏骨架（侧栏、右面板可开关、可拖宽）
- [x] 新的对话区：气泡、可折叠的工作过程、Markdown 回答、改动汇总卡、审批卡、复制
- [x] 新的输入框：权限 / 模式 / 模型下拉胶囊、发送 / 停止、排队
- [x] 多线程：每个线程一个 omp 会话，侧栏显示状态（连接中 / 运行中 / 要审批 / 完成 / 出错）
- [x] 按项目组织线程（T3 Code 的方式）；新线程可选开在独立 worktree 里；右侧改动面板（文件列表 + 统一 diff）
- [x] 重启后恢复线程
  - 项目（含折叠）、线程（会话编号、工作目录、worktree）和每轮的用时、前后快照存在 `~/.agent-chat/state.json`（先写临时文件再改名）；聊天记录不存，没发过消息的线程不存
  - 启动时列出存下的线程，agent 先不启动；切到线程（启动时是上次用的那个）才启动，`session/load` 回放会话：用户消息开始新的一轮，回放完按存下的用时结束各轮，用存下的快照算出每轮的改动卡
  - 不显示的线程空闲 10 分钟后关掉 agent 的标准输入（omp 读到结尾就退出，5 秒没退就结束它），线程马上回到“未连接”，旧进程之后的输出不再处理；再用时聊天记录还在，用不回放的 `session/resume`，agent 不支持时用 `session/load` 但丢掉回放的消息
  - 恢复失败（会话不存在、agent 不支持）时说明原因，开新会话
  - 验收：state.json 读写和回放合并的单测；剧本 agent（支持 load / resume，会话记录存在文件里）离屏驱动三轮重启：恢复、空闲退出后 resume、不支持 resume 时 load 丢掉回放、会话丢失时开新会话，核对 agent 收到的调用顺序和截图。真实 omp 回放的格式和预期一致：用户消息整条一块、带 `messageId`，实时对话时不回显用户消息
  - 真实窗口验收（computer use，后台操作，真实 omp）：多行输入（Shift+回车换行，输入框随内容长高）、`/` 命令菜单（上下键、Esc）、权限胶囊菜单、改一个文件后的改动卡和改动面板、开新线程再切回；关掉窗口后 omp 随之退出，重新打开时自动选中上次的线程，`session/load` 回放出提问、折起的工作过程（用时取自存档）、回复和改动卡，接着问“刚才写了哪个文件”能答对。标题栏的上下文用量要等下一轮才回来（omp 回放时不发 `usage_update`）

P1：已完成。（@ 引用文件、/ 命令菜单、用量显示、Commit / Push / PR、只读文件查看、Cmd+K 搜索线程、从最新回复分叉和旁聊、接 Claude Code / Codex / OpenCode；从旧回复分叉做不了：`session/fork` 总是复制整个会话）

不做：手机端和远程访问、机器人、内嵌浏览器、模拟器、语音、自动化、插件、任意分栏（右侧一个面板够用）；终端暂不做（要自己写终端模拟器，量大）。

已完成：

- [x] 跑通 ACP
  - initialize → session/new → session/prompt；`session/update`（回复、思考、工具调用、计划、用量）合并成聊天记录；权限请求显示选项按钮；“停止”发 session/cancel
  - 不声明读写文件和终端的能力，agent 用自己的工具；agent 发来的其它请求回“不支持”
  - ACP 自己写，只用到协议的一小部分，JSON 用 `moonbitlang/core/json`：mooncakes 上的 ACP 包（`moonbitstack/moonacp`、`colmugx/acp`）都依赖 `moonbitlang/async`
  - 验收：聊天记录合并的单测；真实窗口里不碰鼠标键盘，界面随 omp 的输出逐步重绘到“就绪”；离屏渲染一轮真实对话；关掉窗口后 omp 随之退出
  - 回复用 Markdown 渲染后，每个块是一个元素，已定型的块文字不变、排版命中缓存，只重排最后一块
- [x] 输入框
  - 圆角卡片：多行输入框，底行是权限、模式、模型胶囊和圆形发送 / 停止按钮；胶囊菜单置顶绘制，点外面关闭（这次按下不再传下去）
  - 设置项取自 agent 的 `configOptions`（只认 `select`，分组展开），选了发 `session/set_config_option`，失败时退回原值；模型胶囊合并模型和思考强度，菜单里可搜索模型；新线程沿用窗口里最近的选择
  - 权限档位在客户端：逐项审批、自动批准编辑（只批工作目录里的编辑）、完全访问（只选“允许这一次”）
  - 补全菜单：开头的 `/` 列 agent 的命令（`available_commands_update`，带参数提示），`$` 列技能，`@` 模糊匹配工作区文件（`git ls-files`，不是 git 仓库时用 `find`）；上下键、回车 / Tab、Esc 操作；`@` 前面不是英文字母数字就算（中文里常不空格），句末标点不算进路径
  - 发送时消息里引用到的文件作为 `resource_link` 附上；用户气泡里的引用和命令换颜色
  - 回复中再发的消息排队，这一轮结束后依次发出；停止回复后队列暂停，可以单条立即发或删掉
- [x] 对话区
  - 按轮显示：回复结束后，思考、工具调用、计划和中间的回复折成“工作了 1 分 5 秒 · 3 次工具调用”一行，点开再看；回复中末尾显示“工作中 · 12 秒”，每秒重画
  - 最后一条回复下面有复制按钮（复制 Markdown 原文，短暂显示“已复制”）
  - 改动汇总卡：工具调用内容里的 `diff` 用 `moonbit-community/piediff` 按行比较算增删行数，同一文件几次改动加在一起；只给了 `locations` 的编辑、删除只列文件；失败的工具调用不算
  - 验收：补全触发、引用解析、文件模糊匹配、设置项解析、权限档位、改动统计、按轮折叠、时长的单测；多行输入框和按键优先级的单测；按剧本回复的假 agent 离屏驱动（真实的按键、输入法、点击路径）截图检查折叠 / 展开、补全菜单、胶囊菜单、模型搜索、排队
  - 真实 omp 离屏跑一轮：切到“完全访问”后编辑自动批准，文件确实改了；折成“工作了 11 秒 · 2 次工具调用”，改动卡显示 `notes.md +1`。omp 的模型名很长（“auto-claude-opus-5-5 · routing group · ccp-1”），胶囊里的思考强度原先被挤到第二行裁掉，于是加了单行截短，侧栏和标题栏的长标题、菜单行、排队消息一并改用它
- [x] 项目、worktree 和改动面板（参考 T3 Code 的 Diff 面板和 Orca 的合并 diff）
  - 侧栏按项目分组，项目是一个文件夹：命令行可以给多个目录，也可以用系统的文件夹选择框加（`osascript` 的 `choose folder`）；项目可以折叠
  - 项目上的“+”：git 仓库里可以选开在项目目录里，或者开在新的 worktree 里（`git worktree add -b agent-chat/<编号>`，放在 `~/.agent-chat/worktrees/<项目>/<编号>`，起点是项目当前的 HEAD）；建 worktree 时线程显示“准备中”，建好后才启动 agent；标题栏和侧栏显示分支
  - 每轮开始前、结束后把工作区快照成 tree：线程自己的临时 index（`~/.agent-chat/indexes/<编号>`）`git add -A` 再 `write-tree`，包括未跟踪的文件、遵守 `.gitignore`，不碰仓库的 index，不写 ref；发出提示前先拍快照再发，同一线程的 git 命令排队执行
  - 改动卡在 git 仓库里取两次快照之间的改动，agent 用命令改的文件也算进去；不是仓库时仍用 agent 报的改动。点卡片打开面板看这一轮，点文件滚到它
  - 改动页：来源切换本轮（可前后翻轮次，回复中显示实时结果）/ 未提交（相对 HEAD，包括未跟踪的文件）/ 分支（worktree 相对起点，包括已经提交的）/ 相对主分支（见“Git 卡片和批注”）；工具调用做完、一轮结束时重新取；文件列表是等高行的虚拟列表，diff 是行高不一的虚拟列表（批注条比代码行高），两侧行号、增删行底色、成对增删行的词级高亮、改名、二进制、只改权限，文件可以折叠
  - diff 解析认 git 的引号路径（C 转义、八进制 UTF-8 字节）、路径带空格时的结尾制表符、“文件末尾没有换行”；制表符按 4 列展开；长行不折行，超出的部分截短
  - 语法高亮：按路径认语言（`highlight` 包），删除的行按旧文件、上下文和新增的行按新文件算；改动页显示时用 `git cat-file` 取两侧全文（每批 40 个文件，不占 git 队列，超过 1 MB 的不取），全文到之前或取不到时只用 diff 里的行（改动从注释、字符串中间开始时颜色不准）；和词级高亮叠在一起（各自的区间切成小段）
  - 验收：diff 解析的单测（取自真实的 `git diff` 输出）；剧本 agent 在临时仓库里真的改文件，离屏驱动截图检查改动卡、面板的三种来源、轮次切换、回复中的实时结果、折叠文件、新线程菜单、worktree 线程
- [x] Git 卡片和批注（改动页，参考 T3 Code 和 Orca）
  - 卡片：当前分支、相对上游领先 / 落后的提交数（`↑2 ↓1`，没有上游显示“未推送”）、未提交的改动量、相对主分支的改动量；每次打开改动页、一轮结束、提交 / 推送后重新读，在线程的 git 队列里和快照共用临时 index。主分支取 `origin/HEAD`，没有时按 main、master、origin/main、origin/master 的顺序；认不出来、或者当前就在主分支上时，这一项和“相对主分支”来源都不显示。“相对主分支”是主分支和 HEAD 的 merge-base 到当前工作区快照的 diff，包括未提交的
  - 提交：卡片里的“提交”展开多行输入框（Shift+回车换行，⌘回车提交，Esc 收起），`git add -A` + `git commit -m`，在仓库或 worktree 根目录里走线程的 git 队列；没有改动或没写提交信息时禁用。agent 的命令里有 `commit` 时多一个“让 agent 提交”，发出 `/commit`
  - 推送：`git push -u origin HEAD`（没有 origin 取第一个远程，没有远程时提示 `git remote add`），不占 git 队列（队列里有每轮的快照）；不等用户输入（`GIT_TERMINAL_PROMPT=0`、ssh `BatchMode`）；失败显示输出的最后几行
  - PR：`gh pr view --json url,state,number` 查当前分支（换分支、推送后、手动刷新时查），有就显示“查看 PR #n”，没有显示“创建 PR”（`gh pr create --fill`，分支没推送时先推送；成功后打开链接）；没装 gh、没登录时点按钮给出说明。打开链接用 `/usr/bin/open`，环境变量 `AGENT_CHAT_OPEN` 可以换成别的程序
  - 批注：悬停 diff 行时行号旁出现“+”，点了在这一行下面插入输入框（回车保存、Shift+回车换行、Esc 取消），保存后是可编辑、可删除的批注条；面板底部“N 条批注 · 发送给 agent · 清空”，发送时组成一条提示（每条写明文件、新文件行号、那一行的内容和批注；删除行写旧文件行号），回复中就排队，发完清空。批注属于某份 diff（第几轮、未提交、分支、相对主分支），换来源时各自留着，只显示和发送当前这份的；现取的 diff 重新读到后，批注按行内容重新对齐，找不到那一行的丢掉
  - 词级高亮：成对的删除 / 新增行（先删后增，第 k 条配第 k 条）按词比较，空白、字母数字各一段，标点和汉字每个字符一段，变化的片段加深底色；不同的部分占大头（相同的非空白文字不到三成）、只剩空白、行太长（1500 段以上）时不做
  - 验收：领先落后、numstat、主分支识别、`gh` 输出、批注提示文本和重新对齐、词级 diff（中文、空白变化、完全不同的行）的单测；临时仓库 + 本地裸仓库当 origin，用假 `gh`（固定 JSON / 链接）和记录链接的假 `open`，剧本 agent 改文件后离屏驱动截图检查 Git 卡片、提交表单、推送被拒（落后）和成功、创建 PR 后变成“查看 PR #7”、gh 没登录、没有远程、相对主分支来源、批注输入和批注条、发送后 agent 收到的提示文本、“让 agent 提交”收到 `/commit`、词级高亮
- [x] 资源占用（长对话、多线程）
  - 字体内存映射、emoji 字体按需加载（见 M2 的文字部分）
  - 对话区改用行高不一的虚拟列表：第 0 项是第一轮之前的说明，之后每轮一项，贴着底部对齐，滚到最后时跟着流式输出走
  - 写 agent 的标准输入不再阻塞主线程；悬停、按下、滚动只让所在的视图重画
  - 空闲线程的 agent 自动退出（见“重启后恢复线程”）
  - 测量（release，离屏驱动 agent_chat，1200x780、缩放 2；剧本 agent 每轮回复约 3 KB 的 Markdown，带思考和带 diff 的工具调用；改动前后的版本同一时段先后各跑一次）。内存是 `phys_footprint`（活动监视器里的“内存”），重画一帧是 `refresh()` 后一次 `render_root` 的平均值：

| 场景 | 改动前 | 改动后 |
|---|---|---|
| 加载完系统字体 | 85 MB | 2.2 MB |
| 打开窗口，空闲 | 88 MB | 5.5 MB |
| 50 轮 | 143 MB | 19 MB |
| 100 轮 | 197 MB | 30 MB |
| 再来一轮 2 万行的改动 | 205 MB | 37 MB |
| 再发一条带 emoji 的消息 | 393 MB | 41 MB |
| 重画一帧：10 轮 / 50 轮 / 100 轮 | 2.2 / 12.7 / 37.5 ms | 0.30 / 0.30 / 0.30 ms |
| 100 轮时滚动一次 | 35.7 ms | 0.30 ms |

- [x] 侧栏：线程管理、命令面板、快捷键、文件树（对标 T3 Code / Orca）
  - 线程行右侧是最后活动的相对时间（刚刚 / 3 分钟前 / 2 小时前 / 昨天 / 3 天前，一周以上显示日期，用墙钟记，每分钟重画一次），悬停时换成“⋯”按钮，右键也能开菜单：重命名、置顶 / 取消置顶、归档 / 取消归档、在访达中显示、复制路径、删除；后台线程结束一轮或来了审批请求而用户没看过时，标题加粗并有蓝点，切过去就清掉
  - 重命名：双击侧栏的标题、菜单里选、点顶栏标题都进入原地编辑（回车保存、Esc 取消、点别处保存），空标题回到自动标题；自定义标题优先于自动标题
  - 删除：确认卡片；结束它的 agent（`SIGTERM` 到进程组）、从列表和 state.json 去掉、删临时 index；开在 worktree 里的线程可勾选“同时删除 worktree 和分支”（`git worktree remove --force` + `git branch -D`，卡片写明目录和分支，默认不勾）；删的是当前线程时切到相邻的线程，一个不剩时开新线程
  - 置顶的线程在最上面的“置顶”组；归档时 agent 退出（回复到一半的先结束这一轮），线程放进底部可折叠的“已归档（N）”
  - 分组方式：按项目，或者按状态（需要你处理 / 运行中 / 已完成 / 其它，分类函数 `Chat::attention`，按线程状态分，要审批、在问你、出错的要你处理）；按状态时每行第二行写项目名和状态
  - Cmd+K 命令面板：线程（模糊匹配标题和项目名）和命令（新线程、新 worktree 线程、切换侧栏、切换右面板、显示文件列表、添加项目），上下键、回车、Esc、鼠标；快捷键：Cmd+N、Cmd+Shift+N、Cmd+K、Cmd+B、Cmd+Option+B、Cmd+1…9（侧栏里第 n 个线程）、Ctrl+Tab / Ctrl+Shift+Tab、Cmd+Shift+E（文件列表）
  - 文件页：当前线程工作目录的文件树（`git ls-files`，不是仓库时 `find`，最多 5 万个），文件夹可折叠，`git status` 里改过的文件标 M / A / D、有改动的文件夹标点，过滤框按模糊匹配列出文件；点文件在右面板的“文件”页只读查看：等宽字体、行号、语法高亮、制表符按 4 列展开、长行截短到 1000 个字符，Markdown 文件默认显示渲染结果（可切到源码，相对路径的图片相对文件所在目录），二进制和超过 2 MB 的文件只给提示，PNG / JPEG 用 `img` 显示，可复制路径、用默认程序打开
  - state.json 新增字段（缺了取默认值）：线程的 `custom_title`、`pinned`、`archived`、`last_active`、`unread`，顶层的 `group`、`archive_open`
  - 验收：相对时间、未读判定、分组、模糊搜索排序、文件树构建、`git status` 解析、state.json 往返和旧文件兼容的单测；剧本 agent 离屏驱动截图检查两种分组、置顶和已归档、未读点、悬停按钮、右键菜单、重命名、删除确认（含 worktree 选项，删后 worktree 和分支确实没了、agent 进程已结束）、命令面板、文件树、文件查看（文本、长行、二进制、图片）、快捷键切换线程
- [x] 附件、通知、回答里的文件名、打包
  - 附件：输入框底行的回形针用系统的文件选择框选（`osascript` 的 `choose file`，可多选）；输入框里 Cmd+V 时剪贴板里有文件（访达里复制的）就作为附件，有图片（截图等）就存成 PNG 放进 `~/.agent-chat/attachments`，都没有时照常粘贴文字（`Div::capture_action` 在输入框之前拦截粘贴）；文件拖到对话区上也作为附件。附件条在输入框上面，图片显示缩略图，可以删；排队的消息带着附件
  - 发送：agent 声明了 `promptCapabilities.image` 时，不超过 5 MB 的图片作为 `image` 内容块（base64），其余作为 `resource_link`；用户气泡下面显示附件，回放时也显示（回放里的图片没有路径，显示“图片”）
  - 系统通知：应用不在前台（`App::active_window` 为空）时，一轮回复结束（正文是回复的第一句，去掉 Markdown 标记；在问你时是最后一句）、要审批、出错、agent 异常退出各发一条，并让 Dock 图标跳一下；用户自己停止的不发。Dock 角标是没归档的线程里未读的和等审批的个数
  - 回答里的行内代码是工作目录里的文件时显示成链接（`src/a.mbt`、`a.mbt:12`、`a.mbt:12:3`、`a.mbt#L12`，查过的路径每轮结束时清掉），点了在右面板的“文件”页打开，带行号时滚到那一行并高亮
  - 富文本也能单行截短（`TextSystem::layout_truncated` 带分段样式），diff 和文件页的长行带省略号
  - 打包：`scripts/bundle-agent-chat.sh` 生成 ad-hoc 签名的 `dist/Agent Chat.app`；从访达打开时（没有 `TERM`）用登录 shell（`$SHELL -ilc`，5 秒超时）取 `PATH`，工作目录是 `/` 时项目默认是主目录
  - 验收：附件内容块、回放附件、通知正文、文件名后缀解析、跨行字符串和从文档字符串中间开始的 diff 高亮、全文输出解析的单测；剧本 agent 离屏驱动截图检查回答里的文件名链接（不存在的文件不算）、点开后的文件页高亮和跳行、Markdown 预览、两种来源的 diff 高亮、拖放和粘贴的附件条、发出后气泡下的附件，后台时回复结束收到通知和跳动；`.app` 用 LaunchServices 在后台启动，omp 子进程正常起来
- [x] 分叉和旁聊（对标 Orca 的 “Fork from this response” 和 T3 Code 的 side chat）
  - 只在 agent 的 initialize 里声明了 `sessionCapabilities.fork` 时提供。新开一个 agent 进程，初始化后发 `session/fork`（带原线程的会话编号和工作目录），回复和 `session/new` 一样（会话编号、设置项），不回放历史；原线程的 agent 不需要在运行，原线程回复到一半时分叉也不受影响（分叉里带着它已发出的消息）。失败时在对话里写明原因（线程标成出错），不退回新会话
  - 分叉：最新一轮回复下面（复制旁边）的“分叉”，或输入 `/fork`；`/` 菜单里列出客户端自己的 `/fork`、`/side`、`/btw`（和 agent 重名的命令不列，发送时先被客户端拦下），不能用时不列，在对话里写明原因。`session/fork` 总是复制整个会话，不能截在旧的回复上，所以只有最新的回复能分叉；回复中、没有会话、正在恢复会话时不能分叉
  - 分叉出来的线程排在原线程下面，同一个项目、工作目录、worktree、启动命令（原线程的 `Chat.command`）、权限档位和设置项（用原线程当时的值，不用窗口共用的选择），标题“原标题（分叉）”；聊天记录、每轮的快照和改动复制过来，马上切换过去并启动 agent。原线程不变。和普通线程一样存盘、恢复（会话编号是分叉出的新会话，回放出的是原线程的轮次加上自己的）
  - 分叉出来的线程和原线程共用一个 worktree（同一个分支和目录，快照各用自己的临时 index）：删除确认里还有别的线程在用同一个分支时，不提供“同时删除 worktree 和分支”，只说明还有几个线程在用；一起删掉的旁聊不算在用
  - 旁聊：`/side 问题`、`/btw 问题`（回复中也能用）或右面板“旁聊”页里的“+”开始，不带问题时开一个空的，在它自己的输入框里问。旁聊是一个从原线程当前会话分叉出来的聊天（同样的目录、设置、命令，问题自动发出），不出现在侧栏、Cmd+1…9、Ctrl+Tab 和 Cmd+K 里；对话开头有说明“从「原标题」分出的旁聊，带着它的上下文；这里的对话不进主线程”，只显示自己的轮次
  - “旁聊”页：这个线程的旁聊切换条（名字是第一个问题，小圆点是状态）、选中的旁聊自己的对话和输入框、“加到对话”（把它最近的回答作为引用加到原线程的输入框，输入焦点回到原线程）、“删除”、“关闭”（没问过的直接删掉，问过的只是收起，还在切换条里）
  - 生命周期：删除、归档原线程时它的旁聊一起删除、归档（agent 退出），取消归档时一起放回；不显示的旁聊和不显示的线程一样，空闲超时后 agent 退出
  - state.json 新增线程字段（缺了取默认值）：旁聊的 `side`（`parent` 是原线程的编号，`skip` 是分出来时原线程已有的轮数，包括正在进行的一轮）。恢复时旁聊先不启动 agent，在页里选中才 `session/load`，回放出的前 `skip` 轮是原线程的，去掉后按存下的用时和快照重建；原线程没存下来的旁聊丢掉
  - 验收：能不能分叉 / 开旁聊的规则、`/fork` `/side` `/btw` 的解析、回放时去掉原线程的轮次（含附件下标前移）、聊天记录复制后互不影响、worktree 共用的判定、引用格式、旁聊不进分组、state.json 往返和旧文件兼容的单测；剧本 agent（会话存在文件里，支持 `session/fork`、`session/load`）离屏驱动截图检查：最新回复下的“分叉”、分叉线程里复制来的对话和接着回答（agent 记得分叉前的提问）、原线程回复中 `/side` 的旁聊在面板里回答而原线程继续、“加到对话”填进原线程输入框、关闭没问过的旁聊、共用 worktree 时的删除确认（删掉原线程后 worktree 还在，最后一个线程才有勾选项）、分叉失败的说明、重启后旁聊懒恢复且不显示原线程的轮次、重启后分叉线程回放完整。真实 omp 离屏跑（临时目录，微小提示）：`/fork` 出的线程和 `/side` 开的旁聊都答对了原线程里让记住的数字，模型和思考强度沿用
- [x] 多 agent：每个线程可以挑 omp、Claude Code、Codex 或 OpenCode
  - 内置 agent（`agents.mbt`）：启动命令加上要在 PATH 里找到的程序（omp、opencode；Claude Code 要 `npx` 和 `claude`，Codex 要 `npx` 和 `codex`）。启动时只查文件在不在，不启动进程，耗时可以忽略，所以不放到后台；从访达打开时 PATH 已经换成登录 shell 的。它们用 CLI 已有的登录（Claude Code 的登录、`~/.codex`）
  - 项目“+”菜单里选新线程用哪个 agent（对勾标出当前的，没装的变灰并写明缺什么）；最后的选择存在 state.json 顶层的 `agent`，新线程、worktree 线程、Cmd+N 都用它；命令行 `--agent <编号>`（`omp`、`claude`、`codex`、`opencode`）给第一个线程用。有不止一个 agent 能用时，侧栏的线程行标出它用的 agent，标题栏一直标着；设置项偏好按 agent 分开（键是 `claude/model` 这样），Claude Code 的模式不会带到 Codex 去
  - 线程存盘带 `agent`（旧文件没有按 omp），恢复时用这个 agent 的命令（`Chat.command` 还是线程自己的启动命令）；认不出的编号或本机没装的 agent：线程留在侧栏、照常存盘（装了再恢复），用到时在对话里写明原因而不启动。分叉和旁聊沿用原线程的 agent
  - 适配器兼容，用真实的 claude-agent-acp 0.115.0、codex-acp 2.13.0、opencode 摸出来的：
    - 设置项：三家都给 `configOptions`（Claude Code：model / effort / fast / ultracode / mode；Codex：model / reasoning_effort / mode / collaboration_mode；OpenCode：model / effort / mode），原有的胶囊直接可用；只给旧写法 `modes` / `models` 时（或 `configOptions` 里缺了模式、模型）转成设置项，用 `session/set_mode`、`session/set_model` 改，`current_mode_update` 同步当前模式
    - 没登录：适配器回 `-32000 Authentication required`（Claude Code 在 `session/prompt`，Codex 在 `session/new`），显示“X 还没有登录：在终端里运行 …，登录后重新发送”，不卡住
    - 启动慢：`npx` 第一次要下载适配器（约 20 秒），5 秒还没起来状态里写“可能在下载适配器”，90 秒还没响应在对话里提示并给出手动运行的命令
    - Codex 连不上模型：适配器重试 5 次（约 3 分钟）才放弃，期间用 `session_info_update` 的 `_meta.codex.error` 报“Reconnecting... 2/5”，状态里显示出来；放弃后错误文字当回复发来，同时 `threadStatus` 是 `systemError`，这一轮结束时提示“出错了”
    - 工具调用：Claude Code 的 `rawOutput` 是字符串、`content` 文字外面包着 ``` 围栏；Codex 的开头 `tool_call` 标题是空串；都改了。OpenCode 的格式原有解析就能用
    - 自动批准编辑：Claude Code 报的路径是 `/private/tmp/…`，项目目录是 `/tmp/…`（macOS 的符号链接），原先比不上，“自动批准编辑”对它一直不生效；比较前去掉 `/private`（`/tmp`、`/var`、`/etc`），改动的相对路径显示同理
    - 审批卡：按钮按 agent 给的类别画（`allow_once` 实心、`allow_always` 描边、拒绝灰色），名字长时换行；标题下面列出要执行的命令、改的文件和增删行数；标题为空时用命令
  - 验收：注册表、PATH 查找和可用性、默认 agent、没登录的判断、旧协议的模式和模型、Codex 状态、工具输出和围栏、空标题、路径比较、state.json 的 agent 往返和旧文件、分叉和旁聊沿用 agent、不认识 / 没装的 agent 恢复的单测。真实运行（临时目录和仓库，`AGENT_CHAT_DATA` 指到临时目录，只发“只回复 ok”这类微小提示），离屏驱动截图：
    - Claude Code：答了 ok；重启后 `session/load` 回放恢复；切到 Manual 模式让它用 Edit 改文件，弹出审批卡，选项是适配器给的“Yes”“Yes, allow all edits in … during this session”“No”：点“Yes”后文件改成了 world，点“No”文件保持原样，“自动批准编辑”档位自动选“Yes”；空的 `CLAUDE_CONFIG_DIR` 下显示登录提示
    - OpenCode：答了 ok，bash、read、write 工具调用格式正常（这次它改文件没有发权限请求）
    - Codex：握手、`session/new`、命令、模式 / 模型胶囊正常，空的 `CODEX_HOME` 下显示登录提示；这台机器配置的模型网关一直返回 502，没有拿到真正的回答，截图里是重试说明和最后的出错提示
    - 菜单里的 agent 选择、PATH 里没有 `claude` / `codex` / `opencode` 时的灰色条目、认不出和没装的 agent 恢复、启动 90 秒没响应的提示

### Windows 和 Linux 桌面后端

- [x] Windows 使用 SDL3 的 Win32 窗口和 D3D11，Linux 使用 SDL3 的 X11 或 Wayland 窗口和 wgpu。应用仍通过 `@platform.run` 启动，安装依赖见 [README](../README.md#环境要求)。
- [x] 支持系统字体、中文回退、文字预编辑、鼠标和键盘、文件拖放、剪贴板、窗口缩放、后台任务和子进程。Windows 和 Linux 的常用编辑操作使用 Ctrl。
- [x] Agent Chat 支持 Windows 盘符、文件链接、批处理启动命令和系统文件选择器。只有 macOS 在项目路径比较中使用 `/private` 目录别名。
- [x] 桌面多窗口共用一个事件循环，支持关闭拦截、退出前逐窗口确认和系统文件选择器。macOS 已在真实窗口中验证，Windows 和 Linux 待实机验证。

### HTTP 客户端

- [x] `http` 核心包加各平台实现（NSURLSession、OkHttp、rcp、WinHTTP、libcurl），0.6.4 发布，见 [README](../README.md#http-请求)。
- [x] 浏览器实现 `http/browser`（`fetch`），0.11.2 发布。
- [ ] 鸿蒙的 `http/rcp` 在模拟器上测过 GET 和图片下载，上传、取消、重定向和证书错误还没有在设备上测过（用 `examples/ohos_http_check`）。

### 国际化（i18n）和本地化生成器（l10n）

0.10.0 发布，用法见[国际化](i18n.md)。

- [x] i18n 核心包
  - `Locale` 和语言匹配：按用户偏好列表在已支持的语言里选，带回退链（例如 `zh-Hant-HK` → `zh-Hant` → `zh`）
  - 当前语言随界面树向下传递，元素按所在位置取；切换语言后受影响的视图重画
  - kit 组件自带的文字（按钮、日期选择、空状态等）可以整体替换
  - 复数和格式化接口：数字、日期、相对时间、列表，具体规则可以由数据包提供
  - 六端系统语言变化通知：macOS、Windows、Linux、iOS、Android、鸿蒙，接到 `App` 上，和系统外观、布局方向的处理方式一致
- [x] l10n 生成器 `mb gen-l10n`：读 ARB 文件，生成类型化的 MoonBit 代码（每条消息一个函数，参数和复数分支有类型检查），缺译和多余的键在生成时报错

### 界面测试框架（`testing`）

运行时参照 GPUI 的 `TestAppContext`，写测试的 API 参照 Flutter 的 `WidgetTester`，用法见 [README](../README.md#14-测试与离屏渲染)。

- [x] 测试环境：每个测试有自己的应用和窗口；假时钟；后台任务按种子决定的顺序在当前线程执行（`Executor::deterministic`）；方块测试字体；假剪贴板、通知、文件选择；输入框光标不闪烁
- [x] 元素树（`Window::inspect`）和查找条件：按 id、文字、种类、视图、焦点查，可以组合；找不到、找到多个、被挡住时报出具体元素
- [x] 操作走真实输入路径：点击、双击、长按、悬停、拖动、滚动、滚到看得见、分步手势、按键、输入法提交、动作；鼠标和触屏两种输入方式
- [x] 模拟移动端输入法：移动宿主和测试共用 `@ui.PlatformEditor` 同步协议，可以组字、提交、删字、按软键盘的键，记录每次同步
- [x] `pump`、`run_until_parked`、`pump_and_settle`（停不下来时说明还有什么在动）；测试结束时检查遗留的定时器、帧请求、后台任务和消息流
- [x] 多种子运行（失败报出种子，`SEED` 重跑）；外观、布局方向、输入方式的变体；元素树文本快照；点击区域和文字对比度检查
- [x] 截图对比（`testing/golden`）：离屏渲染后和仓库里的基准图逐像素比较，不一致时输出差异图，`UPDATE_GOLDENS=1` 时重写基准图
- [x] 读屏层：按角色、名字、值找节点，执行读屏动作，语义树文本快照，检查没有名字的控件（`expect_accessible`）
- [x] 用它改写 kit 的测试：kit 的测试都在 `kit_run` / `kit_eval` 里跑，用 `mount_element`、`redraw`、`pump` 和测试环境的点击、按键、滚动；有限的动画在测试结束前用 `pump_and_settle` 播完
- [x] 测试环境支持多个窗口：`open_window` 在同一个应用里再开窗口，返回操作它的 `Tester`；时钟、后台任务、假平台共用，`pump`、`pump_and_settle` 推进所有窗口，测试结束时检查每个窗口的帧请求（报错时指出是第几个窗口）并一起释放；`activate` 换活动窗口，`close_window` 关掉一个
- [x] 方法通道的测试替身：`@channel.mock_method`、`mock_message`、`mock_binary`、`mock_events`、`mock_stream`，按通道名登记，回复像真实宿主一样延后到下一轮交付，事件由测试推
- [x] `FakeTextInput` 记下光标位置：`caret_bounds()`，`log()` 里每次同步也带着
- [x] `tap_target` 按合并后的点击区域检查：祖先已经是达标的可点区域时（例如整行可点、里面是输入框），不再单独报里面的元素

## 已知缺陷

文字排版。Flutter 的做法读自 Skia 的 `modules/skparagraph`，没有实际运行对比。

- [ ] 单个字形的宽或高超过图集一页（1023 个设备像素，3 倍屏上约 340 逻辑像素）时不显示。打算和 Flutter 一样，超过一定字号就按轮廓当路径画，还缺各平台取字形轮廓的代码
- [ ] 部分文字的个别合字和 HarfBuzz 不同。用 Android 自带的 22 款字体（Noto 和 Roboto）的 316 个词逐字形对照，297 个一致；鸿蒙自带的 11 款字体 218 个词，204 个一致。已知不同的：孟加拉文词首的 `ে`（如 `কোন`，缺 `init` 特性），鸿蒙字体里孟加拉文的 `শ্রী`、`রাষ্ট্র` 类合字，泰卢固文、卡纳达文的 `క్తి` 类叠字，僧伽罗文带 ZWJ 的合字，马拉雅拉姆文的 `ന്ത്ര്യ`，奥里亚文的 `କ୍ଷେ`，阿拉伯文 `ٱللَّهِ` 的元音符号偏左。这些单独成段时也这样，0.9.0 也这样
- [ ] 汉字开头的一段里，后面的拉丁字母不用连字（如 `中office` 的 `ffi`）。汉字、假名、谚文、拉丁、希腊、西里尔字母合在一个片段里塑形，用第一个文种的规则。0.9.0 也这样
- [ ] iOS 上汉字字距和系统不同：17 pt 的 `直骨写今` 宽 66.27 pt，`UILabel` 是 67.40 pt。`trak` 字距表取自 SF，也套到了回退来的汉字上。大字号时系统换用 `.PingFangUIDisplay`，框架没有换，差多少没有重新量。改了会影响所有汉字的宽度和换行。Flutter 有同类问题（[flutter#150824](https://github.com/flutter/flutter/issues/150824)）
- [ ] Windows 上 `👨‍👩‍👧` 这类组合 emoji 画成并排的三个人像。HarfBuzz 用同一字体会换字形并叠放，`vendor/moon_swash` 漏了这一步
- [ ] Windows 上 600 字重的斜体 `monospace` 画成正体的 Consolas Bold，原因没查
- [ ] 鸿蒙上指定的字体没有英文字母时，英文用等宽的 Noto Sans Mono，应当用 HarmonyOS Sans。Unix 的公共回退列表里，鸿蒙上只有它
- [ ] 系统只有常规体的字体，加粗后仍是常规体：鸿蒙的中日韩合集、Android 的等宽字体。框架不合成粗体

还没有验过：

- 真机。iOS、Android、鸿蒙都只在模拟器上验过
- Linux 的硬件显卡。软件渲染配 LLVM 22 时要求 Mesa 26.0.7 以上，见 [Windows 和 Linux 宿主](host-windows-linux.md)
- 文种切分和符号字体的改动在 Windows、Linux 上只跑了单元测试，没有看画面；iOS 只看了默认语言，没有切换语言
- iOS 上 100–300 和 800–900 字重的汉字

## 其余待做

- [x] 动画在延迟期间也每帧重画：`Transition::with_delay`、`Timing` 的延迟，`Sequence` 里靠延迟停留的步骤。应当睡到延迟结束再画
- [ ] `uniform_list` 和 `list` 没有增删、换位动画（长列表用 `kit` 的虚拟列表，传 `key` 就有，见 README 第 15 节）；`animated_list` 每帧构建全部项，只适合几百项以内
- [ ] 发布包带着两个用不到的依赖：`piediff` 只有 `examples/agent_chat` 在用，`yaml` 只有 `vendor/chicle` 里没人调用的代码在用
- [ ] Agent 聊天在真实窗口里没测到的：拼音输入法组字（要切换系统输入法、把窗口拿到前台）；审批卡只用离屏驱动在真实 Claude Code 上验过，没有在真实窗口里点；Codex 的审批请求没碰到（模型网关不通），OpenCode 这次也没发权限请求
- [ ] 组件库还没有移植的（gpui-kit 有）：带前后缀、清除按钮的 Input，OTP Input

暂不做：编辑器的补全、折叠和多光标。

## 风险

- Windows 的 D3D11 和 Linux 的 wgpu 窗口后端仍需覆盖更多显卡驱动、混合 DPI 显示器和系统输入法组合。
- 纯 MoonBit 塑形约 5 µs/字形（1 万字形 50 ms），靠两级缓存兜住；超长文档（编辑器）需要按可见区域增量排版。
  每帧重建 element 树约 0.23 ms（约 200 个元素，release，布局没变时，连续重画），按 120 帧/秒的节奏约 1.8 ms；整树重新布局约 1.1 ms
- 线程池里的后台任务只能用 C 写；要在后台跑 MoonBit 代码，用 `@worker.Pool`（桌面是独立进程，手机是线程，浏览器是 Web Worker）。手机上靠改写 moonc 生成的 C 隔离各线程的全局变量，升级 MoonBit 后要跑一次 `scripts/test/worker-threads.sh`
- 从访达打开时 `PATH` 取自登录 shell（`$SHELL -ilc`，5 秒超时）：shell 启动脚本很慢、要交互或者出错时取不到，保持系统默认的 `PATH`，找不到装在 `~/.bun/bin` 之类目录里的 agent
- 快照把文件内容写进仓库的对象库（`git add`），没有 ref 指着，`git gc` 过期后清掉（默认两周）：之后恢复的线程里那些轮次只能改用 agent 报的改动。开在 worktree 里的线程删除时可以一起删 worktree 和分支；不这样删的话，worktree 要自己 `git worktree remove`
- 回放时用户消息按 `messageId` 分轮；不带 `messageId` 的 agent 回放里，连续两条没有回复的用户消息会并成一轮
- 依赖打了补丁的 chicle、window、moon_cosmic 副本，升级注册表版本时要重新比对补丁，或等上游合并
- 生态里已有同类项目：`wzzc-dev/moui`（window + wgpu/skia/metal）、`laplaceliu/tycho_ui`（Flutter 三棵树）；
  本项目的差异点是 GPUI 式设计（Entity、每帧重建 element、三阶段、SDF Scene）和编辑器类应用支持（action、keymap）
