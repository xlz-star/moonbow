///|
/// 在桌面尺寸的窗口里打开空的待办。
fn with_todo(
  f : (@testing.Tester, @ui.Entity[@showcase.Todo]) -> Unit raise,
) -> Unit raise {
  @testing.run(
    setup=@showcase.setup_todo,
    width=@showcase.todo_width,
    height=@showcase.todo_height,
    t => f(t, t.mount(cx => @showcase.Todo::new(cx))),
  )
}

///|
test "待办：打开即可输入，拼音提交后回车添加并清空输入框；只有空白时不添加" {
  with_todo((t, todo) => {
    t.window().dispatch_ime_preedit("mai cai", None)
    t.window().dispatch_ime_preedit("", None)
    t.type_text("买菜")
    t.press("enter")
    assert_eq(t.read(todo).items(), [("买菜", false)])
    assert_eq(t.read(t.read(todo).input()).text(), "")
    t.type_text("   ")
    t.press("enter")
    assert_eq(t.read(todo).items().length(), 1)
  })
}

///|
test "待办：点击添加后可以接着输入；勾选和删除按钮生效" {
  with_todo((t, todo) => {
    t.type_text("写文档")
    t.tap(@testing.by_text("添加"))
    t.type_text("开会")
    t.press("enter")
    assert_eq(t.read(todo).items(), [("写文档", false), ("开会", false)])
    t.tap(@testing.by_text("写文档"))
    assert_eq(t.read(todo).items(), [("写文档", true), ("开会", false)])
    t.expect_one(@testing.by_text("1 项未完成 · 共 2 项"))
    t.semantic_tap(@testing.by_role(Button, name="删除 写文档"))
    assert_eq(t.read(todo).items(), [("开会", false)])
    t.expect_accessible()
  })
}

///|
test "待办：很长的一项截短成一行，删除按钮仍在窗口里" {
  with_todo((t, _) => {
    t.type_text("一件怎么也说不完的事情".repeat(8))
    t.press("enter")
    let row = t.one(@testing.by_id("todo-0")).node.bounds
    let remove = t.one(@testing.by_id("remove")).node.bounds
    assert_eq(row.height, 40.0)
    assert_true(remove.x + remove.width <= row.x + row.width)
  })
}

///|
test "窄屏待办：点添加按钮时保留输入焦点，可以连续添加；点空白处收起键盘" {
  @testing.run(
    setup=@showcase.setup_todo,
    input=Touch,
    width=320.0,
    height=240.0,
    t => {
      let todo = t.mount(cx => {
        @showcase.Todo::new(cx, touch=true, items=[
          ("去图书馆还书", false),
        ])
      })
      let ime = t.text_input()
      assert_false(ime.is_active())
      t.tap(@testing.by_kind(Input))
      for text in ["买菜", "做饭"] {
        ime.commit(text)
        t.tap(@testing.by_id("add"))
        assert_true(ime.is_active())
      }
      assert_eq(t.read(todo).items().map(item => item.0), [
        "去图书馆还书", "买菜", "做饭",
      ])
      t.tap_at({ x: 160.0, y: 236.0, })
      assert_false(ime.is_active())
    },
  )
}

///|
test "触屏待办：按钮和勾选区都够手指点" {
  @testing.run(
    setup=@showcase.setup_todo,
    input=Touch,
    width=390.0,
    height=720.0,
    t => {
      t.mount(cx => {
        @showcase.Todo::new(cx, touch=true, items=@showcase.sample_items)
      })
      |> ignore
      t.expect_guideline(@testing.tap_target())
      t.expect_accessible()
    },
  )
}
