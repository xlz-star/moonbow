// 读屏语义：头像、面包屑、分页、状态栏、工具栏、标题栏、侧边栏、表单。
//
// 用 `by_role(..., name=...)` 只靠读屏看得到的东西找节点，断言角色、状态，再用
// `semantic_tap`、`semantic_action` 这些语义动作走和鼠标、键盘同一份回调。测试里的界面语言
// 是英语，读屏文字（“Breadcrumb”“Page 3”）按英语写。

///|
test "读屏：头像有姓名是一个有名字的图片，首字母不单独出现；匿名头像是装饰；头像组是一组，省略号是“还有 N 位”" {
  kit_run(width=400.0, height=300.0, t => {
    let taps = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .flex_col()
      .child(
        @kit.Avatar::new()
        .name("Jason Lee")
        .refine(r => r.id("me").on_click((_, _, _) => taps.val += 1)),
      )
      .child(@kit.Avatar::new())
      .child(
        @kit.AvatarGroup::new()
        .limit(2)
        .ellipsis()
        .child(@kit.Avatar::new().name("Ann Bell"))
        .child(@kit.Avatar::new().name("Carl Dean"))
        .child(@kit.Avatar::new().name("Eve Fox")),
      )
      .into_any()
    })
    let me = t.semantic(@testing.by_role(Image, name="Jason Lee"))
    assert_true(me.supports(Click))
    // 首字母 JL 是名字的一部分，不再有单独的文字节点
    t.expect_no_semantic(@testing.by_role(Label))
    // 匿名头像（占位图标）不进树：树里只有三个图片加省略号
    assert_eq(t.count_semantics(@testing.by_role(Image)), 4)
    t.expect_semantic(@testing.by_role(Group, name="Avatars"))
    t.expect_semantic(@testing.by_role(Image, name="1 more"))
    t.expect_semantic(@testing.by_role(Image, name="Ann Bell"))
    t.expect_semantic(@testing.by_role(Image, name="Carl Dean"))
    t.expect_no_semantic(@testing.by_role(Image, name="Eve Fox"))
    // 语义点击和鼠标点击走同一份回调
    t.semantic_tap(@testing.by_role(Image, name="Jason Lee"))
    assert_eq(taps.val, 1)
    t.expect_accessible()
  })
}

///|
test "读屏：面包屑是导航，可点的项是链接，最后一项是当前页；不能点的和禁用的项是列表项" {
  kit_run(width=500.0, height=100.0, t => {
    let visited : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Breadcrumb::new("path")
        .child(
          @kit.BreadcrumbItem::new("Home").on_click((_, _, _) => {
            visited.push("home")
          }),
        )
        .child(
          @kit.BreadcrumbItem::new("Docs")
          .icon(Folder)
          .on_click((_, _, _) => visited.push("docs")),
        )
        .child(@kit.BreadcrumbItem::new("Locked").disabled(true))
        .child(@kit.BreadcrumbItem::new("Guide")),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(Navigation, name="Breadcrumb"))
    let home = t.semantic(@testing.by_role(Link, name="Home"))
    assert_true(home.supports(Click))
    assert_eq(home.node.aria_current(), None)
    t.expect_semantic(@testing.by_role(Link, name="Docs"))
    // 禁用的项读得到但不是链接，也点不动
    let locked = t.semantic(@testing.by_role(ListItem, name="Locked"))
    assert_true(locked.is_disabled())
    assert_false(locked.supports(Click))
    // 最后一项是当前页，其余不是；分隔的箭头是装饰
    let current = t.semantic(@testing.by_role(ListItem, name="Guide"))
    assert_eq(current.node.aria_current(), Some(Page))
    assert_eq(t.count_semantics(@testing.by_role(Image)), 0)
    t.semantic_tap(@testing.by_role(Link, name="Docs"))
    t.semantic_tap(@testing.by_role(Link, name="Home"))
    assert_eq(visited, ["docs", "home"])
    t.expect_accessible()
  })
}

///|
test "读屏：分页是导航，页码按钮叫“第 N 页”，当前页带当前页标记，首页没有上一页；语义点击去另一页" {
  kit_run(width=600.0, height=100.0, t => {
    let page = Ref(1)
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Pagination::new("pages")
        .total_pages(10)
        .current_page(page.val)
        .on_click((to, _, _) => page.val = to),
      )
      .into_any()
    })
    let nav = t.semantic(@testing.by_role(Navigation, name="Pagination"))
    assert_eq(nav.node.description(), Some("Page 1 of 10"))
    let first = t.semantic(@testing.by_role(Button, name="Page 1"))
    assert_eq(first.node.aria_current(), Some(Page))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Page 2")).node.aria_current(),
      None,
    )
    // 第一页：上一页禁用，下一页可用
    assert_true(
      t.semantic(@testing.by_role(Button, name="Previous page")).is_disabled(),
    )
    assert_false(
      t.semantic(@testing.by_role(Button, name="Next page")).is_disabled(),
    )
    // 省略号是弹出页码菜单的按钮
    let more = t.semantic(@testing.by_role(Button, name="More pages"))
    assert_eq(more.node.has_popup(), Some(Menu))
    t.semantic_tap(@testing.by_role(Button, name="Page 3"))
    t.redraw()
    assert_eq(page.val, 3)
    t.semantic_tap(@testing.by_role(Button, name="Next page"))
    t.redraw()
    assert_eq(page.val, 4)
    // 重画后当前页跟着走
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Page 4")).node.aria_current(),
      Some(Page),
    )
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Page 1")).node.aria_current(),
      None,
    )
    assert_false(
      t.semantic(@testing.by_role(Button, name="Previous page")).is_disabled(),
    )
    // 当前页本身点不动
    assert_false(
      t.semantic(@testing.by_role(Button, name="Page 4")).supports(Click),
    )
    t.expect_accessible()
  })
}

