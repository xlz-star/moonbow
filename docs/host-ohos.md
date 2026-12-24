# 鸿蒙宿主（HarmonyOS NEXT）

本文说明鸿蒙宿主怎样接入框架的读屏、多指触点、文字选择、原生视图嵌入和系统语言，已有工程怎样迁移，以及这些功能的验证情况。协议本身见 [accessibility.md](accessibility.md)、[touch-and-platform-views.md](touch-and-platform-views.md)、[i18n.md](i18n.md)。

## 验证状态（先看这里）

**在 HarmonyOS 6.0.1（API 21）模拟器上验过，没有在真机上运行过。** 模拟器 1280×2832，无界面。结果和证据见文末“验收”，没验到的见“没验到的部分”。读屏下的虚拟列表滚动只有白盒测试和宿主机测试台的结果，没有经过读屏实测，步骤见“待实测”。

不依赖模拟器的验证：

- 用鸿蒙 NDK 交叉编译 `libmoonbow.so`，用 `hvigorw` 打出未签名 HAP；ArkTS 编译器和类型检查通过（往宿主文件里写一行类型错误，`CompileArkTS` 会报 `Type 'string' is not assignable to type 'number'`，说明检查确实在跑）。
- `ohos/accessibility.c`（节点表、provider 回调、动作队列、事件）在宿主机上用假的 ArkUI 接口驱动，带 ASan/UBSan（`sh ohos/test/run.sh`）：整树和增量更新、根节点约定、裁剪后的可见矩形、层序遍历和聚焦查询、内容事件落点、文字查找、动作排队和 UI 线程交付、读屏聚焦、公告、节点消失后的回收、虚拟列表滚动的事件过滤和读屏焦点换行、画廊第一页整棵语义树的前后顺序。
- `ohos` 包的纯 MoonBit 翻译函数有白盒测试（字形簇与 UTF-16 偏移、动作映射、节点状态位）。

## 改动一览

| 位置 | 内容 |
|---|---|
| `internal/mobile/accessibility.mbt`（三平台共享） | 读屏入口：`set_accessibility_sink`、`accessibility_set_active`、`accessibility_perform`、`accessibility_dismiss`、`accessibility_node` |
| `internal/mobile/locale.mbt`（三平台共享） | `set_system_locale_tags`、`set_system_text_scale` |
| `ohos/accessibility.mbt` | 语义树到 ArkUI 概念的翻译（组件类型、状态位、动作位、边界、选区）和读屏动作到框架动作的翻译 |
| `ohos/accessibility.c`、`accessibility.h` | 节点表、`ArkUI_AccessibilityProvider` 回调、动作队列、事件 |
| `ohos/test/` | `accessibility.c` 的宿主机测试台 |
| `ohos/napi.c` | XComponent 的原生对象、表面回调、新的 N-API 函数、`gpui_mobile_sync_platform_views`、`gpui_mobile_set_background`、`gpui_mobile_clipboard_has_text` |
| `ohos/run.mbt` | 登记原生视图、读屏、窗口底色出口，新入口的函数指针；系统粘贴按钮接到 `App::set_paste_request` |
| `ohos/host/GPUIController.ets` | 读屏开关、系统语言、画布屏幕位置、表面事件、窗口底色和系统栏（`GPUIAppearance`） |
| `ohos/host/GPUIEditor.ets` | 记录软键盘是否开着，返回时先收键盘；应用内复制的文字直接粘贴 |
| `ohos/host/GPUIPaste.ets` | `hasPlainText`：不读内容就知道剪贴板里有没有文字 |
| `ohos/host/GPUITouch.ets` | 原始触点转发，框架接管后取消宿主识别 |
| `ohos/host/GPUIPlatformViews.ets` | 原生视图的注册表、同步、容器和层 |
| `ohos/host/types/Index.d.ts` | 新增的原生函数 |
| `templates/ohos/entry/src/main/ets/pages/Index.ets` | `XComponent` 带 `libraryname`，触摸和按键事件挂到外层 `Stack`，加原生视图层 |
| `scripts/ohos.sh` | 包目录下的 `ohos/` 整个复制进工程 |
| `build.js` | 鸿蒙链接 `-lace_ndk.z`（无障碍 provider 的实现库） |
| `examples/ohos_embed` | 验收示例：计数按钮、捏合旋转双指轻点、可选文字和输入框、WebView 加弹层 |

## 读屏

### 接入方式

读屏走 ArkUI 的 `ArkUI_AccessibilityProvider`（API 13+）。provider 只能从 `OH_NativeXComponent` 取，而声明式的 `XComponent` 只有写了 `libraryname` 才有原生对象，所以模板里是：

```ts
XComponent({ id: GPUI_COMPONENT_ID, type: XComponentType.SURFACE, libraryname: 'moonbow', controller: this.controller })
  .id(GPUI_COMPONENT_ID)
```

ArkUI 以 XComponent 的身份加载 `libmoonbow.so` 时，再次调用模块初始化函数，传入的 `exports` 带着 `__NATIVE_XCOMPONENT_OBJ__`。`napi.c` 的 `init` 从中取出 `OH_NativeXComponent`，取 provider 并登记查询和动作回调。

**带来的副作用：**

1. 表面回调：XComponent 有 `libraryname` 之后，ArkUI 不再触发 `XComponentController` 的 `onSurfaceCreated/Changed/Destroyed`，改调 `OH_NativeXComponent_RegisterCallback` 登记的原生回调。所以 `napi.c` 同时登记了表面回调，经 `native.bind` 的第三个参数转给 `GPUIController.nativeSurface`，再调用原来的 `onSurfaceCreated/Changed/Destroyed`。首次布局原生侧只触发创建，创建之后立刻带着尺寸补一次尺寸变化。
2. 触摸和按键：XComponent 自己的 `onTouch`、`onKeyEvent` 不再触发（模拟器上实测：点按钮只让画布取得焦点，ArkTS 一个事件也收不到）。事件仍向父组件冒泡，所以它们挂在一个和画布同样大小的 `Stack` 上，坐标不变。

