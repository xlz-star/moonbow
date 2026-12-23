///|
fn pv_draw(window : @ui.Window, root : @ui.Div) -> Unit {
  window.draw(root.into_any(), 400.0, 300.0, 1.0)
}

///|
fn pv_rect(x : Float, y : Float, w : Float, h : Float) -> @scene.Bounds {
  @scene.Bounds::new(x, y, w, h)
}

///|
/// 页面：背景面板，一块 200x100 的地图在 (20, 40)，`overlay` 画在它后面。
fn pv_page(overlay : @ui.Div?, params~ : Json = Json::null()) -> @ui.Div {
  let root = @ui.div()
    .id("page")
    .size_full()
    .child(@ui.div().id("bg").absolute().size_full().bg(@scene.rgb(0xEEEEEEU)))
    .child(
      @ui.platform_view("map", "m1", params~)
      .absolute()
      .left(20.0)
      .top(40.0)
      .w(200.0)
      .h(100.0),
    )
  if overlay is Some(o) {
    root.child(o) |> ignore
  }
  root
}

///|
test "创建：第一次同步带 kind、参数、通道名和布局；没有变化时再取为空" {
  let window = @ui.Window::new(@ui.App::new())
  pv_draw(window, pv_page(None, params={ "center": [31.2, 121.5], "zoom": 12 }))
  guard window.take_platform_view_sync() is Some(sync) else {
    fail("应有同步")
  }
  assert_eq(sync.destroy, [])
  assert_eq(sync.params, [])
  assert_eq(sync.create.length(), 1)
  let create = sync.create[0]
  assert_eq(create.id, "m1")
  assert_eq(create.kind, "map")
  assert_eq(create.channel, "moonbow/platform_view/map/m1")
  assert_eq(create.channel, @ui.platform_view_channel("map", "m1"))
  assert_eq(create.params.stringify(), "{\"center\":[31.2,121.5],\"zoom\":12}")
  assert_eq(sync.layout, [
    {
      id: "m1",
      frame: pv_rect(20.0, 40.0, 200.0, 100.0),
      clip: pv_rect(20.0, 40.0, 200.0, 100.0),
      clip_rounded: false,
      clip_radii: @scene.Corners::all(0.0),
      covers: [],
      opacity: 1.0,
      visible: true,
      interactive: true,
      z: 0,
      rotated: false,
    },
  ])
  assert_true(window.take_platform_view_sync() is None)
  // 重绘同样的内容：仍然没有变化
  pv_draw(window, pv_page(None, params={ "center": [31.2, 121.5], "zoom": 12 }))
  assert_true(window.take_platform_view_sync() is None)
}

///|
test "参数更新只发新参数，不重建，布局也不重复发" {
  let window = @ui.Window::new(@ui.App::new())
  pv_draw(window, pv_page(None, params={ "zoom": 12 }))
  window.take_platform_view_sync() |> ignore
  pv_draw(window, pv_page(None, params={ "zoom": 13 }))
  guard window.take_platform_view_sync() is Some(sync) else {
    fail("应有同步")
  }
  assert_eq(sync.create, [])
  assert_eq(sync.destroy, [])
  assert_eq(sync.layout, [])
  assert_eq(sync.params.length(), 1)
  assert_eq(sync.params[0].0, "m1")
  assert_eq(sync.params[0].1.stringify(), "{\"zoom\":13}")
}

///|
test "销毁：元素不再绘制时通知销毁并回调 on_event，再出现时重新创建" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PlatformViewEvent] = []
  let page = () => {
    @ui.div()
    .id("page")
    .size_full()
    .child(
      @ui.platform_view("map", "m1", on_event=(e, _, _) => events.push(e))
      .w(100.0)
      .h(80.0),
    )
  }
  pv_draw(window, page())
  window.take_platform_view_sync() |> ignore
  assert_eq(events, [])
  pv_draw(window, @ui.div().id("page").size_full())
  assert_eq(events, [Destroyed])
  guard window.take_platform_view_sync() is Some(gone) else {
    fail("应有同步")
  }
  assert_eq(gone.destroy, ["m1"])
  assert_eq(gone.create, [])
  assert_eq(gone.layout, [])
  assert_eq(window.platform_view_layouts(), [])
  pv_draw(window, page())
  guard window.take_platform_view_sync() is Some(back) else {
    fail("应有同步")
  }
  assert_eq(back.create.map(c => c.id), ["m1"])
}

