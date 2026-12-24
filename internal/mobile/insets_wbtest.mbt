///|
test "系统栏图标出口：换了才通知，不指定的一栏跟着底色" {
  let log : Array[(Int32, Int32)] = []
  system_bars.sink = Some((status, navigation) => log.push((status, navigation)))
  let window = @ui.Window::new(@ui.App::new())
  flush_system_bars(window)
  assert_true(log.is_empty())
  window.set_system_bars(status=Light)
  flush_system_bars(window)
  flush_system_bars(window)
  window.set_system_bars(status=Dark, navigation=Light)
  flush_system_bars(window)
  window.set_system_bars()
  flush_system_bars(window)
  assert_eq(log, [(1, 0), (2, 1), (0, 0)])
  system_bars.sink = None
  system_bars.shown = (0, 0)
}
