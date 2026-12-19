// 滚动遮罩的测试：gpui-kit 的 `scrollable_mask.rs` 里的行为测试移植成走真实滚轮
// 事件的测试。`mask_wheel` 默认发普通鼠标滚轮的事件（按行、不带阶段）；触控板的
// 滑动是精确的位移，用 `precise=true` 和 `phase` 给出。

///|
fn mask_wheel(
  t : @testing.Tester,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise~ : Bool = false,
  phase~ : @ui.TouchPhase = Moved,
) -> Unit {
  // `scroll_at` 只发不带阶段的精确位移，这里要按行滚动、带阶段的，直接派发，不重画
  t
  .window()
  .dispatch_mouse_event(
    ScrollWheel({
      position: { x, y, },
      delta_x: dx,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise,
      touch_phase: phase,
    }),
  )
}

///|
/// 100x40 的横条：里面是横向滚动的一排 `count` 个 50 宽的格子，遮罩是它的兄弟。
fn mask_strip(
  scroll : @ui.ScrollHandle,
  count : Int32,
  mask : @kit.ScrollableMask?,
) -> @ui.Div {
  let row = @ui.div()
    .size_full()
    .flex_row()
    .overflow_x_scroll(scroll)
    .hide_scrollbars()
  for _ in 0..<count {
    row.child(@ui.div().w(50.0).h(40.0).flex_none()) |> ignore
  }
  let wrapper = @ui.div().w(100.0).h(40.0).child(row)
  if mask is Some(mask) {
    wrapper.child(mask) |> ignore
  }
  wrapper
}

///|
/// 纵向滚动的外层:100 高,里面是一条横条加一块高 300 的空白。
fn mask_in_list(outer : @ui.ScrollHandle, strip : @ui.Div) -> @ui.Div {
  @ui.div()
  .w(100.0)
  .h(100.0)
  .flex_col()
  .overflow_y_scroll(outer)
  .hide_scrollbars()
  .child(strip.flex_none())
  .child(@ui.div().w(100.0).h(300.0).flex_none())
}

///|
test "滚动遮罩：普通滚轮的竖向滚动横着拨条,拨到头后交给外层；往回滚时条先动" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      mask_in_list(
        outer,
        mask_strip(strip, 5, Some(@kit.ScrollableMask::vertical_wheel(strip))),
      )
    }
    t.mount_element(() => tree().into_any())
    assert_eq(strip.max_offset_x(), 150.0)
    assert_eq(outer.max_offset(), 240.0)
    // 往下滚(delta_y < 0)：条往左走
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq((strip.offset_x(), outer.offset()), (30.0, 0.0))
    for _ in 0..<4 {
      mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    }
    assert_eq((strip.offset_x(), outer.offset()), (150.0, 0.0))
    // 到头:交给外层，页面接着滚
    t.redraw()
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq((strip.offset_x(), outer.offset()), (150.0, 30.0))
    // 往回滚：条还不在起点，先回条
    mask_wheel(t, 10.0, 10.0, 0.0, 40.0)
    assert_eq((strip.offset_x(), outer.offset()), (110.0, 30.0))
  })
}

///|
test "滚动遮罩：普通滚轮的遮罩不管带横向分量的事件，留给滚动容器自己" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      mask_in_list(
        outer,
        mask_strip(strip, 5, Some(@kit.ScrollableMask::vertical_wheel(strip))),
      )
    }
    t.mount_element(() => tree().into_any())
    // 对角的事件:遮罩让开，容器按横向分量自己滚；纵向分量不会跑到外层
    mask_wheel(t, 10.0, 10.0, -20.0, -20.0)
    assert_eq((strip.offset_x(), outer.offset()), (20.0, 0.0))
    // 纯横向的事件同样是容器自己的
    mask_wheel(t, 10.0, 10.0, -20.0, 0.0)
    assert_eq((strip.offset_x(), outer.offset()), (40.0, 0.0))
    // 没有滚动量的事件什么也不做
    mask_wheel(t, 10.0, 10.0, 0.0, 0.0)
    assert_eq((strip.offset_x(), outer.offset()), (40.0, 0.0))
  })
}