///|
test "宿主重建原生窗口后 reset：全部视图重新创建" {
  let window = @ui.Window::new(@ui.App::new())
  pv_draw(window, pv_page(None))
  window.take_platform_view_sync() |> ignore
  window.reset_platform_views()
  guard window.take_platform_view_sync() is Some(sync) else {
    fail("应有同步")
  }
  assert_eq(sync.create.map(c => c.id), ["m1"])
  assert_eq(sync.layout.length(), 1)
}

///|
test "在滚动容器里：滚动改变位置，滚出可见区域后隐藏但不销毁，滚回来恢复" {
  let window = @ui.Window::new(@ui.App::new())
  let scroll = @ui.ScrollHandle::new()
  let tree = () => {
    @ui.div()
    .id("list")
    .w(300.0)
    .h(200.0)
    .overflow_y_scroll(scroll)
    .child(@ui.div().id("pad").h(300.0).flex_none())
    .child(@ui.platform_view("video", "v1").w(300.0).h(100.0).flex_none())
    .child(@ui.div().id("tail").h(400.0).flex_none())
  }
  pv_draw(window, tree())
  // 视频在 y=300 起，窗口高 300 但容器高 200：完全在容器外
  guard window.take_platform_view_sync() is Some(first) else {
    fail("应有同步")
  }
  assert_eq(first.create.map(c => c.id), ["v1"])
  assert_eq(first.layout[0].frame, pv_rect(0.0, 300.0, 300.0, 100.0))
  assert_true(first.layout[0].clip.is_empty())
  assert_false(first.layout[0].visible)
  // 滚动 150：视频在 y=150，容器可见到 y=200，露出上半 50
  scroll.scroll_to(150.0)
  pv_draw(window, tree())
  guard window.take_platform_view_sync() is Some(scrolled) else {
    fail("应有同步")
  }
  assert_eq(scrolled.create, [])
  assert_eq(scrolled.destroy, [])
  assert_eq(scrolled.layout.length(), 1)
  assert_eq(scrolled.layout[0].frame, pv_rect(0.0, 150.0, 300.0, 100.0))
  assert_eq(scrolled.layout[0].clip, pv_rect(0.0, 150.0, 300.0, 50.0))
  assert_true(scrolled.layout[0].visible)
  // 再滚到完全可见
  scroll.scroll_to(250.0)
  pv_draw(window, tree())
  guard window.take_platform_view_sync() is Some(full) else {
    fail("应有同步")
  }
  assert_eq(full.layout[0].clip, pv_rect(0.0, 50.0, 300.0, 100.0))
}

///|
test "圆角容器裁剪：给外接矩形加圆角标记；不透明度跟随祖先；多个视图按绘制顺序编号" {
  let window = @ui.Window::new(@ui.App::new())
  pv_draw(
    window,
    @ui.div()
    .id("page")
    .size_full()
    .child(
      @ui.div()
      .id("card")
      .absolute()
      .left(10.0)
      .top(10.0)
      .w(200.0)
      .h(120.0)
      .overflow_hidden()
      .rounded(16.0)
      .child(@ui.platform_view("map", "a").size_full()),
    )
    .child(
      @ui.div()
      .id("faded")
      .absolute()
      .left(220.0)
      .top(10.0)
      .w(100.0)
      .h(100.0)
      .opacity(0.5)
      .child(@ui.platform_view("web", "b").size_full()),
    )
    .child(
      @ui.div()
      .id("hidden")
      .absolute()
      .left(220.0)
      .top(150.0)
      .w(100.0)
      .h(100.0)
      .opacity(0.0)
      .child(@ui.platform_view("web", "c").size_full()),
    ),
  )
  let layouts = window.platform_view_layouts()
  assert_eq(layouts.map(l => (l.id, l.z)), [("a", 0), ("b", 1), ("c", 2)])
  let a = layouts[0]
  assert_eq(a.clip, pv_rect(10.0, 10.0, 200.0, 120.0))
  assert_true(a.clip_rounded)
  assert_eq(a.clip_radii.top_left, 16.0)
  assert_eq(a.clip_radii.bottom_right, 16.0)
  assert_false(layouts[1].clip_rounded)
  assert_eq(layouts[1].opacity, 0.5)
  assert_true(layouts[1].visible)
  assert_eq(layouts[2].opacity, 0.0)
  assert_false(layouts[2].visible)
}

