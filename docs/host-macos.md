# macOS 桌面宿主

`platform` 包在 macOS 上的实现：窗口库（`vendor/window` 的 AppKit 后端）负责窗口和输入事件，Metal 负责画面，
这里再把系统的辅助功能、菜单栏、状态栏、通知、语言、原生视图、触控板手势接到框架上。Windows、Linux 的实现
（SDL3）见 `docs/host-windows-linux.md`（`platform/sdl.mbt`、`platform/sdl_host.mbt`），同一份 `ui` 里的数据模型，各自翻译成自己的系统控件。

示例：`examples/macos_host`（读屏、菜单栏、托盘、通知、自绘标题栏、WKWebView、触控板手势都用了一遍）。

```
moon run examples/macos_host --target native
```

目录：

1. 文件和事件循环
2. 窗口选项和自绘标题栏
3. 读屏（NSAccessibility）
4. 菜单栏和托盘
5. 给 Windows/Linux 的菜单与托盘接口
6. 系统通知
7. 系统语言和“显示滚动条”
8. 原生视图（NSView）
9. 触控板捏合和旋转
10. 验证方法和限制

---

## 1. 文件和事件循环

| 文件 | 内容 |
|---|---|
| `platform/run.mbt` | `run`、`WindowOptions`、窗口事件分发、重绘；启动时接上本文的各项 |
| `platform/macos_windows.mbt`、`platform/macos_windows.c` | 显示器、窗口位置和状态、窗口种类、弹层窗口，见 `docs/windows.md` |
| `platform/macos_host.mbt` | 外部函数声明、宿主事件队列、菜单同步、读屏订阅和动作、原生视图同步、给 `@ui.WindowChrome` 接系统窗口操作 |
| `platform/macos_accessibility.mbt` | 语义树 → NSAccessibility 的角色、属性（纯函数，有单元测试） |
| `platform/macos_menu.mbt` | 菜单栏、托盘 → JSON（纯函数，有单元测试） |
| `platform/macos_native.c` | 宿主事件队列、系统设置观察、红绿灯位置、双击标题栏偏好、应用名 |
| `platform/macos_menu.c` | `NSMenu`、`NSStatusItem` |
| `platform/macos_notify.c` | `UNUserNotificationCenter` |
| `platform/macos_accessibility.c` | `NSAccessibilityElement` 树 |
| `platform/macos_views.c` | 原生视图容器、蒙版、命中转交、工厂注册 |
| `platform/links.mbt`、`platform/macos_links.c` | 用链接打开应用（`kAEGetURL`）、应用级生命周期，用法见[链接](links.md)和[生命周期](lifecycle.md) |
| `ui/desktop_shell.mbt`、`ui/menu.mbt`、`ui/trackpad.mbt` | 平台无关的数据模型（通知、菜单栏、托盘、触控板手势） |

**AppKit 的回调里不执行 MoonBit 代码**（读屏动作和原生视图命中测试除外，见下）：菜单选中、托盘点击、通知点击、
系统设置变化都只往原生层的事件队列里投递一条 `kind\npayload`（可以在任意线程），随后唤醒主线程的事件循环。
`about_to_wait`（每轮事件循环结束时）里 MoonBit 一次取完：

```
about_to_wait:
  poll_host_events     menu / tray_menu / tray_click / notification / locale / scrollers / view_event / open_link，
                       以及文件对话框、拖放、键盘布局的结果（见 clipboard-and-files.md）
  poll_background      到点的定时器、后台任务的结果
  run_deferred         窗口外壳的最小化、缩放（见 2）
  sync_lifecycle       由各窗口的焦点、最小化和应用是否隐藏算出应用的状态
  sync_windows         打开新窗口、标题、定时器
  sync_menus           菜单栏、托盘有变化才交给 AppKit
  sync_accessibility   辅助技术在用才订阅语义树
```

读屏动作（`AXPress` 等）要同步回答“有没有元素处理”，原生视图的命中测试（`hitTest:`）要同步回答“点在不在视图上”，
所以这两处用 `FuncRef` 闭包同步调回 MoonBit（和窗口库调回事件的做法一样），回调只读窗口状态或在
`App::update` 里执行动作。

`platform` 不依赖 `kit`：自绘标题栏用的宿主接口 `WindowChrome` 在 `ui`（`ui/window_chrome.mbt`），`kit` 的 `TitleBar` 和平台层读写同一份。

## 2. 窗口选项和自绘标题栏

```moonbit
@platform.WindowOptions::new(title="…", titlebar=Custom)    // 第一个窗口
app.open_window(init, titlebar=Custom)                       // 之后的窗口
```

`TitlebarStyle::Custom`：标题栏透明、内容铺满整个窗口、隐藏系统画的标题；红绿灯留在左上角，系统照常画和响应。
`kit` 的 `TitleBar` 画在窗口顶端（34 高），起点边留 `@ui.WindowChrome::traffic_light_inset`（80）给红绿灯。

