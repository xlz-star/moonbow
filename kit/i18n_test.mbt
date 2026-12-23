// 组件自带的文字随界面语言走：同一屏上的组件，运行中依次切到英语、简体、繁体，看得见的
// 字和读屏名字都换成那种语言；弹出层里的文字、表单错误的复数和数字格式、部分替换字符串表。

///|
fn locale(tag : String) -> @i18n.Locale {
  @i18n.Locale::of(tag)
}

///|
/// 带默认文字的组件各放一个。
fn i18n_screen(t : @testing.Tester) -> Unit {
  let tree = t.app().new_entity(cx => @kit.TreeState::new(cx))
  t.mount_element(() => {
    @kit.v_flex()
    .w(700.0)
    .child(@kit.Pagination::new("pg").total_pages(20).current_page(2))
    .child(@kit.Progress::new("p").value(50.0))
    .child(@kit.Spinner::new())
    .child(@kit.Breadcrumb::new("bc").child(@kit.BreadcrumbItem::new("A")))
    .child(@kit.Stepper::new("st").item(@kit.StepperItem::new()))
    .child(@kit.Rating::new("rt"))
    .child(@kit.Toolbar::new("tb").child(@kit.Button::new("b").label("B")))
    .child(@kit.SidebarToggleButton::new())
    .child(@kit.TimePicker::new("tp").hour_cycle(H12))
    .child(@ui.div().h(80.0).child(@kit.Tree::new(tree)))
    .child(
      @kit.Chart::line("c")
      .categories(["a"])
      .series(@kit.ChartSeries::new("s", [1.0]))
      .height(80.0),
    )
    .child(
      @ui.div()
      .h(100.0)
      .child(
        @kit.Carousel::new("cr").items([
          @ui.div().into_any(),
          @ui.div().into_any(),
        ]),
      ),
    )
    .child(@kit.Alert::info("al", "msg").on_close((_, _, _) => ()))
    .child(
      @kit.AvatarGroup::new()
      .child(@kit.Avatar::new().name("Ann Bell"))
      .child(@kit.Avatar::new().name("Carl Dean"))
      .limit(1)
      .ellipsis(),
    )
    .into_any()
  })
}

///|
/// 同一个元素在英语、简体、繁体下的查找条件。
fn[F] trio(
  find : (String) -> F,
  en : String,
  zh : String,
  hant : String,
) -> Array[F] {
  [find(en), find(zh), find(hant)]
}

///|
test "组件文字：运行中切换语言，读屏名字和看得见的字一起换成英语、简体、繁体" {
  let names = [
    trio(
      n => @testing.by_role(Navigation, name=n),
      "Pagination",
      "分页",
      "分頁",
    ),
    trio(
      n => @testing.by_role(Button, name=n),
      "Previous page",
      "上一页",
      "上一頁",
    ),
    trio(
      n => @testing.by_role(Button, name=n),
      "Next page",
      "下一页",
      "下一頁",
    ),
    trio(
      n => @testing.by_role(Button, name=n),
      "More pages",
      "更多页",
      "更多頁",
    ),
    trio(
      n => @testing.by_role(ProgressIndicator, name=n),
      "Progress",
      "进度",
      "進度",
    ),
    trio(
      n => @testing.by_role(ProgressIndicator, name=n),
      "Loading…",
      "加载中…",
      "載入中…",
    ),
    trio(
      n => @testing.by_role(Navigation, name=n),
      "Breadcrumb",
      "面包屑",
      "導覽列",
    ),
    trio(
      n => @testing.by_role(Button, name=n),
      "Step 1",
      "第 1 步",
      "第 1 步",
    ),
    trio(
      n => @testing.by_role(RadioGroup, name=n),
      "Rating",
      "评分",
      "評分",
    ),
    trio(n => @testing.by_role(RadioButton, name=n), "Star 3", "3 星", "3 星"),
    trio(
      n => @testing.by_role(Toolbar, name=n),
      "Toolbar",
      "工具栏",
      "工具列",
    ),
    trio(
      n => @testing.by_role(Button, name=n),
      "Toggle sidebar",
      "切换侧边栏",
      "切換側邊欄",
    ),
    trio(
      n => @testing.by_role(Button, name=n),
      "Choose time",
      "选择时间",
      "選擇時間",
    ),
    trio(n => @testing.by_role(Group, name=n), "Time", "时间", "時間"),
    trio(n => @testing.by_role(SpinButton, name=n), "Hours", "小时", "小時"),
    trio(
      n => @testing.by_role(Figure, name=n),
      "Line chart",
      "折线图",
      "折線圖",
    ),
    trio(n => @testing.by_role(Region, name=n), "Carousel", "轮播", "輪播"),
    trio(
      n => @testing.by_role(Button, name=n),
      "Next slide",
      "下一张",
      "下一張",
    ),
    trio(
      n => @testing.by_role(Tab, name=n),
      "Slide 2",
      "第 2 张",
      "第 2 張",
    ),
    trio(n => @testing.by_role(Button, name=n), "Close", "关闭", "關閉"),
    trio(
      n => @testing.by_role(Group, name=n),
      "Avatars",
      "成员头像",
      "成員頭像",
    ),
    trio(
      n => @testing.by_role(Image, name=n),
      "1 more",
      "还有 1 位",
      "還有 1 位",
    ),
  ]
  // 看得见的字：分页按钮、上午下午、树的空状态
  let visible = [
    trio(n => @testing.by_text(n), "Previous page", "上一页", "上一頁"),
    trio(n => @testing.by_text(n), "AM", "上午", "上午"),
    trio(n => @testing.by_text(n), "No data", "暂无数据", "暫無資料"),
  ]
  kit_run(width=800.0, height=1400.0, t => {
    let app = t.app()
    i18n_screen(t)
    let check = (column : Int32) => {
      for entry in names {
        t.expect_semantic(entry[column])
      }
      for entry in visible {
        t.expect_one(entry[column])
      }
    }
    check(0)
    app.set_locale(locale("zh"))
    t.redraw()
    check(1)
    t.expect_no_semantic(@testing.by_role(Button, name="Previous page"))
    t.expect_none(@testing.by_text("No data"))
    app.set_locale(locale("zh-TW"))
    t.redraw()
    check(2)
    t.expect_no_semantic(@testing.by_role(Button, name="上一页"))
    t.expect_none(@testing.by_text("暂无数据"))
    app.set_locale(locale("en"))
    t.redraw()
    check(0)
    t.allow_pending()
  })
}

