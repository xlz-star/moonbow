// 可折叠标题栏和嵌套滚动：300 x 500 的页面，头部 200 收到 50，标签条 40 高，两个标签页
// 各有一个列表，行高 40。

///|
struct NestedRig {
  nested : @kit.NestedScrollState
  first : @ui.ListState
  second : @ui.ScrollHandle
  refresh : @kit.PullRefreshState
  tab : Ref[Int32]
  progress : Ref[Float]
  calls : Ref[Int32]
}

///|
fn nested_rig() -> NestedRig {
  {
    nested: @kit.NestedScrollState::new(),
    first: @ui.ListState::new(100),
    second: @ui.ScrollHandle::new(),
    refresh: @kit.PullRefreshState::new(),
    tab: Ref(0),
    progress: Ref(-1.0),
    calls: Ref(0),
  }
}

///|
fn NestedRig::page(
  self : NestedRig,
  pinned~ : Bool = true,
) -> @kit.NestedScroll {
  let page = if self.tab.val == 0 {
    @kit.NestedScroll::new(
      self.nested,
      self.first,
      @ui.list(self.first, @ui.div().flex_1().min_h(0.0).style(), i => {
        plain_row(i, 40.0)
      }),
    )
  } else {
    @kit.NestedScroll::new(
      self.nested,
      self.second,
      @ui.uniform_list(@ui.div().size_full(), self.second, 100, 40.0, (a, b) => {
        Array::makei(b - a, i => plain_row(a + i, 40.0))
      }),
    )
  }
  page
  .header(200.0, collapsed=50.0, pinned~, progress => {
    self.progress.val = progress
    @ui.div().id("header").size_full().child("标题")
  })
  .bar(@ui.div().id("bar").w_full().h(40.0).child("标签"))
}

///|
fn NestedRig::mount(
  self : NestedRig,
  t : @testing.Tester,
  build : () -> @ui.AnyElement,
) -> Unit {
  ignore(self)
  t.mount_element(() => {
    @ui.div().size_full().flex_col().child(build()).into_any()
  })
}

///|
/// （头部高度，标签条的位置，第一行的位置）。
fn nested_layout(
  t : @testing.Tester,
  row : Int32,
) -> (Float, Float, Float) raise @testing.TesterError {
  let header = if t.exists(@testing.by_id("header")) {
    box_of(t, "header").height
  } else {
    0.0
  }
  (header, box_of(t, "bar").y, box_of(t, "row-\{row}").y)
}

///|
test "嵌套滚动：先收头部再滚列表，反向先滚列表到顶再展开头部，一步里的零头不丢" {
  for tab in 0..<2 {
    for kind in ([Joined, Split] : Array[HostKind]) {
      kit_run(width=300.0, height=500.0, motion=true, t => {
        let rig = nested_rig()
        rig.tab.val = tab
        rig.mount(t, () => rig.page().into_any())
        assert_eq(nested_layout(t, 0), (200.0, 200.0, 240.0))
        assert_eq((rig.progress.val, rig.nested.progress()), (0.0, 0.0))
        let finger = finger_down(t, 150.0, 400.0, kind~)
        finger.move_by(0.0, -75.0)
        assert_eq(nested_layout(t, 0), (125.0, 125.0, 165.0))
        assert_eq(rig.progress.val, 0.5)
        // 一步 100：头部还剩 75，另外 25 滚列表
        finger.move_by(0.0, -100.0)
        assert_eq(nested_layout(t, 0), (50.0, 50.0, 65.0))
        assert_eq(rig.progress.val, 1.0)
        finger.move_by(0.0, -40.0)
        assert_eq(nested_layout(t, 1), (50.0, 50.0, 65.0))
        // 反向：列表滚过 65，再展开 35
        finger.move_by(0.0, 100.0)
        assert_eq(nested_layout(t, 0), (85.0, 85.0, 125.0))
        finger.up()
      })
    }
  }
}

///|
test "嵌套滚动：惯性一路从头部滚进列表、从列表滚回头部，中途不断" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    kit_run(width=300.0, height=500.0, motion=true, t => {
      let rig = nested_rig()
      rig.mount(t, () => rig.page().into_any())
      // 松手时头部只收了 30，惯性大约还要走 1100
      let finger = finger_down(t, 150.0, 400.0, kind~)
      finger.drag(0.0, -30.0, steps=2)
      finger.up(fling=-3000.0)
      let rolled = 40 * 30
      assert_eq(rig.nested.progress(), 1.0)
      assert_eq(box_of(t, "header").height, 50.0)
      assert_false(t.exists(@testing.by_id("row-10")))
      // 甩回来：列表到顶以后接着展开头部
      let finger = finger_down(t, 150.0, 200.0, kind~)
      finger.drag(0.0, 30.0, steps=2)
      finger.up(fling=Float::from_int(rolled) * 5.0)
      assert_eq(nested_layout(t, 0), (200.0, 200.0, 240.0))
    })
  }
}

///|
test "嵌套滚动：切换标签页时各自保留位置，头部不变" {
  kit_run(width=300.0, height=500.0, motion=true, t => {
    let rig = nested_rig()
    rig.mount(t, () => rig.page().into_any())
    let drag = (dy : Float) => {
      let finger = finger_down(t, 150.0, 300.0)
      finger.move_by(0.0, dy)
      finger.up()
    }
    drag(-190.0)
    assert_eq(nested_layout(t, 1), (50.0, 50.0, 90.0))
    rig.tab.val = 1
    t.redraw()
    // 第二页没滚过，头部还收着
    assert_eq(nested_layout(t, 0), (50.0, 50.0, 90.0))
    drag(-120.0)
    assert_eq(nested_layout(t, 3), (50.0, 50.0, 90.0))
    rig.tab.val = 0
    t.redraw()
    assert_eq(nested_layout(t, 1), (50.0, 50.0, 90.0))
    rig.tab.val = 1
    t.redraw()
    assert_eq(nested_layout(t, 3), (50.0, 50.0, 90.0))
  })
}

