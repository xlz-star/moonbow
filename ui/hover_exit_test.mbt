///|
fn hover_exit_tree(log : Array[String]) -> @ui.Div {
  @ui.div().child(
    @ui.div()
    .size(100.0)
    .on_hover((hovered, _, _) => log.push("hover \{hovered}")),
  )
}

///|
test "鼠标直接离开窗口：on_hover(false) 发出" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(window, hover_exit_tree(log))
  move_to(window, 10.0, 10.0)
  assert_eq(log, ["hover true"])
  window.mouse_exited()
  assert_eq(log, ["hover true", "hover false"])
  // 之后的重绘不会补发，再次离开也不会重复
  frame(window, hover_exit_tree(log))
  window.mouse_exited()
  assert_eq(log, ["hover true", "hover false"])
}

///|
test "悬停期间重绘后鼠标直接离开窗口：离开不丢失，重新进入再发 true" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(window, hover_exit_tree(log))
  move_to(window, 10.0, 10.0)
  // 例如状态变了触发的重绘：新一帧的悬停起点仍是“悬停中”
  frame(window, hover_exit_tree(log))
  frame(window, hover_exit_tree(log))
  window.mouse_exited()
  assert_eq(log, ["hover true", "hover false"])
  move_to(window, 10.0, 10.0)
  assert_eq(log, ["hover true", "hover false", "hover true"])
}

///|
test "鼠标离开窗口：没有悬停的元素不发事件" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(window, hover_exit_tree(log))
  move_to(window, 300.0, 250.0)
  window.mouse_exited()
  assert_eq(log, [])
}

///|
test "鼠标离开窗口：缓存视图沿用时重放的 on_hover 也发出 false" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let log = []
  let (cached, renders) = panel(app, (_, _) => {
    @ui.div()
    .size_full()
    .on_hover((hovered, _, _) => log.push("hover \{hovered}"))
  })
  let (root, _) = host(app, window, () => {
    @ui.div().child(@ui.cached_view(cached, box100()))
  })
  render(window)
  move_to(window, 50.0, 50.0)
  assert_eq(log, ["hover true"])
  // 悬停变了，缓存视图重画一次；之后根视图重画、缓存视图沿用上一帧：监听者是重放的
  render(window)
  let rendered = renders.val
  root.notify(app)
  render(window)
  assert_eq(renders.val, rendered)
  window.mouse_exited()
  assert_eq(log, ["hover true", "hover false"])
}

///|
test "文件拖动离开窗口：悬停清掉并发出 on_hover(false)" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  frame(window, hover_exit_tree(log))
  window.dispatch_file_drop(Entered(paths=["/tmp/a"], position=pt(10.0, 10.0)))
  // 拖动期间悬停回调不生效
  assert_eq(log, [])
  window.dispatch_file_drop(Exited)
  assert_eq(log, [])
  move_to(window, 10.0, 10.0)
  assert_eq(log, ["hover true"])
  window.dispatch_file_drop(Exited)
  assert_eq(log, ["hover true", "hover false"])
}

///|
test "离开窗口时悬停回调里改状态：窗口被标脏，重绘后不重复发出" {
  let window = @ui.Window::new(@ui.App::new())
  let log = []
  let tree = () => {
    @ui.div().child(
      @ui.div()
      .size(100.0)
      .on_hover((hovered, window, _) => {
        log.push("hover \{hovered}")
        window.refresh()
      }),
    )
  }
  frame(window, tree())
  move_to(window, 10.0, 10.0)
  frame(window, tree())
  window.mouse_exited()
  frame(window, tree())
  move_to(window, 300.0, 250.0)
  assert_eq(log, ["hover true", "hover false"])
}
