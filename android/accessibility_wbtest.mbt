///|
/// `TextRun` 节点：值是文字，`character_lengths` 是每个字形簇的 UTF-8 字节数。
fn text_run(text : String, clusters : Array[String]) -> @ui.Node {
  let node = @ui.Node(TextRun)
  node.set_value(text)
  node.set_character_lengths(clusters.map(c => @utf8.encode(c[:]).length()))
  node
}

///|
test "字形簇边界换成 UTF-16 偏移：代理对占两个单位" {
  // a、😀（代理对）、é（e 加组合重音，一个字形簇两个字符）、b
  let run = text_run("a😀e\u0301b", ["a", "😀", "e\u0301", "b"])
  inspect(cluster_offsets(run), content="[0, 1, 3, 5, 6]")
}

///|
test "字形簇边界：中文和空文字" {
  inspect(
    cluster_offsets(text_run("你好", ["你", "好"])),
    content="[0, 1, 2]",
  )
  inspect(cluster_offsets(text_run("", [])), content="[0]")
}

///|
test "密码框的圆点每个一个单位" {
  inspect(
    cluster_offsets(text_run("•••", ["•", "•", "•"])),
    content="[0, 1, 2, 3]",
  )
}

///|
test "角色对应的控件类名" {
  inspect(class_of(Button), content="android.widget.Button")
  inspect(class_of(PasswordInput), content="android.widget.EditText")
  inspect(class_of(Switch), content="android.widget.Switch")
  inspect(class_of(GenericContainer), content="android.view.View")
}

///|
/// 按中文翻译一个节点。
fn android_json(node : @ui.Node) -> Map[String, Json] {
  let window = @ui.Window::new(@ui.App::new())
  let words = @a11y.Words::of(@i18n.Locale::of("zh-CN"))
  match node_json(window, words, @ui.NodeId::from_u64(1UL), node) {
    Object(map) => map
    _ => panic()
  }
}

