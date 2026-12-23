// 读屏语义：数据类组件（下拉框、组合框、列表、表格、标签栏、折叠面板、日期选择、
// 树、命令面板、可滚动容器）。
//
// 用 `by_role(..., name=...)` 只靠读屏看得到的东西找节点，断言角色、状态、位置，再用
// 语义动作走和鼠标、键盘同一份回调改变状态。

// ---------------------------------------------------------------------------
// 下拉框、组合框
// ---------------------------------------------------------------------------

///|
test "读屏：下拉框是带弹出列表的组合框，值是当前选项；展开、选一项走真实的确认路径" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["苹果", "香蕉", "樱桃"]),
      selected=Some(sel_path(0, 1)),
      configure=s => s.a11y_label("水果"),
    )
    let combo = t.semantic(@testing.by_role(ComboBox, name="水果"))
    assert_eq(combo.value(), Some("香蕉"))
    assert_eq(combo.is_expanded(), Some(false))
    assert_eq(combo.node.has_popup(), Some(Listbox))
    assert_true(combo.supports(Expand))
    // 触发框里显示的文字就是值，不再单独出现
    t.expect_no_semantic(@testing.by_role(Label, name="香蕉"))
    t.expect_no_semantic(@testing.by_role(ListBox))
    t.semantic_action(@testing.by_role(ComboBox, name="水果"), Expand)
    t.pump(ms=400.0)
    t.redraw()
    assert_true(rig.select.read(rig.app).is_open())
    assert_eq(
      t.semantic(@testing.by_role(ComboBox, name="水果")).is_expanded(),
      Some(true),
    )
    t.expect_semantic(@testing.by_role(ListBox, name="水果"))
    assert_eq(t.count_semantics(@testing.by_role(ListBoxOption)), 3)
    // 选项：第几项、共几项；对勾那一项是选中的值
    let banana = t.semantic(@testing.by_role(ListBoxOption, name="香蕉"))
    assert_eq(banana.is_selected(), Some(true))
    assert_eq(banana.node.position_in_set(), Some(2))
    assert_eq(banana.node.size_of_set(), Some(3))
    let cherry = t.semantic(@testing.by_role(ListBoxOption, name="樱桃"))
    assert_eq(cherry.is_selected(), Some(false))
    assert_eq(cherry.node.position_in_set(), Some(3))
    // 语义点击选项：和鼠标点一样确认、关闭
    t.semantic_tap(@testing.by_role(ListBoxOption, name="樱桃"))
    t.pump(ms=400.0)
    t.redraw()
    assert_eq(rig.events, ["confirm 樱桃", "dismiss"])
    assert_eq(sel_value(rig), Some("樱桃"))
    let closed = t.semantic(@testing.by_role(ComboBox, name="水果"))
    assert_eq(closed.value(), Some("樱桃"))
    assert_eq(closed.is_expanded(), Some(false))
    t.expect_no_semantic(@testing.by_role(ListBoxOption))
  })
}

///|
test "读屏：下拉框收起走 Esc 同一条路径；禁用的下拉框读得到但展开不了；没选时值是占位文字" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["a", "b"]), configure=s => {
      s.a11y_label("字母").placeholder("请挑一个")
    })
    assert_eq(
      t.semantic(@testing.by_role(ComboBox, name="字母")).value(),
      Some("请挑一个"),
    )
    t.semantic_action(@testing.by_role(ComboBox, name="字母"), Expand)
    t.pump(ms=400.0)
    t.redraw()
    assert_true(rig.select.read(rig.app).is_open())
    t.semantic_action(@testing.by_role(ComboBox, name="字母"), Collapse)
    t.pump(ms=400.0)
    t.redraw()
    assert_false(rig.select.read(rig.app).is_open())
    // 取消不提交
    assert_eq(sel_value(rig), None)
  })
  kit_run(width=300.0, height=400.0, t => {
    let rig = sel_rig(t, sel_items(["a", "b"]), disabled=true, configure=s => {
      s.a11y_label("锁")
    })
    let combo = t.semantic(@testing.by_role(ComboBox, name="锁"))
    assert_true(combo.is_disabled())
    assert_false(combo.supports(Expand))
    assert_false(rig.select.read(rig.app).is_open())
  })
}

///|
test "读屏：可清除的下拉框里清除按钮有名字，语义点击清空选中" {
  kit_run(width=300.0, height=400.0, t => {
    let rig = sel_rig(
      t,
      sel_items(["a", "b"]),
      selected=Some(sel_path(0, 0)),
      cleanable=true,
      configure=s => s.a11y_label("字母"),
    )
    t.semantic_tap(@testing.by_role(Button, name="Clear"))
    assert_eq(rig.events, ["clear"])
    assert_eq(sel_value(rig), None)
    t.expect_accessible()
  })
}

