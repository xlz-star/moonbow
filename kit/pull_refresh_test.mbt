// 下拉刷新：300 x 400 的区域，40 高的行，默认阈值 64、指示器高 56。

///|
/// 下拉刷新能包住的几种内容。
#derive(Debug)
enum RefreshBody {
  Plain
  Uniform
  Varied
  Grid
}

///|
struct RefreshRig {
  refresh : @kit.PullRefreshState
  scroll : @ui.ScrollHandle
  list : @ui.ListState
  grid : @ui.GridState
  count : Ref[Int32]
  calls : Ref[Int32]
}

///|
fn refresh_rig(count : Int32) -> RefreshRig {
  {
    refresh: @kit.PullRefreshState::new(),
    scroll: @ui.ScrollHandle::new(),
    list: @ui.ListState::new(count),
    grid: @ui.GridState::new(),
    count: Ref(count),
    calls: Ref(0),
  }
}

///|
fn[T : @ui.ScrollTarget] RefreshRig::wrap(
  self : RefreshRig,
  target : T,
  child : @ui.AnyElement,
  bounce : Bool,
) -> @ui.AnyElement {
  let child = if bounce {
    @kit.ScrollBounce::new("bounce", target, child)
    .enabled(true)
    .motion(@kit.ScrollBounceMotion::touch())
    |> @ui.IntoElement::into_any
  } else {
    child
  }
  @kit.PullRefresh::new(self.refresh, target, child).on_refresh((_, _) => {
    self.calls.val += 1
  })
  |> @ui.IntoElement::into_any
}

///|
fn RefreshRig::element(
  self : RefreshRig,
  body : RefreshBody,
  bounce~ : Bool = false,
) -> @ui.AnyElement {
  let fill = () => @ui.div().flex_1().min_h(0.0).w_full()
  let count = self.count.val
  let content = match body {
    Plain => {
      let page = fill().overflow_y_scroll(self.scroll)
      for i in 0..<count {
        page.child(plain_row(i, 40.0)) |> ignore
      }
      self.wrap(self.scroll, page.into_any(), bounce)
    }
    Uniform =>
      self.wrap(
        self.scroll,
        @ui.uniform_list(fill(), self.scroll, count, 40.0, (start, end) => {
          Array::makei(end - start, i => plain_row(start + i, 40.0))
        }),
        bounce,
      )
    Varied =>
      self.wrap(
        self.list,
        @ui.list(self.list, fill().style(), i => plain_row(i, 40.0)),
        bounce,
      )
    Grid =>
      self.wrap(
        self.grid,
        @ui.uniform_grid(fill(), self.grid, count, Count(1), Fixed(40.0), i => {
          plain_row(i, 40.0)
        }),
        bounce,
      )
  }
  @ui.div().size_full().flex_col().child(content).into_any()
}

///|
fn refresh_run(
  body : (@testing.Tester) -> Unit raise,
  motion~ : Bool = true,
) -> Unit raise {
  kit_run(width=300.0, height=400.0, motion~, body)
}

///|
test "下拉刷新：不到阈值松手弹回，过了阈值只触发一次，刷新期间保持展开，完成后收起" {
  for body in ([Plain, Uniform, Varied, Grid] : Array[RefreshBody]) {
    for kind in ([Joined, Split] : Array[HostKind]) {
      refresh_run(t => {
        let rig = refresh_rig(50)
        t.mount_element(() => rig.element(body))
        // 拖 60，跟手曲线折成约 30
        let finger = finger_down(t, 150.0, 100.0, kind~)
        finger.drag(0.0, 60.0)
        let shown = rig.refresh.extent()
        assert_true(shown > 20.0 && shown < 40.0)
        assert_eq(box_of(t, "row-0").y, shown)
        finger.up()
        t.pump_and_settle()
        assert_eq((rig.calls.val, rig.refresh.extent()), (0, 0.0))
        // 拖 200，露出超过 64
        let finger = finger_down(t, 150.0, 100.0, kind~)
        finger.drag(0.0, 200.0)
        assert_true(rig.refresh.extent() > 64.0)
        assert_eq(rig.calls.val, 0)
        finger.up(fling=600.0)
        assert_true(rig.refresh.is_refreshing())
        assert_eq(rig.calls.val, 1)
        for _ in 0..<60 {
          t.pump(ms=16.0)
        }
        assert_eq(box_of(t, "row-0").y, 56.0)
        // 刷新中再拉一次：不重复触发，松手仍停在 56
        let finger = finger_down(t, 150.0, 200.0, kind~)
        finger.drag(0.0, 180.0)
        assert_true(rig.refresh.extent() > 100.0)
        finger.up()
        for _ in 0..<60 {
          t.pump(ms=16.0)
        }
        assert_eq((rig.calls.val, rig.refresh.extent()), (1, 56.0))
        rig.refresh.finish(t.app())
        t.pump_and_settle()
        assert_false(rig.refresh.is_refreshing())
        assert_eq(box_of(t, "row-0").y, 0.0)
        assert_eq(rig.calls.val, 1)
      })
    }
  }
}

