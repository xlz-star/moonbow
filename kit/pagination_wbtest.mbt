// 分页的页码计算：移植自 gpui-kit `base/pagination.rs` 的测试，再补边界。

///|
test "分页位置：页数不多时全部列出；页数多时首末页固定，中间围着当前页，远的收成省略号" {
  // gpui-kit 的用例：第 5 页、共 10 页、最多 7 个位置
  assert_eq(pagination_items(5, 10, 7), [
    Page(1),
    Ellipsis(2, 3),
    Page(3),
    Page(4),
    Page(5),
    Page(6),
    Page(7),
    Ellipsis(8, 10),
    Page(10),
  ])
  // 不超过上限：全列
  assert_eq(pagination_items(2, 4, 5), [Page(1), Page(2), Page(3), Page(4)])
  assert_eq(pagination_items(1, 5, 5), [
    Page(1),
    Page(2),
    Page(3),
    Page(4),
    Page(5),
  ])
  // 靠头：只有后面一个省略号
  assert_eq(pagination_items(1, 10, 5), [
    Page(1),
    Page(2),
    Page(3),
    Ellipsis(4, 10),
    Page(10),
  ])
  // 在中间：两头都有省略号
  assert_eq(pagination_items(5, 10, 5), [
    Page(1),
    Ellipsis(2, 4),
    Page(4),
    Page(5),
    Page(6),
    Ellipsis(7, 10),
    Page(10),
  ])
  // 靠尾：只有前面一个省略号
  assert_eq(pagination_items(10, 10, 5), [
    Page(1),
    Ellipsis(2, 8),
    Page(8),
    Page(9),
    Page(10),
  ])
}

///|
test "分页位置：只有一页或没有页时什么也不显示；上限小于 5 按 5 算" {
  assert_eq(pagination_items(1, 1, 5), [])
  assert_eq(pagination_items(1, 0, 5), [])
  assert_eq(pagination_items(3, 8, 1), pagination_items(3, 8, 5))
}

///|
test "分页的省略号菜单：被省略的页不多时全列；很多时只列离当前页最近的 100 页" {
  assert_eq(pagination_menu_range(2, 8, 1), (2, 8))
  assert_eq(pagination_menu_range(2, 8, 9), (2, 8))
  // 当前页在省略区间前：列靠前的 100 页
  assert_eq(pagination_menu_range(4, 10000, 1), (4, 104))
  assert_eq(pagination_menu_range(5003, 10000, 5000), (5003, 5103))
  // 当前页在省略区间后：列靠后的 100 页
  assert_eq(pagination_menu_range(2, 9997, 10000), (9897, 9997))
  assert_eq(pagination_menu_range(2, 4998, 5000), (4898, 4998))
}
