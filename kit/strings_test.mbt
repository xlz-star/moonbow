// 组件自带文字：字符串表的查找、整体替换，组件按所在位置的语言读取，切换语言后重画。

///|
fn zh() -> @i18n.Locale {
  @i18n.Locale::of("zh")
}

///|
/// 恢复内置的表，别的测试默认读它。
fn restore_strings(app : @ui.App) -> Unit {
  @kit.KitStrings::set_table(@kit.KitStringTable::builtin(), app)
}

///|
test "字符串表：内置英语、简体、繁体，按回退链查找，没有的语言用回退项" {
  let table = @kit.KitStringTable::builtin()
  assert_eq(table.tags(), ["en", "zh", "zh-Hant"])
  let ok = (tag : String) => table.lookup(@i18n.Locale::of(tag)).ok
  assert_eq(ok("en"), "OK")
  assert_eq(ok("en-GB"), "OK")
  assert_eq(ok("zh"), "确定")
  assert_eq(ok("zh-CN"), "确定")
  assert_eq(ok("zh-Hans-SG"), "确定")
  assert_eq(ok("zh-TW"), "確定")
  assert_eq(ok("zh-Hant-HK"), "確定")
  // 表里没有的语言：回退项（默认英语）
  assert_eq(ok("ja"), "OK")
  assert_eq(ok("ar-EG"), "OK")
  // 每种语言的每个字段都有内容
  for tag in table.tags() {
    let s = table.lookup(@i18n.Locale::of(tag))
    for
      text in [
        s.ok,
        s.cancel,
        s.select_placeholder,
        s.search_placeholder,
        s.untitled,
        s.empty,
        s.loading,
        s.no_results,
      ] {
      assert_false(text.is_empty())
    }
    assert_eq(s.weekdays.length(), 7)
  }
  // 日历表头来自 CLDR 的窄星期名，周日在前
  assert_eq(@kit.KitStrings::en().weekdays, ["S", "M", "T", "W", "T", "F", "S"])
  assert_eq(@kit.KitStrings::zh().weekdays, [
    "日", "一", "二", "三", "四", "五", "六",
  ])
}

///|
test "字符串表：插入新语言、替换回退项、删除条目" {
  let table = @kit.KitStringTable::builtin()
  table.insert("fr-CA", {
    ..@kit.KitStrings::en(),
    ok: "D'accord",
    cancel: "Annuler",
  })
  assert_eq(table.lookup(@i18n.Locale::of("fr-CA")).ok, "D'accord")
  // 地区变体没有自己的条目时用上级：这里 fr 没有，fr-CH 也回退
  assert_eq(table.lookup(@i18n.Locale::of("fr-CH")).ok, "OK")
  table.insert("fr", { ..@kit.KitStrings::en(), ok: "Valider", })
  assert_eq(table.lookup(@i18n.Locale::of("fr-CH")).ok, "Valider")
  assert_eq(table.lookup(@i18n.Locale::of("fr-CA")).ok, "D'accord")
  table.remove("fr-CA")
  assert_eq(table.lookup(@i18n.Locale::of("fr-CA")).ok, "Valider")
  table.set_fallback(@kit.KitStrings::zh())
  assert_eq(table.lookup(@i18n.Locale::of("ko")).ok, "确定")
  // 标签规范化：大小写和下划线不影响
  table.insert("PT_br", { ..@kit.KitStrings::en(), ok: "Confirmar", })
  assert_eq(table.lookup(@i18n.Locale::of("pt-BR")).ok, "Confirmar")
}

///|
/// 一个没有选中项的下拉框，占位文字取自字符串表。
fn placeholder_select(
  t : @testing.Tester,
) -> @ui.Entity[@kit.SelectState[String]] {
  let window = t.window()
  let app = t.app()
  let items = @kit.SearchableItem::of_strings(["A", "B"])
  let delegate = @kit.SearchableListDelegate::new(
    items_count=_ => items.length(),
    item=ix => if ix.row < items.length() { Some(items[ix.row]) } else { None },
    position=value => {
      items
      .search_by(item => item.value == value)
      .map(row => @kit.IndexPath::new(row))
    },
  )
  app.new_entity(cx => @kit.SelectState::new(delegate, None, window, cx))
}

///|
test "组件文字：下拉框的占位文字跟随界面语言，切换后重画" {
  kit_run(width=300.0, height=200.0, t => {
    let app = t.app()
    let select = placeholder_select(t)
    t.mount_element(() => {
      @ui.div().w(200.0).child(@kit.Select::new(select)).into_any()
    })
    |> ignore
    t.expect_one(@testing.by_text("Select…"))
    app.set_locale(zh())
    t.pump()
    t.expect_none(@testing.by_text("Select…"))
    t.expect_one(@testing.by_text("请选择"))
    app.set_locale(@i18n.Locale::of("zh-TW"))
    t.pump()
    t.expect_one(@testing.by_text("請選擇"))
    // 应用自己写的占位文字不受影响
    restore_strings(app)
  })
}