///|
test "层叠：画在视图之后的 Moonbow 内容变成挖空区域，画在之前的和不相交的不算" {
  let window = @ui.Window::new(@ui.App::new())
  let popover = @ui.div()
    .id("popover")
    .absolute()
    .left(120.0)
    .top(80.0)
    .w(160.0)
    .h(100.0)
    .bg(@scene.rgb(0xFFFFFFU))
  let far = @ui.div()
    .id("far")
    .absolute()
    .left(300.0)
    .top(200.0)
    .w(50.0)
    .h(50.0)
    .bg(@scene.rgb(0xFF0000U))
  pv_draw(window, pv_page(Some(popover.child(far))))
  // 弹层与视图相交的部分：x 120..220，y 80..140
  assert_eq(window.platform_view_layouts()[0].covers, [
    pv_rect(120.0, 80.0, 100.0, 60.0),
  ])
  // 没有弹层：背景面板（画在视图之前）不挖空
  pv_draw(window, pv_page(None))
  assert_eq(window.platform_view_layouts()[0].covers, [])
  // 完全在视图外的内容不产生挖空
  pv_draw(window, pv_page(Some(far)))
  assert_eq(window.platform_view_layouts()[0].covers, [])
}

///|
test "层叠：小图元合并成不超过上限的几块，不漏挖；2 倍缩放时仍是逻辑像素" {
  let window = @ui.Window::new(@ui.App::new())
  // 视图上面一排 20 个不相连的色块
  let strip = @ui.div().id("strip").absolute().left(20.0).top(60.0).flex_row()
  for i in 0..<20 {
    strip.child(
      @ui.div().id("dot\{i}").w(4.0).h(4.0).mr(6.0).bg(@scene.rgb(0x000000U)),
    )
    |> ignore
  }
  window.draw(pv_page(Some(strip)).into_any(), 400.0, 300.0, 2.0)
  let covers = window.platform_view_layouts()[0].covers
  assert_true(covers.length() > 0 && covers.length() <= @ui.max_covers)
  // 每个色块都落在某一块挖空区域里
  for i in 0..<20 {
    let x = 20.0F + Float::from_int(i) * 10.0F + 2.0F
    assert_true(covers.any(c => c.contains(x, 62.0)))
  }
}

///|
/// 弹层：带阴影的 120x70 圆角卡片在 (60, 50)，里面一个带边框的按钮；整块在地图的
/// 可见区域（20..220, 40..140）里，阴影外扩到卡片外面的地图上。
fn pv_shadow_card() -> @ui.Div {
  @ui.div()
  .id("card")
  .absolute()
  .left(60.0)
  .top(50.0)
  .w(120.0)
  .h(70.0)
  .rounded(12.0)
  .bg(@scene.rgb(0xFFFFFFU))
  .shadow(@scene.rgba(0x00000040U), offset_y=8.0, blur=16.0)
  .child(
    @ui.div()
    .id("button")
    .absolute()
    .left(10.0)
    .top(30.0)
    .w(100.0)
    .h(30.0)
    .rounded(6.0)
    .border(1.0)
    .border_color(@scene.rgb(0xCBD5E1U))
    .bg(@scene.rgb(0xF1F5F9U)),
  )
}

///|
test "层叠：弹层带阴影时挖空等于卡片本身的边界，阴影和圆角不扩大挖空" {
  for scale in [1.0F, 2.0F] {
    let window = @ui.Window::new(@ui.App::new())
    window.draw(pv_page(Some(pv_shadow_card())).into_any(), 400.0, 300.0, scale)
    // 阴影确实画了：没有它这个测试什么都证明不了
    assert_true(window.scene().shadows().length() > 0)
    assert_eq(window.platform_view_layouts()[0].covers, [
      pv_rect(60.0, 50.0, 120.0, 70.0),
    ])
  }
}

