// 评分的行为测试，移植自 gpui-kit `rating.rs` 的测试：星星可以用键盘到达、回车
// 空格选中，禁用后不可达，`value` 和 `max` 的设置顺序无关；再加上点击、悬停预览、
// 外部评分变化、从右往左的布局。

///|
/// 评分 `id` 里点亮（评分色）的星数：每颗星里的图标颜色是评分色就算点亮。
fn rating_lit(t : @testing.Tester, id : String, max : Int32) -> Int32 raise {
  let yellow = @kit.Theme::global().colors.yellow
  let mut lit = 0
  for i in 1..<=max {
    let star = @testing.by_kind(Svg).descendant(of=@testing.by_id("\{id}-\{i}"))
    let node = t.one(star).node
    if node.color is Some(color) && near(color, yellow) {
      lit += 1
    }
  }
  lit
}

///|
test "评分：点哪颗评到哪颗，再点当前评分的那颗减一，点第一颗星的评分 1 回到 0" {
  kit_run(input=Touch, t => {
    let log : Array[Int32] = []
    t.mount_element(() => {
      @kit.Rating::new("r").max(3).on_click((v, _, _) => log.push(v)).into_any()
    })
    t.tap(@testing.by_id("r-2"))
    assert_eq(rating_lit(t, "r", 3), 2)
    t.tap(@testing.by_id("r-3"))
    assert_eq(rating_lit(t, "r", 3), 3)
    // 点当前评分的那颗：减一
    t.tap(@testing.by_id("r-3"))
    assert_eq(rating_lit(t, "r", 3), 2)
    // 点评分以内的星：回到它的前一颗
    t.tap(@testing.by_id("r-1"))
    assert_eq(rating_lit(t, "r", 3), 0)
    assert_eq(log, [2, 3, 2, 0])
  })
}

///|
test "评分：鼠标悬停在第几颗星上就把前面几颗预览成评分色，离开后还原" {
  kit_run(t => {
    t.mount_element(() => @kit.Rating::new("r").max(5).value(1).into_any())
    assert_eq(rating_lit(t, "r", 5), 1)
    t.hover(@testing.by_id("r-4"))
    assert_eq(rating_lit(t, "r", 5), 4)
    // 鼠标移到评分外面
    t.hover_at({ x: 290.0, y: 190.0, })
    assert_eq(rating_lit(t, "r", 5), 1)
    // 鼠标直接离开窗口也还原
    t.hover(@testing.by_id("r-2"))
    assert_eq(rating_lit(t, "r", 5), 2)
    t.mouse_exit()
    assert_eq(rating_lit(t, "r", 5), 1)
  })
}

///|
test "评分：每颗星是 Tab 停靠点，回车选中当前星，空格选中下一颗聚焦的星" {
  kit_run(t => {
    let picks : Array[Int32] = []
    t.mount_element(() => {
      @kit.Rating::new("r")
      .max(3)
      .on_click((v, _, _) => picks.push(v))
      .into_any()
    })
    t.press("tab")
    t.press("enter")
    assert_eq(picks, [1])
    t.press("tab")
    t.press("space")
    assert_eq(picks, [1, 2])
    assert_eq(rating_lit(t, "r", 3), 2)
  })
}

///|
test "评分：禁用后不进 Tab 顺序，点击和回车都没有反应" {
  kit_run(t => {
    let picks : Array[Int32] = []
    t.mount_element(() => {
      @kit.Rating::new("r")
      .max(3)
      .disabled(true)
      .on_click((v, _, _) => picks.push(v))
      .into_any()
    })
    t.press("tab")
    assert_false(t.exists(@testing.focused()))
    t.press("enter")
    t.tap(@testing.by_id("r-2"))
    assert_eq(picks, [])
    assert_eq(rating_lit(t, "r", 3), 0)
  })
}

///|
test "评分：value 和 max 的设置顺序无关，比 max 大的评分显示成 max" {
  kit_run(width=600.0, t => {
    t.mount_element(() => {
      @kit.v_flex()
      .child(@kit.Rating::new("a").value(7).max(10))
      .child(@kit.Rating::new("b").max(10).value(7))
      .child(@kit.Rating::new("c").value(7).max(3))
      .child(@kit.Rating::new("d").value(-2).max(3))
      .into_any()
    })
    assert_eq(rating_lit(t, "a", 10), 7)
    assert_eq(rating_lit(t, "b", 10), 7)
    assert_eq(rating_lit(t, "c", 3), 3)
    assert_eq(rating_lit(t, "d", 3), 0)
  })
}

///|
test "评分：外部给的评分变了就重置内部评分，没变时保留用户点出来的评分" {
  kit_run(input=Touch, t => {
    let external = Ref(2)
    t.mount_element(() => {
      @kit.Rating::new("r").max(5).value(external.val).into_any()
    })
    assert_eq(rating_lit(t, "r", 5), 2)
    t.tap(@testing.by_id("r-4"))
    assert_eq(rating_lit(t, "r", 5), 4)
    // 外部没改：重画后仍是用户点的
    t.pump()
    assert_eq(rating_lit(t, "r", 5), 4)
    external.val = 1
    t.redraw()
    assert_eq(rating_lit(t, "r", 5), 1)
  })
}

///|
test "评分：从右往左的布局里第一颗星在最右边" {
  kit_run(direction=Rtl, t => {
    t.mount_element(() => @kit.Rating::new("r").max(3).into_any())
    let first = t.one(@testing.by_id("r-1")).node.bounds
    let last = t.one(@testing.by_id("r-3")).node.bounds
    assert_true(first.x > last.x)
  })
}
