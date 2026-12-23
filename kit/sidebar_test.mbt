// 侧边栏的测试：分组、菜单项、徽标、折叠成图标（含悬停提示）、整个收起、子菜单的鼠标和键盘
// 操作、方向键沿行移动焦点、折叠按钮、从右往左、触屏。

///|
fn sidebar_sample(
  log : Array[String],
  collapsed~ : Bool = false,
  collapsible~ : @kit.SidebarCollapsible = Icon,
  app? : @ui.App,
) -> @ui.AnyElement {
  let root = @kit.h_flex().h(300.0)
  // 从右往左时侧边栏要排在起点边（右边），行也要按布局方向排
  if app is Some(app) {
    root.flex_row_dir(app) |> ignore
  }
  root
  .child(
    @kit.Sidebar::new("nav")
    .collapsed(collapsed)
    .collapsible(collapsible)
    .header(@kit.SidebarHeader::new("team").child("团队"))
    .footer("页脚")
    .child(
      @kit.SidebarGroup::new("平台").child(
        @kit.SidebarMenu::new()
        .child(
          @kit.SidebarMenuItem::new("首页")
          .id("home")
          .icon(Folder)
          .active(true)
          .on_click((_, _, _) => log.push("首页")),
        )
        .child(
          @kit.SidebarMenuItem::new("收件箱")
          .id("inbox")
          .icon(Inbox)
          .badge("12")
          .on_click((_, _, _) => log.push("收件箱")),
        )
        .child(
          @kit.SidebarMenuItem::new("归档")
          .id("archive")
          .icon(Archive)
          .disabled(true)
          .on_click((_, _, _) => log.push("归档")),
        ),
      ),
    )
    .child(
      @kit.SidebarGroup::new("项目").child(
        @kit.SidebarMenu::new().child(
          @kit.SidebarMenuItem::new("文档")
          .id("docs")
          .icon(FileText)
          .on_click((_, _, _) => log.push("文档"))
          .children([
            @kit.SidebarMenuItem::new("指南")
            .id("guide")
            .on_click((_, _, _) => log.push("指南")),
            @kit.SidebarMenuItem::new("参考").id("ref"),
          ]),
        ),
      ),
    ),
  )
  .child(@ui.div().flex_1().child("内容"))
  .into_any()
}

///|
test "侧边栏：展开时宽 255，有页眉、页脚、分组标题、图标行和徽标；折叠成图标时宽 48，只剩图标" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log))
    assert_eq(t.one(@testing.by_id("nav")).node.bounds.width, 255.0)
    for
      text in [
        "团队", "页脚", "平台", "项目", "首页", "收件箱", "12", "文档",
      ] {
      t.expect_one(@testing.by_text(text))
    }
    t.mount_element(() => sidebar_sample(log, collapsed=true))
    assert_eq(t.one(@testing.by_id("nav")).node.bounds.width, 48.0)
    // 标题、名字、徽标文字都不显示；每个图标行高 32
    for text in ["平台", "项目", "首页", "收件箱", "12", "文档"] {
      t.expect_none(@testing.by_text(text))
    }
    // 48 宽，减去终点边 1 像素的分隔线和两边各 8 像素的内边距
    let row = t.one(@testing.by_id("inbox")).node.bounds
    assert_eq(row.width, 31.0)
    assert_eq(row.height, 32.0)
  })
}

///|
test "侧边栏：Fixed 忽略折叠状态；Offcanvas 折叠后不占宽度，里面的行退出 Tab 顺序" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log, collapsed=true, collapsible=Fixed))
    assert_eq(t.one(@testing.by_id("nav")).node.bounds.width, 255.0)
    t.expect_one(@testing.by_text("首页"))
    t.mount_element(() => {
      sidebar_sample(log, collapsed=true, collapsible=Offcanvas)
    })
    assert_eq(t.one(@testing.by_id("nav")).node.bounds.width, 0.0)
    t.expect_none(@testing.by_id("home"))
    // 内容靠左贴边
    assert_eq(t.one(@testing.by_text("内容")).node.bounds.x, 0.0)
  })
}

