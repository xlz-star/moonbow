# Android 宿主：读屏、多指触点、文字选择、原生视图、系统语言

本文说明 `android/` 宿主怎样接入框架核心的几项移动端协议，已有工程怎样迁移，以及在真实模拟器上的验收结果。协议本身见：

- [无障碍（读屏）](accessibility.md)
- [触摸、文字选择和原生视图嵌入](touch-and-platform-views.md)
- [国际化](i18n.md)

适用于框架 0.12.x，Android 10（API 29）及以上，需要 OpenGL ES 3.0。读屏、编辑菜单、放大镜不需要 AndroidX：`GPUIActivity` 继承的是 `android.app.Activity`。

## 文件

| 文件 | 作用 |
|---|---|
| `android/accessibility.mbt` | 语义树翻译：订阅 `Window::observe_accessibility`，把 `TreeUpdate` 翻成宿主能直接填 `AccessibilityNodeInfo` 的 JSON，把读屏的动作换回 `ActionRequest` |
| `android/run.mbt` | 登记出口（原生视图、编辑菜单、放大镜、读屏、无法显示的提示），把入口交给 `gpui_android_run` |
| `android/jni.c` | JNI 桥：新增的入口（`nativePointer`、`nativeEditMenu`、`nativePlatformView`、`nativePlatformViewHitTest`、`nativeAccessibility`、`nativeLocale`、`nativeTextScale`）和出口（`syncPlatformViews`、`showEditMenu`、`hideEditMenu`、`showMagnifier`、`accessibilityUpdate`、`accessibilityAnnounce`、`setBackground`、`setRenderUnavailable`）；`gpui_mobile_set_background` 接 `Window::set_background` |
| `android/host/dev/gpui/GPUIAccessibility.java` | `AccessibilityNodeProvider`：虚拟视图层级、节点增量更新、事件、动作、触摸探索命中测试 |
| `android/host/dev/gpui/GPUIEditMenu.java` | 浮动 `ActionMode` 编辑菜单和 `android.widget.Magnifier` 放大镜 |
| `android/host/dev/gpui/GPUIPlatformViews.java` | 原生视图的工厂注册表、透明容器、位置/裁剪/圆角/挖空、触摸转交 |
| `android/host/dev/gpui/GPUIActivity.java` | 把以上接到 Activity：原始触点转交、长按识别、读屏开关监听、系统语言、系统字体大小、无法显示的提示 |
| `android/host/AndroidManifest.xml`、`templates/android/app/src/main/AndroidManifest.xml` | `configChanges` 增加 `locale`、`fontScale`；`glEsVersion` 是 `0x00030000`，和渲染器实际需要的 OpenGL ES 3.0 一致 |
| `examples/android_embed/` | 演示：计数器、滑块、WebView、弹层（带 `a11y_on_dismiss`）、捏合/旋转、可选文字、输入框；`WebViewPlugin.java` 是内置示例 kind |
| `examples/android_kit_gallery/` | kit 画廊的 Android 入口，验收系统语言用 |

新增的 Java 文件和原有的在同一个目录，独立 APK（`scripts/android.sh`）按 `dev/gpui/*.java` 一起编译，Gradle 的 `:moonbow` 模块把整个 `android/host` 当源码目录，所以脚本和 Gradle 模板都不用改。

## 读屏

### 订阅时机

只在系统开着无障碍服务（TalkBack、UiAutomation、Switch Access……）时订阅：`GPUIActivity` 监听 `AccessibilityManager` 的状态，开着并且本 Activity 是当前窗口时调用 `nativeAccessibility(开启)`，关闭或窗口断开时取消订阅，框架释放全部语义数据。没人订阅时窗口里的语义计数为 0。

窗口还没创建时（读屏早于首帧开启）MoonBit 侧先记下开关，`init` 之后再订阅。Activity 重建、窗口重新附着后宿主的节点拷贝是空的，所以重新订阅（先关后开），让框架重发整棵树。

系统读屏刚连上时，第一次查询可能早于订阅和首帧。`createAccessibilityNodeInfo` 发现还没有树时调用 `ensureTree`：立刻订阅并同步画一帧，让这次查询就有答案（读屏的查询和动作都在主线程，`nativeFrame` 不在运行时才这样做）。

### 数据

MoonBit 侧把 `TreeUpdate` 翻成 JSON 交给 `GPUIActivity.accessibilityUpdate`，Java 侧在 `GPUIAccessibility` 里维护节点表。第一份带 `full`，之后只含变化的节点；节点消失体现在父节点的子节点列表里不再有它（整批更新处理完才删，被别的父节点认领的不删）。64 位节点编号在 JSON 里是十进制字符串（数字会丢精度），Java 侧另给每个节点分配 `int` 虚拟编号，窗口根节点对应宿主视图（`HOST_VIEW_ID`）。

节点键：`i` 编号、`k` 控件类名、`b` 边界 `[l,t,r,b]`（窗口逻辑像素）、`c` 子节点、`n` 名字、`v` 值、`d` 说明、`h` 提示、`p` 占位文字、`sd` 状态描述、`rd` 角色描述、`f` 状态位、`a` 动作位、`ca` 自定义动作、`tg` 勾选、`ex` 展开、`lv` 实时区域、`rg` 数值范围、`sc` 滚动、`sel` 选区（UTF-16）、`lvl` 级别、`pos` 位置、`tb`、`ce` 表格、`lb` 名字来自的节点。动作位和状态位在 `accessibility.mbt` 和 `GPUIAccessibility.java` 里是同一组常量。

文本框的选区按字形簇序号放在 `TextRun` 子节点里，MoonBit 侧用 `TextRun` 的 `character_lengths` 换成 `EditText` 要的 UTF-16 偏移，读屏发来的 `ACTION_SET_SELECTION` 反向换回。`TextRun` 的值已经在文本框上，读屏里不单独出现。

### 角色和属性