///|
test "滚动遮罩：横向遮罩不理竖向滚轮（外层接手）；横向事件它吃掉，到头也不冒泡给外层" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      mask_in_list(
        outer,
        mask_strip(strip, 5, Some(@kit.ScrollableMask::new(Horizontal, strip))),
      )
    }
    t.mount_element(() => tree().into_any())
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq((strip.offset_x(), outer.offset()), (0.0, 30.0))
    // 横向分量：条滚
    mask_wheel(t, 10.0, 10.0, -60.0, 0.0)
    assert_eq(strip.offset_x(), 60.0)
    // 滚到头
    mask_wheel(t, 10.0, 10.0, -200.0, 0.0)
    assert_eq(strip.offset_x(), 150.0)
    // 到头以后,横向的事件让一个横向滚动的外层容器看：遮罩吃掉它，外层不动
    let wide = @ui.ScrollHandle::new()
    let nested = () => {
      @ui.div()
      .w(100.0)
      .h(40.0)
      .flex_row()
      .overflow_x_scroll(wide)
      .hide_scrollbars()
      .child(
        mask_strip(strip, 5, Some(@kit.ScrollableMask::new(Horizontal, strip))).flex_none(),
      )
      .child(@ui.div().w(200.0).h(40.0).flex_none())
    }
    t.mount_element(() => nested().into_any())
    mask_wheel(t, 10.0, 10.0, -30.0, 0.0)
    assert_eq((strip.offset_x(), wide.offset_x()), (150.0, 0.0))
    // 没有遮罩时,同样的事件到头后冒泡给了外层
    let bare = @ui.ScrollHandle::new()
    let wide2 = @ui.ScrollHandle::new()
    bare.scroll_to_x(150.0)
    let plain = () => {
      @ui.div()
      .w(100.0)
      .h(40.0)
      .flex_row()
      .overflow_x_scroll(wide2)
      .hide_scrollbars()
      .child(mask_strip(bare, 5, None).flex_none())
      .child(@ui.div().w(200.0).h(40.0).flex_none())
    }
    t.mount_element(() => plain().into_any())
    mask_wheel(t, 10.0, 10.0, -30.0, 0.0)
    assert_eq((bare.offset_x(), wide2.offset_x()), (150.0, 30.0))
  })
}

///|
test "滚动遮罩：内容放得下时,带竖向分量的事件归外层；纯横向的事件仍被吃掉" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      // 外层两个轴都能滚，这样横向、竖向的分量落到它身上都看得见
      @ui.div()
      .w(100.0)
      .h(100.0)
      .overflow_scroll(outer)
      .hide_scrollbars()
      .child(
        mask_strip(strip, 2, Some(@kit.ScrollableMask::new(Horizontal, strip))).flex_none(),
      )
      .child(@ui.div().w(300.0).h(300.0).flex_none())
    }
    t.mount_element(() => tree().into_any())
    assert_eq(strip.max_offset_x(), 0.0)
    // 横向占优但带一点竖向：遮罩让开，整个事件归外层
    mask_wheel(t, 10.0, 10.0, -30.0, -5.0)
    assert_eq(
      (strip.offset_x(), outer.offset_x(), outer.offset()),
      (0.0, 30.0, 5.0),
    )
    // 纯竖向：外层
    mask_wheel(t, 10.0, 10.0, 0.0, -10.0)
    assert_eq(
      (strip.offset_x(), outer.offset_x(), outer.offset()),
      (0.0, 30.0, 15.0),
    )
    // 纯横向：遮罩吃掉，没有滚过去的距离也不冒泡给外层
    mask_wheel(t, 10.0, 10.0, -30.0, 0.0)
    assert_eq(
      (strip.offset_x(), outer.offset_x(), outer.offset()),
      (0.0, 30.0, 15.0),
    )
  })
}

