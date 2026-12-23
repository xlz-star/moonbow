# 组件库补全（第三批）：图表、设置页、通知、停靠面板

本批在 `kit` 包里补了 gpui-component 里 kit 还没有的最后四个组件：**图表（Chart、PieChart）、设置页（Settings）、通知（Notification）、停靠面板（DockArea）**，并修好了 `ui` 里 `Div::on_hover(false)` 在鼠标直接离开窗口时发不出来的缺口。组件和 kit 里其它组件一样：用主题令牌、浅色深色、从右往左的布局、键盘操作、触屏输入（单指拖动走 `Div::on_pan`，鼠标走鼠标事件），并且都带无障碍语义。

演示页：`examples/kit_gallery/charts_demo.mbt`、`settings_demo.mbt`、`notifications_demo.mbt`、`dock_demo.mbt`。除 `@kit.setup` 外不需要登记按键：键盘处理都在元素的 `on_key_down` 里。

## 悬停离开缺口（`ui`）

`Div::on_hover(false)` 在鼠标直接离开窗口时发不出来：离开窗口没有最后一次“移出”的移动事件，监听者只在移动事件里比较“是否悬停”，而移出窗口之后的重绘又把监听者记录的“是否悬停”重置成了当前（没有悬停）的状态，离开就永远丢了。

修法：`Div::on_hover` 把比较写成一个检查函数，除了在鼠标移动时调用，还登记到窗口的“悬停检查”表里（`Window::on_hover_check`，每帧重建，缓存视图沿用时和鼠标监听者一起重放）；`Window::mouse_exited`（文件拖动的 `Exited` 也走它）在更新完悬停状态之后、重绘之前同步调用这些检查，监听者收到离开。复现测试在 `ui/hover_exit_test.mbt`（鼠标离开、悬停中重绘再离开、没有悬停的元素不发、缓存视图里的元素、文件拖动离开、触屏轻点不发）。

`kit/rating.mbt`、`kit/hover_card.mbt`、`kit/carousel.mbt` 里“渲染时检查 `window.mouse_position()`”的绕行已经去掉，改回只用 `on_hover`，它们的测试仍通过（评分的“鼠标直接离开窗口也还原”、悬停卡片的“鼠标直接离开窗口也会收起”）。

## 图表

数值映射在 `kit/chart_math.mbt`（纯函数，移植自上游 `plot` 模块并带上游的单元测试），元素在 `chart_cartesian.mbt`、`chart_pie.mbt`。

```moonbit
@kit.Chart::bar("sales")
  .categories(["一月", "二月", "三月"])
  .series(@kit.ChartSeries::new("线上", [186.0, 305.0, 237.0]))
  .series(@kit.ChartSeries::new("门店", [80.0, 200.0, 120.0]))
  .stacked(true).legend(Bottom).height(240.0)
  .on_select((index, window, app) => ...)

@kit.PieChart::new("share")
  .slice(@kit.PieSlice::new("Chrome", 275.0)).slice(@kit.PieSlice::new("Safari", 200.0))
  .donut(true).center_label("合计").pad_angle(0.03).legend(Bottom)
```

