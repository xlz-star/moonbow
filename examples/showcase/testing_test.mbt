// 用计数器和待办这两个完整的界面检查 `testing`：查找、快照、输入法、变体和语义树。
// 放在这里而不是 `testing` 包，是因为示例不进发布包，框架的包不能依赖示例。

///|
/// `f` 抛出的错误；没抛出时是 `None`。
fn raised(f : () -> Unit raise) -> Error? {
  f() catch {
    e => return Some(e)
  }
  None
}

///|
test "计数器：按编号点按钮、按文字找结果，按键绑定在焦点路径上生效" {
  @testing.run(setup=@showcase.setup_counter, t => {
    let counter = t.mount(@showcase.Counter::new)
    t.expect_one(@testing.by_text("0"))
    t.tap(@testing.by_id("increment"))
    t.tap(@testing.by_id("increment"))
    assert_eq(t.read(counter).count(), 2)
    t.expect_one(@testing.by_text("2"))
    t.tap(@testing.by_id("decrement"))
    t.press("= = =")
    assert_eq(t.read(counter).count(), 4)
    t.tap(@testing.by_text("清零"))
    assert_eq(t.read(counter).count(), 0)
  })
}

///|
test "检查树快照：省略没有编号、文字和交互的 Div" {
  @testing.run(width=400.0, height=300.0, t => {
    t.mount(@showcase.Counter::new) |> ignore
    inspect(
      t.dump(),
      content=(
        #|Div [0, 0, 400x300] 焦点
        #|  Div #count [168, 65, 64x90]
        #|    Text "0" [168, 65, 64x90]
        #|  Div #decrement [86, 171, 78x32] 可点
        #|    Text "减一 −" [97, 178, 56x18]
        #|  Div #reset [176, 171, 50x32] 可点
        #|    Text "清零" [187, 178, 28x18]
        #|  Div #increment [238, 171, 76x32] 可点
        #|    Text "加一 +" [248, 178, 56x18]
        #|  Text "按 + / − / R 改数；Tab 切换按钮，回车或空格触发" [14, 219, 372x17]
        #|
      ),
    )
  })
}

///|
test "待办：输入框自动获得焦点，输入法提交、回车添加，点勾选框切换" {
  @testing.run(setup=@showcase.setup_todo, t => {
    let todo = t.mount(cx => @showcase.Todo::new(cx))
    t.type_text("买菜")
    t.press("enter")
    t.enter_text(@testing.by_kind(Input), "写周报")
    t.press("enter")
    assert_eq(t.read(todo).items(), [("买菜", false), ("写周报", false)])
    t.tap(@testing.by_id("check").descendant(of=@testing.by_id("todo-1")))
    assert_eq(t.read(todo).items(), [("买菜", false), ("写周报", true)])
    t.expect_one(@testing.by_text("1 项未完成 · 共 2 项"))
    t.pump_and_settle()
  })
}

///|
test "模拟输入法：拼音组字、选词提交、删字都走原生编辑器的协议" {
  @testing.run(input=Touch, width=360.0, height=640.0, t => {
    let todo = t.mount(cx => @showcase.Todo::new(cx, touch=true))
    let ime = t.text_input()
    assert_false(ime.is_active())
    t.tap(@testing.by_kind(Input))
    assert_true(ime.is_active())
    ime.clear_log()
    ime.compose("ni")
    ime.compose("ni hao")
    ime.commit("你好")
    ime.delete_surrounding(1, 0)
    ime.commit("们")
    let input = t.read(todo).input()
    assert_eq(t.read(input).text(), "你们")
    assert_eq(ime.text(), "你们")
    assert_eq(ime.selection(), (2, 2))
    // 框架把每次变化都同步回原生编辑器；组字中框架不重启输入
    assert_eq(ime.log().map(s => (s.text, s.start, s.end, s.reset)), [
      ("ni", 2, 2, false),
      ("ni hao", 6, 6, false),
      ("你好", 2, 2, false),
      ("你", 1, 1, false),
      ("你们", 2, 2, false),
    ])
    // 失焦后关闭编辑器、收起键盘
    t.window().blur()
    t.pump()
    assert_false(ime.is_active())
    assert_eq(ime.log()[ime.log().length() - 1].focus, -1)
  })
}

///|
test "变体：浅色和深色、鼠标和触屏下各跑一次" {
  let results = @testing.variants(
    appearance=[Light, Dark],
    input=[Mouse, Touch],
    setup=@showcase.setup_counter,
    t => {
      let counter = t.mount(@showcase.Counter::new)
      t.tap(@testing.by_id("increment"))
      t.read(counter).count()
    },
  )
  assert_eq(results.map(r => ("\{r.0}", r.1)), [
    ("浅色/从左到右/鼠标", 1),
    ("浅色/从左到右/触屏", 1),
    ("深色/从左到右/鼠标", 1),
    ("深色/从左到右/触屏", 1),
  ])
}

