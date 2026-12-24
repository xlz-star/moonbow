///|
test "宿主的应用级事件：状态编号、链接、保存；界面重建时不放回旧状态" {
  let (rig, host) = rig()
  running.val = Some(host)
  let seen = []
  rig.app.observe_lifecycle((state, _) => seen.push(state)) |> ignore
  lifecycle(0)
  lifecycle(2)
  lifecycle(2)
  lifecycle(3)
  debug_inspect(seen, content="[Active, Inactive, Background, Terminating]")
  let links = []
  open_link("reader://a")
  rig.app.on_open_link((url, _) => links.push(url))
  rig.app.poll_background() |> ignore
  assert_eq(links, ["reader://a"])
  assert_eq(saved_state(), "")
  rig.app.restorable("n", () => Some(Json::number(1.0))) |> ignore
  let saved = saved_state()
  restore(saved)
  assert_eq(rig.app.take_restored("n"), Some(Json::number(1.0)))
  // 第一帧之后应用已经在运行
  host.init = None
  restore(saved)
  assert_eq(rig.app.take_restored("n"), None)
  running.val = None
}