窗口库创建窗口时会按 `titlebar_hidden` 统一设置“透明标题栏、全尺寸内容、隐藏标题”这三项，单独设置其中一项会被后面
的统一设置清掉，所以宿主用 `with_titlebar_hidden(true)` 再补一次 `with_titlebar_transparent(true)`（创建的最后一步会
把透明设回默认值）。

**红绿灯位置**：系统默认在 (9, 9)（14 × 14，间距 23），比 34 高的标题栏偏高。`macos_native.c` 把标题栏容器
（`NSTitlebarContainerView`）改成 34 高，按钮摆到第一颗离窗口左边 13、垂直居中（顶边离窗口顶 10）。系统会在布局、
改尺寸、退出全屏时把它改回去，所以每轮 `NSWindowDidUpdateNotification` 都检查一次，位置没变时什么也不做。系统更换了
标题栏的视图结构（容器的父视图不是窗口内容视图的父视图、找不到按钮）时放弃调整，红绿灯留在系统默认位置，
`traffic_light_inset` 仍然够用。

**点击和拖动**:内容铺到标题栏下面以后,`NSView` 默认的 `mouseDownCanMoveWindow` 会让 AppKit 把标题栏区域的按下当成拖
窗口吃掉,画在那里的按钮用鼠标点不到。`vendor/window` 的内容视图把它改为只在窗口允许“按背景拖动”时返回 `YES`
(补丁记录在 `macos/appkit.c`)。所以 `Custom` 标题栏的拖动和双击缩放完全由应用负责:用 `kit` 的 `TitleBar`,或自己
调 `WindowChrome` 的 `start_move`、`double_click`。

改 `vendor/window/macos/` 里被 `appkit.c` 包含的 `.m` 文件时,要同时改 `appkit.c`(比如补丁记录那一行):moon 只看
`appkit.c` 有没有变,否则沿用旧的目标文件。

### `@ui.WindowChrome`（`kit` 的 `TitleBar` 用）

| 字段 | macOS 实现 |
|---|---|
| `start_move` | `NSWindow performWindowDragWithEvent:`（窗口库的 `drag_window`），在鼠标事件里立刻调用 |
| `minimize` | `miniaturize`，推迟执行 |
| `toggle_maximize` | `zoom`（窗口库的 `set_maximized`），推迟执行 |
| `double_click` | 按系统偏好（设置 > 桌面与程序坞 > 双击窗口的标题栏）：`AppleActionOnDoubleClick` 是 Minimize 就最小化，None 什么也不做，其余缩放 |
| `close` | 保持默认（`Window::request_close`，经过关闭守卫） |
| `is_maximized`、`is_fullscreen` | `isZoomed`、全屏样式位 |
| `can_minimize`、`can_maximize` | 都是 `true` |
| `traffic_light_inset` | 80（约 9 + 3 × 23 + 余量），没改 |

最小化和缩放推迟到本轮事件循环结束（`Desktop::run_later`）：AppKit 在 `zoom`、`miniaturize` 里**同步**发出尺寸变化
事件，宿主在事件里立刻重画；调用者（读屏动作、菜单动作、按钮回调）可能正好在更新实体，在里面重画会重入
（“实体正在更新，不能重入”）。拖动不推迟：`performWindowDragWithEvent:` 取当前鼠标事件，必须在事件里调用，
而且不会同步改尺寸。

## 3. 读屏（NSAccessibility）

### 什么时候订阅

默认不生成语义树，元素预绘制里只多一次布尔判断。宿主在辅助技术访问时才订阅 `Window::observe_accessibility`：

- 内容视图收到第一次无障碍查询（`accessibilityChildren`、焦点、命中测试，即 VoiceOver、Accessibility Inspector、
  自动化工具开始读树）时，原生层记下“有人要”；
- 下一轮 `about_to_wait` 里 `sync_accessibility` 读到后订阅，窗口整体重绘一帧，第一份完整的树随之交给原生层；
- VoiceOver 或开关控制开着时一直要；两者都没开且最近一分钟内没有查询时，取消订阅，原生层释放整棵树，窗口里
  的语义数据随之释放（`Window::accessibility_stats` 回到不增长）。

第一次查询时树还没有，返回空列表；树到了之后原生层发 `NSAccessibilityLayoutChangedNotification`，客户端重新读。

### 树怎么挂

窗口的内容视图（窗口库的 `MBWContentView`）没有无障碍实现。`macos_accessibility.c` 用 `class_replaceMethod` 给这个类
加了 `isAccessibilityElement`、`accessibilityRole`、`accessibilityChildren`、`accessibilityFocusedUIElement`、
`accessibilityHitTest:`、`isAccessibilityEnabled`，只对装了状态的视图生效（没有状态时走原来的实现，没有的走父类）。
内容视图成为一个 `AXGroup`，它的子元素是语义树根节点（窗口）的子节点，每个节点一个 `MBAXElement`
（`NSAccessibilityElement` 的子类）。

