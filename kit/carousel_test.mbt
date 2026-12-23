// 轮播的测试：翻页判定和循环位置是确定性的单元测试；界面部分走真实输入——按钮、
// 指示点、方向键、鼠标拖动、触屏单指滑动（`on_pan`）、滚轮、自动播放（遵守减少动态效果）。

///|
test "翻页判定：速度够快按速度的方向，否则看拖过的距离有没有超过一页的 1/4" {
  // 向左（负）拖过 80 像素（一页 200 宽，超过 50）：下一页
  assert_eq(@kit.carousel_swipe_step(-80.0, 0.0, 200.0), 1)
  // 向右（正）拖过 80 像素：上一页
  assert_eq(@kit.carousel_swipe_step(80.0, 0.0, 200.0), -1)
  // 拖得不够远：弹回
  assert_eq(@kit.carousel_swipe_step(-40.0, 0.0, 200.0), 0)
  assert_eq(@kit.carousel_swipe_step(50.0, 0.0, 200.0), 0)
  // 速度够快：不管拖了多远，按速度的方向
  assert_eq(@kit.carousel_swipe_step(-5.0, -600.0, 200.0), 1)
  assert_eq(@kit.carousel_swipe_step(5.0, 600.0, 200.0), -1)
  // 速度和位移相反：以速度为准（用户甩了一下回头）
  assert_eq(@kit.carousel_swipe_step(-120.0, 600.0, 200.0), -1)
  // 慢速不算
  assert_eq(@kit.carousel_swipe_step(-10.0, -300.0, 200.0), 0)
  // 视口长度未知时只看速度
  assert_eq(@kit.carousel_swipe_step(-999.0, 0.0, 0.0), 0)
}

///|
test "循环位置：条目取离当前位置最近的一轮，一直往同一个方向滑" {
  // 三条，当前在位置 2（第三条）：第一条画在 3（它的右边，下一轮），不是 0
  assert_eq(@kit.carousel_slot(0, 2.0, 3), 3.0)
  assert_eq(@kit.carousel_slot(1, 2.0, 3), 1.0)
  assert_eq(@kit.carousel_slot(2, 2.0, 3), 2.0)
  // 往回走到位置 -1（第三条的前一轮）：第三条画在 -1，第一条在 0
  assert_eq(@kit.carousel_slot(2, -1.0, 3), -1.0)
  assert_eq(@kit.carousel_slot(0, -1.0, 3), 0.0)
  // 动画中间位置 2.4：第一条最接近 3，第二条最接近 1（离 4 比离 1 远），不会跳
  assert_eq(@kit.carousel_slot(0, 2.4, 3), 3.0)
  assert_eq(@kit.carousel_slot(1, 2.4, 3), 1.0)
  // 过了中点（2.6）：第二条换到 4 的位置
  assert_eq(@kit.carousel_slot(1, 2.6, 3), 4.0)
}

///|
test "序号取模：负数、超过条数的数都绕回来；没有条目时是 0" {
  assert_eq(@kit.carousel_wrap(5, 3), 2)
  assert_eq(@kit.carousel_wrap(-1, 3), 2)
  assert_eq(@kit.carousel_wrap(-4, 3), 2)
  assert_eq(@kit.carousel_wrap(0, 3), 0)
  assert_eq(@kit.carousel_wrap(7, 0), 0)
}

///|
fn carousel_demo(
  log : Array[Int32],
  looping~ : Bool = false,
  vertical~ : Bool = false,
  selected~ : Int32 = 0,
  autoplay? : Double,
) -> @ui.AnyElement {
  let carousel = @kit.Carousel::new("c")
    .items([
      @ui.div().size_full().child("第一页").into_any(),
      @ui.div().size_full().child("第二页").into_any(),
      @ui.div().size_full().child("第三页").into_any(),
    ])
    .looping(looping)
    .selected_index(selected)
    .h(160.0)
    .on_change((index, _, _) => log.push(index))
  if vertical {
    carousel.vertical() |> ignore
  }
  if autoplay is Some(interval) {
    carousel.autoplay(interval) |> ignore
  }
  @ui.div().w(300.0).child(carousel).into_any()
}

///|
/// 视口里看得见的是哪一页：左上角落在视口里的那条。
fn carousel_visible(t : @testing.Tester) -> Int32 raise {
  let viewport = t.one(@testing.by_id("c")).node.bounds
  for i in 0..<3 {
    if t.exists(@testing.by_id("c-item-\{i}")) {
      let b = t.one(@testing.by_id("c-item-\{i}")).node.bounds
      if (b.x - viewport.x).abs() < 1.0 && (b.y - viewport.y).abs() < 1.0 {
        return i.to_int()
      }
    }
  }
  -1
}

