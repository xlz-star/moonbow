// 滚动回弹（`scroll_bounce.mbt`）的测试（白盒），移植自 gpui-kit `scroll_bounce.rs`
// 的测试：假时钟，用带阶段的事件驱动。视口自己有底色，它的矩形在哪里就是内容被
// 挪到哪里。

///|
let bounce_color : @scene.Rgba = @scene.rgb(0x3366CCU)

///|
let bounce_inner_color : @scene.Rgba = @scene.rgb(0xCC6633U)

///|
let bounce_outer_color : @scene.Rgba = @scene.rgb(0x33CC66U)

///|
/// 计数的测量叶子（10 x 10）：每量一次给 `counts` 的 `probe` 记一次。
priv struct BounceProbe {
  measures : Map[String, Int32]
}

///|
impl @ui.Element for BounceProbe with fn request_layout(self, window) {
  window.request_measured_layout(
    @ui.Style::new(),
    (_, _, _, _) => {
      self.measures["probe"] = self.measures.get("probe").unwrap_or(0) + 1
      (10.0, 10.0)
    },
    key="probe",
  )
}

///|
impl @ui.Element for BounceProbe with fn prepaint(_self, _bounds, _window) {
  ()
}

///|
impl @ui.Element for BounceProbe with fn paint(_self, _bounds, _window) {
  ()
}

///|
/// 底色是 `color` 的滚动视口：200 宽、`height` 高，里面是 `content` 高的一块。
fn bounce_viewport(
  id : String,
  handle : @ui.ScrollHandle,
  height : Float,
  content : Float,
  color : @scene.Rgba,
  probe : @ui.AnyElement?,
) -> @ui.AnyElement {
  let inner = @ui.div().w_full().h(content)
  if probe is Some(probe) {
    inner.child(probe) |> ignore
  }
  @ui.div()
  .id(id)
  .w(200.0)
  .h(height)
  .overflow_y_scroll(handle)
  .bg(color)
  .child(inner)
  .into_any()
}

///|
/// `p(20)` 里的一个 200 x 200 的区域，内容 600 高，外面套回弹元素；鼠标在 (100, 100)。
fn bounce_page(
  handle : @ui.ScrollHandle,
  configure : (ScrollBounce) -> ScrollBounce,
  probe : @ui.AnyElement?,
) -> @ui.AnyElement {
  @ui.div()
  .p(20.0)
  .child(
    configure(
      ScrollBounce::new(
        "bounce",
        handle,
        bounce_viewport("viewport", handle, 200.0, 600.0, bounce_color, probe),
      ).enabled(true),
    ),
  )
  .into_any()
}

///|
/// 300 高的一页套着回弹元素，100 高的短列表在页面内容里 100 像素处，外面也套一个
/// 回弹元素（`enabled` 控制它）。鼠标在 (100, 150) 落在短列表上，(100, 40) 只在页面上。
fn bounce_nested(
  outer : @ui.ScrollHandle,
  inner : @ui.ScrollHandle,
  enabled : Ref[Bool],
) -> @ui.AnyElement {
  @ui.div()
  .p(20.0)
  .child(
    ScrollBounce::new(
      "outer",
      outer,
      @ui.div()
      .id("outer-viewport")
      .w(200.0)
      .h(300.0)
      .overflow_y_scroll(outer)
      .bg(bounce_outer_color)
      .child(@ui.div().w_full().h(100.0))
      .child(
        ScrollBounce::new(
          "inner",
          inner,
          bounce_viewport(
            "inner-viewport",
            inner,
            100.0,
            400.0,
            bounce_inner_color,
            None,
          ),
        ).enabled(enabled.val),
      )
      .child(@ui.div().w_full().h(600.0))
      .into_any(),
    ).enabled(true),
  )
  .into_any()
}

///|
/// 回弹测试的窗口：包着 `@testing.Tester`，方便按旧的步骤（重画、按帧推进、
/// 带阶段的滚轮）写。
priv struct BounceRig {
  t : @testing.Tester
  window : @ui.Window
}