///|
test "下拉刷新：从中间一路拖到顶接着拉，零头不丢；惯性滚到顶不触发" {
  for body in ([Plain, Uniform, Varied] : Array[RefreshBody]) {
    for kind in ([Joined, Split] : Array[HostKind]) {
      refresh_run(t => {
        let rig = refresh_rig(50)
        t.mount_element(() => rig.element(body))
        let finger = finger_down(t, 150.0, 300.0, kind~)
        finger.drag(0.0, -100.0)
        finger.up()
        assert_eq(box_of(t, "row-3").y, 20.0)
        // 一步 130：前 100 滚内容，剩下的 30 拉出指示器
        let finger = finger_down(t, 150.0, 100.0, kind~)
        finger.move_by(0.0, 130.0)
        let first = rig.refresh.extent()
        assert_true(first > 10.0 && first < 17.0)
        assert_eq(box_of(t, "row-0").y, first)
        // 往回推：先收指示器，再滚内容
        finger.move_by(0.0, -50.0)
        assert_eq(rig.refresh.extent(), 0.0)
        assert_true((box_of(t, "row-0").y + 20.0).abs() < 0.01)
        finger.up()
        // 甩回顶：到顶就停
        let finger = finger_down(t, 150.0, 300.0, kind~)
        finger.drag(0.0, -200.0)
        finger.up()
        let finger = finger_down(t, 150.0, 100.0, kind~)
        finger.drag(0.0, 50.0)
        finger.up(fling=5000.0)
        t.pump_and_settle()
        assert_eq(box_of(t, "row-0").y, 0.0)
        assert_eq((rig.calls.val, rig.refresh.extent()), (0, 0.0))
      })
    }
  }
}

///|
test "下拉刷新：刷新完成时手指还按着，内容不跳；松手收起，不会接着再刷一次" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    refresh_run(t => {
      let rig = refresh_rig(50)
      t.mount_element(() => rig.element(Varied))
      let finger = finger_down(t, 150.0, 100.0, kind~)
      finger.drag(0.0, 200.0)
      finger.up()
      for _ in 0..<60 {
        t.pump(ms=16.0)
      }
      let finger = finger_down(t, 150.0, 100.0, kind~)
      finger.drag(0.0, 150.0)
      let held = box_of(t, "row-0").y
      assert_true(held > 100.0)
      rig.refresh.finish(t.app())
      t.pump(ms=16.0)
      t.pump(ms=500.0)
      assert_true((box_of(t, "row-0").y - held).abs() < 0.01)
      // 接着拖还跟手
      finger.move_by(0.0, 10.0)
      assert_true(box_of(t, "row-0").y > held)
      finger.up()
      t.pump_and_settle()
      assert_eq((rig.calls.val, box_of(t, "row-0").y), (1, 0.0))
      // 下一次手势照常能刷新
      let finger = finger_down(t, 150.0, 100.0, kind~)
      finger.drag(0.0, 200.0)
      finger.up()
      assert_eq(rig.calls.val, 2)
      rig.refresh.finish(t.app())
      t.pump_and_settle()
    })
  }
}

///|
test "下拉刷新：内容不满一屏、空列表也拉得动；很矮的区域阈值跟着变小" {
  for body in ([Plain, Uniform, Varied, Grid] : Array[RefreshBody]) {
    for count in [0, 2] {
      refresh_run(t => {
        let rig = refresh_rig(count)
        t.mount_element(() => rig.element(body, bounce=true))
        let finger = finger_down(t, 150.0, 100.0)
        finger.drag(0.0, 200.0)
        finger.up()
        assert_eq(rig.calls.val, 1)
        // 刷新回来有了内容
        rig.count.val = 50
        rig.list.set_count(50)
        rig.refresh.finish(t.app())
        t.pump_and_settle()
        assert_eq(box_of(t, "row-0").y, 0.0)
      })
    }
  }
  refresh_run(t => {
    let rig = refresh_rig(50)
    t.mount_element(() => {
      @ui.div().w(300.0).h(80.0).child(rig.element(Uniform)).into_any()
    })
    let finger = finger_down(t, 150.0, 40.0)
    finger.drag(0.0, 300.0)
    finger.up()
    assert_eq(rig.calls.val, 1)
    rig.refresh.finish(t.app())
    t.pump_and_settle()
  })
}

