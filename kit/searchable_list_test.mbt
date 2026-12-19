// 可搜索列表的数据和选中状态的测试：内存数据的筛选（移植自 gpui-kit 的 `vec.rs` 测试）、
// 委托的默认实现、共用状态里选中项的增删。

///|
fn vec_path(section : Int32, row : Int32) -> @kit.IndexPath {
  { section, row, column: 0, }
}

///|
fn vec_titles(
  delegate : @kit.SearchableListDelegate[String],
  section : Int32,
) -> Array[String] {
  Array::makei((delegate.items_count)(section), row => {
    match (delegate.item)(vec_path(section, row)) {
      Some(item) => item.title
      None => "?"
    }
  })
}

///|
test "可搜索数据：筛选后的行对应原来的项，按值查位置只看筛选后的视图，push 同时进完整列表和视图" {
  kit_run(width=300.0, height=200.0, t => {
    let window = t.window()
    let app = window.app()
    let items = @kit.SearchableVec::new(
      @kit.SearchableItem::of_strings(["Rust", "Go", "Ruby"]),
    )
    let delegate = items.delegate()
    (delegate.perform_search)("ru", window, app)
    assert_eq((delegate.items_count)(0), 2)
    assert_eq(vec_titles(delegate, 0), ["Rust", "Ruby"])
    assert_eq(
      (delegate.item)(vec_path(0, 1)).map(item => item.value),
      Some("Ruby"),
    )
    assert_eq((delegate.position)("Ruby"), Some(vec_path(0, 1)))
    assert_eq((delegate.position)("Go"), None)
    items.push(@kit.SearchableItem::of("Rune"))
    assert_eq(
      (delegate.item)(vec_path(0, 2)).map(item => item.value),
      Some("Rune"),
    )
    (delegate.perform_search)("", window, app)
    assert_eq((delegate.items_count)(0), 4)
  })
}

///|
test "分组数据：筛选保留匹配的行；标题匹配的组保留但只留匹配的行；按值查位置带分区" {
  kit_run(width=300.0, height=200.0, t => {
    let window = t.window()
    let app = window.app()
    let groups = @kit.SearchableGroups::new([
      @kit.SearchableGroup::new("Fruits").with_items(
        @kit.SearchableItem::of_strings(["Apple", "Banana"]),
      ),
      @kit.SearchableGroup::new("Berries").with_items(
        @kit.SearchableItem::of_strings(["Blueberry", "Cranberry"]),
      ),
      @kit.SearchableGroup::new("Nuts").with_items(
        @kit.SearchableItem::of_strings(["Almond"]),
      ),
    ])
    let delegate = groups.delegate()
    (delegate.perform_search)("cran", window, app)
    assert_eq((delegate.sections_count)(app), 1)
    assert_eq((delegate.items_count)(0), 1)
    assert_eq(
      (delegate.item)(vec_path(0, 0)).map(item => item.value),
      Some("Cranberry"),
    )
    assert_eq((delegate.position)("Cranberry"), Some(vec_path(0, 0)))
    assert_eq((delegate.position)("Blueberry"), None)
    // 标题匹配：保留这一组，但没有一行匹配
    (delegate.perform_search)("nuts", window, app)
    assert_eq((delegate.sections_count)(app), 1)
    assert_eq((delegate.items_count)(0), 0)
    (delegate.perform_search)("b", window, app)
    assert_eq((delegate.sections_count)(app), 2)
    assert_eq((delegate.items_count)(1), 2)
    assert_eq((delegate.position)("Cranberry"), Some(vec_path(1, 1)))
    // 分区头是组的标题
    assert_eq((delegate.section)(0), Some("Fruits"))
    assert_eq((delegate.section)(1), Some("Berries"))
    assert_eq((delegate.section)(2), None)
  })
}

///|
test "可搜索数据：不筛选的数组委托搜索后不变；自定义匹配、禁用、标题" {
  kit_run(width=300.0, height=200.0, t => {
    let window = t.window()
    let app = window.app()
    let delegate = @kit.SearchableListDelegate::from_array(
      @kit.SearchableItem::of_strings(["Rust", "Go"]),
    )
    (delegate.perform_search)("zzz", window, app)
    assert_eq((delegate.items_count)(0), 2)
    assert_eq((delegate.position)("Go"), Some(vec_path(0, 1)))
    let item = @kit.SearchableItem::new(7, "七").disabled(true)
    assert_true(item.disabled)
    assert_eq(item.value, 7)
    assert_true(@kit.SearchableItem::new(1, "Apple").matches("PPL"))
    assert_false(@kit.SearchableItem::new(1, "Apple").matches("pear"))
    let custom = @kit.SearchableItem::new(1, "Apple").with_matches(query => {
      query == "苹果"
    })
    assert_true(custom.matches("苹果"))
    assert_false(custom.matches("apple"))
  })
}

