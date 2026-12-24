# 手机滚动：下拉刷新、吸顶标题、可折叠标题栏、嵌套滚动、网格、侧滑操作

演示在组件库展示页的“手机滚动”一页（`examples/kit_gallery/scroll_demo.mbt`）。

| 能力 | 接口 |
| --- | --- |
| 下拉刷新 | `@kit.PullRefresh`、`@kit.PullRefreshState` |
| 吸顶标题 | `@ui.list`、`@ui.uniform_list` 的 `sticky_headers` |
| 可折叠标题栏、嵌套滚动 | `@kit.NestedScroll`、`@kit.NestedScrollState` |
| 虚拟网格 | `@ui.uniform_grid`、`@ui.GridState` |
| 侧滑操作 | `@kit.SwipeActions`、`@kit.SwipeActionsState`、`@kit.SwipeAction` |
| 滚到头回弹 | `@kit.ScrollBounce` |

状态（名字以 `State` 结尾的、`ScrollHandle`）由视图持有并跨帧保留，元素每帧重建。

## 滚动目标

`PullRefresh`、`ScrollBounce`、`NestedScroll` 都要知道内容的滚动位置，它们的 `target` 参数接受任何实现了 `@ui.ScrollTarget` 的值：

- `ScrollHandle`：普通滚动容器、`uniform_list`
- `ListState`：行高不一的 `list`
- `GridState`：`uniform_grid`
- `NestedScrollState`：整个嵌套滚动

`scroll_content(delta)` 滚动并返回实际用掉多少，剩下的由外层处理，所以一次位移可以跨过边界分给两边。自己写的滚动内容实现这个接口就能套上面几种元素。

## 下拉刷新

```moonbit
@kit.PullRefresh::new(self.refresh, self.list, @ui.list(self.list, style, row))
.on_refresh((_, app) => entity.update(app, (this, cx) => this.reload(cx)))

// 加载完，不论成败
self.refresh.finish(cx.app())
```

- 内容到顶后继续下拉，露出超过 64 松手就触发；刷新期间留 56 高的位置，`finish` 后收起。`extents` 改这两个数，`indicator` 换指示器。
- 内容从浮动标题栏下面滚过时（滚动区域从顶边开始，内容自己留出标题栏的高度），用 `top_inset(标题栏高度)` 让指示器从标题栏下沿露出。内容推下去的距离和阈值不变。
- 刷新期间再拉不会重复触发；手指按着时刷新完成，内容留在手指下，松手收起，也不会接着触发。第二根手指落下算取消。
- 惯性滚到顶不触发。刷新期间往上滚，先推走指示器再滚内容。
- 应用自己发起的刷新用 `PullRefreshState::start` 露出指示器。
- 触控板要报手势阶段才拖得动，目前只有 macOS 可以。Windows、Linux（经 SDL3）和浏览器里的桌面触控板只报位移，不报手指按下和抬起，分不出下拉和滚轮，不支持，应用另外放一个刷新按钮。鼠标滚轮拉不动。

## 吸顶标题

```moonbit
@ui.list(self.list, style, row, sticky_headers=[0, 13, 26])
```

`sticky_headers` 是分组标题的下标，升序。标题停在顶边，被下一组的标题推走。标题画在别的行上面，要有不透明的底色；`uniform_list` 里标题也占一个行高。读屏把它们读成标题，不要在里面再写 `a11y_heading`。

在中间增删项用 `ListState::splice(start, removed, inserted)`：看着的内容不动，正停在开头时新加在最前面的项直接看得见。

## 可折叠标题栏和嵌套滚动

```moonbit
let (target, body) = match self.tab { ... }   // 当前标签页的滚动位置和内容
@kit.NestedScroll::new(self.nested, target, body)
.header(200.0, collapsed=56.0, progress => title_bar(progress))
.bar(tab_bar)
```

- 往末尾滚先收头部再滚内容，往开头滚先把内容滚到顶再展开头部；手指和惯性都在一次位移的中间交接。
- `progress` 从 0（展开）到 1（收起），也可以随时用 `NestedScrollState::progress` 读。`pinned=false` 时收到最小高度后跟着内容滚出去。没有标签页时不写 `bar`，就是普通的可折叠标题栏。
- 每个标签页用自己的 `ScrollHandle` 或 `ListState`，切换时换 `target`，位置各自保留。
- 回弹和下拉刷新包在外面，`target` 给 `NestedScrollState`。组件自带的回弹（`kit` 的 `List`、表格、树）放在里面时自动让给外层。
- 内容里再嵌一个只能竖着滚的普通容器时，竖向滚动先归 `NestedScroll`，和 `list` 一样。

