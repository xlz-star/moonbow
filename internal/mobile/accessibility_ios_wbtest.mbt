///|
/// 按中文翻译一个节点。
fn ios_json(node : @ui.Node) -> Map[String, Json] {
  let words = @a11y.Words::of(@i18n.Locale::of("zh-CN"))
  match ios_node_json(words, @ui.NodeId::from_u64(1UL), node) {
    Object(map) => map
    _ => panic()
  }
}

///|
fn str(json : Map[String, Json], key : String) -> String? {
  match json.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn traits(json : Map[String, Json]) -> Int32 {
  match json.get("traits") {
    Some(Number(n, ..)) => n.to_int()
    _ => 0
  }
}

///|
fn number_array(values : Array[Int32]) -> Json {
  Json::array(values.map(v => Json::number(v.to_double())))
}

///|
/// 自定义动作的 (动作编号, 参数, 名字)。
fn custom(json : Map[String, Json]) -> Array[(Int32, Int32, String)] {
  guard json.get("custom") is Some(Array(items)) else { return [] }
  items.map(item => {
    match item {
      Array([Number(code, ..), Number(arg, ..), String(name)]) =>
        (code.to_int(), arg.to_int(), name)
      _ => panic()
    }
  })
}

///|
test "当前项、弹出种类、位置念在值里；标签页的序号读屏自己念" {
  let page = @ui.Node(Button)
  page.set_label("第 2 页")
  page.set_aria_current(Page)
  assert_eq(str(ios_json(page), "value"), Some("当前页"))
  let step = @ui.Node(ListItem)
  step.set_aria_current(Step)
  step.set_position_in_set(2)
  step.set_size_of_set(3)
  step.set_label("地址")
  assert_eq(
    str(ios_json(step), "value"),
    Some("当前步骤, 第 2 项，共 3 项"),
  )
  let tab = @ui.Node(Tab)
  tab.set_position_in_set(1)
  tab.set_size_of_set(3)
  tab.set_label("常规")
  assert_eq(str(ios_json(tab), "value"), None)
  let menu = @ui.Node(Button)
  menu.set_label("更多")
  menu.set_has_popup(Menu)
  assert_eq(str(ios_json(menu), "value"), Some("弹出菜单"))
}

///|
test "开关用 ToggleButton 特征和 1/0；还有别的状态时整句念；复选框读出没选中和混合" {
  let switch_ = @ui.Node(Switch)
  switch_.set_label("蓝牙")
  switch_.set_toggled(True)
  let json = ios_json(switch_)
  assert_true((traits(json) & IOS_TOGGLE) != 0)
  assert_eq(str(json, "value"), Some("1"))
  assert_eq(str(json, "toggleWord"), Some("开"))
  switch_.set_busy()
  let json = ios_json(switch_)
  assert_true((traits(json) & IOS_TOGGLE) == 0)
  assert_eq(str(json, "value"), Some("开, 忙碌"))
  let check = @ui.Node(CheckBox)
  check.set_toggled(False)
  assert_eq(str(ios_json(check), "value"), Some("未选中"))
  check.set_toggled(Mixed)
  assert_eq(str(ios_json(check), "value"), Some("部分选中"))
  check.set_toggled(True)
  let json = ios_json(check)
  assert_true((traits(json) & IOS_SELECTED) != 0)
  assert_eq(str(json, "value"), None)
}

///|
test "展开状态单独给，能点的节点另给展开收起动作；标题级别走属性文字" {
  let item = @ui.Node(TreeItem)
  item.set_label("src")
  item.set_level(2)
  item.set_expanded(false)
  item.add_action(Click)
  item.add_action(Expand)
  item.add_action(Collapse)
  let json = ios_json(item)
  assert_eq(json.get("expanded"), Some(Json::boolean(false)))
  assert_eq(str(json, "expandedWord"), Some("已收起"))
  assert_eq(str(json, "value"), Some("2 级"))
  assert_eq(custom(json), [(IOS_ACT_EXPAND, 0, "展开")])
  let heading = @ui.Node(Heading)
  heading.set_label("设置")
  heading.set_level(3)
  let json = ios_json(heading)
  assert_eq(json.get("level"), Some(Json::number(3.0)))
  assert_eq(str(json, "value"), None)
  assert_true((traits(json) & IOS_HEADER) != 0)
}

///|
test "表单状态：必填、无效、只读念在值里，控件带错误说明，分组的状态接在名字后" {
  let input = @ui.Node(TextInput)
  input.set_labelled_by([@ui.NodeId::from_u64(5UL)])
  input.set_placeholder("name@example.com")
  input.set_value("x")
  input.set_required()
  input.set_invalid(True)
  input.set_read_only()
  input.set_described_by([@ui.NodeId::from_u64(7UL)])
  let json = ios_json(input)
  assert_eq(str(json, "name"), None)
  assert_eq(str(json, "value"), Some("x, 只读, 必填, 输入无效"))
  assert_eq(json.get("db"), Some(Json::array([Json::string("7")])))
  assert_eq(json.get("lb"), Some(Json::array([Json::string("5")])))
  let group = @ui.Node(Group)
  group.push_child(@ui.NodeId::from_u64(9UL))
  group.set_required()
  group.set_described_by([@ui.NodeId::from_u64(7UL)])
  let json = ios_json(group)
  assert_eq(str(json, "suffix"), Some("必填"))
  assert_eq(json.get("db"), None)
  assert_eq(json.get("group"), Some(Json::number(2.0)))
}

///|
test "增减动作让任何角色可调节；可调节的分组自己成为元素" {
  let rating = @ui.Node(RadioGroup)
  rating.set_label("评分")
  rating.set_value("3 / 5")
  rating.push_child(@ui.NodeId::from_u64(2UL))
  rating.add_action(Increment)
  let json = ios_json(rating)
  assert_true((traits(json) & IOS_ADJUSTABLE) != 0)
  assert_eq(json.get("group"), None)
  assert_eq(json.get("leaf"), Some(Json::boolean(true)))
  assert_eq(str(json, "value"), Some("3 / 5"))
  let slider = @ui.Node(Slider)
  slider.set_numeric_value(25.0)
  slider.set_max_numeric_value(50.0)
  assert_eq(str(ios_json(slider), "value"), Some("50%"))
}

///|
test "排序、多选、状态描述和表格行列" {
  let header = @ui.Node(ColumnHeader)
  header.set_label("价格")
  header.set_sort_direction(Ascending)
  header.set_description("升序")
  header.set_row_index(0)
  header.set_column_index(1)
  let json = ios_json(header)
  assert_eq(str(json, "value"), Some("升序"))
  assert_eq(str(json, "hint"), None)
  assert_eq(json.get("cell"), Some(number_array([0, 1, 1, 1])))
  let table = @ui.Node(Grid)
  table.set_row_count(4)
  table.set_column_count(3)
  table.set_multiselectable()
  table.set_state_description("已更新")
  table.push_child(@ui.NodeId::from_u64(2UL))
  let json = ios_json(table)
  assert_eq(json.get("group"), Some(Json::number(3.0)))
  assert_eq(json.get("table"), Some(number_array([4, 3])))
  assert_eq(str(json, "suffix"), Some("已更新, 可多选"))
}

///|
test "自定义动作：关闭按语言命名，长按菜单另给动作" {
  let dialog = @ui.Node(Dialog)
  dialog.set_custom_actions([
    @ui.CustomAction(@ui.access_dismiss_action_id, "关闭"),
    @ui.CustomAction(1, "暂停"),
  ])
  dialog.add_action(ShowContextMenu)
  let english = ios_node_json(
    @a11y.Words::of(@i18n.Locale::of("en-US")),
    @ui.NodeId::from_u64(1UL),
    dialog,
  )
  guard english is Object(json) else { panic() }
  assert_eq(custom(json), [
    (IOS_ACT_CUSTOM, @ui.access_dismiss_action_id, "Close"),
    (IOS_ACT_CUSTOM, 1, "暂停"),
    (IOS_ACT_SHOW_CONTEXT_MENU, 0, "Show menu"),
  ])
}

///|
test "隐藏节点和 TextRun 只给隐藏标记" {
  let run = @ui.Node(TextRun)
  run.set_value("abc")
  assert_eq(ios_json(run).get("value"), None)
  assert_eq(ios_json(run).get("hidden"), Some(Json::boolean(true)))
}

///|
test "步进器读数本身，表格的行不重复念单元格的文字" {
  let stepper = @ui.Node(SpinButton)
  stepper.set_label("字号")
  stepper.set_numeric_value(13.0)
  stepper.set_min_numeric_value(8.0)
  stepper.set_max_numeric_value(40.0)
  assert_eq(str(ios_json(stepper), "value"), Some("13"))
  let row = @ui.Node(Row)
  row.set_label("1001, 林晓, 研发")
  row.push_child(@ui.NodeId::from_u64(2UL))
  let json = ios_json(row)
  assert_eq(json.get("group"), Some(Json::number(2.0)))
  assert_eq(str(json, "name"), None)
}

///|
test "没有子节点也没有名字的容器不成读屏元素，有名字的空列表保留" {
  let empty = @ui.Node(ScrollView)
  let json = ios_json(empty)
  assert_eq(json.get("leaf"), None)
  assert_eq(json.get("group"), None)
  let list = @ui.Node(List)
  list.set_label("待办")
  assert_eq(ios_json(list).get("leaf"), Some(Json::boolean(true)))
}
