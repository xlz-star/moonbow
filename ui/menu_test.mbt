///|
fn menu_window(
  app : @ui.App,
  handled : Array[@ui.Action],
  fired : Array[String],
  context? : String,
) -> (@ui.Window, () -> @ui.AnyElement) {
  let window = @ui.Window::new(app)
  window.set_active(true)
  let focus = app.focus_handle()
  let root = () => {
    let div = @ui.div().size(100.0).track_focus(focus)
    if context is Some(context) {
      div.key_context(context) |> ignore
    }
    for action in handled {
      div.on_action(action, (_, _) => fired.push(action.name)) |> ignore
    }
    div.into_any()
  }
  window.draw(root(), 100.0, 100.0, 1.0)
  focus.focus(window)
  window.draw(root(), 100.0, 100.0, 1.0)
  (window, root)
}

///|
test "菜单栏解析：动作项在焦点路径上有人处理时可用，快捷键反查按键绑定，序列不显示" {
  let app = @ui.App::new()
  let save = @ui.action("test::Save")
  let open = @ui.action("test::Open")
  app.bind_keys([
    @ui.KeyBinding::new("cmd-s", save),
    @ui.KeyBinding::new("cmd-k cmd-o", open),
  ])
  app.set_menu_bar([
    @ui.MenuItem::menu("File", [
      @ui.MenuItem::item("Save", action=save),
      @ui.MenuItem::item("Open", action=open),
      @ui.MenuItem::separator(),
      @ui.MenuItem::item("Export").with_shortcut("cmd-e"),
    ]),
  ])
  let (window, root) = menu_window(app, [save], [])
  let file = app.resolve_menu_bar()[0]
  assert_eq(file.id, "menu/0")
  assert_eq(file.kind, Submenu)
  let items = file.children
  assert_eq(items.map(i => i.id), [
    "menu/0/0", "menu/0/1", "menu/0/2", "menu/0/3",
  ])
  // Save 有处理者；Open 没有
  assert_eq(items[0].enabled, true)
  assert_eq(items[0].shortcut, Some(@ui.Keystroke::parse("cmd-s")))
  assert_eq(items[1].enabled, false)
  assert_eq(items[1].shortcut, None)
  // 没有动作的项总是可用；显式快捷键直接用
  assert_eq(items[3].enabled, true)
  assert_eq(items[3].shortcut, Some(@ui.Keystroke::parse("cmd-e")))
  // 焦点换到别处，Save 没人处理了
  let other = app.focus_handle()
  other.focus(window)
  window.draw(
    @ui.div().size(100.0).track_focus(other).into_any(),
    100.0,
    100.0,
    1.0,
  )
  assert_eq(app.resolve_menu_bar()[0].children[0].enabled, false)
  ignore(root)
}

///|
test "菜单项的可用和勾选由回调决定，回调盖过动作的判断" {
  let app = @ui.App::new()
  let flag = Ref(false)
  let act = @ui.action("test::Act")
  app.set_menu_bar([
    @ui.MenuItem::menu("View", [
      @ui.MenuItem::item("Grid", action=act)
      .with_enabled(_ => flag.val)
      .with_checked(_ => flag.val),
    ]),
  ])
  let (_window, _root) = menu_window(app, [act], [])
  let item = () => app.resolve_menu_bar()[0].children[0]
  assert_eq((item().enabled, item().checked), (false, false))
  flag.val = true
  assert_eq((item().enabled, item().checked), (true, true))
}

///|
test "菜单令牌随菜单定义、按键绑定、窗口重绘变化" {
  let app = @ui.App::new()
  let a = app.menu_token()
  app.set_menu_bar([@ui.MenuItem::menu("File", [])])
  let b = app.menu_token()
  assert_true(a != b)
  assert_eq(app.menu_token(), b)
  app.refresh_menus()
  assert_true(app.menu_token() != b)
  let c = app.menu_token()
  app.bind_keys([@ui.KeyBinding::new("cmd-s", @ui.action("test::Save"))])
  assert_true(app.menu_token() != c)
  let window = @ui.Window::new(app)
  let d = app.menu_token()
  window.draw(@ui.div().size(10.0).into_any(), 10.0, 10.0, 1.0)
  assert_true(app.menu_token() != d)
}

///|
test "选中菜单项：动作分发给前台窗口，on_select 随后调用；标准项交给宿主" {
  let app = @ui.App::new()
  let save = @ui.action("test::Save")
  let log : Array[String] = []
  app.set_menu_bar([
    @ui.MenuItem::menu("File", [
      @ui.MenuItem::item("Save", action=save, on_select=_ => log.push("select")),
      @ui.MenuItem::item("Plain", on_select=_ => log.push("plain")),
      @ui.MenuItem::standard(Hide),
      @ui.MenuItem::standard(Quit).with_on_select(_ => log.push("quit")),
    ]),
  ])
  let (_window, _root) = menu_window(app, [save], log)
  assert_true(app.activate_menu_item("menu/0/0"))
  assert_eq(log, ["test::Save", "select"])
  log.clear()
  assert_true(app.activate_menu_item("menu/0/1"))
  assert_eq(log, ["plain"])
  log.clear()
  // 没有动作也没有回调的标准项：宿主按系统默认处理
  assert_false(app.activate_menu_item("menu/0/2"))
  let resolved = app.resolve_menu_bar()[0].children
  assert_eq(resolved.map(i => i.native), [false, false, true, false])
  // 标准项带了 on_select 就改走回调
  assert_true(app.activate_menu_item("menu/0/3"))
  assert_eq(log, ["quit"])
  // 子菜单和不存在的编号不能选中
  assert_false(app.activate_menu_item("menu/0"))
  assert_false(app.activate_menu_item("menu/9"))
}

