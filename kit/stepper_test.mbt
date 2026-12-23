// 步骤条的行为测试，移植自 gpui-kit `stepper/tests.rs`：每个指示点是键盘焦点停靠点，
// 回车、空格各触发一次点击，禁用后不可达；再加上点击回调、已到达步骤的颜色、
// 横排竖排和从右往左的位置。

///|
fn stepper_demo(
  log : Array[Int32],
  selected~ : Int32 = 0,
  disabled~ : Bool = false,
) -> @kit.Stepper {
  @kit.Stepper::new("s")
  .items([
    @kit.StepperItem::new().title("账号"),
    @kit.StepperItem::new().title("资料").description("填写姓名"),
    @kit.StepperItem::new().title("完成"),
  ])
  .selected_index(selected)
  .disabled(disabled)
  .on_click((step, _, _) => log.push(step))
}

///|
test "步骤条：点哪一步就用那一步的序号调用 on_click" {
  kit_run(input=Touch, t => {
    let log : Array[Int32] = []
    t.mount_element(() => stepper_demo(log).into_any())
    t.tap(@testing.by_id("s-2"))
    t.tap(@testing.by_id("s-0"))
    assert_eq(log, [2, 0])
  })
}

///|
test "步骤条：指示点是键盘焦点停靠点，回车、空格各触发一次，按 Tab 依次走过各步" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => stepper_demo(log).into_any())
    t.press("tab")
    t.press("enter")
    t.press("space")
    assert_eq(log, [0, 0])
    t.press("tab")
    t.press("enter")
    assert_eq(log, [0, 0, 1])
  })
}

///|
test "步骤条：禁用后不进 Tab 顺序，点击、回车、空格都没有反应；单步禁用只影响那一步" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => stepper_demo(log, disabled=true).into_any())
    t.press("tab")
    assert_false(t.exists(@testing.focused()))
    t.press("enter")
    t.press("space")
    t.tap(@testing.by_id("s-1"))
    assert_eq(log, [])
    // 只禁用中间一步：Tab 从第一步直接到第三步
    t.mount_element(() => {
      @kit.Stepper::new("s")
      .items([
        @kit.StepperItem::new(),
        @kit.StepperItem::new().disabled(true),
        @kit.StepperItem::new(),
      ])
      .on_click((step, _, _) => log.push(step))
      .into_any()
    })
    t.press("tab")
    t.press("tab")
    t.press("enter")
    assert_eq(log, [2])
    t.tap(@testing.by_id("s-1"))
    assert_eq(log, [2])
  })
}

///|
test "步骤条：序号不大于当前步的指示点用主色，之后的用次要色；走过的步骤后面的连接线用主色" {
  kit_run(t => {
    let theme = @kit.Theme::global()
    t.mount_element(() => stepper_demo([], selected=1).into_any())
    let dot = (i : Int32) => t.one(@testing.by_id("s-\{i}-dot")).node.background
    assert_eq(dot(0), Some(theme.colors.primary))
    assert_eq(dot(1), Some(theme.colors.primary))
    assert_eq(dot(2), Some(theme.colors.secondary))
    let line = (i : Int32) => {
      t.one(@testing.by_id("s-\{i}-line")).node.background
    }
    // 第 0 步已经走过：它后面的线是主色；第 1 步是当前步，后面的线还是边框色
    assert_eq(line(0), Some(theme.colors.primary))
    assert_eq(line(1), Some(theme.colors.border))
  })
}

///|
test "步骤条：横排的各步从左到右，从右往左的布局里反过来；竖排从上到下" {
  kit_run(width=400.0, t => {
    t.mount_element(() => stepper_demo([]).into_any())
    let x = (i : Int32) => t.one(@testing.by_id("s-\{i}")).node.bounds.x
    assert_true(x(0) < x(1) && x(1) < x(2))
    // 连接线夹在两个指示点之间
    let line = t.one(@testing.by_id("s-0-line")).node.bounds
    let dot0 = t.one(@testing.by_id("s-0-dot")).node.bounds
    assert_true(line.x >= dot0.right())
    assert_true(line.right() <= x(1))
  })
  kit_run(width=400.0, direction=Rtl, t => {
    t.mount_element(() => stepper_demo([]).into_any())
    let x = (i : Int32) => t.one(@testing.by_id("s-\{i}")).node.bounds.x
    assert_true(x(0) > x(1) && x(1) > x(2))
    let line = t.one(@testing.by_id("s-0-line")).node.bounds
    let dot0 = t.one(@testing.by_id("s-0-dot")).node.bounds
    assert_true(line.right() <= dot0.x)
  })
  kit_run(height=300.0, t => {
    t.mount_element(() => {
      @kit.Stepper::new("s")
      .items([
        @kit.StepperItem::new().title("甲"),
        @kit.StepperItem::new().title("乙"),
      ])
      .vertical()
      .into_any()
    })
    let y0 = t.one(@testing.by_id("s-0")).node.bounds.y
    let y1 = t.one(@testing.by_id("s-1")).node.bounds.y
    assert_true(y1 > y0)
    // 竖排的指示点在同一列
    let a = t.one(@testing.by_id("s-0-dot")).node.bounds
    let b = t.one(@testing.by_id("s-1-dot")).node.bounds
    assert_eq(a.x, b.x)
  })
}

///|
test "步骤条：特小号只画点不写序号；序号和自定义图标二选一" {
  kit_run(t => {
    t.mount_element(() => {
      @kit.Stepper::new("s")
      .items([@kit.StepperItem::new(), @kit.StepperItem::new()])
      .with_size(XSmall)
      .into_any()
    })
    assert_false(t.exists(@testing.by_text("1")))
    t.mount_element(() => {
      @kit.Stepper::new("s")
      .items([@kit.StepperItem::new().icon(Check), @kit.StepperItem::new()])
      .into_any()
    })
    // 第一步用图标，没有序号 1；第二步写序号 2
    assert_false(t.exists(@testing.by_text("1")))
    t.expect_one(@testing.by_text("2"))
  })
}
