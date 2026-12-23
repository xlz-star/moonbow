///|
test "代码编辑器滚到头以后不再重画，滚轮仍归它；往回滚照常" {
  @testing.run(width=300.0, height=200.0, t => {
    let lines = Array::makei(60, i => "line \{i}").join("\n")
    let editor = @editor.Editor::new(t.app(), text=lines)
    let outer : Ref[Int32] = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .on_scroll_wheel((_, _, _) => outer.val += 1)
      .w(200.0)
      .h(150.0)
      .flex()
      .flex_row()
      .child(
        editor.element(
          a11y_editor_style(),
          on_change=() => (),
          window=t.window(),
        ),
      )
      .into_any()
    })
    let by = (dx : Float, dy : Float) => {
      let moved = t
        .window()
        .dispatch_scroll({
          position: { x: 60.0, y: 60.0, },
          delta_x: dx,
          delta_y: dy,
          modifiers: @ui.Modifiers::none(),
          precise: true,
          touch_phase: Moved,
        })
      t.redraw()
      moved
    }
    by(0.0, 0.0) |> ignore
    // 开头：往上滚、横着滚都不动
    assert_false(by(0.0, 40.0))
    assert_false(by(-40.0, 0.0))
    let mut frames = 0
    while by(0.0, -47.3) && frames < 100 {
      frames += 1
    }
    assert_true(frames > 5 && frames < 100)
    assert_true(by(0.0, 10.0))
    assert_true(by(0.0, -10.0))
    assert_false(by(0.0, -10.0))
    assert_eq(outer.val, 0)
    t.allow_pending()
  })
}