///|
test "滚动遮罩：被别的元素盖住时不响应" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let tree = (covered : Bool) => {
      let wrapper = mask_strip(
        strip,
        5,
        Some(@kit.ScrollableMask::vertical_wheel(strip)),
      )
      if covered {
        wrapper.child(
          @ui.div().absolute().top(0.0).left(0.0).size(100.0).occlude(),
        )
        |> ignore
      }
      @ui.div().w(100.0).h(40.0).child(wrapper)
    }
    t.mount_element(() => tree(true).into_any())
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq(strip.offset_x(), 0.0)
    // 盖板拿走以后同样的事件能滚
    t.mount_element(() => tree(false).into_any())
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq(strip.offset_x(), 30.0)
  })
}

///|
test "滚动遮罩：只有真的拨动了内容的横向步才记为认领，顶着边缘的不算" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    t.pump(ms=100.0)
    let tree = () => {
      mask_strip(strip, 5, Some(@kit.ScrollableMask::new(Horizontal, strip)))
    }
    t.mount_element(() => tree().into_any())
    // 往左滚 20：内容左移，记下
    mask_wheel(t, 10.0, 10.0, -20.0, 0.0)
    let claim = @kit.last_horizontal_scroll_claim().unwrap()
    assert_eq((claim.at(), claim.delta_x()), (100.0, -20.0))
    // 往回滚 5：内容右移,记下新的一步
    t.pump(ms=100.0)
    mask_wheel(t, 10.0, 10.0, 5.0, 0.0)
    let claim = @kit.last_horizontal_scroll_claim().unwrap()
    assert_eq((claim.at(), claim.delta_x()), (200.0, 5.0))
    // 滚到起点以后再往右：顶着边缘，不记
    strip.scroll_to_x(0.0)
    t.redraw()
    t.pump(ms=100.0)
    mask_wheel(t, 10.0, 10.0, 40.0, 0.0)
    let claim = @kit.last_horizontal_scroll_claim().unwrap()
    assert_eq(claim.at(), 200.0)
    // 滚到最右再往左：同样不记
    strip.scroll_to_x(150.0)
    t.redraw()
    t.pump(ms=100.0)
    mask_wheel(t, 10.0, 10.0, -40.0, 0.0)
    assert_eq(@kit.last_horizontal_scroll_claim().unwrap().at(), 200.0)
  })
}

///|
test "滚动遮罩：一次只许一个方向，两个分量都有时大的那个算数" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      mask_in_list(
        outer,
        mask_strip(strip, 5, Some(@kit.ScrollableMask::new(Horizontal, strip))),
      )
    }
    t.mount_element(() => tree().into_any())
    // 横向占优：竖向分量丢掉，只滚条
    mask_wheel(t, 10.0, 10.0, -40.0, -10.0)
    assert_eq((strip.offset_x(), outer.offset()), (40.0, 0.0))
    // 竖向占优:遮罩不管，外层按竖向分量滚（横向分量由条自己的容器按横向滚）
    mask_wheel(t, 10.0, 10.0, -10.0, -40.0)
    assert_eq(outer.offset(), 40.0)
  })
}

///|
/// 竖向遮罩:100 高的列表里 4 项 50 高,遮罩是列表的兄弟。
fn mask_list(inner : @ui.ScrollHandle, mask : @kit.ScrollableMask?) -> @ui.Div {
  let list = @ui.div()
    .size_full()
    .flex_col()
    .overflow_y_scroll(inner)
    .hide_scrollbars()
  for _ in 0..<4 {
    list.child(@ui.div().w(100.0).h(50.0).flex_none()) |> ignore
  }
  let wrapper = @ui.div().w(100.0).h(100.0).child(list)
  if mask is Some(mask) {
    wrapper.child(mask) |> ignore
  }
  wrapper
}

