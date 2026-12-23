// 描述列表的行为测试：分行逻辑移植自 gpui-kit `description_list.rs` 的单元测试，
// 另外检查带边框、竖向、跨列、分隔条和从右往左的布局。

///|
test "分行：按列数和跨度分组，装不下的另起一行" {
  // gpui-kit 的 test_group_item_rows：1 + 2 | 1 + 1 + 1 | 3 | 1
  let rows = @kit.DescriptionList::group_rows([1, 2, 1, 1, 1, 3, 1], 3)
  assert_eq(rows.length(), 4)
  assert_eq(rows[0], [0, 1])
  assert_eq(rows[1], [2, 3, 4])
  assert_eq(rows[2], [5])
  assert_eq(rows[3], [6])
}

///|
test "分行：比列数还宽的跨度按一整行算，不会在它前面空出一行" {
  let rows = @kit.DescriptionList::group_rows([4, 1], 3)
  assert_eq(rows, [[0], [1]])
  // 没有条目：没有行
  assert_eq(@kit.DescriptionList::group_rows([], 3), [])
  // 单列：每项一行
  assert_eq(@kit.DescriptionList::group_rows([1, 1, 1], 1), [[0], [1], [2]])
}

///|
fn description_demo(columns~ : Int32 = 3) -> @kit.DescriptionList {
  @kit.DescriptionList::new()
  .columns(columns)
  .label_width(60.0)
  .item("名称", "Moonbow", 1)
  .item("版本", "0.9.0", 1)
  .item("许可", "Apache-2.0", 1)
  .item("说明", "MoonBit 写的界面框架", 3)
}

///|
test "描述列表：横向时标签在值的左边，同一行的条目并排，跨满一行的条目另起一行" {
  kit_run(width=600.0, fonts=Block, t => {
    t.mount_element(() => description_demo().into_any())
    let at = (text : String) => t.one(@testing.by_text(text)).node.bounds
    let name = at("名称")
    let value = at("Moonbow")
    assert_true(name.right() <= value.x)
    assert_eq(name.y, value.y)
    // 同一行：三项并排，版本在名称右边
    assert_true(at("版本").x > value.right() - 1.0)
    assert_eq(at("版本").y, name.y)
    assert_true(at("许可").x > at("版本").x)
    // 第二行：说明独占一行，在第一行下面
    assert_true(at("说明").y > name.y)
    assert_eq(at("说明").x, name.x)
  })
}

///|
test "描述列表：竖向时标签在值的上面" {
  kit_run(width=600.0, t => {
    t.mount_element(() => {
      @kit.DescriptionList::vertical()
      .columns(2)
      .item("名称", "Moonbow", 1)
      .item("版本", "0.9.0", 1)
      .into_any()
    })
    let label = t.one(@testing.by_text("名称")).node.bounds
    let value = t.one(@testing.by_text("Moonbow")).node.bounds
    assert_true(value.y >= label.bottom())
    assert_eq(label.x, value.x)
  })
}

///|
test "描述列表：每个条目的标签宽度相同，值占满剩下的；带边框时标签底色是 description_list_label" {
  kit_run(width=600.0, t => {
    t.mount_element(() => description_demo(columns=1).into_any())
    // 单列：每项一行，值都从标签宽度之后开始
    let x1 = t.one(@testing.by_text("Moonbow")).node.bounds.x
    let x2 = t.one(@testing.by_text("0.9.0")).node.bounds.x
    assert_eq(x1, x2)
    let theme = @kit.Theme::global()
    // 标签文字外层容器带标签底色
    let ancestors = t.one(@testing.by_text("名称")).ancestors
    assert_true(
      ancestors
      .iter()
      .any(a => a.background == Some(theme.colors.description_list_label)),
    )
  })
}

///|
test "描述列表：分隔条独占一行；元素作值时原样放进去" {
  kit_run(width=600.0, t => {
    t.mount_element(() => {
      @kit.DescriptionList::new()
      .columns(2)
      .child(@kit.DescriptionItem::new("甲").value("1"))
      .separator()
      .child(
        @kit.DescriptionItem::new("乙").value_element(
          @kit.Badge::new().child("新"),
        ),
      )
      .into_any()
    })
    let a = t.one(@testing.by_text("甲")).node.bounds
    let b = t.one(@testing.by_text("乙")).node.bounds
    // 分隔条夹在两项之间，乙在甲下面隔开一段
    assert_true(b.y - a.y > 8.0)
    t.expect_one(@testing.by_text("新"))
  })
}

///|
test "描述列表：从右往左的布局里第一列在最右边，标签在值的右边" {
  kit_run(width=600.0, direction=Rtl, t => {
    t.mount_element(() => description_demo().into_any())
    let at = (text : String) => t.one(@testing.by_text(text)).node.bounds
    assert_true(at("名称").x > at("版本").x)
    assert_true(at("版本").x > at("许可").x)
    assert_true(at("名称").x > at("Moonbow").x)
  })
}
