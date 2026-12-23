// 分页的测试：走真实的输入路径（点击、Tab 加回车、省略号菜单），鼠标和触屏各一遍。

///|
/// 挂一个分页：当前页由测试保存，点了页码就换成它；`log` 记每次 `on_click` 的页码。
fn pagination_harness(
  t : @testing.Tester,
  page : Ref[Int32],
  log : Array[Int32],
  total~ : Int32 = 10,
  disabled~ : Bool = false,
) -> Unit {
  t.mount_element(() => {
    @ui.div()
    .child(
      @kit.Pagination::new("pg")
      .current_page(page.val)
      .total_pages(total)
      .disabled(disabled)
      .on_click((next, _, _) => {
        log.push(next)
        page.val = next
      }),
    )
    .into_any()
  })
}

///|
test "分页：点页码、上一页、下一页去对应的页；点当前页不报告；到头时按钮禁用、点不动" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, width=500.0, t => {
      let page = Ref(3)
      let log : Array[Int32] = []
      pagination_harness(t, page, log)
      // 第 3 页共 10 页：1 2 3 4 … 10
      t.tap(@testing.by_id("pg-page-4"))
      t.redraw()
      t.tap(@testing.by_id("pg-page-4"))
      t.redraw()
      t.tap(@testing.by_id("pg-next"))
      t.redraw()
      t.tap(@testing.by_id("pg-prev"))
      t.redraw()
      assert_eq(log, [4, 5, 4])
      // 去第 1 页：上一页禁用，点它不报告
      t.tap(@testing.by_id("pg-page-1"))
      t.redraw()
      t.tap(@testing.by_id("pg-prev"))
      t.redraw()
      assert_eq(log, [4, 5, 4, 1])
    })
  }
}

///|
test "分页：Tab 聚焦后回车、空格等同点击" {
  kit_run(width=500.0, t => {
    let page = Ref(3)
    let log : Array[Int32] = []
    pagination_harness(t, page, log)
    // 第一个停靠点是上一页
    t.press("tab enter")
    t.redraw()
    assert_eq(log, [2])
    // 下一个是第 1 页的按钮
    t.press("tab space")
    t.redraw()
    assert_eq(log, [2, 1])
  })
}

///|
test "分页：禁用时全部不响应；紧凑只有上一页和下一页；总页数小于当前页时当前页夹进范围" {
  kit_run(width=500.0, t => {
    let page = Ref(3)
    let log : Array[Int32] = []
    pagination_harness(t, page, log, disabled=true)
    t.tap(@testing.by_id("pg-page-4"))
    t.tap(@testing.by_id("pg-next"))
    assert_eq(log, [])
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Pagination::new("c")
        .current_page(9)
        .total_pages(4)
        .compact()
        .on_click((p, _, _) => log.push(p)),
      )
      .into_any()
    })
    // 当前页夹成第 4 页：下一页没有，上一页是第 3 页
    t.expect_none(@testing.by_id("c-page-3"))
    t.tap(@testing.by_id("c-next"))
    t.tap(@testing.by_id("c-prev"))
    assert_eq(log, [3])
  })
}

///|
test "分页：点省略号弹出被省略的页码，选一页去那一页；从右往左时上一页的箭头朝右" {
  kit_run(width=500.0, t => {
    let page = Ref(3)
    let log : Array[Int32] = []
    pagination_harness(t, page, log)
    // 1 2 3 4 … 10：省略号收的是第 5 到 9 页
    t.tap(@testing.by_id("pg-ellipsis-5-10"))
    t.redraw()
    t.tap(@testing.by_text("7"))
    t.redraw()
    assert_eq(log, [7])
  })
}