- **种类**：`Chart::line`（默认平滑曲线加数据点）、`Chart::area`（渐变填充）、`Chart::bar`（默认分组，`stacked(true)` 堆叠）、`PieChart`（饼，`donut(true)` 或 `inner_radius(0.6)` 变环）。折线和面积的 `curve` 可选 `Linear`、`Smooth`（单调三次插值，不会超出数据范围）、`Step`。
- **坐标轴和刻度**：y 轴用 nice 刻度（1、2、5 乘 10 的幂，`y_ticks` 给大概个数，默认 4），值域一定含零线，`y_min`、`y_max` 把值域撑大；堆叠按堆叠后的上下沿算，负值从零线往下堆。x 轴文字太密时每隔几个画一个。网格线、轴线、零线用主题的 `chart.grid`、`border`。
- **颜色**：系列（块）按顺序取主题的 `chart.1` 到 `chart.5`，循环，可用 `color` 覆盖。
- **图例**：`legend(Top | Bottom)`，每项可点、可聚焦（Tab、回车、空格），切换系列（块）的显示，隐藏的从刻度、堆叠、提示气泡和百分比里都拿掉。
- **提示气泡**：鼠标移动或悬停时跟着最近的类别（饼图是指针下的那一块，悬停的一块往外鼓出来）；轻点或点击固定一个类别，再点同一个取消（触屏没有悬停）；触屏单指划过固定的类别跟着手指（`on_pan`）。气泡是普通元素，有标题（类别名）、色块、系列名、值。鼠标直接离开窗口也收起。
- **键盘**：图表是一个 Tab 停靠点，左右方向键换类别（从右往左对调）、Home、End 到头尾、Esc 取消；换类别时用 `Window::announce` 朗读（“二月，桌面端 305，移动端 200”，分隔符按界面语言）。
- **进场动画**：折线、面积从起点往终点展开（从右往左时从右边），柱子从零线长出，饼图沿顺时针扫出，700 毫秒；系统开了“减少动态效果”或 `animate(false)` 时第一帧就是终态。
- **无障碍**：根节点是 `Image` 角色，名字是 `label`（没有时是图表种类，随语言变），说明是数据摘要：种类、系列数、类别数、类别范围、每个系列的最小最大值（饼图：每块的名字、值、百分比）。图例项是 `CheckBox`。
- **从右往左**：x 轴反过来（第一个类别在右）、y 轴在右边，并排的柱子第一根在右边，图例跟着方向。
- `value_format` 改数字写法（默认整数不带小数、其余最多两位小数，不分组）；`on_select(序号)` 在用户选中类别（块）时调用；`refine` 追加根元素样式。
- 公开的纯函数：`ChartLinear`、`ChartBand`、`ChartPoint`（比例尺）、`chart_nice_ticks`、`chart_nice_extent`、`chart_stack`、`chart_pie_arcs`、`chart_arc_contains`、`chart_arc_centroid`、`chart_arc_path`、`ChartPlot`（绘图区几何）、`chart_y_extent`、`chart_format_number`、`chart_format_value`、`chart_monotone_slopes`。

## 设置页

```moonbit
let state = cx.new_entity(@kit.SettingsState::new)
@kit.Settings::new("prefs", state)
  .section(@kit.SettingSection::new("通用")
    .page(@kit.SettingPage::new("外观").icon(Settings)
      .group(@kit.SettingGroup::new().title("主题")
        .item(@kit.SettingItem::new("dark", "深色模式", @kit.SettingField::switch(dark, (v, w, a) => ...))
          .description("关闭后使用浅色主题").keywords(["night"])))))
```

- 结构：`Settings` 加若干 `SettingSection`（页面列表里的分区标题）或直接 `page`；页面 `SettingPage`（标题、说明、图标）里是 `SettingGroup`（标题、说明），分组里是 `SettingItem`（标题、说明、关键词、禁用、`vertical`、重置）。状态在 `SettingsState` 实体里（选中的页面、搜索框、滚动），每帧由 `Settings` 把页面内容交给它。
- 控件 `SettingField`：`switch`、`checkbox`、`choice`（下拉菜单）、`stepper`（减、数字、加）、`input`（调用方创建的 `TextInput` 实体）、`element`（任意元素）。值由调用方保存，变了调用回调再重画。
- 搜索：按标题、说明、关键词和分组标题过滤（`setting_matches`，忽略大小写和首尾空白），没有匹配的页面从列表里消失，清掉搜索词后回到原来选的页面；分组标题匹配时整组留下；没有匹配显示“没有找到结果”。搜索框里 Esc 先清掉搜索词，空了才交给外层。
- 重置：设置项给 `on_reset(dirty, reset)`，`dirty` 为真时显示“重置”按钮。
- 键盘：焦点在页面列表时上下方向键、Home、End 换页，Tab 走页面、搜索框、控件。
- 无障碍：页面列表 `TabList`、页面 `Tab`（选中、n/共 m），内容 `TabPanel`，分组 `Group`。设置项的标题和说明直接读在控件上：开关 `Switch`、复选框 `CheckBox`、选择 `ComboBox`（带当前值，能展开）、步进器 `SpinButton`（范围、增减动作）。自定义控件自己有名字时，设置项是以标题命名的 `Group`。
- 从右往左：页面列表在右边，设置项的标题在右、控件在左。
- 窄屏：组件自身的宽度小于 `sidebar_width` 加 320 像素时（默认 540，例如手机竖屏、窄对话框）改成单栏：搜索框和页面列表在上面，页面折行排，不显示分区标题，和内容一起滚动。焦点在页面列表时左右方向键也能换页，从右往左时对调。应用不需要自己判断窗口宽度。

