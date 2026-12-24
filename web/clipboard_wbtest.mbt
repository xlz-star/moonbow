///|
test "浏览器报告的剪贴板格式" {
  assert_eq(parse_formats("text\nhtml\ncustom:com.example.a"), [
    Text,
    Html,
    Custom("com.example.a"),
  ])
  assert_eq(parse_formats(""), [])
}

///|
test "按键的字符和物理键位" {
  let m = modifiers_of(1)
  let stroke = web_keystroke(m, "7", "/\nDigit7")
  assert_eq(
    (stroke.key, stroke.key_char, stroke.code),
    ("7", Some("/"), Some("Digit7")),
  )
  let soft = web_keystroke(m, "enter", "")
  assert_eq((soft.key_char, soft.code), (None, None))
}
