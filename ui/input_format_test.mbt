// 输入格式化：现成的格式、自定义的钩子，以及键入、删除、粘贴、输入法、撤销、读屏改值和
// 原生编辑器（自动填充）各条路径。

///|
struct FormatField {
  app : @ui.App
  window : @ui.Window
  input : @ui.Entity[@ui.TextInput]
}

///|
fn format_field(formatters : Array[@ui.InputFormatter]) -> FormatField {
  let (app, window, input) = input_window()
  input.update(app, (state, cx) => state.set_formatters(formatters, cx))
  { app, window, input, }
}

///|
/// 内容，光标处标 `|`，选区两端标 `[`、`]`。
fn FormatField::show(self : FormatField) -> String {
  let state = self.input.read(self.app)
  let text = state.text()
  let (start, end) = state.selected_range()
  let head = text[:start].to_owned()
  let tail = text[end:].to_owned()
  if start == end {
    "\{head}|\{tail}"
  } else {
    "\{head}[\{text[start:end]}]\{tail}"
  }
}

///|
/// 依次按键：单个字符键入，其余当按键名。
fn FormatField::keys(self : FormatField, keys : Array[String]) -> String {
  for key in keys {
    if key.length() == 1 {
      type_text(self.window, key)
    } else {
      press_keys(self.window, key)
    }
  }
  self.show()
}

///|
fn FormatField::paste(self : FormatField, text : String) -> String {
  self.app.write_clipboard(text)
  press_keys(self.window, "cmd-v")
  self.show()
}

///|
/// 光标放到第 `offset` 个字符前。
fn FormatField::at(self : FormatField, offset : Int32) -> Unit {
  self.window.dispatch_ime_selection((offset, offset))
}

///|
fn FormatField::set(self : FormatField, text : String) -> Unit {
  self.input.update(self.app, (state, cx) => state.set_text(text, cx))
}

///|
test "最大长度按用户看到的字符数：emoji 组合算一个；超出时去掉插入部分的末尾，原有内容不动" {
  let field = format_field([@ui.InputFormatter::max_length(4)])
  assert_eq(
    field.paste("a👨‍👩‍👧‍👦é̂b"),
    "a👨‍👩‍👧‍👦é̂b|",
  )
  type_text(field.window, "c")
  assert_eq(field.show(), "a👨‍👩‍👧‍👦é̂b|")
  // 在中间粘贴：放得下几个收几个
  field.set("甲乙")
  field.at(1)
  assert_eq(field.paste("一二三四"), "甲一二|乙")
  // 替换选区
  field.keys(["shift-left", "shift-left"]) |> ignore
  assert_eq(field.show(), "甲[一二]乙")
  assert_eq(field.paste("🇨🇳🇯🇵🇰🇷"), "甲🇨🇳🇯🇵|乙")
  // 给满了的内容加声调，字符数不变
  field.set("abce")
  field.window.dispatch_ime_commit("\u{301}")
  assert_eq(field.show(), "abce\u{301}|")
  // 整体换成更长的
  field.set("一二三四五六")
  assert_eq(field.show(), "一二三四|")
}

///|
test "只允许某类字符：其余的去掉，光标在留下的字后面；全被去掉时不算编辑" {
  let field = format_field([
    @ui.InputFormatter::allow(c => c.is_ascii_alphabetic() || c == '_'),
  ])
  assert_eq(field.keys(["a", "1", "b", "_"]), "ab_|")
  field.at(1)
  assert_eq(field.paste("x-中y9"), "axy|b_")
  assert_eq(field.keys(["cmd-z"]), "a|b_")
  // 被去掉的键入没有留下撤销步骤，也没清掉重做
  assert_eq(field.keys(["1", "cmd-shift-z"]), "axy|b_")
  let digits = format_field([@ui.InputFormatter::digits()])
  assert_eq(digits.paste("１２３a4"), "1234|")
}