| 框架角色 | Android 控件类名 | 其他 |
|---|---|---|
| `Button`、`DefaultButton`、`DisclosureTriangle`、`Tab` | `android.widget.Button` | 点击、`selected` |
| `CheckBox`、`MenuItemCheckBox` / `RadioButton`、`MenuItemRadio` / `Switch` | `CheckBox` / `RadioButton` / `Switch` | `checkable` + `checked`（API 36 起混合态是部分选中） |
| `Slider`、`SpinButton` / `ProgressIndicator`、`Meter`；其他有增减动作的节点 | `SeekBar` / `ProgressBar`；`SeekBar` | `RangeInfo`；`ACTION_SET_PROGRESS`、`SCROLL_FORWARD/BACKWARD` 对应加减一档 |
| 各种文本输入 | `EditText` | 值是文字，名字和占位文字合成 `hintText`，选区、`editable`、`password`、`multiLine`；`ACTION_SET_TEXT`、`ACTION_SET_SELECTION`、按字符/词/段落移动光标 |
| `Image`、`SvgRoot` | `ImageView` | 名字是 `contentDescription` |
| `List`、`ListBox`、`Menu`…… / `Table`、`Grid` | `ListView` / `GridView` | `CollectionInfo`、`CollectionItemInfo` |
| `ScrollView` | `ScrollView` | `scrollable`，`SCROLL_FORWARD/BACKWARD`、四个方向的滚动动作 |
| `ComboBox` | `Spinner` | 展开/收起 |
| `Dialog`、`AlertDialog` | `android.app.Dialog` | `paneTitle` |
| 文字类（`Label`、`Link`、`Heading`、`Paragraph`、`Status`、`Alert`……） | `TextView` | `Heading` 标成标题；`live` 对应 `liveRegion` |
| 其余 | `android.view.View` | |

