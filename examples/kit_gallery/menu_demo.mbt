// 菜单的演示：弹出菜单的各种菜单项（图标、快捷键提示、勾选、禁用、危险项、小标题、
// 链接、自定义内容、子菜单、可滚动、小尺寸），下拉菜单（含锚角）、右键菜单（含
// Shift+F10）、窗口菜单栏。各状态都存在这里，选了就改，`notify` 重画。

///|
/// 演示页的逻辑宽度。
pub let menu_demo_width : Float = 980.0

///|
pub let menu_demo_height : Float = 1040.0

///|
let md_new : @ui.Action = @ui.action("menu_demo::New")

///|
let md_open : @ui.Action = @ui.action("menu_demo::Open")

///|
let md_save : @ui.Action = @ui.action("menu_demo::Save")

///|
let md_find : @ui.Action = @ui.action("menu_demo::Find")

///|
let md_copy : @ui.Action = @ui.action("menu_demo::Copy")

///|
let md_paste : @ui.Action = @ui.action("menu_demo::Paste")

///|
let md_delete : @ui.Action = @ui.action("menu_demo::Delete")

///|
let md_about : @ui.Action = @ui.action("menu_demo::About")

///|
let md_lines : @ui.Action = @ui.action("menu_demo::ToggleLines")

///|
let md_wrap : @ui.Action = @ui.action("menu_demo::ToggleWrap")

///|
let md_sort_name : @ui.Action = @ui.action("menu_demo::SortName")

///|
let md_sort_date : @ui.Action = @ui.action("menu_demo::SortDate")

///|
let md_sort_size : @ui.Action = @ui.action("menu_demo::SortSize")

///|
let md_pick : @ui.Action = @ui.action("menu_demo::Pick")

///|
pub struct MenuDemo {
  /// 最近一次菜单动作
  mut last : String
  mut lines : Bool
  mut wrap : Bool
  /// 排序方式：0 名称、1 日期、2 大小
  mut sort : Int32
  /// 静态展示的几个菜单：第一次画时才建（建菜单要窗口）
  mut panels : Array[@ui.Entity[@kit.PopupMenu]]
  bar : @ui.Entity[@kit.AppMenuBar]
  editor : @ui.FocusHandle
}

///|
pub fn MenuDemo::new(cx : @ui.Context[MenuDemo]) -> MenuDemo {
  let app = cx.app()
  // 菜单里显示的快捷键提示按绑定查，按下对应的键也真的会触发动作
  app.bind_keys([
    @ui.KeyBinding::new("cmd-n", md_new),
    @ui.KeyBinding::new("cmd-o", md_open),
    @ui.KeyBinding::new("cmd-s", md_save),
    @ui.KeyBinding::new("cmd-f", md_find),
    @ui.KeyBinding::new("cmd-c", md_copy, context="MenuDemoEditor"),
    @ui.KeyBinding::new("cmd-v", md_paste, context="MenuDemoEditor"),
    // 和输入框的 cmd-backspace（删到行首）同一个键：没有上下文的绑定算在最深处，
    // 会抢走页面里所有输入框的这个键，所以和复制、粘贴一样放进演示页的上下文
    @ui.KeyBinding::new("cmd-backspace", md_delete, context="MenuDemoEditor"),
  ])
  {
    last: "（还没有）",
    lines: true,
    wrap: false,
    sort: 0,
    panels: [],
    bar: @kit.AppMenuBar::new(app, md_bar_menus(true, false, 0)),
    editor: cx.focus_handle(),
  }
}

///|
/// 静态展示的第 `ix` 个菜单（画过第一帧以后才有）。
pub fn MenuDemo::panel(
  self : MenuDemo,
  ix : Int32,
) -> @ui.Entity[@kit.PopupMenu]? {
  if ix >= 0 && ix < self.panels.length() {
    Some(self.panels[ix])
  } else {
    None
  }
}

///|
/// 窗口菜单栏。
pub fn MenuDemo::menu_bar(self : MenuDemo) -> @ui.Entity[@kit.AppMenuBar] {
  self.bar
}

