// 组合框内部的白盒测试：点外面关闭时点在触发框上不算（移植自 gpui-kit 的
// `test_combo_box_dismiss_ignores_press_on_trigger`）。

///|
fn cmb_wb_press(x : Float, y : Float) -> @ui.MouseDownEvent {
  { button: Left, position: { x, y, }, modifiers: @ui.Modifiers::none(), }
}

///|
test "组合框：点在触发框上不关闭、不发 Confirm（让它传给里面的控件，松开时由点击关闭）；点在别处才关闭并发 Confirm" {
  kit_run(t => {
    let app = t.app()
    let window = t.window()
    let combo = app.new_entity(cx => {
      ComboboxState::new(
        SearchableListDelegate::from_array(
          SearchableItem::of_strings(["React", "Vue", "Angular"]),
        ),
        [],
        window,
        cx,
      ).multiple(true)
    })
    let confirms = Ref(0)
    t
    .read(combo)
    .events()
    .subscribe((event, _) => if event is Confirm(_) { confirms.val += 1 })
    |> ignore
    t.update(combo, (state, cx) => {
      state.trigger_bounds = Some(@scene.Bounds::new(10.0, 10.0, 200.0, 32.0))
      state.set_open(true, cx)
      state.dismiss(cmb_wb_press(20.0, 20.0), window, cx)
    })
    // 按在触发框上：菜单保持打开
    assert_true(t.read(combo).state.open)
    assert_eq(confirms.val, 0)
    t.update(combo, (state, cx) => {
      state.dismiss(cmb_wb_press(20.0, 200.0), window, cx)
    })
    assert_false(t.read(combo).state.open)
    assert_eq(confirms.val, 1)
  })
}
