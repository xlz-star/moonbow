# 无障碍（读屏）

Moonbow 的窗口每帧可以生成一棵无障碍语义树，交给平台的读屏接口（macOS 的
`NSAccessibility`、iOS 的 `UIAccessibility`、Android 的 `AccessibilityNodeProvider`、
鸿蒙的无障碍节点、Windows 的 UIA、Linux 的 AT-SPI；后两者见 `docs/host-windows-linux.md` 第 4 节），再把读屏发来的动作（点击、
聚焦、增减、设值、滚动……）交回元素登记的回调。语义层是平台无关的纯 MoonBit
数据，平台层只做翻译。

- 数据模型直接用 [`Milky2018/moon_accesskit`](https://mooncakes.io/docs/Milky2018/moon_accesskit)
  （AccessKit 的 Rust 原版移植）：`Node`、`Role`、`Action`、`TreeUpdate`、`ActionRequest`。
  `ui` 包重新导出了它们，使用方不用再引入那个包；它的 `Action` 和本框架按键绑定
  用的 `Action` 重名，所以在 `ui` 里叫 `AccessAction`。
- 默认不生成。宿主在读屏激活时订阅，关闭时取消订阅；没人订阅的窗口里，元素的
  预绘制只多一次布尔判断，不分配、不登记，也不留任何语义数据。
- 实现在 `ui/accessibility*.mbt`；测试工具在 `testing/semantics.mbt`。

## 工作方式

```
元素 render ──► prepaint（登记条目）──► 帧末整理成树 ──► 和上一帧比较 ──► TreeUpdate ──► 宿主
   a11y_ 声明      带窗口坐标的边界         合并文字、遮挡、模态        只含变化的节点         读屏
                                                                                    │
元素回调 ◄── Window::perform_accessibility(ActionRequest) ◄──────────────────────────┘
```

1. 每帧预绘制时，有语义的元素（显式声明的、自动推导的、文字、图片）各登记一个条目，
   带着窗口逻辑坐标里的边界（含自己和祖先的变换）。条目按预绘制的顺序平铺存放；
   推迟绘制的弹层（`deferred`）在整棵树之后登记，直接挂在根节点下，顺序和画出来的
   上下层一致。
2. 帧末整理：文字并进“名字来自内容”的外层节点，合并子树，处理遮挡和模态，解析
   `labelled_by` 之类的引用，算出每个节点的动作。
3. 和上一帧同编号的节点比较，只为变化的节点构建新的 AccessKit `Node`，发出
   `TreeUpdate`。
4. 缓存视图（`cached_view`）沿用上一帧的绘制结果时，也重放它上次重画时录下的语义条目，
   不用重新 `render`。

### 节点编号

编号是元素编号路径（`Div::id` 逐层拼起来，加上视图的 `view-N` 段）、元素种类和同一
路径同一种类里的出现序号的 64 位哈希。同一个元素跨帧编号不变；没有 `id` 的元素按出现
顺序区分，前面多了或少了同种元素时编号会错位，**需要稳定编号的元素（读屏会记住焦点
位置、按钮在列表里反复出现）请用 `id`**。根节点（窗口）的编号恒为 `NodeId::root()`
（0），哈希冲突时自动加盐改号。

## 给元素加语义

### 自动推导

没声明的部分框架按元素的行为推导，显式声明永远优先。

| 元素 | 推导出的节点 |
|---|---|
| `text(...)`、`styled_text(...)`、字符串子元素 | 静态文字（`Label`，内容在 `value`）；放在“名字来自内容”的节点里时并进它的名字，不单独出现 |
| `on_click` 的元素（必须有 `id`） | `Button`，支持 `Click`；有 `track_focus` 句柄时再支持 `Focus`、`Blur`；名字取里面的文字 |
| 有 `track_focus` 句柄的元素 | 支持 `Focus`、`Blur`；没有别的语义时角色是 `GenericContainer`；焦点在它上面时 `TreeUpdate::focus` 指向它 |
| `overflow_*_scroll` 的容器 | `ScrollView`：报告 `scroll_x/y` 和范围，支持 `ScrollUp/Down/Left/Right`、`SetScrollOffset`；里面所有节点支持 `ScrollIntoView`；`clips_children` |
| `TextInput` | `TextInput`、`MultilineTextInput`、`PasswordInput`、`EmailInput`、`UrlInput`、`NumberInput`（按键盘类型）：值、占位文字、选区（放在一个 `TextRun` 子节点里，选区的位置是字形簇序号）；支持 `SetValue`、`ReplaceSelectedText`、`SetTextSelection`、`Focus` |
| `img(...)`、`svg(...)` | `Image`，名字取 `alt`；`decorative()` 的不出现；放在按钮、链接里时描述并进外层的名字 |
| 没有交互、不能滚动的 `Div` | 不出现，里面的子节点挂到最近的有语义的祖先下 |

密码框（`keyboard_type=Password`）的值和选区都按圆点算，原文不会出现在任何节点属性、
树更新或 JSON 里。

### 显式声明

在 `Div` 上用 `a11y_` 开头的链式方法。声明会创建元素的交互设置（比普通 `Div` 多分配
一个对象），所以经常重画的组件在 `render` 里先看 `window.accessibility_recording()`，
读屏没开时一次分配也没有：

```moonbit
let button = div().id("save").on_click(handler).child("保存")
if window.accessibility_recording() {
  button.a11y_description("保存当前文档").a11y_hint("按回车保存") |> ignore
}
```

| 方法 | 含义 |
|---|---|
| `a11y_role(Role)` | 角色（按钮、复选框、单选、开关、滑块、文本框、链接、图片、列表、表格、标签页、菜单、对话框、进度条、分组……），取值见 `Role` |
| `a11y_label(String)` | 名字（读屏读出来的）。不设时“名字来自内容”的角色取里面的文字 |
| `a11y_value(String)` | 当前值的文字：滑块的“30%”、选择框当前的选项 |
| `a11y_description(String)` | 比名字更长的说明 |
| `a11y_hint(String)` | 操作提示（对应 AccessKit 的 `tooltip`） |
| `a11y_placeholder(String)`、`a11y_url(String)` | 占位文字、链接地址 |
| `a11y_heading(level)`、`a11y_level(level)` | 标题和级别；树节点的深度 |
| `a11y_toggled(Toggled)`、`a11y_checked(Bool)` | 勾选三态（`True`、`False`、`Mixed`） |
| `a11y_selected(Bool)`、`a11y_expanded(Bool)` | 选中、展开 |
| `a11y_current(AriaCurrent)` | “当前项”（`aria-current`）：当前页、当前步骤 |
| `a11y_disabled()`、`a11y_read_only()`、`a11y_required()`、`a11y_invalid()`、`a11y_busy()`、`a11y_multiselectable()` | 状态 |
| `a11y_has_popup(HasPopup)` | 点出弹层的元素声明弹层的种类 |
| `a11y_range(value, min=, max=, step=, jump=)` | 数值范围：滑块、进度条、步进器 |
| `a11y_orientation(Orientation)` | 方向：滑块、分隔条、标签栏 |
| `a11y_position(position, size)` | 在一组同类元素里的位置，从 1 数起 |
| `a11y_table_size(rows, columns)`、`a11y_row_count(rows)`、`a11y_column_count(columns)`、`a11y_cell(row, column)`、`a11y_row_index(row)`、`a11y_column_index(column)`、`a11y_span(rows, columns)`、`a11y_sort(SortDirection)` | 表格 |
| `a11y_text_area(text, anchor, focus, …)` | 自绘的文本区域（编辑器）：值、选区和设值、替换、改选区的动作 |
| `a11y_live(Live)`、`a11y_live_atomic()` | 实时区域：内容变化时读屏自动播报 |
| `a11y_labelled_by([id])`、`a11y_described_by([id])`、`a11y_controls([id])` | 关系，参数是那些元素的 `Div::id`；同名的取编号路径和本元素重合最长的那个 |
| `a11y_field()` | 表单字段的外框：名字、必填、无效和说明写在外框上，由里面的控件报。唯一的控件用了字段的名字时，外框只是普通容器，不会读两遍；里面没有控件时都留在外框上 |
| `a11y_hidden()` | 节点带“隐藏”标记留在树里，连同子树读屏都跳过（测试查得到） |
| `a11y_exclude()` | 节点和整棵子树不进语义树（Flutter 的 `ExcludeSemantics`） |
| `a11y_merge_descendants()` | 子树合成一个节点（`MergeSemantics`）：里面所有文字和名字连成本节点的名字，里面的节点不再出现，里面第一个能点击的元素的点击动作交给本节点。焦点在里面时算在本节点上，读屏聚焦本节点就聚焦里面第一个能用 Tab 停靠的元素 |
| `a11y_ignore_click()` | 本元素的 `on_click` 只用来收冒泡上来的点击，读屏里本元素不可点 |
| `a11y_modal()` | 模态：绘制顺序在它下面的节点（不含它的祖先）都隐藏，在它上面画的仍可达 |
| `Img::alt`、`Img::decorative`、`Svg::alt`、`Svg::decorative` | 图片和图标 |

### 名字来自内容

下面这些角色没有 `a11y_label` 时，名字取里面文字元素（和有描述的图片）的内容，按文档
顺序用空格连起来，里面的文字不再单独出现：`Button`、`DefaultButton`、`CheckBox`、
`RadioButton`、`Switch`、`Link`、`Tab`、`MenuItem`、`MenuItemCheckBox`、`MenuItemRadio`、
`MenuListOption`、`ListBoxOption`、`TreeItem`、`ListItem`、`Heading`、`Cell`、`GridCell`、
`ColumnHeader`、`RowHeader`、`DisclosureTriangle`、`Tooltip`、`Alert`、`Status`、`Caption`、
`Legend`、`Label`（后者的文字放在 `value`）。文字穿过没有名字也没有语义的容器
（`GenericContainer`）去找外层；遇到别的角色（分组、列表、对话框……）就停下，里面的文字
保持独立的静态文字节点。

### 遮挡、模态和弹层

- 推迟绘制的元素（`deferred`）按绘制顺序（优先级、登记顺序）挂在根节点下，顺序就是上下
  层的顺序。
- `occlude()` 的命中区域把下层完整盖住的节点标成隐藏（`Node::is_hidden`）：鼠标点不到的，
  读屏也够不着。只盖住一部分的节点仍然可达。元素自己和它的祖先不受自己的遮挡影响。
- `a11y_modal()` 的节点把绘制顺序在它前面、又不是它祖先的节点都标成隐藏；之后画的（再弹
  出的菜单、提示）仍可达。对话框、全屏的弹出层声明它。
- 隐藏只标在最外层的被隐藏节点上，它的后代随之不可达（`Window::accessibility_is_reachable`
  和 `testing` 的查找已经算上）。隐藏的节点上执行动作一律失败。
- 窗口处在 `inert` 状态（录制转场页）的元素不登记。

### 焦点

`TreeUpdate::focus` 是获得键盘焦点的元素的节点（有 `track_focus` 句柄或自建句柄的元素），没有
时是根节点。读屏要求聚焦（`Focus`）调用同一个句柄的 `focus`，下一帧的更新里焦点就是它。

## 动作

读屏发来的动作经 `Window::perform_accessibility` 找到节点对应的元素，调用元素登记的回调，
包在 `App::update` 里，处理里改状态、`cx.notify()` 之后窗口照常重绘，和鼠标、键盘触发的
没有区别。读屏够不着（隐藏）或已禁用的节点不处理（聚焦除外）。

| 动作 | 触发的回调 |
|---|---|
| `Click` | `on_click` 登记的全部处理，事件的位置是元素可见部分的中心；合并子树的节点用接过来的那个 |
| `Focus`、`Blur` | 焦点句柄的 `focus`、`Window::blur` |
| `Increment`、`Decrement` | `a11y_on_increment`、`a11y_on_decrement` |
| `SetValue` | `a11y_on_set_value`（`ActionData::Value`）、`a11y_on_set_numeric_value`（`NumericValue`）；文本框走 `replace_text_in_range`，和输入法提交同一条路径 |
| `Expand`、`Collapse` | `a11y_on_expand`、`a11y_on_collapse` |
| `ScrollUp/Down/Left/Right` | 改滚动容器的 `ScrollHandle`；`ActionData::ScrollUnit(Item \| Page)`，一页是容器高（宽）的 0.9，一项 40 逻辑像素 |
| `ScrollIntoView`、`ScrollToPoint`、`SetScrollOffset` | 从内到外让每个可滚动的祖先滚到刚好露出节点 |
| `SetTextSelection`、`ReplaceSelectedText` | 文本框的选区和替换 |
| `CustomAction(id)` | `a11y_on_custom_action` 登记的处理 |
| 关闭 | `a11y_on_dismiss` 登记的处理：节点上有自定义动作 `access_dismiss_action_id`；宿主把平台的关闭手势映射到 `Window::dismiss_accessibility`，它找到读屏够得着的、最上层的可关闭节点 |
| 其余（`ShowContextMenu`、`ShowTooltip`……） | `a11y_on_action(action, handler)` 登记的处理 |

`a11y_on_action` 可以给同一个动作登记多个处理，都会调用。

## 公告

`Window::announce(text, politeness=Polite)` 让读屏朗读一句话（保存成功、新消息），不改变
界面；`Assertive` 立即打断。没有订阅者（占用者）时什么也不做。宿主在 `Announcement` 事件里
调用平台的公告接口：iOS 的 `UIAccessibilityPostNotification(.announcement)`、macOS 的
`NSAccessibilityAnnouncementRequestedNotification`、Android 的 `View.announceForAccessibility`、
UIA 的 `RaiseNotificationEvent`、AT-SPI 的 `announcement` 信号。

实时区域（`a11y_live`）在支持它的平台上由读屏自己处理节点上的 `live` 属性。iOS 等没有实时
区域的平台，宿主调用 `Window::set_announce_live_regions(true)`：实时区域的名字或值变化时，
框架额外发一条 `Announcement`（第一帧不发，内容没变不发）。

同一条内容只用一种办法播报：已经调用 `announce` 的元素不要再开实时区域，角色自带实时语义
（Web 的 `role=alert`）的显式写 `a11y_live(Off)`，否则读两遍。

## 组件接入指南

组件的接入就是在 `render` 里给根元素（或各部件）加 `a11y_` 声明，并让回调与键盘、鼠标走同
一份逻辑。每一步：

1. **选角色。** 对照下面的表。控件里的文字元素不用管，名字来自内容的角色会自己取。
2. **给名字。** 图标按钮用 `svg(...).alt("关闭")`，或者按钮上 `a11y_label`；表单字段的说明文字
   用 `a11y_role(Label)` + `id`，外框上 `a11y_field()` 加 `a11y_labelled_by(["说明的 id"])`。没有
   名字的控件会被 `testing` 的 `labeled_controls()` 检查报告。
3. **声明状态。** 勾选、选中、展开、禁用、数值，随状态每帧重新声明；不用自己比较，框架只在
   节点真的变了时才通知宿主。
4. **登记动作。** 键盘处理里已经有的“加一档”“展开”“关闭”抽成函数，同时交给
   `a11y_on_increment`、`a11y_on_expand`、`a11y_on_dismiss`。点击用 `on_click`，不用再登记。
5. **守住分配。** 声明前先看 `window.accessibility_recording()`（见上），读屏没开时零开销。
6. **给稳定的 `id`。** 读屏会记住节点，元素有 `id` 编号才跨帧稳定。
7. **写测试。** 用 `testing` 的 `by_role`、`semantic_tap`、`semantics_snapshot` 验证角色、名字、
   状态和动作（见“测试”）。

### 角色对照表

“建议的宿主映射”只是给平台层参考，具体由宿主代理决定。

| 组件 | 角色 | 名字 | 状态 / 属性 | 动作 | macOS | iOS | Android | UIA | AT-SPI |
|---|---|---|---|---|---|---|---|---|---|
| 按钮 | `Button` | 内容或 `alt` | `disabled` | `Click` | `AXButton` | trait `Button` | `android.widget.Button` | Button | `PUSH_BUTTON` |
| 复选框 | `CheckBox` | 内容 | `toggled`（含 `Mixed`） | `Click` | `AXCheckBox` | trait `Button` + 值“已选” | `CheckBox` + `checked` | CheckBox + Toggle | `CHECK_BOX` |
| 单选 | `RadioButton`，外层 `RadioGroup` | 内容 | `toggled`，`position`/`size` | `Click` | `AXRadioButton` | trait `Button` + `selected` | `RadioButton` | RadioButton | `RADIO_BUTTON` |
| 开关 | `Switch` | 内容 | `toggled` | `Click` | `AXSwitch` | trait `Button`，值“开/关” | `Switch` | Button + Toggle | `TOGGLE_BUTTON` |
| 滑块 | `Slider` | `a11y_label` | `a11y_range`、`a11y_value`、`orientation` | `Increment`、`Decrement`、`SetValue` | `AXSlider` | trait `Adjustable` | `SeekBar` + `RangeInfo` | Slider + RangeValue | `SLIDER` |
| 进度条 | `ProgressIndicator` | `a11y_label` | `a11y_range`；不定进度不给数值 | 无 | `AXProgressIndicator` | `UpdatesFrequently` | `ProgressBar` | ProgressBar | `PROGRESS_BAR` |
| 步进器 | `SpinButton` | `a11y_label` | `a11y_range` | `Increment`、`Decrement`、`SetValue` | `AXIncrementor` | trait `Adjustable` | `RangeInfo` | Spinner | `SPIN_BUTTON` |
| 文本框 | `TextInput`（`TextInput` 自带） | `a11y_label` 或 `labelled_by`（输入框实体用 `set_a11y_label`、`set_a11y_labelled_by`） | `placeholder`、`required`、`read_only`、`invalid` | `Focus`、`SetValue`、`SetTextSelection` | `AXTextField` | `UITextField` 语义 | `EditText` | Edit | `ENTRY` |
| 多行文本 | `MultilineTextInput` | 同上 | 同上 | 同上 | `AXTextArea` | `UITextView` | `EditText`（多行） | Edit（Document） | `TEXT` |
| 密码框 | `PasswordInput` | 同上 | 值是圆点 | 同上 | `AXSecureTextField` | `isSecureTextEntry` | `isPassword` | Edit + `IsPassword` | `PASSWORD_TEXT` |
| 链接 | `Link` | 内容 | `a11y_url` | `Click` | `AXLink` | trait `Link` | `TextView` + 点击 | Hyperlink | `LINK` |
| 标题 | `Heading` + `a11y_heading(级别)` | 内容 | `level` | 无 | `AXHeading` | trait `Header` | `isHeading` | Text + HeadingLevel | `HEADING` |
| 图片 | `Image` | `alt` | 装饰的不出现 | 无 | `AXImage` | trait `Image` | `ImageView` | Image | `IMAGE` |
| 静态文字 | `Label`（自动） | 内容 | 无 | 无 | `AXStaticText` | trait `StaticText` | `TextView` | Text | `LABEL` |
| 列表 / 列表项 | `List` / `ListItem` | 项的内容 | `a11y_position(i, n)`、`selected` | `Click`、`ScrollIntoView` | `AXList` / `AXGroup` | 容器 / 元素 | `CollectionInfo` / `CollectionItemInfo` | List / ListItem | `LIST` / `LIST_ITEM` |
| 选择框 | `ComboBox`（触发按钮），弹层 `ListBox` 里是 `ListBoxOption` | `a11y_label` | `expanded`、`a11y_value`（当前选项）、`has_popup(Listbox)`、`controls` | `Expand`、`Collapse`、`Click` | `AXPopUpButton` | trait `Button` + 值 | `Spinner` | ComboBox | `COMBO_BOX` |
| 表格 | `Table` + `a11y_table_size`；行 `Row`、表头 `ColumnHeader`、单元格 `Cell` | 表的 `a11y_label` | `a11y_cell(行, 列)`、`a11y_sort`、`selected` | `Click` | `AXTable` / `AXRow` / `AXCell` | 容器 | `CollectionInfo` | DataGrid / DataItem | `TABLE` / `TABLE_ROW` / `TABLE_CELL` |
| 标签页 | `TabList` 里的 `Tab`，面板 `TabPanel` | 标签文字 | `selected`、`a11y_controls([面板])` | `Click` | `AXTabGroup` | trait `TabBar` | `TabWidget` | Tab / TabItem | `PAGE_TAB_LIST` / `PAGE_TAB` |
| 菜单 | `Menu` 里的 `MenuItem`（`MenuItemCheckBox`、`MenuItemRadio`） | 项的内容 | `toggled`、`disabled` | `Click`、关闭 | `AXMenu` / `AXMenuItem` | 容器 | `PopupMenu` | Menu / MenuItem | `MENU` / `MENU_ITEM` |
| 对话框 | `Dialog`（要求回应的用 `AlertDialog`），`a11y_modal()` | `a11y_label` 或 `labelled_by` | 模态 | 关闭 | `AXDialog` | `accessibilityViewIsModal` | `Dialog` | Window（Dialog） | `DIALOG` |
| 提示 | `Tooltip` | 内容 | 无 | 关闭 | `AXHelp` | 提示 | `tooltipText` | ToolTip | `TOOL_TIP` |
| 通知、状态栏 | `Status` / `Alert` + `a11y_live(Polite \| Assertive)` | 内容 | `live` | 无 | `AXGroup` + 公告 | 公告 | `liveRegion` | Text + LiveSetting | `STATUSBAR` / `ALERT` |
| 分组、卡片 | `Group`，需要合成一个节点时 `a11y_merge_descendants()` | `a11y_label` | 无 | `Click`（合并时接管） | `AXGroup` | 容器 | `ViewGroup` | Group | `PANEL` |
| 滚动视图 | `ScrollView`（自动） | `a11y_label` | 偏移和范围（自动） | `ScrollUp/Down/Left/Right`、`SetScrollOffset`、`ScrollIntoView` | `AXScrollArea` | 滚动视图 | `ScrollView` | Pane + ScrollPattern | `SCROLL_PANE` |

### kit 组件覆盖表

读屏没开时（`window.accessibility_recording()` 为假）这些组件不做任何语义声明，也不分配。名字没有可见文字
的控件用 `Button::a11y_label`、`Slider::a11y_label`、`Progress::a11y_label`，或者提示文字（图标按钮）。
组件自带的默认名字取自 `KitStrings`，随界面语言切换、可以整体或部分替换（见 `docs/i18n.md`），和看得见的
文字用同一个字段；下表按简体中文写。

| 组件 | 角色 | 状态 / 属性 | 动作 |
|---|---|---|---|
| `Button` | `Button` | `disabled`（含加载中）、`busy`、按下（`toggled`，`ButtonGroup` 里的按钮没按下也报 `False`）、有弹出（`has_popup`、`expanded`）、提示文字作说明 | `Click` |
| `ButtonGroup`、`ToggleGroup`、`DropdownButton` | `Group` | 下拉箭头按钮名字是“更多” | 组里的 `Click` 汇总到组的 `on_click`，组本身不可点 |
| `Toggle` | `Button` | `toggled`、`disabled` | `Click` |
| `Checkbox` | `CheckBox` | `toggled`（含 `Mixed`）、`disabled` | `Click` |
| `Radio`、`RadioGroup` | `RadioButton`、`RadioGroup` | `toggled`、`position`/`size`、方向 | `Click` |
| `Switch` | `Switch` | `toggled`、`disabled` | `Click` |
| `Slider` | `Slider`（范围滑块：一组 `Group`，起点、终点各一个 `Slider`，互相夹着） | `a11y_range`（值、范围、步长、翻页）、方向、`disabled` | `Increment`、`Decrement`、`SetValue` |
| `Progress`、`Spinner` | `ProgressIndicator` | 有进度时给范围和“60%”；不定进度只报 `busy` | 无 |
| `NumberInput` | `Group`，加减按钮各是 `Button` | 按钮名字“增加 / 减少” | `Increment`、`Decrement`（和按钮同一份步长） |
| `Resizable::split` | `Splitter` | 比例（百分比）、方向 | `Increment`、`Decrement`（5%） |
| `Label` | `Label`（值是整段文字，遮盖的文字读圆点） | | |
| `DropdownMenu`、`Button::dropdown_menu` | 触发元素合成一个 `Button` | `has_popup=Menu`、`expanded` | `Click`、`Focus`、`Expand`、`Collapse` |
| `PopupMenu` | `Menu`；项是 `MenuItem`，调用过 `checked` 的是 `MenuItemCheckBox`，子菜单项带 `has_popup`、`expanded` | 禁用 | `Click`、子菜单项 `Expand`、`Collapse`，菜单关闭手势 |
| `ContextMenu` | 被包的元素 | `has_popup=Menu` | `ShowContextMenu` |
| `AppMenuBar` | `MenuBar`，菜单名是 `MenuItem` | `has_popup`、`expanded` | `Click`、`Expand`、`Collapse` |
| `Dialog`、`AlertDialog`、`BaseDialog` | `Dialog` / `AlertDialog`，`a11y_modal`；名字取 `DialogTitle`，说明取 `DialogDescription` | 退场中隐藏 | 关闭手势走取消流程 |
| `DialogTrigger`、`Popover` 的触发元素 | 合成一个 `Button` | `has_popup=Dialog`、`expanded`（`Popover`） | `Click`，`Popover` 还有 `Expand`、`Collapse` |
| `Popover` 内容 | `Dialog`（非模态） | 退场中隐藏 | 关闭手势 |
| `Sheet` | `Dialog`，`a11y_modal`（遮罩不进树） | 收起中隐藏 | 关闭手势 |
| `Tooltip` | `Tooltip` | 名字取文字 | 关闭手势 |
| `Alert` | 错误、警告是 `Alert`（`Assertive`），其余是 `Status`（`Polite`） | 关闭按钮名字“关闭” | `Click`（关闭） |
| `Select`、`Combobox` | `ComboBox`（触发框），弹出的 `ListBox` 里是 `ListBoxOption`；名字用 `a11y_label`，没设取占位文字 | `value`（选中项，多选用逗号连起来）、`expanded`、`has_popup=Listbox`、`disabled`；选项 `selected`（对勾）、`position`/`size`、禁用 | `Click`、`Expand`、`Collapse`（走点触发框、Esc 同一条路径）；清除按钮名字“清除” |
| `List`、`SearchableList` | `List` / `ListItem`（下拉框、组合框、命令面板里是 `ListBox` / `ListBoxOption`）；列表名字用 `List::a11y_label` | 行号按全部行从 1 数（分区头尾不算，没画出来的行也算）、`selected`；委托用 `ListDelegate::row_semantics` 报“已选中”和禁用 | `Click`，滚动动作在列表上 |
| `v_virtual_list` | 自身不声明：使用方给容器设角色和名字，给 `render` 出的每行 `a11y_position(i + 1, 总数)` | 只有画出来的行有节点 | 滚动动作在容器上 |
| `ScrollBounce` | 自身不产生节点：滚动语义在它包住的滚动容器上 | | `ScrollUp/Down/Left/Right`、`SetScrollOffset` 照常作用于滚动句柄 |
| `Table`（基础表格） | `Table`，部分是 `RowGroup`、`Row`、`ColumnHeader`、`Cell`、`Caption`；名字用 `accessibility_label` | 总行列数；行号跨表头表体连着数，`col_span` 占掉后面的列号 | 无 |
| `DataTable` | `Table`（单元格可选中时 `Grid` + `GridCell`），名字用 `accessibility_label`；表体 `RowGroup`、`Row`、`ColumnHeader`、`Cell` | 总行数（含表头行）和列数、行号列号按整张表数（虚拟化、冻结行列、横向滚动都一样）、`sort_direction`（列头说明“升序 / 降序”）、`selected`；行名取 `row_label`（默认连起 `cell_label`），没有就取 `cell_text`，再没有是“第 N 行”；单元格取 `cell_label` 或画出的文字；不可选中的行、列头不报可点 | `Click`（行、单元格、列头），排序按钮“排序”，表体和表头的滚动动作 |
| `TabBar` | `TabList`（名字用 `TabBar::a11y_label`）里的 `Tab`；只有图标的标签用 `Tab::a11y_label` | `selected`、`position`/`size`、`disabled`；溢出菜单按钮名字“更多标签页” | `Click`，菜单项 `Click` |
| `Accordion` | 标题是 `Button`，内容是 `Group`（名字取标题） | `expanded`、`position`/`size`、`disabled`；收起后的内容对读屏隐藏 | `Click`、`Expand`、`Collapse` |
| `DatePicker` | `Grid`（名字是月份标题）、`ColumnHeader`、`GridCell`（名字是完整日期） | 7 行 7 列、`selected`、今天的说明 | `Click`；翻月按钮由使用方画，名字用 `previous_month_label` / `next_month_label` |
| `Tree` | `Tree`（名字用 `Tree::a11y_label`）里的 `TreeItem` | `level`、`position`/`size`、`expanded`、`selected`、多选时 `multiselectable`、加载中 `busy` | `Click`、`Expand`、`Collapse` |
| `Command` | `Group`（“命令面板”）里的搜索框和 `ListBox`（“命令”） | 对勾项 `selected`、禁用；行号按筛选结果 | `Click`、搜索框 `SetValue`、滚动 |
| `kit/editor` 的 `Editor` | `MultilineTextInput`（有占位文字的单行输入是 `TextInput`）；名字用 `a11y_label` | 值、选区、占位文字 | `SetValue`、`ReplaceSelectedText`、`SetTextSelection`、`Focus` |
| `Avatar`、`AvatarGroup` | 有姓名的是 `Image`（名字是姓名），匿名的是装饰；头像组是 `Group`，省略掉的合成“还有 N 位” | | 头像上的 `on_click` |
| `Breadcrumb` | `Navigation`；可点的项是 `Link`，其余是 `ListItem` | 最后一项是当前页、`disabled` | `Click` |
| `Pagination` | `Navigation`（说明是“第 N 页，共 M 页”）；页码、上一页、下一页、“更多页”是 `Button` | 当前页、到头时 `disabled`、`has_popup=Menu` | `Click` |
| `StatusBar` | `Status`（名字取里面的文字，不是实时区域） | | |
| `Toolbar`、`ToolbarGroup` | `Toolbar`、`Group` | 横向 | |
| `TitleBar` | `TitleBar`，窗口按钮是 `Button`（最小化、最大化或还原、关闭） | | `Click` |
| `Sidebar`、`SidebarToggleButton` | `Navigation`，分组是 `Group`，菜单项是 `Link`，展开按钮、折叠按钮是 `Button` | 值（徽标）、当前页、`disabled`、`expanded` | `Click`、子菜单 `Expand`、`Collapse` |
| `Form`、`FormField` | `Form`；字段是 `a11y_field()`，标签给里面的控件当名字。控件自己有名字，或不止一个控件时，字段是以标签命名的 `Group` | 必填、无效、说明或错误（`described_by`），都在控件上 | `FormState::submit` 没通过时公告出错数和第一条错误 |
| `Stepper` | `List`、`ListItem`，每步一个 `Button` | `position`/`size`、当前步骤、`disabled` | `Click` |
| `DescriptionList` | `DescriptionList`、`Term`、`Definition` | | |
| `TimeField`、`TimePicker` | `Group`，每段一个 `SpinButton`；面板的列是 `ListBox`、格子是 `ListBoxOption` | 值和范围、`selected`、`disabled`、`invalid` | `Increment`、`Decrement`、`SetValue`、`Click` |
| `ColorPicker` | 触发元素是 `Button`（名字带十六进制值）；面板里饱和度和明度是 `Group` 里的两个 `Slider`，色相、不透明度各一个 `Slider`，十六进制是 `TextInput`，常用色、色板是 `RadioGroup` | 值和范围、`toggled`、`has_popup=Dialog` | `Click`、`Increment`、`Decrement`、`SetValue` |
| `Rating` | `RadioGroup`，每颗星是 `RadioButton` | 值（“3 / 5”）、`toggled`、`position`/`size`、`disabled` | `Click` |
| `HoverCard` | 触发元素（触屏是 `Button`，其余是 `Group`）；卡片是非模态 `Dialog` | `has_popup=Dialog`、`expanded` | `Expand`、`Collapse`、关闭手势 |
| `Carousel` | `Region`（值是“第 N 张，共 M 张”），页是 `Group`（不是当前页的隐藏），指示点是 `TabList`、`Tab` | `selected`、到头时 `disabled`；不在自动播放时是 `Polite` 实时区域 | `Click`、`Increment`、`Decrement`、“暂停 / 继续自动播放”自定义动作 |
| `Chart`、`PieChart` | `Figure`（名字是标签或图表种类，说明是数据摘要）；绘图区是 `Group`，图例项是 `CheckBox` | 图例 `toggled` | `Click`，绘图区可聚焦 |
| `Settings` | 页面列表是 `TabList`、`Tab`，内容是 `TabPanel`；设置项是 `a11y_field()`，标题和说明给里面的控件：`Switch`、`CheckBox`、`ComboBox`（值是当前选项）、`SpinButton` | 控件各自的状态、`disabled` | 控件各自的动作 |
| `NotificationCenter` | `Group`，卡片是 `Status` / `Alert`（实时区域设为 `Off`） | | 关闭手势、关闭按钮，推送时公告（只读一遍） |
| `DockArea` | `TabList`、`Tab`、`TabPanel`、`Splitter`、停靠区 `Group` | `selected`、`position`/`size` | `Click`；分隔条 `Increment`、`Decrement`（16 像素），移动面板后公告 |

名字可以改的组件：`Stepper`、`Rating`、`TimeField`、`TimePicker`、`Carousel` 的 `a11y_label`。

**还没有接入语义的 kit 组件**（读屏里只有它们自带的文字、点击元素按框架的自动推导）：
`Tag`/`Kbd`/`Badge`（只给图标标了装饰，文字照常出现）。

### 示例

滑块（和键盘上下键共用同一个“调一档”函数）：

```moonbit
fn Slider::step(self : Slider, delta : Double, cx : @ui.Context[Slider]) -> Unit { ... }

root
.a11y_role(Slider)
.a11y_label(self.label)
.a11y_range(self.value, min=self.min, max=self.max, step=self.step)
.a11y_orientation(Horizontal)
.a11y_on_increment(cx.handler((this, _, cx) => this.step(this.step_size, cx)))
.a11y_on_decrement(cx.handler((this, _, cx) => this.step(-this.step_size, cx)))
.a11y_on_set_numeric_value(cx.listener((this, v, _, cx) => this.set_value(v, cx)))
```

对话框（`Positioner`、`deferred` 里的内容）：

```moonbit
deferred(
  div().id("confirm").a11y_role(Dialog).a11y_label("确认删除").a11y_modal()
    .a11y_on_dismiss(cx.handler((this, _, cx) => this.cancel(cx)))
    .child(...)
)
```

表单字段：

```moonbit
div().id("email-field").a11y_role(Group).a11y_field()
  .a11y_labelled_by(["email-label"])
  .a11y_required()
  .child(div().id("email-label").a11y_role(Label).child("邮箱"))
  .child(email)  // TextInput 实体，读作“邮箱，必填”
```

## 宿主接入协议

### 生命周期

```moonbit
// 读屏激活时
let subscription = window.observe_accessibility(event => {
  match event {
    Tree(update) => /* 翻译成平台节点，见下 */
    Announcement(text, politeness) => /* 平台公告 */
  }
})
// 读屏关闭时
subscription.unsubscribe()
```

- 第一个订阅者（或占用者，`Window::retain_accessibility`）出现时，窗口整体重绘一帧并
  开始生成。宿主要让这一帧画出来（`on_invalidate` 回调里请求重绘，和平时一样）。
- 第一次回调的 `TreeUpdate::tree()` 有值，包含整棵树；之后每帧只包含变化的节点（新增的，
  属性或子节点列表变了的），不变的节点不发。节点消失体现在父节点的 `children` 里不再有它。
  节点、焦点都没变的帧不回调。订阅时窗口已经有树的话，立刻补发一份完整的树。
- 取消订阅后没有订阅者和占用者了，语义数据全部释放。
- 按需拉取的宿主（不要事件）调用 `retain_accessibility`，再随时查询：
  `accessibility_tree()`（完整的树）、`accessibility_node(id)`、`accessibility_nodes()`
  （前序）、`accessibility_focus()`、`accessibility_root()`、`accessibility_is_reachable(id)`。

### 线程

所有接口都只能在 UI 线程（跑 `App` 事件循环的线程）调用。MoonBit 的引用计数不是原子的，
节点对象不能交给别的线程。平台的无障碍回调不在 UI 线程时（UIA、AT-SPI、Android 的部分
回调）：宿主在订阅回调里把更新拷成自己的数据（逐属性读，或 `TreeUpdate::to_json()`），
读屏的查询在自己的拷贝上回答；读屏发来的动作排回 UI 线程，再调用
`perform_accessibility`。订阅回调在 `Window::draw` 末尾同步执行，在 `App::update` 里：回调
里不要再画帧。`announce` 的公告在调用时立刻回调。

### 数据格式

- `NodeId` 是 64 位整数，根节点（窗口）是 0。`TreeUpdate::to_json()` 和
  `ActionRequest::from_json(...)` 给出 AccessKit 的标准 JSON 格式，跨 FFI 传递用。
- `bounds` 是窗口逻辑坐标（左上角为原点，含变换后的包围盒），所有节点的 `transform` 都没设，
  宿主乘窗口缩放换成设备像素，再换成屏幕坐标。树上的祖先（滚动容器等）裁掉的部分不收缩，
  容器上有 `clips_children` 标记，由宿主处理。只有 `overflow_hidden`、没有语义的容器不进树，
  它裁掉的部分已经从 `bounds` 里去掉，整个被裁掉的节点是贴着裁剪边的空矩形。
- 节点上 `hidden` 是被隐藏的最外层节点，宿主当作不存在，连同子树。
- 根节点（窗口）的名字是 `Window::set_title` 设的标题。
- `TreeInfo` 里 `toolkit_name` 是 `"Moonbow"`。

### 动作映射

宿主把平台的动作换成 `ActionRequest(action, TreeId::root(), node_id)`（有参数时
`set_data`），调用 `Window::perform_accessibility(request)`，返回有没有元素处理（`false`
时宿主向读屏报告动作失败）。也可以直接调用
`Window::perform_accessibility_action(id, action, data=...)`。

| 平台动作 | 框架动作 |
|---|---|
| macOS `AXPress`、iOS `accessibilityActivate`、Android `ACTION_CLICK`、UIA `Invoke`/`Toggle`/`SelectionItem` | `Click` |
| `AXFocused` 设为真、Android `ACTION_FOCUS`、UIA `SetFocus` | `Focus` |
| `AXIncrement`/`AXDecrement`、iOS `accessibilityIncrement/Decrement`、UIA `RangeValue` 的小步 | `Increment`/`Decrement` |
| `AXValue` 设值、Android `ACTION_SET_TEXT`/`ACTION_SET_PROGRESS`、UIA `Value.SetValue`/`RangeValue.SetValue` | `SetValue`（`Value` 或 `NumericValue`） |
| `AXSelectedTextRange` 设值、Android `ACTION_SET_SELECTION`、UIA `TextPattern` | `SetTextSelection` |
| `AXScrollToVisible`、Android `ACTION_SHOW_ON_SCREEN`、UIA `ScrollItem.ScrollIntoView` | `ScrollIntoView` |
| iOS `accessibilityScroll`、Android `SCROLL_FORWARD/BACKWARD`、UIA `Scroll.Scroll` | `ScrollUp/Down/Left/Right`（`ScrollUnit`） |
| UIA `ExpandCollapse`、Android `ACTION_EXPAND/COLLAPSE` | `Expand`/`Collapse` |
| macOS `AXCancel`、iOS `accessibilityPerformEscape`、Android `ACTION_DISMISS`，没有目标节点时 | `Window::dismiss_accessibility()` |
| 节点上的自定义动作 | `CustomAction`，`ActionData::CustomAction(id)` |
| macOS `AXShowMenu`、长按 | `ShowContextMenu`（元素用 `a11y_on_action` 登记才处理） |

### 焦点同步

- 键盘焦点变化后下一帧的 `TreeUpdate::focus` 就是新的焦点节点；宿主据此通知平台
  （`AXFocusedUIElementChanged`、UIA `AutomationFocusChanged`、AT-SPI `focus:`）。
- 读屏的虚拟光标和键盘焦点是两回事：读屏光标的移动由平台处理，不发给框架。读屏
  要求聚焦（`Focus`）时才移动键盘焦点。

### 查询用的节点信息

宿主逐属性读 `Node`：`role()`、`label()`、`value()`、`description()`、`tooltip()`、
`toggled()`、`is_selected()`、`is_expanded()`、`is_disabled()`、`numeric_value()` 及范围、`bounds()`、
`children()`、`labelled_by()`、`live()`、`level()`、`scroll_y()` 等，`node_actions(node)` 给出支持的动作。
文本框的 `text_selection()` 的位置指向它的 `TextRun` 子节点，序号按字形簇。

## 平台对照表

kit 和 `ui` 用到的语义属性和动作在各宿主里怎么映射。状态词（“当前页”“部分选中”……）由
`internal/a11y` 提供（en、zh、zh-Hant，按 `window.locale()`），只用在平台没有原生属性的地方；
名字、值里已经写了的词不重复读。

### 原生宿主（已接）

“词”表示拼进状态说明：Android 是 `stateDescription`，iOS 是 `accessibilityValue`（分组接在名字后），
鸿蒙是 `accessibilityDescription`，macOS 接在名字后（静态文字接在值后）。

| 属性 | Android | iOS | 鸿蒙 | macOS |
|---|---|---|---|---|
| `aria_current` | 词 | 词 | 词 | 词 |
| `has_popup` | `setCanOpenPopup` + 词（`Spinner` 不加词） | 词 | 词（`Select` 不加） | `AXMenuButton` / `AXPopUpButton`，其余种类用词 |
| `expanded` | 只给相反方向的 `ACTION_EXPAND/COLLAPSE`，API 36 加 `setExpandedState`；没有动作时词 | iOS 18 `accessibilityExpandedStatus`，以下用词 | 词 | `AXExpanded`；树节点 `AXDisclosing` |
| `toggled` | `setChecked`（API 36 有部分选中），状态说明非空时补“开 / 已选中”；混合态加词 | 开关、切换按钮 `ToggleButton` + 1/0；复选框 `Selected` / “未选中”；混合态词 | `checkable`、`checked`；混合态不报可勾选，用词 | `AXValue` 0/1/2；切换按钮 `AXCheckBox/AXToggle`；菜单项用词 |
| `selected` | `setSelected` | `Selected` | `selected` | `AXSelected` |
| 标题级别、树层级 `level` | `setHeading` + 词 | 标题用 `UIAccessibilityTextAttributeHeadingLevel`，其余用词 | 词 | 标题 `AXValue`；树节点 `AXDisclosureLevel` |
| `busy` | 词 | `UpdatesFrequently` + 词 | 词 | 不定进度 `AXBusyIndicator`，其余用词 |
| `invalid`、错误说明 | `setContentInvalid` + 词，控件的 `described_by` 进 `setError` | 词，控件的说明进提示 | 词，控件的说明进 `accessibilityDescription` | 词，控件的说明进 `AXHelp` |
| `required` | API 36 `setFieldRequired`，以下用词 | 词 | 词 | `AXRequired` |
| `read_only` | 不可编辑 + 词 | 词 | 不可编辑 + 词 | 不可设 `AXValue` + 词 |
| 位置 `position` / `size` | `CollectionItemInfo`，父节点补 `CollectionInfo` | 词（标签页由 `TabBar` 报） | `currentItemIndex`、`itemCount` | 词（单选、标签页、菜单项由容器报） |
| 排序 `sort` | 词 | 词 | 词 | `AXSortDirection` |
| 多选 | `CollectionInfo` 选择模式 | 词 | 表格 `GridInfo.selectionMode`，其余用词 | 词 |
| `state_description` | `stateDescription` | 值 | 说明 | 有值时 `AXValueDescription`，否则词 |
| 表格行列 | `CollectionInfo` / `CollectionItemInfo`（含表头标记） | `DataTable` 容器、行列范围、表头 | `GridInfo`、`GridItemInfo`（含表头） | `AXRows`、行列数、行列范围、按行列取单元格 |
| `labelled_by` | `setLabeledBy` | 解析成名字 | 解析成 `accessibilityText` | `AXTitleUIElement` |
| `controls`、`modal` | 模态对话框给面板标题 | 框架已隐藏下层 | 框架已隐藏下层 | `AXLinkedUIElements`、`AXModal` |
| `live` | `liveRegion`（不另发公告） | 框架公告 | 框架公告 | 框架公告 |

### Windows、Linux、Web（由各自宿主接入）

| 属性 | UIA | AT-SPI | ARIA |
|---|---|---|---|
| `aria_current` | `AriaProperties` 里 `current=page\|step`，或 `ItemStatus` 放词 | 对象属性 `current` | `aria-current` |
| `has_popup` | `AriaProperties` `haspopup` | `STATE_HAS_POPUP`、属性 `haspopup` | `aria-haspopup` |
| `expanded` | `ExpandCollapse` 模式 | `STATE_EXPANDABLE` / `EXPANDED` | `aria-expanded` |
| `toggled` | `Toggle` 模式（`Indeterminate`） | `CHECKED` / `INDETERMINATE` | `aria-checked` / `aria-pressed`（含 `mixed`） |
| `level` | `HeadingLevel`、`Level` | 属性 `level` | `aria-level` |
| `busy` | `ItemStatus` | `STATE_BUSY` | `aria-busy` |
| `invalid`、错误说明 | `IsDataValidForForm` + `FullDescription` | `STATE_INVALID_ENTRY` + `ERROR_MESSAGE` 关系 | `aria-invalid` + `aria-errormessage` |
| `required`、`read_only` | `IsRequiredForForm`、`Value.IsReadOnly` | `STATE_REQUIRED`、`READ_ONLY` | `aria-required`、`aria-readonly` |
| 位置 | `PositionInSet`、`SizeOfSet` | 属性 `posinset`、`setsize` | `aria-posinset`、`aria-setsize` |
| 排序 | `ItemStatus` | 属性 `sort` | `aria-sort` |
| 多选 | `Selection.CanSelectMultiple` | `STATE_MULTISELECTABLE` | `aria-multiselectable` |
| `state_description` | `ItemStatus` | 属性 `valuetext` | `aria-valuetext` / 说明 |
| 表格行列 | `Grid` / `GridItem` 模式 | `Table` / `TableCell` 接口 | `aria-rowcount`、`aria-rowindex`、`aria-colindex`…… |
| `labelled_by` | 没有自己的名字时拼成 `Name`；另给 `LabeledBy` | `Name`；关系 `LABELLED_BY` / `LABEL_FOR` | `aria-labelledby` |
| `controls` | `ControllerFor` | 关系 `CONTROLLER_FOR` | `aria-controls` |
| `modal` | 对话框的 `Window.IsModal`、`IsDialog` | `STATE_MODAL` | `aria-modal` |

Web 一列未核对。

### 动作

| 框架动作 | Android | iOS | 鸿蒙 | macOS |
|---|---|---|---|---|
| `Click` | `ACTION_CLICK` | 激活 | `CLICK` | `AXPress` |
| `Focus` / `Blur` | `ACTION_(CLEAR_)FOCUS` | 激活（没有点击时） | 文本框 `CLICK` | 设 `AXFocused` |
| `Increment` / `Decrement`（任何角色） | `SCROLL_FORWARD/BACKWARD`，类名当 `SeekBar` | `Adjustable` | `SCROLL_FORWARD/BACKWARD`，类型当 `Slider`（步进器 `Counter`） | `AXIncrement/Decrement` |
| `Expand` / `Collapse` | `ACTION_EXPAND/COLLAPSE` | 激活；能点的节点另给自定义动作 | `CLICK`（没有 `Click` 时） | 设 `AXExpanded` / `AXDisclosing` |
| `SetValue` | `SET_TEXT`、`SET_PROGRESS` | 未接（读屏不会发） | `SET_TEXT`（仅文字） | 设 `AXValue` |
| 选区、替换 | `SET_SELECTION`、按粒度移动 | 未接 | `SELECT_TEXT`、`SET_CURSOR_POSITION` | 未接 |
| `ScrollUp/Down/Left/Right` | 滚动动作 | `accessibilityScroll` | `SCROLL_FORWARD/BACKWARD` | 未接 |
| `ScrollIntoView` | `SHOW_ON_SCREEN` | 读屏光标移到时 | 未接 | `AXScrollToVisible` |
| `ShowContextMenu` | `LONG_CLICK` | 自定义动作 | `LONG_CLICK` | `AXShowMenu` |
| 自定义动作 | 自定义动作 | 自定义动作 | 未接（ArkUI 没有） | `NSAccessibilityCustomAction` |
| 关闭 | `ACTION_DISMISS` | 双指搓擦、自定义动作 | 系统返回手势（见下） | `AXCancel` |

鸿蒙没有读屏的“关闭”动作：读屏开着时系统返回先关最上层可关闭的弹层（`dismiss_accessibility`
返回 `true` 才算处理），没有时照常返回。

## 测试

`testing/semantics.mbt` 提供：

```moonbit
@testing.run(setup=@showcase.bind_counter_keys, t => {
  let counter = t.mount(@showcase.Counter::new)
  // 只用读屏看得到的东西找按钮；语义点击调用 on_click，和鼠标点击走同一份回调
  t.semantic_tap(@testing.by_role(Button, name="加一 +"))
  assert_eq(t.read(counter).count(), 1)
  t.expect_semantic(@testing.by_role(Label, name="1"))
})
```

| 函数 | 说明 |
|---|---|
| `by_role(role, name?, exact=true)`、`by_label`、`by_semantic_value`、`semantic_focused()`、`by_semantic_predicate` | 查找条件；`.include_hidden()`、`.within(of=)`、`.at(i)` 组合 |
| `Tester::find_semantics`、`count_semantics`、`semantic`、`expect_semantic`、`expect_no_semantic`、`semantic_nodes` | 查找；默认只找读屏够得着的节点 |
| `SemanticsNode::name`、`role`、`value`、`toggled`、`is_disabled`、`is_selected`、`is_expanded`、`bounds`、`actions`、`supports`、`reachable`、`focused` | 读节点状态；`node` 字段是 AccessKit 的 `Node` |
| `Tester::semantic_action(finder, action, data?)`、`semantic_tap`、`semantic_focus`、`semantic_increment`、`semantic_decrement`、`semantic_set_value` | 执行语义动作，之后画一帧 |
| `Tester::semantics_snapshot(bounds=false)` | 语义树的文本形式，`inspect(..., content=...)` 做快照 |
| `Tester::record_semantics()` | 记录树更新和公告：`updates`、`announcements`、`last_changed()` |
| `Tester::announcements()` | 取走窗口里还没取走的读屏公告 |
| `labeled_controls()`、`image_descriptions()`、`Tester::expect_semantics_guideline`、`Tester::expect_accessible()` | 基于语义树的检查：可以操作的节点要有名字，图片要有描述或标成装饰 |

第一次用这些查询时 `Tester` 自动占住语义生成并重画一帧，不需要订阅。

`Guideline` 的 `check` 只拿得到元素检查树，所以语义树的检查是单独的
`SemanticsGuideline`，用 `expect_semantics_guideline` 或 `expect_accessible()` 运行。

## 性能

`examples/frame_bench` 的演示视图（侧栏、卡片、200 行虚拟列表，59 个语义节点），release。这里的
数据测自框架 0.13.0 及之前的演示视图，之后它改用了组件库，复测时节点数和耗时会不同。
未订阅和已订阅交替测量（各 7 轮取中位数，三次运行），再对照没有这个功能的版本（同一个
提交去掉语义层）跑同一个演示：

| 场景（每帧耗时） | 没有语义层 | 有语义层，未订阅 | 有语义层，已订阅 |
|---|---|---|---|
| 全部重画，连续 | 0.06–0.09 ms | 0.06–0.10 ms | 比未订阅多约 16 μs（62 → 78 μs） |
| 只重画根视图（缓存视图沿用），连续 | 0.05 ms | 0.05–0.07 ms | 比未订阅多 8–14 μs（10 → 18 μs） |
| 全部重画，每帧前睡 8 ms | 0.49–0.51 ms | 0.51–0.55 ms | 与未订阅的差在测量噪声内（−5 到 +123 μs） |
| 只重画根视图，每帧前睡 8 ms | 0.11–0.12 ms | 0.10–0.11 ms | 比未订阅多约 70–76 μs（0.13 → 0.21 ms） |
| 每帧改窗口宽度（整树重新布局） | 0.40–0.41 ms | 0.40–0.41 ms | — |

- 未订阅时和没有这个功能的版本在噪声内一致；窗口里的语义计数（`Window::accessibility_stats`）
  保持为 0，测试用它证明没有生成。
- 订阅后每帧多出来的开销主要是整理整棵树和与上一帧比较：这个视图每帧约 59 个条目，约
  16 μs；内容没变时 200 帧里只有第一帧发出更新，之后每帧不构建任何 AccessKit 节点（
  `nodes_built` 不增长）。缓存视图重放时要复制录下的条目，所以只重画根视图时多出来的
  比例更高。
- 滚动、动画让很多节点的边界每帧变化时，每帧的更新就包含这些节点，开销随之上升。
- 节点多的界面开销大得多，不能按上面的 59 个节点折算。`examples/table_bench`（release，
  5 轮中位数）里一张表格约 273 个语义节点，订阅后每帧多 0.25–0.45 ms（整页刷新 0.54 →
  0.88 ms，纵向滚 8 px 0.67 → 1.05 ms）；整个表格展示页每帧多 0.4–1.1 ms（1.25 →
  2.06 ms，主表纵向滚 8 px 1.34 → 2.48 ms）。未订阅时和没有语义层的版本一致。

运行：`moon run examples/frame_bench --target native --release`，输出末尾的“无障碍”几行。

## 限制

- 推迟绘制的弹层不受祖先 `a11y_exclude` 的影响（它们在整棵树之后才登记）。
- 文本框的 `TextRun` 节点只有整段文字，边界是整个输入框，没有逐字符的位置；读屏需要字符
  矩形（放大镜、点读）时宿主退回用输入法处理器给的光标位置。
- 虚拟列表（`list`、`uniform_list`）只有当前构建出来的行有节点；行的 `a11y_position`
  由使用方按行号声明。
- 自绘元素（`canvas`）没有语义，外面套一个带 `a11y_role` 和 `a11y_label` 的 `Div`。
- 滚动时容器里所有节点的边界都在变，每一帧的更新包含这些节点。