///|
test "层叠：几乎透明的图元不挖空，半透明的挖空，只有边框的矩形只挖那一圈" {
  let window = @ui.Window::new(@ui.App::new())
  let tint = (color : UInt32) => {
    @ui.div()
    .id("tint")
    .absolute()
    .left(60.0)
    .top(50.0)
    .w(100.0)
    .h(60.0)
    .bg(@scene.rgba(color))
  }
  let covers = () => window.platform_view_layouts()[0].covers
  // alpha 3/255：看不出来
  pv_draw(window, pv_page(Some(tint(0x00000003U))))
  assert_eq(covers(), [])
  // alpha 64/255：半透明，保留（协议里写明的取舍）
  pv_draw(window, pv_page(Some(tint(0x00000040U))))
  assert_eq(covers(), [pv_rect(60.0, 50.0, 100.0, 60.0)])
  // 不透明的背景再乘上元素的不透明度 0.02：同样看不出来
  pv_draw(window, pv_page(Some(tint(0xFFFFFFFFU).opacity(0.02))))
  assert_eq(covers(), [])
  // 背景透明、只有 2 宽的红边：挖四条边，里面仍是原生视图
  pv_draw(
    window,
    pv_page(
      Some(
        @ui.div()
        .id("ring")
        .absolute()
        .left(60.0)
        .top(50.0)
        .w(100.0)
        .h(60.0)
        .border(2.0)
        .border_color(@scene.rgb(0xFF0000U)),
      ),
    ),
  )
  let ring = covers()
  assert_true(ring.any(c => c.contains(61.0, 80.0)))
  assert_true(ring.any(c => c.contains(100.0, 51.0)))
  assert_true(ring.any(c => c.contains(158.5, 80.0)))
  assert_true(ring.any(c => c.contains(100.0, 108.5)))
  assert_false(ring.any(c => c.contains(110.0, 80.0)))
}

///|
test "层叠：分散的不透明图元超过上限时，先并彼此最近的，总面积不超过按对合并的上界" {
  let window = @ui.Window::new(@ui.App::new())
  // 8 对 10x10 的黑块：一对里两块相距 4，不相连，共 16 块，超过 max_covers
  let layer = @ui.div().id("layer").absolute().left(0.0).top(0.0).size_full()
  let centers : Array[(Float, Float)] = []
  for col in 0..<4 {
    for row in 0..<2 {
      let x = 30.0F + Float::from_int(col) * 48.0F
      let y = 50.0F + Float::from_int(row) * 40.0F
      for k in 0..<2 {
        let left = x + Float::from_int(k) * 14.0F
        centers.push((left + 5.0F, y + 5.0F))
        layer.child(
          @ui.div()
          .id("sq-\{col}-\{row}-\{k}")
          .absolute()
          .left(left)
          .top(y)
          .size(10.0)
          .bg(@scene.rgb(0x000000U)),
        )
        |> ignore
      }
    }
  }
  pv_draw(window, pv_page(Some(layer)))
  let covers = window.platform_view_layouts()[0].covers
  assert_eq(covers.length(), @ui.max_covers)
  // 每一块都是一对黑块的外接矩形 24x10，总面积 8 * 240 = 1920；退化成整体的
  // 外接矩形（168x50 = 8400）或者把相邻的两对并起来（每对多出 240）都会超过上界
  let mut total = 0.0F
  for c in covers {
    total += c.width * c.height
  }
  assert_true(total <= 2000.0)
  // 不漏挖：每个黑块的中心都在某一块里
  for center in centers {
    assert_true(covers.any(c => c.contains(center.0, center.1)))
  }
}