///|
/// 在 300 x 300、开着动态效果的组件测试环境里跑 `body`。
fn bounce_run(body : (@testing.Tester) -> Unit raise) -> Unit raise {
  kit_run(width=300.0, height=300.0, motion=true, body)
}

///|
/// 假时钟从 10000 毫秒起，挂上 `build` 画的界面，画了一帧。
fn bounce_rig(t : @testing.Tester, build : () -> @ui.AnyElement) -> BounceRig {
  t.pump(ms=10000.0)
  t.mount_element(build)
  { t, window: t.window(), }
}

///|
fn BounceRig::draw(self : BounceRig) -> Unit {
  self.t.redraw()
}

///|
/// 假时钟走 `n` 帧（每帧 16 毫秒），到了请求的时间就画出来。
fn BounceRig::frames(self : BounceRig, n : Int32) -> Unit {
  for _ in 0..<n {
    self.t.pump(ms=16.0)
  }
}

///|
/// 在 (`x`, `y`) 发一步滚轮，再画一帧。默认是触控板 precise 的位移、不带阶段。
/// `scroll_at` 不能指定阶段，这里直接派发。
fn BounceRig::wheel(
  self : BounceRig,
  x : Float,
  y : Float,
  dy : Float,
  phase~ : @ui.TouchPhase = Moved,
  precise~ : Bool = true,
) -> Unit {
  self.window.dispatch_mouse_event(
    ScrollWheel({
      position: { x, y, },
      delta_x: 0.0,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise,
      touch_phase: phase,
    }),
  )
  self.draw()
}

///|
/// 底色是 `color` 的矩形的纵坐标；没画出来就中止。
fn bounce_quad_y(window : @ui.Window, color : @scene.Rgba) -> Float {
  for quad in window.scene().quads() {
    if quad.background == Solid(color) {
      return quad.bounds.y
    }
  }
  abort("没有找到底色的矩形")
}

///|
test "分离的触屏惯性跨帧仍由原回弹容器消费，到底不交给外层" {
  bounce_run(t => {
    let outer = @ui.ScrollHandle::new()
    let inner = @ui.ScrollHandle::new()
    let rig = bounce_rig(t, () => bounce_nested(outer, inner, Ref(true)))
    let drag = (phase : @ui.TouchPhase, dy : Float, momentum : Bool) => {
      let consumed = rig.window.dispatch_touch_scroll(
        {
          position: { x: 100.0, y: 150.0, },
          delta_x: 0.0,
          delta_y: dy,
          modifiers: @ui.Modifiers::none(),
          precise: true,
          touch_phase: phase,
        },
        momentum~,
      )
      rig.draw()
      consumed
    }
    drag(Started, 0.0, false) |> ignore
    assert_true(drag(Moved, -30.0, false))
    assert_true(drag(Ended, 0.0, false))
    assert_true(drag(Moved, -40.0, true))
    assert_eq(inner.offset(), 70.0)
    assert_true(drag(Moved, -250.0, true))
    assert_false(drag(Moved, -100.0, true))
    rig.frames(120)
    assert_eq((inner.offset(), outer.offset()), (300.0, 0.0))
    assert_eq(bounce_quad_y(rig.window, bounce_inner_color), 120.0)
  })
}

///|
test "回弹：拖过顶边按跟踪曲线拉出，最多 36 像素；松手沿弹簧回到原位" {
  bounce_run(t => {
    let handle = @ui.ScrollHandle::new()
    let rig = bounce_rig(t, () => bounce_page(handle, b => b, None))
    let y = () => bounce_quad_y(rig.window, bounce_color)
    assert_eq(y(), 20.0)
    // 手指按下，往上拖 50：0.075 的跟踪曲线（视口 200 高）折成约 3.7，滚动位置不动
    rig.wheel(100.0, 100.0, 0.0, phase=Started)
    rig.wheel(100.0, 100.0, 50.0)
    let pulled = y() - 20.0
    assert_true(pulled > 3.0 && pulled < 4.5)
    assert_eq(handle.offset(), 0.0)
    // 拖得越远跟得越少，渐渐靠近 36
    rig.wheel(100.0, 100.0, 1000.0)
    assert_true(y() - 20.0 > 30.0 && y() - 20.0 < 35.0)
    rig.wheel(100.0, 100.0, 100000.0)
    assert_true(y() - 20.0 > 35.0 && y() - 20.0 < 36.0)
    assert_eq(handle.offset(), 0.0)
    // 停住再松手：不带速度，沿弹簧回到 0，不会越过边缘
    rig.frames(6)
    let held = y()
    rig.wheel(100.0, 100.0, 0.0, phase=Ended)
    let mut previous = held
    for _ in 0..<90 {
      rig.frames(1)
      assert_true(y() <= previous + 0.001 && y() >= 20.0)
      previous = y()
    }
    assert_eq(y(), 20.0)
  })
}