///|
/// 计数器的端到端：只用读屏看得到的东西（角色、名字）找按钮，用语义点击代替
/// 鼠标，计数照常变化。
test "语义：按角色和名字找到按钮，语义点击让计数变化" {
  @testing.run(setup=@showcase.setup_counter, t => {
    let counter = t.mount(@showcase.Counter::new)
    t.semantic_tap(@testing.by_role(Button, name="加一 +"))
    t.semantic_tap(@testing.by_role(Button, name="加一 +"))
    assert_eq(t.read(counter).count(), 2)
    // 计数显示的文字也是语义树里的静态文字
    t.expect_semantic(@testing.by_role(Label, name="2"))
    t.semantic_tap(@testing.by_label("减一 −"))
    assert_eq(t.read(counter).count(), 1)
    t.semantic_tap(@testing.by_role(Button, name="清零"))
    assert_eq(t.read(counter).count(), 0)
    t.expect_semantic(@testing.by_role(Label, name="0"))
  })
}

///|
/// 每行的勾选框和删除按钮都要能靠名字分清是哪一项，桌面和触屏布局都一样。
test "语义：待办的勾选框和删除按钮带着所在项的文字，读屏能勾选和删除" {
  @testing.run(setup=@showcase.setup_todo, t => {
    let todo = t.mount(cx => @showcase.Todo::new(cx))
    for text in ["买菜", "写周报"] {
      t.type_text(text)
      t.press("enter")
    }
    let second = @testing.by_role(CheckBox, name="写周报")
    assert_true(t.semantic(second).toggled() is Some(False))
    t.semantic_tap(second)
    assert_true(t.semantic(second).toggled() is Some(True))
    assert_eq(t.read(todo).items(), [("买菜", false), ("写周报", true)])
    t.expect_accessible()
    t.semantic_tap(@testing.by_role(Button, name="删除 买菜"))
    assert_eq(t.read(todo).items(), [("写周报", true)])
    t.pump_and_settle()
  })
  @testing.run(input=Touch, width=360.0, height=640.0, t => {
    let todo = t.mount(cx => {
      @showcase.Todo::new(cx, touch=true, items=@showcase.sample_items)
    })
    let watered = @testing.by_role(CheckBox, name="给阳台的绿植浇水")
    assert_true(t.semantic(watered).toggled() is Some(True))
    t.semantic_tap(watered)
    assert_eq(t.read(todo).items()[2], ("给阳台的绿植浇水", false))
    t.expect_accessible()
    t.pump_and_settle()
  })
}

///|
test "语义快照：计数器的语义树" {
  @testing.run(setup=@showcase.setup_counter, width=480.0, height=320.0, t => {
    t.mount(@showcase.Counter::new) |> ignore
    inspect(
      t.semantics_snapshot(),
      content=(
        #|Window
        #|  GenericContainer actions=[Focus, Blur]
        #|    GenericContainer [live=Polite]
        #|      Label "0"
        #|    Button "减一 −" actions=[Click, Focus, Blur]
        #|    Button "清零" actions=[Click, Focus, Blur]
        #|    Button "加一 +" actions=[Click, Focus, Blur]
        #|    Label "按 + / − / R 改数；Tab 切换按钮，回车或空格触发"
        #|
      ),
    )
  })
}

///|
/// 找不到时报出树里读屏够得着的节点。
test "语义：找不到、找到多个、动作不支持时的报错" {
  @testing.run(setup=@showcase.setup_counter, t => {
    t.mount(@showcase.Counter::new) |> ignore
    let missing = raised(() => {
      t.expect_semantic(@testing.by_role(Button, name="保存"))
    })
    guard missing is Some(@testing.NotFound(finder~, near~)) else {
      fail("应该找不到，实际 \{missing}")
    }
    assert_true(finder.contains("保存"))
    assert_true(near.iter().any(n => n.contains("加一 +")))
    // 三个按钮：要一个却找到三个
    let many = raised(() => t.semantic(@testing.by_role(Button)) |> ignore)
    guard many is Some(@testing.Ambiguous(found~, ..)) else {
      fail("应该找到多个，实际 \{many}")
    }
    assert_eq(found.length(), 3)
    assert_eq(t.count_semantics(@testing.by_role(Button)), 3)
    assert_eq(t.semantic(@testing.by_role(Button).at(1)).name, "清零")
    // 标签不支持增减：报出它支持的动作
    let unsupported = raised(() => {
      t.semantic_increment(@testing.by_role(Button, name="清零"))
    })
    assert_true(unsupported is Some(@testing.NotFound(..)))
    assert_true(
      @testing.by_role(Button, name="加", exact=false).describe.contains("加"),
    )
    assert_eq(
      t.count_semantics(@testing.by_role(Button, name="清", exact=false)),
      1,
    )
  })
}
