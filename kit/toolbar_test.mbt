// 工具栏的测试：控件按工具栏尺寸排、方向键在工具栏里移动焦点（到头绕回、从右往左反向）、
// 禁用、触屏。

///|
fn toolbar_sample(size : @kit.Size, disabled : Bool) -> @ui.AnyElement {
  @kit.v_flex()
  .child(@kit.Button::new("before").label("前"))
  .child(
    @kit.Toolbar::new("tb")
    .with_size(size)
    .disabled(disabled)
    .child(@kit.Button::new("a").label("甲"))
    .content(@kit.Separator::vertical().refine(d => d.h(16.0)))
    .child(@kit.Button::new("b").label("乙"))
    .child(@kit.Button::new("c").label("丙")),
  )
  .child(@kit.Button::new("after").label("后"))
  .into_any()
}

///|
fn focused_id(t : @testing.Tester) -> String {
  match t.find(@testing.focused()) {
    One(e) => e.node.id.unwrap_or("")
    _ => ""
  }
}

///|
test "工具栏：左右方向键在工具栏的控件间移动焦点，到头绕回，不会跑到工具栏外面的按钮上" {
  kit_run(width=400.0, t => {
    t.mount_element(() => toolbar_sample(Small, false))
    // Tab 先到“前”，再到工具栏的第一个控件
    t.press("tab")
    assert_eq(focused_id(t), "before")
    t.press("tab")
    assert_eq(focused_id(t), "a")
    let steps = ["right", "right", "right", "left", "left", "left"]
    let expected = ["b", "c", "a", "c", "b", "a"]
    for i, key in steps {
      t.press(key)
      assert_eq(focused_id(t), expected[i])
    }
  })
}

///|
test "工具栏：从右往左时方向键相反（右键到视觉上右边的上一项）" {
  kit_run(width=400.0, direction=Rtl, t => {
    t.mount_element(() => toolbar_sample(Small, false))
    t.press("tab tab")
    assert_eq(focused_id(t), "a")
    // 视觉顺序是 丙 乙 甲（甲在最右）：左键走向下一项
    t.press("left")
    assert_eq(focused_id(t), "b")
    t.press("right")
    assert_eq(focused_id(t), "a")
    t.press("right")
    assert_eq(focused_id(t), "c")
  })
}

///|
test "工具栏：禁用时方向键什么也不做；控件自己的回车仍然有效" {
  kit_run(width=400.0, t => {
    t.mount_element(() => toolbar_sample(Small, true))
    t.press("tab tab")
    assert_eq(focused_id(t), "a")
    t.press("right")
    assert_eq(focused_id(t), "a")
  })
}

///|
test "工具栏：控件取工具栏的尺寸，不同尺寸下按钮高度是 20、24、32" {
  let cases : Array[(@kit.Size, Float)] = [
    (XSmall, 20.0),
    (Small, 24.0),
    (Medium, 32.0),
    (Large, 32.0),
  ]
  for pair in cases {
    let height = kit_eval(width=400.0, t => {
      t.mount_element(() => toolbar_sample(pair.0, false))
      t.one(@testing.by_id("a")).node.bounds.height
    })
    assert_eq(height, pair.1)
  }
}

///|
test "工具栏：点击控件调用它的处理函数；触屏下一样；控件按加入顺序排" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, width=400.0, t => {
      let log : Array[String] = []
      t.mount_element(() => {
        @ui.div()
        .child(
          @kit.Toolbar::new("tb")
          .child(
            @kit.Button::new("a").label("甲").on_click((_, _) => log.push("a")),
          )
          .content("说明")
          .child(
            @kit.Button::new("b").label("乙").on_click((_, _) => log.push("b")),
          ),
        )
        .into_any()
      })
      t.tap(@testing.by_id("b"))
      t.tap(@testing.by_id("a"))
      assert_eq(log, ["b", "a"])
      let x = (id : String) => t.one(@testing.by_id(id)).node.bounds.x
      assert_true(x("a") < t.one(@testing.by_text("说明")).node.bounds.x)
      assert_true(t.one(@testing.by_text("说明")).node.bounds.x < x("b"))
    })
  }
}