- 节点按编号放在字典里，每次更新只替换变化的节点；子节点用编号引用，查询时才解析成元素，所以不用管更新里
  的先后顺序；父节点在更新时按子节点列表标记。
- 被框架隐藏（`hidden`）的节点连同子树在查询时跳过；`TextRun` 总是隐藏（文本框的值已经放在文本框上）。
- 从根节点取不到的节点（子节点列表里没有了）在结构变化时释放，已经被读屏拿在手里的元素标成失效。
- 边界按**查询时**的窗口位置换算成屏幕坐标（窗口逻辑坐标，左上角为原点，翻成 AppKit 的左下角原点，再
  `convertRect:toView:` 和 `convertRectToScreen:`），窗口移动不用重发。

### 角色和属性

角色见 `ax_role`（`macos_accessibility.mbt`），常用的：

| `Role` | AXRole / AXSubrole |
|---|---|
| `Button`、`DefaultButton` | `AXButton` |
| `CheckBox`、`Switch` | `AXCheckBox`、`AXCheckBox` / `AXSwitch` |
| `RadioButton`、`Tab` | `AXRadioButton`、`AXRadioButton` / `AXTabButton` |
| `Slider`、`SpinButton`、`ProgressIndicator` | `AXSlider`、`AXIncrementor`、`AXProgressIndicator` |
| `TextInput` 一类、`SearchInput`、`PasswordInput`、`MultilineTextInput` | `AXTextField`、`AXTextField` / `AXSearchField`、`AXTextField` / `AXSecureTextField`、`AXTextArea` |
| `Link`、`Heading`、`Image`、`Label` | `AXLink`、`AXHeading`、`AXImage`、`AXStaticText` |
| `List`、`ListItem`、`ComboBox` | `AXList`、`AXGroup`、`AXPopUpButton` |
| `Table`、`Row`、`Cell` | `AXTable`、`AXRow`、`AXCell` |
| `Menu`、`MenuItem` | `AXMenu`、`AXMenuItem` |
| `ScrollView`、`Dialog`、其余 | `AXScrollArea`、`AXGroup` / `AXApplicationDialog`、`AXGroup` |

属性：

- **名字**：按钮一类“名字来自内容”的角色（`ax_title_role`）放 `AXTitle`，其余（图片、分组、文本框）放 `AXDescription`。
- **值**：勾选三态是 0 / 1 / 2（菜单项除外，用文字），有数值的（滑块、进度条、步进器）是数字，标题是级别，其余是
  文字；文本框总有值（没有文字时是空串）。密码框的值框架已经是圆点，原文不会出现。