///|
test "读屏：状态栏是 Status，名字取里面的文字，里面的按钮仍是按钮" {
  kit_run(width=400.0, height=100.0, t => {
    let clicks = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.StatusBar::new()
        .left("Ln 3, Col 5")
        .child(
          @kit.Button::new("branch")
          .label("main")
          .ghost()
          .on_click((_, _) => clicks.val += 1),
        )
        .right("UTF-8"),
      )
      .into_any()
    })
    let status = t.semantic(@testing.by_role(Status))
    assert_eq(status.name, "Ln 3, Col 5 UTF-8")
    // 不是实时区域：频繁变化的内容不自动念
    assert_eq(status.node.live(), None)
    t.semantic_tap(@testing.by_role(Button, name="main"))
    assert_eq(clicks.val, 1)
    t.expect_accessible()
  })
}

///|
test "读屏：工具栏是横向的 Toolbar，里面的分组是 Group，按钮有名字，切换按钮报按下状态" {
  kit_run(width=500.0, height=100.0, t => {
    let log : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Toolbar::new("doc")
        .child(
          @kit.Toggle::new("bold")
          .label("Bold")
          .checked(true)
          .on_click((next, _, _) => log.push("bold=\{next}")),
        )
        .content(
          @kit.ToolbarGroup::new("edit")
          .refine(r => r.a11y_label("Edit"))
          .child(
            @kit.Button::new("copy")
            .icon(Copy)
            .tooltip("Copy")
            .on_click((_, _) => log.push("copy")),
          ),
        ),
      )
      .into_any()
    })
    let bar = t.semantic(@testing.by_role(Toolbar, name="Toolbar"))
    assert_eq(bar.node.orientation(), Some(Horizontal))
    let group = t.semantic(@testing.by_role(Group, name="Edit"))
    assert_eq(group.node.children().length(), 1)
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Bold")).toggled(),
      Some(True),
    )
    t.semantic_tap(@testing.by_role(Button, name="Bold"))
    t.semantic_tap(@testing.by_role(Button, name="Copy"))
    assert_eq(log, ["bold=false", "copy"])
    t.expect_accessible()
  })
}

///|
test "读屏：标题栏是 TitleBar，窗口按钮有名字，最大化后变成还原；语义点击走宿主接口" {
  for maximized in [false, true] {
    let log : Array[String] = []
    with_fake_chrome(maximized~, log, () => {
      let chrome = @ui.WindowChrome::global()
      chrome.can_minimize = true
      chrome.can_maximize = true
      kit_run(width=400.0, height=100.0, t => {
        t.mount_element(() => title_bar_sample(Windows, log))
        t.expect_semantic(@testing.by_role(TitleBar))
        t.semantic_tap(@testing.by_role(Button, name="Minimize"))
        if maximized {
          t.expect_no_semantic(@testing.by_role(Button, name="Maximize"))
          t.semantic_tap(@testing.by_role(Button, name="Restore"))
        } else {
          t.expect_no_semantic(@testing.by_role(Button, name="Restore"))
          t.semantic_tap(@testing.by_role(Button, name="Maximize"))
        }
        t.semantic_tap(@testing.by_role(Button, name="Close"))
        // 栏里加的交互控件也在树里
        t.expect_semantic(@testing.by_role(Button, name="分享"))
        t.expect_accessible()
      })
      assert_eq(log, ["minimize", "maximize", "close"])
    })
  }
}