///|
test "读屏：组合框多选，值是选中项的标题，选项报选中；语义点击切换，收起时提交" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = cmb_rig(
      t,
      cmb_delegate(["React", "Vue", "Angular"]),
      selected=[cmb_path(0)],
      multiple=true,
      configure=c => c.a11y_label("框架"),
    )
    let combo = t.semantic(@testing.by_role(ComboBox, name="框架"))
    assert_eq(combo.value(), Some("React"))
    assert_eq(combo.is_expanded(), Some(false))
    t.semantic_action(@testing.by_role(ComboBox, name="框架"), Expand)
    cmb_settle(rig)
    assert_true(cmb_open(rig))
    assert_eq(t.count_semantics(@testing.by_role(ListBoxOption)), 3)
    assert_eq(
      t.semantic(@testing.by_role(ListBoxOption, name="Vue")).is_selected(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(ListBoxOption, name="Vue"))
    cmb_settle(rig)
    // 多选点选项不关闭，选中的项都报选中，值是用逗号连起来的标题
    assert_true(cmb_open(rig))
    assert_eq(cmb_values(rig), ["React", "Vue"])
    assert_eq(
      t.semantic(@testing.by_role(ListBoxOption, name="Vue")).is_selected(),
      Some(true),
    )
    assert_eq(
      t.semantic(@testing.by_role(ComboBox, name="框架")).value(),
      Some("React, Vue"),
    )
    t.semantic_action(@testing.by_role(ComboBox, name="框架"), Collapse)
    cmb_settle(rig)
    assert_false(cmb_open(rig))
    assert_eq(rig.events.last(), Some("confirm React,Vue"))
  })
}

///|
test "读屏：组合框没选时用占位文字当名字，可清除时清除按钮有名字，禁用时不能展开" {
  kit_run(width=300.0, height=400.0, t => {
    let rig = cmb_rig(
      t,
      cmb_delegate(["a", "b"]),
      selected=[cmb_path(1)],
      cleanable=true,
    )
    // 没设名字：占位文字当名字
    let combo = t.semantic(@testing.by_role(ComboBox, name="选几个"))
    assert_eq(combo.value(), Some("b"))
    t.semantic_tap(@testing.by_role(Button, name="Clear"))
    assert_eq(cmb_values(rig), [])
    assert_eq(
      t.semantic(@testing.by_role(ComboBox, name="选几个")).value(),
      None,
    )
  })
  kit_run(width=300.0, height=400.0, t => {
    let rig = cmb_rig(t, cmb_delegate(["a"]), disabled=true)
    let combo = t.semantic(@testing.by_role(ComboBox))
    assert_true(combo.is_disabled())
    assert_false(combo.supports(Expand))
    assert_false(cmb_open(rig))
  })
}

// ---------------------------------------------------------------------------
// 列表、虚拟列表、可滚动容器
// ---------------------------------------------------------------------------

///|
priv struct A11yListHost {
  list : @ui.Entity[@kit.ListState[ListProbe]]
}

///|
impl @ui.Render for A11yListHost with fn render(self, _window, _cx) {
  @ui.div()
  .w(300.0)
  .h(200.0)
  .child(@kit.List::new(self.list).a11y_label("消息"))
  .into_any()
}

///|
fn a11y_list_rig(
  t : @testing.Tester,
  probe : ListProbe,
) -> (@ui.App, @ui.Entity[@kit.ListState[ListProbe]]) {
  let app = t.app()
  let window = t.window()
  let list = app.new_entity(cx => @kit.ListState::new(probe, window, cx))
  t.mount(_ => A11yListHost::{ list, }) |> ignore
  t.pump()
  (app, list)
}

///|
/// 列表里现在有节点的行：（报告的位置，名字）。
fn a11y_rows(t : @testing.Tester) -> Array[(Int32, String)] {
  t
  .find_semantics(@testing.by_role(ListItem))
  .map(n => (n.node.position_in_set().unwrap_or(-1), n.name))
}

///|
test "读屏：虚拟化的列表只有画出来的行有节点，行报真实的行号和总数；滚动后换成后面的行" {
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let (app, list) = a11y_list_rig(t, list_probe([60]))
    t.expect_semantic(@testing.by_role(List, name="消息"))
    let before = a11y_rows(t)
    assert_true(before.length() > 3 && before.length() < 60)
    assert_eq(before[0], (1, "行 0-0"))
    for entry in before {
      let (position, name) = entry
      // 位置和名字对得上：第 n 个就是“行 0-(n-1)”
      assert_eq(name, "行 0-\{position - 1}")
    }
    let first = t.semantic(@testing.by_role(ListItem, name="行 0-0"))
    assert_eq(first.node.size_of_set(), Some(60))
    assert_eq(first.is_selected(), Some(false))
    // 列表是滚动容器：能往下、不能往上
    let scroller = t.semantic(@testing.by_role(List, name="消息"))
    assert_true(scroller.supports(ScrollDown))
    assert_false(scroller.supports(ScrollUp))
    t.semantic_action(
      @testing.by_role(List, name="消息"),
      ScrollDown,
      data=ScrollUnit(Page),
    )
    t.redraw()
    assert_true(list.read(app).scroll_handle().offset() > 100.0)
    let after = a11y_rows(t)
    assert_true(after.length() < 60)
    // 第一行滚出去了；后面的行报的仍是整个列表里的位置
    t.expect_no_semantic(@testing.by_role(ListItem, name="行 0-0"))
    assert_true(after[0].0 > 1)
    for entry in after {
      let (position, name) = entry
      assert_eq(name, "行 0-\{position - 1}")
      assert_eq(
        t.semantic(@testing.by_role(ListItem, name~)).node.size_of_set(),
        Some(60),
      )
    }
    assert_true(
      t.semantic(@testing.by_role(List, name="消息")).supports(ScrollUp),
    )
    t.semantic_action(
      @testing.by_role(List, name="消息"),
      ScrollUp,
      data=ScrollUnit(Page),
    )
    t.redraw()
    assert_eq(list.read(app).scroll_handle().offset(), 0.0)
    assert_true(a11y_rows(t).any(row => row.0 == 1))
  })
}