///|
test "嵌套滚动：不固定的头部收到最小高度后整个滚出去；最后一项滚得到底边" {
  kit_run(width=300.0, height=500.0, motion=true, t => {
    let rig = nested_rig()
    rig.mount(t, () => rig.page(pinned=false).into_any())
    let finger = finger_down(t, 150.0, 400.0)
    finger.move_by(0.0, -170.0)
    // 高度收到 50，再往上滚出去 20
    let header = box_of(t, "header")
    assert_eq((header.y, header.height, rig.progress.val), (-20.0, 50.0, 1.0))
    assert_eq(box_of(t, "bar").y, 30.0)
    finger.move_by(0.0, -30.0)
    assert_false(t.exists(@testing.by_id("header")))
    assert_eq((box_of(t, "bar").y, box_of(t, "row-0").y), (0.0, 40.0))
    finger.move_by(0.0, -10000.0)
    assert_eq(box_of(t, "row-99").y, 460.0)
    finger.up()
    // 头部展开时内容也占满剩下的高度，直接滚到最后一项看得全
    rig.nested.expand()
    rig.first.scroll_to_end()
    t.redraw()
    assert_eq((box_of(t, "bar").y, box_of(t, "row-99").y), (200.0, 460.0))
  })
}

///|
test "嵌套滚动：内容不满一屏时头部照样收得起、展得开，之后交给外层" {
  kit_run(width=300.0, height=500.0, motion=true, t => {
    let rig = nested_rig()
    rig.first.set_count(2)
    rig.mount(t, () => rig.page().into_any())
    let finger = finger_down(t, 150.0, 400.0)
    finger.move_by(0.0, -400.0)
    assert_eq(nested_layout(t, 0), (50.0, 50.0, 90.0))
    assert_false(finger.scroll(Moved, 0.0, -50.0))
    finger.move_by(0.0, 400.0)
    assert_eq(nested_layout(t, 0), (200.0, 200.0, 240.0))
    assert_false(finger.scroll(Moved, 0.0, 50.0))
    finger.up()
  })
}

///|
test "嵌套滚动外面套回弹和下拉刷新：顶边刷新，底边回弹，交接照旧" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    kit_run(width=300.0, height=500.0, motion=true, t => {
      let rig = nested_rig()
      rig.mount(t, () => {
        let bounce = @kit.ScrollBounce::new(
            "page",
            rig.nested,
            rig.page().into_any(),
          )
          .enabled(true)
          .motion(@kit.ScrollBounceMotion::touch())
        @kit.PullRefresh::new(rig.refresh, rig.nested, bounce.into_any())
        .on_refresh((_, _) => rig.calls.val += 1)
        .into_any()
      })
      let finger = finger_down(t, 150.0, 400.0, kind~)
      finger.move_by(0.0, -175.0)
      assert_eq(nested_layout(t, 0), (50.0, 50.0, 65.0))
      finger.move_by(0.0, 175.0)
      assert_eq(nested_layout(t, 0), (200.0, 200.0, 240.0))
      assert_eq(rig.refresh.extent(), 0.0)
      // 完全展开以后才拉得出刷新
      finger.drag(0.0, 250.0)
      finger.up()
      assert_eq(rig.calls.val, 1)
      rig.refresh.finish(t.app())
      t.pump_and_settle()
      assert_eq(nested_layout(t, 0), (200.0, 200.0, 240.0))
      // 底边回弹：整页往上拉，松手回来
      rig.nested.collapse()
      rig.first.scroll_to_end()
      t.redraw()
      let finger = finger_down(t, 150.0, 400.0, kind~)
      finger.drag(0.0, -100.0)
      assert_true(box_of(t, "bar").y < 20.0)
      finger.up(fling=-800.0)
      t.pump_and_settle()
      assert_eq((box_of(t, "bar").y, box_of(t, "row-99").y), (50.0, 460.0))
    })
  }
}

///|
test "嵌套滚动里放自带回弹的内容：由头部统一拨动，不会先滚内容" {
  kit_run(width=300.0, height=500.0, motion=true, t => {
    let nested = @kit.NestedScrollState::new()
    let scroll = @ui.ScrollHandle::new()
    t.mount_element(() => {
      let body = @kit.ScrollBounce::new(
        "inner",
        scroll,
        @ui.uniform_list(@ui.div().size_full(), scroll, 100, 40.0, (a, b) => {
          Array::makei(b - a, i => plain_row(a + i, 40.0))
        }),
      ).enabled(true)
      @ui.div()
      .size_full()
      .flex_col()
      .child(
        @kit.NestedScroll::new(nested, scroll, body.into_any()).header(100.0, _ => {
          @ui.div().size_full()
        }),
      )
      .into_any()
    })
    pad(t, 150.0, 300.0, Started)
    pad(t, 150.0, 300.0, Moved, dy=-60.0)
    assert_eq((nested.progress(), scroll.offset()), (0.6, 0.0))
    pad(t, 150.0, 300.0, Moved, dy=-60.0)
    assert_eq((nested.progress(), scroll.offset()), (1.0, 20.0))
    pad(t, 150.0, 300.0, Ended)
  })
}
