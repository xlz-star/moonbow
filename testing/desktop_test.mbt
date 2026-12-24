// 多窗口：父子关系、模态子窗口、弹层窗口的位置、窗口操作，用 `Tester::set_displays` 模拟的桌面。

///|
priv struct DtView {
  label : String
  clicks : Ref[Int32]
  input : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for DtView with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .child(
    @ui.div()
    .id("button")
    .w(80.0)
    .h(30.0)
    .a11y_role(Button)
    .on_click((_, _, _) => self.clicks.val += 1)
    .child(self.label),
  )
  .child(@ui.div().w(200.0).h(30.0).child(self.input))
  .into_any()
}

///|
fn dt_mount(t : @testing.Tester, label : String) -> Ref[Int32] {
  let clicks = Ref(0)
  t.mount(cx => {
    label,
    clicks,
    input: cx.new_entity(cx => @ui.TextInput::new(cx)),
  })
  |> ignore
  clicks
}

///|
let dt_main : @ui.DisplayInfo = @testing.fake_display(
  "main",
  0.0,
  0.0,
  1440.0,
  900.0,
  top_bar=25.0,
  primary=true,
)

///|
/// 主显示器左边的副屏，坐标是负的，Windows 式的 2 倍缩放。
let dt_left : @ui.DisplayInfo = @testing.fake_display(
  "left",
  -2400.0,
  -300.0,
  2400.0,
  1600.0,
  scale=2.0,
  unit=2.0,
)

///|
/// 开一个窗口并返回操作它的 `Tester`。
fn dt_open(
  t : @testing.Tester,
  kind~ : @ui.WindowKind = Normal,
  child~ : Bool = true,
  width~ : Float = 300.0,
  height~ : Float = 200.0,
  position? : @ui.Point,
  display? : String,
  state~ : @ui.WindowState = Normal,
  placement? : @ui.WindowPlacement,
) -> @testing.Tester {
  t
  .app()
  .open_window(
    (window, app) => {
      window.set_root(
        app.new_entity(cx => DtView::{
          label: "子窗口",
          clicks: Ref(0),
          input: cx.new_entity(cx => @ui.TextInput::new(cx)),
        }),
      )
    },
    width~,
    height~,
    kind~,
    parent?=if child { Some(t.window()) } else { None },
    position?,
    display?,
    state~,
    placement?,
  )
  t.pump()
  t.windows().last().unwrap()
}

///|
test "没有窗口系统的平台：只有一台显示器，窗口操作返回假，不能开第二个窗口" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    let (app, window) = (t.app(), t.window())
    let errors = []
    // 启动之前就要求开窗口
    app.open_window((_, _) => (), on_error=e => errors.push(e))
    app.set_window_features([])
    app.open_window((_, _) => (), on_error=e => errors.push(e))
    assert_eq(errors.length(), 2)
    assert_eq(app.displays().map(d => (d.id, d.bounds, d.primary)), [
      ("main", @scene.Bounds::new(0.0, 0.0, 400.0, 300.0), true),
    ])
    assert_true(window.display() is Some(_))
    assert_eq(window.geometry(), None)
    assert_eq(window.placement(), None)
    assert_eq(window.state(), Normal)
    assert_false(window.move_to({ x: 0.0, y: 0.0, }))
    assert_false(window.resize_to(100.0, 100.0))
    assert_false(window.maximize())
    assert_false(window.minimize())
    assert_false(window.set_fullscreen(true))
    assert_false(window.restore())
    assert_false(window.set_always_on_top(true))
    assert_false(window.set_resizable(false))
    assert_false(window.set_minimum_size(None))
    app.set_popup_windows(true)
    assert_false(app.popup_windows())
  })
}

///|
test "窗口操作生效并上报" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main, dt_left])
    let window = t.window()
    assert_true(window.move_to({ x: 200.0, y: 100.0, }))
    t.pump()
    assert_eq(
      window.geometry().unwrap().position,
      Some({ x: 200.0, y: 100.0, }),
    )
    window.set_minimum_size(Some((500.0, 100.0))) |> ignore
    window.resize_to(100.0, 350.0) |> ignore
    t.pump()
    assert_eq(t.size(), (500.0, 350.0))
    window.maximize() |> ignore
    t.pump()
    assert_eq(window.state(), Maximized)
    assert_eq(t.size(), (1440.0, 875.0 - @testing.TITLE_BAR))
    window.set_fullscreen(true) |> ignore
    t.pump()
    assert_eq(window.state(), Fullscreen)
    window.restore() |> ignore
    t.pump()
    assert_eq((window.state(), t.size()), (Normal, (500.0, 350.0)))
    assert_eq(
      window.geometry().unwrap().position,
      Some({ x: 200.0, y: 100.0, }),
    )
    window.set_always_on_top(true) |> ignore
    window.set_resizable(false) |> ignore
    t.pump()
    assert_true(t.is_on_top())
    assert_false(t.is_resizable())
    // 换到负坐标、2 倍缩放的副屏
    t.move_window(-2000.0, 0.0)
    assert_eq(window.display().unwrap().id, "left")
    assert_eq(window.geometry().unwrap().unit, 2.0)
    // 副屏拔掉
    t.set_displays([dt_main])
    assert_eq(window.display().unwrap().id, "main")
  })
}