///|
/// 最近一次菜单动作的文字。
pub fn MenuDemo::last_action(self : MenuDemo) -> String {
  self.last
}

///|
/// 菜单栏的菜单描述，勾选状态跟着演示页的状态走。
fn md_bar_menus(
  lines : Bool,
  wrap : Bool,
  sort : Int32,
) -> Array[@kit.OwnedMenu] {
  [
    {
      name: "文件",
      items: [
        @kit.OwnedMenuItem::action("新建", md_new),
        @kit.OwnedMenuItem::action("打开…", md_open),
        Submenu({
          name: "最近打开",
          items: [
            @kit.OwnedMenuItem::action("MoonBit 入门.md", md_pick),
            @kit.OwnedMenuItem::action("moonbow/README.md", md_pick),
            Separator,
            @kit.OwnedMenuItem::action("清除列表", md_delete),
          ],
        }),
        Separator,
        @kit.OwnedMenuItem::action("保存", md_save),
      ],
    },
    {
      name: "编辑",
      items: [
        @kit.OwnedMenuItem::action("复制", md_copy),
        @kit.OwnedMenuItem::action("粘贴", md_paste),
        Separator,
        @kit.OwnedMenuItem::action("查找", md_find),
      ],
    },
    {
      name: "视图",
      items: [
        @kit.OwnedMenuItem::action("显示行号", md_lines, checked=lines),
        @kit.OwnedMenuItem::action("自动换行", md_wrap, checked=wrap),
        Separator,
        Submenu({
          name: "排序方式",
          items: [
            @kit.OwnedMenuItem::action(
              "按名称",
              md_sort_name,
              checked=sort == 0,
            ),
            @kit.OwnedMenuItem::action(
              "按日期",
              md_sort_date,
              checked=sort == 1,
            ),
            @kit.OwnedMenuItem::action(
              "按大小",
              md_sort_size,
              checked=sort == 2,
            ),
          ],
        }),
      ],
    },
    {
      name: "帮助",
      items: [
        @kit.OwnedMenuItem::action("关于", md_about),
        @kit.OwnedMenuItem::action("检查更新", md_pick, disabled=true),
      ],
    },
  ]
}

///|
/// 一块带标题的卡片。
fn md_section(title : String, description : String) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  @kit.v_flex()
  .gap(12.0)
  .p(16.0)
  .rounded(theme.radius_lg)
  .border(1.0)
  .border_color(c.border)
  .bg(c.background)
  .child(
    @kit.v_flex()
    .gap(2.0)
    .child(@ui.div().text_size(@kit.rem(1.0)).font_weight(600).child(title))
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(c.muted_foreground)
      .child(description),
    ),
  )
}

///|
/// 小字说明。
fn md_note(text : String) -> @ui.Div {
  @ui.div()
  .text_size(@kit.rem(0.75))
  .text_color(@kit.Theme::global().colors.muted_foreground)
  .child(text)
}

///|
/// 静态展示的一格：小标题加菜单。
fn[E : @ui.IntoElement] md_cell(
  label : String,
  width : Float,
  content : E,
) -> @ui.Div {
  @kit.v_flex()
  .w(width)
  .min_w(0.0)
  .gap(6.0)
  .child(md_note(label))
  .child(content)
}

///|
/// 第一个静态菜单：图标、快捷键提示、禁用、危险项、子菜单。
fn md_panel_files(
  menu : @kit.PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[@kit.PopupMenu],
) -> @kit.PopupMenu {
  menu
  .label("文件")
  .menu_with_icon("新建", Plus, md_new)
  .menu_with_icon("打开…", FolderOpen, md_open)
  .menu_with_icon_and_disabled("保存", File, md_save, true)
  .separator()
  .submenu_with_icon(Some(Search), "查找", window, cx, (sub, _, _) => {
    sub.menu("在文件中查找", md_find).menu("在目录中查找", md_find)
  })
  .separator()
  .item(
    @kit.PopupMenuItem::new("删除").icon(Trash).danger().action(md_delete),
  )
  .item(
    @kit.PopupMenuItem::new("清空回收站")
    .icon(Trash)
    .danger()
    .disabled(true),
  )
}