///|
test "组件文字：弹出的时间面板、取色器里的按钮和色系名跟着语言走" {
  kit_run(width=420.0, height=700.0, t => {
    t.mount_element(() => {
      @kit.v_flex()
      .w(300.0)
      .child(@kit.TimePicker::new("tp").hour_cycle(H12))
      .child(@kit.ColorPicker::new("cp"))
      .into_any()
    })
    t.tap(@testing.by_id("tp-open"))
    t.expect_one(@testing.by_text("Done"))
    t.app().set_locale(locale("zh"))
    t.redraw()
    t.expect_one(@testing.by_text("完成"))
    t.expect_semantic(@testing.by_role(ListBox, name="小时"))
    t.expect_semantic(@testing.by_role(ListBoxOption, name="下午"))
    t.press("escape")
    t.tap(@testing.by_id("cp-trigger"))
    t.expect_one(@testing.by_text("完成"))
    t.expect_semantic(@testing.by_role(RadioButton, name="红 500"))
    t.app().set_locale(locale("en"))
    t.redraw()
    t.expect_semantic(@testing.by_role(RadioButton, name="red 500"))
    t.expect_one(@testing.by_text("Done"))
    t.allow_pending()
  })
}

///|
test "组件文字：窗口按钮、停靠面板、设置页的名字跟着语言走" {
  with_fake_chrome([], () => {
    kit_run(width=420.0, height=200.0, t => {
      t.mount_element(() => {
        @ui.div().child(@kit.TitleBar::new().platform(Windows)).into_any()
      })
      t.expect_semantic(@testing.by_role(Button, name="Minimize"))
      t.app().set_locale(locale("zh"))
      t.redraw()
      t.expect_semantic(@testing.by_role(Button, name="最小化"))
      t.expect_semantic(@testing.by_role(Button, name="最大化"))
      t.expect_semantic(@testing.by_role(Button, name="关闭"))
    })
  })
  kit_run(width=800.0, height=500.0, t => {
    dock_setup(t) |> ignore
    t.expect_semantic(@testing.by_role(TabList, name="Left dock"))
    t.app().set_locale(locale("zh-Hant"))
    t.redraw()
    t.expect_semantic(@testing.by_role(TabList, name="左側面板區"))
    t.expect_semantic(
      @testing.by_role(Splitter, name="調整左側面板區大小"),
    )
  })
}

///|
/// 已经校验过、带三种内置错误和一条应用文字错误的表单。
fn i18n_form(t : @testing.Tester) -> @ui.Entity[@kit.FormState] {
  let state = t
    .app()
    .new_entity(cx => {
      @kit.FormState::new(cx)
      .with_field("name", value="ab", rules=[@kit.FormRule::min_length(3)])
      .with_field("nick", value="ab", rules=[@kit.FormRule::max_length(1)])
      .with_field("budget", value="5", rules=[@kit.FormRule::min_value(1000.0)])
      .with_field("code", rules=[
        @kit.FormRule::required(message="Code, please"),
      ])
    })
  t.update(state, (s, cx) => ignore(s.validate(cx)))
  t.mount_element(() => {
    let form = state.read(t.app())
    @ui.div()
    .child(
      @kit.Form::new()
      .child(form.field("name").child(@ui.div().h(10.0)))
      .child(form.field("nick").child(@ui.div().h(10.0)))
      .child(form.field("budget").child(@ui.div().h(10.0)))
      .child(form.field("code").child(@ui.div().h(10.0))),
    )
    .into_any()
  })
  state
}

