# 输入格式化

`TextInput` 的 `formatters` 在每次编辑之后、写进输入框之前改写内容。几个格式依次执行。

```mbt nocheck
let phone = app.new_entity(cx => {
  @ui.TextInput::new(cx, keyboard_type=Number, formatters=[
    @ui.InputFormatter::phone(),
  ])
})
```

| 格式 | 效果 |
| --- | --- |
| `max_length(20)` | 最多 20 个用户看到的字符，一个 emoji 组合算一个。超出时去掉这次输入的末尾，原有的内容不动 |
| `allow(c => ...)` | 只留下返回真的字符 |
| `digits()` | 只留下 0 到 9，全角数字换成半角 |
| `phone()` | 默认 `138 1234 5678`；粘贴、自动填充的号码带 `+86`、`0086` 时去掉。别的国家给 `groups`、`separator`、`country_code` |
| `bank_card()` | 每 4 位一组，最多 19 位 |
| `digit_groups([3, 3, 4], separator="-")` | 其他按位数分组的编号 |
| `money()` | 千分位、最多两位小数。`decimals`、`max_digits`、`negative`、`decimal`、`group` 可改 |

`text()` 返回的内容带着分隔符，提交前自己去掉。键盘类型只决定弹出哪种键盘，不限制粘贴和硬件键盘，限制内容要用格式。运行中用 `set_formatters` 换格式，现有内容马上按新格式改写。

## 哪些输入会经过它

键入、删除、粘贴、剪切、输入法提交、读屏改值、系统自动填充和 `set_text` 都经过。输入法组字期间不调用，也不改组字的内容；提交、点击别处、失去焦点、按 Escape 都算组字结束，这时才格式化一次。

- 在分隔符旁边退格或按 Delete，删的是相邻的数字。
- 内容满了以后在中间输入，新输入的不收，末尾不会被挤掉。
- 撤销、重做恢复到格式化之后的内容和光标。输入的全被格式去掉时不产生撤销步骤。

## 自己写格式

```mbt nocheck
let upper = @ui.InputFormatter::new((_before, after) => {
  { ..after, text: after.text.to_upper() }
})
```

`before` 是这次编辑之前的内容和选区，`after` 是照原样编辑的结果，返回真正写进去的内容和选区（UTF-16 偏移）。返回 `before` 就是拒绝这次编辑。改变了长度时要一起算好选区；越界的选区会收回到内容以内。对已经符合格式的内容再执行一次，结果应当不变。