///|
/// 第二个静态菜单：勾选、小标题、链接、自定义内容。
fn md_panel_checks(lines : Bool, wrap : Bool, sort : Int32) -> @kit.MenuBuilder {
  (menu, _, _) => {
    menu
    .label("视图")
    .menu_with_check("显示行号", lines, md_lines)
    .menu_with_check("自动换行", wrap, md_wrap)
    .separator()
    .label("排序方式")
    .menu_with_check("按名称", sort == 0, md_sort_name)
    .menu_with_check("按日期", sort == 1, md_sort_date)
    .menu_with_check("按大小", sort == 2, md_sort_size)
    .separator()
    .link("MoonBit 文档", "https://docs.moonbitlang.com")
    .link_with_icon("gpui-kit", Info, "https://github.com/longbridge/gpui-kit")
    .menu_element(md_about, (_, _) => {
      let c = @kit.Theme::global().colors
      @kit.h_flex()
      .gap(8.0)
      .child(@ui.div().size(10.0).rounded(5.0).bg(c.success))
      .child("自定义内容：状态正常")
    })
  }
}

///|
/// 第三个静态菜单：小尺寸、勾选画在右边、可滚动（二十多项，勾选的项排在最前）。
fn md_panel_scroll(
  menu : @kit.PopupMenu,
  _window : @ui.Window,
  _cx : @ui.Context[@kit.PopupMenu],
) -> @kit.PopupMenu {
  for i in 0..<24 {
    menu.menu_with_check("语言 \{i + 1}", i == 8, md_pick) |> ignore
  }
  menu.small().check_side(Right).scrollable(true).max_h(220.0)
}

///|
fn MenuDemo::build_panels(
  self : MenuDemo,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let files = @kit.PopupMenu::build(window, app, md_panel_files)
  let checks = @kit.PopupMenu::build(
    window,
    app,
    md_panel_checks(self.lines, self.wrap, self.sort),
  )
  let scroll = @kit.PopupMenu::build(window, app, md_panel_scroll)
  self.panels = [files, checks, scroll]
}

///|
/// 状态变了：重建带勾选的静态菜单和菜单栏，让勾选跟上。
fn MenuDemo::refresh(
  self : MenuDemo,
  window : @ui.Window,
  cx : @ui.Context[MenuDemo],
) -> Unit {
  if self.panels.length() == 3 {
    self.panels[1].update(cx.app(), (menu, mcx) => {
      menu.rebuild(
        window,
        mcx,
        md_panel_checks(self.lines, self.wrap, self.sort),
      )
    })
  }
  self.bar.update(cx.app(), (bar, bcx) => {
    bar.reload(md_bar_menus(self.lines, self.wrap, self.sort), bcx)
  })
}

///|
fn MenuDemo::record(
  self : MenuDemo,
  text : String,
  cx : @ui.Context[MenuDemo],
) -> Unit {
  self.last = text
  cx.notify()
}

///|
/// 状态相关的动作：改状态、记下、刷新菜单。
fn MenuDemo::handle(
  self : MenuDemo,
  action : @ui.Action,
  window : @ui.Window,
  cx : @ui.Context[MenuDemo],
) -> Unit {
  let text = if action == md_lines {
    self.lines = !self.lines
    "显示行号：\{self.lines}"
  } else if action == md_wrap {
    self.wrap = !self.wrap
    "自动换行：\{self.wrap}"
  } else if action == md_sort_name {
    self.sort = 0
    "排序：按名称"
  } else if action == md_sort_date {
    self.sort = 1
    "排序：按日期"
  } else if action == md_sort_size {
    self.sort = 2
    "排序：按大小"
  } else if action == md_new {
    "新建"
  } else if action == md_open {
    "打开…"
  } else if action == md_save {
    "保存"
  } else if action == md_find {
    "查找"
  } else if action == md_copy {
    "复制"
  } else if action == md_paste {
    "粘贴"
  } else if action == md_delete {
    "删除"
  } else if action == md_about {
    "关于"
  } else {
    "选了一项"
  }
  self.refresh(window, cx)
  self.record(text, cx)
}