///|
test "读屏：侧边栏是导航，分组有名字，菜单项是链接，当前项、徽标值、禁用都报出来；有子菜单的项能展开收起" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => sidebar_sample(log))
    t.expect_semantic(@testing.by_role(Navigation, name="Sidebar"))
    t.expect_semantic(@testing.by_role(Group, name="平台"))
    t.expect_semantic(@testing.by_role(Group, name="项目"))
    // 小标题已经是分组的名字，不再有单独的文字节点
    t.expect_no_semantic(@testing.by_role(Label, name="平台"))
    let home = t.semantic(@testing.by_role(Link, name="首页"))
    assert_eq(home.node.aria_current(), Some(Page))
    let inbox = t.semantic(@testing.by_role(Link, name="收件箱"))
    assert_eq(inbox.value(), Some("12"))
    assert_eq(inbox.node.aria_current(), None)
    assert_true(t.semantic(@testing.by_role(Link, name="归档")).is_disabled())
    t.semantic_tap(@testing.by_role(Link, name="收件箱"))
    assert_eq(log, ["收件箱"])
    // 有子菜单的项：收起时没有子项，展开动作让子项出现，收起动作让它们消失
    let docs = t.semantic(@testing.by_role(Link, name="文档"))
    assert_eq(docs.is_expanded(), Some(false))
    assert_true(docs.supports(Expand))
    t.expect_no_semantic(@testing.by_role(Link, name="指南"))
    t.semantic_action(@testing.by_role(Link, name="文档"), Expand)
    assert_eq(
      t.semantic(@testing.by_role(Link, name="文档")).is_expanded(),
      Some(true),
    )
    t.semantic_tap(@testing.by_role(Link, name="指南"))
    assert_eq(log, ["收件箱", "指南"])
    // 行末的小按钮也能展开、收起
    t.semantic_tap(@testing.by_role(Button, name="Collapse"))
    t.expect_no_semantic(@testing.by_role(Link, name="指南"))
    assert_eq(
      t.semantic(@testing.by_role(Link, name="文档")).is_expanded(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(Button, name="Expand"))
    t.semantic_action(@testing.by_role(Link, name="文档"), Collapse)
    t.expect_no_semantic(@testing.by_role(Link, name="指南"))
    t.expect_accessible()
  })
}

///|
test "读屏：折叠成图标的侧边栏里菜单项仍有名字和徽标值，折叠按钮报展开状态" {
  kit_run(width=500.0, height=300.0, t => {
    let log : Array[String] = []
    let collapsed = Ref(true)
    let toggled = Ref(0)
    t.mount_element(() => {
      @kit.h_flex()
      .child(
        @kit.SidebarToggleButton::new()
        .collapsed(collapsed.val)
        .on_click((_, _) => toggled.val += 1),
      )
      .child(sidebar_sample(log, collapsed=collapsed.val))
      .into_any()
    })
    // 折叠后小标题不画，分组的名字还在；项只剩图标，名字和徽标值仍在
    t.expect_semantic(@testing.by_role(Group, name="平台"))
    assert_eq(
      t.semantic(@testing.by_role(Link, name="收件箱")).value(),
      Some("12"),
    )
    assert_eq(
      t.semantic(@testing.by_role(Link, name="首页")).node.aria_current(),
      Some(Page),
    )
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Toggle sidebar")).is_expanded(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(Button, name="Toggle sidebar"))
    assert_eq(toggled.val, 1)
    collapsed.val = false
    t.redraw()
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Toggle sidebar")).is_expanded(),
      Some(true),
    )
    t.expect_accessible()
  })
}

///|
test "读屏：焦点在输入框上就能听到字段的名字、必填、说明和错误；提交失败公告并把焦点交给第一个出错的输入框" {
  kit_run(width=300.0, height=300.0, t => {
    let h = form_harness(t)
    t.expect_semantic(@testing.by_role(Form))
    let name = t.semantic(@testing.by_role(TextInput, name="名字"))
    let email = t.semantic(@testing.by_role(TextInput, name="邮箱"))
    // 字段本身不再单独出现，免得同样的内容读两遍；必填的星号只是装饰
    t.expect_no_semantic(@testing.by_role(Group))
    t.expect_no_semantic(@testing.by_semantic_value("*"))
    // 还没提交：不报无效；邮箱字段的说明当说明
    assert_true(name.node.is_required())
    assert_eq(name.node.invalid(), None)
    assert_eq(email.node.invalid(), None)
    assert_eq(email.node.described_by().length(), 1)
    assert_eq(name.node.described_by().length(), 0)
    let note = t
      .semantic_nodes()
      .filter(n => n.id == email.node.described_by()[0])
    assert_eq(note[0].name, "只用来回复")
    // 提交失败：两个输入框都无效，错误成了说明，读屏收到公告，焦点在第一个出错的输入框
    t.semantic_tap(@testing.by_role(Button, name="保存"))
    assert_eq(h.events, [Invalid(["name", "email"])])
    assert_eq(t.announcements(), [
      ("提交失败，2 项需要修改：此项必填", Assertive),
    ])
    let focused = t.semantic(@testing.semantic_focused())
    assert_eq(focused.role(), TextInput)
    assert_eq(focused.name, "名字")
    assert_eq(focused.node.invalid(), Some(True))
    let error = t
      .semantic_nodes()
      .filter(n => n.id == focused.node.described_by()[0])
    assert_eq(error[0].name, "此项必填")
    assert_eq(
      t.semantic(@testing.by_role(TextInput, name="邮箱")).node.invalid(),
      Some(True),
    )
    // 用读屏设值把两个字段填对：错误消失，再提交成功，没有公告
    t.semantic_set_value(@testing.by_role(TextInput, name="名字"), "张三")
    t.semantic_set_value(
      @testing.by_role(TextInput, name="邮箱"),
      "zs@example.com",
    )
    for label in ["名字", "邮箱"] {
      assert_eq(
        t.semantic(@testing.by_role(TextInput, name=label)).node.invalid(),
        None,
      )
    }
    h.events.clear()
    t.semantic_tap(@testing.by_role(Button, name="保存"))
    assert_eq(h.events, [Submitted])
    assert_eq(t.announcements(), [])
    t.expect_accessible()
  })
}