///|
test "读屏：列表里键盘光标所在的行报选中；语义点击一行走和鼠标点击同一份确认" {
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let (app, list) = a11y_list_rig(t, list_probe([10]))
    t.read(list).focus(t.window(), app)
    t.press("down")
    t.pump()
    assert_eq(
      t.semantic(@testing.by_role(ListItem, name="行 0-0")).is_selected(),
      Some(true),
    )
    assert_eq(
      t.semantic(@testing.by_role(ListItem, name="行 0-1")).is_selected(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(ListItem, name="行 0-2"))
    let probe = list.read(app).delegate()
    assert_eq(probe.confirmed.length(), 1)
    assert_eq(probe.confirmed[0].0, Some(list_path(0, 2)))
    assert_eq(
      t.semantic(@testing.by_role(ListItem, name="行 0-2")).is_selected(),
      Some(true),
    )
    assert_eq(
      t.semantic(@testing.by_role(ListItem, name="行 0-0")).is_selected(),
      Some(false),
    )
  })
}

///|
test "读屏：分区的列表里行号跨分区连着数，总数是所有分区的行数" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let (_, _) = a11y_list_rig(t, list_probe([2, 3]))
    let rows = a11y_rows(t)
    assert_eq(rows.length(), 5)
    assert_eq(rows[0], (1, "行 0-0"))
    assert_eq(rows[2], (3, "行 1-0"))
    assert_eq(rows[4], (5, "行 1-2"))
    assert_eq(
      t.semantic(@testing.by_role(ListItem, name="行 1-2")).node.size_of_set(),
      Some(5),
    )
  })
}

///|
test "读屏：v_virtual_list 的行由使用方声明位置，滚动容器的角色和滚动动作保留" {
  kit_run(width=200.0, height=100.0, motion=true, t => {
    let handle = @kit.VirtualListHandle::new()
    let sizes = Array::make(500, (20.0 : Float))
    t.mount_element(() => {
      @kit.v_virtual_list(
        @ui.div()
        .id("rows")
        .w(200.0)
        .h(100.0)
        .a11y_role(List)
        .a11y_label("日志"),
        handle,
        sizes,
        (start, end) => {
          Array::makei(end - start, k => {
            let i = start + k
            @ui.div()
            .id("log-\{i}")
            .a11y_role(ListItem)
            .a11y_position(i + 1, 500)
            .child("第 \{i} 条")
            .into_any()
          })
        },
      )
    })
    let (start, end) = handle.built_range()
    assert_true(end - start < 20)
    let items = t.find_semantics(@testing.by_role(ListItem))
    assert_eq(items.length(), end - start)
    assert_eq(items[0].node.position_in_set(), Some(1))
    assert_eq(items[0].node.size_of_set(), Some(500))
    // 滚到第 200 行附近
    t.semantic_action(
      @testing.by_role(List, name="日志"),
      SetScrollOffset,
      data=SetScrollOffset({ x: 0.0, y: 4000.0, }),
    )
    assert_eq(handle.offset(), 4000.0)
    let moved = t.find_semantics(@testing.by_role(ListItem))
    assert_true(moved.length() < 20)
    assert_eq(moved[0].node.position_in_set(), Some(201))
    assert_eq(moved[0].name, "第 200 条")
    assert_eq(moved[0].node.size_of_set(), Some(500))
  })
}

///|
test "读屏：可搜索的下拉列表里行号是筛选后的位置，总数是筛选后的行数" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let titles = Array::makei(30, i => "项目 \{i}")
    let rig = sel_rig(t, sel_items(titles), searchable=true, configure=s => {
      s.a11y_label("项目")
    })
    t.semantic_action(@testing.by_role(ComboBox, name="项目"), Expand)
    t.pump(ms=400.0)
    t.redraw()
    // 30 项里只画出一部分，真实的总数在每个选项上
    let options = t.find_semantics(@testing.by_role(ListBoxOption))
    assert_true(options.length() > 0 && options.length() < 30)
    assert_eq(options[0].node.position_in_set(), Some(1))
    assert_eq(options[0].node.size_of_set(), Some(30))
    // 搜索把列表筛成 12 项（项目 1、项目 10 到 19、项目 21）
    rig.select
    .read(rig.app)
    .list()
    .update(rig.app, (list, cx) => list.set_query("1", cx))
    t.pump(ms=400.0)
    t.redraw()
    let filtered = t.find_semantics(@testing.by_role(ListBoxOption))
    assert_eq(filtered[0].name, "项目 1")
    assert_eq(filtered[0].node.size_of_set(), Some(12))
    assert_eq(filtered[1].node.position_in_set(), Some(2))
  })
}