///|
/// 文件菜单：图标、快捷键提示、子菜单、危险项。
fn md_file_menu(
  menu : @kit.PopupMenu,
  window : @ui.Window,
  cx : @ui.Context[@kit.PopupMenu],
) -> @kit.PopupMenu {
  menu
  .menu_with_icon("新建", Plus, md_new)
  .menu_with_icon("打开…", FolderOpen, md_open)
  .submenu_with_icon(Some(Folder), "最近打开", window, cx, (sub, _, _) => {
    sub
    .menu("MoonBit 入门.md", md_pick)
    .menu("moonbow/README.md", md_pick)
    .separator()
    .menu("清除列表", md_delete)
  })
  .menu_with_icon_and_disabled("保存", File, md_save, true)
  .separator()
  .item(
    @kit.PopupMenuItem::new("删除").icon(Trash).danger().action(md_delete),
  )
}

///|
/// 视图菜单：勾选项和单选（勾选的是当前值）。
fn md_view_menu(lines : Bool, wrap : Bool, sort : Int32) -> @kit.MenuBuilder {
  (menu, window, cx) => {
    menu
    .menu_with_check("显示行号", lines, md_lines)
    .menu_with_check("自动换行", wrap, md_wrap)
    .separator()
    .submenu("排序方式", window, cx, (sub, _, _) => {
      sub
      .menu_with_check("按名称", sort == 0, md_sort_name)
      .menu_with_check("按日期", sort == 1, md_sort_date)
      .menu_with_check("按大小", sort == 2, md_sort_size)
    })
  }
}

///|
fn MenuDemo::dropdowns(self : MenuDemo) -> @ui.Div {
  let view = md_view_menu(self.lines, self.wrap, self.sort)
  @kit.h_flex()
  .gap(12.0)
  .flex_wrap()
  .items_start()
  .child(
    @kit.Button::new("dd-file")
    .label("文件")
    .outline()
    .dropdown_caret(true)
    .dropdown_menu(md_file_menu),
  )
  .child(
    @kit.Button::new("dd-view").label("视图").primary().dropdown_menu(view),
  )
  .child(
    @kit.Button::new("dd-ghost")
    .icon(Ellipsis)
    .ghost()
    .a11y_label("更多")
    .dropdown_menu_with_anchor(TopRight, (menu, _, _) => {
      menu
      .menu_with_icon("复制", Copy, md_copy)
      .menu_with_icon("重命名", Pencil, md_pick)
      .separator()
      .item(
        @kit.PopupMenuItem::new("删除").icon(Trash).danger().action(md_delete),
      )
    }),
  )
  .child(
    @kit.Button::new("dd-up")
    .label("在按钮上方打开")
    .secondary()
    .dropdown_menu_with_anchor(BottomLeft, (menu, _, _) => {
      menu.menu("置顶", md_pick).menu("取消置顶", md_pick)
    }),
  )
  .child(
    @kit.Button::new("dd-lang")
    .label("语言（可滚动）")
    .outline()
    .dropdown_menu((menu, _, _) => {
      for i in 0..<30 {
        menu.menu_with_check("语言 \{i + 1}", i == 3, md_pick) |> ignore
      }
      menu.scrollable(true).max_h(240.0)
    }),
  )
}