///|
test "命中：阴影不挖空；弹层命中区域里的阴影部分仍留给 Moonbow，命中区域之外的交给原生视图" {
  let window = @ui.Window::new(@ui.App::new())
  // 透明的弹层容器（24 内边距，occlude）里放带阴影的卡片：阴影落在容器的内边距上
  let popover = @ui.div()
    .id("popover")
    .absolute()
    .left(36.0)
    .top(26.0)
    .p(24.0)
    .occlude()
    .child(
      @ui.div()
      .id("card")
      .w(120.0)
      .h(70.0)
      .bg(@scene.rgb(0xFFFFFFU))
      .shadow(@scene.rgba(0x00000040U), offset_y=8.0, blur=16.0),
    )
  pv_draw(window, pv_page(Some(popover)))
  assert_true(window.scene().shadows().length() > 0)
  let covers = window.platform_view_layouts()[0].covers
  assert_eq(covers, [pv_rect(60.0, 50.0, 120.0, 70.0)])
  // 内边距里的阴影：没有挖空，触摸仍然留给 Moonbow（弹层的命中区域在最上层）
  assert_false(covers.any(c => c.contains(45.0, 60.0)))
  assert_eq(window.platform_view_at({ x: 45.0, y: 60.0, }), None)
  // 卡片本身
  assert_eq(window.platform_view_at({ x: 120.0, y: 85.0, }), None)
  // 弹层的命中区域之外：看到的是原生视图，触摸也交给它，哪怕阴影淡淡地扩到那里
  assert_eq(window.platform_view_at({ x: 25.0, y: 130.0, }), Some("m1"))
  assert_eq(window.platform_view_at({ x: 212.0, y: 100.0, }), Some("m1"))
}

///|
test "命中：视图区域交给原生视图；弹层盖住、不可交互、被裁掉的地方不转交" {
  let window = @ui.Window::new(@ui.App::new())
  let popover = @ui.div()
    .id("popover")
    .absolute()
    .left(120.0)
    .top(80.0)
    .w(160.0)
    .h(100.0)
    .occlude()
  pv_draw(window, pv_page(Some(popover)))
  assert_eq(window.platform_view_at({ x: 50.0, y: 60.0, }), Some("m1"))
  // 弹层盖住的部分留给 Moonbow
  assert_eq(window.platform_view_at({ x: 150.0, y: 100.0, }), None)
  // 视图之外
  assert_eq(window.platform_view_at({ x: 300.0, y: 250.0, }), None)
  assert_eq(window.platform_view_at({ x: 10.0, y: 10.0, }), None)
  // 弹层关闭：整块视图都转交
  pv_draw(window, pv_page(None))
  assert_eq(window.platform_view_at({ x: 150.0, y: 100.0, }), Some("m1"))
  // 非 occlude 的可点击元素盖在上面，同样留给 Moonbow
  let button = @ui.div()
    .id("button")
    .absolute()
    .left(30.0)
    .top(50.0)
    .size(30.0)
    .on_click((_, _, _) => ())
  pv_draw(window, pv_page(Some(button)))
  assert_eq(window.platform_view_at({ x: 40.0, y: 60.0, }), None)
  assert_eq(window.platform_view_at({ x: 100.0, y: 60.0, }), Some("m1"))
}

///|
test "不可交互的视图：触摸留给 Moonbow，但仍然显示和同步" {
  let window = @ui.Window::new(@ui.App::new())
  pv_draw(
    window,
    @ui.div()
    .id("page")
    .size_full()
    .child(
      @ui.platform_view("map", "preview", interactive=false).w(100.0).h(100.0),
    ),
  )
  assert_eq(window.platform_view_at({ x: 50.0, y: 50.0, }), None)
  let layouts = window.platform_view_layouts()
  assert_false(layouts[0].interactive)
  assert_true(layouts[0].visible)
}

///|
test "宿主事件交给 on_event；同一个编号出现两次只认第一个" {
  let window = @ui.Window::new(@ui.App::new())
  let events : Array[@ui.PlatformViewEvent] = []
  pv_draw(
    window,
    @ui.div()
    .id("page")
    .size_full()
    .child(
      @ui.platform_view("map", "m1", on_event=(e, _, _) => events.push(e))
      .w(100.0)
      .h(100.0),
    )
    .child(@ui.platform_view("web", "m1").w(50.0).h(50.0)),
  )
  window.dispatch_platform_view_event("m1", Created)
  window.dispatch_platform_view_event("m1", Failed("没有注册 map"))
  window.dispatch_platform_view_event("unknown", Created)
  assert_eq(events, [Created, Failed("没有注册 map")])
  assert_eq(window.platform_view_layouts().length(), 1)
  guard window.take_platform_view_sync() is Some(sync) else {
    fail("应有同步")
  }
  assert_eq(sync.create.map(c => c.kind), ["map"])
}