// ---------------------------------------------------------------------------
// 表格
// ---------------------------------------------------------------------------

///|
/// 表体的纵向滚动区域。
fn a11y_table_body() -> @testing.SemanticsFinder {
  @testing.by_semantic_predicate("纵向滚动的表体", n => {
    n.role() == RowGroup && n.supports(ScrollDown)
  })
}

///|
/// 数据表里现在有节点的数据行：（整张表里的行号，名字）。表头行没有名字。
fn a11y_data_rows(t : @testing.Tester) -> Array[(Int32, String)] {
  t
  .find_semantics(@testing.by_role(Row))
  .filter(n => !n.name.is_empty())
  .map(n => (n.node.row_index().unwrap_or(-1), n.name))
}

///|
test "读屏：数据表带总行数和列数，行、单元格报整张表里的位置；语义点击选中行，滚动后仍是真实行号" {
  table_run(
    TableTestDelegate::new(100, table_columns(3)),
    fonts=Block,
    configure=d => d.accessibility_label("数据"),
    rig => {
      let t = rig.t
      let table = t.semantic(@testing.by_role(Table, name="数据"))
      // 行数含表头行
      assert_eq(table.node.row_count(), Some(101))
      assert_eq(table.node.column_count(), Some(3))
      let head = t.semantic(@testing.by_role(ColumnHeader, name="Col 1"))
      assert_eq(head.node.row_index(), Some(0))
      assert_eq(head.node.column_index(), Some(1))
      // 只画看得见的行
      let cells = t.count_semantics(@testing.by_role(Cell))
      assert_true(cells > 0 && cells < 300)
      let cell = t.semantic(@testing.by_role(Cell, name="2:1"))
      assert_eq(cell.node.row_index(), Some(3))
      assert_eq(cell.node.column_index(), Some(1))
      let target = @testing.by_role(Row, name="2:0, 2:1, 2:2")
      assert_eq(t.semantic(target).node.row_index(), Some(3))
      assert_eq(t.semantic(target).is_selected(), Some(false))
      t.semantic_tap(target)
      assert_eq(rig.table().selected_row(), Some(2))
      assert_eq(t.semantic(target).is_selected(), Some(true))
      // 滚动动作在表体上
      t.semantic_action(
        a11y_table_body(),
        SetScrollOffset,
        data=SetScrollOffset({ x: 0.0, y: 2000.0, }),
      )
      t.pump()
      let rows = a11y_data_rows(t)
      assert_true(rows.length() > 0 && rows.length() < 100)
      assert_true(rows[0].0 > 20)
      for entry in rows {
        let (index, name) = entry
        let data = index - 1
        assert_eq(name, "\{data}:0, \{data}:1, \{data}:2")
      }
      // 总行数不随滚动变化
      assert_eq(
        t.semantic(@testing.by_role(Table, name="数据")).node.row_count(),
        Some(101),
      )
      t.semantic_action(a11y_table_body(), ScrollUp, data=ScrollUnit(Page))
      t.pump()
      assert_true(a11y_data_rows(t)[0].0 < rows[0].0)
    },
  )
}

///|
test "读屏：列头带排序方向，排序按钮带列名和方向，语义点击走同一条排序路径；语义点击列头选中列" {
  let delegate = TableTestDelegate::new(5, [
    @kit.Column::new("name", "名称").width(100.0).sortable(),
    @kit.Column::new("size", "大小").width(100.0),
  ])
  table_run(
    delegate,
    fonts=Block,
    configure=d => d.accessibility_label("文件"),
    rig => {
      let t = rig.t
      let name = @testing.by_role(ColumnHeader, name="名称")
      assert_eq(t.semantic(name).node.sort_direction(), None)
      let sort = @testing.by_role(Button, name="Sort by 名称")
      assert_eq(t.semantic(sort).node.description(), None)
      t.semantic_tap(sort)
      t.pump()
      assert_eq(delegate.sorts.length(), 1)
      assert_eq(delegate.sorts[0].0, 0)
      assert_eq(t.semantic(name).node.sort_direction(), Some(Descending))
      assert_eq(t.semantic(name).node.description(), Some("sorted descending"))
      assert_eq(t.semantic(sort).node.description(), Some("sorted descending"))
      t.semantic_tap(sort)
      t.pump()
      assert_eq(t.semantic(name).node.sort_direction(), Some(Ascending))
      assert_eq(t.semantic(name).node.description(), Some("sorted ascending"))
      assert_eq(t.semantic(sort).node.description(), Some("sorted ascending"))
      let size = @testing.by_role(ColumnHeader, name="大小")
      assert_eq(t.semantic(size).is_selected(), Some(false))
      t.semantic_tap(size)
      assert_eq(rig.table().selected_col(), Some(1))
      assert_eq(t.semantic(size).is_selected(), Some(true))
    },
  )
}