///|
fn MenuDemo::context_area(self : MenuDemo, snap : Bool) -> @kit.ContextMenu {
  let theme = @kit.Theme::global()
  let c = theme.colors
  let lines = self.lines
  let wrap = self.wrap
  let sort = self.sort
  let area = flow_block(@kit.v_flex(), 260.0)
    .id(if snap { "ctx-snap" } else { "ctx-flip" })
    .h(120.0)
    .items_center()
    .justify_center()
    .gap(4.0)
    .rounded(theme.radius)
    .border(1.0)
    .border_color(c.border)
    .bg(c.muted)
    .child(
      if snap {
        "右键：平移进窗口（Snap）"
      } else {
        "右键：靠近窗口边缘时翻到另一侧"
      },
    )
    .child(md_note("聚焦后按 Shift+F10 也能打开"))
  @kit.context_menu(area, if snap { "ctx-snap" } else { "ctx-flip" }, (
    menu,
    window,
    cx,
  ) => {
    menu
    .menu_with_icon("复制", Copy, md_copy)
    .menu_with_icon("粘贴", Pencil, md_paste)
    .separator()
    .submenu("视图", window, cx, (sub, window, cx) => {
      md_view_menu(lines, wrap, sort)(sub, window, cx)
    })
    .separator()
    .item(
      @kit.PopupMenuItem::new("删除").icon(Trash).danger().action(md_delete),
    )
  }).fit(if snap { Snap } else { SwitchAnchor })
}

///|
pub impl @ui.Render for MenuDemo with fn render(self, window, cx) {
  if self.panels.is_empty() {
    self.build_panels(window, cx.app())
  }
  let theme = @kit.Theme::global()
  let c = theme.colors
  // 菜单摆在固定宽度的格子里：文字放大时格子跟着变宽，不超过菜单默认的最大宽度
  let widen = (width : Float) => {
    (width * window.text_scale().max(1.0)).min(@kit.rem(31.25))
  }
  let handle = (action : @ui.Action) => {
    cx.handler((this, window, cx) => this.handle(action, window, cx))
  }
  let root = @kit.v_flex()
    .id("menu-demo")
    .key_context("MenuDemoEditor")
    .size_full()
    .p(24.0)
    .gap(16.0)
    .bg(c.background)
    .text_color(c.foreground)
    .text_size(@kit.rem(0.875))
  for
    action in [
      md_new, md_open, md_save, md_find, md_copy, md_paste, md_delete, md_about,
      md_lines, md_wrap, md_sort_name, md_sort_date, md_sort_size, md_pick,
    ] {
    root.on_action(action, handle(action)) |> ignore
  }
  root
  .child(
    @kit.h_flex()
    .justify_between()
    .child(@ui.div().text_size(@kit.rem(1.25)).font_weight(600).child("菜单"))
    .child(md_note("最近一次动作：\{self.last}")),
  )
  .child(
    md_section(
      "窗口菜单栏", "点菜单名打开；打开后鼠标移到别的菜单名、或按左右键就换菜单；Esc 关闭",
    ).child(
      @ui.div()
      .h(@kit.fit_text_height(window, 36.0, @kit.rem(1.25)))
      .rounded(theme.radius)
      .border(1.0)
      .border_color(c.border)
      .px(8.0)
      .child(self.bar),
    ),
  )
  .child(
    md_section(
      "弹出菜单", "图标、快捷键提示（按动作反查绑定）、勾选（左、右）、禁用、危险项、小标题、链接、自定义内容、子菜单、小尺寸、可滚动（勾选的项排在最前）",
    ).child(
      flow()
      .child(
        md_cell(
          "图标 · 快捷键 · 禁用 · 危险 · 子菜单",
          widen(240.0),
          self.panels[0],
        ),
      )
      .child(
        md_cell(
          "勾选 · 小标题 · 链接 · 自定义内容",
          widen(280.0),
          self.panels[1],
        ),
      )
      .child(
        md_cell(
          "小尺寸 · 勾选在右 · 可滚动",
          widen(200.0),
          self.panels[2],
        ),
      ),
    ),
  )
  .child(
    md_section(
      "下拉菜单", "点按钮打开，回车、空格也行；每次打开都重新构造，勾选反映当前状态",
    ).child(self.dropdowns()),
  )
  .child(
    md_section(
      "右键菜单", "菜单在鼠标位置打开；靠近窗口边缘时平移进窗口（左，gpui-kit 的做法），或翻到鼠标的另一侧（右，默认）",
    ).child(
      flow().child(self.context_area(true)).child(self.context_area(false)),
    ),
  )
  .into_any()
}
