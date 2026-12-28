# iOS 宿主：读屏、触点、文字选择、原生视图和系统语言

本文说明 iOS 宿主（`ios/`）怎样实现 [无障碍](accessibility.md)、[触摸与原生视图](touch-and-platform-views.md)、
[国际化](i18n.md) 里的宿主协议，已有工程怎样迁移，以及在模拟器上的验收结果。

最低系统 iOS 16（编辑菜单用 `UIEditMenuInteraction`）；放大镜用 iOS 17 的 `UITextLoupeSession`，iOS 16 上不显示放大镜。

## 文件

| 文件 | 内容 |
| --- | --- |
| `ios/run.mbt` | 平台包入口：登记出口（原生视图、编辑菜单、放大镜、读屏）、把入口（触点、菜单动作、读屏动作、系统语言）交给 UIKit 宿主 |
| `ios/accessibility.mbt` | 读屏动作 → `ActionRequest`；节点映射在 `internal/mobile/accessibility_ios.mbt`（能在桌面上测） |
| `ios/uikit.c` | `GPUIViewController`：触点中继、读屏订阅时机、系统语言推送、各出口的 C 函数 |
| `ios/accessibility.c` | `GPUIAccessibility`（按节点编号复用 `UIAccessibilityElement`）、`GPUISurfaceView` |
| `ios/edit_menu.c` | `UIEditMenuInteraction` 系统菜单和 `UITextLoupeSession` 放大镜 |
| `ios/platform_views.c` | 原生视图容器、工厂登记、挖空和命中转交 |
| `ios/GPUI.h`、`ios/GPUIInternal.h` | 公开的原生视图接口；宿主内部共享的声明 |
| `ios/swift/PlatformViews.swift` | 原生视图的 Swift 接口 `GPUIPlatformViews` |
| `examples/ios_embed/` | 验收用的演示页；`webview.c` 是示例里的 WKWebView 工厂（不在框架默认注册里） |

`internal/mobile/run.mbt` 里 `traits & 4`（布局方向）的那一行已经去掉：宿主改传系统语言标签，方向由语言推出。
`traits` 现在有三位：深色（1）、减少动态效果（2）、降低透明度或增强对比度（4）。

## 读屏

- **订阅时机**：`GPUIViewController.updateAccessibility` 在场景激活、VoiceOver 或切换控制开关变化时检查；这些开着，
  或者任何无障碍客户端（Accessibility Inspector、UI 测试、语音控制）查询过画布的 `accessibilityElements` 时，
  调用 `@mobile.accessibility_set_active(true, announce_live_regions=true)` 订阅；都不需要时取消，语义数据释放。
  “有客户端查询过”这一项在页面存在期间保持。第一次查询时树还没有生成，返回空数组，订阅在查询之外的下一个
  运行循环里开始，树就绪后宿主发 `LayoutChanged` 通知让客户端重新查询。
- **元素模型**：画布视图 `GPUISurfaceView` 的 `accessibilityElements` 返回顶层元素。有子节点的列表、表格、分组、对话框、
  滚动视图是嵌套的容器元素（`UIAccessibilityContainerType`），按钮、文字、输入框等是叶子元素，节点还带着子节点时，
  子节点作为它后面的兄弟元素。元素按节点编号复用，读屏记住的焦点不会因为一次树更新而丢。隐藏节点连同子树不出现；
  文本输入框里的 `TextRun` 不出现。节点到 UIKit 属性的映射在 `internal/mobile/accessibility_ios.mbt`（桌面上可测），
  `ios/accessibility.c` 只负责元素。
- **分组的名字**：系统的无障碍树（Accessibility Inspector、UI 测试用的 `AXPTranslator`）对“带名字的语义分组”不展开子元素
  （实测：容器带 `accessibilityLabel` 时 `AXChildren` 为空，去掉名字后子元素立刻出现）。所以分组容器自己不带名字，名字放进
  紧挨在子元素之前的一个静态文字元素里；前一个兄弟或第一个子元素已经是同样文字的小标题时不重复，分组的说明并进那个元素的
  提示。只包着一个读屏元素、自己没有名字的分组（列表项里的一个按钮）不单独成容器，“第 2 项，共 4 项”并进那个元素的值。
  表格的行不念各单元格文字的合并（单元格自己会逐个读）。同名的小标题带着“可多选”这类状态词时，状态词并进小标题的值。
  没有子节点也没有名字的容器（空的滚动区域）不成读屏元素；可调节的元素（步进器、滑块）里面的“减少”“增加”按钮和数值文字
  不再单独列出，它们和可调节元素的增减动作重复。
- **不重复朗读**：被别的节点的 `labelled_by`、`described_by` 引用的纯文字（表单字段的标签、说明、错误）不再单独成读屏元素，
  文字已经在输入框的名字和提示里。数值：滑块、进度读百分比，步进器（`SpinButton`）读数本身。