///|
test "保存之后重开：回到原处；显示器不在了落到主显示器" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main, dt_left])
    t.move_window(-2000.0, 100.0)
    t.window().maximize() |> ignore
    t.pump()
    let saved = @ui.WindowPlacement::decode(
      t.window().placement().unwrap().encode(),
    )
    let again = dt_open(t, child=false, placement?=saved)
    assert_eq(again.window().state(), Maximized)
    assert_eq(again.window().display().unwrap().id, "left")
    again.window().restore() |> ignore
    t.pump()
    assert_eq(again.size(), (400.0, 300.0))
    assert_eq(
      again.window().geometry().unwrap().position,
      Some({ x: -2000.0, y: 100.0, }),
    )
    again.window().request_close() |> ignore
    t.set_displays([dt_main])
    let moved = dt_open(t, child=false, placement?=saved)
    assert_eq(moved.window().display().unwrap().id, "main")
    moved.window().restore() |> ignore
    t.pump()
    assert_eq(moved.size(), (400.0, 300.0))
  })
}

///|
test "打开的位置：指定的位置、显示器中间、模态在父窗口中间、初始状态" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main, dt_left])
    t.move_window(300.0, 200.0)
    let at = dt_open(t, position={ x: 50.0, y: 60.0, })
    assert_eq(
      at.window().geometry().unwrap().position,
      Some({ x: 50.0, y: 60.0, }),
    )
    // 副屏的可用区域 2400x1600，窗口外框 600 x (200 + 28) * 2
    let on_left = dt_open(t, display="left")
    assert_eq(
      on_left.window().geometry().unwrap().position,
      Some({ x: -1500.0, y: 272.0, }),
    )
    // 父窗口外框 400x328，子窗口 300x228
    let modal = dt_open(t, kind=Modal)
    assert_eq(
      modal.window().geometry().unwrap().position,
      Some({ x: 350.0, y: 250.0, }),
    )
    modal.window().request_close() |> ignore
    assert_eq(dt_open(t, state=Fullscreen).window().state(), Fullscreen)
  })
}

///|
test "模态子窗口打开期间父窗口不响应输入，关掉后恢复" {
  @testing.run(width=400.0, height=300.0, t => {
    let clicks = dt_mount(t, "甲")
    t.set_displays([dt_main])
    let button = @testing.by_id("button")
    t.tap(button)
    assert_eq(clicks.val, 1)
    let modal = dt_open(t, kind=Modal)
    assert_true(t.window().is_blocked())
    assert_true(modal.window().is_active())
    t.tap(button)
    t.press("tab enter")
    assert_eq(clicks.val, 1)
    // 点父窗口把模态窗口带到前台
    t.activate()
    t.tap(button)
    assert_true(modal.window().is_active())
    // 再开一层：最里面的那个挡住所有上层
    let inner = dt_open(modal, kind=Modal)
    assert_true(modal.window().is_blocked())
    t.window().activate()
    t.pump()
    assert_true(inner.window().is_active())
    // 系统的关闭按钮关不掉被挡住的窗口
    t.window().close_from_system()
    assert_false(t.window().is_closing())
    inner.window().request_close() |> ignore
    modal.window().request_close() |> ignore
    t.pump()
    assert_eq(t.windows().length(), 1)
    assert_false(t.window().is_blocked())
    assert_true(t.window().is_active())
    t.tap(button)
    assert_eq(clicks.val, 2)
  })
}

