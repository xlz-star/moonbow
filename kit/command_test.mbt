// 命令面板的测试：移植自 gpui-kit `command/state.rs` 的行为测试（分组、筛选、关键词、
// 高亮跳过禁用的、确认的动作和回调、Esc 先清搜索词），加上模糊搜索和快捷键提示。
// 搜索词走真实的输入路径（输入法提交文字）。

///|
let command_test_action : @ui.Action = @ui.action("command_test::Run")

///|
/// 挂一个命令面板：设置、文件组（新建文件、打开文件（禁用）、保存文件）、编辑组（复制）。
fn command_harness(
  t : @testing.Tester,
  log : Array[String],
  events : Array[@kit.CommandEvent],
  subs : Array[@ui.Subscription],
) -> @ui.Entity[@kit.CommandState] {
  t
  .app()
  .bind_keys([
    @ui.KeyBinding::new(
      "cmd-shift-p",
      command_test_action,
      context="CommandTest",
    ),
  ])
  let state = t
    .app()
    .new_entity(cx => {
      @kit.CommandState::new(
        [
          Item(
            @kit.CommandItem::new("设置")
            .icon(Settings)
            .keywords(["preferences", "config"])
            .on_select((_, _) => log.push("设置")),
          ),
          Group(
            @kit.CommandGroup::new()
            .label("文件")
            .item(
              @kit.CommandItem::new("新建文件")
              .icon(FileText)
              .shortcut("cmd-n")
              .on_select((_, _) => log.push("新建文件")),
            )
            .item(
              @kit.CommandItem::new("打开文件")
              .disabled(true)
              .on_select((_, _) => log.push("打开文件")),
            )
            .item(
              @kit.CommandItem::new("保存文件")
              .checked(true)
              .action(command_test_action, context="CommandTest")
              .on_select((_, _) => log.push("保存文件")),
            ),
          ),
          Separator,
          Group(
            @kit.CommandGroup::new()
            .label("编辑")
            .item(@kit.CommandItem::new("复制").keywords(["copy"])),
          ),
        ],
        t.window(),
        cx,
      )
    })
  subs.push(
    state.read(t.app()).events().subscribe((event, _) => events.push(event)),
  )
  t.mount_element(() => {
    @ui.div()
    .w(300.0)
    .on_action(command_test_action, (_, _) => log.push("动作"))
    .child(@kit.Command::new(state))
    .into_any()
  })
  t.update(state, (s, _) => s.focus(t.window(), t.app()))
  t.redraw()
  state
}

///|
test "命令面板：按组显示命令和小标题，第一个没禁用的命令一开始就高亮；快捷键提示取自手写或动作的绑定" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    for
      text in [
        "设置", "文件", "新建文件", "打开文件", "保存文件", "编辑",
        "复制",
      ] {
      t.expect_one(@testing.by_text(text))
    }
    assert_eq(state.read(t.app()).selected(t.app()), Some(0))
    // 手写的 cmd-n，和“保存文件”按动作在上下文 CommandTest 里的绑定
    t.expect_one(
      @testing.by_text(@kit.Kbd::format(@ui.Keystroke::parse("cmd-n"))),
    )
    t.expect_one(
      @testing.by_text(@kit.Kbd::format(@ui.Keystroke::parse("cmd-shift-p"))),
    )
    // 已勾选的命令右边有对勾：每行一个对勾占位，只有它可见——这里看图标数：设置、新建文件
    // 各有图标，加上“保存文件”的对勾和各行占位的对勾
    assert_true(t.count(@testing.by_kind(Svg)) >= 3)
    ignore(subs)
  })
}

///|
test "命令面板：输入搜索词筛选（模糊），没有匹配的组整个消失；搜不到时显示“No results found”" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    // 模糊：n、w 不连续也能匹配“新建文件”？这里用拼音无关的字符：“保件”依次出现在“保存文件”
    t.type_text("保件")
    t.pump(ms=200.0)
    t.expect_one(@testing.by_text("保存文件"))
    t.expect_none(@testing.by_text("新建文件"))
    t.expect_none(@testing.by_text("设置"))
    // 复制所在的“编辑”组没有匹配：连小标题一起消失
    t.expect_none(@testing.by_text("编辑"))
    assert_eq(state.read(t.app()).matched_count(), 1)
    // 搜不到
    t.update(state, (s, _) => s.set_query("zzz", t.app()))
    t.pump(ms=200.0)
    t.expect_one(@testing.by_text("No results found"))
    assert_eq(state.read(t.app()).selected(t.app()), None)
    ignore(log)
    ignore(events)
    ignore(subs)
  })
}

///|
test "命令面板：关键词匹配名字不匹配的命令；非模糊模式只认连续子串" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    t.update(state, (s, _) => s.set_query("copy", t.app()))
    t.pump(ms=200.0)
    t.expect_one(@testing.by_text("复制"))
    t.expect_none(@testing.by_text("设置"))
    t.update(state, (s, _) => s.set_query("pfn", t.app()))
    t.pump(ms=200.0)
    // “preferences”里 p、f、n 依次出现
    t.expect_one(@testing.by_text("设置"))
    t.mount_element(() => {
      @ui.div().w(300.0).child(@kit.Command::new(state).fuzzy(false)).into_any()
    })
    t.redraw()
    t.expect_none(@testing.by_text("设置"))
    t.expect_one(@testing.by_text("No results found"))
    ignore(log)
    ignore(events)
    ignore(subs)
  })
}

