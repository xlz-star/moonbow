// 命令面板的匹配和筛选（私有的部分）。

///|
test "命令匹配：连续子串优先；模糊时按顺序找每个字符，相邻的命中并成一段；不分大小写；空白忽略" {
  // 连续子串
  assert_eq(command_match_ranges("file", "New File", true), Some([(4, 8)]))
  assert_eq(command_match_ranges("FILE", "new file", false), Some([(4, 8)]))
  // 模糊：n、f 依次出现
  assert_eq(
    command_match_ranges("nf", "New File", true),
    Some([(0, 1), (4, 5)]),
  )
  // 空白不算，连着的命中并成一段
  assert_eq(
    command_match_ranges("n f", "New File", true),
    Some([(0, 1), (4, 5)]),
  )
  assert_eq(command_match_ranges("ew", "New File", true), Some([(1, 3)]))
  // 顺序不对不匹配
  assert_eq(command_match_ranges("fn", "New File", true), None)
  // 非模糊：必须是连续子串
  assert_eq(command_match_ranges("nf", "New File", false), None)
  // 中文按字符
  assert_eq(
    command_match_ranges("新件", "新建文件", true),
    Some([(0, 1), (3, 4)]),
  )
  // 空搜索词匹配一切
  assert_eq(command_match_ranges("  ", "abc", true), Some([]))
}

///|
test "命令匹配：关键词也算，名字不匹配时用它们" {
  let item = CommandItem::new("退出").keywords(["quit", "exit"])
  assert_true(item.matches("qt", true))
  assert_true(item.matches("exit", false))
  assert_false(item.matches("qt", false))
  assert_false(item.matches("save", true))
  assert_true(item.matches("退", false))
}

///|
fn sample_model(fuzzy~ : Bool = true) -> CommandModel {
  {
    entries: [
      Item(CommandItem::new("设置")),
      Separator,
      Group(
        CommandGroup::new()
        .label("文件")
        .item(CommandItem::new("新建文件"))
        .item(CommandItem::new("打开文件")),
      ),
      Separator,
      Separator,
      Group(
        CommandGroup::new().label("编辑").item(CommandItem::new("复制")),
      ),
      Separator,
    ],
    sections: [],
    fuzzy,
    filterable: true,
    query: "",
    empty: None,
  }
}

///|
test "命令表筛选：零散命令、组各成一段；分隔线只在前后都有内容时画，连续的合并" {
  let model = sample_model()
  model.filter("")
  assert_eq(
    model.sections.map(s => (s.heading, s.separator, s.rows.map(r => r.index))),
    [
      (None, false, [0]),
      (Some("文件"), true, [1, 2]),
      (Some("编辑"), true, [3]),
    ],
  )
}

///|
test "命令表筛选：没有匹配的组整个不显示，序号不变；筛到最前的段上面不画分隔线；末尾的分隔线去掉" {
  let model = sample_model()
  model.filter("复")
  assert_eq(
    model.sections.map(s => (s.heading, s.separator, s.rows.map(r => r.index))),
    [(Some("编辑"), false, [3])],
  )
  model.filter("文件")
  assert_eq(
    model.sections.map(s => (s.heading, s.separator, s.rows.map(r => r.index))),
    [(Some("文件"), false, [1, 2])],
  )
  model.filter("不存在")
  assert_eq(model.sections.length(), 0)
  // 搜索词前后的空白去掉
  model.filter("  设置  ")
  assert_eq(model.sections.length(), 1)
}

///|
test "命令表筛选：关掉筛选时所有命令都显示（外部数据源已经筛过）" {
  let model = sample_model()
  model.filterable = false
  model.filter("zzz")
  assert_eq(model.sections.length(), 3)
}
