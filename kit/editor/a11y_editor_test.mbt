// 读屏语义：`Editor` 是文本框。用 `by_role` 找节点，断言值、占位文字、选区，再用语义
// 动作改内容和选区，走和输入法提交同一份编辑逻辑。

///|
fn a11y_editor_style() -> @editor.Style {
  let ink = @scene.rgb(0x000000U)
  {
    font: "Menlo",
    size: 14.0,
    wrap: false,
    numbers: false,
    ink,
    muted: ink,
    accent: ink,
    highlight: ink,
    selection: ink,
  }
}

///|
fn a11y_editor_select(
  t : @testing.Tester,
  finder : @testing.SemanticsFinder,
  anchor : Int32,
  focus : Int32,
) -> Unit raise {
  let run = t.semantic(finder).node.children()[0]
  t.semantic_action(
    finder,
    SetTextSelection,
    data=SetTextSelection(
      @ui.TextSelection(
        @ui.TextPosition(run, anchor),
        @ui.TextPosition(run, focus),
      ),
    ),
  )
}

///|
test "读屏：单行编辑器是带占位文字的文本框，读屏设值、改选区、替换选中走 Document" {
  @testing.run(width=300.0, height=200.0, t => {
    let editor = @editor.Editor::new(t.app(), placeholder="搜索内容")
    let changes = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .w(200.0)
      .h(40.0)
      .flex()
      .flex_row()
      .child(
        editor.element(
          a11y_editor_style(),
          on_change=() => changes.val += 1,
          window=t.window(),
          a11y_label="搜索框",
        ),
      )
      .into_any()
    })
    let field = @testing.by_role(TextInput, name="搜索框")
    assert_eq(t.semantic(field).node.placeholder(), Some("搜索内容"))
    assert_eq(t.semantic(field).value(), Some(""))
    t.semantic_set_value(field, "ab世界")
    t.redraw()
    assert_eq(editor.text(), "ab世界")
    assert_eq(changes.val, 1)
    assert_eq(t.semantic(field).value(), Some("ab世界"))
    assert_eq(t.semantic(field).node.placeholder(), None)
    // 选区按字形簇序号给，换算成 Document 的 UTF-16 偏移
    a11y_editor_select(t, field, 2, 4)
    assert_eq(editor.selection(), (2, 4))
    let selection = t.semantic(field).node.text_selection().unwrap()
    assert_eq(selection.anchor.character_index, 2)
    assert_eq(selection.focus.character_index, 4)
    t.semantic_action(field, ReplaceSelectedText, data=Value("cd"))
    assert_eq(editor.text(), "abcd")
    assert_eq(changes.val, 2)
    // 读屏设值里的换行在单行输入里变成空格
    t.semantic_set_value(field, "x\ny")
    assert_eq(editor.text(), "x y")
    t.expect_accessible()
  })
}

///|
test "读屏：多行编辑器的角色是多行文本框，改选区、替换选中走 Document" {
  @testing.run(width=300.0, height=200.0, t => {
    let editor = @editor.Editor::new(t.app(), text="一\n二")
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .h(200.0)
      .flex()
      .flex_col()
      .child(
        editor.element(
          a11y_editor_style(),
          window=t.window(),
          a11y_label="正文",
        ),
      )
      .into_any()
    })
    let body = @testing.by_role(MultilineTextInput, name="正文")
    assert_eq(t.semantic(body).value(), Some("一\n二"))
    a11y_editor_select(t, body, 0, 1)
    assert_eq(editor.selection(), (0, 1))
    t.semantic_action(body, ReplaceSelectedText, data=Value("壹"))
    assert_eq(editor.text(), "壹\n二")
  })
}