- **属性映射**：见 [对照表](accessibility.md#平台对照表)。开关、切换按钮在没有别的状态要读时用 `ToggleButton`
  （iOS 17 起）+ 值“1/0”；标题级别用属性文字；展开状态用 `accessibilityExpandedStatus`（iOS 18 起）；表格用
  `UIAccessibilityContainerDataTable`；没有原生属性的状态按界面语言拼进 `accessibilityValue`。
- **动作**：`accessibilityActivate` → `Click`（没有点击时依次试 `Focus`、`Collapse`/`Expand`，都没有返回 `NO`，读屏改在
  激活点合成轻点）；`accessibilityIncrement/Decrement` → `Increment/Decrement`；`accessibilityScroll:` 从焦点元素向外找
  第一个能向该方向滚动的祖先（三指向上扫 → `ScrollDown`，因为扫动方向是内容移动方向）；
  `accessibilityPerformEscape`（双指搓擦）→ `dismiss_accessibility`，没有可关闭的返回 `NO` 交还系统。
- **焦点和通知**：`TreeUpdate::focus` 变化时，若读屏光标不在那个元素上就发 `LayoutChanged` 把它带过去；节点集合变化时
  发一次 `LayoutChanged`（同一运行循环内合并）。公告走 `UIAccessibilityAnnouncementNotification`，礼貌公告用
  `UIAccessibilitySpeechAttributeQueueAnnouncement` 排队，强制公告立即打断。iOS 没有实时区域，所以订阅时传了
  `announce_live_regions=true`。
- **限制**：文本输入框没有公开的 `UIAccessibilityTraitTextEntry`，读屏不会说“文本框”，只读名字和值（空时读占位文字）；
  `SetValue`、`SetTextSelection` 读屏不会发，没有接。列表（`UIAccessibilityContainerTypeList`）、数据表格（`DataTable`）和带名字的语义分组在
  系统无障碍树（`AXPTranslator`，Accessibility Inspector、`simctl` 一类工具读的就是它）里不展开子元素：表格只给出行数、列数，
  列表和分组是空的组。这是 AXPTranslator 对这几种容器类型的正常表现，不是我们的容器协议不全。原型对照（最小 App，同样内容用
  不同写法）：`UIView` 写的列表、语义分组（带名字）、数据表格，和我们这样的 `UIAccessibilityElement` 容器，在 AXPTranslator
  里表现完全一致（列表、分组、表格都不展开，只有不带名字的语义分组展开）；系统的 `UITableView` 在同一棵树里展开（推测是因为它的行是真正的
  子视图，没有单独验证）。而在应用进程里调用 VoiceOver 扫描器用的叶子遍历（`_accessibilityLeafDescendantsWithOptions:`），所有容器——
  包括我们这样的元素容器——里面的元素都能遍历到（21 个叶子元素全在）。所以 VoiceOver 的遍历路径通得过，只是没有在真机上听过。
  需要用 Inspector 检查列表、表格的内容时，临时把 `accessibility.c` 里的 `kind` 都当成 2（语义分组）即可看到子元素。

## 触点

`GPUITouchRelay`（永远不识别、不取消、不延迟的 `UIGestureRecognizer`）把每个 `UITouch` 转给 `@mobile.pointer`：
触点编号取空闲槽位，时间 `timestamp * 1000`，同一次回调里有几个触点移动时除最后一个外 `more = true`。
单指的第一个按下由轻点识别器的代理转发（保证先于单指的 `TouchDown`），中继按触点去重。

返回 `true`（框架接管）时：取消已开始的单指手势（`cancelPan`），并把轻点、平移、长按三个识别器的 `isEnabled`
设为 `NO`，所有手指抬起后恢复。框架在序列剩余时间里丢弃宿主迟到的单指事件。

松手速度（列表惯性、纵向面板、边缘返回）：手指最后一次真的挪动到抬起超过 0.1 秒按零算，和其他宿主一致。比的是
`UITouch.timestamp`；位置没变的移动事件不算挪动。不这样做的话，停住后系统没有事件可给，`velocityInView` 还是停住前的值。

## 文字选择

- `show(token, 矩形, available)` → `UIEditMenuInteraction.presentEditMenuWithConfiguration`，代理的 `targetRect` 返回选区
  矩形，菜单项由 `available` 位掩码生成；令牌不变时用 `reloadVisibleMenu` + `updateVisibleMenuPosition` 原地更新。
  菜单文字取自 UIKit 自己的本地化表（`Cut`、`Copy`、`Paste`、`Select`、`Select All`），按系统首选语言找 `lproj`（应用没有声明
  本地化时 `NSBundle` 默认只给英文）。
- 选了菜单项 → `edit_menu_action(token, code)`。UIKit 先报告菜单关闭、后执行动作，所以关闭通知
  （`edit_menu_dismissed`）延后一个运行循环，选了菜单项时不发，避免把令牌作废。自己调用 `hide`、重新弹出时的
  `willDismiss` 不上报。
- 放大镜：iOS 17 起 `UITextLoupeSession`，跟随框架给的被放大的点（插入点），不是手指；`hide` 时 `invalidate`。
  iOS 16 没有公开的放大镜接口，不实现（拖手柄时仍能看到手柄和选区）。

## 原生视图

应用在启动时登记工厂，框架不预先登记任何 kind。

```swift
GPUIPlatformViews.register("webview") { context in      // context.id / kind / channel / params / messenger
    let web = WKWebView()
    context.onParams { params in /* 参数变了：更新，不重建 */ }
    context.onDispose { web.stopLoading() }
    context.messenger.setMethodHandler(context.channel) { method, _ in .string("ok") }  // 每实例通道
    return web
}
```

没有 Swift 的独立构建（`scripts/ios.sh`）用 ObjC/C 接口：`gpui_ios_register_platform_view(@"webview", ^UIView *(GPUIPlatformViewRequest *request) {...})`，
见 `examples/ios_embed/webview.c`。工厂返回 `nil` 前写 `request.failure`，MoonBit 一侧收到 `Failed(原因)`；没有登记的 kind 也是
`Failed`。创建成功发 `Created`。`onDispose` 在视图销毁时回调（后登记的先回调）；Swift 接口在销毁时自动清掉
`context.channel` 上登记的通道处理器。

结构：`GPUIPlatformViewContainer` 盖在画布上，和画布同样大。每个视图装在一个槽里：

```
槽（frame = 视图位置，layer.mask = 可见区域减去 covers）
 └ 圆角层（layer.mask = 带圆角的裁剪形状）
    └ 原生视图（铺满）
```

- `covers` 先和可见区域做精确的矩形差（得到互不重叠的矩形，不依赖 even-odd），再作为遮罩；圆角是另一层遮罩，两层的交集就是
  最终显示的部分，所以圆角和挖空互不影响。遮罩输入没变时不重建路径。
- 一次同步在一个 `CATransaction`（关闭隐式动画）里按销毁、创建、参数、布局的顺序应用，`z` 决定兄弟视图的层叠；
  `frame` 之外的部分靠遮罩裁掉，视图按真实大小布局，滚动时不会被压扁。
- 命中：容器的 `hitTest` 调用 `platform_view_hit_test(x, y)`，返回编号才把触摸交给那个视图，否则穿透到画布。
- 事件 `Created`/`Failed` 在下一个运行循环里回调，不在 `frame` 里同步调用入口。页面离开时销毁全部视图并调
  `platform_views_reset()`，回来后框架重新创建。
- 画面和原生视图不是同一个提交：Metal 图层异步呈现，滚动很快时视图可能和画布差一帧（`CAMetalLayer` 的
  `presentsWithTransaction` 在共享的 `internal/native_gpu` 里，没有改）。
- 第三方视图自己的无障碍元素由视图自己提供；VoiceOver 会把它和画布上的元素分别遍历。

## 软键盘

画布下沿约束在 `keyboardLayoutGuide` 上沿，键盘弹出时视口变矮，框架把正在输入的框滚到键盘上方（`ui/input_reveal.mbt`）。
键盘动画在跑、且只有画布高度在变时，`tick:` 按画布图层 `presentationLayer` 当时的高度排版，内容跟着键盘走；动画结束或被移除、
宽度同时在变（旋转）、拿不到呈现层时直接用最终尺寸。图层的 `contentsGravity` 设为靠左上（`internal/native_gpu/metal.c`），
尺寸和画面差一帧时露出窗口底色而不是拉伸。

键盘完全移出屏幕时（`UIKeyboardWillChangeFrameNotification` 的终点和视图没有交集），画布不再看 `keyboardLayoutGuide`，直接接
安全区底边（`setKeyboardHidden:`）。输入框带工具栏（`inputAccessoryView`，数字和小数键盘的“完成”“下一项”）时，键盘收起后这条
参考线会停在工具栏的高度，不回到安全区底边。这时通知里的动画时长也是 0，时长改取 `UIView.inheritedAnimationDuration`。
`becomeFirstResponder`、`resignFirstResponder` 会同步等键盘服务，量到 16–305 ms，第一次弹出最久，期间主线程不占 CPU，采样看不出来。
它们在画完一帧之后才调用，所以 `internal/mobile` 用 `App::hold_motion` 包住，这段时间不算进动画。
改了这里之后运行 `sh tools/ios_keyboard_check/run.sh`，它在模拟器上轮流弹出、收起三种键盘，铺满屏幕与否各检查一遍。

## 窗口底色

应用用 `Window::set_background(color)` 在运行中换底色（画廊在 `KitGallery::render` 里按主题设）。框架在 `frame` 里、提交画面之前
把第一帧和之后每次变化的颜色交给 `@mobile.set_background_sink`；`ios/run.mbt` 登记它，调用 `gpui_mobile_set_background`：更新
静态的 `background`、视图和画布的 `backgroundColor`，并 `setNeedsStatusBarAppearanceUpdate`（状态栏图标的明暗按颜色亮度）。
画布外的条带——状态栏区域、横屏的安全区、键盘后面——跟着它变。颜色记在静态变量里，Swift 宿主里 `GPUIViewController`
被多次创建时也沿用最新的颜色；导航栈里保留 `systemBackgroundColor` 的规则不变。

## 系统语言

`NSLocale.preferredLanguages`（每行一个标签）在场景激活和 `NSCurrentLocaleDidChangeNotification` 时推给
`@mobile.set_system_locale_tags`，相同的标签不重复传。布局方向由框架从语言推出（阿拉伯语、希伯来语等为从右到左），
不再从 `effectiveUserInterfaceLayoutDirection` 取。`App::set_scrollbar_visibility`：iOS 没有“始终显示滚动条”的系统设置，
宿主不调用。

## 系统文字大小

`GPUIViewController` 每帧之前看一次 `preferredContentSizeCategory`，档位变了就把正文字号（`UIFontTextStyleBody`）除以 17 交给
`App::set_system_text_scale`，包括辅助功能里的五个大字号档。档位变化会触发一帧，改了立即生效。

## 渲染出错后恢复

Metal 命令执行失败、取不到画布、创建渲染器失败都不断开窗口：释放渲染器，立即重建，再失败依次等 250 毫秒、1 秒，之后每 4 秒一次，
成功一帧后重新计数。等待期间输入照常工作。立即重建也失败时用 `NSLog` 写一条 `Moonbow: 移动端呈现失败：…`。

## 已有工程迁移

框架这一侧没有破坏性的接口变化，已有应用重新构建即可：

1. 升级框架目录（`GPUI_ROOT`）和 `moon.mod` 里的依赖。`ios/` 新增了 `accessibility.c`、`edit_menu.c`、`platform_views.c`（由
   `ios/moon.pkg` 的 `native-stub` 带上，Xcode 工程不用改）和 `ios/swift/PlatformViews.swift`（同步组指向框架的
   `ios/swift`，或 mb 汇集的 `MOONBOW_IOS_HOST` 时自动编进去）。
2. 自己改过 `GPUIViewController` 的话：触点现在经过 `GPUITouchRelay`，识别器在框架接管序列时会被临时关掉。
3. 应用里自己传布局方向（读 `traits` 的第 4 位）的做法要去掉；需要固定方向用 `LayoutDirection::set_global`。
4. 需要原生视图的应用：在 `registerNativeServices`（Swift）里登记工厂，MoonBit 里用 `@ui.platform_view`；
   `templates/ios/Runner/NativeServices.swift` 的注释里有示例。
5. 读屏、编辑菜单、系统语言不需要应用做任何事。读屏元素的名字来自组件的 `a11y_` 声明，见 [accessibility.md](accessibility.md)。
6. 上架 App Store 需要隐私清单：把模板的 [`Runner/PrivacyInfo.xcprivacy`](../templates/ios/Runner/PrivacyInfo.xcprivacy) 复制到
   `ios/Runner/`，再补上应用和其他依赖用到的接口，见[本地存储](storage.md#ios-隐私清单)。
7. 接收链接、恢复状态要在 `SceneDelegate` 里转发几个回调，代码见[生命周期和状态恢复](lifecycle.md#已有工程迁移)。不改也能运行，
   只是收不到链接、不能恢复；生命周期不用改。

## 验收

环境：Xcode 27.3（构建用 iOS 27.3 SDK），专用模拟器 iPhone 17 Pro，iOS 26.5，arm64；验收用示例 `examples/ios_counter`、
`examples/ios_embed`（`scripts/ios.sh simulator examples/ios_embed`）。截图在 `docs/images/host-ios/`。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 读屏元素 | `orca emulator ax`（serve-sim 的 `AXPTranslator`）读计数器 | 按钮“减一 −”“清零”“加一 +”、静态文字“0”，带边界；增量更新后文字变成“3” |
| 读屏激活 | 一次性工具（`AXPTranslator` + CoreSimulator，和 Accessibility Inspector 同一条路径）对“加一”执行 `AXPress` | 系统调用了元素的 `accessibilityActivate`，宿主执行 `Click`，计数 0→1→3，见 `ax-press-counter.png` |
| 多指 | 双指注入：张开、旋转、双指轻点 | 缩放到上限 2.5、旋转 90°、“双指轻点 1 次”，见 `pinch-rotate.png`；单指轻点、滚动仍正常 |
| 文字选择 | 长按选词 | 出现手柄、`UIEditMenuInteraction` 菜单（“拷贝 / 全选”，随系统语言），拖手柄时出现系统放大镜，松手后菜单重新出现（`edit-menu-zh.png`、`magnifier.png`）；复制后粘贴到输入框成功（`paste-result.png`） |
| 原生视图 | `examples/ios_embed`：WKWebView 带圆角显示；弹层盖住时被盖的部分挖空；页面滚动时视图跟随并被画布边缘裁剪；滚出时隐藏 | 网页内计数：点网页 +1，点弹层覆盖的网页区域不变，见 `webview-popup-covers.png`、`webview-scroll-clip.png` |
| 返回手势 | 弹层打开时左边缘右划 | 弹层关闭（演示里 `Window::on_back` 处理 `Released`） |
| 语言 | 模拟器系统语言中文 → 阿拉伯语 → 英语 | 语言标签 `zh`/`ar`/`en`；kit 文案“确定 / 取消 / 请选择”→ 内置没有阿拉伯语，回退英语 → “OK / Cancel / Select…”；阿拉伯语下 `flex_row_dir` 的行镜像（`lang-zh.png`、`lang-ar-rtl.png`、`lang-en-dialog.png`） |
| Xcode 宿主 | `scripts/create-ios.sh` 生成工程，`xcodebuild -scheme Runner -sdk iphonesimulator` | `BUILD SUCCEEDED`（含新增的 C 文件和 `PlatformViews.swift`） |

第二轮（框架挖空范围、读屏映射、kit 读屏语义变更之后）：专用模拟器 iPhone 17 Pro（iOS 26.5）和 iPad Pro 11 英寸，
画廊用临时示例（已删除）挂载，`--page N` 选页。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| Xcode 宿主（第二轮） | 改完读屏元素、窗口底色之后重新用 `scripts/create-ios.sh` 生成工程，`xcodebuild` 构建并在 iPad 模拟器运行 | `BUILD SUCCEEDED`，应用启动显示“本机信息”，状态栏区域和页面底色一致（Swift 宿主的 `GPUIViewController` 路径） |
| 挖空范围 | `ios_embed` 弹层盖在网页上，滚动 | 只挖出弹层卡片本身（阴影不挖），WebView 圆角保留，滚动时挖空跟着走并被画布边缘裁剪；点卡片的标题、内边距、底边网页计数不变，点卡片外侧网页计数 +1（`webview-popup-covers.png`、`webview-scroll-clip.png`）。卡片的圆角处露出的是画布底色，是矩形挖空的固有代价 |
| `ios_embed` 链接 | `main.mbt` 里 `if @host.IOS { register_webview() }`，WebKit 由 `build.js` 链接 | 构建通过，WebView 显示，点网页计数 +1（`embed-final.png`） |
| 菜单按钮 | 画廊“菜单”页，合并节点后带 `Focus` 动作的下拉按钮 | 仍是一个元素“文件”（值“弹出菜单”，展开前后 `Expanded=0/1`），`AXPress` 打开菜单，选“新建”后菜单收起、“最近一次动作：新建”（`menu-opened.png`） |
| 表单（提交前） | 画廊“数据”页（iPad） | 名字：标签“名字”、值“你的名字, 必填”、提示“至少两个字”；邮箱：值“name@example.com, 必填”；年龄：值“18 以上”；条款：静态文字“条款”+按钮“我同意服务条款”（值“未选中, 必填”）。标签、说明文字不再单独成元素，没有重复 |
| 表单（提交后） | 点“提交”（`AXPress` 和真实触摸结果一致） | 名字：值“你的名字, 必填, 输入无效”、提示“此项必填”（错误取代说明）；邮箱同；条款复选框：值“未选中, 必填, 输入无效”、提示“请先同意条款”（`form-errors-ipad.png`） |
| 设置页 | 画廊第 13 页（iPad） | 标题、说明用 `labelled_by`/`described_by` 引用后不再单独成元素：“深色模式”开关（`ToggleButton`，值“1”，提示“关闭后使用浅色主题”）；“界面语言”一个按钮，值“简体中文, 弹出菜单”，提示“切换后立即生效”；“字号”一个可调节元素，值“13”，提示“编辑器和列表的基准字号”（里面的减少、增加按钮和数值文字不再列出）；“显示行号”按钮 `Selected` |
| 导航页 | 画廊第 8 页 | 侧边栏项目：“收件箱”值“12, 当前页”，“文档”值`Expanded`，“归档”`NotEnabled`；分页：“第 5 页”值“当前页”，省略号“更多页”值“弹出菜单”，分组说明“第 5 页，共 20 页”；工具栏“斜体”是切换按钮（值“1”） |
| 表格页 | 画廊第 7 页 | 系统树给出表格 41 行 × 12 列（`RowCount`/`ColumnCount`）；单元格内容临时把容器当语义分组读到：表头“ID”“姓名”……，排序按钮“按“ID”排序”（名字带列名），说明是当前方向——点一次后按钮的说明和表头的值都是“降序”，再点一次“升序”；每个单元格各读一次，行不再念合并文字 |
| 数据页 | 画廊第 9 页 | 树项目值“2 级, 第 2 项，共 8 项”，`Expanded`、`Selected` 状态。四棵树都带名字（“单选”“多选”“懒加载”“一万个节点”），名字和上方小标题相同时不重复；“多选”读成“多选，值：可多选”一个元素。横屏、iPad 和竖屏（见第三轮）上四棵树的项目都在（“懒加载”“云端的文件夹 … 第 1 项，共 3 项”，“一万个节点”“节点 0 … 第 1 项，共 10000 项”）。虚拟化的树只给看得见的行建节点，滚到屏幕外时没有项目 |
| 输入与选择页 | 画廊第 10 页 | 评分：一个组“评分”加 5 个“n 星”按钮（值“第 n 项，共 5 项”，选中的 `Selected`），组上没有增减动作，不再有重复的可调节元素；时间输入的小时、分钟是可调节元素（值“09”）；输入无效的时间读成“时间, 输入无效”；步骤条每步一个按钮，当前步值“当前步骤” |
| 深浅色 | `simctl ui appearance dark/light`，应用运行中；点画廊右上角“深色主题”开关 | 画廊首页、数据页表单、对话框页、设置页和输入框底色、边框、文字立即跟着变；输入组字（“ab”，拼音候选条）可读；状态栏区域跟着窗口底色变，状态栏文字明暗也换；系统深色时用应用开关切到浅色，状态栏区域随之变浅（`dark-form-ipad.png`、`dark-keyboard-ipad.png`、`theme-switch-light-ipad.png`、`light-form-after-dark-ipad.png`）。软键盘本体后面的条带在第三轮验证 |
| `ios_todo` 回归 | 输入法输入、添加、勾选、滚动、删除 | 输入“milk”出现下划线组字和拼音候选条，点“添加”入列表（2→3 项未完成）；勾选后 3→2；连续添加到 10 项后单指滚动正常；点“删除”10→9（`todo-ime.png`、`todo-scrolled.png`）。注：模拟器的拼音键盘会把数字键当作选候选，输入“x2”“x4”得到的是候选字，不是应用的问题 |

第三轮（画廊改成窄屏折行之后）：专用模拟器 iPhone 17 Pro（iOS 26.5）竖屏，画廊用临时示例（已删除）挂载。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 16 页竖屏 | 逐页滚到底看画面 | 第 0–14 页没有出屏、重叠或一字一行（`gallery-portrait-pages-0-7.png`、`gallery-portrait-pages-8-15.png` 是各页首屏）。第 1 页“六种样式”的几条标签条在卡片右缘裁掉末尾标签，标签条本身可横滑（触摸实测移动 12 pt 到头）；轮播页三张卡片宽度不一；通知页进页时的四条通知盖住页面，逐条关掉后版面正常 |
| 停靠面板 | 点两侧按钮展开、收起 | 能展开、能收起。当时两侧同时展开时中心区宽度为 0、右侧面板出屏，第四轮复验已修复 |
| 状态栏、基础表格 | 触摸横滑、竖滑 | 基础表格横向移动 30 pt（到头），状态栏移动 356 pt（到头露出“UTF-8 MoonBit”）；横滑时整页不动，竖滑时整页滚动、横向偏移保持（`gallery-hscroll-portrait.png`） |
| 读屏复读 | `AXPTranslator` 读系统树 | 数据页四棵树滚到可见后都有项目；表单“重置”“提交”滚到后在屏内，`AXPress`“提交”后名字、邮箱、条款读成“输入无效”，`AXPress`“重置”后消失（`gallery-form-trees-portrait.png`） |
| 表单触摸 | 触摸“提交”“重置” | 两个按钮都生效。当时触摸“重置”后“名字”又显示“此项必填”（`form-touch-portrait.png`）；框架侧已改，模拟器上未复验 |
| 软键盘 | 触摸聚焦输入框，软键盘弹出；取点读颜色 | 键盘上方条带和键盘圆角后面与窗口底色一致：浅色 `#ffffff`，深色 `#0a0a0a`（状态栏区域同色；键盘面板本身是 `#e2e4e8`/`#181818`）（`keyboard-portrait.png`）。键盘上沿以上的焦点输入框可见；屏幕下部的输入框当时聚焦后被键盘盖住，第四轮已修复。没有改模拟器偏好 |
| `accessibilityScroll:` | 进程内直接调用（不是 VoiceOver 实测） | 页面顶部 `down` 返回 NO；`up`、`down` 返回 YES，整页移动约 611 pt 再移回；状态栏 `left`、`right` 返回 YES 并横向移动，到头后返回 NO |
| `accessibilityPerformEscape` | 进程内直接调用（不是 VoiceOver 实测） | 没有弹层时返回 NO；对话框、菜单栏菜单打开时返回 YES 并关闭（`a11y-escape-portrait.png`） |

第四轮（三个框架问题修复之后）：同一台专用模拟器，边验边记。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 键盘拉伸 | 录屏 60fps 抽帧量像素位置 | 修之前键盘弹出时有一帧画面被纵向拉伸（476 pt 的画面铺到 778 pt 的图层上）。`internal/native_gpu/metal.c` 给 iOS 图层设 `contentsGravity` 之后，弹出、收起的帧里没有拉伸、颠倒和错位 |
| 键盘跟随 | 输入框靠下的临时表单页（6 个“下一项”框、1 个多行框、1 个原生红色视图），弹出、收起各录一次 | 正在输入的框随键盘逐帧单调上移，原生视图和下面的画布内容间距全程 36–37 px 不变（`keyboard-follow-portrait.png`）。开头两三帧画布比键盘慢，聚焦框被短暂遮住约 10 px |
| 键盘跟随耗时 | 同一页临时打点，和关掉跟随的旧行为比较 | 跟随时每帧 1.6–1.9 ms（帧预算 16.7 ms），动画内最大 4.6 ms；5 段动画里 3 段各丢 1 帧（最大间隔 33 ms）。旧行为整段动画只排一两帧、内容一步跳过去 |
| 减少动态效果 | 本设备打开“减少动态效果”后重复 | 跟随正常，终值准确 |
| 快速开合 | 进程内每 0.12 秒收起或弹出一次，共 61 次 | 停下后画布、视口高度一致（476 pt），没有停在中间尺寸。框架焦点一直在，宿主会重新弹出键盘，所以只覆盖了“键盘开着”的终态 |
| 动画中切后台 | 连续开合时按 Home，几秒后回前台 | 剩下的开合跑完后停在准确尺寸（476 pt）。单次动画被打断且之后再没有键盘事件的情形没有单独造出来（此时图层上没有动画，直接用最终尺寸） |
| 手动滚走 | 聚焦下部输入框后手指把它滚到键盘后面，等 6 秒，再敲一个字母 | 不被拉回（偏移停在 0）；敲字后滚回键盘上方 |
| “下一项” | 在“字段5”按键盘的下一项，焦点到键盘后面的多行框 | 滚出光标和上下各 20 pt |
| 多行输入框 | 连续回车 6 次再打字 | 框长到 7 行，光标行一直在键盘上方，拼音候选条不盖它 |
| 横竖屏切换 | 键盘开着时转到横屏再转回，录屏抽帧 | 视口 476 → 198 → 476 pt，横屏自动加大偏移露出输入框；过渡帧里没有拉伸、颠倒或错位 |
| 露出区域颜色 | 深色、浅色各录一次键盘收起，逐帧取画布最左列 | 只有窗口底色和键盘面板两种颜色（及录像压缩的近似色） |
| 画廊数据页表单 | “年龄”“名字”停在屏幕下部时聚焦；键盘开着转横屏 | 竖屏滚到键盘上方，录屏里单调移动、不来回跳；横屏可见（`keyboard-data-form.png`）。起初转回竖屏时聚焦框留在键盘后面（视口变高、折行重排，框架只在变矮时滚）|
| 转屏复验（`ui/input_reveal.mbt` 改为宽度变化也检查之后） | 键盘开着竖→横、横→竖各两次；再先把框滚走再来回转 | 四次都完整可见；滚走后两个方向都不被拉回（`keyboard-rotate-back.png`）|
| emoji 显示 | 临时页，12 / 16 / 22 / 34 pt：`😀 👍🏽 👨‍👩‍👧 1️⃣ 🇨🇳 ❤️ 你好😀world`、`⚠️ ☀️ ©️ \| ⚠` | 都是彩色、没有方框、不压字（家庭组合是系统现在的剪影样式）；裸 `⚠` 是文字样式（`emoji-portrait.png`）。当时带 U+FE0F 的键帽 `1️⃣ #️⃣` 后面多一个 em 的空白，**已修**：Apple Color Emoji 的 `morx` 把 U+FE0F 换成“已删除”标记 0xFFFF，后面的查表子表又拿它当字形号，越界读出一个字形（`vendor/moon_swash/internal/aat_lookup.mbt`） |
| emoji 退格 | 输入框放上述字符，光标在末尾，逐次点软键盘删除键并读码点 | 每次删掉一个完整字素（键帽 3 个码点、家庭 5 个、`⚠️` 连同 U+FE0F），无残留（`emoji-backspace.png`） |
| 输入框长按选词的手柄 | 长按输入框里的字 | 原来插入点处多出两个黑色圆点（系统给隐藏编辑器画的选区手柄），盖住了终点手柄；编辑器不再给出选区矩形后只剩画布画的两个手柄（`selection-handles.png`） |
| 停靠面板（`kit/dock.mbt` 改后） | 画廊第 15 页：展开左侧，点中心区只露出 29 pt 的“预览”标签，再点它的关闭按钮，然后展开右侧 | 标签滚到整个露出，关闭按钮点得到；左侧折叠按钮一直在；展开右侧时左侧自动收起，中心区和右侧面板都在屏内；读屏元素的边界不超出标签栏（露出部分之外的裁掉）（`gallery-dock-portrait.png`） |
| 设置页（`kit/setting.mbt` 改后） | 画廊第 13 页，竖屏和横屏；放大看卡片分隔线两端和圆角 | 竖屏单栏，横屏切成侧栏加内容两栏；分隔线正好接到两侧边框，卡片两侧和底部没有多余的线，圆角外不露直角（`settings-portrait.png`）。当时横屏上滑内容区会把侧栏条目一起滚走，已改，见第六轮 |

第五轮（补第四轮没验到的）：专用模拟器 iPhone 17 Pro（iOS 26.5），画廊和一页临时输入框页用临时示例（已删除）挂载。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 跨应用粘贴 | 在模拟器的 Safari 里长按拷贝一个单词，回到应用长按输入框 | 长按时不弹“允许粘贴”，菜单里有“粘贴”；点了“粘贴”系统才问“想从‘Safari浏览器’粘贴”。选“不允许粘贴”内容和选区不变、应用不退出；再来一次选“允许粘贴”，文字进框并替换选区。应用内拷贝后粘贴不弹询问（`paste-crossapp.png`） |
| 表单“重置” | 画廊数据页：触摸“提交”（焦点回到“名字”、软键盘弹出、三处报错），再触摸“重置” | 通过。“名字”回到说明“至少两个字”，不再显示“此项必填”，其余错误清掉（`form-reset-touch.png`） |
| 轻点对话框、下拉框、菜单 | 触摸打开“表单”对话框后点“取消”、点遮罩（正下方是“居中”按钮）；下拉框选项、菜单项；下拉框、菜单开着时点右上角“深色主题”开关 | 对话框不穿透、键盘收起；选项和菜单项生效；没有出现误校验或焦点框乱跳。**下拉框和菜单点外面会穿透**：浮层关闭的同时开关也被切换（`overlay-tap.png`：对话框、下拉框、菜单各一组前后） |
| 下拉框点穿（`Window::consume_press` 修复后） | 画廊第 6 个页签打开 Large 下拉框，点“深色主题”开关两次 | 通过。第一下只关列表，第二下才切换主题（`overlay-tap-fixed.png`） |
| 键帽 `1️⃣ #️⃣ *️⃣` | 临时页 34 pt：带和不带 U+FE0F 的两行量行尾像素，后接汉字；输入框里光标放末尾，逐次点软键盘删除键并读码点 | 通过。两行行尾同在第 360 像素，汉字紧挨着键帽，光标贴在最后一个键帽后面；每次退格删掉一个完整键帽（3 个码点），长按只选中一个键帽（`keycap-width-backspace.png`） |
| 通知页 | 画廊第 15 个页签（下标 14），竖屏和横屏，触摸推送、关闭 | 竖屏：四条堆叠、5 秒自动消失、带操作按钮的留下、左下角位置正常（`notifications-portrait.png`）。横屏：进页自带的常驻通知靠右堆叠，“全部关闭”、上方居中正常（`notifications-landscape.png`）。当时发现的卡片不挡触摸、两个位置重叠、左下角要滚页面才看得到，已改，见第六轮 |
| `ios_todo` 软键盘 | 触摸输入框，在拼音键盘上敲“nihao”，选候选，点“添加” | 通过。键盘弹出；组字带下划线、候选条正常；“你好”进框；点“添加”入列表（`todo-keyboard-zh.png`）。当时点“添加”后键盘随即收起，已改，见第六轮 |
| 键盘开着切换中英文、emoji 面板 | 聚焦下部输入框，录屏 60 fps 逐帧量输入框高度和上下元素 | 通过。中英文同高，emoji 面板高约 52 pt，输入框都在键盘上方；各帧输入框高度恒为 99 px（±1），没有拉伸。emoji 换回字母键盘时有 1 帧新露出的区域是窗口底色（`keyboard-panel-switch.png`） |
| 键盘动画中手指滚动 | 点下部输入框后在键盘弹起途中拖动，录屏逐帧量聚焦框上沿 | 画面不拉伸。起初下拖时框在键盘上沿附近来回跳，`ui/input_reveal.mbt` 改后重录（`keyboard-drag-after-fix.png`）：上拖单调跟手和惯性（1782→202 px）；动画尾段落指下拖，先升后随手指下移，不再拉回；按住不动照常露出。页面在顶部、动画开始前就下拖或下甩的情形见第六轮 |

第六轮（复验最近几批修复）：专用模拟器 iPhone 17 Pro（iOS 26.5），从固定快照构建；画廊、输入框页、控件页和“弹出框里放下拉框和输入框”页用临时示例挂载（只建在构建快照里，不在仓库）。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 第 4 页（菜单）触摸 | 画廊第 4 页，每组都重新进页；看主题色和画面 | 通过。进页后“深色主题”开关、页签、菜单栏“文件”各一次点中；“文件”开着时点开关只关菜单，再点才切换；开着时点“编辑”直接换过去，“最近打开”子菜单展开时也一样；常驻菜单展开“查找”子菜单后点开关，第一下只收起子菜单，第二下才切换；长按弹出右键菜单后点开关只关闭菜单（`menu-page-touch.png`） |
| 其余 15 页的开关 | 画廊第 0–3、5–15 页各进一次，点“深色主题”开关，量页头底色 | 通过。15 页都从 `#ffffff` 变成 `#0a0a0a`（`theme-toggle-all-pages.png`） |
| 弹出框嵌套 | 临时页：弹出框里放下拉框（苹果、香蕉、樱桃）和预填“hello world”的输入框 | 通过。下拉框里选“香蕉”生效，弹出框不关；长按输入框出现“剪切 / 拷贝 / 全选”，点“拷贝”后弹出框不关，模拟器剪贴板是 `hello`（`popover-nested.png`） |
| 通知页（修复后） | 画廊第 14 页。竖屏点“警告”“上方居中”；等自动消失的走掉后再推一张“警告”，在第二张卡片上点它盖住的“左下角”按钮位置；向右横滑第二张；横屏点“左下角”；横屏点“警告”“上方居中”后向左横滑“注意” | 通过。两个位置的卡片上下排开、互不遮挡；点卡片盖住的按钮位置，按钮不触发；向右、向左横滑都能关闭卡片；横屏时左下角通知完整在可见区内（`notifications-fixed.png`），右上角和上方居中并成右侧一列，超出屏高的要关掉上面的才看得到（`notifications-landscape-fixed.png`） |
| 命令面板快捷键 | 画廊数据页滚到命令面板 | 通过。显示 `⌘,`、`⌘N`、`⌘O`、`⌥⌘S`（`command-palette-shortcuts.png`） |
| 表单里点按钮时的键盘 | 画廊数据页，软键盘开着、焦点在“名字”：点“提交”，再点“重置”（按读屏树的新位置，报错行会把按钮下移），再敲一个字母 | 通过。两个按钮都生效，键盘不收，焦点仍在“名字”（字母进了框），“重置”后没有“此项必填”（`form-keyboard-buttons.png`） |
| 点别的控件时的键盘 | 临时页：输入框加开关、滑块、页签、按钮、下拉框，键盘开着逐个点 | 开关、滑块、页签、按钮都生效，键盘不收，焦点仍在输入框；点空白处同样不收（数据页点卡片标题区也一样）。弹出下拉框时键盘收起、下拉框拿走焦点，选完一项后键盘不再弹回（`keyboard-controls.png`） |
| `ios_todo` 点“添加” | 聚焦输入框，拼音输入、选候选、点“添加”两次；第三次在组字中直接点“添加”；最后点空白处 | 通过（`examples/showcase/todo.mbt` 的“添加”按下时 `prevent_default` 之后；修之前加完一条键盘就收了）。连续添加时键盘一直在、不用重新点输入框；组字中的 `hao` 没丢，入了列表；点空白处键盘收起（`todo-add-keyboard.png`） |
| 键盘动画中手指滚动（页面在顶部） | 临时页：页面在顶部时点下部输入框，落指分别在动画开始前下拖、开始前下甩、中段下拖、中段上拖；录屏 60 fps 逐帧量聚焦框上沿 | 通过。动画开始前下拖、下甩：框单调上移（1830→1474 px），停在键盘上方。中段下拖：先升到 1540 px 再随手指下移（只转向一次），手指把页面拉回顶部，框停在键盘后面，不被拉回。中段上拖：单调上移（1830→190 px，含惯性）（`keyboard-drag-top.png`） |
| 设置页滚动 | 画廊第 13 页。横屏：内容区上滑、侧栏上滑、点侧栏搜索框、打开“界面语言”下拉框、键盘开着上滑侧栏。竖屏：点搜索框弹键盘后上滑 | 通过。横屏内容区滚到最后一项“显示行号”、下方不被 Home 指示条压住，侧栏不动；侧栏上滑时内容不动，列表放得下时侧栏也不动；键盘弹起后搜索框可见，列表放不下时侧栏列表自己滚到“网络”、内容不动（`settings-sidebar-scroll.png`）；下拉框打开使键盘收起，侧栏和内容恢复全高，点外面关掉下拉框后焦点回到搜索框、键盘重新弹出（`settings-landscape.png`）。竖屏单栏整体滚动，搜索框和页签随内容滚走，键盘不收（`settings-portrait-scroll.png`） |
| 快速滑到头之后马上点 | 修之前：数据页快速上滑到页底，画面停住后约 1–2 秒点控件 | 修之前不通过：“深色主题”开关要点两次；点“名字”3 次都没弹键盘。原因：惯性计时按速度降到 10 pt/s 才停（约 2–3 秒），不管内容是否还能滚，期间的按下被当作“按停惯性”吞掉（`momentum-tap-swallowed.png`） |
| 快速滑到头之后马上点（修复后） | `@mobile.event` 的滚动位移返回画面是否要重画，`ios/uikit.c` 的惯性帧没带来变化就停惯性。松手后约 0.5 秒点控件（到底、到顶）；长页面还在滑时点开关；同样的甩动比改前的停下位置；右键菜单开着甩背景后点菜单项；`ios_todo` 加到 16 项后甩动 | 通过。到底、到顶后第一下就生效（开关切换，“名字”弹出键盘）；还在滑时点一下只停住、不触发。没有提前停：输入框页最后几帧步长平滑降到 0.167 pt（正好 10 pt/s 的阈值）；和改前相比，页面多滑约 20 pt，嵌套的表格纵向差 6 pt 以内，页签条少走 6–15 pt（改前两次之间本身差约 8 pt）。右键菜单开着甩背景后点“复制”一下生效。`ios_todo` 列表惯性到底，在底部再甩后点勾选框一下生效（`momentum-tap-fixed.png`） |

第七轮（横滑控件、第二指、主题开关、汉字和符号字形）：专用模拟器 iPhone 17 Pro（iOS 26.5），主仓最新代码的快照，临时示例挂载画廊和字形页。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 轮播和页面滚动 | 画廊第 11 页：从横向轮播上带横向漂移地竖滑；轮播上横滑；滚下去后在竖向轮播上竖滑 | 通过。竖滑时页面滚动、轮播仍是第二页；横滑换到第三页、页面不动；竖向轮播从“上”换到“中”、页面不动（`carousel-drag.png`） |
| 图表和页面滚动 | 画廊第 12 页折线图：带横向漂移地竖滑；按住横滑，途中截图 | 通过。竖滑时页面滚动、不出气泡；横滑时气泡从“二月”跟到“五月”、页面不动，松手后气泡停在最后位置（`chart-drag.png`） |
| 滚到一半落第二指 | 画廊第 0 页：第一指拖动约 60 pt 后停住，第二指落在“默认”按钮上，一起抬起；再单指滚动，然后点按钮 | 通过。两指都到达应用，没有误点击（仍是“点了 0 次”），之后单指能滚，按钮第一下就记数（`second-finger-scroll.png`）。当时发现停住不发事件再抬手会按停住前的速度甩出去，已改，见第八轮 |
| 设置页“深色模式” | 画廊第 13 页：点页头“深色主题”，再点设置项“深色模式”两次 | 通过。两个开关的值始终一致，整个应用跟着换主题（`settings-theme-sync.png`） |
| 汉字和符号字形 | 临时页，同一进程 `app.set_locale`：`zh-CN`→`zh-TW`→`ja`→`ko`→`zh-CN`→`ja`→`zh-TW`→`zh-CN` | 汉字、全角标点按地区变化；两次切回 `zh-CN` 与最初逐像素一致；裸 `⚠ ☀ ↗ ✔ ❤ ©` 单色（字形和大小随地区的回退字体略有不同），带 U+FE0F 的和默认 emoji 是彩色，国旗在 `⚠` 之后仍是彩色；`monospace` 两行同宽（`han-symbols-locale.png`）。当时的页面把假名和汉字、谚文排在同一行，没测出单独一行假名会随切过的语言变样，见第九轮 |

第八轮（停住再抬手的速度）：同一类专用模拟器，临时示例里放长列表、可拖的 `kit` 面板和 `Navigation` 返回页；快速拖动指
8 步、每步 16 ms。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 列表停住再抬手 | 拖 200 pt，停 0.3 秒不发事件，或持续发位置不变的移动事件，再抬手；另试停 60 ms、150 ms | 通过。改前偏移滑到 877、905 pt，改后停在 150 pt（识别阈值吃掉开头几步）。停 60 ms 仍按速度甩（改前 861、改后 843 pt），停 150 ms 不甩 |
| 正常甩动 | 快、中两种速度各甩 5 次，量停下的偏移 | 通过。快甩均值改前 724、改后 735 pt（单次 707–750 之间波动），中速 413.5、414.6 pt |
| 停住抬手后马上点 | 停 0.3 秒抬手，150 ms 后点一行 | 通过。改前点击被惯性吞掉（0 次），改后第一下生效 |
| 可拖面板 | 从把手拖 80 pt、300 pt 后停住抬手；快甩 100 pt | 通过。拖 80 pt 停住：改前关掉，改后弹回保持打开；拖 300 pt 停住按位置关掉；快甩按速度关掉 |
| 边缘返回 | 左边缘右拖 80 pt、285 pt 后停住抬手；快甩 100 pt | 通过。拖 80 pt 停住：改前出栈，改后留在本页；拖 285 pt 停住按位置出栈；快甩按速度出栈 |

第九轮（假名、键帽、字体回退）：冷启动开始，同一进程 `app.set_locale`。

| 项目 | 做法 | 结果 |
| --- | --- | --- |
| 单独一行的假名 | 页面上只有 `かな`、`カナ`：`zh-CN`→`ja`→`zh-CN` | 通过。切回与最初逐像素一致，字重正常（`kana-order.png`）。改前切过 `ja` 就变样：iOS 的苹方没有假名，回退表里又没有列别的日文字体，冷启动时落到很细的 `.CJKSymbolsFallbackHK` |
| 键帽 | `1️⃣ #️⃣ *️⃣`（带和不带空格）后面紧跟汉字，和同样排法的 emoji 行比列位置；切 `ja` 再切回 | 通过。彩色整块，汉字起点和 emoji 行相同，没有拆成数字加方框；切回逐像素一致 |
| 字形页重看 | 第七轮同一页面，和那张图按像素比；`zh-TW` 往返 | 通过。切回、`zh-TW` 往返逐像素一致；符号、emoji、等宽三类和上一轮相同；汉字换成了苹方的界面版（字形一样、略窄），标点、假名、谚文那一行随之有变化（`han-symbols-old-new.png`） |
| 韩文先出现 | 同一段汉字和假名，前面先排 `한글` 或 `abc`，`zh-CN`、`zh-TW` 各一遍 | 通过。两种顺序逐像素一致，假名是 Hiragino Sans；`zh-CN`→`ja`→`zh-CN`（单独假名页、字形页）和 `zh-CN`→`zh-TW`→`zh-CN`（字形页）往返也一致。起初不通过：苹方返回本地化族名，按匹配器给的名字找不到当前语言的字体，已改 |
| 与 `UILabel` 对照 | `直骨写今`，48 pt 和 17 pt、常规和粗体、`zh-Hans` 和 `zh-Hant`，上下排系统 `UILabel`，用 CoreText 读它实际用的字面 | **不完全一致**（`han-uilabel.png`，左本框架、右 `UILabel`）。17 pt 两边都是苹方 Text；48 pt 时 UIKit 换用 `.PingFangUIDisplay`，本框架仍用 `.PingFangUIText`。字距也不同：每字步距 48 pt 为 46.8（本框架）对 44.9 pt，17 pt 为 16.0 对 16.7 pt。笔形和粗细目测相同。以上是用界面版画汉字时量的；400–600 之后改回 `PingFang SC`（见“汉字宽度恢复”），17 pt `直骨写今` 的排版宽度为 66.27（`UILabel` 67.40），48 pt 没有重量 |
| 定稿版本补验 | `text/fonts_native.mbt` 2026-12-23 02:15:57 的版本（加了非韩语下谚文也按 `ko` 查一次）：`zh-CN` 冷启动画 `한글`、`かな`、`直骨写今` 三行，切 `ko` 再切回；韩文先出现和不出现两种顺序 | 通过。切回与冷启动逐像素一致；两种顺序逐像素一致，且和改动前不出现韩文的那一屏相同（`font-final.png`） |
| 粗体切语言往返 | `text/fonts_native.mbt` 02:25:58 的版本。`zh-CN` 冷启动，粗体（700）和常规各放 `한글`、`かな`、`カナ`、`直骨写今`；分别经 `ko`、`ja`、`zh-TW` 切回 | 通过。三条往返都和冷启动逐像素一致。首屏粗体就是真粗体：`AppleSDGothicNeo-Bold`、`HiraginoSans-W7`，汉字是 `.PingFangUITextSC-Default` 设 `wght`；墨量是常规的 1.4–1.7 倍（`bold-weight.png`）。iOS 不用另查一次粗体：系统给的是整个 `.ttc`，常规和粗体在同一个文件里 |
| 键帽、`zh-TW` 顺序重跑 | 同一版本：键帽后接汉字那一页；`zh-TW` 冷启动下韩文先出现和不出现 | 通过。汉字起点和 emoji 行相同，经 `ja` 切回逐像素一致；`zh-TW` 两种顺序逐像素一致 |
| 冻结版补验 | `font.mbt` `1885cd53`、`shape.mbt` `9d1172a5`、`fonts_native.mbt` `22871588`：和前几轮的图逐行比、语言往返；裸符号行三种顺序读字面；Zapf Dingbats（临时页从字体文件加载）画 `✔ abc 123`；`㈱ ￥ ー ・` | 汉字、标点、假名、谚文、键帽、等宽 0 差异，往返 0 差异。`㈱ ￥ ー ・` 正常：`zh-CN` 下 `㈱￥` 用苹方、`ー・` 用 Hiragino Sans，`ja` 下四个都用 Hiragino（`fallback-frozen.png`，改默认字体之前截的）。当时默认字体没有被选中，纯英文、数字和 Zapf 那一行的英文都画成 Menlo，已改，见下一行 |
| 默认字体修复后（对照发布版） | `fonts_native.mbt` `af1c2baf`、`fallback.mbt` `ea327024`。和 `HEAD` 各编一份画同样的页：纯英文、数字、标点（12、17、34 pt，400–700，正体和斜体），旁边排系统 `UILabel`；`Hello 你好 123`；画廊首页和设置页；裸符号行；Zapf Dingbats。另和冻结版的图比，切语言往返 | 通过。纯英文两页和 `HEAD` 逐像素一致，字面是 `.SFUI-Regular`、`.SFUI-RegularItalic`；排版宽度和 `UILabel` 在 400、700 相差不超过 0.15 pt，500、600 最多 0.9 pt（`HEAD` 相同）。中英混排英文是 SF；汉字从 `PingFang SC` 换成了 `.PingFang UI SC`，比 `HEAD` 窄约 2.8%，笔画粗细不变；画廊里两边都有的文字同样如此，纯英文宽度不变。裸符号行和 `HEAD` 逐像素一致：SF 的 `⚠ ↗ ©` 偏大，Menlo 的 `☀ ✔ ❤` 偏小。Zapf 那一行英文是 SF（`HEAD` 是 Menlo）。和冻结版比，汉字、假名、谚文、等宽、不带空格的键帽行 0 差异；带空格的行因空格改取 SF 而不同；往返 0 差异（`default-font-uilabel.png`、`default-font-gallery.png`） |
| 汉字宽度恢复 | `font.mbt` 的 `take_han_candidate`：`PingFang` 有要的字重时用它代替苹方界面版。和 `HEAD` 比：`直骨写今`、`你好世界`、`Hello 你好 123`、全角标点（12、17、34、48 pt，400–700），默认英文，画廊，`zh-TW`、`zh-HK`（400、700），语言往返，韩文先后，单独假名 | 通过，接受一行差异。700 与 `HEAD` 0 差异（两边都是界面版）。400–600 只有不含汉字的纯标点串 `：；（）《》、` 不同：`HEAD` 用界面版（17 pt 宽 112.74），现在和带汉字的标点一样用 `PingFang SC`（115.98）。默认英文 0 差异。画廊汉字宽度一致（“深色主题” 55.40；只有 3 条长句的记录值不同，`HEAD` 里只量到折行后的宽度）。`zh-TW`、`zh-HK` 宽度与 `zh-CN` 一致，字面名是 TC、HK 版，没有逐字看写法。往返和韩文先后 0 差异，假名是 Hiragino。**没验**：100–300、800–900 字重。模拟器上验的是快照，落进仓库的代码与它只差注释 |
| 复杂文字混排 | 临时页，八行内容按四种先后顺序各冷启动一次，和改动前的构建对比：符号、汉字、假名、谚文、emoji、正体和斜体、`a धर्म हिन्दी 中தமிழ் கொ`、`ที่นี่ น้ำ กี่ปั๊ม`、高棉文、带元音符号的阿拉伯文 | 通过。四种顺序差 0 像素。天城文、泰米尔文、泰文、高棉文、阿拉伯文混排正确（改动前泰文、高棉文出现虚线圈，标记散开）；其余各行和改动前逐像素相同（`scripts-old-new.png`，左改动前、右改动后） |

清单里的项都验过了，仍没验到的：

- 真机：以上全部只在模拟器上验过；VoiceOver 见下。

## 已知限制和风险

- VoiceOver 本身在模拟器上不能运行，读屏的朗读、焦点移动没有在真机上验证；`accessibilityScroll:`、`accessibilityPerformEscape`
  只做过进程内调用。真机验收需要在设备上开 VoiceOver。
- 第一次无障碍查询返回空，树在下一帧就绪后才有内容（读屏开着时订阅在查询之前，不受影响）。
- 原生视图和画布可能差一帧（见上）；`rotated` 的视图只放在外接矩形里。
- 键盘动画期间画布按 `presentationLayer` 的当前高度排版，呈现要晚一两帧，动画开头焦点框会被键盘短暂压住几个点。
- iOS 16 没有放大镜。
- 编辑菜单“选了菜单项”和“被系统收起”的先后顺序按观察到的 UIKit 行为处理（先关闭、后执行动作）；换系统版本时需要重新验证。
- 移动端轻点在同一个事件里交付按下和松开（`ui/touch.mbt` 的 `dispatch_touch_click`）：分发松开前先投递焦点变化（`ui/window_events.mbt`），表单“重置”在模拟器上已复验。
- 内容还在惯性滑动时，第一下点击只用来停住，不触发控件。
