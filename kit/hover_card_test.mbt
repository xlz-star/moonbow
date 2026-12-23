// 悬停卡片的行为测试，移植自 gpui-kit `hover_card.rs` 的测试：打开、关闭各有延迟，
// 每次状态变化只通知一次，触屏上点触发元素切换、点外面收起，`trigger_style`
// 作用在锚定的容器上；再加上鼠标从触发元素移进卡片不收起、键盘焦点和 Esc。

///|
fn hover_card_demo(
  log : Array[Bool],
  tap~ : Bool = false,
  open_delay~ : Double = 100.0,
  close_delay~ : Double = 100.0,
) -> @ui.AnyElement {
  @ui.div()
  .size_full()
  .child(
    @ui.div()
    .absolute()
    .left(100.0)
    .top(40.0)
    .child(
      @kit.HoverCard::new("hc")
      .tap_to_open(tap)
      .open_delay(open_delay)
      .close_delay(close_delay)
      .on_open_change((open, _, _) => log.push(open))
      .trigger(@ui.div().id("target").size(20.0))
      .content((_, _, _) => @ui.div().id("body").size(30.0).into_any()),
    ),
  )
  .into_any()
}

///|
test "悬停卡片：停在触发元素上满打开延迟才出现，移开满关闭延迟才收起，每次变化通知一次" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log))
    t.hover(@testing.by_id("target"))
    t.pump(ms=90.0)
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [])
    t.pump(ms=20.0)
    t.expect_one(@testing.by_id("body"))
    assert_eq(log, [true])
    t.hover_at({ x: 10.0, y: 190.0, })
    t.pump(ms=90.0)
    t.expect_one(@testing.by_id("body"))
    t.pump_and_settle()
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [true, false])
  })
}

///|
test "悬停卡片：鼠标在打开延迟内离开就不打开" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log))
    t.hover(@testing.by_id("target"))
    t.pump(ms=50.0)
    t.hover_at({ x: 10.0, y: 190.0, })
    t.pump(ms=300.0)
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [])
  })
}

///|
test "悬停卡片：鼠标从触发元素移进卡片不收起，离开卡片才收起" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log))
    t.hover(@testing.by_id("target"))
    t.pump(ms=110.0)
    t.expect_one(@testing.by_id("body"))
    // 卡片在触发元素下方，移进去
    t.hover(@testing.by_id("body"))
    t.pump(ms=500.0)
    t.expect_one(@testing.by_id("body"))
    assert_eq(log, [true])
    t.hover_at({ x: 10.0, y: 190.0, })
    t.pump(ms=110.0)
    t.pump_and_settle()
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [true, false])
  })
}

///|
test "悬停卡片：鼠标直接离开窗口也会收起" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log))
    t.hover(@testing.by_id("target"))
    t.pump(ms=110.0)
    t.expect_one(@testing.by_id("body"))
    t.mouse_exit()
    t.pump(ms=150.0)
    t.pump_and_settle()
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [true, false])
  })
}

///|
test "悬停卡片：键盘焦点到触发元素立即打开，Esc 立即收起" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(
        @kit.HoverCard::new("hc")
        .on_open_change((open, _, _) => log.push(open))
        .trigger(@kit.Button::new("b").label("详情"))
        .content((_, _, _) => @ui.div().id("body").size(30.0).into_any()),
      )
      .into_any()
    })
    t.press("tab")
    t.expect_one(@testing.by_id("body"))
    assert_eq(log, [true])
    t.press("escape")
    t.pump_and_settle()
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [true, false])
  })
}

///|
test "悬停卡片：触屏模式忽略悬停，点触发元素切换，点卡片外面收起，点卡片里面不收" {
  kit_run(input=Touch, t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log, tap=true))
    t.tap(@testing.by_id("target"))
    t.expect_one(@testing.by_id("body"))
    assert_eq(log, [true])
    // 点卡片里面：不收
    t.tap(@testing.by_id("body"))
    t.expect_one(@testing.by_id("body"))
    assert_eq(log, [true])
    // 再点触发元素：切换成收起
    t.tap(@testing.by_id("target"))
    t.pump_and_settle()
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [true, false])
    // 再打开，点外面收起
    t.tap(@testing.by_id("target"))
    t.expect_one(@testing.by_id("body"))
    t.tap_at({ x: 10.0, y: 190.0, })
    t.pump_and_settle()
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [true, false, true, false])
  })
}

///|
test "悬停卡片：触屏模式下鼠标悬停不打开" {
  kit_run(t => {
    let log : Array[Bool] = []
    t.mount_element(() => hover_card_demo(log, tap=true))
    t.hover(@testing.by_id("target"))
    t.pump(ms=2000.0)
    t.expect_none(@testing.by_id("body"))
    assert_eq(log, [])
  })
}

///|
test "悬停卡片：trigger_style 作用在锚定的容器上，卡片跟着容器的边走" {
  let right_edge = (styled : Bool) => {
    kit_eval(width=400.0, t => {
      t.mount_element(() => {
        @ui.div()
        .size_full()
        .child(
          @kit.h_flex()
          .absolute()
          .left(100.0)
          .top(100.0)
          .w(200.0)
          .child(
            @kit.HoverCard::new("hc")
            .appearance(false)
            .open_delay(0.0)
            .anchor(TopRight)
            .trigger_style(root => if styled { root.w_full() } else { root })
            .trigger(@ui.div().id("target").size(40.0))
            .content((_, _, _) => @ui.div().id("body").size(20.0).into_any()),
          ),
        )
        .into_any()
      })
      t.hover_at({ x: 110.0, y: 110.0, })
      t.pump(ms=200.0)
      t.one(@testing.by_id("body")).node.bounds.right()
    })
  }
  // 容器按内容定宽：卡片右边贴着 40 像素宽触发元素的右边（140）；`w_full`
  // 把容器撑到 200：右边是 300
  assert_eq(right_edge(false), 140.0)
  assert_eq(right_edge(true), 300.0)
}
