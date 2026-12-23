// 状态栏的测试：三个区域的位置、中间区域的对齐规则、从右往左。

///|
/// 在 300 宽的窗口里画一个状态栏，文字用 12 像素的方块字体（每个字 12 像素宽）。
fn status_bar_bounds(
  left~ : Bool,
  right~ : Bool,
  center~ : Bool,
  direction~ : @ui.LayoutDirection = Ltr,
) -> Map[String, @scene.Bounds] raise {
  kit_eval(width=300.0, direction~, t => {
    t.mount_element(() => {
      let bar = @kit.StatusBar::new()
      if left {
        bar.left("左") |> ignore
      }
      if right {
        bar.right("右") |> ignore
      }
      if center {
        bar.child("中") |> ignore
      }
      @ui.div().w(300.0).child(bar).into_any()
    })
    let out : Map[String, @scene.Bounds] = Map([])
    for name in ["左", "中", "右"] {
      if t.exists(@testing.by_text(name)) {
        out[name] = t.one(@testing.by_text(name)).node.bounds
      }
    }
    out
  })
}

///|
test "状态栏：左右两端的内容钉在两边，中间的内容居中" {
  let b = status_bar_bounds(left=true, right=true, center=true)
  // 内边距 8 像素
  assert_eq(b["左"].x, 8.0)
  assert_eq(b["右"].x + b["右"].width, 292.0)
  assert_true((b["中"].x + b["中"].width / 2.0 - 150.0).abs() < 1.5)
}

///|
test "状态栏：只有左边时中间的内容靠终点边；只有右边或都没有时靠起点边" {
  let only_left = status_bar_bounds(left=true, right=false, center=true)
  assert_eq(only_left["中"].x + only_left["中"].width, 292.0)
  let only_right = status_bar_bounds(left=false, right=true, center=true)
  assert_eq(only_right["中"].x, 8.0)
  let neither = status_bar_bounds(left=false, right=false, center=true)
  assert_eq(neither["中"].x, 8.0)
}

///|
test "状态栏：从右往左时左区域在右边、右区域在左边" {
  let b = status_bar_bounds(left=true, right=true, center=true, direction=Rtl)
  assert_eq(b["左"].x + b["左"].width, 292.0)
  assert_eq(b["右"].x, 8.0)
}

///|
test "状态栏：有顶部边框，底色取状态栏令牌，高度是文字加上下内边距" {
  kit_run(width=300.0, t => {
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(@kit.StatusBar::new().left("左").refine(d => d.id("bar")))
      .into_any()
    })
    let bar = t.one(@testing.by_id("bar")).node
    // 0.75rem 的字，行高按字号的 1.25 倍之类取决于排版，这里只要求上下各有 4 像素内边距
    // 和 1 像素顶边框：比文字高至少 9 像素
    let text = t.one(@testing.by_text("左")).node.bounds
    assert_true(bar.bounds.height >= text.height + 9.0)
    assert_eq(bar.bounds.width, 300.0)
    assert_true(
      near(bar.background.unwrap(), @kit.Theme::global().colors.status_bar),
    )
  })
}