///|
test "读屏：冻结列和冻结行滚动后仍在，横向虚拟化的格子报真实列号" {
  let columns = table_columns(10)
  columns[0] = columns[0].fixed_left()
  columns[9] = columns[9].fixed_right()
  table_run(
    TableTestDelegate::new(50, columns),
    fonts=Block,
    setup=s => s.frozen_rows(1),
    configure=d => d.accessibility_label("宽表"),
    rig => {
      let t = rig.t
      assert_eq(
        t.semantic(@testing.by_role(Table, name="宽表")).node.column_count(),
        Some(10),
      )
      t.expect_semantic(@testing.by_role(ColumnHeader, name="Col 0"))
      t.expect_semantic(@testing.by_role(ColumnHeader, name="Col 9"))
      // 看不见的滚动列没有节点
      t.expect_no_semantic(@testing.by_role(ColumnHeader, name="Col 7"))
      t.expect_no_semantic(@testing.by_role(Cell, name="1:7"))
      assert_eq(
        t.semantic(@testing.by_role(Cell, name="1:9")).node.column_index(),
        Some(9),
      )
      let sideways = @testing.by_semantic_predicate("横向滚动区", n => {
        n.supports(ScrollRight)
      })
      t.semantic_action(
        sideways,
        SetScrollOffset,
        data=SetScrollOffset({ x: 600.0, y: 0.0, }),
      )
      t.pump()
      assert_eq(
        t.semantic(@testing.by_role(Cell, name="1:7")).node.column_index(),
        Some(7),
      )
      assert_eq(
        t.semantic(@testing.by_role(ColumnHeader, name="Col 7")).node.column_index(),
        Some(7),
      )
      t.expect_semantic(@testing.by_role(ColumnHeader, name="Col 0"))
      t.expect_semantic(@testing.by_role(ColumnHeader, name="Col 9"))
      // 冻结的第一行在纵向滚动后还在，行号是整张表里的第 1 行
      t.semantic_action(
        a11y_table_body(),
        SetScrollOffset,
        data=SetScrollOffset({ x: 0.0, y: 800.0, }),
      )
      t.pump()
      assert_eq(
        t.semantic(@testing.by_role(Cell, name="0:0")).node.row_index(),
        Some(1),
      )
      t.expect_no_semantic(@testing.by_role(Cell, name="1:0"))
    },
  )
}

///|
test "读屏：单元格可选中时是网格，语义点击单元格选中它" {
  table_run(
    TableTestDelegate::new(20, table_columns(3)),
    fonts=Block,
    setup=s => s.cell_selectable(true),
    configure=d => d.accessibility_label("格"),
    rig => {
      let t = rig.t
      t.expect_semantic(@testing.by_role(Grid, name="格"))
      t.expect_no_semantic(@testing.by_role(Table))
      let cell = @testing.by_role(GridCell, name="1:2")
      assert_eq(t.semantic(cell).is_selected(), Some(false))
      t.semantic_tap(cell)
      assert_eq(rig.table().selected_cell(), Some((1, 2)))
      assert_eq(t.semantic(cell).is_selected(), Some(true))
    },
  )
}

///|
test "读屏：基础表格的行号跨表头表体连着数，col_span 占掉列号，总行列数在表上" {
  kit_run(width=400.0, height=300.0, t => {
    t.mount_element(() => {
      @kit.Table::new()
      .id("bill")
      .accessibility_label("账单")
      .child(
        @kit.TableHeader::new().child(
          @kit.TableRow::new()
          .child(@kit.TableHead::new().child("名称"))
          .child(@kit.TableHead::new().child("金额"))
          .child(@kit.TableHead::new().child("备注")),
        ),
      )
      .child(
        @kit.TableBody::new()
        .child(
          @kit.TableRow::new()
          .child(@kit.TableCell::new().child("房租"))
          .child(@kit.TableCell::new().child("3000"))
          .child(@kit.TableCell::new().child("月付")),
        )
        .child(
          @kit.TableRow::new()
          .child(@kit.TableCell::new().col_span(2).child("合计"))
          .child(@kit.TableCell::new().child("无")),
        ),
      )
      .child(@kit.TableCaption::new().child("本月账单"))
      .into_any()
    })
    let table = t.semantic(@testing.by_role(Table, name="账单"))
    assert_eq(table.node.row_count(), Some(3))
    assert_eq(table.node.column_count(), Some(3))
    let head = t.semantic(@testing.by_role(ColumnHeader, name="金额"))
    assert_eq(head.node.row_index(), Some(0))
    assert_eq(head.node.column_index(), Some(1))
    let money = t.semantic(@testing.by_role(Cell, name="3000"))
    assert_eq(money.node.row_index(), Some(1))
    assert_eq(money.node.column_index(), Some(1))
    let total = t.semantic(@testing.by_role(Cell, name="合计"))
    assert_eq(total.node.row_index(), Some(2))
    assert_eq(total.node.column_index(), Some(0))
    assert_eq(total.node.column_span(), Some(2))
    // 跨两列的格子后面那一格是第 3 列
    assert_eq(
      t.semantic(@testing.by_role(Cell, name="无")).node.column_index(),
      Some(2),
    )
    t.expect_semantic(@testing.by_role(Caption, name="本月账单"))
  })
}

