///|
test "双页转场只构建栈顶，取消不走守卫，提交等最后一帧才释放" {
  kit_run(motion=true, t => {
    let window = t.window()
    let nav = @kit.Navigation::new("stack")
    let stack = [1]
    let builds = []
    let events = []
    let released = []
    let guard_calls = Ref(0)
    let allowed = Ref(false)
    t.mount_element(() => {
      nav
      .render(
        window,
        stack,
        route => {
          builds.push(route)
          @ui.div()
          .size_full()
          .id("row")
          .bg(@scene.rgb(if route == 1 { 0x114466U } else { 0x885533U }))
          .on_click((_, _, _) => events.push(route))
          .on_scroll_wheel((_, _, _) => events.push(route))
          .into_any()
        },
        (_, _) => {
          guard_calls.val += 1
          if allowed.val {
            stack.pop() |> ignore
          }
          allowed.val
        },
        on_released=route => released.push(route),
      )
      .into_any()
    })
    assert_false(window.dispatch_back(Invoked))
    stack.push(2)
    t.redraw()
    t.pump(ms=60)
    let push = window.scene().quads()
    assert_true(push[0].transform.tx < 0 && push[2].transform.tx > 0)
    assert_eq(builds, [1, 2])
    t.tap_at(pt(5, 30))
    t.scroll_at(pt(10, 30), dy=20)
    assert_eq(events, [])
    t.pump_and_settle()
    t.tap_at(pt(20, 30))
    assert_eq(events, [2])
    builds.clear()
    assert_true(window.dispatch_back(Started(right=false, progress=0)))
    assert_true(window.dispatch_back(Progress(0.5)))
    t.pump()
    let preview = window.scene().quads()
    assert_eq(preview[0].transform.tx, -50.0F)
    assert_eq(preview[2].transform.tx, 150.0F)
    assert_eq(builds, [])
    assert_true(window.dispatch_back(Cancelled))
    t.pump_and_settle()
    assert_eq(guard_calls.val, 0)
    assert_true(window.dispatch_back(Started(right=true, progress=0.75)))
    t.pump()
    assert_eq(window.scene().quads()[2].transform.tx, -225.0F)
    assert_true(window.dispatch_back(Released(0.75, -2)))
    t.pump_and_settle()
    assert_eq(guard_calls.val, 0)
    assert_true(window.dispatch_back(Started(right=false, progress=0.1)))
    assert_true(window.dispatch_back(Released(0.1, 2)))
    t.pump_and_settle()
    assert_eq(guard_calls.val, 1)
    assert_eq(stack, [1, 2])
    assert_eq(released, [])
    allowed.val = true
    builds.clear()
    assert_true(window.dispatch_back(Started(right=false, progress=0.25)))
    assert_true(window.dispatch_back(Invoked))
    assert_true(window.dispatch_back(Invoked))
    t.pump()
    assert_eq(window.scene().quads()[2].transform.tx, 75.0F)
    t.pump(ms=70)
    assert_eq(stack, [1])
    assert_eq(guard_calls.val, 2)
    assert_eq(released, [])
    assert_eq(builds, [])
    t.pump_and_settle()
    assert_eq(released, [2])
    assert_eq(builds, [1])
    assert_false(window.handles_back())
  })
}

///|
test "全屏面板限定下拉范围，失焦取消，低速按位置关闭，减少动态效果直接释放" {
  kit_run(motion=true, t => {
    let stack = [1]
    let nav = @kit.Navigation::new("sheet")
    let window = t.window()
    let released = []
    let attempts = Ref(0)
    let block = Ref(false)
    t.mount_element(() => {
      nav
      .render(
        window,
        stack,
        _ => @ui.div().size_full().bg(@scene.rgb(0xAAAAAAU)).into_any(),
        (_, _) => {
          attempts.val += 1
          if block.val {
            return false
          }
          stack.pop() |> ignore
          true
        },
        sheet=route => route == 2,
        sheet_handle_height=90,
        interactive=!block.val,
        handle_back=block.val || stack.length() > 1,
        on_released=r => released.push(r),
      )
      .into_any()
    })
    stack.push(2)
    t.redraw()
    t.pump_and_settle()
    assert_false(window.dispatch_vertical_pan(Begin(pt(70, 95), 20)))
    assert_false(window.dispatch_vertical_pan(Begin(pt(70, 80), -20)))
    assert_true(window.dispatch_vertical_pan(Begin(pt(70, 80), 20)))
    assert_true(window.dispatch_vertical_pan(Move(105)))
    t.pump()
    let quads = window.scene().quads()
    assert_eq(quads[0].transform.ty, 0.0F)
    assert_true((quads[2].transform.ty - 105).abs() < 0.001)
    window.set_active(false)
    window.set_active(true)
    t.pump_and_settle()
    assert_eq(attempts.val, 0)
    assert_true(window.dispatch_vertical_pan(Begin(pt(70, 80), 15)))
    assert_true(window.dispatch_vertical_pan(End(120, 0)))
    t.pump()
    assert_eq(attempts.val, 1)
    assert_eq(released, [])
    t.app().set_reduce_motion(true)
    t.redraw()
    assert_eq(released, [2])
    block.val = true
    t.redraw()
    assert_false(window.dispatch_back(Started(right=false, progress=0)))
    assert_true(window.dispatch_back(Invoked))
    t.pump_and_settle()
    assert_eq(attempts.val, 2)
    assert_eq(stack, [1])
  })
}