///|
test "组件文字：子树用 Div::locale 覆盖语言，同一屏里两种语言并存" {
  kit_run(width=300.0, height=300.0, t => {
    let app = t.app()
    let left = placeholder_select(t)
    let right = placeholder_select(t)
    t.mount_element(() => {
      @ui.div()
      .w(200.0)
      .child(@kit.Select::new(left))
      .child(@ui.div().locale(zh()).child(@kit.Select::new(right)))
      .into_any()
    })
    |> ignore
    t.expect_one(@testing.by_text("Select…"))
    t.expect_one(@testing.by_text("请选择"))
    // 应用语言换成繁体：覆盖的子树不变，外面的跟着变
    app.set_locale(@i18n.Locale::of("zh-Hant"))
    t.pump()
    t.expect_one(@testing.by_text("請選擇"))
    t.expect_one(@testing.by_text("请选择"))
    restore_strings(app)
  })
}

///|
test "组件文字：整体替换字符串表后重画，换回内置的表恢复" {
  kit_run(width=300.0, height=200.0, t => {
    let app = t.app()
    let select = placeholder_select(t)
    t.mount_element(() => {
      @ui.div().w(200.0).child(@kit.Select::new(select)).into_any()
    })
    |> ignore
    let table = @kit.KitStringTable::builtin()
    table.insert("en", {
      ..@kit.KitStrings::en(),
      select_placeholder: "Pick one",
    })
    @kit.KitStrings::set_table(table, app)
    t.pump()
    t.expect_one(@testing.by_text("Pick one"))
    restore_strings(app)
    t.pump()
    t.expect_one(@testing.by_text("Select…"))
  })
}

///|
test "组件文字：对话框的确定、取消按钮按语言显示，自己设置的文字优先" {
  dialog_run(h => {
    @kit.open_alert_dialog(h.window, (alert, _, _) => alert.title("T").confirm())
    |> ignore
    h.draw()
    h.t.expect_one(@testing.by_text("OK"))
    h.t.expect_one(@testing.by_text("Cancel"))
    h.app.set_locale(zh())
    h.draw()
    h.t.expect_one(@testing.by_text("确定"))
    h.t.expect_one(@testing.by_text("取消"))
    restore_strings(h.app)
  })
  dialog_run(h => {
    @kit.open_alert_dialog(h.window, (alert, _, _) => {
      alert.title("T").confirm().ok_text("好").cancel_text("不")
    })
    |> ignore
    h.draw()
    h.t.expect_one(@testing.by_text("好"))
    h.t.expect_one(@testing.by_text("不"))
    h.t.expect_none(@testing.by_text("OK"))
  })
}

///|
test "组件文字：列表没有数据时的空状态文字按语言显示" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window, _) = list_rig(t, list_probe([0]))
    t.expect_one(@testing.by_text("No data"))
    window.app().set_locale(zh())
    t.pump()
    t.expect_one(@testing.by_text("暂无数据"))
    restore_strings(window.app())
  })
}

///|
test "日期选择：星期表头和标题按语言写，周起始日重新排列表头" {
  let day = (@i18n.DateTime::new(2024, month=3, day=5).to_unix_millis() /
  86400000L).to_int()
  kit_run(width=300.0, height=300.0, t => {
    let window = t.window()
    let picker = @kit.DatePicker::new("dp", day, (_, _, _) => ())
    t.mount_element(() => picker.render(210.0, 24.0, window~).into_any())
    |> ignore
    // 英语：周一开头
    let texts = (finder : @testing.Finder) => t.count(finder)
    assert_eq(texts(@testing.by_text("M")), 1)
    assert_eq(texts(@testing.by_text("T")), 2)
    assert_eq(texts(@testing.by_text("S")), 2)
    t.app().set_locale(zh())
    t.pump()
    for name in ["一", "二", "三", "四", "五", "六", "日"] {
      t.expect_one(@testing.by_text(name))
    }
    restore_strings(t.app())
  })
  let picker = @kit.DatePicker::new("dp", day, (_, _, _) => ())
  let title = (tag : String) => picker.title(@i18n.Locale::of(tag))
  assert_eq(title("en"), "March 2024")
  assert_eq(title("zh"), "2024年3月")
  assert_eq(title("ja"), "2024年3月")
  assert_eq(title("ko"), "2024년 3월")
  assert_eq(title("de"), "März 2024")
  assert_eq(title("fr"), "mars 2024")
  assert_eq(title("ru"), "март 2024 г.")
  assert_eq(title("he"), "מרץ 2024")
}
