///|
/// 一个登记了系统返回（退页面）的页面，`popup` 时上面再画两层读屏可关闭的弹层。返回窗口
/// 和按发生顺序记下的返回、关闭事件。
fn back_window(
  popup~ : Bool,
  refuse~ : Bool = false,
) -> (@ui.Window, Array[String]) {
  let window = @ui.Window::new(@ui.App::new())
  window.set_active(true)
  window.observe_accessibility(_ => ()) |> ignore
  let log : Array[String] = []
  let page = @ui.div()
    .size(400.0)
    .child(
      @ui.canvas((_, window) => {
        window.on_back("page", (_, _, _) => {
          log.push("page")
          !refuse
        })
      }).size(10.0),
    )
  if popup {
    for name in ["lower", "upper"] {
      page.child(
        @ui.div()
        .id(name)
        .size(100.0)
        .a11y_role(Dialog)
        // 业务守卫拒绝关闭时处理照样被调用，只是弹层还在
        .a11y_on_dismiss((_, _) => log.push(name)),
      )
      |> ignore
    }
  }
  window.draw(page.into_any(), 400.0, 400.0, 1.0)
  (window, log)
}

///|
test "系统返回：读屏开着时有弹层只关最上层，不退页面；守卫拒绝关闭也不退页面" {
  let (window, log) = back_window(popup=true)
  assert_true(system_back(window, true))
  assert_eq(log, ["upper"])
  let (window, log) = back_window(popup=true, refuse=true)
  assert_true(system_back(window, true))
  assert_eq(log, ["upper"])
}

///|
test "系统返回：没有可关闭的弹层时页面照常返回" {
  let (window, log) = back_window(popup=false)
  assert_true(system_back(window, true))
  assert_eq(log, ["page"])
}

///|
test "系统返回：读屏关着时不碰弹层，走原来的返回" {
  let (window, log) = back_window(popup=true)
  assert_true(system_back(window, false))
  assert_eq(log, ["page"])
}
