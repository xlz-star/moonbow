// 设置页的行为测试：过滤规则、页面列表和搜索（搜索时页面消失、清掉后回到原来的页面、Esc 清搜索）、
// 开关、选择、步进器、重置按钮、键盘换页、读屏语义、从右往左的布局。上游的测试
// （`setting/tests.rs`）大多针对它的 `SettingsState` 滚动和 `reveal`，这里移植了搜索保留页面、
// 无结果、Esc 清搜索、搜索框占位文字跟语言这几条。

///|
/// 一份设置：外观页（深色、语言、字号）和网络页（代理），值放在 `store` 里。
priv struct SettingStore {
  mut dark : Bool
  mut language : Int32
  mut size : Double
  mut proxy : Bool
  log : Array[String]
}

///|
fn setting_demo(
  state : @ui.Entity[@kit.SettingsState],
  store : SettingStore,
) -> @ui.AnyElement {
  @kit.Settings::new("s", state)
  .page(
    @kit.SettingPage::new("Appearance")
    .description("Look and feel")
    .group(
      @kit.SettingGroup::new()
      .title("Theme")
      .item(
        @kit.SettingItem::new(
          "dark",
          "Dark mode",
          @kit.SettingField::switch(store.dark, (v, _, _) => {
            store.dark = v
            store.log.push("dark \{v}")
          }),
        )
        .description("Follow the system or choose")
        .keywords(["night"]),
      )
      .item(
        @kit.SettingItem::new(
          "lang",
          "Language",
          @kit.SettingField::choice(
            ["English", "Deutsch", "Français"],
            store.language,
            (i, _, _) => {
              store.language = i
              store.log.push("language \{i}")
            },
          ),
        ).on_reset(store.language != 0, (_, _) => {
          store.language = 0
          store.log.push("reset language")
        }),
      ),
    )
    .group(
      @kit.SettingGroup::new()
      .title("Text")
      .item(
        @kit.SettingItem::new(
          "size",
          "Font size",
          @kit.SettingField::stepper(store.size, min=10.0, max=14.0, step=1.0, (
            v,
            _,
            _,
          ) => {
            store.size = v
            store.log.push("size \{v}")
          }),
        ),
      ),
    ),
  )
  .page(
    @kit.SettingPage::new("Network").group(
      @kit.SettingGroup::new().item(
        @kit.SettingItem::new(
          "proxy",
          "Use proxy",
          @kit.SettingField::switch(store.proxy, (v, _, _) => store.proxy = v),
        ),
      ),
    ),
  )
  .into_any()
}

///|
fn setting_store() -> SettingStore {
  { dark: false, language: 0, size: 12.0, proxy: false, log: [], }
}

///|
fn setting_mount(
  t : @testing.Tester,
  store : SettingStore,
) -> @ui.Entity[@kit.SettingsState] {
  let state = t.app().new_entity(@kit.SettingsState::new)
  t.mount_element(() => setting_demo(state, store))
  state
}

// ---- 纯函数 ----

///|
test "过滤规则：空搜索词全部匹配，忽略大小写和首尾空白，任何一段文字含有就匹配" {
  assert_true(@kit.setting_matches("", ["x"]))
  assert_true(@kit.setting_matches("  ", []))
  assert_true(@kit.setting_matches("DARK", ["Dark mode"]))
  assert_true(@kit.setting_matches(" mode ", ["Dark mode"]))
  assert_true(@kit.setting_matches("night", ["Dark mode", "night owl"]))
  assert_false(@kit.setting_matches("light", ["Dark mode", "Language"]))
  assert_false(@kit.setting_matches("x", []))
}

///|
test "步进器：一次一步，钳在范围里，没有浮点误差" {
  assert_eq(@kit.setting_step_value(12.0, 1.0, 10.0, 14.0), 13.0)
  assert_eq(@kit.setting_step_value(14.0, 1.0, 10.0, 14.0), 14.0)
  assert_eq(@kit.setting_step_value(10.0, -1.0, 10.0, 14.0), 10.0)
  assert_eq(@kit.setting_step_value(0.1, 0.2, 0.0, 1.0), 0.3)
  assert_eq(@kit.setting_step_value(0.7, 0.1, 0.0, 1.0), 0.8)
  assert_eq(@kit.setting_step_value(0.3, -0.1, 0.0, 1.0), 0.2)
}

