///|
test "关闭多个文档在保存失败或取消时停止，重试跳过已保存的文档" {
  let docs = [Ref(true), Ref(true), Ref(true)]
  let seen = []
  let allow = () => {
    @ui.can_leave_documents(
      docs,
      d => d.val,
      (i, _) => {
        seen.push(i)
        if i == 2 {
          Cancel
        } else {
          Save
        }
      },
      save=d => {
        if physical_equal(d, docs[1]) {
          return false
        }
        d.val = false
        true
      },
    )
  }
  assert_false(allow())
  assert_eq(seen, [0, 1])
  docs[1].val = false
  assert_false(allow())
  assert_eq(seen, [0, 1, 2])
  assert_true(@ui.can_leave_documents(docs, d => d.val, (_, _) => Discard))
}