///|
test "委托的默认实现：对勾看值是否在选中里，禁用看 disabled，选中变化按值应用" {
  kit_run(width=300.0, height=200.0, t => {
    let window = t.window()
    let app = window.app()
    let items = @kit.SearchableItem::of_strings(["a", "b", "c"])
    items[2] = items[2].disabled(true)
    let delegate = @kit.SearchableListDelegate::from_array(items)
    let selection = [(vec_path(0, 0), items[0])]
    assert_true(
      (delegate.is_item_checked)(vec_path(0, 0), items[0], selection, app),
    )
    assert_false(
      (delegate.is_item_checked)(vec_path(0, 1), items[1], selection, app),
    )
    assert_true((delegate.is_item_enabled)(vec_path(0, 1), items[1], app))
    assert_false((delegate.is_item_enabled)(vec_path(0, 2), items[2], app))
    // 单选的变化：先取消全部再选这一项
    (delegate.on_will_change)(selection, [
      Deselect(index=vec_path(0, 0)),
      Select(index=vec_path(0, 1)),
    ])
    assert_eq(selection.map(entry => entry.1.value), ["b"])
    // 已经选了的值再选不重复；取消不在选中里的位置什么也不剩
    (delegate.on_will_change)(selection, [Select(index=vec_path(0, 1))])
    assert_eq(selection.length(), 1)
    (delegate.on_will_change)(selection, [Deselect(index=vec_path(0, 1))])
    assert_eq(selection.length(), 0)
    ignore(window)
  })
}

///|
test "共用状态：选中项的增、删、整体替换，按位置去重；快照和选中分开同步" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["a", "b", "c", "d"]))
    let state = rig.select.read(rig.app).list_state()
    assert_eq(state.selection().length(), 0)
    assert_true(state.add_selected_index(vec_path(0, 1), rig.app))
    // 同一位置不重复加
    assert_false(state.add_selected_index(vec_path(0, 1), rig.app))
    // 不存在的位置加不进去
    assert_false(state.add_selected_index(vec_path(0, 9), rig.app))
    state.add_by_item(vec_path(0, 3), @kit.SearchableItem::of("d"))
    assert_eq(state.selected_values(), ["b", "d"])
    assert_true(state.remove_selected_index(vec_path(0, 1)))
    assert_false(state.remove_selected_index(vec_path(0, 1)))
    assert_eq(state.selected_values(), ["d"])
    state.set_selected_indices(
      [vec_path(0, 0), vec_path(0, 2), vec_path(0, 8)],
      rig.app,
    )
    assert_eq(state.selected_values(), ["a", "c"])
    // 快照要显式同步
    let adapter = rig.select.read(rig.app).list().read(rig.app).delegate()
    assert_eq(adapter.selection_snapshot().length(), 0)
    state.sync_snapshot(rig.app)
    assert_eq(adapter.selection_snapshot().map(entry => entry.1.value), [
      "a", "c",
    ])
    assert_false(state.is_open())
  })
}

///|
test "高亮：文字里等于搜索词的每一段（不分大小写）用主题的高亮色画出来" {
  kit_run(t => {
    let highlight = @kit.Theme::global().colors.list_highlight_foreground
    let query = Ref("")
    t.mount_element(() => {
      @ui.div()
      .w(200.0)
      .child(@kit.highlight_matches("Rust Trust", query.val))
      .into_any()
    })
    // 方块测试字体给每个字画一个字形
    let count = (text : String) => {
      query.val = text
      t.redraw()
      let mut colored = 0
      for sprite in t.window().scene().sprites() {
        if near(sprite.color, highlight) {
          colored += 1
        }
      }
      colored
    }
    // “Ru”“Tru”里的 R、u、r、u 四个字用了高亮色；没有匹配或搜索词为空时一个也没有
    assert_eq(count("ru"), 4)
    assert_eq(count("RU"), 4)
    assert_eq(count("go"), 0)
    assert_eq(count(""), 0)
  })
}
