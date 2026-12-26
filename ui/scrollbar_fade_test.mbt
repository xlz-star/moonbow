// 覆盖式滚动条的淡入淡出：平时不显示，滚动后淡入，停止 1 秒后淡出，悬停滚动条区域或
// 拖动滑块时保持显示，系统“减少动态效果”时直接显示 / 隐藏，淡出结束后不再请求帧。
// 时间线用假时钟：淡入 120 ms，停留 1000 ms，淡出 250 ms（见 `scrollbar_fade.mbt`）。

///|
priv struct SbRig {
  now : Ref[Double]
  app : @ui.App
  window : @ui.Window
  scroll : @ui.ScrollHandle
}

///|
/// 80 宽的容器里 100 高的纵向滚动区，10 个 30 高的格子（内容 300，最大滚动 200）；
/// 纵向滑块在 x = 71..77。
fn sb_rig() -> SbRig {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let rig = {
    now,
    app,
    window: @ui.Window::new(app),
    scroll: @ui.ScrollHandle::new(),
  }
  rig.draw_at(0.0)
  rig
}

///|
fn SbRig::tree(self : SbRig) -> @ui.Div {
  let list = @ui.div().h(100.0).flex_col().overflow_y_scroll(self.scroll)
  for _ in 0..<10 {
    list.child(@ui.div().h(30.0).flex_none()) |> ignore
  }
  @ui.div().w(80.0).child(list)
}

///|
/// 把时钟拨到 `at` 毫秒再画一帧。
fn SbRig::draw_at(self : SbRig, at : Double) -> Unit {
  self.now.val = at
  self.window.draw(self.tree().into_any(), 400.0, 300.0, 1.0)
}

///|
/// 场景里的纵向滑块。
fn SbRig::thumb(self : SbRig) -> @scene.Quad? {
  for quad in self.window.scene().quads() {
    if quad.bounds.x == 71.0 && quad.bounds.width == 6.0 {
      return Some(quad)
    }
  }
  None
}

///|
/// 滑块现在的透明度（没画滑块是 0）。
fn SbRig::alpha(self : SbRig) -> Float {
  match self.thumb() {
    Some(quad) =>
      match quad.background {
        Solid(color) => color.a
        _ => abort("滑块不是纯色")
      }
    None => 0.0
  }
}

///|
/// 完全显示时的透明度。
fn sb_full() -> Float {
  @scene.rgba(0x00000047U).a
}

///|
fn sb_near(a : Float, b : Float) -> Bool {
  (a - b).abs() < 0.0001
}

