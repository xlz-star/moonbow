///|
test "replace all is a single undo step across surrogate pairs" {
  let editor = Editor::new(@ui.App::new(), text="𝄞 Moon\nmoon Moon")
  editor.find("moon")
  assert_eq(editor.match_count(), (1, 3))
  editor.next(backwards=true)
  assert_eq(editor.match_count(), (3, 3))
  editor.replace_match("x", all=true)
  assert_eq(editor.text(), "𝄞 x\nx x")
  editor.undo()
  assert_eq(editor.text(), "𝄞 Moon\nmoon Moon")
  editor.find("moon", sensitive=true)
  assert_eq(editor.match_count(), (1, 1))
  editor.replace_match("𠮷")
  assert_eq(editor.text(), "𝄞 Moon\n𠮷 Moon")
  editor.redo()
  assert_eq(editor.text(), "𝄞 Moon\n𠮷 Moon")
}

///|
test "cancel restores selected text and preedit commits atomically" {
  let editor = Editor::new(@ui.App::new(), text="a東京b")
  editor.select(1, 3)
  editor.edit(None, "dong", true, Some((4, 4)))
  editor.edit(None, "", true, None)
  assert_eq(editor.text(), "a東京b")
  editor.edit(None, "bei", true, None)
  editor.edit(None, "beijing", true, None)
  editor.replace("北京")
  assert_eq(editor.text(), "a北京b")
  editor.undo()
  assert_eq(editor.text(), "a東京b")
  assert_eq(editor.selected_text(), "東京")
}

///|
test "grapheme movement respects combining marks and surrogate pairs" {
  let editor = Editor::new(@ui.App::new(), text="x\ne\u0301𝄞")
  editor.select(6, 6)
  assert_eq(editor.step(false, false), 4)
  editor.select(4, 4)
  assert_eq(editor.step(false, false), 2)
  assert_eq(editor.step(true, false), 6)
}

///|
test "case-insensitive non-ASCII matches preserve UTF-16 replacement offsets" {
  let editor = Editor::new(@ui.App::new(), text="𝄞 İ École école")
  editor.find("école")
  assert_eq(editor.match_count(), (1, 2))
  editor.replace_match("x", all=true)
  assert_eq(editor.text(), "𝄞 İ x x")
}
