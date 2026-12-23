///|
test "放下的文件名：按 UTF-8 解百分号编码，没有 # 时原样返回，坏的 % 保留" {
  assert_eq(
    dropped_file_name("blob:http://a/1-2#%E6%8A%A5%E5%91%8A.txt"),
    "报告.txt",
  )
  assert_eq(dropped_file_name("blob:http://a/1-2#pic%20(1).png"), "pic (1).png")
  assert_eq(dropped_file_name("/tmp/a.png"), "/tmp/a.png")
  assert_eq(dropped_file_name("blob:x#100%25%zz%2"), "100%%zz%2")
}