///|
test "读屏：步骤条是列表，每步是带位置的列表项，触发区是按钮，当前步标记“当前步骤”；语义点击换步，没有文字的步骤叫“Step N”" {
  kit_run(width=500.0, height=200.0, t => {
    let current = Ref(1)
    t.mount_element(() => {
      @ui.div()
      .w(480.0)
      .child(
        @kit.Stepper::new("st")
        .selected_index(current.val)
        .item(
          @kit.StepperItem::new().title("Account").description("Create login"),
        )
        .item(@kit.StepperItem::new().title("Billing"))
        .item(@kit.StepperItem::new().title("Locked").disabled(true))
        .item(@kit.StepperItem::new())
        .on_click((i, _, _) => current.val = i),
      )
      .into_any()
    })
    let list = t.semantic(@testing.by_role(List, name="Steps"))
    assert_eq(list.node.orientation(), Some(Horizontal))
    let items = t.find_semantics(@testing.by_role(ListItem))
    assert_eq(items.length(), 4)
    assert_eq(items[2].node.position_in_set(), Some(3))
    assert_eq(items[2].node.size_of_set(), Some(4))
    // 名字是序号、标题、说明连起来；当前步带标记
    let billing = t.semantic(@testing.by_role(Button, name="2 Billing"))
    assert_eq(billing.node.aria_current(), Some(Step))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="1 Account Create login")).node.aria_current(),
      None,
    )
    assert_true(
      t.semantic(@testing.by_role(Button, name="3 Locked")).is_disabled(),
    )
    t.expect_semantic(@testing.by_role(Button, name="Step 4"))
    t.semantic_tap(@testing.by_role(Button, name="1 Account Create login"))
    t.redraw()
    assert_eq(current.val, 0)
    assert_eq(
      t.semantic(@testing.by_role(Button, name="1 Account Create login")).node.aria_current(),
      Some(Step),
    )
    t.expect_accessible()
  })
}

///|
test "读屏：描述列表的标签是 Term、值是 Definition；值是元素时里面的按钮仍可点" {
  kit_run(width=500.0, height=200.0, t => {
    let opened = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .w(480.0)
      .child(
        @kit.DescriptionList::new()
        .columns(2)
        .item("Name", "Alice", 1)
        .child(
          @kit.DescriptionItem::new("Link").value_element(
            @kit.Button::new("open")
            .label("Open")
            .on_click((_, _) => opened.val += 1),
          ),
        ),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(DescriptionList))
    t.expect_semantic(@testing.by_role(Term, name="Name"))
    t.expect_semantic(@testing.by_role(Definition, name="Alice"))
    t.expect_semantic(@testing.by_role(Term, name="Link"))
    t.semantic_tap(@testing.by_role(Button, name="Open"))
    assert_eq(opened.val, 1)
    // 字符串的标签、值各合成一个节点：文字不再单独出现
    t.expect_no_semantic(@testing.by_role(Label))
    t.expect_accessible()
  })
}

///|
test "读屏：评分是单选组，星星是带位置的单选；语义点击评分，和鼠标点星一样" {
  kit_run(width=400.0, height=100.0, t => {
    let log : Array[Int32] = []
    t.mount_element(() => {
      @ui.div()
      .child(@kit.Rating::new("r").value(3).on_click((v, _, _) => log.push(v)))
      .child(@kit.Rating::new("locked").value(2).disabled(true).max(4))
      .into_any()
    })
    let group = t.semantic(@testing.by_role(RadioGroup, name="Rating").at(0))
    assert_eq(group.value(), Some("3 of 5"))
    let star3 = t.semantic(@testing.by_role(RadioButton, name="Star 3").at(0))
    assert_eq(star3.toggled(), Some(True))
    assert_eq(star3.node.position_in_set(), Some(3))
    assert_eq(star3.node.size_of_set(), Some(5))
    assert_eq(
      t.semantic(@testing.by_role(RadioButton, name="Star 4").at(0)).toggled(),
      Some(False),
    )
    t.semantic_tap(@testing.by_role(RadioButton, name="Star 5").at(0))
    assert_eq(log, [5])
    assert_eq(
      t.semantic(@testing.by_role(RadioGroup, name="Rating").at(0)).value(),
      Some("5 of 5"),
    )
    // 点当前评分的那颗减一
    t.semantic_tap(@testing.by_role(RadioButton, name="Star 5").at(0))
    assert_eq(log, [5, 4])
    // 组本身不能调节，否则移动端读屏会把它当成一个调节控件，和星星重复
    assert_false(group.supports(Increment))
    // 禁用的评分：读得到状态，不能点
    let locked = t.semantic(@testing.by_role(RadioGroup, name="Rating").at(1))
    assert_true(locked.is_disabled())
    assert_true(
      t
      .semantic(@testing.by_role(RadioButton, name="Star 1").at(1))
      .is_disabled(),
    )
    assert_false(
      t
      .semantic(@testing.by_role(RadioButton, name="Star 1").at(1))
      .supports(Click),
    )
    t.expect_accessible()
  })
}