///|
test "从多层栈恢复时不虚构页面，替换和多级出栈不会重复释放" {
  kit_run(t => {
    let nav = @kit.Navigation::new("routes")
    let routes = [1, 2, 3]
    let built = []
    let removed = []
    let w = t.window()
    t.mount_element(() => {
      nav
      .render(
        w,
        routes,
        r => {
          built.push(r)
          @ui.div().size_full().into_any()
        },
        (_, _) => {
          routes.pop() |> ignore
          true
        },
        on_released=r => removed.push(r),
      )
      .into_any()
    })
    assert_eq(built, [3])
    assert_false(w.dispatch_back(Started(right=false, progress=0)))
    routes[2] = 4
    t.redraw()
    assert_eq(removed, [3])
    routes.pop() |> ignore
    routes.pop() |> ignore
    t.redraw()
    t.pump_and_settle()
    assert_eq(removed, [3, 4, 2])
    assert_false(built.contains(2))
  })
}

///|
test "输入框编辑期间不抢手势，关闭后底页不注册输入法和按键" {
  kit_run(motion=true, t => {
    let input = t.app().new_entity(cx => @ui.TextInput::new(cx))
    let focus = t.read(input).focus_handle()
    let nav = @kit.Navigation::new("form")
    let routes = [1]
    let w = t.window()
    t.mount_element(() => {
      nav
      .render(
        w,
        routes,
        route => {
          if route == 2 {
            @ui.view(input)
          } else {
            @ui.div().size_full().into_any()
          }
        },
        (_, _) => false,
      )
      .into_any()
    })
    routes.push(2)
    focus.focus(w)
    t.redraw()
    assert_true(focus.is_focused(w))
    assert_false(w.is_focus_rendered(focus.id()))
    assert_false(w.accepts_text_input())
    t.pump_and_settle()
    assert_true(w.accepts_text_input())
    assert_false(w.dispatch_back(Started(right=false, progress=0.1)))
    routes.push(3)
    t.redraw()
    t.pump(ms=60)
    assert_false(w.accepts_text_input())
    assert_false(w.is_focus_rendered(focus.id()))
    assert_false(focus.is_focused(w))
    t.pump_and_settle()
  })
}

///|
test "连续跳转跳过未绘制的旧页，推入中返回从当前进度反向退出" {
  kit_run(motion=true, direction=Rtl, t => {
    let w = t.window()
    let nav = @kit.Navigation::new("deep")
    let routes = [1]
    let painted = []
    let released = []
    let skip = Ref(false)
    t.mount_element(() => {
      let root = nav.render(
        w,
        routes,
        r => {
          painted.push(r)
          @ui.div().size_full().bg(@scene.rgb(0xAAEEFFU)).into_any()
        },
        (_, _) => {
          routes.pop() |> ignore
          true
        },
        on_released=r => released.push(r),
      )
      if skip.val {
        @ui.div().into_any()
      } else {
        root.into_any()
      }
    })
    skip.val = true
    routes.push(2)
    t.redraw()
    skip.val = false
    painted.clear()
    routes.push(3)
    t.redraw()
    assert_eq(painted, [3])
    assert_false(w.dispatch_back(Started(right=true, progress=0.4)))
    assert_true(w.dispatch_back(Invoked))
    t.pump_and_settle()
    assert_eq(released, [3])
    assert_eq(painted.last(), Some(2))
    routes.push(4)
    t.redraw()
    t.pump(ms=70)
    let x = w.scene().quads()[2].transform.tx
    assert_true(x < 0 && x > -300)
    assert_true(w.dispatch_back(Invoked))
    t.pump()
    assert_eq(w.scene().quads()[2].transform.tx, x)
    assert_eq(released, [3])
    t.pump_and_settle()
    assert_eq(released, [3, 4])
    assert_eq(routes, [1, 2])
  })
}