///|
test "下拉刷新和回弹：顶边归刷新，底边照旧回弹；抬手后惯性还是位移的平台也弹得回来" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    refresh_run(t => {
      let rig = refresh_rig(20)
      t.mount_element(() => rig.element(Uniform, bounce=true))
      let finger = finger_down(t, 150.0, 100.0, kind~)
      finger.drag(0.0, 60.0)
      // 只有指示器推开内容，回弹没有再加一份
      assert_eq(box_of(t, "row-0").y, rig.refresh.extent())
      finger.up()
      t.pump_and_settle()
      assert_eq(box_of(t, "row-0").y, 0.0)
      // 20 行 800 高，滚到底再拖 100
      rig.scroll.scroll_to(400.0)
      t.redraw()
      let finger = finger_down(t, 150.0, 300.0, kind~)
      finger.drag(0.0, -100.0)
      assert_true(box_of(t, "row-19").y < 340.0)
      finger.up(fling=-900.0)
      t.pump_and_settle()
      assert_eq(box_of(t, "row-19").y, 360.0)
      assert_eq(rig.calls.val, 0)
    })
  }
}

///|
test "下拉刷新：触控板拖得动，松手后的惯性不算；鼠标滚轮拉不动，刷新期间能滚走指示器" {
  refresh_run(t => {
    let rig = refresh_rig(50)
    t.mount_element(() => rig.element(Varied))
    // 普通滚轮和松手后的惯性
    pad(t, 150.0, 100.0, Moved, dy=300.0, precise=false)
    pad(t, 150.0, 100.0, Moved, dy=300.0)
    assert_eq(rig.refresh.extent(), 0.0)
    pad(t, 150.0, 100.0, Started)
    for _ in 0..<10 {
      pad(t, 150.0, 100.0, Moved, dy=20.0)
    }
    assert_true(rig.refresh.extent() > 64.0)
    pad(t, 150.0, 100.0, Ended)
    pad(t, 150.0, 100.0, Moved, dy=30.0)
    assert_eq(rig.calls.val, 1)
    for _ in 0..<60 {
      t.pump(ms=16.0)
    }
    assert_eq(rig.refresh.extent(), 56.0)
    // 滚轮往下：先推走 56，剩下的 24 滚内容；再滚回来
    pad(t, 150.0, 100.0, Moved, dy=-80.0, precise=false)
    assert_eq((rig.refresh.extent(), box_of(t, "row-0").y), (0.0, -24.0))
    pad(t, 150.0, 100.0, Moved, dy=60.0, precise=false)
    assert_eq((rig.refresh.extent(), box_of(t, "row-0").y), (36.0, 36.0))
    rig.refresh.finish(t.app())
    t.pump_and_settle()
    assert_eq(box_of(t, "row-0").y, 0.0)
  })
}

///|
test "下拉刷新：第二根手指落下、触点半路被别的手势接管都算取消，不刷新也不卡住" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    refresh_run(t => {
      let rig = refresh_rig(50)
      t.mount_element(() => rig.element(Uniform))
      let finger = finger_down(t, 150.0, 100.0, kind~)
      finger.drag(0.0, 200.0)
      assert_true(rig.refresh.extent() > 64.0)
      // 宿主看到第二根手指就结束滚动，这时手指都还按着
      t
      .window()
      .dispatch_pointer({
        id: 1,
        phase: Down,
        position: { x: 200.0, y: 300.0, },
        time: t.now(),
        more: false,
      })
      |> ignore
      finger.scroll(Ended, 0.0, 0.0) |> ignore
      t.pump_and_settle()
      assert_eq((rig.calls.val, rig.refresh.extent()), (0, 0.0))
    })
  }
  refresh_run(t => {
    let refresh = @kit.PullRefreshState::new()
    let scroll = @ui.ScrollHandle::new()
    let calls = Ref(0)
    t.mount_element(() => {
      let page = @ui.div()
        .size_full()
        .overflow_y_scroll(scroll)
        .child(@ui.div().id("pan").w_full().h(300.0).on_pan((_, _, _) => ()))
      @kit.PullRefresh::new(refresh, scroll, page.into_any())
      .on_refresh((_, _) => calls.val += 1)
      .into_any()
    })
    let finger = finger_down(t, 150.0, 100.0)
    finger.move_by(0.0, 9.0)
    assert_true(refresh.extent() > 0.0)
    finger.move_by(0.0, 9.0)
    assert_eq(finger.owner, Claimed)
    finger.up()
    t.pump_and_settle()
    assert_eq((calls.val, refresh.extent()), (0, 0.0))
  })
}

