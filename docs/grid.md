# 网格布局和宽高比

`div().grid()` 按 CSS Grid 的规则排子元素，方法名沿用 GPUI 和 Tailwind。元素多到要虚拟化时仍然用 `list`、`uniform_list`，网格会给每个子元素都建节点。

```mbt nocheck
// 相册：每格至少 120 宽，一行能放几格就放几格，格子是正方形
@ui.div()
.grid_cols_auto_fill(120.0)
.gap(8.0)
.children(photos.map(photo => @ui.img(photo).w_full().aspect_ratio(1.0).object_fit(Cover)))

// 表单：第一列按最长的标签，第二列占满
@ui.div()
.grid_template_cols([Content, Fr(1.0)])
.gap_x(12.0)
.gap_y(8.0)
.items_center()
.children([label("姓名"), name_input, label("电子邮箱"), email_input])
```

## 列和行

| 方法 | 效果 |
| --- | --- |
| `grid_cols(n)`、`grid_rows(n)` | n 个等宽（等高）的格子，可以一直缩窄，不被内容撑开 |
| `grid_cols_min_content(n)`、`grid_cols_max_content(n)` | n 列，宽度按内容 |
| `grid_cols_auto_fill(最小宽度)` | 放得下几列就放几列，剩下的宽度平分；子元素不够一行时空着的列照样占位置 |
| `grid_cols_auto_fit(最小宽度)` | 同上，但子元素不够一行时撑满整行 |
| `grid_template_cols([...])`、`grid_template_rows([...])` | 逐列（逐行）给出尺寸 |
| `grid_auto_cols([...])`、`grid_auto_rows([...])` | 模板以外的列、行的尺寸，轮着用；不给时按内容 |

模板里每一项是一个 `GridTrack`：

| 写法 | CSS | 说明 |
| --- | --- | --- |
| `Fixed(80.0)` | `80px` | 逻辑像素 |
| `Ratio(0.25)` | `25%` | 容器内容宽度的比例 |
| `Fr(1.0)` | `1fr` | 按份数分剩下的空间，不会窄于内容 |
| `Content` | `auto` | 按内容，有多余的空间时平分 |
| `MinContent`、`MaxContent` | `min-content`、`max-content` | |
| `FitContent(200.0)` | `fit-content(200px)` | 按内容，但不超过这么多 |
| `MinMax(Fixed(0.0), Fr(1.0))` | `minmax(0, 1fr)` | 最小值和最大值 |
| `Repeat(3, [...])` | `repeat(3, ...)` | |
| `AutoFill([...])`、`AutoFit([...])` | `repeat(auto-fill, ...)` | 每个模板最多一个，里面至少有一个定值 |

文字的最小内容宽度是排成一行的完整宽度（和 flex 里一样），所以 `Fr(1.0)` 的列会被长文字撑开。要折行或截短，用 `grid_cols` 或者 `MinMax(Fixed(0.0), Fr(1.0))`。

## 子元素占哪几格

没有指定位置的子元素按顺序一格一格往后填。

- `col_span(2)`、`row_span(2)` 跨列、跨行，`col_span_full()`、`row_span_full()` 跨满模板。
- `col_start(2)`、`col_end(4)`、`row_start`、`row_end` 按线号指定。线号从 1 开始，n 列有 n + 1 条线；负数从末尾数，`-1` 是最后一条。
- 一行剩下的格子放不下跨列的子元素时换到下一行，留下空格子。`grid_flow_row_dense()` 回头把它们填上，这时显示的顺序可能和子元素的顺序不同，而 Tab 顺序和读屏仍按子元素的顺序。
- `grid_flow_col()` 逐列填，`grid_flow_col_dense()` 是回头填空的版本。

## 对齐

| 范围 | 横向 | 纵向 |
| --- | --- | --- |
| 每个子元素在自己的格子里 | `justify_items_start` / `center` / `end` / `stretch` | `items_start` / `center` / `end` / `stretch` |
| 只改一个子元素 | `justify_self_start` / `center` / `end` / `stretch` | `self_start` / `center` / `end` / `stretch` |
| 所有列、行整体 | `justify_start` / `center` / `end` / `between` / `around` / `evenly` | `content_start` / `center` / `end` / `between` / `around` / `evenly` |

默认两个方向都是撑满格子。`content_*` 也管 `flex_wrap` 折出来的各行。间距用 `gap`、`gap_x`、`gap_y`。

## 从右往左

应用的布局方向是从右往左时，第一列在右边，自动放置、`col_start` 和靠起点的对齐都从右边算起。`pl`、`ml`、`left` 这些物理方向的属性不变。左右不能反的网格（棋盘、数字键盘）用 `grid_direction(Ltr)` 固定，只影响这一层，里面嵌套的网格仍然跟随应用。

## 宽高比

`aspect_ratio(宽 / 高)` 在只知道一边时算出另一边，拉伸或 `w_full` 得到的宽度也算：

```mbt nocheck
@ui.div().w_full().aspect_ratio(16.0 / 9.0) // 视频区域
@ui.div().aspect_square() // 正方形，边长取格子的宽度
@ui.img(cover).w_full().aspect_ratio(1.5).object_fit(Cover)
```

宽和高都给了时不起作用。图片给了宽高比和一边以后，没加载完就占住位置，滚进可视范围才加载；不给时用原图的比例，要先读到原图的尺寸。