///|
fn text_of(json : Map[String, Json], key : String) -> String? {
  match json.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn int_of(json : Map[String, Json], key : String) -> Int32 {
  match json.get(key) {
    Some(Number(n, ..)) => n.to_int()
    _ => 0
  }
}

///|
test "当前项、弹出种类进状态描述；下拉框的弹出读屏自己念" {
  let page = @ui.Node(Button)
  page.set_label("第 2 页")
  page.set_aria_current(Page)
  assert_eq(text_of(android_json(page), "sd"), Some("当前页"))
  let step = @ui.Node(Button)
  step.set_aria_current(Step)
  step.set_value("2 / 3")
  step.set_label("地址")
  assert_eq(text_of(android_json(step), "sd"), Some("2 / 3, 当前步骤"))
  let color = @ui.Node(Button)
  color.set_has_popup(Dialog)
  let json = android_json(color)
  assert_eq(int_of(json, "pop"), 1)
  assert_eq(text_of(json, "sd"), Some("弹出对话框"))
  let combo = @ui.Node(ComboBox)
  combo.set_has_popup(Listbox)
  let json = android_json(combo)
  assert_eq(int_of(json, "pop"), 1)
  assert_eq(text_of(json, "sd"), None)
}

///|
test "展开、收起只给和当前状态相反的动作；没有动作时用文字" {
  let menu = @ui.Node(Button)
  menu.add_action(Expand)
  menu.add_action(Collapse)
  menu.set_expanded(true)
  let json = android_json(menu)
  assert_eq(int_of(json, "a"), ACT_COLLAPSE)
  assert_eq(int_of(json, "ex"), 1)
  assert_eq(text_of(json, "sd"), None)
  menu.set_expanded(false)
  assert_eq(int_of(android_json(menu), "a"), ACT_EXPAND)
  let trigger = @ui.Node(Button)
  trigger.set_expanded(true)
  assert_eq(text_of(android_json(trigger), "sd"), Some("已展开"))
}

///|
test "勾选和开关：状态描述非空时把勾选状态一起写上，混合态总写" {
  let check = @ui.Node(CheckBox)
  check.set_toggled(True)
  let json = android_json(check)
  assert_eq(int_of(json, "tg"), 1)
  assert_eq(text_of(json, "sd"), None)
  check.set_aria_current(True)
  assert_eq(text_of(android_json(check), "sd"), Some("已选中, 当前项"))
  let mixed = @ui.Node(CheckBox)
  mixed.set_toggled(Mixed)
  let json = android_json(mixed)
  assert_eq(int_of(json, "tg"), 2)
  assert_eq(text_of(json, "sd"), Some("部分选中"))
  let switch_ = @ui.Node(Switch)
  switch_.set_toggled(False)
  switch_.set_busy()
  assert_eq(text_of(android_json(switch_), "sd"), Some("关, 忙碌"))
}

///|
test "标题级别、忙碌、状态描述和只读" {
  let heading = @ui.Node(Heading)
  heading.set_level(2)
  let json = android_json(heading)
  assert_eq(text_of(json, "sd"), Some("2 级"))
  assert_true((int_of(json, "f") & F_HEADING) != 0)
  let tree = @ui.Node(Tree)
  tree.set_state_description("已同步")
  tree.set_busy()
  assert_eq(text_of(android_json(tree), "sd"), Some("已同步, 忙碌"))
  let input = @ui.Node(TextInput)
  input.set_read_only()
  input.set_value("abc")
  let json = android_json(input)
  assert_eq(text_of(json, "sd"), Some("只读"))
  assert_true((int_of(json, "f") & F_EDITABLE) == 0)
}

///|
test "无效和必填：控件带错误说明的引用，分组不带；必填写进状态描述" {
  let input = @ui.Node(TextInput)
  input.set_required()
  input.set_invalid(True)
  input.set_described_by([@ui.NodeId::from_u64(7UL)])
  let json = android_json(input)
  assert_true((int_of(json, "f") & F_INVALID) != 0)
  assert_true((int_of(json, "f") & F_REQUIRED) != 0)
  // TalkBack 不念原生的必填标记，词要在状态描述里；也没有单独的 rq 键
  assert_eq(text_of(json, "sd"), Some("必填, 输入无效"))
  assert_eq(json.get("rq"), None)
  assert_eq(json.get("db"), Some(Json::array([Json::string("7")])))
  let group = @ui.Node(Group)
  group.set_invalid(True)
  group.set_described_by([@ui.NodeId::from_u64(7UL)])
  assert_eq(android_json(group).get("db"), None)
}

///|
test "位置和多选走集合信息，排序进状态描述且不重复念同义说明" {
  let item = @ui.Node(ListItem)
  item.set_position_in_set(2)
  item.set_size_of_set(5)
  let json = android_json(item)
  assert_eq(
    json.get("pos"),
    Some(Json::array([Json::number(2.0), Json::number(5.0)])),
  )
  assert_eq(text_of(json, "sd"), None)
  let tree = @ui.Node(Tree)
  tree.set_multiselectable()
  assert_true((int_of(android_json(tree), "f") & F_MULTISELECTABLE) != 0)
  let header = @ui.Node(ColumnHeader)
  header.set_label("价格")
  header.set_sort_direction(Ascending)
  header.set_description("升序")
  header.set_row_index(0)
  header.set_column_index(1)
  let json = android_json(header)
  assert_eq(text_of(json, "sd"), Some("升序"))
  assert_eq(text_of(json, "d"), None)
  assert_true((int_of(json, "f") & F_CELL_HEADER) != 0)
  assert_eq(
    json.get("ce"),
    Some(
      Json::array([
        Json::number(0.0),
        Json::number(1.0),
        Json::number(1.0),
        Json::number(1.0),
      ]),
    ),
  )
  let table = @ui.Node(Table)
  table.set_row_count(10)
  table.set_column_count(3)
  assert_eq(
    android_json(table).get("tb"),
    Some(Json::array([Json::number(10.0), Json::number(3.0)])),
  )
}

///|
test "有增减动作的节点当作 SeekBar，能翻页滚动的除外" {
  let rating = @ui.Node(RadioGroup)
  rating.add_action(Increment)
  rating.add_action(Decrement)
  let json = android_json(rating)
  assert_eq(text_of(json, "k"), Some("android.widget.SeekBar"))
  assert_eq(int_of(json, "a"), ACT_INCREMENT | ACT_DECREMENT)
  let scroller = @ui.Node(Region)
  scroller.add_action(Increment)
  scroller.add_action(ScrollDown)
  assert_eq(text_of(android_json(scroller), "k"), Some("android.view.View"))
}

///|
test "必填的勾选框：状态描述里带着勾选状态，不然读屏只念“必填”" {
  let terms = @ui.Node(CheckBox)
  terms.set_label("同意条款")
  terms.set_toggled(False)
  terms.set_required()
  assert_eq(text_of(android_json(terms), "sd"), Some("未选中, 必填"))
}

///|
test "无名容器上单独的弹出状态不念；有名字的和没有子节点的照常" {
  let table = @ui.Node(Table)
  table.set_has_popup(Menu)
  table.push_child(@ui.NodeId::from_u64(2UL))
  let json = android_json(table)
  assert_eq(int_of(json, "pop"), 1)
  assert_eq(text_of(json, "sd"), None)
  let named = @ui.Node(Table)
  named.set_label("人员")
  named.set_has_popup(Menu)
  named.push_child(@ui.NodeId::from_u64(2UL))
  assert_eq(text_of(android_json(named), "sd"), Some("弹出菜单"))
}

///|
test "树的集合信息是层级结构" {
  let tree = @ui.Node(Tree)
  assert_eq(int_of(android_json(tree), "hi"), 1)
  assert_eq(android_json(@ui.Node(List)).get("hi"), None)
}