///|
test "滚动遮罩：竖向遮罩先滚自己，到头把事件交给外层；没有可滚的距离时也交给外层" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let inner = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      mask_in_list(
        outer,
        mask_list(inner, Some(@kit.ScrollableMask::new(Vertical, inner))),
      )
    }
    t.mount_element(() => tree().into_any())
    assert_eq(inner.max_offset(), 100.0)
    mask_wheel(t, 10.0, 10.0, 0.0, -60.0)
    assert_eq((inner.offset(), outer.offset()), (60.0, 0.0))
    // 只剩 40 可滚：滚到头，多出来的不往外溢
    mask_wheel(t, 10.0, 10.0, 0.0, -60.0)
    assert_eq((inner.offset(), outer.offset()), (100.0, 0.0))
    // 到头了：外层接手
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq((inner.offset(), outer.offset()), (100.0, 30.0))
    // 往回滚：先回里面的
    mask_wheel(t, 10.0, 10.0, 0.0, 30.0)
    assert_eq((inner.offset(), outer.offset()), (70.0, 30.0))
    // 没有可滚的距离：直接交给外层
    let short = @ui.ScrollHandle::new()
    let outer2 = @ui.ScrollHandle::new()
    let tree2 = () => {
      let list = @ui.div()
        .size_full()
        .flex_col()
        .overflow_y_scroll(short)
        .hide_scrollbars()
      list.child(@ui.div().w(100.0).h(50.0).flex_none()) |> ignore
      let wrapper = @ui.div()
        .w(100.0)
        .h(100.0)
        .child(list)
        .child(@kit.ScrollableMask::new(Vertical, short))
      mask_in_list(outer2, wrapper)
    }
    t.mount_element(() => tree2().into_any())
    mask_wheel(t, 10.0, 10.0, 0.0, -20.0)
    assert_eq((short.offset(), outer2.offset()), (0.0, 20.0))
  })
}

///|
test "滚动遮罩：竖向遮罩只看竖向分量，横向占优的事件继续往外传" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let inner = @ui.ScrollHandle::new()
    let wide = @ui.ScrollHandle::new()
    let tree = () => {
      @ui.div()
      .w(100.0)
      .h(100.0)
      .flex_row()
      .overflow_x_scroll(wide)
      .hide_scrollbars()
      .child(
        mask_list(inner, Some(@kit.ScrollableMask::new(Vertical, inner))).flex_none(),
      )
      .child(@ui.div().w(200.0).h(100.0).flex_none())
    }
    t.mount_element(() => tree().into_any())
    // 竖向占优、带一点横向：只滚列表
    mask_wheel(t, 10.0, 10.0, -5.0, -30.0)
    assert_eq((inner.offset(), wide.offset_x()), (30.0, 0.0))
    // 横向占优：遮罩不管，外层的横向容器接手
    mask_wheel(t, 10.0, 10.0, -30.0, -5.0)
    assert_eq((inner.offset(), wide.offset_x()), (30.0, 30.0))
  })
}

///|
test "菜单栏：窄得放不下时，竖向滚轮和横向滚动都能把菜单名横着拨开，已经拨开的菜单照常打开" {
  kit_run(width=400.0, height=300.0, motion=true, t => {
    let window = t.window()
    let log : Array[String] = []
    let editor = window.app().focus_handle()
    editor.focus(window)
    let bar = @kit.AppMenuBar::new(window.app(), [
      {
        name: "文件文件文件",
        items: [@kit.OwnedMenuItem::action("甲", menu_open)],
      },
      {
        name: "编辑编辑编辑",
        items: [@kit.OwnedMenuItem::action("乙", menu_copy)],
      },
      {
        name: "视图视图视图",
        items: [@kit.OwnedMenuItem::action("丙", menu_paste)],
      },
    ])
    let root = () => {
      @ui.div()
      .size_full()
      .on_action(menu_open, (_, _) => log.push("open"))
      .on_action(menu_copy, (_, _) => log.push("copy"))
      .on_action(menu_paste, (_, _) => log.push("paste"))
      .child(@ui.div().id("bar").w(110.0).h(30.0).child(bar))
      .child(@ui.div().id("editor").h(100.0).track_focus(editor))
    }
    t.mount_element(() => root().into_any())
    let app = window.app()
    let first = bar.read(app).menu_bounds(app, 0)
    let last = bar.read(app).menu_bounds(app, 2)
    // 三个菜单名不会被挤窄:最后一个在窗口 110 宽的条外面
    assert_true(last.x > 110.0)
    // 竖向滚轮拨开
    t.hover_at({ x: first.x + 5.0, y: first.y + 5.0, })
    mask_wheel(t, first.x + 5.0, first.y + 5.0, 0.0, -30.0)
    t.redraw()
    assert_true(bar.read(app).menu_bounds(app, 0).x < first.x - 20.0)
    // 横向滚动同样拨开
    let before = bar.read(app).menu_bounds(app, 0).x
    mask_wheel(t, 20.0, 15.0, -20.0, 0.0)
    t.redraw()
    assert_true(bar.read(app).menu_bounds(app, 0).x < before - 10.0)
    // 往回滚到头:菜单名回到原位
    mask_wheel(t, 20.0, 15.0, 0.0, 1000.0)
    t.redraw()
    assert_eq(bar.read(app).menu_bounds(app, 0).x, first.x)
    // 滚到最右，点最后一个菜单名：它的菜单打开
    mask_wheel(t, 20.0, 15.0, 0.0, -1000.0)
    t.redraw()
    let last = bar.read(app).menu_bounds(app, 2)
    assert_true(last.right() <= 110.5)
    menu_bar_click_name(t, bar, 2)
    t.redraw()
    assert_eq(menu_bar_selected(bar, window), Some(2))
    let menu = bar.read(app).open_menu(app).unwrap()
    menu_click_item(t, menu, 0)
    assert_eq(log, ["paste"])
  })
}