///|
test "回弹：拖动中反向先把拉出来的收回来再滚动；普通滚轮和不带阶段的鼠标只滚动" {
  bounce_run(t => {
    let handle = @ui.ScrollHandle::new()
    let rig = bounce_rig(t, () => bounce_page(handle, b => b, None))
    rig.wheel(100.0, 100.0, 0.0, phase=Started)
    rig.wheel(100.0, 100.0, 100.0)
    assert_true(bounce_quad_y(rig.window, bounce_color) > 27.0)
    // 往回拖 130：先收回拖过顶边拉出的 100（折成 7 像素），其余的 30 滚动
    rig.wheel(100.0, 100.0, -130.0)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
    assert_eq(handle.offset(), 30.0)
    // 普通鼠标滚轮按行滚动：只滚动，并收回已经拉出去的位移
    rig.wheel(100.0, 100.0, -100.0, precise=false, phase=Ended)
    assert_eq(handle.offset(), 130.0)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
    // 在末尾继续滚：平滑滚动的鼠标到头就停，不拉出边缘
    rig.wheel(100.0, 100.0, -1000.0)
    rig.wheel(100.0, 100.0, -1000.0)
    rig.frames(3)
    assert_eq(handle.offset(), 400.0)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
  })
}

///|
test "回弹：惯性撞到底边时按速度抛出去再回来，之后还在来的惯性不再推动边缘" {
  bounce_run(t => {
    let handle = @ui.ScrollHandle::new()
    let rig = bounce_rig(t, () => bounce_page(handle, b => b, None))
    handle.scroll_to(380.0)
    rig.draw()
    // 手指在内容里拖一下就松开，惯性接着往下，撞到底边
    rig.wheel(100.0, 100.0, 0.0, phase=Started)
    rig.wheel(100.0, 100.0, -10.0)
    rig.wheel(100.0, 100.0, 0.0, phase=Ended)
    assert_eq(handle.offset(), 390.0)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
    let mut lowest : Float = 20.0
    for _ in 0..<12 {
      rig.frames(1)
      rig.wheel(100.0, 100.0, -10.0)
      lowest = lowest.min(bounce_quad_y(rig.window, bounce_color))
    }
    assert_eq(handle.offset(), 400.0)
    assert_true(lowest < 18.0 && lowest > 10.0)
    rig.frames(90)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
  })
}

