# 文字缩放

系统的字号设置（iOS 的“更大字体”、Android 和鸿蒙的“字体大小”）换算成一个倍数，乘在所有文字的字号和行高上，和 Flutter 的 `TextScaler` 一样。应用写的 `text_size`、`line_height` 都是没放大的值，不用自己乘。

```moonbit
app.text_scale() // 当前倍数，1 是标准大小
app.set_text_scale(1.0) // 应用自己定，之后不再跟随系统
```

自己已经按系统字号换算过尺寸的应用要调用 `app.set_text_scale(1.0)`，否则会放大两次。

## 哪些会变

- 变：文字、输入框（占位文字、光标、选区、行数上下限）、富文本、Markdown、代码编辑器、触屏选择菜单。
- 不变：字间距，应用用 `px` 写的宽高、间距、圆角，图标，分隔线。
- `kit` 的控件在倍数大于 1 时按文字多占的高度长高，上下留白不变；表格、树、菜单的行高也一样。倍数小于 1 时控件不变矮，点按区域不缩小。
- 头像里的首字母不放大；标题栏的高度跟系统窗口按钮配套，里面的文字最多放大到 1.4 倍；月历的列宽由调用方定，数字放大到列里放得下为止。
- 表格的列宽、对话框和下拉框的宽度是应用给的，不跟着变，放不下的文字按原来的规则折行或截短。

## 限制一块界面

```moonbit
@ui.div().max_text_scale(1.0).child("不放大")
@ui.div().max_text_scale(1.5).child(toolbar) // 最多 1.5 倍
```

上限管整个子树，嵌套时取更小的那个，比当前倍数大的上限不起作用。

## 自己的控件

固定高度又放文字的控件要跟着长高。`kit.fit_text_height(window, 高度, 文字行高)` 在 `render` 里算出该多高，两个参数都是没放大的值：

```moonbit
@ui.div().h(@kit.fit_text_height(window, 36.0, 20.0)).child(label)
```

`uniform_list` 这类要求固定行高的列表也用它算行高；高度由内容撑开的不用管。

自己调用 `text_system().layout` 排版的，字号和行高从 `window.text_style().style` 取就已经乘过了；另写数值时乘上 `window.text_scale()`，它在布局和绘制期间是当前子树的生效倍数。

## 测试

```moonbit
@testing.run(text_scale=2.0, t => { ... })
t.set_text_scale(1.3) // 运行中改，等于系统设置变了
```

看大字号下的画面：`moon run examples/snapshot --target native -- out.bmp 1 kit/0 0 2`，最后一个参数是文字倍数。
