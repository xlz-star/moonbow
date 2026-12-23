# 组件库补充（一）：导航、布局与数据组件

移植自 [gpui-kit](https://github.com/longbridge/gpui-kit) 的十个组件：**Tree、Form、Command、Sidebar、Toolbar、TitleBar、StatusBar、Breadcrumb、Pagination、Avatar**。都在 `kit` 包里，主题令牌、浅色深色、从右往左、键盘操作、触屏输入都和现有组件一致。每个文件开头的注释写明了和上游的差异。

演示页：`examples/kit_gallery/navigation_demo.mbt`（侧边栏、面包屑、分页、工具栏、状态栏、标题栏、头像）、`examples/kit_gallery/data_demo.mbt`（树、表单、命令面板）。

## 按键登记

这些组件的按键都由 `@kit.setup(app)` 登记（应用启动时、打开窗口前调用一次），不需要另外调用别的函数。各组件的按键带自己的 `key_context`，离焦点越近越优先：

| 组件 | 按键（上下文） |
|---|---|
| Tree | 上下、左右、Home、End、回车、Shift+上下、Cmd/Ctrl+A（`KitTree`） |
| Form | 回车提交（`KitForm`，只在 `Form::state` 关联了状态时生效） |
| Sidebar | 上下移动焦点，左右展开、收起子菜单（`KitSidebar`） |
| Toolbar | 左右在工具栏的控件间移动焦点（`KitToolbar`） |
| Command | 复用 `List` 的按键 |
| Breadcrumb、Pagination、TitleBar、StatusBar、Avatar | 无（回车、空格走按钮的 `KitButton` 上下文） |

单独用某个组件的按键绑定时，`tree_bindings()`、`form_bindings()`、`sidebar_bindings()`、`toolbar_bindings()` 返回它们的 `KeyBinding` 数组。

## Tree

```moonbit
let state = cx.new_entity(tcx => {
  let s = @kit.TreeState::new(tcx, multiple=true)
  s.set_items([@kit.TreeItem::new("src", "src").expanded(true).child(@kit.TreeItem::new("src/a", "a.mbt"))], tcx)
  s
})
// 画：
@kit.Tree::new(state).id("files")
```

- 数据：`TreeItem`（引用类型，编号在整棵树里唯一；`expanded`、`disabled`、`folder`、`icon`），状态：`TreeState`（拍平的可见行、选中、滚动），元素：`Tree`（`id`、`item` 自定义行、`scroll_bounce`、`refine`）。
- 虚拟化：只构建看得见的行（`uniform_list`），行高固定（`TreeState::new(row_height=)`，默认 28）。
- 选中按节点编号保存，折叠、展开、重新加载后跟着节点走。`selected_index`、`selected_indices`、`selected_ids`、`selected_item`、`set_selected_index(es)`、`set_selected_item`（会展开祖先）、`reveal_item`、`scroll_to_item`、`toggle_expand`。
- 多选：Cmd/Ctrl 点击增减、Shift 点击选范围、Shift+上下方向键扩选、Cmd/Ctrl+A 全选；带修饰键的点击不展开文件夹。禁用的节点从不算选中。
- 懒加载：`TreeItem::folder(true)` 让空节点也是文件夹；用户展开时收到 `Expanded(id)`，应用 `set_loading(id, true)` 后取数据，再 `set_children(id, 子节点)`。
- 事件（`TreeState::events()`）：`Expanded(id)`、`Collapsed(id)`、`SelectionChanged`、`Confirmed(id)`（回车）。

## Form

排版（`Form`、`FormField`）和校验（`FormState`、`FormRule`）可以分开用。

```moonbit
let form = cx.new_entity(fcx => {
  @kit.FormState::new(fcx)
  .with_field("email", rules=[@kit.FormRule::required(), @kit.FormRule::email()])
})
let email = form.update(app, (s, fcx) => s.new_input("email", window, fcx, placeholder="邮箱"))
// 画：
@kit.Form::horizontal().state(form)
  .child(form.read(app).field("email").label("邮箱").description("只用来回复").child(email))
  .footer(@kit.Button::new("ok").label("提交").on_click((w, a) => form.update(a, (s, c) => ignore(s.submit(w, c)))))
```

- `Form`：`label_layout(Vertical | Horizontal)`、`label_width`、`columns`（按栏数排行）、`with_size`、`footer`（靠终点边）、`state`（焦点在表单里按回车提交）。
- `FormField`：`label`、`description`、`error`（取代说明，危险色加图标）、`required`（星号）、`visible`、`label_indent`、`align`、`col_span`。
- 规则：`required`、`accepted`、`min_length`、`max_length`、`email`、`number`、`min_value`、`max_value`、`matches`、`custom`、`custom_with`（可读别的字段）。除必填外空值都通过；第一条不通过的给出错误。
- 错误什么时候显示：字段失去焦点后，或提交过之后；碰过的字段每次改动重新校验。
- `FormState`：`value`、`set_value`、`set_bool`、`touch`、`error`、`validate`、`submit`（有错发 `Invalid`、焦点到第一个出错的输入框；全对发 `Submitted`）、`reset`、`is_valid`、`is_dirty`、`bind_input`、`new_input`、`field`。
- 内置规则的错误文字在显示时按所在位置的语言取，切换语言后已经显示的错误跟着换。`FormState::error(name)` 给出 `FormError?`（`Required`、`MinLength(3)`、`MinValue(18.0)`、`Message(应用给的文字)`……），要文字用 `error.text(window.locale())`；规则的 `message=` 和自定义规则给的文字原样显示。

## Command

建在 `searchable_list` 上（`ListState` + `SearchableListAdapter`）：搜索框、虚拟列表、分组标题、空状态都是现成的。

```moonbit
let state = cx.new_entity(ccx => @kit.CommandState::new([
  Group(@kit.CommandGroup::new().label("文件")
    .item(@kit.CommandItem::new("新建文件").icon(FileText).action(new_file, context="Editor").keywords(["create"]))),
], window, ccx))
@kit.Command::new(state).placeholder("输入命令…").max_h(300.0)
```

- 默认模糊搜索（字符按顺序出现即匹配，空白忽略，连续子串优先标出）；`Command::fuzzy(false)` 退回“含有搜索词”。名字和关键词都参与匹配。
- `CommandItem`：`icon`、`action`（确认时派发，右边显示它绑定的快捷键）、`shortcut`（手写）、`on_select`、`checked`、`disabled`、`keywords`、`child`（自定义行）。`CommandEntry`：`Item`、`Group`、`Separator`。
- 键盘：上下方向键跳过禁用的命令并绕回，回车确认，Esc 先清搜索词、再按一次发 `Cancelled`。事件：`Confirmed(序号)`、`Cancelled`。
- 放进对话框时 `Command::bordered(false)`。`CommandState::set_entries` 整体换命令表。

## Sidebar

`Sidebar::new(id)` + `SidebarGroup`（小标题、`suffix`）+ `SidebarMenu` + `SidebarMenuItem`（`id`、`icon`、`active`、`disabled`、`badge`、`suffix`、`on_click`、`children` 子菜单、`default_open`、`click_to_open`、`click_to_toggle`）+ `SidebarHeader`（页眉页脚里的一块）+ `SidebarToggleButton`。

- 折叠方式 `SidebarCollapsible`：`Icon`（宽 48，图标行悬停显示名字，徽标变小圆点）、`Offcanvas`（整个收起）、`Fixed`（不折叠）；折叠状态由调用方保存（`collapsed`）。`side(Start | End)`、`width`（默认 255）。
- 键盘：Tab 进出各行，焦点在里面时上下方向键移动，终点边方向键展开子菜单、另一个收起。

## Toolbar、StatusBar、Breadcrumb、Pagination、Avatar

- **Toolbar**：`child(Button | Toggle)` 按工具栏尺寸排（`xsmall`、`small`、`medium`），`content` 放分隔线、文字、弹性空白，`child_with` 按最终尺寸构造任意控件；焦点在里面时左右方向键移动（到头绕回，从右往左时相反），`disabled` 关掉；`ToolbarGroup` 共享尺寸。
- **StatusBar**：`left`、`right` 钉两端，`child` 放中间，中间的对齐跟着两端有没有内容走。
- **Breadcrumb**：`Breadcrumb::new(id).child(BreadcrumbItem::new(label).icon().on_click().disabled())`，最后一项是当前位置；可点的项能用 Tab、回车、空格。
- **Pagination**：`Pagination::new(id).current_page(n).total_pages(n).visible_pages(k).compact().on_click((page, w, a) => ...)`；页数多时中间收成省略号，点省略号弹出被省略的页码菜单（最多列离当前页最近的 100 页）。`pagination_items` 是公开的页码计算函数。
- **Avatar**：`Avatar::new().src(ImageSource).name("Ada Lovelace")`，没有图片用首字母（颜色按首字母固定，12 个 OkLCH 色相）、没有姓名用占位图标；`AvatarGroup`（`limit`、`ellipsis`）叠在一起。`avatar_initials` 是公开的首字母函数。

## TitleBar 与宿主接口

`TitleBar::new().child(内容).control(交互控件)`：34 高；`platform(MacOS | Windows | Linux | Plain)` 指定排布，默认按编译目标。

- macOS：起点边（物理左边）给系统红绿灯留 80 像素（全屏时 12），不画窗口按钮；
- Windows：终点边画最小化、最大化（还原）、关闭，跟着布局方向；Linux：总在物理右边；Plain：什么也不画；
- 栏上没被 `control` 占用的地方是拖动区域：按下左键并移动超过 2 像素开始拖动窗口，双击缩放。

框架的 `Window` 没有窗口移动、最小化、最大化接口，所以标题栏通过 `@ui.WindowChrome::global()`（定义在 `ui`，平台层不依赖 `kit`）的回调工作，**平台层要在创建窗口后设置它**（没设置时拖动、最小化、缩放什么也不做，关闭走 `Window::request_close`）：

| 字段 | 含义 |
|---|---|
| `start_move(window, app)` | 开始系统的窗口拖动：macOS `performWindowDragWithEvent:`；Windows 发 `WM_NCLBUTTONDOWN` + `HTCAPTION`；X11 `_NET_WM_MOVERESIZE`、Wayland `xdg_toplevel.move` |
| `minimize`、`toggle_maximize` | 最小化；最大化或还原（macOS 的 zoom） |
| `double_click` | 双击标题栏空白处，默认什么也不做；宿主一般设成同 `toggle_maximize` |
| `close` | 默认 `window.request_close()` |
| `is_maximized(window)`、`is_fullscreen(window)` | 换“还原”图标、macOS 全屏时收回红绿灯留位 |
| `can_minimize`、`can_maximize` | 窗口不支持的按钮不画（平铺式窗口管理器） |
| `traffic_light_inset` | macOS 红绿灯占的宽度，默认 80 |

窗口创建选项也要配合：macOS 标题栏透明、内容铺满整个窗口、隐藏标题（红绿灯约在 (9, 9)）；Windows、Linux 无边框窗口（保留缩放边框和阴影）。

## 默认文字

用户可见的默认文字（含读屏名字、表单错误）都在 `KitStrings` 里，随界面语言切换，可以整体或部分替换，见 `docs/i18n.md`。组件上给了文字的设置方法（`placeholder`、`a11y_label`……）时用应用给的。

## 额外的图标

`icons` 包里没有的 Lucide 图标（`user`、`panel-left-close`、`panel-left-open`）放在 `kit/nav_icons.mbt`，按 `icons` 包同样的格式就地给出，没有改 `icons` 包。
