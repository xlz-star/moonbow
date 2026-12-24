///|
test "快捷键显示：修饰键在前、按键在后，特殊键用常见的写法" {
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("ctrl-shift-s")), [
    "Ctrl", "Shift", "S",
  ])
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("alt-enter")), ["Alt", "Enter"])
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("cmd-k")), ["Super", "K"])
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("f5")), ["F5"])
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("ctrl-pageup")), [
    "Ctrl", "PgUp",
  ])
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("escape")), ["Esc"])
  assert_eq(shortcut_tokens(@ui.Keystroke::parse("ctrl-alt-delete")), [
    "Ctrl", "Alt", "Del",
  ])
}

///|
test "桌面菜单：去掉 macOS 独有的标准项和没有动作的“关于”，保留退出，分隔线不重复也不在两头" {
  let app = @ui.App::new()
  app.set_app_name("笔记")
  app.set_menu_bar([
    @ui.MenuItem::app_menu(first=[@ui.MenuItem::item("偏好设置…")]),
    @ui.MenuItem::menu("窗口", [@ui.MenuItem::standard(BringAllToFront)]),
  ])
  let items = visible_menu_items(app.resolve_menu_bar())
  // 只有 macOS 独有项的“窗口”菜单整个去掉
  assert_eq(items.length(), 1)
  let labels = items[0].children.map(item => item.label)
  assert_true(labels.contains("偏好设置…"))
  assert_true(labels.contains("Quit 笔记"))
  for item in items[0].children {
    assert_true(item.standard is (None | Some(Quit)))
  }
  // 分隔线不在开头、结尾，也不连续
  let kids = items[0].children
  assert_true(!(kids[0].kind is Separator))
  assert_true(!(kids[kids.length() - 1].kind is Separator))
  for i in 1..<kids.length() {
    assert_true(!(kids[i].kind is Separator && kids[i - 1].kind is Separator))
  }
}

///|
test "桌面菜单：应用给了动作的“关于”保留" {
  let app = @ui.App::new()
  let about = @ui.action("test::About")
  app.set_menu_bar([
    @ui.MenuItem::menu("帮助", [
      @ui.MenuItem::standard(About).with_on_select(_ => ()),
      @ui.MenuItem::item("文档", action=about),
    ]),
  ])
  let items = visible_menu_items(app.resolve_menu_bar())
  assert_eq(items[0].children.length(), 2)
}

///|
test "桌面菜单 JSON：快捷键是显示项，可用、勾选照实写，层次保留" {
  let app = @ui.App::new()
  let save = @ui.action("test::Save")
  app.bind_keys([@ui.KeyBinding::new("ctrl-s", save)])
  app.set_menu_bar([
    @ui.MenuItem::menu("文件", [
      @ui.MenuItem::item("保存", action=save).with_checked(_ => true),
      @ui.MenuItem::separator(),
      @ui.MenuItem::item("导出", on_select=_ => ()).with_shortcut(
        "ctrl-shift-e",
      ),
    ]),
  ])
  let json = @json.parse(
    desktop_menu_json(visible_menu_items(app.resolve_menu_bar())),
  )
  guard json is Array([file]) else {
    fail("菜单栏应该只有一个顶层菜单")
  }
  assert_eq(str_field(file, "kind"), Some("submenu"))
  let children = match field(file, "children") {
    Some(Array(items)) => items
    _ => []
  }
  assert_eq(children.length(), 3)
  assert_eq(strings_of(field(children[0], "shortcut")), ["Ctrl", "S"])
  assert_eq(field(children[0], "checked"), Some(Json::boolean(true)))
  // 没有窗口处理这个动作：不可用
  assert_eq(field(children[0], "enabled"), Some(Json::boolean(false)))
  assert_eq(str_field(children[1], "kind"), Some("separator"))
  assert_eq(strings_of(field(children[2], "shortcut")), ["Ctrl", "Shift", "E"])
  assert_eq(field(children[2], "enabled"), Some(Json::boolean(true)))
}

