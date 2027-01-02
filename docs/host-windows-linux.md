# Windows、Linux 桌面宿主

`platform` 包在 Windows、Linux 上的实现：SDL3 负责窗口和输入事件，D3D11（Windows）、wgpu（Linux）负责画面，
这里再把系统的读屏、菜单栏、托盘、通知、语言、滚动条设置、自绘标题栏、原生视图、触控板手势接到框架上。
数据模型和 macOS 共用（`ui/menu.mbt`、`ui/desktop_shell.mbt`、`ui/window_chrome.mbt`、`ui/trackpad.mbt`），
各平台只做翻译。macOS 的实现见 `docs/host-macos.md`。

示例：`examples/desktop_host`（读屏、菜单栏、托盘、通知、自绘标题栏、原生视图、触控板、系统语言都用了一遍；macOS
上同样能运行）。

```
moon run examples/desktop_host --target native                       # 系统标题栏
moon run examples/desktop_host --target native -- --custom-titlebar  # 自绘标题栏
```

目录：

1. 文件和事件循环
2. 构建和运行环境
3. 窗口外壳和自绘标题栏
4. 读屏
5. 菜单栏和托盘
6. 系统通知
7. 系统语言、减少动态效果、滚动条设置
8. 触控板捏合
9. 原生视图
10. 验证情况和限制

---

## 1. 文件和事件循环

