///|
test "桌面的协议列表：版本不对、损坏、缺失时当作没有声明" {
  let read = text => declared_schemes(@utf8.encode(text))
  assert_eq(read("{\"version\":1,\"schemes\":[\"reader\",\"b2\"]}"), [
    "reader", "b2",
  ])
  assert_eq(read("{\"version\":2,\"schemes\":[\"reader\"]}"), [])
  assert_eq(read("{\"version\":1"), [])
  assert_eq(read(""), [])
}

///|
test "启动参数里的链接：只认第一个参数、声明过的协议，内容原样保留" {
  let schemes = ["reader"]
  let long = "reader://笔记?text=" + "长".repeat(20000)
  assert_eq(link_argument(["app", long], schemes), Some(long))
  assert_eq(
    link_argument(["app", "READER://Book/3"], schemes),
    Some("READER://Book/3"),
  )
  assert_eq(link_argument(["app"], schemes), None)
  assert_eq(link_argument(["reader://a"], schemes), None)
  assert_eq(link_argument(["app", "--flag", "reader://a"], schemes), None)
  assert_eq(link_argument(["app", "https://a.example"], schemes), None)
  assert_eq(link_argument(["app", "/tmp/reader"], schemes), None)
}

///|
test "桌面的应用状态：焦点优先，全部看不见才算后台" {
  assert_eq(desktop_lifecycle(true, false), Active)
  assert_eq(desktop_lifecycle(false, false), Inactive)
  assert_eq(desktop_lifecycle(false, true), Background)
}
