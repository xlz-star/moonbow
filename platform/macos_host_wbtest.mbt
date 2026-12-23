///|
fn field(json : Json, key : String) -> Json? {
  match json {
    Object(map) => map.get(key)
    _ => None
  }
}

///|
fn str_field(json : Json, key : String) -> String? {
  match field(json, key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn strings_of(json : Json?) -> Array[String] {
  match json {
    Some(Array(items)) =>
      items.filter_map(item => {
        match item {
          String(s) => Some(s)
          _ => None
        }
      })
    _ => []
  }
}

///|
test "读屏角色映射：按钮、勾选、滑块、文本框、密码框、链接、滚动区、对话框" {
  assert_eq(ax_role(Button), ("AXButton", ""))
  assert_eq(ax_role(CheckBox), ("AXCheckBox", ""))
  assert_eq(ax_role(Switch), ("AXCheckBox", "AXSwitch"))
  assert_eq(ax_role(RadioButton), ("AXRadioButton", ""))
  assert_eq(ax_role(Slider), ("AXSlider", ""))
  assert_eq(ax_role(SpinButton), ("AXIncrementor", ""))
  assert_eq(ax_role(TextInput), ("AXTextField", ""))
  assert_eq(ax_role(EmailInput), ("AXTextField", ""))
  assert_eq(ax_role(PasswordInput), ("AXTextField", "AXSecureTextField"))
  assert_eq(ax_role(MultilineTextInput), ("AXTextArea", ""))
  assert_eq(ax_role(Link), ("AXLink", ""))
  assert_eq(ax_role(Label), ("AXStaticText", ""))
  assert_eq(ax_role(Image), ("AXImage", ""))
  assert_eq(ax_role(ScrollView), ("AXScrollArea", ""))
  assert_eq(ax_role(Tab), ("AXRadioButton", "AXTabButton"))
  assert_eq(ax_role(TabList), ("AXTabGroup", ""))
  assert_eq(ax_role(ComboBox), ("AXPopUpButton", ""))
  assert_eq(ax_role(Dialog), ("AXGroup", "AXApplicationDialog"))
  assert_eq(ax_role(GenericContainer), ("AXGroup", ""))
  assert_true(
    ax_title_role(Button) && ax_title_role(Link) && !ax_title_role(Image),
  )
}

///|
test "读屏节点 JSON：名字放 AXTitle，勾选三态是数字，动作和边界按平台的写法" {
  let node = @ui.Node::Node(CheckBox)
  node.set_label("自动保存")
  node.set_toggled(Mixed)
  node.set_bounds(@ui.Rect::Rect(10.0, 20.0, 110.0, 50.0))
  node.add_action(Click)
  node.push_child(@ui.NodeId::from_u64(7UL))
  let json = ax_node_json(@ui.NodeId::from_u64(42UL), node, zh_words())
  assert_eq(str_field(json, "id"), Some("42"))
  assert_eq(str_field(json, "role"), Some("AXCheckBox"))
  assert_eq(str_field(json, "title"), Some("自动保存"))
  assert_eq(field(json, "label"), None)
  assert_eq(field(json, "value"), Some(Json::number(2.0)))
  assert_eq(
    field(json, "frame"),
    Some(
      Json::array([
        Json::number(10.0),
        Json::number(20.0),
        Json::number(100.0),
        Json::number(30.0),
      ]),
    ),
  )
  assert_eq(strings_of(field(json, "actions")), ["press"])
  assert_eq(strings_of(field(json, "children")), ["7"])
  assert_eq(field(json, "enabled"), Some(Json::boolean(true)))
}

///|
test "读屏节点 JSON：图片的名字放 AXDescription，禁用和隐藏照实写，TextRun 总是隐藏" {
  let image = @ui.Node::Node(Image)
  image.set_label("头像")
  image.set_disabled()
  let json = ax_node_json(@ui.NodeId::from_u64(1UL), image, zh_words())
  assert_eq(str_field(json, "label"), Some("头像"))
  assert_eq(field(json, "title"), None)
  assert_eq(field(json, "enabled"), Some(Json::boolean(false)))
  let run = @ui.Node::Node(TextRun)
  run.set_value("abc")
  let json = ax_node_json(@ui.NodeId::from_u64(2UL), run, zh_words())
  assert_eq(field(json, "hidden"), Some(Json::boolean(true)))
  // 没有文字的文本框也带一个空串，读屏才知道它是空的
  let input = @ui.Node::Node(TextInput)
  let json = ax_node_json(@ui.NodeId::from_u64(3UL), input, zh_words())
  assert_eq(str_field(json, "value"), Some(""))
}

///|
test "窗口的树更新翻译成 JSON：完整的树带 full，按钮名字来自内容，读屏动作回到点击回调" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = Ref(0)
  let updates : Array[String] = []
  let subscription = window.observe_accessibility(event => {
    if event is Tree(update) {
      updates.push(ax_update_json(update, zh_words()))
    }
  })
  let root = () => {
    @ui.div()
    .size(200.0)
    .child(
      @ui.div()
      .id("save")
      .w(80.0)
      .h(30.0)
      .on_click((_, _, _) => clicks.val += 1)
      .child("保存"),
    )
    .into_any()
  }
  window.draw(root(), 200.0, 200.0, 1.0)
  assert_eq(updates.length(), 1)
  let json = @json.parse(updates[0])
  assert_eq(field(json, "full"), Some(Json::boolean(true)))
  assert_eq(str_field(json, "root"), Some("0"))
  let nodes = match field(json, "nodes") {
    Some(Array(nodes)) => nodes
    _ => []
  }
  let button = nodes.search_by(n => str_field(n, "role") == Some("AXButton"))
  guard button is Some(index) else { fail("树里没有按钮") }
  assert_eq(str_field(nodes[index], "title"), Some("保存"))
  assert_eq(strings_of(field(nodes[index], "actions")), ["press"])
  let id = str_field(nodes[index], "id").unwrap()
  // AXPress -> Click
  let mut node = 0UL
  for c in id {
    node = node * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
  }
  assert_true(ax_perform(window, node, 0, 0.0, ""))
  assert_eq(clicks.val, 1)
  // 不存在的节点和不支持的动作报告失败
  assert_false(ax_perform(window, 999999UL, 0, 0.0, ""))
  assert_false(ax_perform(window, node, 99, 0.0, ""))
  subscription.unsubscribe()
}

///|
fn zh_words() -> @a11y.Words {
  @a11y.Words::of(@i18n.Locale::of("zh-Hans-CN"))
}

///|
fn ax_json(node : @ui.Node) -> Json {
  ax_node_json(@ui.NodeId::from_u64(1UL), node, zh_words())
}

///|
test "读屏当前项：名字后面读“当前页 / 当前步骤”，静态文字接在值后面" {
  let link = @ui.Node(Link)
  link.set_label("第 2 页")
  link.set_aria_current(Page)
  assert_eq(str_field(ax_json(link), "title"), Some("第 2 页, 当前页"))
  let item = @ui.Node(ListItem)
  item.set_label("关于")
  item.set_aria_current(Step)
  item.set_position_in_set(2)
  item.set_size_of_set(3)
  assert_eq(
    str_field(ax_json(item), "label"),
    Some("关于, 当前步骤, 第 2 项，共 3 项"),
  )
  let text = @ui.Node(Label)
  text.set_value("首页")
  text.set_aria_current(Location)
  assert_eq(str_field(ax_json(text), "value"), Some("首页, 当前位置"))
  let other = @ui.Node(Link)
  other.set_label("第 3 页")
  other.set_aria_current(False)
  assert_eq(str_field(ax_json(other), "title"), Some("第 3 页"))
}

///|
test "读屏弹出种类和切换：菜单按钮、开关式按钮是原生角色，对话框弹出读出来" {
  let menu = @ui.Node(Button)
  menu.set_label("更多")
  menu.set_has_popup(Menu)
  menu.set_expanded(false)
  let json = ax_json(menu)
  assert_eq(str_field(json, "role"), Some("AXMenuButton"))
  assert_eq(str_field(json, "title"), Some("更多"))
  assert_eq(field(json, "expanded"), Some(Json::boolean(false)))
  let dialog = @ui.Node(Button)
  dialog.set_label("颜色")
  dialog.set_has_popup(Dialog)
  assert_eq(
    str_field(ax_json(dialog), "title"),
    Some("颜色, 弹出对话框"),
  )
  let bold = @ui.Node(Button)
  bold.set_label("加粗")
  bold.set_toggled(True)
  let json = ax_json(bold)
  assert_eq(str_field(json, "subrole"), Some("AXToggle"))
  assert_eq(field(json, "value"), Some(Json::number(1.0)))
  assert_eq(str_field(json, "title"), Some("加粗"))
  let item = @ui.Node(MenuItemCheckBox)
  item.set_label("自动换行")
  item.set_toggled(True)
  let json = ax_json(item)
  assert_eq(str_field(json, "title"), Some("自动换行, 已选中"))
  assert_eq(field(json, "value"), None)
}

///|
test "读屏标题级别、树节点层级和展开、进度忙碌" {
  let heading = @ui.Node(Heading)
  heading.set_label("设置")
  heading.set_level(2)
  let json = ax_json(heading)
  assert_eq(field(json, "value"), Some(Json::number(2.0)))
  assert_eq(str_field(json, "title"), Some("设置"))
  let tree = @ui.Node(TreeItem)
  tree.set_label("src")
  tree.set_level(2)
  tree.set_expanded(true)
  let json = ax_json(tree)
  assert_eq(field(json, "outline"), Some(Json::boolean(true)))
  assert_eq(field(json, "level"), Some(Json::number(1.0)))
  assert_eq(field(json, "expanded"), Some(Json::boolean(true)))
  assert_eq(str_field(json, "title"), None)
  assert_eq(str_field(json, "label"), Some("src"))
  let spinner = @ui.Node(ProgressIndicator)
  spinner.set_busy()
  let json = ax_json(spinner)
  assert_eq(str_field(json, "role"), Some("AXBusyIndicator"))
  assert_eq(field(json, "label"), None)
  let loading = @ui.Node(Table)
  loading.set_busy()
  assert_eq(str_field(ax_json(loading), "label"), Some("忙碌"))
}

///|
test "读屏表单状态：必填走 AXRequired，无效读出来，控件带上说明引用，分组不带" {
  let input = @ui.Node(TextInput)
  input.set_label("邮箱")
  input.set_required()
  input.set_invalid(True)
  input.set_read_only()
  input.set_described_by([@ui.NodeId::from_u64(9UL)])
  input.set_labelled_by([@ui.NodeId::from_u64(8UL)])
  let json = ax_json(input)
  assert_eq(str_field(json, "label"), Some("邮箱, 只读, 输入无效"))
  assert_eq(field(json, "required"), Some(Json::boolean(true)))
  assert_eq(field(json, "readOnly"), Some(Json::boolean(true)))
  assert_eq(strings_of(field(json, "db")), ["9"])
  assert_eq(strings_of(field(json, "lb")), ["8"])
  let group = @ui.Node(Group)
  group.set_described_by([@ui.NodeId::from_u64(9UL)])
  group.set_invalid(True)
  let json = ax_json(group)
  assert_eq(field(json, "db"), None)
  assert_eq(str_field(json, "label"), Some("输入无效"))
}

///|
test "读屏排序、表格行列和多选：排序走 AXSortDirection，kit 写的同义说明不再念" {
  let header = @ui.Node(ColumnHeader)
  header.set_label("价格")
  header.set_sort_direction(Descending)
  header.set_description("降序")
  header.set_row_index(0)
  header.set_column_index(2)
  header.set_column_span(2)
  let json = ax_json(header)
  assert_eq(field(json, "sort"), Some(Json::number(2.0)))
  assert_eq(field(json, "help"), None)
  assert_eq(str_field(json, "label"), Some("价格"))
  assert_eq(
    field(json, "cell"),
    Some(
      Json::array([
        Json::number(0.0),
        Json::number(2.0),
        Json::number(1.0),
        Json::number(2.0),
      ]),
    ),
  )
  let row = @ui.Node(Row)
  row.set_row_index(4)
  assert_eq(field(ax_json(row), "index"), Some(Json::number(4.0)))
  let table = @ui.Node(Table)
  table.set_row_count(10)
  table.set_column_count(3)
  table.set_multiselectable()
  let json = ax_json(table)
  assert_eq(field(json, "rows"), Some(Json::number(10.0)))
  assert_eq(field(json, "columns"), Some(Json::number(3.0)))
  assert_eq(str_field(json, "label"), Some("可多选"))
}

///|
test "读屏自定义动作和关闭分开，滚动到可见单列，状态描述给数值节点当值的说明" {
  let carousel = @ui.Node(Region)
  carousel.set_custom_actions([@ui.CustomAction(1, "暂停")])
  carousel.add_action(CustomAction)
  carousel.add_action(ScrollIntoView)
  carousel.add_action(Increment)
  let json = ax_json(carousel)
  assert_eq(strings_of(field(json, "actions")), [
    "increment", "scroll_to_visible",
  ])
  assert_eq(
    field(json, "custom"),
    Some(
      Json::array([Json::array([Json::number(1.0), Json::string("暂停")])]),
    ),
  )
  let dialog = @ui.Node(Dialog)
  dialog.set_custom_actions([
    @ui.CustomAction(@ui.access_dismiss_action_id, "关闭"),
  ])
  dialog.add_action(CustomAction)
  dialog.set_modal()
  let json = ax_json(dialog)
  assert_eq(strings_of(field(json, "actions")), ["cancel"])
  assert_eq(field(json, "custom"), None)
  assert_eq(field(json, "modal"), Some(Json::boolean(true)))
  let slider = @ui.Node(Slider)
  slider.set_numeric_value(3.0)
  slider.set_state_description("三星")
  assert_eq(str_field(ax_json(slider), "valuedesc"), Some("三星"))
}

///|
test "读屏状态词跟着窗口语言" {
  let link = @ui.Node(Link)
  link.set_label("Page 2")
  link.set_aria_current(Page)
  let english = ax_node_json(
    @ui.NodeId::from_u64(1UL),
    link,
    @a11y.Words::of(@i18n.Locale::of("fr-FR")),
  )
  assert_eq(str_field(english, "title"), Some("Page 2, current page"))
  let hant = ax_node_json(
    @ui.NodeId::from_u64(1UL),
    link,
    @a11y.Words::of(@i18n.Locale::of("zh-TW")),
  )
  assert_eq(str_field(hant, "title"), Some("Page 2, 目前頁面"))
}

///|
test "菜单快捷键：命令、控制、选项修饰键才交给系统，单字符和方向键留给框架" {
  let cmd = 0x100000
  let shift = 0x20000
  let ctrl = 0x40000
  let opt = 0x80000
  assert_eq(menu_key(@ui.Keystroke::parse("cmd-s")), Some(("s", cmd)))
  assert_eq(
    menu_key(@ui.Keystroke::parse("cmd-shift-z")),
    Some(("z", cmd | shift)),
  )
  assert_eq(
    menu_key(@ui.Keystroke::parse("ctrl-alt-n")),
    Some(("n", ctrl | opt)),
  )
  assert_eq(menu_key(@ui.Keystroke::parse("cmd-enter")), Some(("\r", cmd)))
  assert_eq(menu_key(@ui.Keystroke::parse("cmd-up")), Some(("\u{f700}", cmd)))
  assert_eq(
    menu_key(@ui.Keystroke::parse("cmd-backspace")),
    Some(("\u{8}", cmd)),
  )
  // 没有这三个修饰键的会被系统菜单抢在输入框前面，不交给系统
  assert_eq(menu_key(@ui.Keystroke::parse("=")), None)
  assert_eq(menu_key(@ui.Keystroke::parse("shift-a")), None)
  assert_eq(menu_key(@ui.Keystroke::parse("up")), None)
  assert_eq(menu_key(@ui.Keystroke::parse("enter")), None)
  // 功能键不会和文字输入冲突
  assert_eq(menu_key(@ui.Keystroke::parse("f5")), Some(("\u{f708}", 0)))
  assert_eq(
    menu_key(@ui.Keystroke::parse("shift-f12")),
    Some(("\u{f70f}", shift)),
  )
  assert_eq(function_key_number("f1"), 1)
  assert_eq(function_key_number("f24"), 24)
  assert_eq(function_key_number("f25"), 0)
  assert_eq(function_key_number("fx"), 0)
}

///|
test "菜单栏 JSON：标准项名字、快捷键、可用和勾选，子菜单保留层次" {
  let app = @ui.App::new()
  let save = @ui.action("test::Save")
  app.bind_keys([@ui.KeyBinding::new("cmd-s", save)])
  app.set_app_name("笔记")
  app.set_menu_bar([
    @ui.MenuItem::menu("文件", [
      @ui.MenuItem::item("保存", action=save).with_checked(_ => true),
      @ui.MenuItem::separator(),
      @ui.MenuItem::standard(Quit),
    ]),
  ])
  let json = @json.parse(menu_bar_json(app.resolve_menu_bar()))
  guard json is Array([file]) else {
    fail("菜单栏应该只有一个顶层菜单")
  }
  assert_eq(str_field(file, "kind"), Some("submenu"))
  assert_eq(str_field(file, "label"), Some("文件"))
  let children = match field(file, "children") {
    Some(Array(items)) => items
    _ => []
  }
  assert_eq(children.length(), 3)
  assert_eq(str_field(children[0], "key"), Some("s"))
  assert_eq(field(children[0], "mods"), Some(Json::number(1048576.0)))
  assert_eq(field(children[0], "checked"), Some(Json::boolean(true)))
  // 没有窗口处理这个动作：不可用
  assert_eq(field(children[0], "enabled"), Some(Json::boolean(false)))
  assert_eq(str_field(children[1], "kind"), Some("separator"))
  assert_eq(str_field(children[2], "standard"), Some("quit"))
  assert_eq(field(children[2], "native"), Some(Json::boolean(true)))
  assert_eq(str_field(children[2], "label"), Some("Quit 笔记"))
}

///|
test "托盘 JSON：三种图标、可点击标记和菜单" {
  let app = @ui.App::new()
  app.set_tray(
    @ui.Tray::new(
      Symbol("bell.fill"),
      tooltip="提醒",
      title="3",
      menu=[@ui.MenuItem::item("打开")],
      on_click=(_, _) => (),
    ),
  )
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  let json = @json.parse(tray_json(tray))
  assert_eq(str_field(json, "tooltip"), Some("提醒"))
  assert_eq(str_field(json, "title"), Some("3"))
  assert_eq(field(json, "clickable"), Some(Json::boolean(true)))
  let icon = field(json, "icon").unwrap()
  assert_eq(str_field(icon, "kind"), Some("symbol"))
  assert_eq(str_field(icon, "name"), Some("bell.fill"))
  app.set_tray(@ui.Tray::new(Image(b"\x89PNG", template=true)))
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  let icon = field(@json.parse(tray_json(tray)), "icon").unwrap()
  assert_eq(str_field(icon, "kind"), Some("image"))
  assert_eq(field(icon, "template"), Some(Json::boolean(true)))
  app.set_tray(@ui.Tray::new(Text("MB")))
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  let icon = field(@json.parse(tray_json(tray)), "icon").unwrap()
  assert_eq(str_field(icon, "text"), Some("MB"))
}

///|
test "宿主事件的拆分和十六进制解析" {
  assert_eq(split_event("menu\nmenu/0/1"), ("menu", "menu/0/1"))
  assert_eq(split_event("tray_click\nleft"), ("tray_click", "left"))
  assert_eq(split_event("locale\n"), ("locale", ""))
  assert_eq(split_event("locale"), ("locale", ""))
  // 负载里还有换行时只拆第一个
  assert_eq(split_event("view_event\na\nb"), ("view_event", "a\nb"))
  assert_eq(parse_hex("1f"), 31UL)
  assert_eq(parse_hex("ABCdef"), 0xABCDEFUL)
  assert_eq(parse_hex("7ff1234abcd"), 0x7ff1234abcdUL)
  assert_eq(parse_hex(""), 0UL)
}

///|
test "触控板阶段和单位换算" {
  assert_eq(trackpad_phase(Started), Begin)
  assert_eq(trackpad_phase(Moved), Update)
  assert_eq(trackpad_phase(Ended), End)
  assert_eq(trackpad_phase(Cancelled), Cancel)
  // 系统的旋转是逆时针为正的度数；框架顺时针为正的弧度
  assert_true((-90.0 * degrees_to_radians + 1.5707963).abs() < 0.0001)
}