///|
test "读屏：时间输入是一组，各段是数值调节钮；增减在段内循环，设值走同一套编辑，12 小时制有上午/下午" {
  kit_run(width=400.0, height=100.0, t => {
    let value = Ref(hms(9, 30, 0))
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => {
      @ui.div()
      .w(380.0)
      .child(
        @kit.TimeField::new("tf")
        .value(value.val)
        .precision(Second)
        .hour_cycle(H12)
        .on_change((v, _, _) => {
          value.val = v
          log.push(v)
        }),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(Group, name="Time"))
    let hours = t.semantic(@testing.by_role(SpinButton, name="Hours"))
    assert_eq(hours.value(), Some("09"))
    assert_eq(hours.node.numeric_value(), Some(9.0))
    assert_eq(hours.node.min_numeric_value(), Some(1.0))
    assert_eq(hours.node.max_numeric_value(), Some(12.0))
    assert_eq(
      t.semantic(@testing.by_role(SpinButton, name="AM/PM")).value(),
      Some("AM"),
    )
    t.semantic_increment(@testing.by_role(SpinButton, name="Minutes"))
    t.semantic_decrement(@testing.by_role(SpinButton, name="Seconds"))
    assert_eq(log, [hms(9, 31, 0), hms(9, 31, 59)])
    // 设值：把分钟设成 5；越界的值不改
    t.semantic_action(
      @testing.by_role(SpinButton, name="Minutes"),
      SetValue,
      data=NumericValue(5.0),
    )
    assert_eq(value.val, hms(9, 5, 59))
    t.semantic_action(
      @testing.by_role(SpinButton, name="Minutes"),
      SetValue,
      data=NumericValue(75.0),
    )
    assert_eq(value.val, hms(9, 5, 59))
    // 上午/下午加一档变成下午，小时数跟着过半天
    t.semantic_increment(@testing.by_role(SpinButton, name="AM/PM"))
    assert_eq(value.val, hms(21, 5, 59))
    assert_eq(
      t.semantic(@testing.by_role(SpinButton, name="AM/PM")).value(),
      Some("PM"),
    )
    assert_eq(
      t.semantic(@testing.by_role(SpinButton, name="Hours")).value(),
      Some("09"),
    )
    t.expect_accessible()
  })
}

///|
test "读屏：时间选择的时钟按钮弹出面板，每列是列表框、格子是选项（当前值选中），点格子设值" {
  kit_run(width=420.0, height=400.0, t => {
    let value = Ref(hms(9, 30, 0))
    t.mount_element(() => {
      @ui.div()
      .w(380.0)
      .child(
        @kit.TimePicker::new("tp")
        .value(value.val)
        .a11y_label("Start time")
        .on_change((v, _, _) => value.val = v),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(Group, name="Start time"))
    let open = t.semantic(@testing.by_role(Button, name="Choose time"))
    assert_eq(open.node.has_popup(), Some(Dialog))
    assert_eq(open.is_expanded(), Some(false))
    t.semantic_tap(@testing.by_role(Button, name="Choose time"))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Choose time")).is_expanded(),
      Some(true),
    )
    let hours = @testing.by_role(ListBox, name="Hours")
    assert_eq(
      t
      .semantic(@testing.by_role(ListBoxOption, name="09").within(of=hours))
      .is_selected(),
      Some(true),
    )
    assert_eq(
      t
      .semantic(@testing.by_role(ListBoxOption, name="10").within(of=hours))
      .is_selected(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(ListBoxOption, name="10").within(of=hours))
    assert_eq(value.val, hms(10, 30, 0))
    t.semantic_tap(
      @testing.by_role(ListBoxOption, name="45").within(
        of=@testing.by_role(ListBox, name="Minutes"),
      ),
    )
    assert_eq(value.val, hms(10, 45, 0))
    // 输入框里的段跟着变
    assert_eq(
      t.semantic(@testing.by_role(SpinButton, name="Hours")).value(),
      Some("10"),
    )
    t.semantic_tap(@testing.by_role(Button, name="Done"))
    t.expect_accessible()
  })
}

///|
test "读屏：取色器触发按钮报颜色和弹出状态；面板里色相、不透明度、饱和度、明度是滑块，十六进制输入框有名字，色板是单选，都走和拖动同一条路径" {
  kit_run(width=420.0, height=700.0, t => {
    let color = Ref(@scene.rgb(0xFF0000U))
    let log : Array[@scene.Rgba] = []
    t.mount_element(() => {
      @ui.div()
      .w(380.0)
      .child(
        @kit.ColorPicker::new("cp")
        .label("Fill")
        .value(color.val)
        .on_change((c, _, _) => {
          color.val = c
          log.push(c)
        }),
      )
      .into_any()
    })
    let trigger = t.semantic(@testing.by_role(Button, name="Fill #ff0000"))
    assert_eq(trigger.node.has_popup(), Some(Dialog))
    assert_eq(trigger.is_expanded(), Some(false))
    t.semantic_tap(@testing.by_role(Button, name="Fill #ff0000"))
    // 色相：0 到 359 度
    let hue = t.semantic(@testing.by_role(Slider, name="Hue"))
    assert_eq(hue.value(), Some("0°"))
    assert_eq(hue.node.max_numeric_value(), Some(359.0))
    t.semantic_action(
      @testing.by_role(Slider, name="Hue"),
      SetValue,
      data=NumericValue(120.0),
    )
    assert_true(rgba_eq(color.val, { r: 0.0, g: 1.0, b: 0.0, a: 1.0, }))
    assert_eq(
      t.semantic(@testing.by_role(Slider, name="Hue")).value(),
      Some("120°"),
    )
    t.semantic_increment(@testing.by_role(Slider, name="Hue"))
    assert_eq(
      t.semantic(@testing.by_role(Slider, name="Hue")).value(),
      Some("121°"),
    )
    // 越界的值夹进范围
    t.semantic_action(
      @testing.by_role(Slider, name="Hue"),
      SetValue,
      data=NumericValue(500.0),
    )
    assert_eq(
      t.semantic(@testing.by_role(Slider, name="Hue")).value(),
      Some("359°"),
    )
    // 不透明度
    assert_eq(
      t.semantic(@testing.by_role(Slider, name="Opacity")).value(),
      Some("100%"),
    )
    t.semantic_action(
      @testing.by_role(Slider, name="Opacity"),
      SetValue,
      data=NumericValue(50.0),
    )
    assert_true((color.val.a - 0.5).abs() < 0.01)
    t.semantic_decrement(@testing.by_role(Slider, name="Opacity"))
    assert_eq(
      t.semantic(@testing.by_role(Slider, name="Opacity")).value(),
      Some("49%"),
    )
    // 饱和度、明度在一个“饱和度和明度”组里
    let panel = @testing.by_role(Group, name="Saturation and brightness")
    assert_eq(
      t.semantic(panel).value(),
      Some("Saturation 100%, Brightness 100%"),
    )
    t.semantic_action(
      @testing.by_role(Slider, name="Saturation").within(of=panel),
      SetValue,
      data=NumericValue(0.0),
    )
    t.semantic_action(
      @testing.by_role(Slider, name="Brightness").within(of=panel),
      SetValue,
      data=NumericValue(50.0),
    )
    assert_true(
      (color.val.r - 0.5).abs() < 0.01 &&
      (color.val.g - 0.5).abs() < 0.01 &&
      (color.val.b - 0.5).abs() < 0.01,
    )
    // 十六进制输入框：名字固定，输入合法的值立即生效
    t.semantic_set_value(
      @testing.by_role(TextInput, name="Hex color"),
      "#0000ff",
    )
    assert_true(
      (color.val.b - 1.0).abs() < 0.01 &&
      color.val.r < 0.01 &&
      color.val.g < 0.01,
    )
    // 色板：单选，点一个换成它，当前色是选中
    let swatch = t.semantic(@testing.by_role(RadioButton, name="red 500"))
    assert_eq(swatch.toggled(), Some(False))
    t.semantic_tap(@testing.by_role(RadioButton, name="red 500"))
    assert_eq(
      t.semantic(@testing.by_role(RadioButton, name="red 500")).toggled(),
      Some(True),
    )
    assert_true(
      t.count_semantics(@testing.by_role(RadioGroup, name="Featured colors")) ==
      1 &&
      t.count_semantics(@testing.by_role(RadioGroup, name="Palette")) == 1,
    )
    t.expect_accessible()
    assert_true(log.length() >= 7)
  })
}

///|
test "读屏：取色器禁用时是禁用的按钮；没有透明度时没有不透明度滑块" {
  kit_run(width=420.0, height=700.0, t => {
    t.mount_element(() => {
      @ui.div()
      .w(380.0)
      .child(@kit.ColorPicker::new("off").disabled(true))
      .child(@kit.ColorPicker::new("opaque").alpha(false).label("Solid"))
      .into_any()
    })
    let off = t.semantic(@testing.by_role(Button, name="Color #000000"))
    assert_true(off.is_disabled())
    assert_false(off.supports(Click))
    t.semantic_tap(@testing.by_role(Button, name="Solid #000000"))
    t.expect_no_semantic(@testing.by_role(Slider, name="Opacity"))
    t.expect_semantic(@testing.by_role(Slider, name="Hue"))
    t.expect_accessible()
  })
}

///|
test "读屏：悬停卡片的触发元素报有弹出对话框，展开动作打开卡片，收起动作和关闭手势收起它" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log))
    let trigger = @testing.by_semantic_predicate(
      "悬停卡片的触发元素",
      n => n.node.has_popup() is Some(Dialog),
    )
    assert_eq(t.semantic(trigger).is_expanded(), Some(false))
    t.expect_no_semantic(@testing.by_role(Dialog))
    t.semantic_action(trigger, Expand)
    t.expect_semantic(@testing.by_role(Dialog))
    assert_eq(t.semantic(trigger).is_expanded(), Some(true))
    assert_eq(log, [true])
    t.semantic_action(trigger, Collapse)
    t.pump_and_settle()
    t.expect_no_semantic(@testing.by_role(Dialog))
    assert_eq(log, [true, false])
    // 读屏的关闭手势（Esc）也收起
    t.semantic_action(trigger, Expand)
    t.expect_semantic(@testing.by_role(Dialog))
    assert_true(t.window().dismiss_accessibility())
    t.pump_and_settle()
    t.expect_no_semantic(@testing.by_role(Dialog))
    assert_eq(log, [true, false, true, false])
  })
}