// ---------------------------------------------------------------------------
// 标签栏
// ---------------------------------------------------------------------------

///|
test "读屏：标签页列表里每个标签报名字、第几个、是否选中；语义点击切换；禁用的点不动" {
  kit_run(width=400.0, height=200.0, t => {
    let selected = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .w(400.0)
      .child(
        @kit.TabBar::new("docs")
        .a11y_label("文档")
        .selected_index(selected.val)
        .on_click((ix, _, _) => selected.val = ix)
        .child(@kit.Tab::new("读我"))
        .child(@kit.Tab::new("源码"))
        .child(@kit.Tab::empty().icon(Settings).a11y_label("设置"))
        .child(@kit.Tab::new("停用").disabled(true)),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(TabList, name="文档"))
    let readme = t.semantic(@testing.by_role(Tab, name="读我"))
    assert_eq(readme.is_selected(), Some(true))
    assert_eq(readme.node.position_in_set(), Some(1))
    assert_eq(readme.node.size_of_set(), Some(4))
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="源码")).is_selected(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(Tab, name="源码"))
    assert_eq(selected.val, 1)
    t.redraw()
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="源码")).is_selected(),
      Some(true),
    )
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="读我")).is_selected(),
      Some(false),
    )
    t.semantic_tap(@testing.by_role(Tab, name="设置"))
    assert_eq(selected.val, 2)
    let off = t.semantic(@testing.by_role(Tab, name="停用"))
    assert_true(off.is_disabled())
    assert_true(
      rejected(() => t.semantic_tap(@testing.by_role(Tab, name="停用"))),
    )
    assert_eq(selected.val, 2)
    t.expect_accessible()
  })
}

///|
test "读屏：标签栏的溢出菜单按钮有名字，菜单里打勾的是选中项，语义点击切换标签" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let selected = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(
        @kit.TabBar::new("many")
        .menu(true)
        .selected_index(selected.val)
        .on_click((ix, _, _) => selected.val = ix)
        .child(@kit.Tab::new("甲"))
        .child(@kit.Tab::new("乙"))
        .child(@kit.Tab::empty().icon(Settings).a11y_label("设置")),
      )
      .into_any()
    })
    let more = @testing.by_role(Button, name="More tabs")
    assert_eq(t.semantic(more).node.has_popup(), Some(Menu))
    assert_eq(t.semantic(more).is_expanded(), Some(false))
    t.semantic_action(more, Expand)
    t.pump(ms=400.0)
    t.redraw()
    assert_eq(t.semantic(more).is_expanded(), Some(true))
    let first = t.semantic(@testing.by_role(MenuItemCheckBox, name="甲"))
    assert_eq(first.toggled(), Some(True))
    assert_eq(
      t.semantic(@testing.by_role(MenuItemCheckBox, name="乙")).toggled(),
      Some(False),
    )
    // 只有图标的标签在菜单里按它的读屏名字念
    t.expect_semantic(@testing.by_role(MenuItemCheckBox, name="设置"))
    t.semantic_tap(@testing.by_role(MenuItemCheckBox, name="乙"))
    assert_eq(selected.val, 1)
  })
}

// ---------------------------------------------------------------------------
// 折叠面板
// ---------------------------------------------------------------------------

///|
test "读屏：两个折叠面板并存时，展开的标题指向自己的面板，收起的不指向别处同名的面板" {
  kit_run(width=300.0, height=400.0, t => {
    let accordion = (id : String, title : String, open : Bool) => {
      @kit.Accordion::new(id).item(i => {
        i.title(title).child(title + "的内容").open(open)
      })
    }
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(accordion("a", "收起的", false))
      .child(accordion("b", "展开的", true))
      .child(accordion("c", "也展开", true))
      .into_any()
    })
    let controls = (name : String) => {
      t.semantic(@testing.by_role(Button, name~)).node.controls()
    }
    assert_eq(controls("收起的").length(), 0)
    for title in ["展开的", "也展开"] {
      let panel = t.semantic(@testing.by_role(Group, name=title))
      assert_eq(controls(title), [panel.id])
    }
  })
}

