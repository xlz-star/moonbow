// 画面铺满屏幕时，弹层、通知和正在输入的框避开状态栏、手势条和软键盘；遮罩仍然铺满整个窗口。

///|
let phone_bars : @scene.Edges = {
  top: 50.0,
  right: 0.0,
  bottom: 34.0,
  left: 0.0,
}

///|
fn insets_bounds(
  t : @testing.Tester,
  finder : @testing.Finder,
) -> @scene.Bounds raise {
  t.one(finder).node.bounds
}

///|
test "安全区：两种遮挡取较大的；变了才重绘；没被盖住的范围" {
  kit_run(width=400.0, height=800.0, t => {
    let window = t.window()
    t.mount_element(() => @ui.div().size_full().into_any())
    assert_eq(window.insets(), @ui.WindowInsets::none())
    assert_eq(window.safe_bounds(), @scene.Bounds::new(0.0, 0.0, 400.0, 800.0))
    t.set_insets(safe_area=phone_bars)
    assert_eq(window.safe_bounds(), @scene.Bounds::new(0.0, 50.0, 400.0, 716.0))
    // 键盘从屏幕底边量起，已经盖住手势条，不能相加
    t.set_insets(safe_area=phone_bars, keyboard=300.0)
    assert_eq(window.insets().effective(), { ..phone_bars, bottom: 300.0, })
    assert_eq(window.safe_bounds(), @scene.Bounds::new(0.0, 50.0, 400.0, 450.0))
    assert_false(window.is_dirty())
    window.set_insets(window.insets())
    assert_false(window.is_dirty())
    window.set_insets(@ui.WindowInsets::none())
    assert_true(window.is_dirty())
  })
}

///|
test "对话框：键盘弹出后留在状态栏和键盘之间，遮罩仍铺满窗口" {
  dialog_run(width=400.0, height=800.0, h => {
    @kit.open_dialog(h.window, (dialog, _, _) => {
      dialog.title("标题").child(@ui.div().h(1000.0))
    })
    |> ignore
    h.draw()
    h.t.set_insets(safe_area=phone_bars, keyboard=300.0)
    h.draw()
    let surface = insets_bounds(h.t, @testing.by_id("dialog-surface"))
    assert_true(surface.y >= 50.0)
    assert_true(surface.bottom() <= 500.0)
    let host = insets_bounds(h.t, @testing.by_id("dialog-host"))
    assert_eq(host, @scene.Bounds::new(0.0, 0.0, 400.0, 800.0))
  })
}

///|
test "通知：顶部的在状态栏下面，底部的在键盘上面" {
  kit_run(width=400.0, height=800.0, t => {
    let center = notif_mount(t)
    t.set_insets(safe_area=phone_bars, keyboard=300.0)
    let top = notif_push(
      t,
      center,
      @kit.Notification::info("上").placement(TopCenter),
    )
    let bottom = notif_push(
      t,
      center,
      @kit.Notification::info("下").placement(BottomCenter),
    )
    t.pump(ms=1000.0)
    assert_true(insets_bounds(t, notif_card(top)).y >= 50.0)
    assert_true(insets_bounds(t, notif_card(bottom)).bottom() <= 500.0)
    t.allow_pending()
  })
}

///|
test "底部面板：默认停在键盘上面，传了 inset 的按它来" {
  kit_run(width=400.0, height=800.0, motion=false, t => {
    let inset : Ref[Float?] = Ref(None)
    t.mount_element(() => {
      let sheet = @kit.Sheet::new(t.window(), "panel", true)
      let card = @ui.div().id("card").w_full().h(200.0)
      @ui.div()
      .size_full()
      .child(sheet.render(card, (_, _) => (), inset?=inset.val))
      .into_any()
    })
    t.set_insets(safe_area=phone_bars)
    t.redraw()
    assert_eq(insets_bounds(t, @testing.by_id("card")).bottom(), 766.0)
    t.set_insets(safe_area=phone_bars, keyboard=300.0)
    assert_eq(insets_bounds(t, @testing.by_id("card")).bottom(), 500.0)
    inset.val = Some(0.0)
    t.redraw()
    assert_eq(insets_bounds(t, @testing.by_id("card")).bottom(), 800.0)
    assert_eq(
      insets_bounds(t, @testing.by_id("panel.scrim")),
      @scene.Bounds::new(0.0, 0.0, 400.0, 800.0),
    )
    t.allow_pending()
  })
}

///|
test "输入框：键盘盖住它时滚出来；键盘没盖住时不动" {
  kit_run(width=400.0, height=800.0, t => {
    let input = t.app().new_entity(cx => @ui.TextInput::new(cx))
    let scroll = @ui.ScrollHandle::new()
    t.mount_element(() => {
      @ui.div()
      .id("page")
      .size_full()
      .overflow_y_scroll(scroll)
      .child(
        @ui.div()
        .flex()
        .flex_col()
        .flex_none()
        .child(@ui.div().h(600.0).flex_none())
        .child(@ui.view(input))
        .child(@ui.div().h(600.0).flex_none()),
      )
      .into_any()
    })
    t.enter_text(@testing.by_view(input), "a")
    t.set_insets(safe_area=phone_bars, keyboard=100.0)
    t.redraw()
    assert_eq(scroll.offset(), 0.0)
    t.set_insets(safe_area=phone_bars, keyboard=300.0)
    t.redraw()
    assert_true(scroll.offset() > 0.0)
    let caret = t.text_input().caret_bounds().unwrap()
    assert_true(caret.y >= 50.0)
    assert_true(caret.bottom() <= 500.0)
    t.allow_pending()
  })
}