///|
test "底部面板手柄独占拖动，回弹可打断，拒绝关闭后复位，接收关闭只调用一次" {
  kit_run(motion=true, t => {
    let w = t.window()
    let open = Ref(true)
    let allow = Ref(false)
    let calls = Ref(0)
    let clicks = Ref(0)
    let scrolls = []
    t.mount_element(() => {
      let sheet = @kit.Sheet::new(w, "panel", open.val)
      let root = @ui.div().size_full()
      if sheet.visible {
        let card = @ui.div()
          .id("body")
          .w(200)
          .h(100)
          .bg(@scene.rgb(0xEEEFF0U))
          .on_click((_, _, _) => clicks.val += 1)
          .on_scroll_wheel((e, _, _) => scrolls.push(e.delta_y))
        root
        .child(
          sheet.render(
            card,
            (_, _) => {
              calls.val += 1
              if allow.val {
                open.val = false
              }
            },
            draggable=true,
            handle_height=30,
          ),
        )
        .into_any()
      } else {
        root.into_any()
      }
    })
    t.pump_and_settle()
    let y = () => w.scene().quads().last().unwrap().transform.ty
    assert_false(w.dispatch_vertical_pan(Begin(pt(90, 155), 10)))
    assert_false(w.dispatch_vertical_pan(Begin(pt(30, 110), 10)))
    t.scroll_at(pt(90, 155), dy=20)
    assert_eq(scrolls, [-20.0F])
    let press = t.start_gesture(pt(90, 110))
    defer press.cancel()
    press.move_by(0, 30)
    assert_eq(y(), 30.0F)
    press.up()
    t.pump(ms=40)
    let bounce = y()
    assert_true(bounce > 0 && bounce < 30)
    assert_true(w.dispatch_vertical_pan(Begin(pt(90, 110 + bounce), 8)))
    t.pump()
    assert_true((y() - bounce - 8).abs() < 0.001)
    assert_true(w.dispatch_vertical_pan(Cancel))
    t.pump_and_settle()
    assert_eq((clicks.val, calls.val, y()), (0, 0, 0.0F))
    assert_true(w.dispatch_vertical_pan(Begin(pt(90, 110), 12)))
    assert_true(w.dispatch_vertical_pan(End(60, -700)))
    t.pump_and_settle()
    assert_eq(calls.val, 0)
    assert_true(w.dispatch_vertical_pan(Begin(pt(90, 110), 12)))
    assert_true(w.dispatch_vertical_pan(End(60, 0)))
    t.pump_and_settle()
    assert_eq((calls.val, y()), (1, 0.0F))
    allow.val = true
    assert_true(w.dispatch_vertical_pan(Begin(pt(90, 110), 8)))
    assert_true(w.dispatch_vertical_pan(End(12, 800)))
    assert_true(w.dispatch_back(Invoked))
    t.pump(ms=40)
    assert_eq(calls.val, 2)
    assert_true(w.handles_back())
    t.pump_and_settle()
    assert_false(w.handles_back())
    assert_true(w.scene().quads().is_empty())
    open.val = true
    t.redraw()
    t.pump(ms=80)
    let during = y()
    assert_true(w.dispatch_back(Invoked))
    t.pump()
    assert_eq(y(), during)
    open.val = true
    t.redraw()
    t.pump_and_settle()
    assert_eq(y(), 0.0F)
    t.app().set_reduce_motion(true)
    t.redraw()
    assert_true(w.dispatch_vertical_pan(Begin(pt(90, 110), 25)))
    t.pump()
    assert_eq(y(), 0.0F)
    assert_true(w.dispatch_vertical_pan(End(60, 0)))
    t.pump_and_settle()
    assert_false(w.handles_back())
  })
}

///|
test "页面快照在缩放屏幕随窗口改尺寸，重复回放不累积位移，也不带回原页面的事件" {
  @testing.run(width=300, height=200, scale=2, t => {
    let w = t.window()
    let snapshot = @kit.PageSnapshot::new()
    let show = Ref(true)
    let clicked = Ref(0)
    t.mount_element(() => {
      if show.val {
        snapshot.capture(
          @ui.div()
          .id("page")
          .size_full()
          .bg(@scene.rgb(0x0055AAU))
          .on_click((_, _, _) => clicked.val += 1),
        )
      } else {
        snapshot.replay(x=0.25, y=0.5)
      }
    })
    t.tap_at(pt(200, 150))
    assert_eq(clicked.val, 1)
    show.val = false
    t.resize(450, 300)
    t.redraw()
    let quad = w.scene().quads()[0]
    assert_eq(quad.transform.apply(0, 0), (225.0F, 300.0F))
    assert_eq(quad.transform.apply(600, 400), (1125.0F, 900.0F))
    assert_eq(quad.clip.bounds.width, 900.0F)
    t.tap_at(pt(220, 210))
    assert_eq(clicked.val, 1)
  })
}