///|
test "手机号：边输边分组，在分隔符旁边删除连同数字一起删，中间插入、满了、粘贴带区号" {
  let field = format_field([@ui.InputFormatter::phone()])
  assert_eq(field.keys(["1", "3", "8"]), "138|")
  assert_eq(field.keys(["1"]), "138 1|")
  assert_eq(field.keys(["2", "3", "4", "5"]), "138 1234 5|")
  assert_eq(field.keys(["backspace"]), "138 1234|")
  assert_eq(field.keys(["backspace"]), "138 123|")
  // 光标在分隔符后面退格：删掉前面的 8
  field.at(4)
  assert_eq(field.show(), "138 |123")
  assert_eq(field.keys(["backspace"]), "13|1 23")
  // 光标在分隔符前面按 Delete：删掉后面的数字
  field.at(3)
  assert_eq(field.show(), "131| 23")
  assert_eq(field.keys(["delete"]), "131| 3")
  // 中间插入，后面的重新分组
  field.set("13812345")
  field.at(2)
  assert_eq(field.keys(["9"]), "139| 8123 45")
  // 满了之后不收，原来的末尾也不会挤掉
  field.set("13812345678")
  assert_eq(field.show(), "138 1234 5678|")
  field.at(2)
  assert_eq(field.keys(["9"]), "13|8 1234 5678")
  // 替换跨分隔符的选区
  field.window.dispatch_ime_selection((2, 6))
  assert_eq(field.show(), "13[8 12]34 5678")
  assert_eq(field.keys(["7"]), "137| 3456 78")
  for
    pasted in [
      "+86 138-1234-5678", "008613812345678", "138 1234 5678", "（138）12345678",
    ] {
    field.set("")
    assert_eq(field.paste(pasted), "138 1234 5678|")
  }
  let us = format_field([
    @ui.InputFormatter::phone(groups=[3, 3, 4], separator="-", country_code="1"),
  ])
  assert_eq(us.paste("+1 (415) 555-0132"), "415-555-0132|")
}

///|
test "银行卡：四位一组最多 19 位；连续退格能一直删到空" {
  let field = format_field([@ui.InputFormatter::bank_card()])
  assert_eq(
    field.paste("6222-0212 3456 7890 1234 5"),
    "6222 0212 3456 7890 123|",
  )
  for _ in 0..<19 {
    press_keys(field.window, "backspace")
  }
  assert_eq(field.show(), "|")
  assert_eq(field.keys(["cmd-z"]), "6222 0212 3456 7890 123|")
}

///|
test "金额：千分位、小数位数、多余的小数点和开头的 0" {
  let field = format_field([@ui.InputFormatter::money()])
  assert_eq(field.keys(["1", "2", "3", "4"]), "1,234|")
  assert_eq(field.keys(["5", ".", "6", "7", "8"]), "12,345.67|")
  // 在小数点前再按小数点：越过去
  field.at(6)
  assert_eq(field.keys(["."]), "12,345.|67")
  // 再插一个小数点不收
  field.at(1)
  assert_eq(field.keys(["."]), "1|2,345.67")
  assert_eq(field.keys(["9"]), "19|2,345.67")
  // 分隔符旁边退格
  field.at(4)
  assert_eq(field.show(), "192,|345.67")
  assert_eq(field.keys(["backspace"]), "19|,345.67")
  // 删掉首位再输入，后面的 0 还在
  field.set("1005")
  assert_eq(field.show(), "1,005|")
  field.at(1)
  assert_eq(field.keys(["backspace"]), "|005")
  assert_eq(field.keys(["2"]), "2|,005")
  field.set("")
  assert_eq(field.keys(["."]), "0.|")
  assert_eq(field.keys(["5"]), "0.5|")
  field.set("")
  assert_eq(field.keys(["0", "0", "7"]), "7|")
  field.set("")
  assert_eq(field.paste("¥ 1,234,567.891 元"), "1,234,567.89|")
  assert_eq(field.paste(""), "1,234,567.89|")
  field.set("")
  assert_eq(field.paste("１２．５"), "12.5|")
  field.set("-3")
  assert_eq(field.show(), "3|")
  // 整数位数的上限
  let small = format_field([
    @ui.InputFormatter::money(decimals=0, max_digits=4, negative=true),
  ])
  assert_eq(small.keys(["-", "1", "2", ".", "3", "4", "5"]), "-1,234|")
  // 小数点是逗号、千分位是点
  let german = format_field([@ui.InputFormatter::money(decimal=',', group=".")])
  assert_eq(german.paste("1234567,8"), "1.234.567,8|")
  assert_eq(german.keys(["9"]), "1.234.567,89|")
}