///|
test "轮播：点下一页、上一页换页，头尾那一端的按钮禁用，回调参数是新页序号" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log))
    assert_eq(carousel_visible(t), 0)
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 1)
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 2)
    // 最后一页：下一页按钮禁用，点了没反应
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 2)
    t.tap(@testing.by_id("c-prev"))
    assert_eq(carousel_visible(t), 1)
    assert_eq(log, [1, 2, 1])
  })
}

///|
test "轮播：点指示点直接跳到那一页；当前页的点是主色" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log))
    let primary = @kit.Theme::global().colors.primary
    let dot_color = (i : Int32) => {
      let dot = @testing.by_kind(Div).descendant(
        of=@testing.by_id("c-dot-\{i}"),
      )
      t.all(dot).last().map(e => e.node.background)
    }
    assert_eq(dot_color(0), Some(Some(primary)))
    t.tap(@testing.by_id("c-dot-2"))
    assert_eq(carousel_visible(t), 2)
    assert_eq(dot_color(2), Some(Some(primary)))
    assert_true(dot_color(0) != Some(Some(primary)))
    assert_eq(log, [2])
    t.tap(@testing.by_id("c-dot-2"))
    assert_eq(log, [2])
  })
}

///|
test "轮播：方向键、Home、End；从右往左的布局里左右键对调；竖向用上下键" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log))
    t.press("tab right")
    assert_eq(carousel_visible(t), 1)
    t.press("end")
    assert_eq(carousel_visible(t), 2)
    t.press("left")
    assert_eq(carousel_visible(t), 1)
    t.press("home")
    assert_eq(carousel_visible(t), 0)
    // 竖直方向的键对横向轮播没用
    t.press("down")
    assert_eq(carousel_visible(t), 0)
  })
  kit_run(direction=Rtl, t => {
    t.mount_element(() => carousel_demo([]))
    t.press("tab left")
    assert_eq(carousel_visible(t), 1)
    t.press("right")
    assert_eq(carousel_visible(t), 0)
  })
  kit_run(t => {
    t.mount_element(() => carousel_demo([], vertical=true))
    t.press("tab down")
    assert_eq(carousel_visible(t), 1)
    t.press("up")
    assert_eq(carousel_visible(t), 0)
    t.press("right")
    assert_eq(carousel_visible(t), 0)
  })
}

///|
test "轮播：鼠标拖过一页的 1/4 换页，拖得不够弹回，第一页往前拖有阻力不会换" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log))
    // 向左拖 100（页宽 300）：下一页
    t.drag(@testing.by_id("c-item-0"), -100.0, 0.0)
    assert_eq(carousel_visible(t), 1)
    // 向左拖 30：不够，弹回
    t.drag(@testing.by_id("c-item-1"), -30.0, 0.0)
    assert_eq(carousel_visible(t), 1)
    // 向右拖 100：上一页
    t.drag(@testing.by_id("c-item-1"), 100.0, 0.0)
    assert_eq(carousel_visible(t), 0)
    // 第一页再往前拖：停在第一页
    t.drag(@testing.by_id("c-item-0"), 150.0, 0.0)
    assert_eq(carousel_visible(t), 0)
    assert_eq(log, [1, 0])
  })
}

///|
test "轮播：拖动时内容跟着指针走，不循环的两头有橡皮筋阻力" {
  kit_run(t => {
    t.mount_element(() => carousel_demo([]))
    let viewport = t.one(@testing.by_id("c")).node.bounds
    let start = pt(viewport.x + 150.0, viewport.y + 80.0)
    let gesture = t.start_gesture(start)
    gesture.move_by(-60.0, 0.0)
    // 第二页露出来：它的左边在视口里，离视口左边 300 - 60
    let second = t.one(@testing.by_id("c-item-1")).node.bounds
    assert_true((second.x - viewport.x - 240.0).abs() < 1.0)
    gesture.cancel()
    t.pump()
    // 第一页往前拖 100：只跟着走 30%
    let gesture = t.start_gesture(start)
    gesture.move_by(100.0, 0.0)
    let first = t.one(@testing.by_id("c-item-0")).node.bounds
    assert_true((first.x - viewport.x - 30.0).abs() < 1.0)
    gesture.cancel()
  })
}