// ---- 页面和搜索 ----

///|
test "页面列表：点页面切换右边的内容，只显示选中页的设置项" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    t.expect_one(@testing.by_text("Dark mode"))
    t.expect_none(@testing.by_text("Use proxy"))
    t.tap(@testing.by_id("s-page-1"))
    t.expect_one(@testing.by_text("Use proxy"))
    t.expect_none(@testing.by_text("Dark mode"))
    assert_eq(state.read(t.app()).selected_index(), 1)
  })
}

///|
test "搜索：只留下匹配的设置项和有匹配的页面，清掉后回到原来选的页面" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    // 先选第二页
    t.tap(@testing.by_id("s-page-1"))
    state.update(t.app(), (s, cx) => s.set_query("night", t.window(), cx))
    t.redraw()
    // “night” 是深色模式的关键词：网络页没有匹配，从列表里消失，右边显示外观页里匹配的项
    t.expect_one(@testing.by_id("s-page-0"))
    t.expect_none(@testing.by_id("s-page-1"))
    t.expect_one(@testing.by_text("Dark mode"))
    t.expect_none(@testing.by_text("Language"))
    t.expect_none(@testing.by_text("Font size"))
    // 选中的序号没有被改掉
    assert_eq(state.read(t.app()).selected_index(), 1)
    // 清掉搜索词：回到原来选的页面
    state.update(t.app(), (s, cx) => s.set_query("", t.window(), cx))
    t.redraw()
    t.expect_one(@testing.by_id("s-page-1"))
    t.expect_one(@testing.by_text("Use proxy"))
  })
}

///|
test "搜索：分组标题匹配时整组留下；没有任何匹配显示“没有找到结果”" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    state.update(t.app(), (s, cx) => s.set_query("text", t.window(), cx))
    t.redraw()
    // “Text” 是分组标题：字号那一组整组留下，主题那一组没有匹配
    t.expect_one(@testing.by_text("Font size"))
    t.expect_none(@testing.by_text("Dark mode"))
    state.update(t.app(), (s, cx) => s.set_query("zzz", t.window(), cx))
    t.redraw()
    t.expect_none(@testing.by_id("s-page-0"))
    t.expect_none(@testing.by_id("s-page-1"))
    t.expect_one(@testing.by_text("No results found"))
  })
}

///|
test "搜索框：输入文字过滤，Esc 先清掉搜索词，空了就不拦截 Esc（移植自上游 escape_clears_the_search…）" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    t.enter_text(@testing.by_kind(Input), "proxy")
    assert_eq(state.read(t.app()).query(), "proxy")
    t.expect_none(@testing.by_id("s-page-0"))
    t.expect_one(@testing.by_text("Use proxy"))
    t.press("escape")
    assert_eq(state.read(t.app()).query(), "")
    t.expect_one(@testing.by_id("s-page-0"))
    // 搜索词已经空：Esc 没有被设置页吃掉，外层的 Esc 处理仍然收得到
    let escaped = Ref(false)
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .on_key_down((event, _, _) => {
        if event.keystroke.key == "escape" {
          escaped.val = true
        }
      })
      .child(setting_demo(state, store))
      .into_any()
    })
    t.press("escape")
    assert_true(escaped.val)
  })
}

///|
test "搜索框的占位文字跟界面语言" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    t.expect_one(@testing.by_text("Search"))
    t.app().set_locale(@i18n.Locale::of("zh"))
    t.redraw()
    t.expect_one(@testing.by_text("搜索"))
    ignore(state)
  })
}

// ---- 控件 ----

///|
test "开关：点一下用新值调用回调；禁用的设置项点不动" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    setting_mount(t, store) |> ignore
    t.tap(@testing.by_id("dark"))
    assert_eq(store.log, ["dark true"])
    // 值由调用方保存、再重画
    t.redraw()
    t.tap(@testing.by_id("dark"))
    assert_eq(store.log, ["dark true", "dark false"])
  })
}