///|
test "侧边栏：点菜单项调用它的处理函数；禁用的项点不动；触屏下一样；当前项用强调色做底" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, width=500.0, height=300.0, t => {
      let log : Array[String] = []
      t.mount_element(() => sidebar_sample(log))
      t.tap(@testing.by_id("inbox"))
      t.tap(@testing.by_id("archive"))
      t.tap(@testing.by_id("home"))
      assert_eq(log, ["收件箱", "首页"])
      let theme = @kit.Theme::global()
      let home = t.one(@testing.by_id("home")).node
      assert_true(near(home.background.unwrap(), theme.colors.sidebar_accent))
      assert_true(t.one(@testing.by_id("inbox")).node.background is None)
    })
  }
}

///|
test "侧边栏：折叠成图标后悬停图标行显示它的名字" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log, collapsed=true))
    t.expect_none(@testing.by_text("收件箱"))
    t.hover(@testing.by_id("inbox"))
    t.pump(ms=1000.0)
    t.expect_one(@testing.by_text("收件箱"))
  })
}

///|
test "侧边栏子菜单：默认只有箭头能展开、收起，点行不展开；click_to_open 点行展开；click_to_toggle 点行切换" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log))
    t.expect_none(@testing.by_text("指南"))
    t.tap(@testing.by_id("docs"))
    t.expect_none(@testing.by_text("指南"))
    assert_eq(log, ["文档"])
    // 箭头展开，不触发行的点击
    t.tap(@testing.by_id("docs-caret"))
    t.expect_one(@testing.by_text("指南"))
    assert_eq(log, ["文档"])
    t.tap(@testing.by_id("guide"))
    assert_eq(log, ["文档", "指南"])
    t.tap(@testing.by_id("docs-caret"))
    t.expect_none(@testing.by_text("指南"))
    // click_to_open
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Sidebar::new("s2").child(
          @kit.SidebarGroup::new("组").child(
            @kit.SidebarMenu::new()
            .child(
              @kit.SidebarMenuItem::new("甲")
              .id("a")
              .click_to_open(true)
              .children([@kit.SidebarMenuItem::new("甲一")]),
            )
            .child(
              @kit.SidebarMenuItem::new("乙")
              .id("b")
              .click_to_toggle(true)
              .children([@kit.SidebarMenuItem::new("乙一")]),
            ),
          ),
        ),
      )
      .into_any()
    })
    t.tap(@testing.by_id("a"))
    t.tap(@testing.by_id("a"))
    t.expect_one(@testing.by_text("甲一"))
    t.tap(@testing.by_id("b"))
    t.expect_one(@testing.by_text("乙一"))
    t.tap(@testing.by_id("b"))
    t.expect_none(@testing.by_text("乙一"))
  })
}

///|
test "侧边栏子菜单：default_open 第一次就是展开的，之后以用户操作为准；折叠成图标时不显示子菜单" {
  kit_run(width=500.0, height=300.0, t => {
    let build = (collapsed : Bool) => {
      @ui.div()
      .child(
        @kit.Sidebar::new("s3")
        .collapsed(collapsed)
        .child(
          @kit.SidebarGroup::new("组").child(
            @kit.SidebarMenu::new().child(
              @kit.SidebarMenuItem::new("甲")
              .id("a")
              .icon(Folder)
              .default_open(true)
              .children([@kit.SidebarMenuItem::new("甲一")]),
            ),
          ),
        ),
      )
      .into_any()
    }
    t.mount_element(() => build(false))
    t.expect_one(@testing.by_text("甲一"))
    t.tap(@testing.by_id("a-caret"))
    t.expect_none(@testing.by_text("甲一"))
    // 重画后仍是用户收起的状态
    t.redraw()
    t.expect_none(@testing.by_text("甲一"))
    t.mount_element(() => build(true))
    t.expect_none(@testing.by_text("甲一"))
  })
}