没有 `libraryname` 的旧工程画面和触摸照常（控制器回调、XComponent 事件都还在），只是读屏看不到画布；`GPUIController` 会在读屏开启时打一条警告。

### 开关

`GPUIController` 在表面创建后订阅 `accessibility.on('accessibilityStateChange')`，并读 `isOpenAccessibilitySync()`：任何无障碍服务（读屏、自动化测试）开启时调用 `native.accessibility(true)`，框架开始生成语义树；关闭时取消订阅，语义数据全部释放。没有无障碍服务时，每帧只多一次布尔判断。

### 节点表和线程

系统的查询回调线程不由我们决定，所以语义树不直接给回调用：MoonBit 在订阅回调（`Window::draw` 末尾，UI 线程）里把每个变化的节点翻译成 ArkUI 的概念，用 `gpui_ohos_a11y_node` 等函数逐个写进 `accessibility.c` 的节点表（一把递归锁保护）；查询回调加锁后从表里回答。

- 元素编号：框架的 `NodeId` 是 64 位哈希，ArkUI 的元素编号是 `int32`，表里给每个节点分配递增的编号（根节点固定 0）。系统查询用 `-1` 表示根节点，根节点的 `parentId` 是 `-2100000`，`enabled`、`visible` 恒为真，`accessibilityLevel` 为 `no`（官方文档的约定）。
- 子节点不再被任何父节点引用时回收；全量更新（第一次订阅）整张表重建。
- 查询返回的子树按层序（广度优先）排列。系统按列表顺序还原父子关系，深度优先时一个节点的子节点插在它和它后面的兄弟之间，那些兄弟连同子树会整个丢掉（实测画廊的标签栏只剩第一个标签）。
- 隐藏的节点（`hidden`）和 `TextRun` 连同子树当作不存在。

### 角色、状态、动作

| 框架 | ArkUI |
|---|---|
| `Button`、`DefaultButton`、`Tab` | 组件类型 `Button` |
| `CheckBox` / `RadioButton` / `Switch` | `Checkbox` / `Radio` / `Toggle`，`checkable`、`checked` |
| `Slider`、`ProgressIndicator`、`SpinButton` | `Slider`、`Progress`、`Counter`，`RangeInfo`（最小、最大、当前） |
| `TextInput` 系列、`MultilineTextInput` | `TextInput`、`TextArea`，`editable`、密码框 `isPassword`、选区 `selectedTextStart/End`（字形簇序号换成 UTF-16 偏移） |
| `Label`、`Heading`、`Paragraph` | `Text` |
| `Link`、`Image` | `Hyperlink`、`Image` |
| `List`/`ListItem`、`Table`/`Cell` | `List`/`ListItem`、`Grid`/`GridItem`（位置、总数、行列） |
| 其余容器 | `Column` 等，容器本身 `accessibilityLevel` 为 `no`，有名字、状态或能点击时为 `yes`；有增减动作的是 `Slider` |