## 通知

```moonbit
let center = cx.new_entity(@kit.NotificationCenter::new)
// 根视图 render 的末尾加一层：
root.child(@ui.view(center))
// 推送（任何地方）：
center.update(app, (c, cx) => ignore(c.push(
  @kit.Notification::success("文档已同步").title("已保存").action("撤销", (w, a) => ...), window, cx)))
```

- 四种：`info`、`success`、`warning`、`error`；标题、正文、操作按钮（`action`，有按钮的不自动消失）、关闭按钮（`closable`）、`on_click`、`on_close`、`id`（同编号再推送是更新）、`placement`（八个锚点，默认 `TopRight`，按终点边理解，从右往左时对调）、`autohide`、`duration`（默认 5000 毫秒）。
- 窄窗口：同一边的几列会互相盖住时（一列宽 380，例如手机上同时有 `TopCenter` 和 `TopRight` 的通知）并成一列，放在其中最早那条的位置。
- 通知列挡住下面的元素，点在卡片上不会触发它后面的按钮。
- 自动消失：鼠标停在某一列通知上时，这一列所有通知暂停计时，移开（含鼠标直接离开窗口）后按剩下的时间继续（至少 1 秒）。
- 动画：进场 400 毫秒从边上滑入并淡入，离场 200 毫秒淡出；“减少动态效果”时直接出现、消失。
- 读屏：推送时写入 `Window::announce`（按界面语言，“信息：标题。正文”，警告、错误用 `Assertive`）；卡片是 `Status`（信息、成功）或 `Alert`（警告、错误）角色，实时区域显式设成 `Off`，同一条只读一遍；读屏的关闭手势关闭最上层的通知。
- 键盘：Tab 到关闭按钮和操作按钮；焦点在卡片里按 Esc 关闭。触屏：卡片上单指横向拖动（`on_pan`）跟手，拖过 80 像素或甩得够快就关闭。
- `NotificationCenter` 的方法：`push`、`dismiss`、`clear`、`count`、`ids`。

## 停靠面板

```moonbit
let state = cx.new_entity(@kit.DockState::new)
state.update(app, (s, cx) => {
  s.register(@kit.DockPanel::new("files", "文件", (w, a) => files_view()).icon(Folder))
  s.set_center(@kit.dock_tabs(["editor", "preview"]), cx)
  s.set_dock(Left, @kit.dock_tabs(["files", "outline"]), cx, size=240.0)
  s.on_change(json => save(json))
})
@kit.DockArea::new("dock", state)
```

