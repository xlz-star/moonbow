///|
/// 在计数器窗口里跑一段测试。
fn with_counter(
  f : (@testing.Tester, @ui.Entity[@showcase.Counter]) -> Unit raise,
) -> Unit raise {
  @testing.run(
    setup=@showcase.setup_counter,
    width=@showcase.counter_width,
    height=@showcase.counter_height,
    t => f(t, t.mount(@showcase.Counter::new)),
  )
}

///|
test "计数器：点击按钮改变计数，界面跟着更新" {
  with_counter((t, counter) => {
    t.tap(@testing.by_text("加一 +"))
    t.tap(@testing.by_text("加一 +"))
    t.expect_one(@testing.by_text("2"))
    t.tap(@testing.by_text("减一 −"))
    t.expect_one(@testing.by_text("1"))
    t.tap(@testing.by_text("清零"))
    assert_eq(t.read(counter).count(), 0)
    t.expect_accessible()
  })
}

///|
test "计数器：按键绑定在计数器内生效，`+` 按输入的字符匹配" {
  with_counter((t, counter) => {
    t.press("= + up")
    assert_eq(t.read(counter).count(), 3)
    t.press("- down")
    assert_eq(t.read(counter).count(), 1)
    t.press("r")
    assert_eq(t.read(counter).count(), 0)
  })
}

///|
test "计数器：Tab 切到按钮后回车触发它，按钮获得焦点时计数器的按键绑定仍然生效" {
  with_counter((t, counter) => {
    t.press("tab enter")
    assert_eq(t.read(counter).count(), -1)
    t.press("tab tab space")
    assert_eq(t.read(counter).count(), 0)
    t.press("=")
    assert_eq(t.read(counter).count(), 1)
  })
}