///|
test "命令面板键盘：上下方向键移动高亮，跳过禁用的命令、到头绕回；回车确认：派发动作、调回调、发事件" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    let selected = () => state.read(t.app()).selected(t.app())
    // 序号：0 设置、1 新建文件、2 打开文件（禁用）、3 保存文件、4 复制
    assert_eq(selected(), Some(0))
    t.press("down")
    assert_eq(selected(), Some(1))
    t.press("down")
    assert_eq(selected(), Some(3))
    t.press("down down")
    assert_eq(selected(), Some(0))
    t.press("up")
    assert_eq(selected(), Some(4))
    t.press("up up")
    assert_eq(selected(), Some(1))
    t.press("enter")
    assert_eq(log, ["新建文件"])
    assert_eq(events, [Confirmed(1)])
    // 带动作的命令：先派发动作，再调回调
    log.clear()
    events.clear()
    t.press("down enter")
    assert_eq(log, ["动作", "保存文件"])
    assert_eq(events, [Confirmed(3)])
    ignore(subs)
  })
}

///|
test "命令面板：点击命令确认；点禁用的命令什么也不做；触屏一样" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, width=300.0, height=400.0, t => {
      let log = []
      let events = []
      let subs = []
      let _ = command_harness(t, log, events, subs)
      t.tap(@testing.by_text("打开文件"))
      assert_eq(log, [])
      t.tap(@testing.by_text("复制"))
      assert_eq(events, [Confirmed(4)])
      t.tap(@testing.by_text("设置"))
      assert_eq(log, ["设置"])
      ignore(subs)
    })
  }
}

///|
test "命令面板：Esc 先清空搜索词，搜索词空了再按才发出 Cancelled" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    t.type_text("复")
    t.pump(ms=200.0)
    assert_eq(state.read(t.app()).query(t.app()), "复")
    t.press("escape")
    t.pump(ms=200.0)
    assert_eq(state.read(t.app()).query(t.app()), "")
    assert_eq(events, [])
    // 清空后所有命令回来了
    t.expect_one(@testing.by_text("设置"))
    t.press("escape")
    assert_eq(events, [Cancelled])
    ignore(log)
    ignore(subs)
  })
}

///|
test "命令面板：筛选后高亮落在禁用命令上时移到第一个没禁用的；全是禁用的命令时没有高亮，回车不确认" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    // “打开”只匹配禁用的“打开文件”
    t.update(state, (s, _) => s.set_query("打开", t.app()))
    t.pump(ms=200.0)
    t.expect_one(@testing.by_text("打开文件"))
    assert_eq(state.read(t.app()).selected(t.app()), None)
    t.press("enter")
    assert_eq(log, [])
    assert_eq(events, [])
    // “文件”匹配三个，第一个是新建文件
    t.update(state, (s, _) => s.set_query("文件", t.app()))
    t.pump(ms=200.0)
    assert_eq(state.read(t.app()).selected(t.app()), Some(1))
    ignore(subs)
  })
}

///|
test "命令面板：整体换命令表后按当前搜索词重新筛选" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    t.update(state, (s, cx) => {
      s.set_entries([Item(@kit.CommandItem::new("全新的命令"))], cx)
    })
    t.redraw()
    t.expect_one(@testing.by_text("全新的命令"))
    t.expect_none(@testing.by_text("设置"))
    ignore(log)
    ignore(events)
    ignore(subs)
  })
}

///|
test "命令面板：从右往左时图标和名字靠右、快捷键靠左；浅色、深色下文字对比度不低于 4.5" {
  kit_run(width=300.0, height=400.0, direction=Rtl, t => {
    let log = []
    let events = []
    let subs = []
    let _ = command_harness(t, log, events, subs)
    let label = t.one(@testing.by_text("新建文件")).node.bounds
    let kbd = t.one(
        @testing.by_text(@kit.Kbd::format(@ui.Keystroke::parse("cmd-n"))),
      ).node.bounds
    assert_true(kbd.x < label.x)
    ignore(log)
    ignore(events)
    ignore(subs)
  })
  let results = @testing.variants(
    appearance=[Light, Dark],
    width=300.0,
    height=400.0,
    setup=kit_setup(),
    t => {
      let log = []
      let events = []
      let subs = []
      let _ = command_harness(t, log, events, subs)
      t.expect_guideline(@testing.text_contrast(min_ratio=4.5))
    },
  )
  assert_eq(results.length(), 2)
}

///|
test "命令面板：没有标题的顶层命令在前面时，后面分组的标题照样占一行、不盖住命令" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let _ = command_harness(t, log, events, subs)
    let bounds = (text : String) => t.one(@testing.by_text(text)).node.bounds
    let top = bounds("设置")
    let heading = bounds("文件")
    let first = bounds("新建文件")
    assert_true(top.y + top.height <= heading.y)
    assert_true(heading.y + heading.height <= first.y)
    ignore(subs)
  })
}