///|
test "桌面托盘 JSON：图片、文字和 Symbol（取首字母），没有提示时用标题" {
  let app = @ui.App::new()
  app.set_tray(
    @ui.Tray::new(
      Symbol("bell.fill"),
      title="3",
      menu=[@ui.MenuItem::item("打开"), @ui.MenuItem::standard(Hide)],
      on_click=(_, _) => (),
    ),
  )
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  let json = @json.parse(desktop_tray_json(tray))
  assert_eq(str_field(json, "tooltip"), Some("3"))
  assert_eq(field(json, "clickable"), Some(Json::boolean(true)))
  let icon = field(json, "icon").unwrap()
  assert_eq(str_field(icon, "kind"), Some("text"))
  assert_eq(str_field(icon, "text"), Some("B"))
  // macOS 独有的“隐藏”不进托盘菜单
  match field(json, "menu") {
    Some(Array(items)) => assert_eq(items.length(), 1)
    _ => fail("托盘菜单丢了")
  }
  app.set_tray(@ui.Tray::new(Text("Moonbow")))
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  let icon = field(@json.parse(desktop_tray_json(tray)), "icon").unwrap()
  assert_eq(str_field(icon, "text"), Some("Mo"))
  app.set_tray(
    @ui.Tray::new(Image(b"\x89PNG", template=true), tooltip="提醒"),
  )
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  let json = @json.parse(desktop_tray_json(tray))
  assert_eq(str_field(field(json, "icon").unwrap(), "kind"), Some("image"))
  assert_eq(str_field(json, "tooltip"), Some("提醒"))
}

///|
test "通知 JSON：编号、标题、副标题、正文、静音" {
  let n = @ui.Notification::new(
    "标题",
    "正文",
    id="n-1",
    subtitle="副标题",
    silent=true,
  )
  let json = @json.parse(desktop_notification_json(n))
  assert_eq(str_field(json, "id"), Some("n-1"))
  assert_eq(str_field(json, "title"), Some("标题"))
  assert_eq(str_field(json, "subtitle"), Some("副标题"))
  assert_eq(str_field(json, "body"), Some("正文"))
  assert_eq(field(json, "silent"), Some(Json::boolean(true)))
}

///|
test "读屏角色名：和 C 一侧的角色表一致" {
  assert_eq(desktop_role(Button), "button")
  assert_eq(desktop_role(DefaultButton), "button")
  assert_eq(desktop_role(CheckBox), "checkbox")
  assert_eq(desktop_role(Switch), "switch")
  assert_eq(desktop_role(Slider), "slider")
  assert_eq(desktop_role(TextInput), "entry")
  assert_eq(desktop_role(PasswordInput), "password")
  assert_eq(desktop_role(MultilineTextInput), "textarea")
  assert_eq(desktop_role(Label), "label")
  assert_eq(desktop_role(Window), "window")
  assert_eq(desktop_role(GenericContainer), "group")
}

