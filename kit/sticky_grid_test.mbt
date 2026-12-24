// `ui` 的吸顶标题（`list`、`uniform_list`）和虚拟网格：放在这里是因为要用 `testing` 的
// 手势和语义树，`ui` 包自己的测试引不了它。

///|
/// `groups` 组，每组一个标题加 `size` 行，标题的下标。
fn header_rows(groups : Int32, size : Int32) -> Array[Int32] {
  Array::makei(groups, g => g * (size + 1))
}

///|
/// 第 `i` 项：标题是 `head-组号`，别的是 `row-下标`。`log` 记下点了谁。
fn grouped_row(i : Int32, size : Int32, log : Array[String]) -> @ui.Div {
  let id = if i % (size + 1) == 0 {
    "head-\{i / (size + 1)}"
  } else {
    "row-\{i}"
  }
  @ui.div()
  .id(id)
  .w_full()
  .h(40.0)
  .child(id)
  .on_click((_, _, _) => log.push(id))
}

///|
/// 300 x 200 的分组列表，两种虚拟列表各跑一遍。
fn sticky_run(
  groups : Int32,
  size : Int32,
  body : (@testing.Tester, (Float) -> Unit, Array[String], Ref[Int32]) -> Unit raise,
) -> Unit raise {
  let headers = header_rows(groups, size)
  let count = groups * (size + 1)
  for varied in [true, false] {
    kit_run(width=300.0, height=200.0, motion=true, input=Touch, t => {
      let state = @ui.ListState::new(count)
      let scroll = @ui.ScrollHandle::new()
      let log : Array[String] = []
      let built = Ref(0)
      let row = (i : Int32) => {
        built.val += 1
        grouped_row(i, size, log)
      }
      t.mount_element(() => {
        built.val = 0
        let content = if varied {
          @ui.list(
            state,
            @ui.div().flex_1().min_h(0.0).style(),
            row,
            sticky_headers=headers,
          )
        } else {
          @ui.uniform_list(
            @ui.div().flex_1().min_h(0.0),
            scroll,
            count,
            40.0,
            (a, b) => Array::makei(b - a, i => row(a + i)),
            sticky_headers=headers,
          )
        }
        @ui.div().size_full().flex_col().child(content).into_any()
      })
      // 每项 40 高，滚到绝对位置
      let to = (y : Float) => {
        if varied {
          state.scroll_to_item((y / 40.0).to_int())
          state.scroll_by(y % 40.0) |> ignore
        } else {
          scroll.scroll_to(y)
        }
        t.redraw()
      }
      body(t, to, log, built)
    })
  }
}

///|
test "吸顶标题：停在顶边，被下一组推走，只画一份" {
  sticky_run(5, 4, (t, to, _, built) => {
    // 开头：标题在原位，不多建
    assert_eq(box_of(t, "head-0").y, 0.0)
    assert_eq(built.val, 5)
    // 滚 100：第 0 组的标题已经滚出去，停在顶边
    to(100.0)
    assert_eq((box_of(t, "head-0").y, box_of(t, "row-3").y), (0.0, 20.0))
    assert_eq(t.count(@testing.by_id("head-0")), 1)
    // 滚 175：第 1 组的标题在 25，把第 0 组的推到 -15
    to(175.0)
    assert_eq((box_of(t, "head-0").y, box_of(t, "head-1").y), (-15.0, 25.0))
    // 正好接上，然后换成第 1 组
    to(200.0)
    assert_eq(box_of(t, "head-1").y, 0.0)
    assert_false(t.exists(@testing.by_id("head-0")))
    to(210.0)
    assert_eq((box_of(t, "head-1").y, box_of(t, "row-6").y), (0.0, 30.0))
    assert_eq(t.count(@testing.by_id("head-1")), 1)
    // 标题自己滚出去一半时也不建第二份
    assert_eq(built.val, 6)
  })
}