///|
test "默认返回有中间帧，短余程甩动不瞬移，反向进度带入取消速度" {
  kit_run(motion=true, t => {
    let w = t.window()
    let nav = @kit.Navigation::new("motion")
    let pages = [1]
    let released = []
    let duration = Ref(480.0)
    t.mount_element(() => {
      nav
      .render(
        w,
        pages,
        _ => @ui.div().size_full().bg(@scene.rgb(0x445577U)).into_any(),
        (_, _) => {
          pages.pop() |> ignore
          true
        },
        duration=duration.val,
        on_released=r => released.push(r),
      )
      .into_any()
    })
    let x = () => w.scene().quads()[2].transform.tx
    pages.push(2)
    t.redraw()
    t.pump_and_settle()
    assert_true(w.dispatch_back(Invoked))
    t.pump()
    t.pump(ms=200)
    assert_true(x() > 150 && x() < 270)
    t.pump(ms=180)
    assert_eq(released, [])
    t.pump(ms=140)
    assert_eq(released, [2])
    pages.push(3)
    t.redraw()
    t.pump_and_settle()
    assert_true(w.dispatch_back(Started(right=false, progress=0.4)))
    t.pump(ms=20)
    assert_true(w.dispatch_back(Progress(0.5)))
    t.pump()
    assert_eq(x(), 150.0F)
    assert_true(w.dispatch_back(Cancelled))
    t.pump(ms=10)
    assert_true(x() > 150 && x() < 160)
    t.pump_and_settle()
    assert_true(w.dispatch_back(Started(right=false, progress=0.94)))
    assert_true(w.dispatch_back(Released(0.94, 24)))
    t.pump()
    t.pump(ms=80)
    assert_true(x() > 282 && x() < 299)
    assert_eq(released, [2])
    t.pump_and_settle()
    assert_eq(released, [2, 3])
    duration.val = 0
    pages.push(4)
    t.redraw()
    assert_true(w.dispatch_back(Invoked))
    t.pump()
    assert_eq(released, [2, 3, 4])
  })
}

///|
test "自定义弹簧的面板保留到拖动收尾，完全打开后上拉仍有阻力" {
  kit_run(motion=true, t => {
    let w = t.window()
    let open = Ref(true)
    let spring = @ui.Spring::new(600).with_damping(0.95).config()
    t.mount_element(() => {
      let panel = @kit.Sheet::new(w, "pull", open.val, spring~)
      let root = @ui.div().size_full()
      if panel.visible {
        root.child(
          panel.render(
            @ui.div().w_full().h(100).bg(@scene.rgb(0xABCDEFU)),
            (_, _) => open.val = false,
            draggable=true,
          ),
        )
        |> ignore
      }
      root.into_any()
    })
    t.pump_and_settle()
    let y = () => w.scene().quads().last().unwrap().transform.ty
    assert_true(w.dispatch_vertical_pan(Begin(pt(30, 110), -30)))
    t.pump()
    assert_true(y() < 0 && y() > -15)
    assert_true(w.dispatch_vertical_pan(Cancel))
    t.pump_and_settle()
    assert_eq(y(), 0.0F)
    assert_true(w.dispatch_vertical_pan(Begin(pt(30, 110), 10)))
    assert_true(w.dispatch_vertical_pan(End(65, 0)))
    t.pump()
    t.pump(ms=270)
    assert_true(y() > 85 && y() < 99)
    t.pump_and_settle()
    assert_false(w.handles_back())
  })
}