///|
test "滚动条：平时不显示，第一次绘制也不算滚动，空闲时不请求帧" {
  let rig = sb_rig()
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
  // 内容超出：最大滚动距离已经算出来了，只是滑块没画
  assert_eq(rig.scroll.max_offset(), 200.0)
  // 隔很久再画也一样
  rig.draw_at(60000.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
  assert_false(rig.window.advance_time())
}

///|
test "滚动条：滚动后淡入，停止滚动 1 秒后淡出，淡出结束后不再请求帧" {
  let rig = sb_rig()
  rig.scroll.scroll_to(200.0)
  // 滚动那一帧开始淡入，从 0 起：看不见，请求下一帧继续
  rig.draw_at(1000.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), Some(1000.0))
  // 淡入 120 ms：一半时透明度一半
  rig.draw_at(1060.0)
  assert_true(sb_near(rig.alpha(), sb_full() * 0.5))
  assert_eq(rig.window.next_frame_at(), Some(1060.0))
  // 淡入完成：完全显示，不再逐帧重绘，只请求 1 秒到点（1000 + 1000）时的一帧
  rig.draw_at(1120.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(2000.0))
  rig.draw_at(1999.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(2000.0))
  // 滑块在右侧，长度为可视比例 100 / 300，滚到底时贴着轨道下端
  guard rig.thumb() is Some(thumb) else { abort("没有滑块") }
  assert_eq(thumb.bounds.x, 71.0)
  assert_true((thumb.bounds.height - 94.0 / 3.0).abs() < 0.01)
  assert_true((thumb.bounds.y + thumb.bounds.height - 97.0).abs() < 0.01)
  // 到点开始淡出，250 ms 淡完，期间逐帧重绘
  rig.draw_at(2000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(2000.0))
  rig.draw_at(2125.0)
  assert_true(sb_near(rig.alpha(), sb_full() * 0.5))
  assert_eq(rig.window.next_frame_at(), Some(2125.0))
  // 淡出结束：不画，也不再请求任何帧
  rig.draw_at(2250.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
  assert_false(rig.window.advance_time())
  rig.draw_at(9000.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
  assert_false(rig.window.advance_time())
}

///|
test "滚动条：停留期间继续滚动会延长显示，淡出到一半再滚动从当前透明度接着淡入" {
  let rig = sb_rig()
  rig.scroll.scroll_to(100.0)
  rig.draw_at(1000.0)
  rig.draw_at(1200.0)
  // 1900 又滚了一下：停留时间从 1900 重新算，2000 不会开始淡出
  rig.scroll.scroll_to(120.0)
  rig.draw_at(1900.0)
  rig.draw_at(2500.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(2900.0))
  // 2900 到点，3025 淡出了一半
  rig.draw_at(3025.0)
  assert_true(sb_near(rig.alpha(), sb_full() * 0.5))
  // 这时再滚动：从一半的透明度接着往上长，60 ms 后又回到完全显示
  rig.scroll.scroll_to(150.0)
  rig.draw_at(3025.0)
  assert_true(sb_near(rig.alpha(), sb_full() * 0.5))
  rig.draw_at(3085.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(4025.0))
}

///|
test "滚动条：滚轮、程序调用 scroll_by 都算滚动" {
  let rig = sb_rig()
  wheel_at(rig.window, 10.0, 10.0, -30.0)
  assert_eq(rig.scroll.offset(), 30.0)
  rig.draw_at(0.0)
  rig.draw_at(120.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  rig.draw_at(5000.0)
  assert_true(rig.thumb() is None)
  rig.scroll.scroll_by(10.0)
  rig.draw_at(5000.0)
  rig.draw_at(5120.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
}

///|
test "滚动条：鼠标停在滚动条区域里一直显示，离开后再停留 1 秒才淡出" {
  let rig = sb_rig()
  // 没滚动过，鼠标移到右边缘：淡入
  move_to(rig.window, 75.0, 50.0)
  rig.draw_at(100.0)
  assert_eq(rig.window.next_frame_at(), Some(100.0))
  rig.draw_at(220.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  // 悬停期间不请求帧，隔多久都不消失
  assert_eq(rig.window.next_frame_at(), None)
  rig.draw_at(5000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), None)
  assert_false(rig.window.advance_time())
  // 滚动条区域里移动不引起重复处理
  move_to(rig.window, 78.0, 60.0)
  rig.draw_at(5100.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  // 鼠标移到容器中间：这一刻起再停留 1 秒
  move_to(rig.window, 20.0, 60.0)
  rig.draw_at(6000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(7000.0))
  rig.draw_at(6999.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  rig.draw_at(7125.0)
  assert_true(sb_near(rig.alpha(), sb_full() * 0.5))
  rig.draw_at(7250.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
}

///|
test "滚动条：鼠标离开窗口也算离开滚动条区域" {
  let rig = sb_rig()
  move_to(rig.window, 75.0, 50.0)
  rig.draw_at(0.0)
  rig.draw_at(200.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  rig.window.mouse_exited()
  rig.draw_at(3000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(4000.0))
  rig.draw_at(4250.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
}

///|
/// 深色界面里黑色的滑块看不见。颜色可以设在滚动容器自己身上，也可以从外层继承。
test "滚动条：文字是浅色时滑块换成白色，div 和 list 都一样" {
  let app = @ui.App::new()
  app.set_scrollbar_visibility(Always)
  let light = @scene.rgb(0xFAFAFAU)
  let dark = @scene.rgb(0x0A0A0AU)
  let rows = (scroll : @ui.ScrollHandle) => {
    @ui.div()
    .h(100.0)
    .flex_col()
    .overflow_y_scroll(scroll)
    .child(@ui.div().h(300.0).flex_none())
  }
  let state = @ui.ListState::new(20)
  let thumb = (tree : @ui.Div) => {
    let window = @ui.Window::new(app)
    window.draw(tree.into_any(), 400.0, 300.0, 1.0)
    window
    .scene()
    .quads()
    .iter()
    .filter(quad => quad.bounds.width == 6.0)
    .map(quad => quad.background)
    .collect()
  }
  let white : Array[@scene.Background] = [Solid(@scene.rgba(0xFFFFFF47U))]
  let black : Array[@scene.Background] = [Solid(@scene.rgba(0x00000047U))]
  let scroll = @ui.ScrollHandle::new()
  let box = () => @ui.div().w(80.0)
  assert_true(thumb(box().child(rows(scroll).text_color(light))) == white)
  assert_true(thumb(box().text_color(light).child(rows(scroll))) == white)
  // 离得近的颜色优先：深色界面里的浅色卡片用黑色
  assert_true(
    thumb(box().text_color(light).child(rows(scroll).text_color(dark))) == black,
  )
  let list = () => {
    @ui.list(state, @ui.div().h(100.0).style(), _ => @ui.div().h(25.0))
  }
  assert_true(thumb(box().text_color(light).child(list())) == white)
  assert_true(thumb(box().child(list())) == black)
}

///|
test "滚动条：拖动滑块期间一直显示且颜色更深，松开后再停留 1 秒" {
  let rig = sb_rig()
  rig.scroll.scroll_to(30.0)
  rig.draw_at(0.0)
  rig.draw_at(120.0)
  // 在滑块上按下开始拖动（滑块 y 约 12..44），拖到更下面
  press_at(rig.window, 74.0, 20.0)
  assert_true(rig.scroll.is_dragging())
  move_to(rig.window, 74.0, 50.0)
  rig.draw_at(600.0)
  assert_true(rig.scroll.offset() > 30.0)
  // 鼠标拖出容器，拖动仍然继续；拖动着隔多久都不淡出，颜色是拖动时的深色，不请求帧
  move_to(rig.window, 20.0, 50.0)
  rig.draw_at(8000.0)
  assert_true(sb_near(rig.alpha(), @scene.rgba(0x0000007AU).a))
  assert_eq(rig.window.next_frame_at(), None)
  // 松开：从这一刻起停留 1 秒
  release_at(rig.window, 20.0, 50.0)
  assert_false(rig.scroll.is_dragging())
  rig.draw_at(9000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(10000.0))
  rig.draw_at(10250.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
}

///|
test "滚动条：减少动态效果时不渐变，滚动时直接显示，1 秒后直接消失" {
  let rig = sb_rig()
  rig.app.set_reduce_motion(true)
  rig.scroll.scroll_to(60.0)
  // 滚动那一帧就是完全显示
  rig.draw_at(1000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  // 不逐帧重绘，只请求到点那一帧
  assert_eq(rig.window.next_frame_at(), Some(2000.0))
  rig.draw_at(1999.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  // 到点直接消失，之后不再请求帧
  rig.draw_at(2000.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
  // 悬停时直接显示，离开 1 秒后直接消失
  move_to(rig.window, 75.0, 50.0)
  rig.draw_at(3000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), None)
  move_to(rig.window, 20.0, 50.0)
  rig.draw_at(4000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), Some(5000.0))
  rig.draw_at(5000.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
}

///|
test "滚动条：内容放得下时没有滑块，滚动和悬停都不请求帧" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let scroll = @ui.ScrollHandle::new()
  let draw = (at : Double) => {
    now.val = at
    window.draw(
      @ui.div()
      .w(80.0)
      .child(
        @ui.div()
        .h(100.0)
        .flex_col()
        .overflow_y_scroll(scroll)
        .child(@ui.div().h(30.0).flex_none()),
      )
      .into_any(),
      400.0,
      300.0,
      1.0,
    )
  }
  draw(0.0)
  move_to(window, 75.0, 50.0)
  draw(100.0)
  assert_eq(scroll.max_offset(), 0.0)
  assert_eq(window.next_frame_at(), None)
  for quad in window.scene().quads() {
    assert_true(quad.bounds.width != 6.0)
  }
}

///|
test "滚动条：横向滑块同样淡入淡出，纵向和横向共用一个透明度" {
  let now = Ref(0.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  let window = @ui.Window::new(app)
  let scroll = @ui.ScrollHandle::new()
  let draw = (at : Double) => {
    now.val = at
    window.draw(
      @ui.div().w(100.0).child(x_strip(scroll, 10)).into_any(),
      400.0,
      300.0,
      1.0,
    )
  }
  let thumb = () => {
    for quad in window.scene().quads() {
      if quad.bounds.height == 6.0 && quad.bounds.y == 31.0 {
        return Some(quad)
      }
    }
    None
  }
  draw(0.0)
  assert_true(thumb() is None)
  scroll.scroll_to_x(500.0)
  draw(1000.0)
  assert_true(thumb() is None)
  draw(1120.0)
  // 滑块在底部，宽度为可视比例 100 / 300，滚到底时贴着轨道右端
  guard thumb() is Some(quad) else { abort("没有横向滑块") }
  assert_true((quad.bounds.width - 94.0 / 3.0).abs() < 0.01)
  assert_true((quad.bounds.x + quad.bounds.width - 97.0).abs() < 0.01)
  assert_eq(window.next_frame_at(), Some(2000.0))
  draw(2250.0)
  assert_true(thumb() is None)
  assert_eq(window.next_frame_at(), None)
}

///|
test "滚动条：常显模式一直完全显示，不渐变也不请求帧，切回自动隐藏时不把期间的滚动当成刚发生的" {
  let rig = sb_rig()
  assert_eq(
    rig.app.scrollbar_visibility(),
    @ui.ScrollbarVisibility::WhenScrolling,
  )
  rig.app.set_scrollbar_visibility(Always)
  rig.draw_at(0.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), None)
  // 滚动、隔很久，都是完全显示，不请求帧
  rig.scroll.scroll_to(100.0)
  rig.draw_at(500.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), None)
  rig.draw_at(60000.0)
  assert_true(sb_near(rig.alpha(), sb_full()))
  assert_eq(rig.window.next_frame_at(), None)
  assert_false(rig.window.advance_time())
  // 切回自动隐藏：常显期间的滚动不算，滑块直接隐藏
  rig.app.set_scrollbar_visibility(WhenScrolling)
  rig.draw_at(60000.0)
  assert_true(rig.thumb() is None)
  assert_eq(rig.window.next_frame_at(), None)
}