///|
test "读屏节点 JSON：名字、勾选三态、数值范围、动作、边界和子节点" {
  let node = @ui.Node::Node(CheckBox)
  node.set_label("自动保存")
  node.set_toggled(Mixed)
  node.set_bounds(@ui.Rect::Rect(10.0, 20.0, 110.0, 50.0))
  node.add_action(Click)
  node.add_action(Focus)
  node.push_child(@ui.NodeId::from_u64(7UL))
  let words = test_words()
  let json = desktop_ax_node_json(@ui.NodeId::from_u64(42UL), node, words)
  assert_eq(str_field(json, "id"), Some("42"))
  assert_eq(str_field(json, "role"), Some("checkbox"))
  assert_eq(str_field(json, "name"), Some("自动保存"))
  assert_eq(field(json, "tg"), Some(Json::number(2.0)))
  assert_eq(
    field(json, "f"),
    Some(
      Json::array([
        Json::number(10.0),
        Json::number(20.0),
        Json::number(100.0),
        Json::number(30.0),
      ]),
    ),
  )
  assert_eq(strings_of(field(json, "act")), ["press", "focus"])
  assert_eq(strings_of(field(json, "ch")), ["7"])
  assert_eq(field(json, "dis"), Some(Json::boolean(false)))
  let slider = @ui.Node::Node(Slider)
  slider.set_numeric_value(30.0)
  slider.set_min_numeric_value(0.0)
  slider.set_max_numeric_value(100.0)
  slider.set_numeric_value_step(5.0)
  slider.add_action(Increment)
  slider.add_action(Decrement)
  let json = desktop_ax_node_json(@ui.NodeId::from_u64(1UL), slider, words)
  assert_eq(field(json, "nv"), Some(Json::number(30.0)))
  assert_eq(field(json, "nmin"), Some(Json::number(0.0)))
  assert_eq(field(json, "nmax"), Some(Json::number(100.0)))
  assert_eq(field(json, "nstep"), Some(Json::number(5.0)))
  assert_eq(strings_of(field(json, "act")), ["decrement", "increment"])
  // 文本框总有值；TextRun 总是隐藏
  let input = @ui.Node::Node(TextInput)
  assert_eq(
    str_field(
      desktop_ax_node_json(@ui.NodeId::from_u64(2UL), input, words),
      "value",
    ),
    Some(""),
  )
  let run = @ui.Node::Node(TextRun)
  assert_eq(
    field(desktop_ax_node_json(@ui.NodeId::from_u64(3UL), run, words), "hid"),
    Some(Json::boolean(true)),
  )
}

///|
/// 中文的读屏状态词
fn test_words() -> @a11y.Words {
  let app = @ui.App::new()
  app.set_system_locale_tags(["zh-CN"])
  @a11y.Words::of(app.locale())
}

///|
test "读屏节点 JSON：没有原生属性的状态拼成窗口语言的状态词，其余属性照实写" {
  let words = test_words()
  let page = @ui.Node::Node(Button)
  page.set_label("2")
  page.set_aria_current(Page)
  page.set_position_in_set(2)
  page.set_size_of_set(5)
  let json = desktop_ax_node_json(@ui.NodeId::from_u64(1UL), page, words)
  assert_eq(str_field(json, "cur"), Some("page"))
  assert_eq(str_field(json, "status"), Some("当前页"))
  assert_eq(field(json, "pos"), Some(Json::number(2.0)))
  assert_eq(field(json, "size"), Some(Json::number(5.0)))
  let header = @ui.Node::Node(ColumnHeader)
  header.set_sort_direction(Ascending)
  header.set_description("升序")
  header.set_column_index(0)
  let json = desktop_ax_node_json(@ui.NodeId::from_u64(2UL), header, words)
  assert_eq(str_field(json, "sort"), Some("ascending"))
  assert_eq(str_field(json, "status"), Some("升序"))
  // 状态词已经说了“升序”，说明里不再重复
  assert_eq(field(json, "desc"), None)
  assert_eq(field(json, "col"), Some(Json::number(0.0)))
  let group = @ui.Node::Node(Group)
  group.set_invalid(True)
  group.set_busy()
  group.set_has_popup(Menu)
  group.set_multiselectable()
  group.set_selected(false)
  group.set_described_by([@ui.NodeId::from_u64(9UL)])
  let json = desktop_ax_node_json(@ui.NodeId::from_u64(3UL), group, words)
  assert_eq(str_field(json, "inv"), Some("true"))
  assert_eq(str_field(json, "popup"), Some("menu"))
  assert_eq(field(json, "multi"), Some(Json::boolean(true)))
  assert_eq(field(json, "sel"), Some(Json::boolean(false)))
  assert_eq(strings_of(field(json, "descby")), ["9"])
  assert_eq(field(json, "cont"), Some(Json::boolean(true)))
  assert_eq(str_field(json, "status"), Some("弹出菜单, 忙碌"))
  group.set_labelled_by([@ui.NodeId::from_u64(7UL), @ui.NodeId::from_u64(8UL)])
  group.set_controls([@ui.NodeId::from_u64(10UL)])
  let json = desktop_ax_node_json(@ui.NodeId::from_u64(3UL), group, words)
  assert_eq(strings_of(field(json, "labby")), ["7", "8"])
  assert_eq(strings_of(field(json, "ctrls")), ["10"])
}

