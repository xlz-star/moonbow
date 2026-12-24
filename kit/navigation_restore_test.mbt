///|
#derive(Eq, Debug, ToJson, FromJson)
priv enum Route {
  Home
  Book(Int32, note~ : String)
}

///|
priv struct Shell {
  nav : @kit.Navigation[Route]
  stack : Array[Route]
}

///|
impl @ui.Render for Shell with fn render(self, window, _) {
  self.nav
  .render(
    window,
    self.stack,
    route => {
      @ui.div()
      .size_full()
      .child(
        match route {
          Home => "首页"
          Book(id, note~) => "书 \{id} \{note}"
        },
      )
      .into_any()
    },
    (_, _) => self.stack.pop() is Some(_),
  )
  .into_any()
}

///|
fn shell(cx : @ui.Context[Shell]) -> Shell {
  let nav = @kit.Navigation::new("main")
  { nav, stack: nav.restorable(cx).unwrap_or([Home]), }
}

///|
test "导航栈：被系统回收后回到原来的页面，返回一级一级退" {
  kit_run(t => {
    let view = t.mount(shell)
    t.update(view, (shell, cx) => {
      shell.stack.push(Book(3, note="第三章"))
      shell.stack.push(Book(7, note=""))
      cx.notify()
    })
    t.pump_and_settle()
    let t = t.restart()
    let view = t.mount(shell)
    assert_eq(t.read(view).stack, [
      Home,
      Book(3, note="第三章"),
      Book(7, note=""),
    ])
    assert_true(t.window().dispatch_back(Invoked))
    t.pump_and_settle()
    t.find(@testing.by_text("书 3 第三章")) |> ignore
    // 还没画出来就又被回收，栈仍在
    let app = @ui.App::new()
    app.restore_state(t.save_state())
    app.new_entity(shell) |> ignore
    let again = @ui.App::new()
    again.restore_state(app.saved_state())
    assert_eq(again.new_entity(shell).read(again).stack.length(), 2)
  })
}

///|
test "导航栈：保存的内容和现在的路由类型对不上时从头开始" {
  for state in ["[\"Home\",{\"Old\":1}]", "[]", "3"] {
    let app = @ui.App::new()
    app.restore_state(
      "{\"version\":1,\"state\":{\"navigation/main\":\{state}}}",
    )
    assert_eq(app.new_entity(shell).read(app).stack, [Home])
  }
}