///|
test "滚动遮罩：普通滚轮的遮罩只拨按行的滚动，触控板精确的竖向滑动交给外层" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    let tree = () => {
      mask_in_list(
        outer,
        mask_strip(strip, 5, Some(@kit.ScrollableMask::vertical_wheel(strip))),
      )
    }
    t.mount_element(() => tree().into_any())
    // 触控板竖着滑：条不横着走，页面照常滚
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0, precise=true)
    assert_eq((strip.offset_x(), outer.offset()), (0.0, 30.0))
    // 普通鼠标滚轮：条横着走
    mask_wheel(t, 10.0, 10.0, 0.0, -30.0)
    assert_eq((strip.offset_x(), outer.offset()), (30.0, 30.0))
  })
}

///|
test "滚动遮罩：触控板的滑动按一次手势锁定轴，隔开或者重新按下才开始新的手势" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let strip = @ui.ScrollHandle::new()
    let outer = @ui.ScrollHandle::new()
    t.pump(ms=100.0)
    let tree = () => {
      mask_in_list(
        outer,
        mask_strip(strip, 5, Some(@kit.ScrollableMask::new(Horizontal, strip))),
      )
    }
    t.mount_element(() => tree().into_any())
    // 横向占优的一下：这次手势锁定横向
    mask_wheel(t, 10.0, 10.0, -40.0, -10.0, precise=true)
    assert_eq((strip.offset_x(), outer.offset()), (40.0, 0.0))
    // 同一次手势里变成竖向占优：还归横条，页面不滚
    mask_wheel(t, 10.0, 10.0, -10.0, -40.0, precise=true)
    assert_eq((strip.offset_x(), outer.offset()), (50.0, 0.0))
    // 隔了不到一次手势的间隔又扫：接着锁定
    t.pump(ms=20.0)
    mask_wheel(t, 10.0, 10.0, -10.0, -40.0, precise=true)
    assert_eq((strip.offset_x(), outer.offset()), (60.0, 0.0))
    // 停下来再扫：新的手势按这一次的方向算，横条让给页面
    t.pump(ms=80.0)
    mask_wheel(t, 10.0, 10.0, -10.0, -40.0, precise=true)
    assert_eq((strip.offset_x(), outer.offset()), (60.0, 40.0))
    // 手指重新按下也是新的手势
    mask_wheel(t, 10.0, 10.0, -40.0, -10.0, precise=true, phase=Started)
    mask_wheel(t, 10.0, 10.0, -10.0, -40.0, precise=true)
    assert_eq((strip.offset_x(), outer.offset()), (110.0, 40.0))
    t.pump(ms=10.0)
    mask_wheel(t, 10.0, 10.0, -10.0, -40.0, precise=true, phase=Started)
    assert_eq((strip.offset_x(), outer.offset()), (110.0, 80.0))
  })
}