| 文件 | 内容 |
|---|---|
| `platform/sdl.mbt` | SDL 窗口、事件分发、事件循环（`run_sdl`）、画面提交 |
| `platform/sdl_host.mbt` | 外部函数声明、宿主事件轮询、菜单和托盘同步、通知、读屏树翻译、原生视图同步、`WindowChrome` 接线；纯函数有单元测试（`sdl_host_wbtest.mbt`） |
| `platform/sdl_windows.mbt`、`platform/sdl_windows.h.inc` | 显示器、窗口位置和状态、窗口种类、弹层窗口，见 `docs/windows.md` |
| `platform/native.c` | SDL 窗口创建、事件翻译（编号见 `sdl.mbt` 的 `DesktopInput::dispatch`）；末尾包含下面的各个 `.h.inc` |
| `platform/sdl_host.h.inc` | 两个平台共用：宿主事件队列、JSON 解析、读屏节点表、自绘窗口的缩放边、窗口操作 |
| `platform/windows.h.inc`、`platform/windows_host.h.inc`、`platform/windows_uia.h.inc` | Windows：剪贴板和减少动态效果；窗口消息、HMENU 菜单栏、`Shell_NotifyIcon` 托盘和通知、原生视图（子 HWND）；UI Automation 提供者 |
| `platform/linux.h.inc`、`platform/linux_host.h.inc`、`platform/linux_dbus.h.inc`、`platform/linux_tray.h.inc`、`platform/linux_atspi.h.inc` | Linux：剪贴板、GSettings 设置；窗口拖动、窗口和线程管理；D-Bus 接入；通知、托盘（StatusNotifierItem + dbusmenu）、系统设置信号；读屏（AT-SPI2） |
| `platform/desktop_io.mbt`、`platform/desktop_io.h.inc`、`platform/windows_io.h.inc`、`platform/linux_io.h.inc`、`platform/linux_x11_drag.h.inc`、`platform/linux_wayland_io.h.inc` | 多格式剪贴板、文件对话框、拖到别的应用、键盘布局，见 `docs/clipboard-and-files.md` |
| `platform/links.mbt`、`platform/links.h.inc` | 用链接打开应用、交给正在运行的进程（Windows 用 `WM_COPYDATA`，Linux 用 Unix 套接字）、应用级生命周期，用法见[链接](links.md)和[生命周期](lifecycle.md) |
| `platform/windows_plugins.c`、`platform/windows_plugins.h.inc`、`platform/windows_plugins.mbt` | Windows 插件宿主：C ABI（`include/moonbow/plugin.h`）、工作线程池、取消与迟到丢弃、主线程交付队列；`run_sdl` 在第一帧前初始化，每轮事件循环在 `poll_host_events` 后调用 `windows_plugins_poll` 把回复交给 `@channel.deliver`。没有 Windows 插件时不启用，`@channel` 返回 `unavailable`。见[插件](plugins.md#54-windows) |
| `ui/window_chrome.mbt` | `WindowChrome`：自绘标题栏要的系统窗口操作（`kit` 的 `TitleBar` 和平台层读写同一份，`platform` 不依赖 `kit`） |

**系统回调里不执行 MoonBit 代码**：菜单选中、托盘点击、通知点击、读屏动作、系统设置变化都往原生层的事件队列里投递
一条 `kind\npayload`（可以在任意线程：UI Automation、D-Bus 线程、窗口消息），随后唤醒主线程的事件循环。每轮事件
循环里 MoonBit 一次取完：

```
run_sdl 每一轮:
  事件分发（鼠标、键盘、输入法、拖放、触控板、焦点……）
  app.poll_background
  poll_host_events   menu / tray_menu / tray_click / notification / locale / reduce_motion / scrollers / ax_action / view_event / open_link
  windows_plugins_poll  Windows 插件宿主完成的回复/事件，在主线程下一轮交给 @channel.deliver（非嵌套循环）
  run_deferred       窗口外壳的最小化、最大化、拖动（见 3）
  sync_lifecycle     由各窗口的焦点和最小化算出应用的状态
  sync_menus         菜单栏、托盘有变化才交给原生层
  每个窗口：sync_accessibility（辅助技术在用才订阅语义树）、draw（画完同步原生视图）
```

读屏动作和原生视图的命中测试不在 UI 线程：动作排回主线程再执行（`ax_action` 事件），不能同步回答“有没有元素处理”，
所以 UIA 的 `Invoke` 等返回成功（节点不存在或不支持这个动作时返回错误）；原生视图的命中测试（`WM_NCHITTEST`）在 UI 线程里，
用 `FuncRef` 闭包同步调回 MoonBit，和 macOS 一样。

## 2. 构建和运行环境

在 README 的环境要求之上：

- **SDL3 ≥ 3.4**：托盘图标的 PNG 解码（`SDL_LoadSurface_IO`）和触控板捏合事件（`SDL_EVENT_PINCH_*`）要 3.4 的接口；
  低于 3.4 时这两项编译为空（托盘用文字图标，没有捏合），弹层也不能超出窗口。
- **Windows**：除 README 里的以外，链接 `uiautomationcore.lib`、`oleaut32.lib`、`advapi32.lib`（`build.js` 已加），都是系统库，
  不需要额外安装。
- **Linux**：不增加编译依赖。D-Bus 在运行时加载 `libdbus-1.so.3`（和 libcurl 的做法一样），没有 D-Bus 的环境里通知退回
  `notify-send`，托盘、读屏不可用；读设置用的 `libgio-2.0.so.0` 也是运行时加载。桌面里要有对应的服务：
  通知服务（GNOME Shell、dunst、mako……）、StatusNotifierWatcher（KDE、GNOME 要装 AppIndicator 扩展、Xfce/Cinnamon 自带）、
  无障碍总线（`at-spi2-core`，桌面一般已装）。

## 3. 窗口外壳和自绘标题栏

```moonbit
@platform.WindowOptions::new(title="…", titlebar=Custom)    // 第一个窗口
app.open_window(init, titlebar=Custom)                       // 之后的窗口
```

`Custom`：无边框的可缩放窗口。窗口四周 6 像素是缩放边（`SDL_SetWindowHitTest` 的 `RESIZE_*`，Windows 上 SDL 还保留系统
窗口阴影），最大化和全屏时没有。`kit` 的 `TitleBar` 画在顶端（34 高），在终点边画最小化、最大化、关闭。

`WindowChrome` 的实现：

| 字段 | Windows | Linux X11 | Linux Wayland |
|---|---|---|---|
| `start_move` | `ReleaseCapture` + `SendMessage(WM_NCLBUTTONDOWN, HTCAPTION)`（系统的移动循环，有贴边和分屏）；左键已松开时什么也不做 | 给根窗口发 `_NET_WM_MOVERESIZE`（`XUngrabPointer` 之后；左键已松开时什么也不做），Xlib 运行时加载 | 不经过它：SDL 的命中测试在 `Div::window_drag_area`（`TitleBar` 已加上）上返回“可拖动”，按下时由 SDL 发起 `xdg_toplevel.move` |
| `minimize` | `SDL_MinimizeWindow` | 同左 | 同左 |
| `toggle_maximize`、`double_click` | `SDL_MaximizeWindow` / `SDL_RestoreWindow` | 同左 | 同左 |
| `is_maximized`、`is_fullscreen` | SDL 的窗口标志 | 同左 | 同左 |
| `can_minimize`、`can_maximize` | `true` | `true`（平铺式窗口管理器可能忽略） | `true` |
| `close` | 保持默认（`Window::request_close`） | 同左 | 同左 |

最小化、最大化和拖动推迟到本轮事件循环结束（`SdlDesktop::run_later`）：Windows 的移动循环会一直阻塞到松开鼠标，
不能在更新实体的回调里同步进入。

标准项 `Minimize`、`Zoom`（用上面的操作）、`Fullscreen`（`SDL_SetWindowFullscreen`）、`CloseWindow`、`Quit` 在菜单里按桌面习惯处理，
`About`、`Services`、`Hide`、`HideOthers`、`ShowAll`、`BringAllToFront` 没有桌面对应物：不显示（`About` 给了 `on_select` 的保留）。

## 4. 读屏

默认不生成语义树。辅助技术访问时才订阅 `Window::observe_accessibility`，不用了取消订阅、释放整棵树（和 macOS 一致）。
两个平台共用 `sdl_host.mbt` 里的树翻译（`desktop_ax_update_json`：角色名、名字、值、各项状态和属性、动作、边界、子节点），
C 一侧把它合并进每个窗口一份的节点表（`ax_lock` 保护），UIA 和 AT-SPI 前端都在这张表上回答查询。没有原生属性的状态用
`internal/a11y` 的状态词表达，按窗口语言翻译；语言变了重新订阅，重发整棵树。

### 为什么没有用 accesskit-c

评估过 [AccessKit 的 C 绑定](https://github.com/AccessKit/accesskit-c)（0.24.0，有 SDL 示例，发布包带 Windows、Linux 的预编译库）：
可用，但是用 Rust 构建的库，要么应用的开发者多装 Rust 工具链，要么发布 `accesskit.dll`、`libaccesskit.so` 让应用带上（Linux 发行版没有这个包）；
语义树还要从 MoonBit 的 `Node` 再翻译成它的上百个 setter。本框架已经要为 macOS 翻译一遍节点属性，直接翻译成 UIA、AT-SPI 的
成本相当，所以两个平台都直接实现，不引入二进制依赖。

### 什么时候订阅

| 平台 | 条件 |
|---|---|
| Windows | 窗口收到 `WM_GETOBJECT`（`UiaRootObjectId`），或客户端调用任何一个提供者方法：之后一分钟内算“在用”；`UiaClientsAreListening()` 为真时一直算 |
| Linux | 会话总线上 `org.a11y.Status` 的 `IsEnabled` 或 `ScreenReaderEnabled` 为真（GNOME 设置里的“屏幕阅读器”、Orca 启动时会设）：连无障碍总线并注册应用；变为假时断开 |

Windows 上没有客户端监听事件、又一分钟没有任何查询时树会释放。树还没到时（第一次订阅，或释放之后），读屏线程上的查询先让主线程
重新订阅，等这一帧把树交过来再回答（最多两秒），节点编号不变，旧元素引用照常可用。落在界面线程上的调用不等（树要靠它画）；
界面线程停在系统的模态循环里（打开原生菜单、拖动窗口）时画不了帧，等满两秒后按元素不可用回答。

两个平台上窗口最小化时，只要读屏订阅着，仍按最小化前的视口生成语义树（不呈现画面）。

### Windows（UI Automation）

`windows_uia.h.inc`：每个节点一个轻量 COM 对象（只记窗口编号和节点编号，每次调用到节点表里查，节点没了返回
`UIA_E_ELEMENTNOTAVAILABLE`），实现 `IRawElementProviderSimple`、`Fragment`、`FragmentRoot`，和各模式：

| UIA 模式 | 条件 | 动作 |
|---|---|---|
| `Invoke` | 能点击，且不是勾选、展开、单选、标签页、列表项 | `Click` |
| `Toggle` | 有勾选状态 | `Click` |
| `Value` | 文本框、有值的组合框 | `SetValue`（文字） |
| `RangeValue` | 滑块、进度条、步进器、滚动条，以及其它带数值又能增减的控件 | `SetValue`（数值），没有设值时按方向 `Increment`、`Decrement` |
| `ExpandCollapse` | 有展开状态或展开、收起动作 | `Expand`、`Collapse` |
| `SelectionItem` | 单选、标签页、列表项、树项、有选中状态的 | `Click` |
| `ScrollItem` | 支持滚入视野 | `ScrollIntoView` |
| `Selection` | 多选容器，或里面有可选项的列表、树、表格、标签栏 | 返回选中项 |
| `Grid`、`Table` | 表格 | 按行列取单元格、行头、列头 |
| `GridItem`、`TableItem` | 带行列号的单元格 | 行列号、跨度、所属表格和表头 |
| `Window` | 对话框、警示对话框 | `Close`（走 `Dismiss` 动作） |

控件类型：按钮 → Button，勾选 → CheckBox，开关 → Button + Toggle，单选 → RadioButton，滑块 → Slider，进度 → ProgressBar，
步进器 → Spinner，文本框 → Edit，链接 → Hyperlink，标题、文字 → Text，图片 → Image，列表 → List / ListItem，组合框 → ComboBox，
菜单 → Menu / MenuBar / MenuItem，表格 → DataGrid / DataItem，树 → Tree / TreeItem，标签页 → Tab / TabItem，滚动区 → Pane，
工具栏、提示、对话框（Window）、状态栏，其余 → Group。属性：名字、自动化编号（`moonbow-<节点编号>`）、类名和框架名（`Moonbow`）、
是否启用、可聚焦、有焦点、密码、必填、方向、帮助文字、完整说明、是否在屏幕外（框架隐藏的节点）。边界是屏幕像素（窗口客户区原点
加逻辑坐标除以缩放）。

事件（只在有客户端监听时发）：焦点变化（`UIA_AutomationFocusChangedEventId`）、名字、值、勾选、展开、选中、启用、`ItemStatus`、
`AriaProperties`、`IsDataValidForForm`、位置、级别、完整说明的属性变化、子节点变化（`ChildrenInvalidated`）、公告
（`UiaRaiseNotificationEvent`，Windows 10 1709 起，用 `GetProcAddress` 取，旧系统上什么也不做）。

### Linux（AT-SPI2）

`linux_atspi.h.inc`：连无障碍总线（`org.a11y.Bus.GetAddress`），用 `org.a11y.atspi.Socket.Embed` 注册到 AT-SPI 注册表；
对象路径 `/org/a11y/atspi/accessible/root`（应用）、`/org/a11y/atspi/accessible/n<窗口>_<节点>`（窗口节点编号恒为 0，角色 Frame）。
实现的接口：`Accessible`（名字、说明、父子、角色、状态、属性、接口列表）、`Component`（坐标按屏幕、窗口、父三种）、
`Action`（`click`、`expand`、`collapse`、`menu`、`dismiss`、`increment`、`decrement`）、`Value`（数值范围，`CurrentValue` 可写）、
`Text`（读文字）、`EditableText`（`SetTextContents`）、`Selection`、`Table`、`TableCell`、`Application`。

角色：按钮 → Button（push button），勾选 → Check Box，开关 → Toggle Button，单选 → Radio Button，文本框 → Entry，多行 → Text，
密码 → Password Text，链接 → Link，标题 → Heading，图片 → Image，标签 → Label，列表 → List / List Item，组合框 → Combo Box，
菜单 → Menu / Menu Bar / Menu Item，表格 → Table / Table Row / Table Cell，树 → Tree / Tree Item，标签页 → Page Tab List / Page Tab，
滚动区 → Scroll Pane，滚动条、分割条、工具栏、提示、对话框、提醒、状态栏，其余 → Panel。状态：启用、可见、显示、可聚焦、有焦点、可勾选、
已勾选、不确定、可选择、已选中、多选、可展开、已展开、已收起、必填、无效输入、有弹出、只读、可编辑、单行、多行、方向、模态、忙。

事件（`org.a11y.atspi.Event.Object`、`Event.Window`）：焦点（`StateChanged:focused`）、勾选、不确定、展开、选中、启用、忙、
无效输入、名字（`PropertyChange:accessible-name`）、数值（`accessible-value`）、对象属性（`AttributesChanged`）、子节点增删
（`ChildrenChanged`）、窗口创建、激活、公告（`Announcement`）。

### 状态和属性对照

| 语义 | UIA | AT-SPI |
|---|---|---|
| 当前项（`aria_current`） | `AriaProperties` `current=page` 等；`ItemStatus` 本地化文字 | 对象属性 `current` |
| 排序方向 | `AriaProperties` `sort=`；`ItemStatus` | 对象属性 `sort` |
| 弹出类型（`has_popup`） | `AriaProperties` `haspopup=`；`ItemStatus` | 状态 `HAS_POPUP`、对象属性 `haspopup` |
| 忙 | `AriaProperties` `busy=true`；`ItemStatus` | 状态 `BUSY` |
| 应用给的状态描述 | `ItemStatus` | 对象属性 `valuetext`；不带数值的控件再接到 `Description` 后面 |
| 展开、收起 | `ExpandCollapse` | 状态 `EXPANDABLE`、`EXPANDED` / `COLLAPSED` |
| 勾选混合态 | `Toggle` 的 `Indeterminate` | 状态 `INDETERMINATE` |
| 级别 | 标题用 `HeadingLevel`，其它用 `Level` | 对象属性 `level` |
| 组内位置和总数 | `PositionInSet`、`SizeOfSet` | 对象属性 `posinset`、`setsize` |
| 无效输入 | `IsDataValidForForm=false`、`AriaProperties` `invalid=` | 状态 `INVALID_ENTRY`、对象属性 `invalid` |
| 说明、错误文字 | `FullDescription`、`DescribedBy` | `Description`、关系 `DESCRIBED_BY` / `ERROR_MESSAGE` |
| 必填 | `IsRequiredForForm` | 状态 `REQUIRED` |
| 选中、多选 | `SelectionItem`、`Selection.CanSelectMultiple` | 状态 `SELECTABLE`、`SELECTED`、`MULTISELECTABLE`，`Selection` 接口 |
| 表格行列 | `Grid`、`Table`、`GridItem`、`TableItem` | `Table`、`TableCell` 接口，对象属性 `rowcount`、`colcount`、`rowindex`、`colindex`（从 1 数起） |
| 标签（`labelled_by`） | 没有自己的名字时从被引用节点的文字拼出 `Name`；`LabeledBy` | `Name`；关系 `LABELLED_BY`、`LABEL_FOR` |
| 控制（`controls`） | `ControllerFor` | 关系 `CONTROLLER_FOR` |
| 模态对话框 | `Window.IsModal`、`IsDialog` | 状态 `MODAL` |

平台缺的部分：UIA 没有当前项、排序、弹出类型、忙的原生属性，读屏是否念 `ItemStatus`、`AriaProperties` 由读屏决定。两端都只有
画出来的行（虚拟化的表取不到没画的单元格），不支持按列选择、全选和清除选择。

## 5. 菜单栏和托盘

数据模型和 macOS 相同（`docs/host-macos.md` 的第 4、5 节）。`sdl_host.mbt` 的 `SdlDesktop::sync_menus` 与
`macos_host.mbt` 的 `sync_menus` 一一对应：每轮取 `App::menu_token`，变了才解析、比较 JSON、交给原生层。差别：

- 快捷键只用来**显示**（`ResolvedMenuItem::shortcut` 的修饰键 + 按键，`Ctrl+Shift+S`），实际按键仍由框架的按键分发处理，所以没有
  macOS 那样“系统菜单先吞键”的问题；
- 标准项没有对应物的（`Services`、`Hide`、`HideOthers`、`ShowAll`、`BringAllToFront`、没有动作的 `About`）不显示，分隔线收拾干净，
  只剩这类项的子菜单整个去掉（`visible_menu_items`）；
- 选中菜单项：原生层投递 `menu` 事件，MoonBit 调 `App::activate_menu_item`；`native` 的标准项（`Quit` → `App::request_quit()`、
  `CloseWindow`、`Minimize`、`Zoom`、`Fullscreen`）由宿主处理。

### 菜单栏

| 平台 | 实现 |
|---|---|
| Windows | 窗口的原生菜单（`HMENU`，`SetMenu`），快捷键文字放在制表符后右对齐，`&` 转义成 `&&`；每个窗口各一份；结构（项的种类和编号）没变时原地更新标题、可用、勾选，菜单打开着也不会被换掉。**自绘标题栏的窗口没有系统菜单栏**（无边框窗口的菜单栏会占客户区，和 `TitleBar` 重叠），用 `kit` 的 `AppMenuBar` |
| Linux | **没有系统级标准**（GNOME 没有窗口菜单栏；KDE 的全局菜单、Unity 的 appmenu 各有协议），原生层什么也不做；菜单栏由框架自绘：`kit` 的 `AppMenuBar`，示例里把同一份菜单描述成 `OwnedMenu` 交给它（`examples/desktop_host`） |

### 托盘

点击行为统一：只有 `menu` 没有 `on_click` 时点击弹出菜单；有 `on_click` 时左键回调、右键弹菜单（没有菜单时右键也回调）。
图标：`Image`（PNG，SDL 解码）、`Text`（取前两个字符）、`Symbol`（SF Symbols 名，取名字首字母）；`template` 只对 macOS 有意义，这里忽略。
`title` 在没有 `tooltip` 时当提示。

| 平台 | 实现 |
|---|---|
| Windows | `Shell_NotifyIconW`（`NOTIFYICON_VERSION_4`）：一个隐藏的顶层窗口接托盘消息；左键（`NIN_SELECT`）→ `tray_click(left)` 或弹菜单；右键（`WM_CONTEXTMENU`）→ `TrackPopupMenuEx` 弹菜单或 `tray_click(right)`；文字图标用 GDI 画（所以中文也行）；资源管理器重启（`TaskbarCreated`）后图标自动放回；最后一个窗口关闭时拿掉 |
| Linux | StatusNotifierItem（`org.kde.StatusNotifierItem-<pid>-1`，对象 `/StatusNotifierItem`，注册到 `org.kde.StatusNotifierWatcher`，Watcher 晚启动时自动补注册）+ `com.canonical.dbusmenu`（对象 `/MenuBar`：`GetLayout`、`GetGroupProperties`、`GetProperty`、`Event`、`EventGroup`、`AboutToShow`、`LayoutUpdated`）。只有菜单：`ItemIsMenu` 为真，点击由桌面弹菜单；有 `on_click`：`Activate`（左键）回调，没有菜单时 `ContextMenu`（右键）回调。图标用 `IconPixmap`（ARGB32）；文字图标用内置的 5×7 点阵字体画（数字和字母，其它字符画成方块）。勾选只有“已勾选”能表达（`ResolvedMenuItem::checked` 没有“可勾选但没选”的状态）。没有托盘的桌面环境（没有 Watcher）不显示 |

选 SDL3 的 `SDL_CreateTray` 而不是自己实现：评估后没有选，原因是它没有点击图标的回调（只有菜单项的回调），无法实现“左键回调、
右键弹菜单”；Linux 上它还要装 GTK3 和 libappindicator。

## 6. 系统通知

`App::post_notification` 经 `App::set_notification_sink` 交给宿主，点击回到 `Notification::on_click` 和
`App::on_notification_click`（`docs/host-macos.md` 第 6 节）。

| 平台 | 实现 | 点击 |
|---|---|---|
| Windows | 托盘气泡（`NIF_INFO`，Windows 10 起显示成 toast；没有托盘时放一个默认图标，最后一个窗口关闭时拿掉）；副标题接在正文前，`silent` 用 `NIIF_NOSOUND` | `NIN_BALLOONUSERCLICK`，只有最近一条气泡能收到点击；通知超过系统限制（标题 63、正文 255 个 UTF-16 字符）会截断 |
| Linux | `org.freedesktop.Notifications.Notify`（同一编号用 `replaces_id` 替换）；服务支持 `body-markup` 时转义 `& < >`，支持 `actions` 时带 `default` 动作，`silent` 用 `suppress-sound` 提示 | `ActionInvoked` 信号（点击通知本体是 `default` 动作）；通知服务没有 `actions` 能力时点击收不到；没有 D-Bus 或通知服务时退回 `notify-send`（没有点击） |

没有用 WinRT 的 `ToastNotification`：未打包的应用要有开始菜单快捷方式（带 AppUserModelID 和 COM 激活器 CLSID）才能收到点击，
而气泡在 Windows 10、11 上外观就是 toast，点击回调完整。

## 7. 系统语言、减少动态效果、滚动条和文字大小设置

| 项 | Windows | Linux |
|---|---|---|
| 语言偏好 | `SDL_GetPreferredLocales`（用户首选界面语言）。启动时读一次，窗口回到前台时再读；`WM_SETTINGCHANGE("intl")` 和 `SDL_EVENT_LOCALE_CHANGED` 时立即重读 | 按 gettext 的规则读进程环境变量：消息区域设置是 `LC_ALL`、`LC_MESSAGES`、`LANG` 里第一个非空的，它不是 `C`/`POSIX` 时 `LANGUAGE`（冒号分隔）排在它前面（SDL 自己只读 `LANG`、`LANGUAGE` 且 `LANG` 在前，所以不用它）。**没有进程内可观察的“系统语言变化”**：环境变量改了要重启应用（或应用自己 `setenv` 后切回前台）；`SDL_EVENT_LOCALE_CHANGED` 到了立即重读 |
| 减少动态效果 | `SPI_GETCLIENTAREAANIMATION`；`WM_SETTINGCHANGE(SPI_SETCLIENTAREAANIMATION)` 时立即重读 | GNOME 的 `org.gnome.desktop.interface enable-animations`（GSettings，运行时加载 `libgio`）；portal 的 `SettingChanged(enable-animations)` 信号立即重读；没有 GNOME 的桌面读不到，当作没开 |
| 降低透明度 | `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\EnableTransparency`（设置 > 辅助功能 > 视觉效果 > 透明效果，关掉为真）；`WM_SETTINGCHANGE("ImmersiveColorSet")` 时立即重读 | 没有这个设置，总是假 |
| 显示滚动条 | `HKCU\Control Panel\Accessibility\DynamicScrollbars`（设置 > 辅助功能 > 视觉效果 > 始终显示滚动条；0 = 始终显示）。设置变化的 `WM_SETTINGCHANGE` 到了重读；注意这个设置对传统桌面程序没有统一的约束，这里只是把它交给 `App::set_scrollbar_visibility` | GNOME 的 `overlay-scrolling`（关闭时总是显示）；portal 信号立即重读；读不到按“滚动时显示” |
| 文字大小 | `HKCU\Software\Microsoft\Accessibility\TextScaleFactor`（设置 > 辅助功能 > 文本大小，100 到 225）。启动时、窗口回到前台时读，运行中监视注册表，改了立即重读 | GNOME 的 `text-scaling-factor`；portal 信号立即重读；读不到按 1。X11（包括 XWayland）上固定报 1：桌面已经把它乘进 `Xft.dpi`，SDL 的显示缩放跟着变，再报一次会放大两遍 |

语言交给 `App::set_system_locale_tags`，界面语言（`kit` 文案）和布局方向（阿拉伯语、希伯来语从右往左）由它定；应用自己选过语言、
设置过布局方向的不覆盖。

### 渲染出错后恢复

更新显卡驱动、驱动超时重置、呈现失败都不关窗口：释放渲染器，立即重建，再失败依次等 250 毫秒、1 秒，之后每 4 秒一次，成功一帧后
重新计数。等待期间窗口照常响应输入和关闭。`App::open_window` 的 `on_error` 每轮连续失败只调用一次，在立即重建也失败之后。Windows 上窗口
静止时设备被移除也会立即重建（Windows 10 1703 起，更早的系统等到下一次绘制）。打开窗口时第一次创建渲染器失败仍然直接报错。

### 汉字字形随应用语言

应用当前语言（`App::locale`，包括 `App::set_locale`、`App::reset_locale` 和系统语言变化）决定汉字、假名、谚文和全角标点用哪个
地区的字形：日文用日文字体，韩文用韩文字体，繁体分台湾（`zh-Hant`、`zh-TW`）和香港（`zh-HK`、`zh-MO`、`zh-Hant-HK`），其他语言
一律按简体中文。换到另一个地区时文字重新排版、窗口重画；`Div::locale` 对子树的覆盖不影响字形。直接用文字系统时调用
`TextSystem::set_locale`。

| 平台 | 字体 |
|---|---|
| macOS | 苹方（简体、台湾、香港）、Hiragino Sans（日文）、Apple SD Gothic Neo（韩文） |
| iOS | 按语言向 CoreText 要字体 |
| Windows | 微软雅黑、微软正黑（繁体）、Yu Gothic 或 Meiryo（日文）、Malgun Gothic（韩文） |
| Linux | fontconfig 按语言匹配；装了 Noto Sans CJK 时用它对应地区的那一套 |
| Android、鸿蒙 | 系统匹配器按语言挑 |
| Web | 页面自带字体里没有的字由浏览器按应用语言挑系统字体 |

默认按文字呈现的符号（`⚠ ☀ ↗ ✔ ❤ ©` 等）用文字或符号字体，带 U+FE0F 或默认按 emoji 呈现的字符（`✅ ⚡` 等）用彩色
emoji；只有系统里没有任何文字字体带某个符号时才用 emoji 字体画它。

## 8. 触控板捏合

SDL3 的 `SDL_EVENT_PINCH_BEGIN/UPDATE/END`（≥ 3.4）接到 `TrackpadGestures::pinch`：焦点是鼠标指针所在的位置，缩放比 `scale - 1`
当作 macOS 的 `magnification` 增量。**SDL 只在 Wayland 上发这个事件**（macOS、iOS、Android 也发，但 macOS 走自己的 AppKit 宿主）；Windows 的精确式触控板
和 X11 没有对应的 SDL 事件，捏合不可用。旋转：SDL3 没有旋转手势事件，不支持。

## 9. 原生视图

协议见 `docs/touch-and-platform-views.md` 第 3 节。

**Windows**（`windows_host.h.inc`）：每个视图是窗口的子 HWND，叠在 D3D 画面上方，每帧画完（提交画面之前）按同步消息更新：
销毁、创建、更新参数、更新布局。

- 位置和大小：`frame`（逻辑像素换成窗口坐标）；
- 可见区域：`SetWindowRgn`，`clip`（带圆角用圆角矩形，用第一个角的半径）减去各块 `covers`；
- 不透明度：分层子窗口（`WS_EX_LAYERED` + `LWA_ALPHA`，Windows 8 起）；
- 层叠：按 `z` 逐个放到上一个的上面；
- 命中转交：子窗口的 `WM_NCHITTEST` 同步问 MoonBit（`Window::platform_view_at`），点不在这个视图上、视图 `interactive = false`
  时返回 `HTTRANSPARENT`，点击落到下面的 Moonbow 画面；
- 工厂：应用的原生代码在启动时调 `gpui_host_view_register_factory(kind, create, update)`（`HWND (*)(HWND parent, const char *id, const char *params_json, const char *channel)`
  和 `void (*)(HWND, const char *params_json)`）；内置 `edit`（原生 EDIT 文本框，参数 `text`、`multiline`、`readonly`），`examples/desktop_host` 用它。
  没有注册的 `kind` 或创建失败，应用收到 `Failed`；
- 键盘焦点：按在 Moonbow 画面上（视图之外，或被 `covers` 挖空处），或读屏让 Moonbow 元素取得焦点时，主窗口从原生视图收回焦点；
- WebView2 不在框架里，用独立的插件 `xlz-star/moonbow_webview`，它按同一个工厂接口接入。示例用原生 EDIT。

**Linux 不支持**：SDL 在 X11、Wayland 上都不公开子窗口、子表面的创建接口；自己向 X 服务器创建子窗口，窗口画面要和 wgpu 的 Vulkan 交换链
合成（`covers` 的“挖空”在 X11 里要靠 `XShape`，Wayland 要子表面的混合），没有哪一种能在不同驱动上可靠工作，也没法验证。视图创建一律失败，
应用收到 `Failed("Linux 宿主不支持原生视图…")`，可以退回框架自己画的内容。

## 10. 验证情况和限制

### Windows 真机（x64，MSVC 工具集 14.44，SDL 3.4.22，125% 缩放）

结果分四种验证方式列出。

**真实鼠标键盘输入**（`mouse_event`、`keybd_event`）

| 项 | 做法 | 结果 |
|---|---|---|
| 原生菜单栏、快捷键 | 点菜单项；Ctrl+1、Ctrl+2、Ctrl+0、Ctrl+Shift+N | 通过（[图](images/host-windows/menu-bar.png)） |
| 托盘左键、右键菜单、键盘选中 | 点托盘图标 | 通过（[图](images/host-windows/tray-menu.png)） |
| 通知弹出、点击回调 | 点通知 | 通过：状态变为“通知被点击”（[图](images/host-windows/toast.png)） |
| 自绘标题栏 | 拖动、双击、最大化和还原按钮、最小化按钮、右边缘缩放 | 通过；最大化后客户区等于工作区（[原尺寸](images/host-windows/titlebar.png)、[最大化](images/host-windows/titlebar-maximized.png)） |
| 原生 EDIT：弹层盖住、点弹层不穿透、焦点收回后打字 | 点击和打字 | 通过（[图](images/host-windows/popup-over-edit.png)） |

**UIA 客户端**（不动鼠标键盘）

| 项 | 做法 | 结果 |
|---|---|---|
| 读按钮名、执行动作 | 列出按钮并 `Invoke` | 通过：加一两次得 2，减一得 1，重置得 0（[图](images/host-windows/counter-uia-invoke.png)） |
| 上表的属性、模式、变化事件 | 临时探针程序加 UIA COM 客户端 | 通过：当前页、排序、弹出、收起、忙、无效、必填、位置、标题级别、混合态、表格行列和列头、多选和所属容器、增减；`ItemStatus`、`AriaProperties`、数值的变化事件收到 |
| 树节点的展开、收起态 | `kit_gallery` 数据页 | 通过 |
| 表单字段的名字、必填、无效和错误文字 | `kit_gallery` 数据页，`Invoke` “提交”前后各读一次 | 通过：输入框的名字取自标签（`LabeledBy`），“名字”“邮箱”必填；提交后它们 `IsDataValidForForm=false`、`FullDescription` 为“此项必填”，条款复选框为“请先同意条款” |
| `ControllerFor` | `kit_gallery` 首页的手风琴 | 部分通过：展开项指向自己的面板；收起项指向了另一个手风琴里同编号的面板（`ui` 的编号解析问题，不在宿主里） |
| 模态对话框 | 打开“声明式对话框”，读后调 `Window.Close` | 通过：`IsDialog`、`IsModal`，关闭后对话框消失 |
| 最小化窗口的查询 | `ShowWindow` 最小化后查询 | 通过：8 ms 返回 200 个元素（语义树已经在） |

**消息级模拟**

| 项 | 做法 | 结果 |
|---|---|---|
| 空闲释放后的旧元素引用 | 去掉监听判断的调试构建，空闲 65 秒，投递 `WM_MOUSEMOVE` 唤醒事件循环后用 UIA 客户端查询；窗口正常和最小化各一次 | 通过：释放后第一次查询就返回名字（1 ms、2 ms） |

**命令行和环境变量**

| 项 | 做法 | 结果 |
|---|---|---|
| 构建、单元测试 | `moon build examples/desktop_host examples/kit_window`；`moon test --target native ui platform internal/a11y` | 通过（729 / 729） |
| `build.js` 的 `\\?\` 路径前缀 | 删掉预构建缓存后重新构建 | 通过：`MOON_BUILD_DIR` 带前缀，脚本去掉后 fxc、cl 正常 |
| 系统语言和布局方向 | 进程环境变量 `SDL_PREFERRED_LOCALES` 设 `en_US`、`ar_SA`（默认中文），没有改系统设置 | 通过：“确定 / 取消”变“OK / Cancel”，`ar_SA` 时标题栏按钮镜像到左边 |
| 字体改动后的单元测试 | `moon test --target native text ui kit platform`、`vendor/moon_cosmic`、`vendor/moon_swash` | 通过（1793 / 1793、240 / 240、10 / 10） |
| 文种切分、符号字体改动后的单元测试 | `moon test --target native`：`text`、`vendor/moon_cosmic`、`vendor/moon_swash` | 通过（84 / 84、240 / 240、10 / 10） |
| WebSocket | 起 `tools/websocket_check/server.ts`，运行 `tools/websocket_check/cli`，`ws://` 和 `wss://` 各一遍；另在连上之后丢弃对方的包，看多久发现 | 通过（38 / 38，两遍都是；不检查心跳没有回应的情况，见 [WebSocket](websocket.md#各平台的实现)）。200 次连接断开后句柄数不增长 |

**离屏渲染**（SSH 会话里运行，不开窗口；`render_offscreen` 要设 `MBT_WGPU_NATIVE_ROOT`，见 README）

| 项 | 做法 | 结果 |
|---|---|---|
| 汉字和符号字形 | 临时页面：`直骨写今`、全角标点、假名、谚文、带和不带 U+FE0F 的符号、键帽、ZWJ 组合、国旗、等宽；同一进程依次设 `zh-CN`、`zh-TW`、`ja`、`ko` 再设回 `zh-CN` | 通过：汉字、标点和假名随地区换微软雅黑、微软正黑、Yu Gothic、Malgun Gothic，设回后与最初逐像素一致；`⚠ ☀ ↗ ✔ ❤ ©` 单色，带 U+FE0F 和默认按 emoji 呈现的是彩色；`iiii`、`mmmm` 两行一样宽（[图](images/host-windows/han-symbols.jpg)）。首次发现单独的假名串切过 `ja` 后一直用 Yu Gothic、`1️⃣` 键帽散成黑白数字，已修 |
| 快捷键提示 | `examples/snapshot` 截画廊第 0 页和“弹层与提示”页 | 通过：显示 `Ctrl+1–9`（[图](images/host-windows/shortcut-hints.png)） |
| 多色标、径向和扫描渐变 | `moon test --target native gpu`（wgpu）；窗口用的 `gpu/d3d11.hlsl` 另用 D3D11 计算着色器运行其中的 `gradient_position`，64×63 个点和模型比 | 通过（59 / 59；RTX 3060 和 WARP 上所有点都一致） |

**未测**

- 自绘标题栏的关闭按钮；
- 原生视图的圆角裁剪、不透明度、多视图层叠、`interactive = false`；
- 改系统语言时的 `WM_SETTINGCHANGE`、减少动态效果、滚动条设置（要改系统设置）；
- 读屏软件实听（讲述人、NVDA）。
- 运行中切换系统深浅色（要改系统主题）。代码路径是 `SDL_EVENT_SYSTEM_THEME_CHANGED` → `Window::set_appearance`，示例用 `Theme::follow_system`；示例页面自己的颜色写死为浅色，跟着变的只有 `kit` 的标题栏和菜单栏。

### Linux

**真实 Linux**：WSL 2 上的 Arch（x86_64，内核 6.18，systemd），SDL 3.4.2，Lavapipe 软件 Vulkan，MoonBit 0.1.20261207；
X11 的窗口开在 Xvfb + Openbox 里，配 xfce4-panel、dunst、at-spi2-core 2.58、fcitx5；Wayland 用 Weston 14（x11 后端嵌在 Xvfb
里，包解到临时目录，没有装进系统）。构建另外需要 `nodejs`（预构建脚本）和 `unzip`（`wgpu_mbt` 解压 wgpu-native）。

在 WSL 里自动化运行前要清掉 `DISPLAY`、`WAYLAND_DISPLAY` 并换掉 `XDG_RUNTIME_DIR`：默认值指向 WSLg（Windows 桌面），它不响应
时连离屏渲染都会卡住。

**软件渲染要用 Mesa ≥ 26.0.7（配 LLVM 22 时）**：发行版快照里的 Mesa 26.0.3 + LLVM 22.1.1 在 llvmpipe 编译着色器时直接终止进程
（`LLVM ERROR: Cannot select: … X86ISD::MGATHER`），矩形、文字、阴影都会触发，只清屏的画面和 `vkcube` 不受影响。是上游问题，26.0.7 的
[“gallivm: handle llvm 22 scatter/gather intrinsic changes”](https://gitlab.freedesktop.org/mesa/mesa/-/commit/645de2b433f154203ff27ae30eb7b8db816e5843)
修复；实测同一套 LLVM 下 26.0.6 仍终止，26.1.0 正常。下面的验收用的是 Mesa 26.0.1 + LLVM 21.1.8 的 Lavapipe：旧版本解到临时目录使用时，
要设 `__EGL_VENDOR_LIBRARY_DIRS=/nonexistent` 关掉系统的 EGL，否则系统 Mesa 的 LLVM 22 也装进同一个进程，编译着色器时段错误。

| 项 | 做法 | 结果 |
|---|---|---|
| 单元测试 | `moon test --target native text ui kit platform`、`vendor/moon_cosmic`；`text` 另在默认和五套临时字体配置下各跑一遍 | 通过（1795 / 1795、240 / 240；各配置 67 / 67） |
| 构建和启动 | `moon build examples/desktop_host examples/kit_window`，在 Openbox 里启动 | 通过：链接 `-lSDL3 -ldl`，计数器窗口显示，原生视图按预期报“不支持” |
| AT-SPI：读按钮名、执行动作 | `pyatspi` 经真实的 at-spi2 注册表，`click` 按钮 | 通过：计数 0 → 2 → 1 → 0 |
| AT-SPI：表单输入框 | `kit_window` 数据页，“提交”前后读；窗口最小化后再读，并在最小化状态下点“重置” | 通过：名字取自标签（`LABELLED_BY`），必填；提交后 `INVALID_ENTRY`、说明和 `ERROR_MESSAGE` 为“此项必填”；最小化时树随改动更新 |
| 托盘和通知（D-Bus） | `dbus-monitor` 看消息；用鼠标点 xfce4-panel 上的托盘图标和 dunst 弹窗 | 通过：注册到 `StatusNotifierWatcher`；左键走 `Activate` 回调，右键菜单由面板画出（勾选、禁用项、快捷键文字），点“加一”后计数加一；`Notify` 带 `default` 动作，点弹窗收到 `ActionInvoked`，应用状态变为“通知被点击” |
| 系统语言和布局方向 | 换 `LANG`、`LC_ALL`、`LC_MESSAGES`、`LANGUAGE` 启动示例，AT-SPI 读状态行 | 通过：`en_US`、`LANGUAGE=en`、`LC_MESSAGES=en_US` 时为“OK / Cancel”，`LC_ALL=zh_CN` 时为“确定 / 取消”，`C.UTF-8` 下忽略 `LANGUAGE`；`ar_SA` 时布局方向从右往左（`kit` 内置文字没有阿拉伯语，回退英文） |
| 自绘标题栏 | `--custom-titlebar`，`xdotool` 拖标题栏、点窗口按钮、双击、拖右边缘 | 通过：拖动位移与指针一致；最小化、激活后恢复、最大化、还原、双击缩放和还原、右边缘加宽、关闭后进程退出 |
| `http/curl` 的链接 | 起 `tools/http_check/server.ts`，运行 `examples/http_check/cli` | 通过（22 / 22） |
| `websocket/curl` | 起 `tools/websocket_check/server.ts`，运行 `tools/websocket_check/cli`，`ws://` 和 `wss://` 各一遍 | 通过（38 / 38，两遍都是）。200 次连接断开后线程数和句柄数不变 |
| 多色标、径向和扫描渐变 | `moon test --target native gpu`（wgpu，Lavapipe） | 通过（60 / 60） |
| 字体和 emoji | 离屏画 `⚠ ☀ ↗ ✔ ❤ © ☕ ⚡`（默认、带 U+FE0F 或 U+FE0E）和 `😀 👍🏽 👨‍👩‍👧 1️⃣ 🇨🇳 ✅`，先排彩色 emoji、先排符号两种顺序 | 通过：默认按文字呈现的是单色，带 U+FE0F 和默认按 emoji 呈现的是彩色；两种顺序除标题行外逐像素相同；键帽、国旗、`⚠`、`⚠️` 与上一版逐像素相同。发行版的 Noto Color Emoji 是 CBDT；官方 `Noto-COLRv1.ttf` 此前单独测过，也画成彩色 |
| 汉字字形 | 同一进程依次设 `zh-CN`、`ja`、`zh-CN`、`zh-TW`、`zh-HK`、`ko`、`zh-CN`，离屏画常规和粗体的汉字、全角标点、假名、谚文。默认配置之外用临时 fontconfig 配置模拟：中文首选文泉驿微米黑（族名英文在前、中文在前各一次），中日韩按地区分成单独文件（族名沿用或改成 `Noto Sans XX`） | 通过：默认配置下汉字和标点随语言换字形，`zh-HK` 用 HK 那套；各配置下切回原语言、韩文是否先出现过，常规和粗体都差 0 像素 |
| 等宽字体 | `monospace` 样式的 `iiii`、`mmmm` 宽度相同 | 通过。发行版的 Noto Sans Mono 没有设置 `post.isFixedPitch`，按 fontconfig 给的族名选它 |
| 符号字体和复杂文字 | `text`、`vendor/moon_cosmic`、`vendor/moon_swash` 的单元测试，`text` 在默认和“中文首选文泉驿”两套字体配置下各跑一遍，并和改动前的代码对照；另量首次显示符号的耗时 | 通过（84 / 84、240 / 240、10 / 10）。`⚠ ☀ ↗ ✔ ❤` 常规体用 DejaVu Sans，粗体用 DejaVu Sans Bold，与之前显示过什么无关；改动前粗体会落到 Noto Sans CJK 或文泉驿。首个符号的加载从约 1.8 ms 变为约 2.2 ms，只有一次 |
| `mb create` | `sh cli/install.sh` 后 `mb create hello`；先按生成的依赖（注册表的 0.9.0）`mb build linux`，再用 `moon.work` 指向本仓库 `mb run`，在 Openbox 里点 `+` | 通过：两种构建都出窗口，计数加一 |
| Wayland：窗口和输入 | `SDL_VIDEO_DRIVER=wayland` 启动 `desktop_host`、`kit_window`，在嵌套的 Weston 里点击、按快捷键、拖系统标题栏 | 通过：画面正常；点击、`Ctrl+1` 生效；libdecor 的系统标题栏可拖动；原生视图按预期报“不支持”。文字输入见“限制” |
| Wayland：自绘标题栏 | `--custom-titlebar`，拖标题栏、点最大化、还原、关闭 | 最大化、还原、关闭通过；拖动没有反应（已知限制） |
| 组件库 16 页 | `kit_window` 逐页切换截图（Lavapipe 渲染），AT-SPI 查有没有元素超出窗口左右边缘 | 通过：没有出屏、缺字、多余的边框线（“表格”页超出边缘的是表格自己横向滚动的列） |
| 中文输入 | fcitx5 拼音，在示例输入框里打字 | 通过：候选框在光标下方并跟着光标走；组字时退格删拼音，空格上屏，Esc 取消，上屏后退格删一个汉字；打开 fcitx5 XIM 插件的 `UseOnTheSpot` 时拼音直接显示在输入框里 |
| 剪贴板 | 和 `xclip` 互相交换 | 通过：文字双向（含汉字和 emoji）；读 `image/png` 和 `text/uri-list`（路径里的 `%20` 已解码） |

用 `xdotool` 复现时要让按键按住一会儿（`mousedown 1; sleep 0.08; mouseup 1`）。`xdotool click` 的按下、松开之间没有间隔，在
Openbox 的点击聚焦抓取下，SDL3 会收到两次完整的点击（不带 Moonbow 的裸 SDL 程序同样如此），看起来像最大化之后还原不了。

**协议与编译检查**（在 macOS 上做）：

| 项 | 做法 | 结果 |
|---|---|---|
| C 代码交叉编译 | `zig cc` 的 `x86_64`、`aarch64` × Linux、Windows 四个目标，`-Wall -Wextra` | 通过，无警告 |
| 符号对照 | 把宿主常量改成 Linux 后 `moonc link-core`，`nm -u` 对照 C 一侧的定义（46 个）；之后没有新增外部函数，收尾时再按 `sdl*.mbt` 的 40 个声明对照 `x86_64-linux-gnu` 目标文件 | 通过，无缺失 |
| 通知、托盘（StatusNotifierItem + dbusmenu）、AT-SPI（含上表的状态、属性、关系、表格、选择接口和变化事件） | 模拟服务：在 macOS 上用源码构建的 libdbus 1.16.6 和 dbus-daemon，把 `platform/native.c` 按 Linux 版编译（SDL dummy 视频驱动），C 驱动调用 `gpui_host_*`，Python（`dbus-next`）扮演通知服务、StatusNotifierWatcher、`org.a11y.Bus`、AT-SPI 注册表和辅助技术客户端；返回类型对照 at-spi2-core 的接口定义（测试台不在仓库里） | 通过（125 项） |

本轮改过的 `text/system_fonts.c` 另用 `clang -Wall` 编过 macOS、iOS 模拟器 SDK、Android NDK 三个目标（Linux 随 WSL 里的测试编译），
没有编 Windows 目标（改动都在非 Windows 分支里）。

macOS 上 `moon test --target native text ui platform kit`：1782 / 1782；`vendor/moon_cosmic`：240 / 240。

### 限制

- Wayland 只在嵌套的 Weston 14 上测过；GNOME、KDE、Sway 没测。WSLg 的真窗口没有测（它开在 Windows 桌面上）。
- Wayland：自绘标题栏的拖动和双击改由 SDL 的命中测试认出（见 3），还没有在真机上验证；没有原生视图；捏合可用（来自 SDL 源码，没有触控板可测）。
- Wayland 的文字输入要求合成器支持 `zwp_text_input_v3`：发行版的 SDL 3.4.2 在不支持的合成器（Weston）上收不到任何文字，按键和
  快捷键正常，裸 SDL 程序同样如此。SDL 3.4.22 源码里已改为照常按键位生成文字，没有实测。
- 汉字字形、符号呈现这两项改动在 Android、iOS、鸿蒙模拟器上看过，见 [Android 宿主](host-android.md#验收)、
  [iOS 宿主](host-ios.md#验收) 和 [鸿蒙宿主](host-ohos.md#验收)；Windows 见上面“离屏渲染”。
- Linux：只有文泉驿微米黑带谚文（没装韩文字体）时，谚文会叠在一起：0.2.0 版的谚文前进宽度只有 1/8 em，ImageMagick 画它
  也一样。
- X11：没有捏合；窗口管理器没有 `_NET_WM_MOVERESIZE` 时标题栏拖动不可用；没有合成器时无边框窗口没有阴影。
- X11 的输入法只走 XIM（SDL 3.4 的 X11 后端不用 IBus、fcitx 的 D-Bus 接口）：当前区域设置没在系统里生成（`locale -a` 里
  没有）时，提交的汉字收不到。
- Windows：没有捏合。
- Windows：`👨‍👩‍👧` 这类家庭组合画成并排的三个大小不一的人像：同一款 Segoe UI Emoji，HarfBuzz 会换成组合用的字形并叠放，
  `moon_swash` 漏了这一步。系统的 emoji 字体没有国旗，`🇨🇳` 画成字母。
- 两个平台：文字图标的托盘在高 DPI 下可能偏糊；托盘菜单的勾选只能表达“已勾选”。