///|
test "读屏：触屏上悬停卡片的触发元素是合成的按钮，语义点击切换卡片" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(
        @kit.HoverCard::new("hc")
        .tap_to_open(true)
        .on_open_change((open, _, _) => log.push(open))
        .trigger(@ui.div().child("Profile"))
        .content((_, _, _) => @ui.div().child("Details").into_any()),
      )
      .into_any()
    })
    let trigger = t.semantic(@testing.by_role(Button, name="Profile"))
    assert_eq(trigger.node.has_popup(), Some(Dialog))
    t.semantic_tap(@testing.by_role(Button, name="Profile"))
    t.expect_semantic(@testing.by_role(Dialog))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="Profile")).is_expanded(),
      Some(true),
    )
    t.semantic_tap(@testing.by_role(Button, name="Profile"))
    t.pump_and_settle()
    t.expect_no_semantic(@testing.by_role(Dialog))
    assert_eq(log, [true, false])
  })
}

///|
fn carousel_sample(
  log : Array[Int32],
  autoplay? : Double,
  arrows~ : Bool = true,
) -> @ui.AnyElement {
  let carousel = @kit.Carousel::new("car")
    .item(@ui.div().child("A"))
    .item(@ui.div().child("B"))
    .item(@ui.div().child("C"))
    .arrows(arrows)
    .on_change((i, _, _) => log.push(i))
  if autoplay is Some(interval) {
    carousel.autoplay(interval) |> ignore
  }
  @ui.div().child(carousel).into_any()
}