///|
test "回弹：嵌套时鼠标下最里面的区域拿下整个手势，到头也在那里回弹；关掉它的回弹，到头交给外层" {
  bounce_run(t => {
    let outer = @ui.ScrollHandle::new()
    let inner = @ui.ScrollHandle::new()
    let enabled = Ref(true)
    let rig = bounce_rig(t, () => bounce_nested(outer, inner, enabled))
    let inner_y = () => bounce_quad_y(rig.window, bounce_inner_color)
    assert_eq(inner_y(), 120.0)
    rig.wheel(100.0, 150.0, 0.0, phase=Started)
    rig.wheel(100.0, 150.0, -200.0)
    assert_eq(inner.offset(), 200.0)
    assert_eq(outer.offset(), 0.0)
    // 到头再拖：短列表自己拉出约 12 像素，页面不跟着滚
    rig.wheel(100.0, 150.0, -100.0)
    assert_eq(inner.offset(), 300.0)
    assert_eq(inner_y(), 120.0)
    rig.wheel(100.0, 150.0, -200.0)
    assert_eq(inner.offset(), 300.0)
    assert_true(inner_y() < 108.0 && inner_y() > 105.0)
    assert_eq(outer.offset(), 0.0)
    rig.wheel(100.0, 150.0, 0.0, phase=Ended)
    // 短列表的外面：页面滚
    rig.wheel(100.0, 40.0, -50.0, phase=Started)
    assert_eq(outer.offset(), 50.0)
    rig.wheel(100.0, 40.0, 0.0, phase=Ended)
    // 关掉短列表的回弹：还能滚的时候照样是它滚，页面不动；到头以后交给页面
    enabled.val = false
    inner.scroll_to(0.0)
    outer.scroll_to(0.0)
    rig.draw()
    rig.wheel(100.0, 150.0, 0.0, phase=Started)
    rig.wheel(100.0, 150.0, -100.0)
    rig.wheel(100.0, 150.0, -300.0)
    assert_eq(inner.offset(), 300.0)
    assert_eq(outer.offset(), 0.0)
    // 到头以后：交给页面
    rig.wheel(100.0, 150.0, -300.0)
    rig.wheel(100.0, 150.0, 0.0, phase=Ended)
    assert_eq(inner.offset(), 300.0)
    assert_eq(outer.offset(), 300.0)
  })
}

///|
test "回弹：系统的“减少动态效果”关掉位移，照常滚动" {
  bounce_run(t => {
    let handle = @ui.ScrollHandle::new()
    let rig = bounce_rig(t, () => bounce_page(handle, b => b, None))
    t.app().set_reduce_motion(true)
    rig.draw()
    rig.wheel(100.0, 100.0, 0.0, phase=Started)
    rig.wheel(100.0, 100.0, 50.0)
    rig.wheel(100.0, 100.0, -100.0)
    rig.wheel(100.0, 100.0, 0.0, phase=Ended)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
    assert_eq(handle.offset(), 100.0)
  })
}

///|
test "回弹：拉出和回弹的过程中不重新布局" {
  bounce_run(t => {
    let handle = @ui.ScrollHandle::new()
    let counts : Map[String, Int32] = Map([])
    let probe = @ui.AnyElement::new(BounceProbe::{ measures: counts, })
    let rig = bounce_rig(t, () => bounce_page(handle, b => b, Some(probe)))
    let measured = counts.get("probe").unwrap_or(0)
    rig.wheel(100.0, 100.0, 0.0, phase=Started)
    rig.wheel(100.0, 100.0, 200.0)
    rig.frames(5)
    rig.wheel(100.0, 100.0, 0.0, phase=Ended)
    rig.frames(90)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
    assert_eq(counts.get("probe").unwrap_or(0), measured)
  })
}

///|
test "不接管滚轮的回弹：区域自己滚，用不完的位移拉出边缘，松手回到原位" {
  bounce_run(t => {
    let handle = @ui.ScrollHandle::new()
    let rig = bounce_rig(t, () => {
      bounce_page(handle, b => b.scroll_wheel(false), None)
    })
    rig.wheel(100.0, 100.0, 0.0, phase=Started)
    rig.wheel(100.0, 100.0, 100.0)
    let stretched = bounce_quad_y(rig.window, bounce_color) - 20.0
    assert_true(stretched > 6.0 && stretched < 9.0)
    assert_eq(handle.offset(), 0.0)
    // 往回拖 140：先把拉出来的收回来，其余的 40 滚动
    rig.wheel(100.0, 100.0, -140.0)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
    assert_eq(handle.offset(), 40.0)
    rig.wheel(100.0, 100.0, 0.0, phase=Ended)
    assert_eq(bounce_quad_y(rig.window, bounce_color), 20.0)
  })
}

///|
test "运动参数：构造方法改写跟踪、时间尺度和上限，触屏平台的默认值" {
  let motion = ScrollBounceMotion::new()
    .with_tracking(0.4)
    .with_response(300.0)
    .with_max_stretch(24.0)
  assert_eq(motion.tracking(), 0.4)
  assert_eq(motion.response(), 300.0)
  assert_eq(motion.max_stretch(), Some(24.0))
  let desktop = ScrollBounceMotion::new()
  assert_eq(desktop.tracking(), 0.075)
  assert_eq(desktop.response(), 502.655)
  assert_eq(desktop.max_stretch(), Some(36.0))
  let touch = ScrollBounceMotion::touch()
  assert_eq(touch.tracking(), 0.55)
  assert_eq(touch.response(), 524.0)
  assert_eq(touch.max_stretch(), None)
}