///|
test "模态打开时父窗口的输入框不再接收文字和读屏动作" {
  @testing.run(width=400.0, height=300.0, t => {
    let clicks = dt_mount(t, "甲")
    t.set_displays([dt_main])
    t.tap_at({ x: 20.0, y: 45.0, })
    assert_true(t.window().active_input_handler() is Some(_))
    let modal = dt_open(t, kind=Modal)
    assert_true(t.window().active_input_handler() is None)
    let node = t.semantic(@testing.by_role(Button))
    assert_false(t.window().perform_accessibility_action(node.id, Click))
    assert_eq(clicks.val, 0)
    modal.window().request_close() |> ignore
    t.pump()
    assert_true(t.window().perform_accessibility_action(node.id, Click))
    t.pump()
    assert_eq(clicks.val, 1)
  })
}

///|
test "父窗口关闭时子窗口一起关；子窗口不让关就都不关" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main])
    let owner = dt_open(t, child=false)
    let panel = dt_open(owner, kind=Floating(focusable=true))
    let inner = dt_open(panel)
    assert_true(panel.is_on_top())
    assert_eq(owner.window().children().length(), 1)
    let allow = Ref(false)
    inner.window().on_close_requested(() => allow.val)
    t.activate()
    assert_false(owner.window().request_close())
    t.pump()
    assert_eq(t.windows().length(), 4)
    // 拒绝的那个被带到前台
    assert_true(inner.window().is_active())
    allow.val = true
    assert_true(owner.window().request_close())
    t.pump()
    assert_eq(t.windows().length(), 1)
    assert_true(inner.window().is_closing())
  })
}

///|
test "不抢焦点的面板打开后当前窗口仍是活动窗口" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main])
    let passive = dt_open(t, kind=Floating(focusable=false))
    assert_true(t.window().is_active())
    assert_false(passive.window().is_active())
    assert_true(dt_open(t, kind=Floating(focusable=true)).window().is_active())
  })
}

///|
test "模态和弹层窗口必须有父窗口，父窗口已关闭的请求作废" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main])
    let errors = []
    let open = (kind, parent) => {
      t
      .app()
      .open_window((_, _) => (), kind~, parent?, on_error=e => errors.push(e))
    }
    open(Modal, None)
    open(
      Popup(@ui.PopupAnchor::new(@scene.Bounds::new(0.0, 0.0, 1.0, 1.0))),
      None,
    )
    assert_eq(errors.length(), 2)
    let owner = dt_open(t, child=false)
    open(Modal, Some(owner.window()))
    owner.window().request_close() |> ignore
    t.pump()
    assert_eq(errors.length(), 3)
    assert_eq(t.windows().length(), 1)
  })
}

///|
test "弹层窗口贴着父窗口的锚点，屏幕放不下时换到另一侧，跟着父窗口移动" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main, dt_left])
    t.move_window(100.0, 100.0)
    // 锚点在窗口底边
    let anchor = @ui.PopupAnchor::new(
      @scene.Bounds::new(20.0, 270.0, 100.0, 30.0),
      offset=4.0,
    )
    let popup = dt_open(t, kind=Popup(anchor), width=200.0, height=150.0)
    assert_true(t.window().is_active())
    let at = () => popup.window().geometry().unwrap().position.unwrap()
    // 内容区左上角是 (100, 128)
    assert_eq(at(), { x: 120.0, y: 432.0, })
    t.move_window(160.0, 140.0)
    assert_eq(at(), { x: 180.0, y: 472.0, })
    // 下面放不下：翻到锚点上面
    t.move_window(160.0, 500.0)
    assert_eq(at(), { x: 180.0, y: 528.0 + 270.0 - 4.0 - 150.0, })
    // 右边放不下：往左收
    t.move_window(1300.0, 140.0)
    assert_eq(at().x, 1240.0)
    // 负坐标、2 倍缩放的副屏
    t.move_window(-2000.0, 0.0)
    assert_eq(at(), { x: -1960.0, y: 56.0 + 304.0 * 2.0, })
    t.window().request_close() |> ignore
    t.pump()
    assert_true(popup.window().is_closing())
  })
}

///|
test "没有窗口位置的平台（Wayland）：有大小和状态，不能移动，不恢复位置" {
  @testing.run(width=400.0, height=300.0, t => {
    dt_mount(t, "甲") |> ignore
    t.set_displays([dt_main], positioned=false)
    let window = t.window()
    assert_eq(window.geometry().unwrap().position, None)
    assert_false(window.move_to({ x: 10.0, y: 10.0, }))
    assert_false(window.set_always_on_top(true))
    assert_true(window.maximize())
    t.pump()
    guard window.placement() is Some(saved) else { fail("没有区域") }
    assert_eq(
      (saved.position, saved.width, saved.height, saved.state),
      (None, 400.0, 300.0, Maximized),
    )
    assert_eq(window.tiled_edges(), None)
  })
}