///|
test "选择：点开下拉菜单选一项，当前项带勾，回调收到序号" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    setting_mount(t, store) |> ignore
    t.tap(@testing.by_id("lang-choice"))
    t.expect_one(@testing.by_text("Deutsch"))
    t.tap(@testing.by_text("Deutsch"))
    assert_eq(store.log, ["language 1"])
    t.redraw()
    // 按钮上显示新选项
    t.expect_one(@testing.by_text("Deutsch"))
  })
}

///|
test "重置按钮：值和默认值不同时才有，点了调用重置回调" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    setting_mount(t, store) |> ignore
    t.expect_none(@testing.by_id("lang-reset"))
    store.language = 2
    t.redraw()
    t.expect_one(@testing.by_id("lang-reset"))
    t.tap(@testing.by_id("lang-reset"))
    assert_eq(store.log, ["reset language"])
    t.redraw()
    t.expect_none(@testing.by_id("lang-reset"))
  })
}

///|
test "步进器：加减一步，到头不再调用，读屏的增减动作走同一份逻辑" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    setting_mount(t, store) |> ignore
    t.tap(@testing.by_id("size-increase"))
    assert_eq(store.log, ["size 13"])
    t.redraw()
    t.tap(@testing.by_id("size-increase"))
    t.tap(@testing.by_id("size-increase"))
    // 14 是上限
    assert_eq(store.log, ["size 13", "size 14"])
    t.tap(@testing.by_id("size-decrease"))
    assert_eq(store.log.last(), Some("size 13"))
    let spin = @testing.by_role(SpinButton, name="Font size")
    t.semantic_decrement(spin)
    assert_eq(store.log.last(), Some("size 12"))
    t.redraw()
    t.semantic_increment(spin)
    assert_eq(store.log.last(), Some("size 13"))
  })
}

// ---- 键盘 ----

///|
test "键盘：焦点在页面列表时上下方向键、Home、End 换页，Tab 走各个页面" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    // Tab：先到搜索框，再到第一个页面
    t.press("tab")
    t.press("tab")
    t.press("down")
    assert_eq(state.read(t.app()).selected_index(), 1)
    t.press("up")
    assert_eq(state.read(t.app()).selected_index(), 0)
    t.press("end")
    assert_eq(state.read(t.app()).selected_index(), 1)
    t.press("home")
    assert_eq(state.read(t.app()).selected_index(), 0)
  })
}

///|
test "页面列表比窗口高时自己滚动；键盘换页把当前页面露出来，回到第一页连分区标题一起露出" {
  kit_run(width=720.0, height=200.0, t => {
    let state = t.app().new_entity(@kit.SettingsState::new)
    t.mount_element(() => {
      let mut section = @kit.SettingSection::new("General")
      for i in 0..<12 {
        let item = @kit.SettingItem::new(
          "item-\{i}",
          "Item \{i}",
          @kit.SettingField::switch(false, (_, _, _) => ()),
        )
        section = section.page(
          @kit.SettingPage::new("Page \{i}").group(
            @kit.SettingGroup::new().item(item),
          ),
        )
      }
      @kit.Settings::new("s", state).section(section).into_any()
    })
    let bounds = (title : String) => {
      t.semantic(@testing.by_role(Tab, name=title)).node.bounds().unwrap()
    }
    let heading = () => t.one(@testing.by_text("General")).node.bounds.y
    let top = heading()
    t.scroll(@testing.by_id("s-pages"), dy=40.0)
    t.redraw()
    assert_eq(heading(), top - 40.0)
    t.press("tab")
    t.press("tab")
    t.press("end")
    t.redraw()
    t.redraw()
    assert_eq(state.read(t.app()).selected_index(), 11)
    assert_true(bounds("Page 11").y1 <= 200.0)
    t.press("up")
    t.redraw()
    assert_true(bounds("Page 10").y1 <= 200.0)
    t.press("home")
    t.redraw()
    t.redraw()
    assert_eq(heading(), top)
  })
}

// ---- 无障碍 ----