///|
test "标准编辑项对应输入框的动作，标题随语言和应用名" {
  let app = @ui.App::new()
  app.set_app_name("Notes")
  app.set_menu_bar([
    @ui.MenuItem::app_menu(),
    @ui.MenuItem::edit_menu(),
    @ui.MenuItem::window_menu(),
  ])
  let (_window, _root) = menu_window(
    app,
    [@ui.input_copy],
    [],
    context="TextInput",
  )
  let menus = app.resolve_menu_bar()
  assert_eq(menus.map(m => m.label), ["", "Edit", "Window"])
  assert_eq(menus[0].children.map(i => i.label), [
    "About Notes", "", "Services", "", "Hide Notes", "Hide Others", "Show All", "",
    "Quit Notes",
  ])
  let edit = menus[1].children
  assert_eq(edit.map(i => i.label), [
    "Undo", "Redo", "", "Cut", "Copy", "Paste", "Select All",
  ])
  // 只有复制在焦点路径上有处理者；默认绑定里的 cmd-c 是它的快捷键
  assert_eq(edit.map(i => i.enabled), [
    false, false, true, false, true, false, false,
  ])
  assert_true(edit[4].shortcut is Some(_))
  assert_true(edit[1].shortcut is Some(_))
  app.set_locale(@i18n.Locale::of("zh"))
  let zh = app.resolve_menu_bar()
  assert_eq(zh[0].children[0].label, "关于Notes")
  assert_eq(zh[0].children[8].label, "退出Notes")
  assert_eq(zh[1].children.map(i => i.label)[3:7].to_owned(), [
    "剪切", "拷贝", "粘贴", "全选",
  ])
  app.set_locale(@i18n.Locale::of("zh-TW"))
  assert_eq(app.resolve_menu_bar()[1].children[3].label, "剪下")
}

///|
test "托盘：解析菜单，点击回调和菜单项选中" {
  let app = @ui.App::new()
  assert_true(app.resolve_tray() is None)
  let log : Array[String] = []
  app.set_tray(
    @ui.Tray::new(
      Text("M"),
      tooltip="Moonbow",
      menu=[
        @ui.MenuItem::item("Show", on_select=_ => log.push("show")),
        @ui.MenuItem::separator(),
        @ui.MenuItem::standard(Quit),
      ],
      on_click=(click, _) => {
        log.push(if click is Left { "click Left" } else { "click Right" })
      },
    ),
  )
  guard app.resolve_tray() is Some(tray) else { fail("没有托盘") }
  assert_eq(tray.tooltip, "Moonbow")
  assert_true(tray.clickable)
  assert_eq(tray.menu.map(i => i.id), ["tray/0", "tray/1", "tray/2"])
  assert_eq(tray.menu.map(i => i.native), [false, false, true])
  assert_true(app.tray_clicked(Left))
  assert_true(app.tray_clicked(Right))
  assert_true(app.activate_tray_item("tray/0"))
  assert_false(app.activate_tray_item("tray/2"))
  assert_eq(log, ["click Left", "click Right", "show"])
  app.remove_tray()
  assert_false(app.tray_clicked(Left))
  assert_true(app.resolve_tray() is None)
}

///|
test "通知：点击回调按编号交付一次，没有回调的编号交给按编号的观察者" {
  let app = @ui.App::new()
  let log : Array[String] = []
  let sent : Array[@ui.Notification] = []
  // 宿主没有接管时退回只有标题和正文的通知
  let fallback : Array[(String, String)] = []
  app.set_desktop(notify=(title, body) => fallback.push((title, body)))
  let first = app.post_notification(
    @ui.Notification::new("标题", "正文", subtitle="副标题"),
  )
  assert_eq(first, "moonbow-1")
  assert_eq(fallback, [("标题", "副标题\n正文")])
  app.set_notification_sink(n => sent.push(n))
  app.on_notification_click((id, _) => log.push("observer \{id}"))
  let id = app.post_notification(
    @ui.Notification::new("新消息", "你好", id="msg-7", on_click=_ => {
      log.push("click")
    }),
  )
  assert_eq(id, "msg-7")
  assert_eq(sent.map(n => n.id), ["msg-7"])
  assert_true(app.notification_clicked("msg-7"))
  assert_eq(log, ["click", "observer msg-7"])
  // 回调只交付一次；之后只剩观察者
  log.clear()
  assert_true(app.notification_clicked("msg-7"))
  assert_eq(log, ["observer msg-7"])
}