///|
test "轮播：拖动结束的点击不会落到条目里的按钮上；没拖动的点击照常" {
  kit_run(t => {
    let clicks : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(
        @kit.Carousel::new("c")
        .h(160.0)
        .item(
          @kit.Button::new("go")
          .label("去")
          .on_click((_, _) => clicks.push("go")),
        )
        .item(@ui.div().child("第二页")),
      )
      .into_any()
    })
    t.tap(@testing.by_id("go"))
    assert_eq(clicks, ["go"])
    // 从按钮上开始拖：换页，按钮不触发
    t.drag(@testing.by_id("go"), -150.0, 0.0)
    assert_eq(clicks, ["go"])
    t.expect_one(@testing.by_text("第二页"))
  })
}

///|
test "轮播：触屏单指滑动换页（on_pan），慢拖不够距离弹回" {
  kit_run(input=Touch, t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log))
    let viewport = t.one(@testing.by_id("c")).node.bounds
    let from = pt(viewport.x + 200.0, viewport.y + 80.0)
    let touches = t.start_touches([from])
    touches.move_to(0, pt(from.x - 40.0, from.y))
    touches.move_to(0, pt(from.x - 120.0, from.y))
    touches.advance(300.0)
    touches.up(0)
    t.pump()
    assert_eq(carousel_visible(t), 1)
    // 短距离慢拖：弹回
    let touches = t.start_touches([from])
    touches.move_to(0, pt(from.x + 20.0, from.y))
    touches.advance(400.0)
    touches.move_to(0, pt(from.x + 40.0, from.y))
    touches.advance(400.0)
    touches.up(0)
    t.pump()
    assert_eq(carousel_visible(t), 1)
    assert_eq(log, [1])
  })
}

///|
test "轮播：横向的只接横滑，竖滑留给页面；竖向的相反" {
  for vertical in [false, true] {
    kit_run(input=Touch, t => {
      let log : Array[Int32] = []
      t.mount_element(() => carousel_demo(log, vertical~))
      let b = t.one(@testing.by_id("c")).node.bounds
      let from = pt(b.x + b.width / 2.0, b.y + b.height / 2.0)
      let swipe = (dx : Float, dy : Float) => {
        let touches = t.start_touches([from])
        touches.move_to(0, pt(from.x + dx / 2.0, from.y + dy / 2.0))
        touches.move_to(0, pt(from.x + dx, from.y + dy))
        let claimed = touches.claimed()
        touches.up(0)
        t.pump()
        claimed
      }
      assert_eq(swipe(-100.0, -8.0), !vertical)
      assert_eq(swipe(-8.0, -70.0), vertical)
      assert_eq(log, [1])
    })
  }
}

///|
test "轮播：循环时最后一页的下一页是第一页，第一页的上一页是最后一页，一直往同一个方向滑" {
  kit_run(t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log, looping=true, selected=2))
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 0)
    t.tap(@testing.by_id("c-prev"))
    assert_eq(carousel_visible(t), 2)
    assert_eq(log, [0, 2])
    // 循环时两端的按钮都能点
    t.press("tab home left")
    assert_eq(carousel_visible(t), 2)
  })
}

///|
test "轮播：循环时点指示点走最近的方向" {
  kit_run(motion=true, t => {
    t.mount_element(() => carousel_demo([], looping=true, selected=0))
    // 从第 0 页点第 2 页：最近的方向是往前一页（0 -> 2 == -1），内容往右滑出
    t.tap(@testing.by_id("c-dot-2"))
    t.pump(ms=100.0)
    let viewport = t.one(@testing.by_id("c")).node.bounds
    let two = t.one(@testing.by_id("c-item-2")).node.bounds
    // 滑动中途：第 2 页还在视口左侧（负偏移），正在往右进来
    assert_true(two.x < viewport.x)
    t.pump_and_settle()
    assert_eq(carousel_visible(t), 2)
  })
}

///|
test "轮播：外面给的页序号变了就换过去；没变时保留用户换的页" {
  kit_run(t => {
    let external = Ref(0)
    t.mount_element(() => carousel_demo([], selected=external.val))
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 1)
    t.pump()
    assert_eq(carousel_visible(t), 1)
    external.val = 2
    t.redraw()
    assert_eq(carousel_visible(t), 2)
  })
}

