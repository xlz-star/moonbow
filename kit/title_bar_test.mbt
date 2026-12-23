// 标题栏的测试：红绿灯留位、窗口按钮、拖动区域、双击缩放，鼠标和触屏、从右往左。
// 宿主接口 `WindowChrome` 用记录事件的假实现代替。

///|
/// 装上记录事件的假宿主接口，跑 `body`，跑完恢复成原来的。
fn with_fake_chrome(
  log : Array[String],
  body : () -> Unit raise,
  maximized~ : Bool = false,
  fullscreen~ : Bool = false,
) -> Unit raise {
  let chrome = @ui.WindowChrome::global()
  let saved = { ..chrome, }
  chrome.start_move = (_, _) => log.push("move")
  chrome.minimize = (_, _) => log.push("minimize")
  chrome.toggle_maximize = (_, _) => log.push("maximize")
  chrome.double_click = (_, _) => log.push("double")
  chrome.close = (_, _) => log.push("close")
  chrome.is_maximized = _ => maximized
  chrome.is_fullscreen = _ => fullscreen
  defer {
    chrome.traffic_light_inset = saved.traffic_light_inset
    chrome.start_move = saved.start_move
    chrome.minimize = saved.minimize
    chrome.toggle_maximize = saved.toggle_maximize
    chrome.double_click = saved.double_click
    chrome.close = saved.close
    chrome.is_maximized = saved.is_maximized
    chrome.is_fullscreen = saved.is_fullscreen
    chrome.can_minimize = saved.can_minimize
    chrome.can_maximize = saved.can_maximize
  }
  body()
}

///|
fn title_bar_sample(
  platform : @kit.TitleBarPlatform,
  log : Array[String],
) -> @ui.AnyElement {
  @ui.div()
  .w(400.0)
  .child(
    @kit.TitleBar::new()
    .platform(platform)
    .child("标题")
    .control(
      @kit.Button::new("share")
      .label("分享")
      .on_click((_, _) => log.push("share")),
    ),
  )
  .into_any()
}

///|
test "标题栏：macOS 起点边给红绿灯留 80 像素，全屏时只留 12；从右往左时留位仍在物理左边" {
  let log : Array[String] = []
  let cases : Array[(@ui.LayoutDirection, Bool, Float)] = [
    (Ltr, false, 80.0),
    (Ltr, true, 12.0),
    (Rtl, false, 80.0),
  ]
  for mode in cases {
    let (direction, fullscreen, inset) = mode
    with_fake_chrome(log, fullscreen~, () => {
      kit_run(width=400.0, direction~, t => {
        t.mount_element(() => title_bar_sample(MacOS, log))
        let bar = t.one(@testing.by_id("title-bar")).node.bounds
        assert_eq(bar.height, 34.0)
        // 内容离窗口物理左边至少 inset
        let leftmost = ["标题", "分享"].map(text => {
          t.one(@testing.by_text(text)).node.bounds.x
        })
        let min_x : Float = leftmost.fold(init=1000000.0, (a, b) => a.min(b))
        assert_true(min_x >= inset)
        if direction == Ltr {
          assert_true(min_x < inset + 12.0)
        }
        // macOS 的窗口按钮归系统：栏里没有
        t.expect_none(@testing.by_id("close"))
        t.expect_none(@testing.by_id("minimize"))
      })
    })
  }
}

///|
test "标题栏：Windows 在终点边画最小化、最大化、关闭三个 34 像素宽的按钮，点击调用宿主接口" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    let log : Array[String] = []
    with_fake_chrome(log, () => {
      kit_run(input=mode, width=400.0, t => {
        t.mount_element(() => title_bar_sample(Windows, log))
        let minimize = t.one(@testing.by_id("minimize")).node.bounds
        let maximize = t.one(@testing.by_id("maximize")).node.bounds
        let close = t.one(@testing.by_id("close")).node.bounds
        assert_eq(minimize.width, 34.0)
        // 栏高 34，去掉底边框的 1 像素
        assert_eq(close.height, 33.0)
        // 最小化、最大化、关闭从左到右，关闭贴着窗口右边
        assert_true(minimize.x < maximize.x && maximize.x < close.x)
        assert_eq(close.x + close.width, 400.0)
        t.tap(@testing.by_id("minimize"))
        t.tap(@testing.by_id("maximize"))
        t.tap(@testing.by_id("close"))
        assert_eq(log, ["minimize", "maximize", "close"])
      })
    })
  }
}