- 悬停提示（`tooltip`）或说明（`description`）放 `AXHelp`；占位文字、链接地址、选中、展开、必填、方向、可用状态照搬。
  排序、树节点展开和层级、表格行列、关系、模态走各自的原生属性；当前项等没有原生属性的状态按界面语言接在名字后面，
  见 [对照表](accessibility.md#平台对照表)。
- `AXIdentifier` 是 `moonbow-<节点编号>`，自动化测试用。
- 动作名按节点支持的动作给：`Click` → `AXPress`，`Increment` / `Decrement` → `AXIncrement` / `AXDecrement`，
  `ShowContextMenu` → `AXShowMenu`，`ScrollIntoView` → `AXScrollToVisible`，关闭（`a11y_on_dismiss`）→ `AXCancel`，
  其余自定义动作是 `NSAccessibilityCustomAction`。AppKit 按“元素的类有没有实现 `accessibilityPerformXxx`”向外部
  报告动作列表，所以这些方法按节点的动作集合加在动态子类上，不能放在公共基类里。

### 动作

AppKit 在处理无障碍请求时同步调用，回调在 `Window::perform_accessibility_action` 里执行，返回值就是 `AXPress` 的成败：

| AppKit | 框架动作 |
|---|---|
| `AXPress` | `Click` |
| 设 `AXFocused` | `Focus` |
| `AXIncrement`、`AXDecrement` | `Increment`、`Decrement` |
| 设 `AXValue`（数字、文字） | `SetValue`（`NumericValue`、`Value`） |
| `AXShowMenu` | `ShowContextMenu` |
| `AXCancel` | `Window::dismiss_accessibility()`（最上层可关闭的弹层） |
| 设 `AXExpanded` | `Expand`、`Collapse` |

文字参数通过 `gpui_mbt_ax_action_text` 取（回调只传数字和编号，不传对象）。

### 焦点和公告

- 键盘焦点变化后下一份更新里的 `TreeUpdate::focus` 变了，原生层向新焦点节点发
  `NSAccessibilityFocusedUIElementChangedNotification`；内容视图的 `accessibilityFocusedUIElement` 回答它。
- 值或名字变化的节点发 `NSAccessibilityValueChangedNotification`、`NSAccessibilityTitleChangedNotification`；
  子节点列表变化发 `NSAccessibilityLayoutChangedNotification`。
- `Window::announce` → `NSAccessibilityAnnouncementRequestedNotification`（`Assertive` 用高优先级），发在窗口上。
- 框架的实时区域（`a11y_live`）靠值变化通知，macOS 不用 `set_announce_live_regions`。

## 4. 菜单栏和托盘

数据模型在 `ui/menu.mbt`，平台无关。

```moonbit
app.bind_keys([KeyBinding::new("cmd-1", inc, context="App")])
app.set_menu_bar([
  MenuItem::app_menu(first=[MenuItem::item("偏好设置…", on_select=open_settings).with_shortcut("cmd-,")]),
  MenuItem::menu("文件", [
    MenuItem::item("加一", action=inc),                                   // 快捷键从 cmd-1 反查
    MenuItem::item("重置", action=reset).with_enabled(_ => count.val != 0),
    MenuItem::separator(),
    MenuItem::item("显示弹层", action=toggle).with_checked(_ => popup.val),
  ]),
  MenuItem::edit_menu(title="编辑"),
  MenuItem::window_menu(title="窗口"),
])
app.set_tray(Tray::new(Text("MB"), title="3", menu=[...], on_click=(click, app) => ...))
```

- **第一个顶层菜单是应用菜单**，macOS 把它的标题换成应用名；`MenuItem::app_menu()` 给出标准的（关于、服务、隐藏、
  隐藏其他、全部显示、退出）。应用名取包里的显示名，没有包时是进程名，`App::set_app_name` 可以改。
- 没调用 `set_menu_bar` 时保持窗口库装的系统默认菜单（关于、服务、隐藏、退出），行为和以前一样。
- **快捷键显示复用按键绑定**：项带 `action` 时按前台窗口焦点路径反查（`Window::binding_for_action`）；`with_shortcut`
  显式指定的优先；按键序列（`cmd-k cmd-s`）不显示。
- **可用状态**：`with_enabled` 优先；项带 `action` 时，前台窗口焦点路径上有人处理这个动作才可用（所以输入框没有焦点
  时“拷贝”是灰的）；其余可用。
- **勾选**：`with_checked`。
- **动态更新**：每轮事件循环取 `App::menu_token`（菜单定义、按键绑定、前台窗口重绘次数），变了才重新解析
  `ResolvedMenuItem`，解析结果的 JSON 变了才交给 AppKit；结构（编号、种类、层次）没变时原地更新标题、
  可用、勾选、快捷键，不重建，所以菜单打开着也不会被换掉。依赖了框架看不到的状态时用 `App::refresh_menus`。
- **选中**：原生层投递 `menu` 事件，`App::activate_menu_item(id, window?)` 把动作分发给前台窗口并调用 `on_select`；
  标准项没有动作也没有 `on_select`（`native`）时交给系统：`hide:`、`hideOtherApplications:`、
  `unhideAllApplications:`、`terminate:`（经应用代理走框架的退出检查和窗口关闭守卫）、`performMiniaturize:`、
  `performZoom:`、`toggleFullScreen:`、`performClose:`、`arrangeInFront:`、`orderFrontStandardAboutPanel:`，服务菜单交给
  `setServicesMenu:`，沿响应链、由系统判断可用。含“最小化”的子菜单登记为窗口菜单，系统往里补窗口列表。
  编辑类标准项（撤销到全选）对应输入框的动作（`input_undo` 等）；没有绑定时 macOS 用 ⌘Z、⇧⌘Z、⌘X、⌘C、⌘V、⌘A。
- **系统快捷键的限制**：只有带 ⌘、⌃、⌥ 的快捷键，或功能键，才设成菜单项的系统快捷键。系统菜单的快捷键比视图先处理，
  单个字符（`=`、`r`）、方向键、回车设成系统快捷键会把输入文字时按的键吞掉，所以这类绑定仍由框架自己的按键分发处理，
  菜单里不显示。设了系统快捷键的项，可用时按键由菜单执行（分发同一个动作），不可用时落到框架的按键分发。
- **托盘**：`NSStatusItem`。只有 `menu`、没有 `on_click`：点击弹出菜单（交给系统）。有 `on_click`：左键调用它，
  右键（或 ⌃ 左键）弹出菜单，没有菜单时右键也调用它。图标 `Image`（PNG，`template` 为真时只取 alpha 通道随菜单栏深浅
  着色，高度缩放到 18 点）、`Symbol`（SF Symbols 名，系统没有时显示名字）、`Text`；`title` 显示在图标旁；`tooltip` 是悬停提示。
  托盘菜单的解析和同步与菜单栏相同，选中投递 `tray_menu`，点击投递 `tray_click`。
- `App::tray` 变了（图标或文字）才重新设置，PNG 数据单独交给原生层（不放进 JSON）。

## 5. 给 Windows/Linux 的菜单与托盘接口

（已经按这一节实现，见 `docs/host-windows-linux.md` 第 5 节；下面的“建议的实现”是当时的设计，和最终实现的差别在那一篇里。）

宿主要做的事全在 `ui` 里，不依赖 macOS 的任何东西。流程和 `platform/macos_host.mbt` 的 `sync_menus`、
`poll_host_events` 一一对应。

### 数据

| 接口 | 作用 |
|---|---|
| `App::menu_bar() -> Array[MenuItem]?` | 应用设置的菜单栏；`None` 时宿主不画自己的菜单 |
| `App::resolve_menu_bar() -> Array[ResolvedMenuItem]` | 解析：标题、快捷键、可用、勾选都算好了 |
| `App::resolve_tray() -> ResolvedTray?` | 托盘；`None` 时移除托盘图标 |
| `App::menu_token() -> MenuToken` | 解析结果可能变化的标记（`Eq`）；每轮事件循环取一次，不变就跳过解析和同步 |
| `App::app_name()` | “关于 X”“隐藏 X”“退出 X” 里的 X，宿主启动时 `set_app_name` |

`ResolvedMenuItem { id, kind, label, shortcut, enabled, checked, standard, native, children }`，派生了 `Eq`：解析结果
和上次相等就不需要同步。`kind` 是 `Normal`（可点）、`Separator`、`Submenu`（`children` 是内容）。顶层菜单都是 `Submenu`。

### 回调

| 用户操作 | 调用（主线程） |
|---|---|
| 选中菜单栏里的项 | `App::activate_menu_item(id, window?)`：把动作分发给 `window`（不给时用前台窗口）再调用 `on_select`，返回有没有执行 |
| 选中托盘菜单里的项 | `App::activate_tray_item(id)` |
| 点击托盘图标 | `App::tray_clicked(Left | Right)`，返回应用有没有登记 `on_click` |

`id` 就是 `ResolvedMenuItem::id`；应用没有 `with_id` 时是位置路径（`menu/0/2`，托盘是 `tray/1`），结构不变时不变。
重复的 `with_id` 只认第一个。回调要在事件循环里调用，不要在原生菜单的回调里直接执行（macOS 先排队再在
`about_to_wait` 里取）。

### 标准项（`StandardMenuItem`）

| 项 | `native` 为真时 | Windows、Linux |
|---|---|---|
| `Quit` | 退出 | `App::request_quit()`（走各窗口的关闭守卫） |
| `CloseWindow` | 关闭前台窗口 | `window.request_close()` |
| `Minimize`、`Zoom`、`Fullscreen` | 窗口操作 | 用 `WindowChrome` 的同名操作，或窗口系统的接口；没有时不显示 |
| `About` | 系统的关于面板 | 没有统一的面板：应用给了 `on_select` 才显示，`native` 的不显示 |
| `Services`、`Hide`、`HideOthers`、`ShowAll`、`BringAllToFront` | macOS 独有 | 不显示 |
| `Undo`、`Redo`、`Cut`、`Copy`、`Paste`、`SelectAll` | （总是 `native = false`） | 动作是 `input_undo` 等，走 `activate_menu_item`；没有按键绑定时快捷键用平台习惯（Ctrl+Z、Ctrl+Shift+Z、Ctrl+X、Ctrl+C、Ctrl+V、Ctrl+A） |

`native` 的意思：标准项没有动作也没有 `on_select`，由宿主按系统习惯处理；`native` 为假的标准项（编辑类、或应用给了
动作或回调的）一律走 `activate_menu_item`。标题已经按语言填好（`StandardMenuItem::default_label`，内置 en、zh、zh-Hant）。

### 快捷键

`ResolvedMenuItem::shortcut` 是 `Keystroke`（`modifiers.platform` 在 macOS 是 ⌘；Windows、Linux 上按键绑定写的是
`ctrl`、`alt`，`platform` 是 Win/Super 键）。Windows 的菜单快捷键文字（`Ctrl+Shift+S`）只是显示，实际按键由框架的按键分发
处理，宿主不用再设系统加速键，也就没有 macOS 那样“系统先吞键”的问题。

### 托盘

| 平台 | 建议的实现 |
|---|---|
| Windows | `Shell_NotifyIcon`，图标 `NIM_ADD` / `NIM_MODIFY`；左键 → `tray_clicked(Left)`，右键 → 有 `menu` 弹 `TrackPopupMenu`，没有则 `tray_clicked(Right)`；`TrayIcon::Image` 的 PNG 转 `HICON`，`Text` 画成图标或只用 tooltip |
| Linux | StatusNotifierItem（D-Bus，`org.kde.StatusNotifierItem`，菜单用 `com.canonical.dbusmenu`）或 libappindicator；没有托盘的桌面环境不显示 |

点击行为统一：只有 `menu` 没有 `on_click` 时点击弹菜单；有 `on_click` 时左键回调、右键弹菜单。`TrayIcon::Symbol`
是 macOS 的 SF Symbols 名，其它平台退回到 `Text` 或没有图标的文字。

### 线程

和框架其它接口一样只能在 UI 线程调用。原生菜单、托盘的回调不在 UI 线程时，把操作排回 UI 线程再调用上面的函数。

## 6. 系统通知

两条路径，启动时选一条：

| 条件 | 实现 | 显示 | 点击 |
|---|---|---|---|
| 进程从 `.app` 里启动（有 `CFBundleIdentifier`） | `UNUserNotificationCenter` | 应用自己的名字和图标下 | 回到应用，调用 `Notification::on_click` 和 `App::on_notification_click` |
| 裸可执行文件（`moon run` 直接运行） | `osascript display notification`（原来的实现） | “脚本编辑器”名下 | 打开脚本编辑器，应用收不到 |

```moonbit
app.post_notification(Notification::new("新消息", "点击查看", id="msg-7", on_click=app => ...))
app.on_notification_click((id, app) => ...)     // 应用被点击通知启动时，发通知时的回调已经没有了，按编号处理
```

- 第一次发通知时系统询问授权；被拒绝或系统不允许时在日志里说明，通知丢弃（不再回退到 osascript，以免绕过用户的决定）。
- 应用在前台时系统默认不显示通知；宿主的代理让应用主动发的通知照样显示。
- 通知中心的回调不在主线程，点击事件走宿主事件队列（加锁）再回到主线程。
- 代理在窗口创建之前装上，所以应用被点击通知启动时，响应在启动过程中就能交付。
- `App::show_notification(title, body)` 仍然可用：在 `.app` 里走通知中心（没有点击回调），否则走 osascript。

### 做成 .app

`mb build` 直接产出 `.app`，名字、图标、签名和公证见[发布桌面应用](desktop-release.md)。用 `moon build` 编译的可执行文件
可以自己用 `scripts/app/macos.sh` 包成 `.app` 并做 ad-hoc 签名（`codesign -s -`，不需要开发者账号，本机运行和通知足够）：

```
sh scripts/app/macos.sh <构建出的可执行文件> build/MyApp.app --id com.example.myapp --name MyApp
```

要分发给别人需要用 Developer ID 重新签名并公证。`.app` 里的可执行文件和平时一样直接运行，也可以用 `open -g MyApp.app`
在后台打开。

## 7. 系统语言和“显示滚动条”

- 启动时、窗口回到前台时、`NSCurrentLocaleDidChangeNotification` 时调用
  `app.set_system_locale_tags(NSLocale.preferredLanguages)`；kit 文案和布局方向随之变化。
- “显示滚动条”：`NSScroller.preferredScrollerStyle`：旧式（设置里选“总是”，或者接了鼠标且选“自动”）→
  `ScrollbarVisibility::Always`，叠加式 → `WhenScrolling`；启动时读一次，`NSPreferredScrollerStyleDidChangeNotification`
  时更新。
- 模拟语言变化（不碰系统设置）：`defaults write <进程名> AppleLanguages -array en-US` 写进应用自己的偏好域，
  `NSLocale.preferredLanguages` 随即变化，再发一次 `NSCurrentLocaleDidChangeNotification`（应用域的改动系统不会自己发）。
  测完 `defaults delete <进程名> AppleLanguages`。
- 文字大小：macOS 没有对应的系统设置，`App::text_scale` 保持 1，应用可以自己调 `App::set_text_scale`。
- 渲染出错后恢复和 [Windows、Linux](host-windows-linux.md) 相同：不关窗口，释放渲染器后按立即、250 毫秒、1 秒、之后每 4 秒一次重建。

## 8. 原生视图（NSView）

协议见 `docs/touch-and-platform-views.md` 第 3 节。macOS 的实现：

- 每个窗口的内容视图上加一个透明的容器 `MBViewHost`（翻转坐标，左上角为原点，与窗口逻辑坐标一致，所以不用像
  AppKit 默认那样翻 `y`），原生视图是它的子视图，叠在 Metal 画布上面。
- 每帧画完、提交画面之前：`Window::take_platform_view_sync()` → JSON → `gpui_mbt_views_sync`，按销毁、创建、
  更新参数、更新布局的顺序应用，在关闭隐式动画的 `CATransaction` 里。Metal 画面由系统合成器异步上屏，视图的位置和画面
  可能差一帧（滚动时能看出细微的拖尾）。
- **挖空**：`layer.mask` 是 `CAShapeLayer`，路径是 `clip`（带圆角时是 4 个半径各自不同的圆角矩形）加上各 `covers`，用 even-odd
  填充;`covers` 先和 `clip` 求交,再拆成互不重叠的矩形(重叠的矩形在 even-odd 下会把重叠处又填上);视图不是翻转视图
  (`isFlipped` 为假)时把路径上下翻过来。不需要蒙版(没有圆角、没有盖住的内容、可见区域就是整个视图)时去掉蒙版。
- **触摸转交**：容器的 `hitTest:` 同步调用 `Window::platform_view_at`，返回编号才把事件交给原生视图，否则返回 `nil`，
  事件落到下面的 Moonbow 画布；弹层、菜单盖在视图上面的地方、被挖空的地方、`interactive = false` 的视图都是这样。
- 不透明度是 `alphaValue`，`visible = false` 或可见区域为 0 时隐藏，层叠顺序按 `z` 排。
- 视图创建成功、失败通过宿主事件 `view_event` 回到框架的 `on_event`（`Created`、`Failed(原因)`）。

### 注册原生视图的工厂

原生视图的类型（`kind`）由应用的原生代码注册：

```c
typedef NSView *(*gpui_view_create_fn)(const char *id, const char *params_json, const char *channel);
typedef void (*gpui_view_params_fn)(NSView *view, const char *params_json);
void gpui_mbt_view_register_factory(const char *kind, gpui_view_create_fn create, gpui_view_params_fn update);
```

`create` 返回新建的视图（不用自己 retain，容器会持有；失败返回 `NULL`，框架收到 `Failed`），`update` 在 `params` 变化时调用
（可以是 `NULL`）。要从 MoonBit 显式调用注册函数：原生桩代码打进静态库，没有被引用的目标文件不会被链接，
`__attribute__((constructor))` 不会执行。链接参数（`-framework WebKit`）在 `build.js` 里按包名登记。

`examples/macos_host/webview.c` 是 WKWebView 的工厂：`params` 是 `{ "html": … }` 或 `{ "url": … }`，参数没变不重新加载。

## 9. 触控板捏合和旋转

窗口库把 `NSEvent` 的 magnify、rotate 转成 `PinchGesture`、`RotationGesture` 事件（增量和阶段，没有位置），不需要
改窗口库。宿主用鼠标指针所在的位置当手势中心，交给 `ui` 的 `TrackpadGestures`：

- 捏合：增量是 `NSEvent.magnification`（0.1 是放大 10%），连乘成累计缩放比；
- 旋转：`NSEvent.rotation` 是逆时针为正的角度，取反换成弧度（框架顺时针为正）；
- 从内到外第一个登记了同类处理器的元素接受，之后整个手势交给它；捏合和旋转可以同时进行；
- 手势进行中重绘使元素消失，后面的更新被丢弃。

触控板的手势没有触点，不走 `Window::dispatch_pointer`，也就没有多指手势的触点阈值：第一个事件就开始，缩放从 1、旋转从 0 起算。

## 10. 验证方法和限制

### 怎么验证

- **读屏**：Accessibility Inspector（Xcode > Open Developer Tool）或 `orca computer get-app-state` 能看到计数器的
  “加一 +” 按钮，`AXPress` 之后计数变化。
- **菜单栏**：`AXMenuBar` 里有应用菜单、文件、编辑、视图、窗口；“重置”在计数为 0 时是 `DISABLED`，输入框没有焦点时编辑菜单整
  组是灰的。
- **进程内检查**（屏幕锁定、没有图形会话时的替代办法）：把一个动态库用 `DYLD_INSERT_LIBRARIES` 注入进程，在里面直接
  调内容视图的 `accessibilityChildren`、对元素 `accessibilityPerformPress`、读窗口和红绿灯的 frame、对容器 `hitTest:`。
- **焦点事件**:`on_focus`、`on_blur` 只在窗口处于前台时投递。后台验证时要在测试进程里让窗口的 `isKeyWindow` 返回真,
  再补发 `windowDidBecomeKey:`(窗口库按 `isKeyWindow` 取状态,只补发回调不够)。
- **通知授权状态**:授权框弹出后还没有人点时,`getNotificationSettings` 的 `authorizationStatus` 读到的是 1(和“已拒绝”
  一样),不能据此判定被拒绝,要继续等。

### 验收记录(2026-12-22,macOS 27)

方式一栏:“真实事件”指用 `orca computer` 在后台把鼠标、键盘、滚轮事件送进测试应用;“真实窗口”指经系统辅助功能接口
或按窗口截图观察;“进程内”指向自己启动的测试进程注入动态库,在里面调 AppKit 接口或合成事件(屏幕锁定时做的部分)。
全程没有移动指针、没有抢前台。截图在 `images/host-macos/`。

| 项 | 结果 | 方式 |
|---|---|---|
| 读屏:按钮名称、press 后计数变化 | 通过:“加一 +”,动作 `AXPress`,计数 0 → 1 | 真实窗口(System Events 经 AX 接口) |
| 外部看到的动作列表(按钮只有 press,静态文字没有动作) | 通过 | 真实窗口(`orca computer`) |
| 菜单栏出现、快捷键、启用状态 | 通过 | 真实窗口(AX) |
| 托盘菜单:弹出、快捷键与置灰项、选中“加一”“显示弹层” | 通过,计数和托盘标题随之变化 | 菜单真实弹出并按窗口号截图 `tray-menu.png`;弹出和选中由注入的测试库触发 |
| 托盘:左键回调 | 通过 | 进程内 |
| 编辑菜单:全选、拷贝、粘贴、撤销与启用状态;剪贴板读文字、文件、图片 | 通过,测后还原了用户剪贴板 | 进程内 |
| 系统语言变化后 kit 文案切换 | 通过 | 进程内(`defaults` 写应用域,补发通知) |
| 自绘标题栏:红绿灯位置 | 左边 13、34 高标题栏里垂直居中(窗口在后台,所以红绿灯是灰的) | 截图 `light.png`、`dark.png` |
| 自绘标题栏:里面的按钮能点 | 通过(修复前点不到,见第 2 节) | 真实事件 |
| 自绘标题栏:双击缩放、还原 | 通过:900×620 → 1710×1020 → 900×620 | 真实事件 |
| 自绘标题栏:拖动 | 空白处拖动会调到 `performWindowDragWithEvent:`,内容区拖动不会;窗口是否跟着指针走**未验证**(要移动真实指针) | 真实事件,系统拖动接口换成只记日志 |
| 自绘标题栏:全屏时收回红绿灯留位 | **未在真实窗口验证**(进全屏会切换用户的桌面空间) | `kit` 单元测试覆盖排布 |
| 自绘标题栏:浅色、深色 | 通过,标题栏和控件随主题变 | 截图 `light.png`、`dark.png` |
| WKWebView 显示、圆角 | 通过,上下方向正确 | 截图 `light.png`、`dark.png` |
| WKWebView 弹层打开、关闭、页面滚动 | 通过:只挖出卡片本身,网页圆角保留(修复前蒙版上下翻反,卡片被网页盖住) | 截图 `popup-open.png`、`popup-closed.png`、`popup-scrolled.png` |
| WKWebView 点击不穿透 | 通过:点卡片后网页计数仍为 0,点网页按钮变为 1 | 真实事件 |
| 不翻转的原生视图(AppKit 默认)上的挖空位置 | 通过 | 真实窗口(临时示例,验后删除) |
| 通知:`.app` 真实发送、横幅显示在应用名下(后台、前台) | **未验证,等待用户授权**:应用“Moonbow 通知验收”的授权框已弹出(22:57),还没有人点 | 授权框截图 `notification-prompt.png`;应用内读授权状态 |
| 通知点击回调;应用退出后点通知启动应用 | **未验证,等待用户授权**;回调只模拟过原生层投递的事件 | 进程内 |
| 回归:计数器(点击、按键),待办(输入、回车、添加按钮、勾选、删除) | 通过 | 真实事件;`counter.png`、`todo.png` |
| 回归:文件拖入 | 通过(假的 `NSDraggingInfo`,不是从访达拖) | 进程内 |
| 焦点:点按钮时原输入框先失焦、后执行点击;聚焦滚动容器里的输入框会滚到可见,滚轮滚开不弹回 | 通过 | 真实事件;窗口的前台状态在进程内模拟 |
| 停靠面板:切标签、收起、展开 | 通过 | 真实事件 |
| 组件画廊(`examples/kit_window`)导航页、图表页 | 通过 | 真实事件切页;`gallery-navigation.png`、`gallery-charts.png` |
| 中文输入法组字 | **未验证**:组字要占用用户的键盘,没做 | — |
| 触控板捏合、旋转 | **未验证**:只有单元测试,没有真实手势 | — |

### 限制

- 屏幕锁定时系统只对任何应用的窗口返回应用级的辅助功能元素,窗口里面的树只能在进程内读。
- 从 `/tmp` 里启动的 `.app` 申请通知授权直接失败(`UNErrorDomain` 1,系统日志里是客户端身份校验不通过);换到普通目录、
  换一个 bundle id 之后授权框才弹出来。放在 `/tmp` 里的 `.app` 也打不开自己声明的链接。
- 红绿灯的位置依赖系统标题栏的视图结构（`NSTitlebarContainerView` 下的 `NSTitlebarView`），系统换了实现时放弃调整。
- `AXValue` 设值只支持文字和数字；文本框的 `AXSelectedTextRange`、逐字符的位置没有（框架的文本节点只有整段文字）。
- 原生视图的位置和 Metal 画面可能差一帧。
- 原生视图的圆角只裁画面：框架的命中区是矩形，圆角外那几个像素的点击仍交给原生视图。
- `covers` 是矩形:盖在原生视图上的圆角卡片,圆角外的几个像素露出的是画布底色,不是原生视图。