名字来自内容的控件，名字是 `text`；当前值和没有原生字段的状态（当前项、级别、忙碌、无效、排序、弹出、部分选中）由 MoonBit 一侧按界面语言拼成 `stateDescription`（API 30 以下并进文字），见 [对照表](accessibility.md#平台对照表)。没有名字、状态也没有动作的纯容器标成“对读屏不重要”，只当层级。节点的可见区域是边界与祖先 `clips_children` 容器、视图本身的交集，交集为空的节点 `isVisibleToUser = false`（TalkBack 和 UiAutomator 会跳过）。被隐藏的节点（`hidden`）连同子树当作不存在。

有标签（`labelled_by`）又没有自己名字的控件：输入框交给 `setLabeledBy`（读屏念成“…… for 标签”）；开关、下拉框、滑块这类其余控件，宿主把标签文字并到自己的文字前面（“深色模式, 关闭后使用浅色主题”），不然 TalkBack 只念到说明，名字被读成后缀。

### 动作、焦点、事件

| Android | 框架 |
|---|---|
| `ACTION_CLICK` / `ACTION_LONG_CLICK` | `Click` / `ShowContextMenu`（元素用 `a11y_on_action` 登记才处理） |
| `ACTION_FOCUS` / `ACTION_CLEAR_FOCUS` | `Focus` / `Blur` |
| `ACTION_SCROLL_FORWARD/BACKWARD` | 滚动容器翻一页（`ScrollDown/Right`、`ScrollUp/Left`，`ScrollUnit::Page`）；滑块、步进器是 `Increment/Decrement` |
| `ACTION_SCROLL_UP/DOWN/LEFT/RIGHT` | 同名滚动动作，一页 |
| `ACTION_SHOW_ON_SCREEN` | `ScrollIntoView` |
| `ACTION_SET_PROGRESS` / `ACTION_SET_TEXT` / `ACTION_SET_SELECTION` | `SetValue`（数值）/ `SetValue`（文字）/ `SetTextSelection` |
| `ACTION_EXPAND` / `ACTION_COLLAPSE` | `Expand` / `Collapse`（只给和当前状态相反的那个） |
| `ACTION_DISMISS` | 目标节点声明了关闭时 `CustomAction(access_dismiss_action_id)`；宿主视图上（没有目标节点）调用 `Window::dismiss_accessibility` |
| 自定义动作 | `CustomAction(编号)`。Android 要求自定义动作编号的高字节非零，宿主把节点上第 i 个自定义动作映射成 `0x7E000000 + i` |
| `ACTION_ACCESSIBILITY_FOCUS` / `CLEAR_ACCESSIBILITY_FOCUS` | 只在宿主里处理（读屏光标和键盘焦点是两回事），发 `TYPE_VIEW_ACCESSIBILITY_FOCUSED` |

动作返回框架有没有元素处理，`false` 时读屏收到失败。动作改了状态后宿主请求画一帧。

树更新之后宿主向读屏发事件：整棵树和子节点列表变化是 `TYPE_WINDOW_CONTENT_CHANGED` + `SUBTREE`，文字变化是 `TEXT`，状态变化是 `STATE_DESCRIPTION`（API 30，以下用 `UNDEFINED`），文本框选区变化是 `TYPE_VIEW_TEXT_SELECTION_CHANGED`，键盘焦点变化是 `TYPE_VIEW_FOCUSED`。一次超过 16 个事件时合成一个宿主级的 `SUBTREE`；只有边界变化（滚动、动画）时每 150 毫秒合并成一个事件。实时区域（`a11y_live`）由 Android 的 `liveRegion` 处理，宿主不调用 `set_announce_live_regions`。

`Window::announce` 走 `View.announceForAccessibility`（`TYPE_ANNOUNCEMENT`）。Android 没有“礼貌/立即打断”的区别，`Assertive` 和 `Polite` 一样。

触摸探索（TalkBack 的单指探索）产生的悬停事件在 `SurfaceView.dispatchHoverEvent` 里交给 `GPUIAccessibility`，它按框架给的边界找手指下最上层的、对读屏有意义的节点，发 `TYPE_VIEW_HOVER_ENTER/EXIT`，TalkBack 据此聚焦。

### 限制

- `AccessibilityNodeInfo` 没有公开的角色描述 setter，宿主写进 `extras["AccessibilityNodeInfo.roleDescription"]`（AndroidX 也这么做）。
- `findAccessibilityNodeInfosByText` 只会匹配真实视图，不进入虚拟节点（`ExploreByTouchHelper` 也一样），读屏要用文字找节点时要自己遍历。
- 文本框没有逐字符的位置：按字符、词、段落移动光标按字符串计算，不需要字符矩形。
- 嵌入的原生视图（WebView）有自己的无障碍树，在 Activity 的视图层级里和宿主视图并列，不在 Moonbow 的语义树里。

## 多指触点和长按

`GPUIActivity.touch` 在做任何事之前，把每个触点先交给 `@mobile.pointer`：按下、抬起只转交动作对应的指针，`ACTION_MOVE` 里每根指针各调一次（除最后一个外 `more = true`），取消时对每根指针发阶段 3，坐标是像素除以密度，时间是 `MotionEvent.getEventTime()`。返回 `true`（框架接管：第二根手指落下、单指平移越过阈值）时，宿主取消自己已经开始的轻点、长按、滚动、触摸捕获（`cancelGesture`），之后到下一次按下为止整个序列都交给框架；框架这时还会丢弃宿主迟到的单指事件。

宿主以前没有识别长按，文字选择需要它：按下后按系统的长按时间（`ViewConfiguration.getLongPressTimeout`）不动、没开始滚动或平移、框架没有接管，就发事件 8（`Window::dispatch_long_press`）并给一次触觉反馈；长按之后这次触摸不再滚动和轻点。

## 文字选择

- 编辑菜单：框架请求显示时（登记了 `set_edit_menu_sink`，框架不再自绘菜单）`GPUIEditMenu` 用 `view.startActionMode(callback, ActionMode.TYPE_FLOATING)` 打开浮动工具栏。`onGetContentRect` 返回框架给的锚点矩形，可用动作位掩码（剪切 0、复制 1、粘贴 2、选择 3、全选 4）决定菜单项，标题用系统资源，所以跟随系统语言。内容变化（同一个令牌）时 `invalidate()` + `invalidateContentRect()`。
- 选了动作：先结束菜单，再调 `edit_menu_action(token, code)`，然后 `edit_menu_dismissed(token)`（和系统文本框一样，动作之后菜单收起；框架需要时用新令牌再请求显示）。系统收起菜单（点到别处、滚动）时只调 `edit_menu_dismissed`。框架自己关闭菜单、换令牌时不回报。回调都在触摸或事件里，不在 `frame` 里。
- 放大镜：`android.widget.Magnifier`（API 29 的 `Builder`），拖动手柄时 `show(被放大的点, 放大镜中心)`，框架撤掉时 `dismiss()`。`Magnifier` 能拷到 `SurfaceView` 的内容，放大镜里是画布上的文字。
- 剪贴板：菜单要不要带“粘贴”只看剪贴板内容的类型（`clipboardHasText` 读 `getPrimaryClipDescription`，认 `text/plain` 和 `text/html`），不读内容；点“粘贴”才读。Android 12 起读别的应用复制的内容会提示用户，长按弹菜单时不能读。

## 原生视图

### 应用接口

和 MoonBit 一侧的 `@ui.platform_view(kind, id, params?, interactive?, on_event?)` 配对，宿主按 `kind` 注册工厂。框架默认不带任何 kind，应用（或插件）自己注册，时机是 `GPUIPlugin.onAttach`，早于 MoonBit 的第一次同步：

```java
GPUIPlatformViews.register("webview", (context, id, params, channel) ->
    new MyWebView(context, params, channel));
```

```java
public interface PlatformView {
    View view();
    default void update(JSONObject params) {}   // params 变了（不重建）
    default void dispose() {}                    // 元素不再绘制或宿主销毁
}
```

`channel` 是这个实例专用的通道名（`@ui.platform_view_channel(kind, id)`），视图在 `GPUIMessenger.shared()` 的这个名字上注册方法、消息或事件流处理器，`dispose` 时取消。创建失败（没有这个 `kind`、工厂抛异常）时框架收到 `Failed(原因)`。`params` 不是对象时给空对象。

### 内置示例：WebView

`examples/android_embed/android/dev/moonbow/examples/WebViewPlugin.java`，是一个普通的 Moonbow 插件，在 `examples/android_embed/moonbow-plugin.json` 里声明主类、源码目录和 `android.permission.INTERNET`，不在框架里。

- `params.url`：要打开的网址，变化时重新加载。
- 通道方法：`load(url)`、`reload`、`back`。
- 事件流：`{url, title, progress}`。

### 层叠和裁剪

原生视图放在 `SurfaceView` 上方的透明容器里，容器和画布一样大，同样避开系统栏。每个视图外面包一层 `Host`（`FrameLayout`）：

| 协议字段 | 做法 |
|---|---|
| `frame` | `Host` 的位置和大小（逻辑像素乘密度），在同一次主线程任务里立刻 `measure` + `layout`，不等下一轮 `requestLayout` |
| `clip` | `setClipBounds`（相对 `Host`）；为空时 `INVISIBLE` |
| `clip_rounded`、`clip_radii` | `ViewOutlineProvider` + `setClipToOutline(true)`；四角相同用 `setRoundRect`，不同用凸路径 |
| `covers` | `dispatchDraw` 里对每块 `canvas.clipOutRect`，露出下面画布上的 Moonbow 内容 |
| `opacity`、`visible`、`interactive` | `setAlpha`、可见性、触摸转交时检查 |
| `z` | 容器里子视图的顺序（只在 `z` 变化时才移动，WebView 经历一次 detach/attach 的代价只付一次） |

`create`、`destroy`、`params`、`layout` 按协议顺序在同一次 `frame` 里同步应用，`frame` 在提交画面之前调用出口，位置和画面在同一个 vsync 里生效。创建后的“已创建/失败”事件等 `frame` 返回后再回调框架（`view.post`），不在出口回调里同步调用入口。

挖空区域是框架给的、盖住视图的 Moonbow 图元的包围盒，不含阴影，合并成最多 8 块。这些区域里看到的是画布，不是网页；阴影落在网页上的部分不挖，仍然显示网页。规则和取舍见[触摸和原生视图](touch-and-platform-views.md)第 3.4 节。

### 触摸转交

容器的 `dispatchTouchEvent` 在 `ACTION_DOWN` 时调用 `platform_view_hit_test(x, y)`：返回编号就把整个触摸序列交给对应的 `Host`（坐标换成它自己的），返回空串或视图不处理按下就返回 `false`，由下面的画布接着处理。弹层、挖空区域、`interactive = false` 的视图、被裁掉的视图都由框架在命中测试里排除。

### 宿主窗口销毁和重建

`Surface` 销毁（切后台）时框架已把所有原生视图当作丢失（`reset_platform_views`），之后的同步会重新 `create`。宿主不立刻销毁这些视图：先藏起来标成“待认领”，框架重新创建同一个编号、同一个 `kind` 时沿用它（调一次 `update`，再回报已创建），所以回到前台网页的浏览状态不丢；这一次同步结束后仍没被认领的才销毁。Activity 销毁时全部销毁。

## 系统语言

`GPUIActivity` 在 `onCreate`、`onResume`、`onConfigurationChanged` 里读 `Configuration.getLocales()`，逐个 `toLanguageTag()`（`zh-Hans-CN`、`en-US`），用换行连起来交给 `nativeLocale`，MoonBit 侧调用 `@mobile.set_system_locale_tags`。重复传同样的标签没有代价，所以不用比较。

`configChanges` 里要有 `locale`，否则系统语言变化会重建 Activity。重建的结果也是对的（应用状态在进程里，窗口重新附着），只是多一次表面重建。

宿主不再传布局方向位：`GPUIActivity` 的 `traits` 去掉了原来的 `4`（`View.LAYOUT_DIRECTION_RTL`），布局方向由语言标签决定（`ar`、`he`、`fa`……是从右到左）。`internal/mobile/run.mbt` 里读这个位的那一行已经不在了。

## 系统字体大小

`GPUIActivity` 在 `onCreate`、`onResume`、`onConfigurationChanged` 里读 `Configuration.fontScale`，变了才交给 `nativeTextScale`，MoonBit 侧调用 `App::set_system_text_scale`。`configChanges` 里要有 `fontScale`，否则在系统设置里改字体大小会重建 Activity（应用状态在进程里，不会丢）。

## 渲染出错后恢复

EGL 上下文丢失、呈现失败、创建渲染器失败都不断开窗口：`internal/mobile` 释放渲染器，立即重建，再失败依次等 250 毫秒、1 秒，之后每 4 秒一次，成功一帧后重新计数。等待期间输入、输入法和读屏照常工作。立即重建也失败时在 logcat 里写一条 `Moonbow: 移动端呈现失败：…`（`adb logcat -d | grep 'Moonbow GLES'`）。

这个进程里从来没有画出过画面时，立即重建也失败还会弹出“无法显示应用界面”：清单里的 `glEsVersion` 拦不住侧载和模拟器，不提示的话用户只看到空白页。提示显示期间照常重试，画出来之后自动关掉；用户点确定或按返回键，关闭 Activity。画出过一次之后再出错，只静默重试。

判断在 `internal/mobile/render_notice.mbt`，经 `gpui_android_render_unavailable` 调用 `GPUIActivity.setRenderUnavailable(boolean)`。这次调用发生在 `nativeFrame` 里，Java 侧 post 到它返回之后再弹窗，避免重入。旧的 `GPUIActivity` 没有这个方法，只写日志。

## 窗口底色

画布之外的条带（状态栏、导航栏后面、键盘后面）和系统栏图标的明暗，跟着框架的窗口底色走，宿主自己不判断系统深浅色：

- 启动时的底色是 `@android.run(background=...)`，`nativeStart` 把它返回给 `GPUIActivity`，在 `onCreate` 里 `setBackground`。
- 运行中应用调用 `Window::set_background(color)`（kit 画廊随主题调用）。`frame` 提交画面之前，MoonBit 侧同步调用 `gpui_mobile_set_background`；jni.c 先更新静态的 `background`（Activity 重建时 `nativeStart` 返回的就是最新颜色），再调用 `GPUIActivity.setBackground(int)` 换掉根视图的底色，并按亮度重设状态栏、导航栏图标的明暗。Java 一侧只改界面，不回调框架（`frame` 里不能同步回调入口）。
- 系统深浅色切换、旋转、Activity 重建都不需要宿主判断：画廊在系统切换后下一帧重新按主题设置底色。

## 构建和运行

```bash
scripts/android.sh run examples/android_embed       # 触控与原生视图演示
scripts/android.sh run examples/android_kit_gallery # kit 画廊
scripts/android.sh run examples/android_counter     # 计数器
```

多台设备时用 `ANDROID_SERIAL` 指定。Gradle 工程：`mb build apk`（见 README 的“Android”）。演示需要联网（WebView 打开 `https://example.com/`）。

## 已有工程迁移

1. 同步整个 `android/host/dev/gpui` 目录（新增 `GPUIAccessibility.java`、`GPUIEditMenu.java`、`GPUIPlatformViews.java`，`GPUIActivity.java` 有改动）和 `libmoonbow.so`。Gradle 工程用 `mb` 生成的 `:moonbow` 模块时不用手动复制，模块把 `android/host` 整个当源码目录，`dev.gpui.**` 的混淆规则也已经保留新类。
2. 应用 Manifest 里主 Activity 的 `android:configChanges` 末尾加上 `|locale|fontScale`（模板和 `android/host/AndroidManifest.xml` 已经改了）。不加也能工作，只是系统语言、字体大小变化时 Activity 会重建。`uses-feature` 的 `glEsVersion` 写着 `0x00030001` 的可以改成 `0x00030000`，否则应用商店会挡住只支持 OpenGL ES 3.0 的设备。
3. `GPUIActivity` 的子类：不要覆写 `getAccessibilityNodeProvider`、`dispatchHoverEvent`（在内部的 `SurfaceView` 上，不在 Activity 上）；覆写 `onConfigurationChanged`、`onResume`、`onDestroy` 时保留对 `super` 的调用，系统语言、读屏开关和原生视图的释放都在那里。
4. 要用原生视图的应用：在插件的 `onAttach` 里 `GPUIPlatformViews.register(kind, 工厂)`，在 MoonBit 里用 `@ui.platform_view`。视图需要的权限（例如 `INTERNET`）写进插件清单的 `android.permissions`。
5. 应用自己调用 `nativeEvent` 类 JNI 的不受影响；JNI 方法名没有变，只是 `libmoonbow.so` 里 `gpui_android_run` 多了几个回调参数，必须和 `GPUIActivity.java` 一起更新。
6. 窗口底色：JNI 多了 `setBackground` 出口和 `gpui_mobile_set_background`，`GPUIActivity` 多了 `setBackground(int)`，随第 1、5 步一起同步即可。应用要在运行中换底色（例如跟随深浅色主题）时调用 `Window::set_background`，没调用就一直是 `run` 的 `background`。
7. 生命周期、链接和状态恢复：`GPUIActivity` 覆写了 `onStart`、`onStop`、`onSaveInstanceState`，子类覆写它们和 `onNewIntent` 时要调用 `super`。用法见[生命周期和状态恢复](lifecycle.md)、[链接](links.md)。

## 验收

环境：新建的 AVD `moonbow-agent-android`（Pixel 6 配置，API 36，arm64-v8a，Google APIs 镜像，1080×2400、2.625 倍缩放），端口 5580，`-gpu swiftshader_indirect`（`-gpu host` 只报 OpenGL ES 3.0，单独抽查）。读屏用 `uiautomator dump` 和一个一次性的 UiAutomation 驱动（`Instrumentation.getUiAutomation()` 读节点、`performAction`、`injectInputEvent` 注入多点触摸、监听事件），再用镜像自带的 TalkBack 确认焦点框。截图在 [`images/host-android/`](images/host-android/)。

| 项 | 做法 | 结果 | 证据 |
|---|---|---|---|
| 读屏：节点 | `uiautomator dump`、UiAutomation 遍历 | 按钮的类是 `android.widget.Button`、文字是内容（“加一 +”）、`clickable`；`EditText` 带提示和选区；WebView 在同一窗口里 | [uiautomator-tree.txt](images/host-android/uiautomator-tree.txt) |
| 读屏：激活 | UiAutomation 对“加一 +”节点 `ACTION_CLICK` 三次，再对“清零” | 动作返回 `true`，计数 0 → 3 → 0 | [a11y-click.txt](images/host-android/a11y-click.txt)、[02](images/host-android/02-a11y-click-3.jpg) |
| 读屏：公告和事件 | 同一进程监听事件，同时激活“公告”和“加一” | 收到 `TYPE_ANNOUNCEMENT`（0x4000，文字“计数器公告：当前不变”）；加一后收到计数文字的 `TYPE_WINDOW_CONTENT_CHANGED`（`TEXT`） | [announce-events.txt](images/host-android/announce-events.txt) |
| 读屏：其余动作 | UiAutomation 对演示的节点执行 `ACTION_SET_TEXT`、`ACTION_SET_PROGRESS`、`ACTION_SCROLL_FORWARD`（滑块和滚动容器）、`ACTION_DISMISS`（弹层节点和宿主视图），并注入鼠标悬停（触摸探索的命中测试） | 输入框变成“hello你好”；滑块 `SET_PROGRESS 70` 后范围值 70，`SCROLL_FORWARD` 加一档到 80；页面向前滚动一页；节点上的 `ACTION_DISMISS` 和宿主视图上的 `ACTION_DISMISS` 都关掉了弹层；悬停在“加一 +”上收到来源是它的 `TYPE_VIEW_HOVER_ENTER/EXIT` | [a11y-actions.txt](images/host-android/a11y-actions.txt) |
| 读屏：TalkBack | 开启 TalkBack | 焦点框落在 Moonbow 的标题节点上 | [14](images/host-android/14-talkback-focus.jpg) |
| 多指 | UiAutomation 注入两指：张开 150 → 450 像素、收拢 450 → 200、旋转 45° | 缩放 ×3 被钳到 2.5，收拢后 1.11，旋转 45°，演示里的方块随之变化 | [multitouch.txt](images/host-android/multitouch.txt)、[03](images/host-android/03-pinch-rotate.jpg) |
| 文字选择 | 长按可选文字 → 拖终点手柄 → 点复制 → 点输入框 → 长按 → 粘贴 | 选中“出现”，两个手柄加系统浮动菜单（Copy / Select all）；拖动时放大镜放大手指下的字，松手后菜单回来；复制后输入法剪贴板建议里出现该文字；输入框长按出现 Paste / Select text / Select all，粘贴后文本框里是复制的文字 | [07](images/host-android/07-select-handles-menu.jpg)、[08](images/host-android/08-magnifier.jpg)、[09](images/host-android/09-input-paste-menu.jpg)、[10](images/host-android/10-after-paste.jpg)、[paste-result.txt](images/host-android/paste-result.txt) |
| 原生视图：显示和圆角 | 启动 | WebView 显示 `example.com`，按 16 逻辑像素的圆角裁剪 | [01](images/host-android/01-launch.jpg) |
| 原生视图：弹层和触摸 | 点“弹层”，再从弹层里面起滑、从弹层外面起滑 | 弹层盖住网页，网页在弹层范围被挖空；从弹层里滑动网页不动；从外面滑动网页滚动，挖空保持 | [04](images/host-android/04-popup-covers-webview.jpg)、[05](images/host-android/05-webview-scroll-popup-stays.jpg) |
| 原生视图：跟随滚动 | 滚动 Moonbow 页面 | WebView 随页面移动，并在滚动容器边缘被裁剪 | [06](images/host-android/06-page-scroll-webview-follows.jpg) |
| 语言 | `cmd locale set-app-locales`（走和系统语言变化相同的 `Configuration` 路径）在 zh-CN、en-US、ar-EG 之间切换 | kit 下拉框占位文字“请选择” ↔ “Select…”；ar 时整个界面镜像为从右到左 | [12](images/host-android/12-locale-zh-select.jpg)、[13](images/host-android/13-locale-en-select.jpg)、[11](images/host-android/11-locale-ar-rtl.jpg) |
| 语言：真实系统语言 | root 后 `setprop persist.sys.locale ar-EG` 并重启系统，再启动 kit 画廊 | 启动即读到系统语言，整个画廊镜像为从右到左（状态栏数字也是阿拉伯文） | [16](images/host-android/16-system-locale-ar.jpg) |
| Gradle 模板 | `mb create --platforms android` 生成工程，用 `scripts/app/android.sh apk cmd/android`（`:moonbow` 模块 + `assembleDebug`）打包，安装到模拟器。窗口底色改动之后用 `mb create`、`mb build apk --debug` 重新生成并打包一次，没有再安装运行 | 两次都是 `BUILD SUCCESSFUL`，模板的 Manifest 已带 `locale`；第一次的 APK 启动后读屏树里有“−”“重置”“+”按钮，`ACTION_CLICK` 点“+”计数 0 → 1 | [gradle-app.txt](images/host-android/gradle-app.txt) |
| 回归 | 待办示例：输入法输入、回车添加、勾选、列表滑动和惯性、返回键 | 输入法正常，`未完成` 计数变化，列表滚动，返回键先收键盘、在根页面交还系统 | [15](images/host-android/15-todo-scrolled.jpg) |
| 窗口底色 | kit 画廊：系统深浅色切换（`cmd uimode night`）、应用内“深色主题”开关、`always_finish_activities` 重建 Activity、横屏旋转，每次截图取状态栏、导航栏、画布三点的颜色 | 系统浅色 `#FFFFFF`、系统深色 `#0A0A0A`；系统深色下应用内切到浅色后三处变 `#FFFFFF`，再切回 `#0A0A0A`；重建 Activity 后仍是 `#0A0A0A`；横屏四边和画布都是 `#0A0A0A` | [17](images/host-android/17-background-app-light-in-system-dark.jpg)、[19](images/host-android/19-background-system-dark.jpg)、[18](images/host-android/18-background-landscape-dark.jpg) |
| kit 组件语义 | kit 画廊的输入与选择、设置页、表格，`UiAutomation` 遍历 | 评分是带“3 of 5”状态的组和 `RadioButton`，时间滑块是 `SeekBar`（范围、当前值、`SET_PROGRESS`），开关读成“深色模式, 关闭后使用浅色主题”，下拉框读成“界面语言, 简体中文, 切换后立即生效”并带展开动作，搜索框是带提示的 `EditText` | [kit-labels-settings.txt](images/host-android/kit-labels-settings.txt)、[kit-labels-inputs.txt](images/host-android/kit-labels-inputs.txt) |
| 窄屏排版 | kit 画廊竖屏 16 页逐页滚到底，看截图并用节点边界查出屏、过窄（画廊在框架后续修复之前的构建，第 13、14 页用最终构建重截） | 没有内容出屏、互相重叠或一字一行；节点里过窄的只有横向标签条里滚出一半的页签 | [20（各页首屏）](images/host-android/20-narrow-16-pages.jpg) |
| 停靠面板 | 依次点左、右展开按钮；展开左侧让中心变窄，点露出一截的“预览”、点回 `editor.mbt`、再关闭“预览” | 打开时两侧收起，展开一侧会收起另一侧，中心区一直可见。标签栏放不下时可横向滚动：露出一截的页签点一下滚到整个露出，关闭按钮点得到；页签和关闭按钮的可见边界都在所在 `TabList` 内，滚出去的 `Close 预览` 是 `visible=false`（读自 `uiautomator` 跳过不可见节点的日志）；左侧折叠按钮没有被页签挤出去 | [21](images/host-android/21-narrow-dock.jpg) |
| 横滑与竖滑 | 导航页状态栏、表格页基础表格：行内横滑，再从同一行竖滑 | 横滑只移动该行内容，页面不动；竖滑滚动整页，行内容不横移 | [22](images/host-android/22-narrow-statusbar-swipe.jpg)、[23](images/host-android/23-narrow-table-swipe.jpg) |
| 数据页的树 | 四棵树滚到可见后读无障碍树 | 单选、多选、懒加载的项和一万节点树的可见行都读得到 | [narrow-trees.json](images/host-android/narrow-trees.json) |
| 轻点“重置” | 聚焦“名字”后直接轻点“重置”；对照：把焦点移到邮箱框（最终构建） | 直接重置不出现必填错误（系统语言为英文时是 “This field is required”）；对照出现该错误 | [24](images/host-android/24-form-reset.jpg) |
| Gradle 模板（`mb build apk`） | 新编译的 CLI `mb create --platforms desktop,android`，`moon.work` 指向本仓库，`mb build apk --debug`，安装后点“+” | 首次计数 0 → 2（两次点按）。用当前主仓（含描边、停靠面板、彩色 emoji、剪贴板改动）重新生成并构建，点一次“+”计数 0 → 1 | [27（首次）](images/host-android/27-gradle-counter.jpg) |
| ES 3.0 渲染回归 | 改到 ES 3.0 前后的两个画廊 APK（相隔约 10 分钟构建，期间 `ui/`、`kit/` 有没有别的改动没有核对），在 SwiftShader 上按固定步长滚动逐屏比对（单通道差大于 24 算不同）。第 5 页另用同一份源码快照的两个版本重截 | 63 对截图中 48 对一致，另有 4 屏只有一边截到；文字、图标、圆角、阴影、渐变、位图头像都有一致的屏。不一致的来自动画相位（转圈、进度条、骨架屏、轮播）、滚动落点偏移和 1 像素文字取整。第 5 页重截：第 0–2 屏逐像素一致，第 6 屏最大差 2；第 3–5 屏两版落点差 126、246、246 像素（ES 3.1 那轮有两次拖动多滚了约 120 像素），对齐后剩 0.46%–0.70%，是整行文字和 1 像素线条吸附到了不同的像素行（按行段允许 ±1 像素位移后，差异像素从 8553、12105、8855 降到 188、1683、2270）；同一版本自己的两屏在不同落点上重叠比对也有 0.51%。logcat 没有 `Moonbow GLES` 错误 | [render-es30-diff.txt](images/host-android/render-es30-diff.txt)（首轮原始数字） |
| 宿主显卡（`-gpu host`） | 同一个 AVD 换 `-gpu host` 启动，装当前主仓的画廊和 ES 3.0 版模糊场景 | `GL_VERSION` 是 `OpenGL ES 3.0 (4.1 Metal - 91.7)`（Apple M5，由 SurfaceFlinger 读出）；画廊第 0、7、8、12、13 页和模糊场景画面正常，它们的进程没有 `Moonbow GLES` 错误。对照：ES 3.1 版的模糊场景在这里报 `eglCreateContext ES 3.1: EGL 0x3005` 并弹“无法显示应用界面” | [30](images/host-android/30-gpu-host.jpg)（左起第 0、7、8、12、13 页、ES 3.0 模糊场景、ES 3.1 模糊场景） |
| 描边修复后的设置页 | 从主仓重编画廊，2.625 倍缩放 | 单栏排布；卡片分隔线两端和四角没有多余的深色线，圆角外不露直角；logcat 没有着色器编译或链接错误 | [26](images/host-android/26-settings-narrow.jpg) |
| 通知页 | 打开页面，再推一条带操作按钮的通知 | 窄屏不再预置通知；推出的通知会盖住标题和第一行按钮，属演示页的正常表现 | [25](images/host-android/25-toast-covers-buttons.jpg) |
| 空闲重绘 | 无触摸时用 atrace 数本进程 4 秒内的 `eglSwapBuffers` | 静止页为 0；第 0、5、7、11 页（转圈、骨架屏、轮播）在画；画廊退到后台 8 秒为 0；`android_todo` 静止 0、输入框聚焦 8（光标闪烁）、后台 0。整机负载很高，帧数只用来判断是否重绘，不代表性能 | — |
| 软键盘 | 主仓最新构建，浅色、深色各一次：数据页表单最后一个输入框（年龄，点击前在屏幕 y=1951–2052）弹出、打字、收起、再弹出、手动滚走、继续打字；`android_todo` 的输入框 | 键盘上沿 y=1517，年龄框滚到 1388–1488，没被盖住；手动滚走后不被拉回，继续打字才滚回可见；收起后画布恢复全高，滚动位置停在露出输入框处，不跳回点击前。键盘上方浅色 `#FFFFFF`（紧贴键盘的 8 像素是渐变到 `#F5F5F5` 的阴影，推断是输入法窗口的投影）、深色 `#0A0A0A`；键盘显示时导航条后面是输入法自己的底色（`#EEEDF4` / `#1E1F25`），收起后是应用底色 `#FFFFFF` / `#0A0A0A`。`android_todo` 的输入框在固定页头，弹出、收起、回车添加、拖动列表后打字都正常 | [28](images/host-android/28-keyboard-data-form.jpg) |
| 背景模糊、液态玻璃 | 同一份源码快照构建两个 APK，只有 `internal/native_gpu/` 下的 `gles.c`、`gles_shaders.h` 不同：ES 3.1 用 HEAD 版；ES 3.0 用现在的 `gles.c`，着色器由 HEAD 版只去掉 `binding` / `location` 得到（不含描边修复，和主仓现在的着色器只差描边那段 23 行）。场景含 `backdrop_blur`、`liquid_glass`、渐变、圆角、阴影、文字 | 状态栏以下 2451600 个像素两版完全一致；logcat 没有 `Moonbow GLES` 错误 | [29](images/host-android/29-blur-es31-es30.jpg)（拍于彩色 emoji 修复之前，首行 emoji 是空白） |
| 彩色 emoji（COLR v1） | 临时页面，24、48 两种字号，浅色、深色：单个、肤色、ZWJ、键帽、国旗、带 U+FE0F 的符号、中英混排，和系统 `TextView` 画的同一批字符并排；输入框里用 Gboard emoji 面板（经面板的搜索）输入键帽、国旗、肤色、ZWJ，方向键移动光标后打标记字母，再用软键盘退格逐个删；atrace 量首次显示那一帧；原模糊场景重截 | 除 `⚠️` 外都是彩色，没有空白和方框，基线和间距与 `TextView` 一致，不压后面的字；输入框里每次退格删掉一个完整的字素簇，光标只停在字素簇边界；首次显示一屏 emoji 的帧 92.8 ms，缓存后重画 6.0 ms（模拟器、SwiftShader 软件渲染、2 核，单次测量，不代表真机）；模糊场景首行的 emoji 现在画得出来；logcat 没有 `Moonbow GLES` 错误和崩溃 | [31（左 Moonbow、右 TextView）](images/host-android/31-emoji-moonbow-textview.jpg)、[33（输入框）](images/host-android/33-emoji-input.jpg)、[32（模糊场景）](images/host-android/32-blur-emoji-fixed.jpg) |
| 长按菜单不读剪贴板 | `android_todo`。剪贴板内容来自别的应用：设置的搜索框、Chrome 网页（`text/html`）、辅助应用（空、只有图片、只有 `text/uri-list`、`text/html`）；每步查 `appops get <包名> READ_CLIPBOARD` 和系统提示 | 长按：菜单按类型带或不带“粘贴”（文字、富文本带；空、图片、链接不带），没有“pasted from your clipboard”提示，`READ_CLIPBOARD` 没有新记录（第一次长按前后都是 `No operations`）。点“粘贴”：纯文本进框并替换选区，此时出现提示并记一次读取；Chrome 复制的富文本贴成 `Bold rich web`。应用内复制再粘贴正常，不提示 | [34](images/host-android/34-clipboard.jpg)（左起：设置里复制、长按、粘贴后、空、图片、链接、富文本粘贴后、应用内粘贴后）、[35（Chrome）](images/host-android/35-clipboard-chrome.jpg) |
| 横滑控件和页面滚动 | 另一个同配置的 AVD，画廊轮播页、图表页，`input swipe` 带 30–40 像素的另一方向漂移 | 从横向轮播、折线图上竖滑，页面滚动，轮播不换页、不出气泡；横滑时轮播换页、图表气泡跟到手指处，页面不动；竖向轮播上竖滑换的是轮播的页，页面不动 | [36](images/host-android/36-pan-axis.jpg)（左起：轮播上竖滑、横滑，竖向轮播滑动前、后，图表上竖滑、横滑） |
| 汉字和符号字形 | 临时页面，每种情况冷启动：`直骨写今`、`「返」，。！`、假名、谚文、带和不带 U+FE0F 的符号、`✅ ⚡ ☕ 😀 🇨🇳`、键帽后接汉字、两行 `monospace`；`zh-CN`、`zh-TW`、`zh-HK`、`ja`、`ko`，常规和 700。往返：`zh-CN→ja→zh-CN`、`zh-CN→zh-TW→ko→zh-CN`；顺序：先只画韩文再全画、从不画韩文。另画指定 `Noto Sans Symbols` 的 `✔ abc 123`，以及 `㈱ ￥ ー ・`。每个字形实际取自哪个字体，用临时加的只读方法读出 | 往返、两种顺序、切换过去对直接冷启动，差异像素全是 0。汉字、标点、假名取当前语言那一面（`zh-HK` 是 HK 面：`fonts.xml` 没引用它，但 CJK 合集里有），谚文都取 KR 面；汉字、标点、假名、谚文的 700 是粗体，Roboto 的 400、500、600、700、900 逐级变粗。`⚠ ☀ ↗ ✔ ❤ ©` 单色，带 U+FE0F 的、国旗、键帽用 emoji 字形；键帽和 `✅` 占位相同（差不超过 1 px）。`☀ ✔ ❤` 所在的系统符号字体和等宽字体只有 400，700 时不变粗；700 的 `monospace` 在显示汉字前后都是 `DroidSansMono`，和 400 逐像素相同。`✔ abc 123` 的英文和数字在显示汉字前后都取 Roboto。`㈱ ￥ ー ・` 在 `zh-CN` 取 SC 面、`ja` 取 JP 面（这几个字两面画面相同）。当时斜体画成正体、符号随显示顺序变，都已修，见下一行 | [37](images/host-android/37-han-symbols.jpg)（上排常规、下排 700，左起 `zh-CN`、`zh-TW`、`zh-HK`、`ja`、`ko`） |
| 斜体、符号顺序、复杂文字混排 | 临时页面，八行内容点一行显示一行，按四种先后顺序各冷启动一次；和改动前的构建对比，常规和粗体。另在同一进程依次 `zh-CN`、`ja`、`ko`、`zh-TW` 再回 `zh-CN`，并和换好语言才显示文字的冷启动对比 | 四种顺序的截图差 0 像素，改动前差 7045 像素（先显示 `✔` 时 `⚠ ↗ ①` 换字体）。切回后、切换过去对冷启动都差 0 像素。斜体、粗斜体是斜的；`a धर्म हिन्दी 中தமிழ் கொ`、`ที่นี่ น้ำ กี่ปั๊ม`、高棉文、带元音符号的阿拉伯文混排正确。拉丁字母、汉字、假名、谚文、emoji 各行和改动前逐像素相同 | [38](images/host-android/38-italic-scripts.jpg)（左改动前、右改动后） |

## 已知限制和风险

- **挖空按矩形算**：`covers` 是图元的包围盒（不含阴影），最多 8 块。半透明内容或没有背景的文字盖在网页上时，该处露出的是画布背景，不和网页混合。
- **`moon test` 里的原生测试**：宿主 Java 没有自动化测试，本文的验收是在模拟器上手工和用 UiAutomation 脚本完成的；MoonBit 一侧的字形簇到 UTF-16 偏移换算有白盒测试（`android/accessibility_wbtest.mbt`）。
- **kit 组件的读屏语义**：只验了画廊里的按钮、开关、下拉框、评分、滑块、输入框、表格、标签页。图表在框架里有读屏声明（`Group`、`Figure`），但没有在 Android 上验过。应用自己用 `canvas` 画的内容要自己加 `a11y_` 声明，否则读屏里没有节点。
- **公告没有礼貌程度**：`View.announceForAccessibility` 不区分 `Polite` 和 `Assertive`。
- **真机未测**：只在 API 36 arm64 模拟器上验证（主要是 SwiftShader，`-gpu host` 只抽查了显示）；`Magnifier`、浮动 `ActionMode` 在 API 29–35 的行为按文档编码，没有逐版本跑过。
- **等宽文字没有粗体**：系统没有粗体等宽字体（`DroidSansMono.ttf` 只有 400），700 按常规字重画。