///|
test "吸顶标题：两万组里快速甩动，每帧只多建一项，标题一直是当前这组的" {
  sticky_run(20000, 4, (t, to, _, built) => {
    for y in ([3999980.0, 1234567.0, 50.0, 2000090.0] : Array[Float]) {
      to(y)
      // 第一个看得见的行所在的组
      let top = (y / 40.0).to_int() / 5
      let y = box_of(t, "head-\{top}").y
      assert_true(y <= 0.0 && y > -40.0)
      assert_true(built.val <= 7)
    }
    // 惯性一路滚过很多组
    let finger = finger_down(t, 150.0, 180.0)
    finger.drag(0.0, -100.0, steps=3)
    finger.up(fling=-9000.0)
    let pinned = t
      .all(
        @testing.by_predicate("标题", n => {
          n.id is Some(id) && id.has_prefix("head-")
        }),
      )
      .filter(e => e.node.bounds.y <= 0.0)
    assert_eq(pinned.length(), 1)
    assert_true(built.val <= 7)
  })
}

///|
test "吸顶标题：点标题是点标题，被它盖住的行点不到" {
  sticky_run(5, 4, (t, to, log, _) => {
    to(100.0)
    t.touch_tap_at({ x: 150.0, y: 10.0, })
    t.touch_tap_at({ x: 150.0, y: 30.0, })
    t.touch_tap_at({ x: 150.0, y: 50.0, })
    assert_eq(log, ["head-0", "head-0", "row-3"])
  })
}

///|
test "吸顶标题：读屏里是标题，盖住的行够不着；内容不满一屏、没有标题的开头照常画" {
  sticky_run(5, 4, (t, to, _, _) => {
    let _ = t.record_semantics()
    to(120.0)
    let heading = t.semantic(@testing.by_role(Heading, name="head-0"))
    assert_eq(heading.node.bounds().unwrap().y0, 0.0)
    t.expect_semantic(@testing.by_role(Heading, name="head-1"))
  })
  kit_run(width=300.0, height=400.0, t => {
    let state = @ui.ListState::new(4)
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .flex_col()
      .child(
        @ui.list(
          state,
          @ui.div().flex_1().min_h(0.0).style(),
          i => plain_row(i, 40.0),
          sticky_headers=[2],
        ),
      )
      .into_any()
    })
    assert_eq((box_of(t, "row-0").y, box_of(t, "row-2").y), (0.0, 80.0))
  })
}

// ---- 网格 ----

///|
struct GridRig {
  t : @testing.Tester
  state : @ui.GridState
  built : Array[Int32]
}

///|
/// 占满窗口、内边距 10、间距 10 的网格。
fn grid_rig(
  t : @testing.Tester,
  count : Int32,
  columns : @ui.GridColumns,
  height : @ui.GridCellHeight,
) -> GridRig {
  let state = @ui.GridState::new()
  let built : Array[Int32] = []
  t.mount_element(() => {
    built.clear()
    @ui.div()
    .size_full()
    .flex_col()
    .child(
      @ui.uniform_grid(
        @ui.div().flex_1().min_h(0.0).p(10.0),
        state,
        count,
        columns,
        height,
        i => {
          built.push(i)
          @ui.div().id("cell-\{i}").size_full().child("\{i}")
        },
        gap_x=10.0,
        gap_y=10.0,
      ),
    )
    .into_any()
  })
  { t, state, built, }
}

///|
fn GridRig::cell(
  self : GridRig,
  i : Int32,
) -> (Float, Float, Float, Float) raise @testing.TesterError {
  let b = box_of(self.t, "cell-\{i}")
  (b.x, b.y, b.width, b.height)
}