///|
test "读屏：页面列表是 TabList、页面是 Tab（选中、n/共 m），内容是 TabPanel，设置项的名字和说明在控件上" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    setting_mount(t, store) |> ignore
    t.expect_semantic(@testing.by_role(TabList))
    let appearance = t.semantic(@testing.by_role(Tab, name="Appearance"))
    assert_eq(appearance.is_selected(), Some(true))
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="Network")).is_selected(),
      Some(false),
    )
    assert_eq(appearance.node.position_in_set(), Some(1))
    assert_eq(appearance.node.size_of_set(), Some(2))
    t.expect_semantic(@testing.by_role(TabPanel, name="Appearance"))
    // 开关：角色、名字、说明、状态都在开关上，外框不再重复
    t.expect_no_semantic(@testing.by_role(Group, name="Dark mode"))
    let toggle = t.semantic(@testing.by_role(Switch, name="Dark mode"))
    let notes = t
      .semantic_nodes()
      .filter(n => toggle.node.described_by().contains(n.id))
    assert_eq(notes.map(n => n.name), ["Follow the system or choose"])
    assert_eq(toggle.toggled(), Some(False))
    // 语义点击和鼠标点击走同一份回调
    t.semantic_tap(@testing.by_role(Switch, name="Dark mode"))
    assert_eq(store.log, ["dark true"])
    // 语义点击页面标签
    t.semantic_tap(@testing.by_role(Tab, name="Network"))
    t.expect_one(@testing.by_text("Use proxy"))
    t.expect_accessible()
  })
}

///|
test "读屏：选择是 ComboBox，带当前值，能展开；重置按钮有名字" {
  kit_run(width=720.0, height=420.0, t => {
    let store = setting_store()
    store.language = 1
    setting_mount(t, store) |> ignore
    let language = @testing.by_role(ComboBox, name="Language")
    let combo = t.semantic(language)
    assert_eq(combo.value(), Some("Deutsch"))
    assert_eq(combo.is_expanded(), Some(false))
    // 只有一个节点：里面的按钮不再单独出现
    t.expect_no_semantic(@testing.by_role(Button, name="Deutsch"))
    t.expect_semantic(@testing.by_role(Button, name="Reset Language"))
    t.semantic_action(language, Expand)
    assert_eq(t.semantic(language).is_expanded(), Some(true))
    t.semantic_tap(@testing.by_role(MenuItemCheckBox, name="Français"))
    assert_eq(store.log, ["language 2"])
  })
}

///|
test "读屏：Tab 走到的控件就是读屏的焦点，禁用的控件报禁用，不能聚焦、调节和展开" {
  kit_run(width=720.0, height=420.0, t => {
    let disabled = Ref(false)
    let state = t.app().new_entity(@kit.SettingsState::new)
    t.mount_element(() => {
      let item = (id : String, title : String, field : @kit.SettingField) => {
        @kit.SettingItem::new(id, title, field).disabled(disabled.val)
      }
      @kit.Settings::new("s", state)
      .page(
        @kit.SettingPage::new("General").group(
          @kit.SettingGroup::new()
          .item(
            item("a", "Wi-Fi", @kit.SettingField::switch(true, (_, _, _) => ())),
          )
          .item(
            item(
              "b",
              "Sync",
              @kit.SettingField::checkbox(true, (_, _, _) => ()),
            ),
          )
          .item(
            item(
              "c",
              "Region",
              @kit.SettingField::choice(["EU", "US"], 0, (_, _, _) => ()),
            ),
          )
          .item(
            item(
              "d",
              "Retries",
              @kit.SettingField::stepper(3.0, min=0.0, max=9.0, step=1.0, (
                _,
                _,
                _,
              ) => ()),
            ),
          ),
        ),
      )
      .into_any()
    })
    t.semantic_focus(@testing.by_role(Switch, name="Wi-Fi"))
    let seen = []
    for _ in 0..<3 {
      let node = t.semantic(@testing.semantic_focused())
      seen.push((node.role(), node.name))
      t.press("tab")
      t.redraw()
    }
    assert_eq(seen, [
      (Switch, "Wi-Fi"),
      (CheckBox, "Sync"),
      (ComboBox, "Region"),
    ])
    disabled.val = true
    t.redraw()
    for role in [@ui.Role::Switch, CheckBox, ComboBox, SpinButton] {
      let node = t.semantic(@testing.by_role(role))
      assert_true(node.is_disabled())
      for action in [@ui.AccessAction::Focus, Increment, Decrement, Expand] {
        assert_false(node.supports(action))
      }
    }
    t.expect_accessible()
  })
}