///|
test "被覆盖的页面里的图片淘汰之后，返回时快照照样画得出来" {
  kit_run(motion=true, t => {
    let window = t.window()
    let nav = @kit.Navigation::new("stack")
    let stack = [1]
    let picture : @ui.ImageSource = Rgba(
      key="picture",
      width=8,
      height=8,
      pixels=Bytes::make(8 * 8 * 4, b'\xFF'),
    )
    let live = () => {
      let images = window.scene().images()
      images.length() == 1 && window.atlas().image(images[0].image) is Some(_)
    }
    t.app().set_image_cache_limit(0)
    t.mount_element(() => {
      nav
      .render(
        window,
        stack,
        route => {
          let page = @ui.div().size_full()
          if route == 1 {
            page.child(@ui.img(picture).size(40.0)) |> ignore
          }
          page.into_any()
        },
        (_, _) => {
          stack.pop() |> ignore
          true
        },
      )
      .into_any()
    })
    assert_true(live())
    stack.push(2)
    t.redraw()
    t.pump(ms=60)
    assert_true(live())
    t.pump_and_settle()
    assert_eq(window.scene().images().length(), 0)
    assert_eq(window.atlas().image_ids().length(), 0)
    assert_true(window.dispatch_back(Started(right=false, progress=0)))
    assert_true(window.dispatch_back(Progress(0.5)))
    t.pump()
    assert_true(live())
    assert_true(window.dispatch_back(Invoked))
    t.pump_and_settle()
    assert_true(live())
  })
}

///|
/// 颜色为 `color` 的矩形：变换后的范围，和它的裁剪。
fn placed_quads(
  t : @testing.Tester,
  color : @scene.Rgba,
) -> Array[(@scene.Bounds, @scene.Bounds)] {
  t
  .window()
  .scene()
  .quads()
  .iter()
  .filter(quad => quad.background == Solid(color))
  .map(quad => (quad.transform.map_bounds(quad.bounds), quad.clip.bounds))
  .collect()
}

///|
test "共享元素跟着转场和侧滑返回在两页之间移动，两页的内容叠在同一处，取消后回到原位" {
  kit_run(motion=true, t => {
    let window = t.window()
    let nav = @kit.Navigation::new("shared")
    let stack = [1]
    let thumb = @scene.rgb(0x114466U)
    let banner = @scene.rgb(0x885533U)
    t.mount_element(() => {
      nav
      .render(
        window,
        stack,
        route => {
          let page = @ui.div().size_full()
          if route == 1 {
            page
            .pt(100)
            .child(
              @ui.shared_element(
                "cover",
                @ui.div().size(40).bg(thumb),
                radius=8,
              ),
            )
            .into_any()
          } else {
            page
            .child(
              @ui.shared_element("cover", @ui.div().w_full().h(100).bg(banner)),
            )
            .into_any()
          }
        },
        (_, _) => {
          stack.pop() |> ignore
          true
        },
      )
      .into_any()
    })
    assert_eq(placed_quads(t, thumb).length(), 1)
    stack.push(2)
    t.redraw()
    t.pump(ms=60)
    // 原地的都藏起来了，只剩飞行中的，裁到当时的同一个范围
    guard placed_quads(t, banner) is [(_, clip)] &&
      placed_quads(t, thumb) is [(_, below_clip)] else {
      fail("两页各应当只画一个")
    }
    assert_eq(clip, below_clip)
    assert_true(clip.x == 0 && clip.width > 40 && clip.width < 300)
    assert_true(clip.y > 0 && clip.y < 100)
    t.pump_and_settle()
    // 停下之后不再单独飞
    assert_eq(placed_quads(t, thumb), [])
    assert_eq(placed_quads(t, banner).map(p => p.0), [
      @scene.Bounds::new(0, 0, 300, 100),
    ])
    // 侧滑到一半：正好在两个位置的正中间
    assert_true(window.dispatch_back(Started(right=false, progress=0)))
    assert_true(window.dispatch_back(Progress(0.5)))
    t.pump()
    guard placed_quads(t, banner) is [(shown, clip)] &&
      placed_quads(t, thumb) is [(below, below_clip)] else {
      fail("两页各应当只画一个")
    }
    assert_eq(clip, @scene.Bounds::new(0, 50, 170, 70))
    assert_eq(below_clip, clip)
    // 各自等比盖满，不变形
    assert_eq(shown, @scene.Bounds::new(-20, 50, 210, 70))
    assert_eq(below, @scene.Bounds::new(0, 0, 170, 170))
    assert_true(window.dispatch_back(Cancelled))
    t.pump_and_settle()
    assert_eq(placed_quads(t, banner).map(p => p.0), [
      @scene.Bounds::new(0, 0, 300, 100),
    ])
    // 返回：回到列表里的样子
    assert_true(window.dispatch_back(Invoked))
    t.pump_and_settle()
    assert_eq(placed_quads(t, banner), [])
    assert_eq(placed_quads(t, thumb).map(p => p.0), [
      @scene.Bounds::new(0, 100, 40, 40),
    ])
  })
}