///|
test "读屏：轮播是区域，值是第几张；当前页是组、其余藏起来；前后按钮到头禁用，指示点是标签页，增减动作翻页" {
  kit_run(width=400.0, height=300.0, t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_sample(log))
    let region = t.semantic(@testing.by_role(Region, name="Carousel"))
    assert_eq(region.value(), Some("Slide 1 of 3"))
    // 当前页可达，别的页藏起来；位置是第几页、共几页
    assert_eq(
      t.semantic(@testing.by_role(Group, name="Slide 1 of 3")).node.position_in_set(),
      Some(1),
    )
    t.expect_no_semantic(@testing.by_role(Group, name="Slide 2 of 3"))
    t.expect_semantic(
      @testing.by_role(Group, name="Slide 2 of 3").include_hidden(),
    )
    assert_true(
      t.semantic(@testing.by_role(Button, name="Previous slide")).is_disabled(),
    )
    t.semantic_tap(@testing.by_role(Button, name="Next slide"))
    t.pump_and_settle()
    assert_eq(log, [1])
    assert_eq(
      t.semantic(@testing.by_role(Region, name="Carousel")).value(),
      Some("Slide 2 of 3"),
    )
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="Slide 2")).is_selected(),
      Some(true),
    )
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="Slide 1")).is_selected(),
      Some(false),
    )
    // 指示点：直接去第三页；到末页下一页禁用
    t.semantic_tap(@testing.by_role(Tab, name="Slide 3"))
    t.pump_and_settle()
    assert_eq(log, [1, 2])
    assert_true(
      t.semantic(@testing.by_role(Button, name="Next slide")).is_disabled(),
    )
    t.expect_semantic(@testing.by_role(TabList, name="Slides"))
    // 增减动作翻页，到头不动
    t.semantic_decrement(@testing.by_role(Region, name="Carousel"))
    t.pump_and_settle()
    t.semantic_increment(@testing.by_role(Region, name="Carousel"))
    t.pump_and_settle()
    t.semantic_increment(@testing.by_role(Region, name="Carousel"))
    t.pump_and_settle()
    assert_eq(log, [1, 2, 1, 2])
    t.expect_accessible()
  })
}

///|
test "读屏：自动播放时轮播不是实时区域，读屏用户用自定义动作暂停后变成礼貌的实时区域，自动播放不再翻页" {
  kit_run(width=400.0, height=300.0, motion=true, t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_sample(log, autoplay=1000.0))
    let region = @testing.by_role(Region, name="Carousel")
    assert_eq(t.semantic(region).node.live(), Some(Off))
    let node = t.semantic(region)
    assert_true(node.supports(CustomAction))
    // 暂停：实时区域变成礼貌的，到点也不翻页
    t.semantic_action(region, CustomAction, data=CustomAction(1))
    assert_eq(t.semantic(region).node.live(), Some(Polite))
    t.pump(ms=3000.0)
    assert_eq(log, [])
    assert_eq(t.semantic(region).value(), Some("Slide 1 of 3"))
    // 继续：又是自动播放，到点翻页
    t.semantic_action(region, CustomAction, data=CustomAction(1))
    assert_eq(t.semantic(region).node.live(), Some(Off))
    t.pump(ms=1100.0)
    assert_true(log.length() >= 1)
    // 自动播放的计时器一直在
    t.allow_pending()
  })
}

