///|
test "取消关闭后下次关闭仍需询问" {
  let window = @ui.Window::new(@ui.App::new())
  assert_true(window.can_close())
  let dirty = Ref(true)
  window.on_close_requested(() => !dirty.val)
  assert_false(window.can_close())
  dirty.val = false
  assert_true(window.can_close())
}