///|
test "几个格式依次执行，自定义的钩子可以改写也可以拒绝；越界的选区和换行收回来" {
  let upper = @ui.InputFormatter::new((_, after) => {
    ..after,
    text: after.text.to_upper(),
  })
  let field = format_field([
    @ui.InputFormatter::allow(c => c.is_ascii_alphabetic()),
    upper,
    @ui.InputFormatter::max_length(3),
  ])
  assert_eq(field.keys(["a", "1", "b"]), "AB|")
  assert_eq(field.paste("cde"), "ABC|")
  let no_double = @ui.InputFormatter::new((before, after) => {
    if after.text.contains("--") {
      before
    } else {
      after
    }
  })
  let field = format_field([no_double])
  assert_eq(field.keys(["a", "-", "-", "b"]), "a-b|")
  let wild = @ui.InputFormatter::new((_, after) => {
    text: "x\n" + after.text,
    selected: (-3, 99),
  })
  let field = format_field([wild])
  assert_eq(field.keys(["a"]), "[x a]")
}

///|
test "输入法组字期间不改组字的内容，提交后才格式化；取消、失去焦点、点击、Escape 都算结束" {
  let field = format_field([
    @ui.InputFormatter::allow(c => c.to_int() > 0x4E00),
    @ui.InputFormatter::max_length(3),
  ])
  let { window, .. } = field
  window.dispatch_ime_preedit("ni hao shi", Some((10, 10)))
  assert_eq(field.show(), "ni hao shi|")
  assert_eq(field.input.read(field.app).marked_range(), Some((0, 10)))
  window.dispatch_ime_preedit("你好shi", Some((5, 5)))
  assert_eq(field.show(), "你好shi|")
  window.dispatch_ime_commit("你好世界")
  assert_eq(field.show(), "你好世|")
  assert_eq(field.input.read(field.app).marked_range(), None)
  // 在中间组字，满了的内容不动
  field.at(1)
  window.dispatch_ime_preedit("zhong", None)
  assert_eq(field.show(), "你zhong|好世")
  window.dispatch_ime_commit("中")
  assert_eq(field.show(), "你|好世")
  // 组字被取消
  window.dispatch_ime_preedit("x", None)
  window.dispatch_ime_preedit("", None)
  assert_eq(field.show(), "你|好世")
  // 这两次组字都没有留下内容，撤销直接回到第一次组字之前
  assert_eq(field.keys(["cmd-z"]), "|")
  assert_eq(field.keys(["cmd-shift-z"]), "你|好世")
  // 失去焦点：按原样接受，再格式化
  field.set("甲")
  window.dispatch_ime_preedit("乙b", None)
  window.blur()
  redraw_form(window)
  assert_eq(field.show(), "甲乙|")
  field.input.read(field.app).focus_handle().focus(window)
  redraw_form(window)
  // Escape
  window.dispatch_ime_preedit("c丙", None)
  press_keys(window, "escape")
  assert_eq(field.show(), "甲乙丙|")
  // 点击：光标落在内容范围以内
  field.set("甲")
  window.dispatch_ime_preedit("abcdefgh", None)
  redraw_form(window)
  mouse(window, left_down(280.0))
  mouse(
    window,
    Up({
      button: Left,
      position: { x: 280.0, y: 15.0, },
      modifiers: @ui.Modifiers::none(),
    }),
  )
  assert_eq(field.show(), "甲|")
}

///|
test "组字中的数字：预编辑显示原文，提交后分组；组字替换掉选区再取消时重新分组" {
  let field = format_field([@ui.InputFormatter::phone()])
  field.window.dispatch_ime_preedit("13812", None)
  assert_eq(field.show(), "13812|")
  field.window.dispatch_ime_commit("13812")
  assert_eq(field.show(), "138 12|")
  field.window.dispatch_ime_selection((1, 3))
  field.window.dispatch_ime_preedit("a", None)
  assert_eq(field.show(), "1a| 12")
  field.window.dispatch_ime_preedit("", None)
  assert_eq(field.show(), "1|12")
}

///|
test "撤销和重做恢复到格式化之后的内容和光标，连续输入仍合并成一步" {
  let field = format_field([@ui.InputFormatter::phone()])
  field.keys(["1", "3", "8", "1", "2"]) |> ignore
  assert_eq(field.paste("345678"), "138 1234 5678|")
  assert_eq(field.keys(["cmd-z"]), "138 12|")
  assert_eq(field.keys(["cmd-z"]), "|")
  assert_eq(field.keys(["cmd-shift-z"]), "138 12|")
  assert_eq(field.keys(["cmd-shift-z"]), "138 1234 5678|")
  field.at(5)
  assert_eq(field.keys(["backspace", "backspace"]), "13|2 3456 78")
  assert_eq(field.keys(["cmd-z"]), "138 1|234 5678")
}