///|
test "读屏：没有自动播放的轮播是礼貌的实时区域；没有前后按钮时仍能用增减动作翻页" {
  kit_run(width=400.0, height=300.0, t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_sample(log, arrows=false))
    let region = @testing.by_role(Region, name="Carousel")
    assert_eq(t.semantic(region).node.live(), Some(Polite))
    t.expect_no_semantic(@testing.by_role(Button, name="Next slide"))
    // 没有自动播放：没有“暂停”动作
    assert_false(t.semantic(region).supports(CustomAction))
    t.semantic_increment(region)
    t.pump_and_settle()
    assert_eq(log, [1])
  })
}

///|
test "读屏：图表根是 Figure，绘图区是可聚焦的“图表数据”并带操作提示，图例是复选框；点绘图区朗读那一类的数据；折线和饼图都过无障碍检查" {
  kit_run(width=420.0, height=420.0, t => {
    t.mount_element(() => {
      @ui.div()
      .child(chart_line_demo(None, legend=Bottom))
      .child(
        @kit.PieChart::new("p")
        .slice(@kit.PieSlice::new("A", 3.0))
        .slice(@kit.PieSlice::new("B", 1.0))
        .legend(Bottom)
        .height(120.0),
      )
      .into_any()
    })
    assert_eq(t.count_semantics(@testing.by_role(Figure)), 2)
    let plots = t.find_semantics(@testing.by_role(Group, name="Chart data"))
    assert_eq(plots.length(), 2)
    assert_eq(
      plots[0].node.tooltip(),
      Some("Use the left and right arrow keys to move between categories"),
    )
    assert_true(plots[0].supports(Click))
    assert_true(plots[0].supports(Focus))
    // 图例：复选框，语义点击切换系列
    let legend = t.semantic(@testing.by_role(CheckBox, name="Desktop"))
    assert_eq(legend.toggled(), Some(True))
    t.semantic_tap(@testing.by_role(CheckBox, name="Desktop"))
    assert_eq(
      t.semantic(@testing.by_role(CheckBox, name="Desktop")).toggled(),
      Some(False),
    )
    // 点绘图区固定一个类别并朗读它的数据
    t.announcements() |> ignore
    t.semantic_tap(@testing.by_role(Group, name="Chart data").at(0))
    let said = t.announcements()
    assert_eq(said.length(), 1)
    assert_true(said[0].0.contains("Mobile"))
    t.expect_accessible()
  })
}

///|
test "读屏：停靠区的分隔条按位置命名，增、减动作和方向键走同一个移动，每次 16 像素" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    for name in ["Resize Left dock", "Resize Right dock", "Resize Bottom dock"] {
      t.expect_semantic(@testing.by_role(Splitter, name~))
    }
    let size = () => dock_model_of(t, state).pane(Left).unwrap().size()
    let before = size()
    t.semantic_increment(@testing.by_role(Splitter, name="Resize Left dock"))
    assert_eq(size(), before + 16.0)
    t.semantic_decrement(@testing.by_role(Splitter, name="Resize Left dock"))
    t.semantic_decrement(@testing.by_role(Splitter, name="Resize Left dock"))
    assert_eq(size(), before - 16.0)
    // 和方向键一样
    t.semantic_focus(@testing.by_role(Splitter, name="Resize Left dock"))
    t.press("right")
    assert_eq(size(), before)
  })
}

///|
test "读屏：设置页的搜索框有名字，输入了文字（占位文字消失）名字仍在" {
  kit_run(width=720.0, height=420.0, t => {
    setting_mount(t, setting_store()) |> ignore
    t.expect_semantic(@testing.by_role(TextInput, name="Search"))
    t.semantic_set_value(@testing.by_role(TextInput, name="Search"), "dark")
    assert_eq(
      t.semantic(@testing.by_role(TextInput, name="Search")).value(),
      Some("dark"),
    )
    t.expect_accessible()
  })
}

///|
test "读屏没开时：导航和新组件不登记任何语义，窗口里的语义计数不动" {
  kit_run(width=520.0, height=600.0, t => {
    t.mount_element(() => {
      @ui.div()
      .w(500.0)
      .flex_col()
      .child(@kit.Avatar::new().name("Jason Lee"))
      .child(
        @kit.Breadcrumb::new("path").child(
          @kit.BreadcrumbItem::new("Home").on_click((_, _, _) => ()),
        ),
      )
      .child(@kit.Pagination::new("pages").total_pages(9).current_page(5))
      .child(@kit.StatusBar::new().left("Ln 1"))
      .child(@kit.Toolbar::new("bar").child(@kit.Button::new("b").label("B")))
      .child(@kit.Stepper::new("st").item(@kit.StepperItem::new().title("One")))
      .child(@kit.DescriptionList::new().item("a", "b", 1))
      .child(@kit.Rating::new("r").value(2))
      .child(@kit.TimePicker::new("tp").value(hms(9, 30, 0)))
      .child(@kit.ColorPicker::new("cp").label("Fill"))
      .child(
        @kit.Carousel::new("car")
        .item(@ui.div().child("A"))
        .item(@ui.div().child("B")),
      )
      .into_any()
    })
    t.redraw()
    let stats = t.window().accessibility_stats()
    assert_eq(stats.frames, 0)
    assert_eq(stats.recorded, 0)
    assert_eq(stats.nodes_built, 0)
    assert_eq(stats.updates, 0)
  })
}