///|
test "下拉刷新：减少动态效果时照样拖得动，松手和完成直接到位；代码发起的刷新只露出指示器" {
  refresh_run(motion=false, t => {
    let rig = refresh_rig(50)
    t.mount_element(() => rig.element(Uniform))
    let finger = finger_down(t, 150.0, 100.0)
    finger.drag(0.0, 200.0)
    finger.up()
    assert_eq((rig.calls.val, box_of(t, "row-0").y), (1, 56.0))
    rig.refresh.finish(t.app())
    t.redraw()
    assert_eq(box_of(t, "row-0").y, 0.0)
    rig.refresh.start(t.app())
    t.redraw()
    assert_eq((rig.calls.val, box_of(t, "row-0").y), (1, 56.0))
    assert_true(rig.refresh.is_refreshing())
    // 内容不在顶部时不留位置
    rig.scroll.scroll_to(200.0)
    t.redraw()
    assert_eq(box_of(t, "row-5").y, 0.0)
    rig.refresh.finish(t.app())
  })
}

///|
test "下拉刷新：top_inset 只把指示器和它的裁剪挪到标题栏下面，内容位移和阈值不变" {
  refresh_run(t => {
    let refresh = @kit.PullRefreshState::new()
    let scroll = @ui.ScrollHandle::new()
    let calls = Ref(0)
    // 指示器绘制时的位置和裁剪范围
    let drawn : Ref[(@scene.Bounds, @scene.Bounds)?] = Ref(None)
    t.mount_element(() => {
      drawn.val = None
      let page = @ui.div()
        .flex_1()
        .min_h(0.0)
        .w_full()
        .overflow_y_scroll(scroll)
      page.child(@ui.div().flex_none().h(44.0)) |> ignore
      for i in 0..<50 {
        page.child(plain_row(i, 40.0)) |> ignore
      }
      let list = @kit.PullRefresh::new(refresh, scroll, page.into_any())
        .top_inset(44.0)
        .indicator(_ => {
          @ui.canvas((bounds, window) => {
            drawn.val = Some((bounds, window.content_mask().bounds))
          })
          .h(56.0)
          .into_any()
        })
        .on_refresh((_, _) => calls.val += 1)
      @ui.div().size_full().flex_col().child(list).into_any()
    })
    // 露出一半：贴着内容，超出的部分裁在标题栏下沿
    let finger = finger_down(t, 150.0, 200.0)
    finger.drag(0.0, 60.0)
    let shown = refresh.extent()
    assert_true(shown > 20.0 && shown < 40.0)
    assert_eq(box_of(t, "row-0").y, 44.0 + shown)
    guard drawn.val is Some((bounds, mask)) else { fail("没有画指示器") }
    assert_true((bounds.y - (44.0 + shown - 56.0)).abs() < 0.01)
    assert_eq(mask.y, 44.0)
    assert_true((mask.height - shown).abs() < 0.01)
    finger.up()
    t.pump_and_settle()
    assert_eq((calls.val, box_of(t, "row-0").y), (0, 44.0))
    assert_true(drawn.val is None)
    // 过了默认阈值 64 照常触发，停在标题栏下面
    let finger = finger_down(t, 150.0, 200.0)
    finger.drag(0.0, 200.0)
    assert_true(refresh.extent() > 64.0)
    finger.up()
    for _ in 0..<60 {
      t.pump(ms=16.0)
    }
    assert_eq((calls.val, box_of(t, "row-0").y), (1, 100.0))
    guard drawn.val is Some((bounds, mask)) else { fail("没有画指示器") }
    assert_eq((bounds.y, mask.y, mask.height), (44.0, 44.0, 56.0))
    refresh.finish(t.app())
    t.pump_and_settle()
    assert_eq(box_of(t, "row-0").y, 44.0)
  })
}

///|
test "下拉刷新：读屏的自定义动作触发刷新并报告开始和完成" {
  refresh_run(t => {
    let rig = refresh_rig(50)
    t.app().set_locale(@i18n.Locale::of("zh"))
    t.mount_element(() => rig.element(Varied))
    let group = @testing.by_semantic_predicate("带刷新动作", n => {
      n.node.custom_actions().iter().any(a => a.description == "刷新")
    })
    t.semantic_action(group, CustomAction, data=CustomAction(1))
    assert_eq(rig.calls.val, 1)
    assert_true(rig.refresh.is_refreshing())
    rig.refresh.finish(t.app())
    t.pump_and_settle()
    assert_eq(t.announcements().map(a => a.0), ["正在刷新", "刷新完成"])
    // 分组停不住焦点的平台用按钮，双击就刷新
    let button = @testing.by_role(Button, name="刷新")
    t.semantic_tap(button)
    assert_eq(rig.calls.val, 2)
    // 刷新中再点不重复触发
    t.semantic_tap(button)
    assert_eq(rig.calls.val, 2)
    rig.refresh.finish(t.app())
    t.pump_and_settle()
    // 不接鼠标，不挡第一行
    t.tap_at({ x: 150.0, y: 0.5, })
    assert_eq(rig.calls.val, 2)
    t.expect_accessible()
  })
}