## 虚拟网格

```moonbit
@ui.uniform_grid(
  @ui.div().flex_1().min_h(0.0).p(12.0),
  self.grid,
  photos.length(),
  MinWidth(96.0),   // 或 Count(3)
  Aspect(1.0),      // 或 Fixed(120.0)
  i => photo(photos[i]),
  gap_x=8.0,
  gap_y=8.0,
)
```

只构建看得见的格子。宽度变化使列数变了时，原来的首个可见项仍在第一行；连着变几次再变回来，位置不变。`GridState::scroll_to_item` 滚到指定的格子。从右往左布局时第一列在右边。

## 侧滑操作

```moonbit
@kit.SwipeActions::new(self.swipes, mail.id, row)
.trailing([
  @kit.SwipeAction::new("delete", "删除", (id, _, app) => remove(id, app)).icon(Trash).dismisses(),
  @kit.SwipeAction::new("flag", "标记", (id, _, app) => flag(id, app)).icon(Pin),
])
```

- 一个列表共用一份 `SwipeActionsState`，同一时刻只有一行展开；点别处、点展开的内容、竖着滚动都会收起。
- 每一侧的第一个操作最靠边，拖过大半行松手直接执行它，`full_swipe(false)` 关掉。
- `dismisses` 的操作先滑出、再收起高度，然后才调用回调，应用在里面去掉数据。回调的第一个参数是行的编号：动画期间列表可能已经变了，要按编号找数据，不要用下标。动画途中这一行滚出视野也照样执行。
- `uniform_list` 的行高固定，消失的行只有滑出的动画，不收起高度。
- 从右往左布局时 `leading`、`trailing` 两侧对调。
- 触屏手势由宿主仲裁：系统返回手势（iOS 从边缘往里拖）优先，然后是横滑，最后是竖向滚动。macOS 触控板用两指横滑；Windows、Linux 和浏览器的桌面触控板不支持，原因同下拉刷新，应用另外给入口（右键菜单、悬停按钮）。

## 无障碍和减少动态效果

| 组件 | 语义 |
| --- | --- |
| `PullRefresh` | 分组带自定义动作“刷新”（`a11y_label` 改名）；另有一个看不见的“刷新”按钮节点，刷新中标成忙碌。开始和完成各公告一次 |
| `sticky_headers` | 标题是 `Heading`，二级，名字取里面的文字；被标题完全盖住的行读屏够不着 |
| `uniform_grid` | `Grid` 带总行列数，格子是 `GridCell` 带行号列号 |
| `SwipeActions` | 整行读成一个 `ListItem`，每个操作是一个自定义动作。行里有几个各自能操作的控件时用 `a11y_merge(false)` |

系统要求减少动态效果时，跟手的部分不变，松手后的弹回、展开、收起直接到位，删除不播动画。

## 文字放大

文字倍数（`App::text_scale`）运行中变了，看着的内容不动：

| 组件 | 跟着变的 | 应用要做的 |
| --- | --- | --- |
| `list` | 重新量各行高度，顶上的行和它滚出去的比例不变 | 行高由内容撑开，用 `min_h` 不用 `h` |
| `uniform_list`、`uniform_grid` | 行高变了时顶上的行、首个可见格子不变 | 行高用 `@kit.fit_text_height(window, 44.0, 20.0)` 算，第二个参数是文字行高 |
| `NestedScroll` | 高度变了时收起的进度不变 | `header` 的两个高度按倍数加高，里面的文字用 `max_text_scale` 封顶，收起后的标题栏才不会占掉小半屏 |
| `PullRefresh` | 自己写的指示器放不下时按内容长高，阈值跟着变远 | 无 |
| `SwipeActions` | 按钮按文字加宽，一侧最多占行宽的八成，再放不下的字省略；行太矮时先不画图标 | 按钮的字尽量短 |

## 宿主怎么交付抬手

触控板和 Android 的 `ScrollPhysics::Cupertino` 抬手时发 `Ended`，之后才是惯性。iOS、鸿蒙和 Android 默认的物理抬手后惯性仍是 `Moved`，停下才发 `Ended`。`ScrollBounce` 和 `PullRefresh` 在后一种平台上看原始触点数（`Window::pointer_count`）认出抬手，所以宿主要在滚动事件之前转发触点（见 `touch-and-platform-views.md` 第 1.3 节）。