///|
test "侧边栏键盘：上下方向键沿各行移动焦点并绕回，回车、空格激活，跳过禁用的行" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log))
    let focused = () => {
      match t.find(@testing.focused()) {
        One(e) => e.node.id.unwrap_or("")
        _ => ""
      }
    }
    // 页眉没有处理函数，不能聚焦；第一个停靠点是“首页”
    t.press("tab")
    assert_eq(focused(), "home")
    t.press("down")
    assert_eq(focused(), "inbox")
    // 下一行是被禁用的“归档”，跳过
    t.press("down")
    assert_eq(focused(), "docs")
    t.press("down")
    assert_eq(focused(), "home")
    t.press("up")
    assert_eq(focused(), "docs")
    t.press("up enter")
    assert_eq(focused(), "inbox")
    t.press("space")
    assert_eq(log, ["收件箱", "收件箱"])
  })
}

///|
test "侧边栏键盘：终点边的方向键展开子菜单、另一个收起；从右往左时方向相反；没有子菜单的行不处理" {
  for direction in [@ui.LayoutDirection::Ltr, Rtl] {
    kit_run(width=500.0, height=300.0, direction~, t => {
      let log : Array[String] = []
      t.mount_element(() => sidebar_sample(log))
      let (expand, collapse) = if direction == Ltr {
        ("right", "left")
      } else {
        ("left", "right")
      }
      // 聚焦“文档”：首页、收件箱、文档
      t.press("tab down down")
      t.press(collapse)
      t.expect_none(@testing.by_text("指南"))
      t.press(expand)
      t.expect_one(@testing.by_text("指南"))
      t.press(collapse)
      t.expect_none(@testing.by_text("指南"))
      // 焦点留在“文档”上
      t.press("space")
      assert_eq(log, ["文档"])
    })
  }
}

///|
test "侧边栏：折叠按钮调用处理函数；从右往左时图标行和文字的顺序镜像" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.SidebarToggleButton::new()
        .collapsed(true)
        .on_click((_, _) => log.push("toggle")),
      )
      .into_any()
    })
    t.tap(@testing.by_id("sidebar-toggle"))
    assert_eq(log, ["toggle"])
  })
  kit_run(width=500.0, height=300.0, direction=Rtl, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log, app=t.app()))
    // 侧边栏在起点边：从右往左时排在行的最右端
    let nav = t.one(@testing.by_id("nav")).node.bounds
    assert_eq(nav.x + nav.width, 500.0)
    // 行里图标在文字右边
    let icon = t.one(
        @testing.by_kind(Svg).descendant(of=@testing.by_id("inbox")),
      ).node.bounds
    let label = t.one(@testing.by_text("收件箱")).node.bounds
    assert_true(icon.x > label.x)
  })
}

///|
test "侧边栏：内容比窗口高时可滚动，滚动位置跨帧保留" {
  kit_run(width=500.0, height=200.0, t => {
    t.mount_element(() => {
      let menu = @kit.SidebarMenu::new()
      for i in 0..<30 {
        menu.child(@kit.SidebarMenuItem::new("项 \{i}").id("row\{i}"))
        |> ignore
      }
      @kit.h_flex()
      .h(200.0)
      .child(
        @kit.Sidebar::new("long").child(
          @kit.SidebarGroup::new("很长").child(menu),
        ),
      )
      .into_any()
    })
    let before = t.one(@testing.by_id("row0")).node.bounds.y
    t.scroll(@testing.by_id("long-content"), dy=100.0)
    t.redraw()
    let after = t.one(@testing.by_id("row0")).node.bounds.y
    assert_true(after < before - 50.0)
  })
}

///|
test "侧边栏：浅色、深色、两种方向下文字对比度都不低于 4.5" {
  let results = @testing.variants(
    appearance=[Light, Dark],
    direction=[Ltr, Rtl],
    width=500.0,
    height=300.0,
    setup=kit_setup(),
    t => {
      let log : Array[String] = []
      t.mount_element(() => sidebar_sample(log))
      t.expect_guideline(@testing.text_contrast())
    },
  )
  assert_eq(results.length(), 4)
}
