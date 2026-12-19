// 可搜索列表内部的白盒测试：高亮的匹配区间、适配器只在开了 `highlight_matches` 时才
// 按搜索词高亮每一行（移植自 gpui-kit 的 `adapter.rs` 测试）。

///|
test "匹配区间：不分大小写、互不重叠、按 UTF-16 偏移；搜索词为空或没有匹配时没有区间" {
  assert_eq(match_ranges("Rust Trust", "ru"), [(0, 2), (6, 8)])
  assert_eq(match_ranges("aaaa", "aa"), [(0, 2), (2, 4)])
  assert_eq(match_ranges("Rust", ""), [])
  assert_eq(match_ranges("Rust", "go"), [])
  // 搜索词比文字长、只匹配了开头
  assert_eq(match_ranges("ab", "abc"), [])
  // 中文和不在基本平面的字符：偏移按 UTF-16 单元算
  assert_eq(match_ranges("苹果和苹果", "苹果"), [(0, 2), (3, 5)])
  assert_eq(match_ranges("😀ab😀AB", "ab"), [(2, 4), (6, 8)])
}

///|
test "适配器：行只在开了 highlight_matches 时用搜索词高亮；搜索词去掉首尾空白" {
  kit_run(t => {
    let window = t.window()
    let log : Array[String?] = []
    let item = SearchableItem::new("Rust", "Rust")
      .with_render((_, _) => {
        log.push(None)
        @ui.text("Rust").into_any()
      })
      .with_render_highlighted((query, _, _) => {
        log.push(Some(query))
        @ui.text("Rust").into_any()
      })
    let delegate = SearchableListDelegate::from_array([item])
    let adapter = SearchableListAdapter::new(
      delegate,
      (_, _, _, _) => (),
      (_, _, _) => (),
      (_, _) => @ui.div().into_any(),
    )
    let list = t.app().new_entity(cx => ListState::new(adapter, window, cx))
    t.update(list, (state, cx) => {
      state.set_searchable(true, cx)
      let render_row = () => {
        ListDelegate::render_item(
          state.delegate(),
          IndexPath::new(0),
          window,
          cx,
        )
        |> ignore
      }
      state.set_query(" ru ", cx)
      render_row()
      state.delegate().highlight_matches = true
      render_row()
      state.set_query("", cx)
      render_row()
    })
    assert_eq(log, [None, Some("ru"), Some("")])
    // 改搜索词后的防抖定时器
    t.pump_and_settle()
  })
}

///|
test "菜单位置：第一次定位记下一侧，之后一直用它，关闭时忘掉" {
  let side = MenuSide::new()
  assert_false(side.is_above())
  side.side = Some(Top)
  assert_true(side.is_above())
  side.reset()
  assert_false(side.is_above())
  side.side = Some(Bottom)
  assert_false(side.is_above())
}
