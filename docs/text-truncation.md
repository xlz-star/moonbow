# 截短文字

```mbt nocheck
@ui.div().line_clamp(2).child(summary) // 最多两行，超出时第二行末尾加省略号
@ui.div().truncate().child(title) // 一行，省略号在末尾
@ui.div().truncate().text_ellipsis_middle().child(path) // 一行，藏起中间
@ui.div().truncate().text_ellipsis_start().child(path) // 一行，藏起开头
```

这些样式由子孙的文字和富文本（`styled_text`）继承，每个文字元素各自数行。

- 不会从 emoji 组合、带声调的字母中间切开，截断处的空白去掉。截短后的文字重新塑形，阿拉伯文的词尾用词尾的字形；从右往左的段落里省略号在左边。
- 一个字都放不下时只剩省略号。
- 省略号在开头、中间只用于单行；`line_clamp` 的省略号总在末尾。原文有几段时，单行藏起末尾留第一段，藏起开头留最后一段，藏起中间两头各取一段。
- 富文本里省略号用整段的样式。`highlight`、`on_click` 的区间仍按原文的偏移写，藏起来的链接点不到。
- 读屏读到的总是完整的文字。
- 宽度、文字缩放倍数变了以后重新计算。

`line_clamp(0)` 取消祖先的限制。它和 `truncate` 一样带裁剪，在 flex 行里可以缩窄。

## 有没有被截短

```mbt nocheck
struct Row {
  title : @ui.TextHandle // @ui.TextHandle::new()，跨帧保留
}

@ui.div().truncate().child(@ui.text(name).track(self.title))
// 在事件处理函数里
if this.title.is_truncated() { ... } // 例如只在这时显示完整的名字
```

`TextHandle` 每一帧排好版后更新，在 `render` 里读到的是上一帧的结果。`styled_text(...)` 同样有 `track`。`handle.layout()` 给出最近一次的 `TextLayout`，它的方法收发的偏移都是原文里的。

自己排版时用 `TextSystem::layout_truncated(text, style, max_width?, max_lines?, at?, ellipsis?, runs?)`，结果的 `is_truncated()` 说明有没有藏起文字。