///|
test "窗口的树更新翻译成 JSON：完整的树带 full 和标题，读屏动作回到点击回调" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = Ref(0)
  let updates : Array[String] = []
  let subscription = window.observe_accessibility(event => {
    if event is Tree(update) {
      updates.push(desktop_ax_update_json(update, "示例", test_words()))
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
  assert_eq(str_field(json, "title"), Some("示例"))
  assert_eq(str_field(json, "root"), Some("0"))
  let nodes = match field(json, "nodes") {
    Some(Array(nodes)) => nodes
    _ => []
  }
  let button = nodes.search_by(n => str_field(n, "role") == Some("button"))
  guard button is Some(index) else { fail("树里没有按钮") }
  assert_eq(str_field(nodes[index], "name"), Some("保存"))
  assert_eq(strings_of(field(nodes[index], "act")), ["press"])
  // 读屏动作排回主线程：编号和动作码同 ax_perform
  let id = str_field(nodes[index], "id").unwrap()
  guard parse_decimal_u64(id) is Some(node) else {
    fail("节点编号不是数字")
  }
  assert_true(ax_perform(window, node, 0, 0.0, ""))
  assert_eq(clicks.val, 1)
  subscription.unsubscribe()
}

///|
test "十进制解析：窗口编号、节点编号（64 位），非数字返回空" {
  assert_eq(parse_decimal("12"), Some(12L))
  assert_eq(parse_decimal("0"), Some(0L))
  assert_eq(parse_decimal(""), None)
  assert_eq(parse_decimal("1x"), None)
  assert_eq(
    parse_decimal_u64("18446744073709551615"),
    Some(18446744073709551615UL),
  )
  assert_eq(parse_decimal_u64("-1"), None)
}

///|
test "托盘图标文字：Text 取前两个字符，Symbol 取首字母并大写" {
  assert_eq(tray_icon_text(Text("Moonbow")), "Mo")
  assert_eq(tray_icon_text(Text("好")), "好")
  assert_eq(tray_icon_text(Symbol("bell.fill")), "B")
  assert_eq(tray_icon_text(Image(b"", template=false)), "")
}

///|
test "Linux 语言偏好按 gettext 的优先级读环境变量" {
  fn languages(env : Map[String, String]) -> Array[String] {
    posix_preferred_languages(name => env.get(name))
  }

  assert_eq(
    languages({ "LANG": "zh_CN.UTF-8", "LC_MESSAGES": "en_US.UTF-8" }),
    ["en-US"],
  )
  assert_eq(languages({ "LANG": "C", "LC_ALL": "zh_CN.UTF-8" }), ["zh-CN"])
  assert_eq(languages({ "LANG": "zh_CN.UTF-8", "LANGUAGE": "en:zh_CN" }), [
    "en", "zh-CN",
  ])
  assert_eq(languages({ "LANG": "C.UTF-8", "LANGUAGE": "en" }), [])
}

///|
test "等待时间：脏了立刻画；等着重建渲染器时只为重建和应用的定时器醒来" {
  let app = @ui.App::new()
  let now = Ref(1000.0)
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  window.draw(@ui.div().into_any(), 100.0, 100.0, 1.0)
  assert_eq(wait_ms(app, window, true, None), -1)
  window.request_frame_at(1016.0)
  assert_eq(wait_ms(app, window, true, None), 16)
  assert_eq(wait_ms(app, window, true, Some(249.5)), 250)
  window.refresh()
  assert_eq(wait_ms(app, window, true, None), 0)
  assert_eq(wait_ms(app, window, true, Some(4000.0)), 4000)
  assert_eq(wait_ms(app, window, true, Some(0.0)), 0)
  // 最小化时画了也看不见，恢复显示时再重建
  assert_eq(wait_ms(app, window, false, Some(250.0)), -1)
  app.after(100.0, _ => ()) |> ignore
  assert_eq(wait_ms(app, window, true, Some(4000.0)), 100)
  assert_eq(wait_ms(app, window, false, None), 100)
}
