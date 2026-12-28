///|
priv struct SharedProbe {
  body : (Window) -> Unit
}

///|
impl Render for SharedProbe with fn render(self, window, _cx) {
  (self.body)(window)
  div().into_any()
}

///|
/// 连画两帧，每帧在 `render` 里执行 `body`，返回报告过的共用状态数。
fn shared_reports(body : (Window) -> Unit) -> Int32 {
  let app = App::new()
  app.set_clock(() => 0.0)
  let window = Window::new(app)
  window.set_root(app.new_entity(_ => { body, }))
  for _ in 0..<2 {
    window.refresh()
    window.render_root(100.0, 100.0, 1.0) |> ignore
  }
  window.shared_motions.length()
}

///|
test "同一处代码在一帧里走向不同的目标：报告一次；传不同的 id 或目标相同时不报告" {
  let policy = Transition::new(100.0)
  let goals : Array[Float] = [0.0, 1.0, 2.0]
  // 不同的调用位置，各是一个状态
  assert_eq(
    shared_reports(window => {
      window.transition(goals[0], policy) |> ignore
      window.transition(goals[1], policy) |> ignore
    }),
    0,
  )
  assert_eq(
    shared_reports(window => {
      for goal in goals {
        window.transition(goal, policy) |> ignore
      }
    }),
    1,
  )
  assert_eq(
    shared_reports(window => {
      for goal in goals {
        window.transition(goal, policy, id="row-\{goal}") |> ignore
      }
    }),
    0,
  )
  // 同一个元素在一帧里布局两遍（先量再排）时目标相同
  assert_eq(
    shared_reports(window => {
      for _ in 0..<2 {
        window.transition(goals[1], policy) |> ignore
      }
    }),
    0,
  )
  assert_eq(
    shared_reports(window => {
      for goal in goals {
        window.spring(goal, Spring::new(300.0)) |> ignore
      }
    }),
    1,
  )
  // 先把弹簧放到某处、同一帧再让它走，是正常用法
  assert_eq(
    shared_reports(window => {
      let spring = Spring::new(300.0)
      window.spring(goals[1], spring.with_travel(false), id="x") |> ignore
      window.spring(goals[2], spring, id="x") |> ignore
    }),
    0,
  )
  assert_eq(
    shared_reports(window => {
      for present in [true, false] {
        Presence::new(present).with_transition(policy).sample(window) |> ignore
      }
    }),
    1,
  )
}