///|
test "标题栏：窗口已最大化时按钮是“还原”；窗口不支持最小化、最大化时不画；可以整体关掉" {
  let log : Array[String] = []
  with_fake_chrome(log, maximized=true, () => {
    kit_run(width=400.0, t => {
      t.mount_element(() => title_bar_sample(Windows, log))
      t.expect_one(@testing.by_id("restore"))
      t.expect_none(@testing.by_id("maximize"))
    })
    let chrome = @ui.WindowChrome::global()
    chrome.can_minimize = false
    chrome.can_maximize = false
    kit_run(width=400.0, t => {
      t.mount_element(() => title_bar_sample(Windows, log))
      t.expect_none(@testing.by_id("minimize"))
      t.expect_none(@testing.by_id("restore"))
      t.expect_one(@testing.by_id("close"))
    })
    chrome.can_minimize = true
    chrome.can_maximize = true
    kit_run(width=400.0, t => {
      t.mount_element(() => {
        @ui.div()
        .w(400.0)
        .child(
          @kit.TitleBar::new()
          .platform(Windows)
          .window_controls(false)
          .child("标题"),
        )
        .into_any()
      })
      t.expect_none(@testing.by_id("close"))
    })
  })
}

///|
test "标题栏：on_close_window 代替宿主的关闭；Plain 平台没有窗口按钮也不留位" {
  let log : Array[String] = []
  with_fake_chrome(log, () => {
    kit_run(width=400.0, t => {
      t.mount_element(() => {
        @ui.div()
        .w(400.0)
        .child(
          @kit.TitleBar::new()
          .platform(Windows)
          .on_close_window((_, _) => log.push("ask-save"))
          .child("标题"),
        )
        .into_any()
      })
      t.tap(@testing.by_id("close"))
      assert_eq(log, ["ask-save"])
      t.mount_element(() => title_bar_sample(Plain, log))
      t.expect_none(@testing.by_id("close"))
      assert_true(t.one(@testing.by_text("标题")).node.bounds.x < 20.0)
    })
  })
}

///|
test "标题栏：窗口按钮在从右往左时跟着镜像（Windows），Linux 总在物理右边" {
  let log : Array[String] = []
  with_fake_chrome(log, () => {
    kit_run(width=400.0, direction=Rtl, t => {
      t.mount_element(() => title_bar_sample(Windows, log))
      // 终点边在左：关闭贴着窗口左边
      assert_eq(t.one(@testing.by_id("close")).node.bounds.x, 0.0)
      t.mount_element(() => title_bar_sample(Linux, log))
      let close = t.one(@testing.by_id("close")).node.bounds
      assert_eq(close.x + close.width, 400.0)
    })
  })
}

///|
test "标题栏：在空白处按下并移动超过 2 像素开始拖动窗口一次；只按不动、移动不超过 2 像素不拖动" {
  let log : Array[String] = []
  with_fake_chrome(log, () => {
    kit_run(width=400.0, t => {
      t.mount_element(() => title_bar_sample(MacOS, log))
      // 栏的空白处：标题和分享按钮之间靠右的地方
      let y : Float = 17.0
      let still = t.start_gesture({ x: 300.0, y, })
      still.move_to({ x: 301.0, y, })
      still.up()
      assert_eq(log, [])
      // 隔开一会儿，免得两次按下被算成双击
      t.pump(ms=1000.0)
      let drag = t.start_gesture({ x: 300.0, y, })
      drag.move_to({ x: 310.0, y: 20.0, })
      drag.move_to({ x: 330.0, y: 30.0, })
      drag.up()
      assert_eq(log, ["move"])
    })
  })
}

///|
test "标题栏：在 control 加的按钮上按下不拖动窗口，点击它仍然有效；双击空白处调用 double_click" {
  let log : Array[String] = []
  with_fake_chrome(log, () => {
    kit_run(width=400.0, t => {
      t.mount_element(() => title_bar_sample(MacOS, log))
      let share = t.center(@testing.by_id("share"))
      let drag = t.start_gesture(share)
      drag.move_to({ x: share.x + 1.0, y: share.y, })
      drag.up()
      assert_eq(log, ["share"])
      log.clear()
      t.tap(@testing.by_id("share"))
      assert_eq(log, ["share"])
      log.clear()
      t.tap_at({ x: 300.0, y: 17.0, })
      t.tap_at({ x: 300.0, y: 17.0, })
      assert_eq(log, ["double"])
    })
  })
}

///|
test "标题栏：浅色、深色主题下标题文字对比度不低于 4.5；高度 34" {
  let log : Array[String] = []
  with_fake_chrome(log, () => {
    let results = @testing.variants(
      appearance=[Light, Dark],
      direction=[Ltr, Rtl],
      width=400.0,
      setup=kit_setup(),
      t => {
        t.mount_element(() => title_bar_sample(Windows, log))
        t.expect_guideline(@testing.text_contrast())
        t.one(@testing.by_id("title-bar")).node.bounds.height
      },
    )
    assert_eq(results.length(), 4)
    assert_true(results.iter().all(r => r.1 == 34.0))
  })
}