///|
test "网格：固定列数和按最小宽度算列数，间距和正方形格子" {
  kit_run(width=320.0, height=300.0, t => {
    let rig = grid_rig(t, 7, Count(3), Aspect(1.0))
    // 内容宽 300：(300 - 20) / 3
    let (x, y, w, h) = rig.cell(4)
    assert_true((w - 280.0 / 3.0).abs() < 0.6 && (h - w).abs() < 0.6)
    assert_true((x - (10.0 + 280.0 / 3.0 + 10.0)).abs() < 0.6)
    assert_true((y - (10.0 + 280.0 / 3.0 + 10.0)).abs() < 0.6)
    assert_eq(rig.built, [0, 1, 2, 3, 4, 5, 6])
  })
  kit_run(width=320.0, height=300.0, t => {
    // 300 里正好放得下 3 列 x 90（加两个间距 290），放不下 4 列
    let rig = grid_rig(t, 10, MinWidth(90.0), Fixed(50.0))
    assert_eq(rig.state.columns(), 3)
    t.resize(410.0, 300.0)
    t.redraw()
    // 390 = 90 x 4 + 30，正好 4 列
    assert_eq(
      (rig.state.columns(), rig.cell(5)),
      (4, (110.0, 70.0, 90.0, 50.0)),
    )
    t.resize(60.0, 300.0)
    t.redraw()
    assert_eq(rig.state.columns(), 1)
  })
  // 空网格
  kit_run(width=320.0, height=300.0, t => {
    let rig = grid_rig(t, 0, Count(3), Aspect(1.0))
    assert_eq((rig.built, rig.state.scroll().max_offset()), ([], 0.0))
  })
}

///|
test "网格：一万个格子只构建看得见的，滚到指定下标" {
  kit_run(width=320.0, height=300.0, t => {
    let rig = grid_rig(t, 10000, Count(4), Fixed(50.0))
    // 可视 300 高，行距 60，从 10 开始：5 行
    assert_eq(rig.built.length(), 20)
    rig.state.scroll_to_item(5002)
    t.redraw()
    // 5002 在第 1250 行，那一行顶在内容区顶边
    assert_eq(rig.cell(5002).1, 10.0)
    assert_eq(rig.state.first_visible(), 5000)
    assert_true(rig.built.length() <= 24)
    assert_true(rig.built.iter().all(i => i >= 4996 && i < 5020))
    // 最后一个：尽量靠后，底边留出内边距
    rig.state.scroll_to_item(9999)
    t.redraw()
    assert_eq(rig.cell(9999).1, 240.0)
    assert_true(rig.built.length() <= 24)
    // 甩动
    let finger = finger_down(t, 150.0, 100.0)
    finger.drag(0.0, 100.0)
    finger.up(fling=8000.0)
    assert_true(rig.built.length() <= 24)
    assert_true(rig.state.scroll().offset() < 148000.0)
  })
}

///|
test "网格：连着改几次宽度，首个可见项一直在第一行，改回来位置不变" {
  kit_run(width=320.0, height=300.0, t => {
    // 3 列
    let rig = grid_rig(t, 10000, MinWidth(90.0), Aspect(1.0))
    let finger = finger_down(t, 150.0, 200.0)
    finger.move_by(0.0, -5000.0)
    finger.up()
    let offset = rig.state.scroll().offset()
    let first = rig.state.first_visible()
    assert_true(first > 100)
    for width in ([420.0, 720.0, 200.0, 1020.0, 520.0] : Array[Float]) {
      t.resize(width, 300.0)
      t.redraw()
      let top = rig.state.first_visible()
      assert_true(top <= first && first < top + rig.state.columns())
      assert_true(rig.built.contains(first))
    }
    t.resize(320.0, 300.0)
    t.redraw()
    assert_eq(rig.state.first_visible(), first)
    assert_true((rig.state.scroll().offset() - offset).abs() < 0.5)
    // 停在开头时改宽度还在开头
    rig.state.scroll().scroll_to(0.0)
    t.redraw()
    t.resize(720.0, 300.0)
    t.redraw()
    assert_eq(rig.state.scroll().offset(), 0.0)
  })
}

///|
test "网格：从右往左时第一列在右边；读屏带行列信息" {
  kit_run(width=320.0, height=300.0, direction=Rtl, t => {
    let rig = grid_rig(t, 10, Count(3), Fixed(50.0))
    assert_true(rig.cell(0).0 > rig.cell(1).0 && rig.cell(1).0 > rig.cell(2).0)
    assert_eq(rig.cell(2).0, 10.0)
    let grid = t.semantic(@testing.by_role(Grid))
    assert_eq(
      (grid.node.row_count(), grid.node.column_count()),
      (Some(4), Some(3)),
    )
    let cell = t.semantic(@testing.by_role(GridCell, name="7"))
    assert_eq(
      (cell.node.row_index(), cell.node.column_index()),
      (Some(2), Some(1)),
    )
  })
}