///|
test "读屏改值、替换选中文字和输入法删光标两边都经过格式化" {
  let field = format_field([@ui.InputFormatter::phone()])
  let { window, .. } = field
  let (_, sub) = a11y_observe(window)
  field.set("138")
  redraw_form(window)
  guard a11y_find(window, TextInput, "138") is Some((id, _)) else {
    fail("没有输入框的语义")
  }
  assert_true(
    window.perform_accessibility_action(
      id,
      @ui.AccessAction::SetValue,
      data=Value("+8613812345678"),
    ),
  )
  assert_eq(field.show(), "138 1234 5678|")
  window.dispatch_ime_selection((3, 13))
  assert_true(
    window.perform_accessibility_action(
      id,
      @ui.AccessAction::ReplaceSelectedText,
      data=Value("99"),
    ),
  )
  assert_eq(field.show(), "138 99|")
  sub.unsubscribe()
  // 两头一起删，千分位前移也不会删错
  let field = format_field([@ui.InputFormatter::money()])
  field.set("1234567")
  field.at(5)
  assert_eq(field.show(), "1,234|,567")
  field.window.dispatch_ime_delete_surrounding(1, 2)
  assert_eq(field.show(), "12,3|67")
}

///|
/// 原生编辑器把内容改成 `text`，再取回框架同步过去的内容和选区。
fn native_edit(
  editor : @ui.PlatformEditor,
  text : String,
  cursor : Int32,
  marked? : (Int32, Int32),
) -> (String, Int32, Bool)? {
  editor.edit(text, (cursor, cursor), marked)
  editor.sync().map(sync => (sync.text, sync.end, sync.changed))
}

///|
test "原生编辑器：自动填充和相同数字中间的插入、删除按真实光标格式化，改写后的内容同步回去" {
  let field = format_field([@ui.InputFormatter::phone()])
  let editor = @ui.PlatformEditor::new(field.window)
  editor.sync() |> ignore
  // 系统自动填充
  assert_eq(
    native_edit(editor, "+86 138 1234 5678", 17),
    Some(("138 1234 5678", 13, true)),
  )
  field.set("1111")
  editor.sync() |> ignore
  assert_eq(field.show(), "111 1|")
  // 光标移到第 1 个 1 后面再插入 1：只看前后两份文字分不清插在哪
  assert_eq(native_edit(editor, "111 1", 1), Some(("111 1", 1, false)))
  assert_eq(native_edit(editor, "1111 1", 2), Some(("111 11", 2, true)))
  assert_eq(field.show(), "11|1 11")
  assert_eq(native_edit(editor, "11 11", 1), Some(("111 1", 1, true)))
  // 内容没被改写时照用原生编辑器给的选区
  assert_eq(native_edit(editor, "111 12", 3), Some(("111 12", 3, false)))
}

///|
test "原生编辑器分段提交拼音：前一段已经选定、后一段还在组字时不格式化" {
  let field = format_field([@ui.InputFormatter::max_length(2)])
  let editor = @ui.PlatformEditor::new(field.window)
  editor.sync() |> ignore
  let marked = () => field.input.read(field.app).marked_range()
  native_edit(editor, "nihaoma", 7, marked=(0, 7)) |> ignore
  assert_eq((field.show(), marked()), ("nihaoma|", Some((0, 7))))
  let sync = native_edit(editor, "你haoma", 6, marked=(1, 6))
  assert_eq(sync, Some(("你haoma", 6, false)))
  assert_eq((field.show(), marked()), ("你haoma|", Some((1, 6))))
  assert_eq(native_edit(editor, "你好吗", 3), Some(("你好", 2, true)))
  assert_eq(field.keys(["cmd-z"]), "|")
}

///|
test "密码框也能限制长度，没有撤销历史" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, keyboard_type=Password, formatters=[
      @ui.InputFormatter::max_length(4),
    ])
  })
  window.set_root(app.new_entity(_ => Form::{ input, }))
  redraw_form(window)
  input.read(app).focus_handle().focus(window)
  redraw_form(window)
  type_text(window, "abcdef")
  assert_eq(input.read(app).text(), "abcd")
  press_keys(window, "cmd-z")
  assert_eq(input.read(app).text(), "abcd")
}