///|
test "读屏：折叠面板的标题是带展开状态的按钮，面板以标题命名；点击、展开、收起走同一份状态" {
  kit_run(width=300.0, height=400.0, t => {
    let open = Ref([0])
    let log : Array[Array[Int32]] = []
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(
        @kit.Accordion::new("faq")
        .item(i => {
          i.title("第一问").child("答一").open(open.val.contains(0))
        })
        .item(i => {
          i.title("第二问").child("答二").open(open.val.contains(1))
        })
        .item(i => i.title("第三问").child("答三").disabled(true))
        .on_toggle_click((indices, _, _) => {
          log.push(indices)
          open.val = indices
        }),
      )
      .into_any()
    })
    let first = @testing.by_role(Button, name="第一问")
    let second = @testing.by_role(Button, name="第二问")
    assert_eq(t.semantic(first).is_expanded(), Some(true))
    assert_eq(t.semantic(second).is_expanded(), Some(false))
    assert_eq(t.semantic(second).node.position_in_set(), Some(2))
    assert_eq(t.semantic(second).node.size_of_set(), Some(3))
    t.expect_semantic(@testing.by_role(Group, name="第一问"))
    t.expect_semantic(@testing.by_role(Label, name="答一"))
    t.expect_no_semantic(@testing.by_role(Label, name="答二"))
    t.semantic_tap(second)
    assert_eq(log, [[1]])
    t.redraw()
    t.pump(ms=600.0)
    assert_eq(t.semantic(second).is_expanded(), Some(true))
    assert_eq(t.semantic(first).is_expanded(), Some(false))
    t.expect_semantic(@testing.by_role(Label, name="答二"))
    t.semantic_action(second, Collapse)
    t.redraw()
    assert_eq(open.val, [])
    assert_eq(t.semantic(second).is_expanded(), Some(false))
    t.semantic_action(first, Expand)
    t.redraw()
    assert_eq(open.val, [0])
    // 已经展开再展开：不重复通知
    let before = log.length()
    t.semantic_action(first, Expand)
    assert_eq(log.length(), before)
    let third = @testing.by_role(Button, name="第三问")
    assert_true(t.semantic(third).is_disabled())
    assert_true(rejected(() => t.semantic_tap(third)))
  })
}

// ---------------------------------------------------------------------------
// 日期选择
// ---------------------------------------------------------------------------

///|
test "读屏：月历是带月份名的网格，日期格子读完整日期、标出今天和选中；翻月按钮有名字" {
  // 2024-03-05，星期二
  let day = (@i18n.DateTime::new(2024, month=3, day=5).to_unix_millis() /
  86400000L).to_int()
  kit_run(width=300.0, height=300.0, t => {
    let window = t.window()
    let month = Ref(day)
    let selected : Ref[Int32?] = Ref(None)
    let pick = (d : Int32, _ : @ui.Window, _ : @ui.App) => {
      selected.val = Some(d)
    }
    t.mount_element(() => {
      let picker = @kit.DatePicker::new("dp", month.val, pick)
      @kit.v_flex()
      .child(
        @kit.Button::new("prev")
        .icon(ChevronLeft)
        .a11y_label(@kit.DatePicker::previous_month_label(window))
        .on_click((_, _) => month.val -= 30),
      )
      .child(
        @kit.Button::new("next")
        .icon(ChevronRight)
        .a11y_label(@kit.DatePicker::next_month_label(window))
        .on_click((_, _) => month.val += 30),
      )
      .child(
        picker.render(210.0, 24.0, window~, selected?=selected.val, today=day),
      )
      .into_any()
    })
    let grid = t.semantic(@testing.by_role(Grid, name="March 2024"))
    assert_eq(grid.node.row_count(), Some(7))
    assert_eq(grid.node.column_count(), Some(7))
    assert_eq(t.count_semantics(@testing.by_role(ColumnHeader)), 7)
    let fifth = @testing.by_role(GridCell, name="March 5, 2024")
    assert_eq(t.semantic(fifth).node.description(), Some("Today"))
    assert_eq(t.semantic(fifth).is_selected(), Some(false))
    // 周一开头：3 月 5 日在第二个日期行的第二列
    assert_eq(t.semantic(fifth).node.row_index(), Some(2))
    assert_eq(t.semantic(fifth).node.column_index(), Some(1))
    let eighth = @testing.by_role(GridCell, name="March 8, 2024")
    assert_eq(t.semantic(eighth).node.description(), None)
    t.semantic_tap(eighth)
    assert_eq(selected.val, Some(day + 3))
    t.redraw()
    assert_eq(t.semantic(eighth).is_selected(), Some(true))
    assert_eq(t.semantic(fifth).is_selected(), Some(false))
    t.semantic_tap(@testing.by_role(Button, name="Next month"))
    t.redraw()
    t.expect_semantic(@testing.by_role(Grid, name="April 2024"))
    t.semantic_tap(@testing.by_role(Button, name="Previous month"))
    t.redraw()
    t.expect_semantic(@testing.by_role(Grid, name="March 2024"))
    t.expect_accessible()
  })
}

// ---------------------------------------------------------------------------
// 树
// ---------------------------------------------------------------------------