///|
test "轮播：滚轮横向滑动一格换一页，350 毫秒内的连续滚动只算一次" {
  kit_run(motion=true, t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log))
    let center = t.center(@testing.by_id("c"))
    // 内容往起点方向走（dx 为正）换到下一页
    t.scroll_at(center, dx=40.0)
    t.scroll_at(center, dx=40.0)
    assert_eq(log, [1])
    t.pump(ms=400.0)
    t.scroll_at(center, dx=-40.0)
    assert_eq(log, [1, 0])
    t.pump_and_settle()
  })
}

///|
test "轮播：自动播放每隔一段时间翻一页，鼠标停在上面暂停，离开后继续；播到最后回到第一页" {
  kit_run(motion=true, t => {
    t.allow_pending()
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log, autoplay=1000.0))
    t.pump(ms=900.0)
    assert_eq(log, [])
    t.pump(ms=200.0)
    assert_eq(log, [1])
    t.pump(ms=300.0)
    // 鼠标停在轮播上：暂停
    t.hover(@testing.by_id("c-item-1"))
    t.pump(ms=3000.0)
    assert_eq(log, [1])
    t.hover_at({ x: 290.0, y: 190.0, })
    t.pump(ms=1100.0)
    assert_eq(log, [1, 2])
    // 最后一页后回到第一页
    t.pump(ms=1100.0)
    assert_eq(log, [1, 2, 0])
  })
}

///|
test "轮播：系统开了减少动态效果时不自动播放，换页也没有滑动动画" {
  kit_run(motion=false, t => {
    let log : Array[Int32] = []
    t.mount_element(() => carousel_demo(log, autoplay=500.0))
    t.pump(ms=5000.0)
    assert_eq(log, [])
    // 换页立刻到位：下一页按钮一点，第二页就在视口原点
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 1)
  })
}

///|
test "轮播：键盘焦点在轮播里时暂停自动播放，手动换页后重新计时" {
  kit_run(motion=true, t => {
    t.allow_pending()
    let log : Array[Int32] = []
    t.mount_element(() => {
      @kit.v_flex()
      .child(carousel_demo(log, looping=true, autoplay=1000.0))
      .child(@kit.Button::new("outside").label("别处"))
      .into_any()
    })
    t.press("tab")
    t.pump(ms=3500.0)
    assert_eq(log, [])
    // 焦点离开后恢复
    t.tap(@testing.by_id("outside"))
    t.pump(ms=1100.0)
    assert_true(log.length() >= 1)
  })
}

///|
test "轮播：只有一页时没有按钮和指示点，也不能拖动" {
  kit_run(t => {
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(@kit.Carousel::new("c").h(100.0).item(@ui.div().child("唯一")))
      .into_any()
    })
    t.expect_none(@testing.by_id("c-next"))
    t.expect_none(@testing.by_id("c-dot-0"))
    t.drag(@testing.by_id("c-item-0"), -150.0, 0.0)
    t.expect_one(@testing.by_text("唯一"))
  })
}

///|
test "轮播：竖向时按钮在上下，指示点竖排，换页沿竖直方向" {
  kit_run(t => {
    t.mount_element(() => carousel_demo([], vertical=true))
    let viewport = t.one(@testing.by_id("c")).node.bounds
    let prev = t.one(@testing.by_id("c-prev")).node.bounds
    let next = t.one(@testing.by_id("c-next")).node.bounds
    assert_true(prev.y < next.y)
    assert_true(prev.y < viewport.y + 50.0 && next.y > viewport.y + 100.0)
    let d0 = t.one(@testing.by_id("c-dot-0")).node.bounds
    let d1 = t.one(@testing.by_id("c-dot-1")).node.bounds
    assert_eq(d0.x, d1.x)
    assert_true(d1.y > d0.y)
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 1)
    t.drag(@testing.by_id("c-item-1"), 0.0, 100.0)
    assert_eq(carousel_visible(t), 0)
  })
}

///|
test "轮播：从右往左的布局里第一页在起点边，下一页按钮在左边，往左拖是上一页" {
  kit_run(direction=Rtl, t => {
    t.mount_element(() => carousel_demo([]))
    let prev = t.one(@testing.by_id("c-prev")).node.bounds
    let next = t.one(@testing.by_id("c-next")).node.bounds
    assert_true(prev.x > next.x)
    t.tap(@testing.by_id("c-next"))
    assert_eq(carousel_visible(t), 1)
    // 从右往左的布局里，内容往右拖（正向）是下一页
    t.drag(@testing.by_id("c-item-1"), -100.0, 0.0)
    assert_eq(carousel_visible(t), 0)
  })
}