///|
test "组件文字：已经显示的表单错误随语言重写，复数和数字按语言，应用给的文字原样保留" {
  kit_run(width=300.0, height=400.0, t => {
    i18n_form(t) |> ignore
    t.expect_one(@testing.by_text("Enter at least 3 characters"))
    t.expect_one(@testing.by_text("Enter at most 1 character"))
    t.expect_one(@testing.by_text("Must be at least 1,000"))
    t.expect_one(@testing.by_text("Code, please"))
    t.app().set_locale(locale("zh"))
    t.redraw()
    t.expect_one(@testing.by_text("至少需要 3 个字符"))
    t.expect_one(@testing.by_text("最多 1 个字符"))
    t.expect_one(@testing.by_text("不能小于 1,000"))
    t.expect_one(@testing.by_text("Code, please"))
    t.expect_none(@testing.by_text("Enter at least 3 characters"))
    t.app().set_locale(locale("zh-Hant-HK"))
    t.redraw()
    t.expect_one(@testing.by_text("至少需要 3 個字元"))
    t.expect_one(@testing.by_text("Code, please"))
  })
}

///|
test "组件文字：加一种语言时复数按那种语言的规则选" {
  kit_run(t => {
    let app = t.app()
    let table = @kit.KitStringTable::builtin()
    table.insert("ru", {
      ..@kit.KitStrings::en(),
      form_max_length: @kit.KitPlural::new(
        "other {0}",
        one="one {0}",
        few="few {0}",
        many="many {0}",
      ),
    })
    @kit.KitStrings::set_table(table, app)
    defer restore_strings(app)
    let text = (max : Int32) => {
      @kit.FormError::MaxLength(max).text(locale("ru-RU"))
    }
    assert_eq(text(1), "one 1")
    assert_eq(text(3), "few 3")
    assert_eq(text(5), "many 5")
    assert_eq(text(21), "one 21")
    // 表里没有的语言回退到英语文字，按英语的复数规则
    assert_eq(
      @kit.FormError::MaxLength(1).text(locale("ja")),
      "Enter at most 1 character",
    )
  })
}

///|
test "组件文字：部分替换字符串表，看得见的字和读屏名字一起换" {
  kit_run(width=600.0, height=300.0, t => {
    let app = t.app()
    let table = @kit.KitStringTable::builtin()
    table.insert("en", {
      ..@kit.KitStrings::en(),
      next_page: "Forward",
      form_required: "Fill this in",
    })
    @kit.KitStrings::set_table(table, app)
    defer restore_strings(app)
    let state = app.new_entity(cx => {
      @kit.FormState::new(cx).with_field("x", rules=[@kit.FormRule::required()])
    })
    t.update(state, (s, cx) => ignore(s.validate(cx)))
    t.mount_element(() => {
      @kit.v_flex()
      .w(500.0)
      .child(@kit.Pagination::new("pg").total_pages(3))
      .child(
        @kit.Form::new().child(
          state.read(app).field("x").child(@ui.div().h(10.0)),
        ),
      )
      .into_any()
    })
    t.expect_one(@testing.by_text("Forward"))
    t.expect_semantic(@testing.by_role(Button, name="Forward"))
    t.expect_semantic(@testing.by_role(Button, name="Previous page"))
    t.expect_one(@testing.by_text("Fill this in"))
  })
}

///|
test "组件文字：只有一项时公告和图表说明用单数，简体用中文标点" {
  kit_run(width=300.0, height=300.0, t => {
    t.semantic_nodes() |> ignore
    let app = t.app()
    let state = app.new_entity(cx => {
      @kit.FormState::new(cx).with_field("x", rules=[@kit.FormRule::required()])
    })
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.Chart::bar("b")
        .categories(["a"])
        .series(@kit.ChartSeries::new("s", [1.0]))
        .height(80.0),
      )
      .into_any()
    })
    let description = () => {
      t.semantic(@testing.by_role(Figure)).node.description().unwrap_or("")
    }
    assert_eq(
      description(),
      "Bar chart, 1 series, 1 category. s: minimum 1, maximum 1.",
    )
    t.update(state, (s, cx) => ignore(s.submit(t.window(), cx)))
    assert_eq(t.announcements(), [
      (
        "Submission failed, 1 field needs attention: This field is required",
        Assertive,
      ),
    ])
    app.set_locale(locale("zh"))
    t.redraw()
    assert_eq(
      description(),
      "柱状图，1 个系列，1 个类别。s：最小 1，最大 1。",
    )
  })
}