///|
test "同步编码成 JSON：宿主按固定字段解析" {
  let window = @ui.Window::new(@ui.App::new())
  pv_draw(
    window,
    pv_page(
      Some(
        @ui.div()
        .id("pop")
        .absolute()
        .left(100.0)
        .top(60.0)
        .size(40.0)
        .bg(@scene.rgb(0)),
      ),
      params={ "a": 1 },
    ),
  )
  guard window.take_platform_view_sync() is Some(sync) else {
    fail("应有同步")
  }
  assert_eq(
    sync.to_json().stringify(),
    "{\"destroy\":[],\"create\":[{\"id\":\"m1\",\"kind\":\"map\",\"params\":{\"a\":1},\"channel\":\"moonbow/platform_view/map/m1\"}],\"params\":[],\"layout\":[{\"id\":\"m1\",\"frame\":[20,40,200,100],\"clip\":[20,40,200,100],\"clip_rounded\":false,\"clip_radii\":[0,0,0,0],\"covers\":[[100,60,40,40]],\"opacity\":1,\"visible\":true,\"interactive\":true,\"z\":0,\"rotated\":false}]}",
  )
}

///|
/// 缓存视图的内容：一块地图，位置固定。
struct PvPanel {}

///|
impl @ui.Render for PvPanel with fn render(_self, _window, _cx) {
  @ui.div()
  .id("panel")
  .size_full()
  .child(@ui.platform_view("map", "cached").size_full())
  .into_any()
}

///|
/// 根视图：`gap` 个色块（画在缓存视图之前，改变场景里的图元数）、缓存视图、
/// 之后的一块盖在地图上的内容。
struct PvHost {
  mut gap : Int32
  cached : @ui.Entity[PvPanel]
}

///|
impl @ui.Render for PvHost with fn render(self, _window, _cx) {
  let root = @ui.div().id("host").size_full()
  for i in 0..<self.gap {
    root.child(
      @ui.div()
      .id("gap\{i}")
      .absolute()
      .left(300.0)
      .top(Float::from_int(i) * 10.0)
      .size(8.0)
      .bg(@scene.rgb(0x112233U)),
    )
    |> ignore
  }
  root
  .child(
    @ui.div()
    .id("slot")
    .absolute()
    .left(20.0)
    .top(30.0)
    .w(200.0)
    .h(100.0)
    .child(@ui.cached_view(self.cached, @ui.div().size_full().style())),
  )
  .child(
    @ui.div()
    .id("above")
    .absolute()
    .left(100.0)
    .top(100.0)
    .w(200.0)
    .h(50.0)
    .bg(@scene.rgb(0xFFFFFFU)),
  )
  .into_any()
}

///|
test "缓存视图重放：沿用上一帧时视图的布局、命中和挖空区域不变，前面的图元数变了也对" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let panel = app.new_entity(_ => PvPanel::{ })
  let host = app.new_entity(_ => PvHost::{ gap: 0, cached: panel, })
  window.set_root(host)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  guard window.take_platform_view_sync() is Some(first) else {
    fail("应有同步")
  }
  assert_eq(first.create.map(c => c.id), ["cached"])
  let expected = window.platform_view_layouts()
  assert_eq(expected[0].frame, pv_rect(20.0, 30.0, 200.0, 100.0))
  // 盖在地图下半部分上的内容：x 100..220，y 100..130
  assert_eq(expected[0].covers, [pv_rect(100.0, 100.0, 120.0, 30.0)])
  // 前面多出 5 个色块（场景里的图元数变了），缓存视图的输入没变，沿用上一帧的录制
  host.update(app, (h, cx) => {
    h.gap = 5
    cx.notify()
  })
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let after = window.platform_view_layouts()
  assert_eq(after.length(), 1)
  assert_eq(after[0].frame, expected[0].frame)
  assert_eq(after[0].covers, [pv_rect(100.0, 100.0, 120.0, 30.0)])
  assert_true(window.take_platform_view_sync() is None)
  assert_eq(window.platform_view_at({ x: 30.0, y: 40.0, }), Some("cached"))
  assert_eq(window.platform_view_at({ x: 150.0, y: 110.0, }), None)
  // 色块反过来变少：同样稳定
  host.update(app, (h, cx) => {
    h.gap = 2
    cx.notify()
  })
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(window.platform_view_layouts()[0].covers, [
    pv_rect(100.0, 100.0, 120.0, 30.0),
  ])
}