///|
test "弹簧：阻力把没用完的距离还回来，跟踪和时间尺度各自起作用，不越过边缘" {
  let scroll = BouncePhysics::new()
  scroll.begin(600.0)
  assert_eq(scroll.pull(100.0), 0.0)
  assert_true(scroll.offset() > 0.0 && scroll.offset() < 55.0)
  assert_eq(scroll.pull(-130.0), -30.0)
  assert_eq(scroll.offset(), 0.0)
  let stretch = (tracking : Float) => {
    let physics = BouncePhysics::new()
    physics.set_motion(ScrollBounceMotion::new().with_tracking(tracking))
    physics.begin(600.0)
    physics.pull(100.0) |> ignore
    physics.offset()
  }
  assert_true(stretch(0.3) < stretch(0.55))
  assert_true(stretch(0.55) < stretch(0.8))
  let remaining = (response : Double) => {
    let physics = BouncePhysics::new()
    physics.set_motion(ScrollBounceMotion::new().with_response(response))
    physics.begin(600.0)
    physics.pull(180.0) |> ignore
    physics.release()
    physics.step(0.25) |> ignore
    physics.offset()
  }
  assert_true(remaining(1000.0) > remaining(524.0))
  assert_true(remaining(524.0) > remaining(200.0))
  assert_eq(remaining(0.0), 0.0)
  let settled = BouncePhysics::new()
  settled.begin(600.0)
  settled.pull(-200.0) |> ignore
  settled.release()
  let mut previous = settled.offset()
  for _ in 0..<120 {
    settled.step(1.0 / 120.0) |> ignore
    assert_true(settled.offset() >= previous && settled.offset() <= 0.0)
    previous = settled.offset()
  }
  assert_eq(settled.offset(), 0.0)
}

///|
test "下拉框：scroll_bounce 开关传给弹出列表" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let app = t.app()
    let window = t.window()
    let titles = Array::makei(2000, i => "项 \{i}")
    let delegate = SearchableVec::new(SearchableItem::of_strings(titles)).delegate()
    let select = app.new_entity(cx => {
      SelectState::new(delegate, None, window, cx)
    })
    let bounce = Ref(true)
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .h(400.0)
      .p(20.0)
      .child(Select::new(select).scroll_bounce(bounce.val))
      .into_any()
    })
    t.update(select, (state, cx) => state.toggle_menu(window, cx))
    let list = t.read(select).state.list
    let offset = () => t.read(list).scroll_handle().offset()
    let gesture = (dy : Float, phase : @ui.TouchPhase) => {
      window.dispatch_mouse_event(
        ScrollWheel({
          position: { x: 100.0, y: 150.0, },
          delta_x: 0.0,
          delta_y: dy,
          modifiers: @ui.Modifiers::none(),
          precise: true,
          touch_phase: phase,
        }),
      )
      t.redraw()
    }
    assert_eq(offset(), 0.0)
    // 顶上往上拖 50 拉出一点；往回拖 60 时先把它收回来，只滚 10
    gesture(0.0, Started)
    gesture(50.0, Moved)
    gesture(-60.0, Moved)
    assert_eq(offset(), 10.0)
    gesture(0.0, Ended)
    // 关掉回弹：到底以后再拖不拉出边缘，往回 60 就滚 60
    bounce.val = false
    t.redraw()
    gesture(-1000000.0, Moved)
    let max = t.read(list).scroll_handle().max_offset()
    gesture(0.0, Started)
    gesture(-50.0, Moved)
    gesture(60.0, Moved)
    assert_true((offset() - (max - 60.0)).abs() < 0.01)
    // 手势没有结束阶段，列表还在动；放完再结束
    t.pump_and_settle()
  })
}