- 区域：中心、左、右、下。左右是起点边、终点边（从右往左对调）；各有像素尺寸，可以折叠成窄边条（点上面的按钮展开）；没有面板的停靠区不画。每个区是一棵窗格树：Tab 组（一串面板加当前页）和拆分（沿一个方向排开，孩子有占比）。`dock_tabs`、`dock_split` 描述初始形状。
- 调整尺寸：拖动停靠区和中心之间、拆分的孩子之间的分隔条（鼠标；触屏单指拖动）；停靠区最小 120 像素，中心至少留 160 像素（另一侧停靠区也算在内）；分隔条是 Tab 停靠点，方向键移动 16 像素（Shift 64）。
- 窄窗口：左右两侧按比例收窄到最小 120 像素，给中心留出 160 像素，存下来的尺寸不变。区域宽度连两侧的最小尺寸加中心都放不下时（不到 412 像素，例如手机竖屏），展开一侧会收起另一侧。
- Tab 面板：点标签切页；拖动标签（鼠标按住移动超过 4 像素，触屏单指拖动）重排，拖到别的组的标签栏里插进去，拖到内容区边缘 1/4 的范围里在那一边拆出新组，拖到中间追加到组末尾；拖动时画落点提示和跟手的标签，Esc 取消。落点判定是纯函数 `dock_drop_zone`。
- 标签栏放不下时用滚轮或触控板横向滚动。换页或栏宽变化时，当前标签整个露出，旁边的标签露出一截；触屏点露出来的那一截就能换过去（在标签上单指拖动是移动标签，不是滚动）。
- 关闭：标签上的关闭按钮（`DockPanel::closable`）；关掉的面板仍登记着，`show_panel(id, 位置)` 可以再打开。
- 键盘：每个组当前页的标签是 Tab 停靠点（漫游焦点），左右方向键换页（从右往左对调），Alt 加左右方向键移动标签。
- 序列化：`DockState::to_json` / `restore`，`on_change` 在每次布局变化后收到新的 JSON；格式见 `DockModel::to_json`。恢复时没登记的面板丢掉，空组规整掉，JSON 不合法时抛 `DockLayoutError`、布局不变。
- 无障碍：标签栏 `TabList`（名字是停靠区名）、标签 `Tab`（选中、n/共 m）、内容 `TabPanel`、分隔条 `Splitter`（方向）、停靠区 `Group`；面板移动后公告“某某已移到某处”。
- 布局树的编辑、规整和序列化是纯数据（`DockModel`、`PaneNode`），在 `kit/dock_layout.mbt`，测试移植自上游 `dock/layout` 的编辑和规整测试。

## 文字

图表、设置页、通知、停靠面板的默认文字（种类名、读屏摘要、通知的种类和关闭按钮、重置按钮、停靠区名称……）都在 `KitStrings` 里，随界面语言切换，见 `docs/i18n.md`。图表的数值写法由 `value_format` 决定，不随语言变。

## 演示页

四个演示视图在展示页的“图表”“设置页”“通知”“停靠面板”四页。

## 与 gpui-component 的不同

差异都写在各文件头的注释里，要点：

- **图表**：数据是类别数组加系列，不是泛型数据加取值闭包；没有雷达、K 线、桑基图；一种图表一个元素，不混画；数字默认不本地化；提示气泡是元素。
- **设置页**：值由调用方保存（上游用泛型字段包装读写）；选择用下拉菜单、数字用步进器；没有 `reveal_item`、分组卡片的多种外观、侧栏拖动改宽。
- **通知**：没有系统通知中心投递、没有“堆叠展开”、内容是标题加正文加操作按钮（不支持任意内容元素）。
- **停靠面板**：占比（`Double`）代替像素；面板只有编号，没登记的恢复时丢掉（上游保留负载）；JSON 格式自己定，不兼容上游的 `DockAreaState`；没有缩放（zoom）、锁定、标签栏溢出滚动、标签右键菜单。

## 未完成与风险

- 图表的数字没有本地化（千分位、小数点符号），要本地化用 `value_format`；x 轴类别名太长时只会隔几个画一个，不会换行或旋转。
- 停靠面板拖动的落点只在可见的 Tab 组之间选；折叠的停靠区不接收拖放；拖动期间不自动滚动标签栏（没有标签栏滚动）。
- 通知中心是一层覆盖层，画在应用根视图里的位置决定它和对话框的上下层关系：放在 `Root` 里面的应用内容之后，对话框（`Root` 的图层）仍然盖在它上面。