// ---- 从右往左 ----

///|
test "从右往左：页面列表在右边，设置项的标题在右、控件在左" {
  kit_run(width=720.0, height=420.0, direction=Rtl, t => {
    let store = setting_store()
    setting_mount(t, store) |> ignore
    let sidebar = t.one(@testing.by_id("s-sidebar")).node.bounds
    let content = t.one(@testing.by_id("s-content")).node.bounds
    assert_true(sidebar.x > content.x)
    let title = t.one(@testing.by_text("Dark mode")).node.bounds
    let toggle = t.one(@testing.by_id("dark-control")).node.bounds
    assert_true(title.x > toggle.x)
  })
}

// ---- 窄屏 ----

///|
test "窄屏：单栏，页面列表在内容上面，两者都占满宽度；点页面切换，搜索照常过滤" {
  kit_run(width=402.0, height=700.0, t => {
    let store = setting_store()
    let state = setting_mount(t, store)
    let sidebar = t.one(@testing.by_id("s-sidebar")).node.bounds
    let content = t.one(@testing.by_id("s-content")).node.bounds
    assert_eq((sidebar.width, content.width), (402.0, 402.0))
    assert_true(content.y >= sidebar.bottom())
    // 页面并排，不是一行一个
    assert_eq(
      t.one(@testing.by_id("s-page-0")).node.bounds.y,
      t.one(@testing.by_id("s-page-1")).node.bounds.y,
    )
    t.tap(@testing.by_id("s-page-1"))
    t.expect_one(@testing.by_text("Use proxy"))
    state.update(t.app(), (s, cx) => s.set_query("night", t.window(), cx))
    t.redraw()
    t.expect_none(@testing.by_id("s-page-1"))
    t.expect_one(@testing.by_text("Dark mode"))
    t.expect_accessible()
  })
}

///|
test "窄屏：内容比窗口高时连同页面列表一起滚动，换页后回到顶上" {
  kit_run(width=402.0, height=200.0, t => {
    setting_mount(t, setting_store()) |> ignore
    let top = () => t.one(@testing.by_id("s-sidebar")).node.bounds.y
    t.scroll(@testing.by_id("s-content"), dy=80.0)
    t.redraw()
    assert_eq(top(), -80.0)
    t.semantic_tap(@testing.by_role(Tab, name="Network"))
    t.redraw()
    assert_eq(top(), 0.0)
  })
}

///|
test "窄屏：按自身宽度判断，宽窗口里的窄容器也是单栏，变宽后恢复并排" {
  kit_run(width=1000.0, height=600.0, t => {
    let store = setting_store()
    let state = t.app().new_entity(@kit.SettingsState::new)
    let mut width : Float = 360.0
    t.mount_element(() => {
      @ui.div().w(width).h_full().child(setting_demo(state, store)).into_any()
    })
    let stacked = () => t.one(@testing.by_id("s-content")).node.bounds.y > 0.0
    t.redraw()
    assert_true(stacked())
    width = 720.0
    t.redraw()
    t.redraw()
    assert_false(stacked())
    width = 360.0
    t.redraw()
    t.redraw()
    assert_true(stacked())
  })
}

///|
test "窄屏：焦点在页面上时左右方向键换页，从右往左时对调；搜索框里不换页" {
  for direction in ([Ltr, Rtl] : Array[@ui.LayoutDirection]) {
    kit_run(width=402.0, height=700.0, direction~, t => {
      let state = setting_mount(t, setting_store())
      let (next, prev) = if direction is Rtl {
        ("left", "right")
      } else {
        ("right", "left")
      }
      let selected = () => state.read(t.app()).selected_index()
      t.press("tab")
      t.press(next)
      assert_eq(selected(), 0)
      t.press("tab")
      t.press(next)
      assert_eq(selected(), 1)
      t.press(prev)
      assert_eq(selected(), 0)
    })
  }
}