///|
test "读屏：树项报层级、位置、展开和选中；语义展开收起和点选走同一份状态" {
  kit_run(width=300.0, height=300.0, t => {
    let state = t.app().new_entity(cx => @kit.TreeState::new(cx, multiple=true))
    t.update(state, (s, cx) => s.set_items(src_tree(), cx))
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(@kit.Tree::new(state).id("tree").a11y_label("文件"))
      .into_any()
    })
    let tree = t.semantic(@testing.by_role(Tree, name="文件"))
    assert_true(tree.node.is_multiselectable())
    assert_eq(t.count_semantics(@testing.by_role(TreeItem)), 4)
    let src = @testing.by_role(TreeItem, name="src")
    let lib = @testing.by_role(TreeItem, name="lib.mbt")
    assert_eq(t.semantic(src).is_expanded(), Some(true))
    assert_eq(t.semantic(src).node.level(), Some(1))
    assert_eq(t.semantic(lib).node.level(), Some(2))
    assert_eq(t.semantic(lib).node.position_in_set(), Some(2))
    assert_eq(t.semantic(lib).node.size_of_set(), Some(4))
    assert_eq(t.semantic(lib).is_expanded(), None)
    t.semantic_action(src, Collapse)
    assert_eq(t.semantic(src).is_expanded(), Some(false))
    t.expect_no_semantic(lib)
    assert_eq(t.semantic(src).node.size_of_set(), Some(2))
    // 已经收起再收起什么也不做
    t.semantic_action(src, Collapse)
    assert_eq(state.read(t.app()).entries().length(), 2)
    t.semantic_action(src, Expand)
    assert_eq(t.semantic(src).is_expanded(), Some(true))
    t.semantic_tap(lib)
    assert_eq(state.read(t.app()).selected_ids(), ["src/lib"])
    assert_eq(t.semantic(lib).is_selected(), Some(true))
    assert_eq(
      t.semantic(@testing.by_role(TreeItem, name="main.mbt")).is_selected(),
      Some(false),
    )
    t.expect_accessible()
  })
}

// ---------------------------------------------------------------------------
// 命令面板
// ---------------------------------------------------------------------------

///|
test "读屏：命令面板是分组、命令列表是列表框；搜索框有名字，语义点击选项确认，禁用的点不动" {
  kit_run(width=300.0, height=400.0, t => {
    let log = []
    let events = []
    let subs = []
    let state = command_harness(t, log, events, subs)
    t.expect_semantic(@testing.by_role(Group, name="Command palette"))
    t.expect_semantic(@testing.by_role(ListBox, name="Commands"))
    let options = t.find_semantics(@testing.by_role(ListBoxOption))
    assert_eq(options.length(), 5)
    assert_eq(options[0].node.position_in_set(), Some(1))
    assert_eq(options[0].node.size_of_set(), Some(5))
    // 搜索框是文本框，读屏能直接设值，走和输入法提交同一条路径
    let search = @testing.by_role(TextInput)
    t.semantic_set_value(search, "新建")
    t.pump(ms=200.0)
    t.redraw()
    assert_eq(state.read(t.app()).query(t.app()), "新建")
    let found = t.find_semantics(@testing.by_role(ListBoxOption))
    assert_eq(found.length(), 1)
    assert_true(found[0].name.has_prefix("新建文件"))
    assert_eq(found[0].node.size_of_set(), Some(1))
    t.semantic_tap(
      @testing.by_role(ListBoxOption, name="新建文件", exact=false),
    )
    assert_eq(log, ["新建文件"])
    t.semantic_set_value(search, "")
    t.pump(ms=200.0)
    t.redraw()
    let open_file = @testing.by_role(
      ListBoxOption,
      name="打开文件",
      exact=false,
    )
    assert_true(t.semantic(open_file).is_disabled())
    assert_true(rejected(() => t.semantic_tap(open_file)))
    // 画了对勾的命令报选中
    assert_eq(
      t
      .semantic(
        @testing.by_role(ListBoxOption, name="保存文件", exact=false),
      )
      .is_selected(),
      Some(true),
    )
    ignore(events)
    ignore(subs)
    t.expect_accessible()
  })
}

///|
/// 什么读屏文字都不给的委托：单元格画的是没有文字的色块。
priv struct A11yBareTable {}

///|
impl @kit.TableDelegate for A11yBareTable with fn columns_count(_, _) {
  2
}

///|
impl @kit.TableDelegate for A11yBareTable with fn rows_count(_, _) {
  3
}

///|
impl @kit.TableDelegate for A11yBareTable with fn column(_, col_ix, _) {
  @kit.Column::new("c\{col_ix}", ["A", "B"][col_ix]).width(100.0)
}

///|
impl @kit.TableDelegate for A11yBareTable with fn render_td(_, _, _, _, _) {
  @ui.div().size(8.0).into_any()
}

///|
test "读屏：委托没给行的文字时可点的行仍有名字；不可选中的行、列头不报可点" {
  kit_run(width=400.0, height=300.0, t => {
    let state = t
      .app()
      .new_entity(cx => {
        @kit.TableState::new(A11yBareTable::{ }, cx).col_selectable(false)
      })
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .h(200.0)
      .child(@kit.DataTable::new(state).accessibility_label("裸表"))
      .into_any()
    })
    t.pump()
    let row = @testing.by_role(Row, name="Row 1")
    assert_true(t.semantic(row).supports(Click))
    assert_false(
      t.semantic(@testing.by_role(ColumnHeader, name="A")).supports(Click),
    )
    t.expect_accessible()
    t.update(state, (s, cx) => {
      s.row_selectable(false) |> ignore
      cx.notify()
    })
    t.pump()
    assert_false(t.semantic(row).supports(Click))
  })
}