名字（`label`，或 `labelled_by` 指向节点的文字）放在 `accessibilityText`，当前内容（静态文字、文本框、滑块的值）放在 `contents`，提示（tooltip 或占位文字）对应 `hintText`。ArkUI 没有原生字段的状态（当前项、展开、混合态、级别、忙碌、必填、无效、只读、排序、弹出）按界面语言写进 `accessibilityDescription`，后面接节点的说明，见 [对照表](accessibility.md#平台对照表)。

动作位和协议的对应：

| ArkUI 动作 | 框架动作 |
|---|---|
| `CLICK` | `Click`；没有 `Click` 的文本框用 `Focus`；折叠状态用 `Expand`，展开状态用 `Collapse` |
| `LONG_CLICK` | `ShowContextMenu` |
| `SCROLL_FORWARD` / `SCROLL_BACKWARD` | 滚动容器：`ScrollDown/Right`、`ScrollUp/Left`（一页）；滑块、步进器：`Increment`、`Decrement`（ArkUI 没有增减动作，滑块沿用滚动） |
| `SET_TEXT` | `SetValue`（`ActionData::Value`） |
| `SELECT_TEXT`、`SET_CURSOR_POSITION` | `SetTextSelection`（UTF-16 偏移换回字形簇序号，位置指向 `TextRun` 子节点） |
| `GAIN_ACCESSIBILITY_FOCUS` | `ScrollIntoView`（系统读屏不会替第三方内容滚动）；不移动键盘焦点，C 一侧记下读屏焦点并发 `ACCESSIBILITY_FOCUSED` 事件 |
| `CLEAR_ACCESSIBILITY_FOCUS` | 不发给框架，只发 `ACCESSIBILITY_FOCUS_CLEARED` 事件 |

动作参数的键名取自系统的 `accessibility_constants`：`setText`、`selectTextBegin`、`selectTextEnd`、`offset`。

读屏发来的动作先排进队列并唤醒 UI 线程，在下一帧之前（`napi.c` 的 `draw`）交给 MoonBit，再由框架执行，所以 `executeAccessibilityAction` 只能在节点支持这个动作时回复成功，拿不到框架“有没有元素处理”的真实结果。读屏聚焦文本框（点击）时，宿主在执行前把 `showOnTap` 置位，聚焦后软键盘照常弹出。

### 事件和公告

- 第一次整树：`PAGE_STATE_UPDATE`；之后语义内容或子节点变化：`PAGE_CONTENT_UPDATE`，发在所有变化节点最近的共同祖先上（发在根节点上会让屏幕朗读丢掉当前焦点、回到第一个节点）。只有边界变化（滚动、动画）或只有动作位变化（滚动容器离开顶端后多出“向后滚”）不发：滚动容器上的内容事件同样让屏幕朗读回到开头。
- 文本框的值变化：`TEXT_UPDATE`；键盘焦点变化：`FOCUS_NODE_UPDATE`。
- 虚拟列表滚动时行节点进进出出，这种进出不发内容事件（发了读屏会回到开头）。判断依据：某个滚动容器的偏移变了、最大偏移没变，行只在首尾进出。数据总量或内容高度变了、中间插删了行、某一行的内容变了，照常发；边滚边改内容高度的列表因此仍会发。
- 读屏焦点所在的行滚出去被回收时，发 `REQUEST_ACCESSIBILITY_FOCUS`，换到同一列表里离它滚动后应在位置最近的可见行（一般是它滚出去那一侧边上的行）。
- `Window::announce`：`ANNOUNCE_FOR_ACCESSIBILITY`。C 接口只有这一种公告事件，`Polite` 和 `Assertive` 无法区分，是否打断由系统决定。
- 鸿蒙的 provider 没有实时区域属性，所以订阅时打开 `set_announce_live_regions(true)`：实时区域的内容变化由框架额外发公告。

### 坐标

节点边界是窗口逻辑坐标（vp）。查询时换成像素 `vp × vp2px(1)`，相对 XComponent 左上角：ArkUI 自己加上 XComponent 在窗口和屏幕里的位置。唯一例外是 `FOCUS_NODE_UPDATE` 事件带的元素信息，ArkUI 不给它加偏移，这里要带上画布的屏幕位置（`getComponentUtils().getRectangleById(...).screenOffset`，`onAreaChange` 时更新）。祖先里 `clips_children` 的容器（滚动视图）把子节点的矩形收到可见范围，完全被裁掉的节点 `visible = false`。

### 限制

- 鸿蒙没有读屏专用的“关闭”动作：读屏开着时，系统返回手势先关最上层可关闭的弹层，没有时照常返回。
- ArkUI 没有自定义动作，节点上的自定义动作读屏触发不了。
- 文本框选区的字形簇序号换算在 MoonBit 一侧用 UAX #29 分簇，ArkUI 一侧按 UTF-16 偏移理解。

## 触点

`GPUITouch.touch` 每个事件先调用 `native.pointer(phase, id, x, y, time, more)`：只转发 `changedTouches` 里的手指（移动事件的 `touches` 里没动的那根手指坐标可能是全零，模拟器上实测），同一次回调里除最后一根 `more = true`，时间是 `event.timestamp / 1e6` 毫秒。返回 `true` 表示框架已经接管整个序列：宿主调用 `cancel()` 取消自己的轻点、长按、滚动识别，并排一帧让手势回调改过的界面画出来（框架的 `event` 同时丢弃宿主迟到的单指事件），返回值在序列里保持到下一次按下。没有被接管时，第二根手指落下仍然取消宿主的单指识别（和以前一致）。

边缘返回手势由系统控制（`onBackPress`），应用拿不到“正在滑动”的状态，协议里“框架接管后取消边缘返回识别”在鸿蒙上做不到。

触摸和按键事件挂在包住画布的 `Stack` 上（原因见“接入方式”）。

## 返回和软键盘

软键盘开着时，返回键和边缘返回手势只收键盘，页面和输入焦点保持不变；再返回一次才交给框架。宿主从输入法的 `sendKeyboardStatus` 得知键盘是否开着。

## 文字选择：不登记系统菜单

鸿蒙没有适合自绘内容的系统编辑菜单，所以 `ohos/run.mbt` 不登记 `set_edit_menu_sink`，框架在手柄层里自己画菜单（协议第 2.2 节），也不登记放大镜（协议表里鸿蒙也是“不实现”）。判断依据：

- `SelectionMenu` 是绑定 `RichEditorController` 的高级组件，内部动作作用在 RichEditor 上，不能给 XComponent 里的自绘文本用。
- `TextMenuController.setMenuOptions` 只定制系统文本组件（`TextInput`、`TextArea`、`Text`、`RichEditor`）的菜单，不会为自绘内容弹菜单。

本应用写进剪贴板、之后没有被别人改过的文字，宿主直接返回，不读系统剪贴板。从别的应用复制来的文字，普通应用没有权限（`READ_PASTEBOARD`）直接读：菜单里有没有“粘贴”用不需要权限的 `hasDataType` 判断，点了以后弹出系统的 `PasteButton`，用户再点一次才交付（`App::set_paste_request` 接到 `request_paste`）。应用也可以自己调用 `@ohos.request_paste`。

Ctrl+V 不同：系统对键盘快捷键临时放行读剪贴板，别的应用的文字直接进框，不弹按钮。系统输入法基本模式的工具栏没有可直接用的粘贴入口（“剪贴板”面板要先开全量模式）。

## 原生视图

原生视图是 ArkUI 组件，叠在 XComponent 之上：页面的 `Stack` 里，XComponent 后面放 `GPUIPlatformViewLayer()`。

### 注册工厂

框架默认不带任何工厂。应用在 `Services.ets` 的 `registerServices` 里按 `kind` 注册，工厂是一个 `@Builder`，包装后交给注册表：

```ts
@Builder
export function webViewBuilder(view: GPUIPlatformView) {
  GPUIWebView({ view: view })
}

GPUIPlatformViews.shared().register('webview', wrapBuilder(webViewBuilder))
```

`GPUIPlatformView` 是实例的状态：`id`、`kind`、`channel`（`moonbow/platform_view/<kind>/<id>`，用 `GPUIMessenger` 在上面收发消息）、`paramsJson`（`stringParam`、`numberParam`、`booleanParam` 取值，参数变化时它是可观察的）。组件创建后调用 `view.ready()`（框架收到 `Created`），出错调用 `view.fail(reason)`（`Failed`）；两者都排到当前调用之后再通知框架，不在框架的回调里重入。`kind` 没有注册时，框架直接收到 `Failed("没有注册原生视图 …")`。

### 同步、布局、裁剪

框架每帧在提交画面之前调用 `sync(json)`（`native.bind` 的第一个回调）：顺序是销毁、创建、更新参数、更新布局，在同一次状态更新里完成；ArkUI 的状态更新在 `FrameCallback.onFrame` 里发生，和这一帧的画面一起提交。每个视图的外层容器：

- 位置、大小取 `clip`，工厂的组件放在 `frame` 相对 `clip` 的偏移处；
- 圆角和矩形裁剪：`borderRadius` 加 `clip(true)`；
- 盖在上面的 Moonbow 内容（`covers`）：先把裁剪矩形减去 `covers`，得到互不重叠的可见矩形（`subtractCovers`），再在里面一层用 `clipShape(PathShape)` 裁出（和同一层的 `clip(true)` 会互相覆盖；`PathShape` 的单位是 px，乘 `vp2px(1)`），所以不会有重叠的洞在非零环绕规则下被填回；
- 触摸区域 `responseRegion` 设成这些可见矩形，被挖空的地方触摸落到下面的画布；
- `onTouchIntercept` 调用 `platform_view_hit_test`：框架判定这一点不属于这个视图（盖在上面的弹层、菜单）时返回 `HitTestMode.None`；
- `opacity`、`visible`（`Visibility.Hidden`，不销毁）、`interactive`（`enabled`）、`z`（`zIndex`）直接对应。

`covers` 是矩形，所以弹层的圆角和阴影在原生视图上面不还原。

宿主窗口销毁（页面关闭）时 `GPUIPlatformViews.reset()` 清空视图并调用 `native.embedReset()`。

### 示例里的 WebView

`examples/ohos_embed/ohos/WebViewKind.ets` 注册 `webview`（不属于框架）。参数 `url`、`html`、`page: "demo"`（内置离线页）。用 `Web` 的 `RenderMode.SYNC_RENDER`：同步渲染时网页作为画布节点和其它组件一起合成，外层的裁剪、圆角、透明度才对它生效（默认的异步渲染是独立的图形表面）。通道方法 `loadUrl`、`reload`、`goBack`、`goForward`、`runJavaScript`，事件流在页面加载完成时发出地址。

## 系统语言

启动、表面创建、回到前台、`onConfigurationUpdate` 时 `GPUIController.configure()` 调用 `native.locale(i18n.System.getPreferredLanguageList().join(','))`，MoonBit 一侧拆开后调用 `@mobile.set_system_locale_tags`。每帧的 `traits` 里不再传布局方向位：`internal/mobile/run.mbt` 里 `app.set_system_layout_direction(...)` 那一行已删除（布局方向由语言决定，见 i18n.md），`traits` 现在只有 1（深色）、2（减少动态效果）。

## 系统字体大小

和系统语言同样的时机，`GPUIController.configure()` 把 `config.fontSizeScale` 交给 `native.textScale`，MoonBit 一侧调用 `App::set_system_text_scale`。应用要在 `AppScope` 里声明跟随系统，否则系统始终报 1，见“迁移已有工程”第 5 步。

## 减少动态效果

对应系统设置“辅助功能 > 过渡动画”，关掉时 `App::reduce_motion()` 为真。SDK 没有给三方应用查询这个开关的接口，`settings.display` 里的动画缩放常量已经废弃，也不随它变。`GPUIController.checkMotion()` 放一个很长的 `Animator`，看第一帧就取消：开关关掉时 ArkUI 的动画第一帧就到终点。时机和系统语言相同，结果晚一帧左右，经 `traits` 的第 2 位交给 MoonBit。

`App::reduce_transparency()` 在鸿蒙上总是假：“高对比度文字”等无障碍设置只对系统应用开放。

## 渲染出错后恢复

EGL 上下文丢失、呈现失败、创建渲染器失败都不断开窗口：释放渲染器，立即重建，再失败依次等 250 毫秒、1 秒，之后每 4 秒一次，成功一帧后重新计数。等待期间输入照常工作。立即重建也失败时用 hilog 写一条 `Moonbow: 移动端呈现失败：…`。

## 窗口底色

应用用 `Window::set_background(color)` 在运行中换窗口底色。`ohos/run.mbt` 登记 `@mobile.set_background_sink`，框架在第一帧和颜色变了之后、提交画面之前（`frame` 里）同步调用一次，C 函数 `gpui_mobile_set_background(r, g, b, a)`（`napi.c`）做两件事：

1. 更新静态的 `background`（`0xAARRGGBB`）。页面重建时 `native.start` 返回的就是最新值，新页面不会闪回启动时的颜色。
2. 颜色和当前的不同时，通知 ArkTS：`native.bind` 的第四个回调把 `GPUIController.appearance.background` 设成新值。第一帧的颜色和 `run` 传入的一致，不会通知。

`GPUIAppearance` 是 `@Observed` 的类，页面把它放进 `@State`，XComponent 的 `backgroundColor` 读 `this.appearance.background`，颜色变了页面随之刷新（见下面的迁移步骤）。`GPUIController.background` 还在，返回当前颜色，但不是响应式的：没迁移的页面照常编译、颜色和以前一样，只是不跟随 `set_background`。

没调用过 `set_background` 的应用行为和以前一样：框架第一帧的回调颜色等于 `run` 的 `background`，C 一侧比较后不通知，不会触发任何页面刷新。

底色不只铺在画布上。页面内容只占避让区以内，状态栏和导航条后面是系统窗口背景，所以 `GPUIController` 在启动时和颜色变化时还做两件事：`window.setWindowBackgroundColor` 设成同一颜色，`setWindowSystemBarProperties` 按底色亮度换系统栏文字颜色（深底用白字，浅底用黑字）。

这对没调用过 `set_background` 的应用也生效：状态栏和导航条后面从系统默认色变成 `run` 传入的 `background`。

## 迁移已有工程

用 `mb build hap`、`scripts/ohos.sh` 生成的工程会自动更新 `ets/gpui/` 下的宿主文件和类型声明，但页面和服务文件是应用自己的，要手工更新：

1. `pages/Index.ets`：把 XComponent 改成带 `libraryname`、`id` 的写法，**把 `onTouch`、`onKeyEvent` 移到包住它的 `Stack` 上**（不移的话点按和按键全部失效），并在后面加原生视图层，参照 [模板](../templates/ohos/entry/src/main/ets/pages/Index.ets)：

   ```ts
   import { GPUI_COMPONENT_ID, GPUIAppearance, GPUIController } from '../gpui/GPUIController'
   import { GPUIPlatformViewLayer } from '../gpui/GPUIPlatformViews'
   // struct Index 里，controller 下面加一行：
   @State appearance: GPUIAppearance = this.controller.appearance
   // build() 里：
   Stack() {
     Stack() {
       XComponent({ id: GPUI_COMPONENT_ID, type: XComponentType.SURFACE, libraryname: 'moonbow', controller: this.controller })
         .id(GPUI_COMPONENT_ID)
         .backgroundColor(this.appearance.background)   // 原来是 this.controller.background
         // 尺寸、焦点、onAreaChange 不变；onTouch、onKeyEvent 移到外面这层
     }
     .width('100%')
     .height('100%')
     .onTouch((event: TouchEvent) => this.controller.touch(event))
     .onKeyEvent((event: KeyEvent): boolean => this.controller.key(event))
     GPUIPlatformViewLayer()
   }
   ```

   `.backgroundColor(this.controller.background)` 不改也能编译和运行，只是底色不跟随 `Window::set_background`（见“窗口底色”）。
2. 需要原生视图的应用在自己的 `Services.ets` 里注册工厂（见上）。`scripts/ohos.sh` 现在把 `<包目录>/ohos/` 整个复制到 `entry/src/main/ets/`（`Services.ets` 在根，其余文件保持相对路径，`import` 用 `./gpui/...`）；没有这个目录时仍用模块根的 `ohos/Services.ets`。
3. `compileSdkVersion` 至少 API 20（`@ohos.accessibility` 的 `isOpenAccessibilitySync` 和 `on('accessibilityStateChange')` 在 20 里标为跨平台；模板用 6.0.1(21)）。
4. 自管 DevEco 工程：同步 `ohos/host/` 下全部 `.ets` 和 `types/`，`libmoonbow.so` 重新编译（链接新增了 `libace_ndk.z.so`，`build.js` 已处理）。
5. 跟随系统字体大小：复制模板的 [`AppScope/resources/base/profile/configuration.json`](../templates/ohos/AppScope/resources/base/profile/configuration.json)，并在 `AppScope/app.json5` 的 `app` 里加 `"configuration": "$profile:configuration"`。不加时文字大小不变，其他功能不受影响。
6. 接收链接、恢复状态：`EntryAbility` 在 `onCreate`、`onNewWant`、`onSaveState` 里调用 `GPUIAbility`，代码见[生命周期和状态恢复](lifecycle.md#已有工程迁移)。不改也能运行，只是收不到链接、不能恢复，日志里有一行提示；生命周期不用改。

## 验收

构建和运行：

```sh
scripts/ohos.sh hap examples/ohos_embed     # 未签名 HAP；配置 OHOS_SIGNING_CONFIG 后得到已签名 HAP
scripts/ohos.sh run examples/ohos_embed     # 安装并启动（需要 hdc 连接的设备或模拟器）
```

### 待实测：读屏（会出声，先征得同意）

先看这两条，否则模拟器会自己出声：

1. **屏幕朗读开关随模拟器实例保留，开机就自动朗读。** 每次验完先在“设置 → 辅助功能 → 屏幕朗读”里关掉，确认那一行显示“已关闭”，再关模拟器。
2. **要开朗读的检查只在用户同意出声后做。** 其他检查启动后先确认没有 `com.huawei.hmos.screenreader` 进程（`hdc shell 'ps -ef | grep [s]creenreader'`），有就立刻关模拟器（`Emulator -stop <实例名>`）。

验收用的模拟器实例已经删除，系统镜像保留在 `~/Applications/harmonyos-emulator/images`。重建和启动（启动时清掉 `http_proxy` 等代理环境变量）：

```sh
E=~/Applications/harmonyos-emulator
$E/command-line-tools/emulator/Emulator -create moonbow_phone21 -deviceType phone -osVersion 'HarmonyOS 6.0.1(21)' -instancePath $E/instances -imageRoot $E/images
$E/command-line-tools/emulator/Emulator -start moonbow_phone21 -instancePath $E/instances -imageRoot $E/images -noWindow
# hdc list targets 看不到时，用 lsof -nP -iTCP -sTCP:LISTEN | grep Emulator 找端口
hdc tconn 127.0.0.1:<端口>
```

步骤：

1. `scripts/ohos.sh run examples/ohos_kit_gallery`，打开屏幕朗读。
2. 激活：摸到“更多标签页”（焦点框在按钮上）后双击，应弹出标签菜单。中途停下的那次没有弹出（见下），先查这一项。
3. 虚拟列表顺序浏览：菜单里进“数据”页，到“树”卡片的“一万个节点”。摸到一行后连续向右轻扫越过最后一个可见行，焦点应按行号前进，不跳回列表开头或页面第一个节点。
4. 虚拟列表滚动：焦点停在一行上，用屏幕朗读的双指滑动把它滚出视口，焦点框应换到列表里那一侧边上的行，继续轻扫从那里接着走。
5. 回跳：画廊第一页从“上传”起连续向右轻扫到“切换”一组，走两遍，看“保存”处是否跳回“已选中”。
6. 按上面第 1 条关掉屏幕朗读，再关模拟器。

中途停下的一次（没做完，只作记录）：

- 上一次留下的屏幕朗读开关是开的，模拟器开机即自动朗读。
- 画廊启动后 `uitest dumpLayout` 能列出语义节点（按钮名、开关），坐标和画面一致；读屏焦点框落在“更多标签页”按钮上，与按钮重合。
- 用 `uitest uiInput doubleClick` 激活它，菜单没有弹出（`a11y-activate-no-menu.jpg`）。白盒测试对同一节点发 `Click` 能打开菜单，节点动作位含 `CLICK`。当时没抓日志，是注入的双击没被屏幕朗读认作激活，还是宿主没收到动作，没有查明。
- 虚拟列表没有走到。

### 模拟器上的结果

证据在 [images/host-ohos](images/host-ohos/)。

| 项 | 做法 | 结果 | 证据 |
|---|---|---|---|
| `libraryname` 加载 | 启动计数器、画廊 | 通过：拿到无障碍 provider，原生表面回调转给控制器；XComponent 自身的触摸事件失效，已改挂外层 | — |
| 读屏：聚焦和激活 | 系统屏幕朗读，触摸探索后双击“加一 +” | 通过：焦点框与节点重合，朗读按钮名，计数 0→1，焦点留在按钮上 | `a11y-screenreader-increment.jpg` |
| 读屏：顺序浏览、跟随滚动 | 画廊第一页从“上传”起连续向右轻扫 | 通过，有一次回跳：按顺序走过带转圈动画的“保存中”，页面跟着焦点滚动。修好后走了两遍完整路径，一遍在“保存”处跳回“已选中”一次（当时宿主没有发任何事件），另一遍顺序正确。事后在宿主机重放整页语义树，节点表给出的前后顺序和父子关系是自洽的；回跳原因没有查明 | `a11y-focus-follows-scroll.jpg` |
| 读屏：设值、选区 | 输入框上试上下左右轻扫、单指点按 | **没有触发**：这版屏幕朗读上下滑和左右滑一样是切换上一项、下一项，只发焦点动作。`SET_TEXT`、`SELECT_TEXT`、`SET_CURSOR_POSITION` 只有宿主机测试台和白盒测试覆盖 | — |
| 原生视图 | `ohos_embed` 的 WebView | 通过：显示网页、跟随滚动、圆角和裁剪；弹层盖住处滑动不带动网页、盖住外正常滚动、点弹层关闭弹层；滚动中抓的画面里网页和画布内容的间距与静止时相差不超过 3 px | `embed-webview-*.jpg` |
| 多指 | `uinput` 注入捏合、旋转、双指轻点 | 通过：缩放 2.42×、旋转 90°、轻点 1 次 | `embed-two-finger-gestures.jpg` |
| 长按选词、菜单、复制粘贴 | `ohos_embed` | 通过：两个手柄和框架自绘菜单，拖手柄扩大范围；复制后粘贴到输入框 | `selection-*.jpg` |
| 粘贴别的应用的文字（菜单） | 系统设置的“添加网络”框里复制 `Hi你好`；`ohos_embed` 输入框选中 `Ab`，长按点“粘贴” | 通过：长按时不弹授权；点菜单项弹出系统粘贴按钮，点它后替换选区、光标在末尾，Ctrl+Z 一次撤销。点别处取消后内容和选区不变，可以重来 | `paste-from-system-app.jpg` |
| 粘贴别的应用的文字（Ctrl+V） | 另一个应用写入剪贴板后按 Ctrl+V | 通过：直接进框，不弹按钮和授权框 | `paste-ctrl-v-foreign.jpg` |
| 应用内复制再粘贴 | Ctrl+V、菜单“粘贴” | 通过：直接进框，不弹按钮 | `paste-in-app-direct.jpg` |
| 剪贴板为空或只有图片 | 长按空框和有字的框 | 通过：菜单里没有“粘贴” | `paste-menu-without-text.jpg` |
| 输入法工具栏粘贴 | 基本模式下找工具栏入口 | **没验**：只有“剪贴板”面板，打开要同意“全量模式”（通讯录、短信、录音等权限），没有同意 | `ime-clipboard-needs-full-mode.jpg` |
| 系统语言、从右到左 | 系统设置里切英语、阿拉伯语 | 通过：应用不重启，kit 默认文字变成 OK、Cancel、Close；阿拉伯语下画廊整页镜像（切换后回到应用、重新启动都是）。`ohos_embed` 用物理方向布局、没套 `kit` 根，不镜像，符合 `ui/layout_direction.mbt` 的约定 | `language-*.jpg`、`rtl-*.jpg` |
| 窗口底色、系统栏 | 顶部、内容、两侧、底部取色 | 通过：浅色 `#FEFEFE`（画廊）、`#F7FAFB`（计数器），应用内深色和系统深色 `#0A0A0A`（系统栏白字），后台切回浅色、横屏深浅色各区域一致；弹出软键盘时顶部和两侧不变 | `bg-*.jpg` |
| 点击、滚动、惯性、计数器 | 画廊、待办、计数器 | 通过 | `regression-todo.jpg`、`regression-counter-tap.jpg` |
| 中英文输入 | 画廊数据页表单，系统输入法基本模式 | 通过：拼音预编辑、提交“你好”、英文“ok”、退格 | `ime-chinese-composing.jpg` |
| 软键盘遮挡 | 下半屏的“年龄”框点开键盘 | 通过：滚到键盘上方 | `ime-reveal-above-keyboard.jpg` |
| 返回键、边缘滑动返回 | 键盘开着时按返回键或从左边缘滑动 | 通过：第一次只收键盘，应用留在前台、输入框仍有焦点；`ohos_embed` 里再滑一次回到桌面 | `back-hides-keyboard.jpg`、`back-edge-swipe.jpg` |
| 表单失焦和重置 | 输入后点“重置”；改过再离开 | 通过：重置不出现“此项必填”，离开改过的空框出现 | `form-reset-no-required.jpg`、`form-control-blur-required.jpg` |
| 切后台再回来 | 待办加到 11 项，回桌面再启动 | 通过：同一进程，内容保留 | — |
| 画廊第 1–16 页 | 竖屏逐屏下滚 | 没有发现出屏、重叠；设置页单栏，通知页打开时不盖按钮，日志没有着色器编译或链接错误；停靠面板展开一侧收起另一侧，露出一截的标签点后整个滚出、关闭按钮可点 | `settings-single-column.jpg`、`dock-*.jpg` |
| 汉字、符号、emoji、等宽 | 临时页面：`直骨写今`、全角标点、假名、谚文、带和不带 U+FE0F 的符号、国旗、键帽、等宽；同一进程依次 `zh-CN`、`zh-TW`、`ja`、`ko` 再回 `zh-CN` | 通过：汉字和标点随地区变，切回后与最初逐像素一致；不带 U+FE0F 的单色，带的和默认 emoji 彩色，先画过 `⚠` 之后国旗仍是彩色，键帽后紧跟汉字不留空；等宽两行一样宽。系统没有单独的香港界面字体：`zh-HK` 的汉字用 HarmonyOS Sans TC，它缺的字才用 Noto Sans CJK HK | `han-symbols.jpg`（拍于符号字体改动之前，`⚠ ☀` 的字形现在不同，见下一行） |
| 符号顺序、复杂文字混排、切换语言 | 临时页面，八行内容点一行显示一行，按四种先后顺序各冷启动一次，和改动前的构建对比；另在同一进程依次 `zh-CN`、`ja`、`ko`、`zh-TW` 再回 `zh-CN`，并和换好语言才显示文字的冷启动对比 | 通过：四种顺序差 0 像素，改动前最多差 29449 像素（`⚠` 等符号换字体）；切回后、切换过去对冷启动都差 0 像素。`⚠ ☀` 用 Noto Sans CJK，`✔ ❤` 用 Noto Sans Symbols 2，`↗ ©` 用 HarmonyOS Sans，`①` 用界面语言的中日韩字体（按系统字体的字符表和查询次序推出，与画面相符）。`हिन्दी`、`धर्म`、`ধর্ম কার্য` 有合字，泰米尔文、泰文、高棉文、带元音符号的阿拉伯文混排正确；汉字、假名、谚文、emoji、斜体和粗体英文各行和改动前逐像素相同 | `scripts-old-new.jpg`（左改动前、右改动后。图中的数字是先显示 `ƀ` 之后 `धर्म` 在 100 px 字号下的宽度，有 reph 时是 121） |
| 字体不随显示历史变 | 三个临时页面（韩文在最前、没有韩文、韩文在最后，含常规和粗体行）各冷启动后 `zh-CN`→`ja`→`ko`→`zh-CN`；另在应用里打印实际用的字体名 | 原先不通过：同一段汉字、假名首次用 HarmonyOS Sans SC，切过日文或出现过韩文之后变成 Noto Sans CJK SC。修后通过：三页切回后逐像素一致，汉字、假名、标点和粗体行三页间逐像素一致；常规谚文行在韩文最前和最后两页间只有抗锯齿级差别（墨迹范围相同，没有像素差超过 96） | `fonts-load-order.jpg` |
| 指定没有英文字母的字体 | `HM Symbol`、`HarmonyOS Sans Digit` 画 `✔abc123`，显示汉字前、后各一次 | 通过：前后字体相同，英文都是 Noto Sans Mono，数字在 `HarmonyOS Sans Digit` 下用它自己的。没有同时缺英文字母又带 `✔` 的系统字体 | — |
| 横滑控件上竖滑 | `uinput` 从横向轮播、折线图上竖滑（带横向漂移） | 通过：页面滚动，轮播不换页，不出气泡 | `gesture-carousel-vertical-swipe.jpg`、`gesture-chart-vertical-swipe.jpg` |
| 横滑控件上横滑 | 轮播上横滑；折线图上向右、向左拖住不放 | 通过：轮播换页，气泡跟手，页面不动 | `gesture-carousel-horizontal.jpg`、`gesture-chart-tooltip.jpg` |
| 竖向轮播 | 在它上面上滑、下滑 | 通过：换的是轮播的页，页面不动 | `gesture-carousel-vertical.jpg` |
| 滚到一半落第二指 | 合成触摸事件喂给 `GPUITouch`（`uinput` 不能错开落指）：第一指滚到一半，第二指在按钮上按下抬起 | 通过：没有误触，之后第一下点按有效 | `gesture-second-finger.jpg` |
| 快速滑到头后点按 | 快速甩到底，画面停住后点折叠面板；甩到顶 1 秒后点按钮 | 通过：都是第一下生效 | `gesture-fling-tap.jpg` |
| 停住后抬手 | 拖动后停住几秒再抬起 | 原先不通过：停住的手指照样报坐标不变的移动事件，抬手后页面按停下前的速度滑走。修后通过：画面不动，快速一划仍有惯性 | — |

屏幕朗读每次移动焦点都记 `refreshElement failed: 9300000`（系统设置应用没有这条）：读屏进程报 `FindFocusedElementInfo The elementInfo from ace is wrong`（4007），按请求号核对，失败的那次请求没有到达 provider 的任何回调。朗读和焦点框不受影响。

与系统字体有关的现状：

- 中日韩合集 `NotoSansCJK-Regular.ttc` 只有常规字重，框架不做伪粗体：`zh-CN` 下的粗体谚文、`ja` 和 `ko` 下的粗体中日韩文字按常规体显示。
- 指定的字体族没有英文字母时，英文落到等宽的 Noto Sans Mono 而不是 HarmonyOS Sans（Unix 常用回退列表里鸿蒙上只有它）。

### 模拟器限制

- **宿主 CPU 过载时模拟器会卡死。** 同一台 Mac 上另有 Android、iOS 模拟器和多路编译，1 分钟负载超过 400 时出现两次（21:08、21:13）：客户机 `SceneBoard exits 4times in 240000ms` 触发重启 panic，模拟器自己的崩溃记录是 `Emulator Freeze / Guest No Response`（00802001）。第一次发生在画廊逐页截图时，桌面进程主线程先于应用卡住，应用随后报 `APP_INPUT_BLOCK`，两份卡死日志里没有 `libmoonbow` 的栈帧（应用主线程栈没有抓到）；第二次只在按音量键静音，没有启动过 Moonbow 应用。
- 模拟器的 `qemu.log` 有 `surface framebuffer not complete! gl error 500`（34 次，抽查的时刻与应用启动吻合）。它出自模拟器宿主侧的 `egl_surface.c`，没有和系统应用对照过。Moonbow 自建的帧缓冲在 `internal/native_gpu/gles.c:395` 起，`GL_RGBA8` 在 ES 3.0 下可渲染，`:406` 做了完整性检查。
- 模拟器工具的 `-osLanguage` 回报成功但系统语言没有变，要在系统设置里切。

### 没验到的部分

- 读屏的设值和选区动作（见上表）。
- 读屏下虚拟列表滚动时的焦点保持和换行（修复只有白盒测试和测试台的结果，步骤见“待实测”）。
- 滚到一半落第二指只用合成事件验过，ArkUI 对错开落下的第二指实际怎么报没有覆盖。停住的手指在真机上是否也连续报移动事件没有确认。
- 输入法发来的粘贴（`ExtendAction.PASTE`）没有触发过。如果这条路上系统不临时放行，`GPUIEditor` 原有的权限申请（`authorizePaste`，只对配了剪贴板权限的应用有效果）可能和系统粘贴按钮同时出现（按代码推断）。
- 只能在真机上确认：真实 GPU 上的画面和原生视图逐帧对齐、读屏手势的实际手感。

### 运行过的检查

- `moon test --target native ohos internal/mobile --target-dir _build/agent-OhosHost`：`Total tests: 44, passed: 44, failed: 0`。
- `sh ohos/test/run.sh`（ASan/UBSan）：`accessibility test ok`。
- 用临时白盒测试取框架的真实输出（没有留在仓库里）：画廊“一万个节点”的 `Tree` 滚动 6 帧喂给节点表，内容事件 0 次（去掉过滤逻辑时每帧 1 次），读屏焦点行滚出去时请求换焦点；对“更多标签页”节点发 `Click`，标签菜单打开。
- NDK clang `-Wall -Wextra -fsyntax-only` 检查 `napi.c`、`accessibility.c`（aarch64、x86_64）：无警告。
- `scripts/ohos.sh hap`：最后一次改读屏代码之后，五个示例（`ohos_counter`、`ohos_embed`、`ohos_http_check`、`ohos_kit_gallery`、`ohos_todo`）都重新打出了未签名 HAP；改惯性之后又重打了 `ohos_todo` 和 `ohos_kit_gallery`。这些包没有装到模拟器或真机上运行。
- 模拟器修复之前做过、之后没有重跑：x86_64 库交叉编译；旧页面写法和模板页面各编译一次。
- 字体（`vendor/moon_cosmic/font.mbt`、`shape.mbt`、`text/fonts_native.mbt` 的 md5 前 8 位为 `1885cd53`、`9d1172a5`、`22871588`）：上表字体三项在模拟器上跑过；`text` 包测试装进应用里运行，白盒 42/42、黑盒 25/25。同一批产物里的画廊复查了“停住后抬手”。
- 符号和复杂文字的改动（`vendor/moon_cosmic/font.mbt`、`shape.mbt`、`vendor/moon_swash/shape/at.mbt`、`text/fonts_native.mbt`、`text/ohos_fonts.mbt` 的 md5 前 8 位为 `246d11e1`、`3d91576e`、`b05bfa79`、`e042fdaa`、`68243f83`）：上表“符号顺序、复杂文字混排、切换语言”一行在模拟器上跑过。`text` 包测试没有重新装进应用运行，只在鸿蒙上执行的几条因此没有跑，其中新增的天城文一条由临时页面里的宽度代替。
