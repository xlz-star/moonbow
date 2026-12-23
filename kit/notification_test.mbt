// 通知的行为测试：推送、自动消失、鼠标停在上面暂停计时（含鼠标直接离开窗口）、关闭按钮和操作按钮、
// 同编号更新、位置（含从右往左）、进出场动画、读屏公告和角色、键盘 Esc、触屏滑动关闭。
// 上游的测试（`notification.rs`）大多是它的 `NotificationList` 生命周期时钟，这里按同样的
// 行为（5 秒自动消失、同编号替换、带操作按钮不自动消失、关闭按钮）重写。

///|
fn notif_mount(t : @testing.Tester) -> @ui.Entity[@kit.NotificationCenter] {
  let center = t.app().new_entity(@kit.NotificationCenter::new)
  t.mount_element(() => @ui.div().size_full().child(@ui.view(center)).into_any())
  center
}

///|
fn notif_push(
  t : @testing.Tester,
  center : @ui.Entity[@kit.NotificationCenter],
  notification : @kit.Notification,
) -> String {
  let id : Ref[String] = Ref("")
  center.update(t.app(), (c, cx) => {
    id.val = c.push(notification, t.window(), cx)
  })
  t.redraw()
  id.val
}

///|
fn notif_card(id : String) -> @testing.Finder {
  @testing.by_id("notification-\{id}")
}

// ---- 基本 ----

///|
test "推送：显示标题和正文，返回编号，数量和编号可查；不同的推送是不同的卡片" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(
      t,
      center,
      @kit.Notification::info("Saved").title("Document"),
    )
    let b = notif_push(t, center, @kit.Notification::error("Disk full"))
    assert_true(a != b)
    t.expect_one(notif_card(a))
    t.expect_one(notif_card(b))
    t.expect_one(@testing.by_text("Document"))
    t.expect_one(@testing.by_text("Saved"))
    t.expect_one(@testing.by_text("Disk full"))
    assert_eq(center.read(t.app()).count(), 2)
    assert_eq(center.read(t.app()).ids(), [a, b])
    t.allow_pending()
  })
}

///|
test "自动消失：默认 5 秒，没到点还在，到点就关；自己指定时长" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(t, center, @kit.Notification::info("default"))
    let b = notif_push(
      t,
      center,
      @kit.Notification::info("short").duration(1000.0),
    )
    t.pump(ms=900.0)
    t.expect_one(notif_card(a))
    t.expect_one(notif_card(b))
    t.pump(ms=200.0)
    t.expect_none(notif_card(b))
    t.expect_one(notif_card(a))
    t.pump(ms=4000.0)
    t.expect_none(notif_card(a))
    assert_eq(center.read(t.app()).count(), 0)
  })
}

///|
test "不自动消失：autohide(false) 和带操作按钮的通知一直在" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(
      t,
      center,
      @kit.Notification::info("sticky").autohide(false),
    )
    let b = notif_push(
      t,
      center,
      @kit.Notification::warning("with action").action("Undo", (_, _) => ()),
    )
    t.pump(ms=60000.0)
    t.expect_one(notif_card(a))
    t.expect_one(notif_card(b))
  })
}

// ---- 悬停暂停 ----

///|
test "鼠标停在通知上暂停计时，移开后按剩下的时间继续" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let id = notif_push(t, center, @kit.Notification::info("hello"))
    t.pump(ms=2000.0)
    t.hover(notif_card(id))
    // 悬停期间不管过多久都不消失
    t.pump(ms=20000.0)
    t.expect_one(notif_card(id))
    // 移开：剩 3 秒
    t.hover_at({ x: 5.0, y: 290.0, })
    t.pump(ms=2900.0)
    t.expect_one(notif_card(id))
    t.pump(ms=200.0)
    t.expect_none(notif_card(id))
  })
}

///|
test "鼠标直接离开窗口也算移开，计时继续" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let id = notif_push(t, center, @kit.Notification::info("hello"))
    t.hover(notif_card(id))
    t.pump(ms=10000.0)
    t.expect_one(notif_card(id))
    t.mouse_exit()
    t.pump(ms=5100.0)
    t.expect_none(notif_card(id))
  })
}

///|
test "暂停期间新推送到同一个位置的通知也不计时，移开后一起走" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(t, center, @kit.Notification::info("a"))
    t.hover(notif_card(a))
    let b = notif_push(t, center, @kit.Notification::info("b"))
    t.pump(ms=10000.0)
    t.expect_one(notif_card(b))
    t.hover_at({ x: 5.0, y: 290.0, })
    t.pump(ms=5100.0)
    t.expect_none(notif_card(a))
    t.expect_none(notif_card(b))
  })
}

// ---- 关闭 ----

///|
test "关闭按钮：点一下关掉并只调用一次 on_close" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let closed = Ref(0)
    let id = notif_push(
      t,
      center,
      @kit.Notification::info("x").on_close((_, _) => closed.val += 1),
    )
    t.tap(@testing.by_id("notification-\{id}-close"))
    t.expect_none(notif_card(id))
    assert_eq(closed.val, 1)
    // 已经关了，再调用 dismiss 什么也不做
    center.update(t.app(), (c, cx) => c.dismiss(id, t.window(), cx))
    assert_eq(closed.val, 1)
  })
}

///|
test "closable(false)：没有关闭按钮" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let id = notif_push(t, center, @kit.Notification::info("x").closable(false))
    t.expect_none(@testing.by_id("notification-\{id}-close"))
    t.allow_pending()
  })
}

///|
test "操作按钮：先调用操作再关闭；点卡片本身调用 on_click 再关闭" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let log = []
    let a = notif_push(
      t,
      center,
      @kit.Notification::info("with action").action("Undo", (_, _) => {
        log.push("undo")
      }),
    )
    t.tap(@testing.by_id("notification-\{a}-action-0"))
    assert_eq(log, ["undo"])
    t.expect_none(notif_card(a))
    let b = notif_push(
      t,
      center,
      @kit.Notification::info("clickable").on_click((_, _) => {
        log.push("clicked")
      }),
    )
    t.tap(@testing.by_text("clickable"))
    assert_eq(log, ["undo", "clicked"])
    t.expect_none(notif_card(b))
  })
}

///|
test "clear：全部关闭" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    notif_push(t, center, @kit.Notification::info("a")) |> ignore
    notif_push(t, center, @kit.Notification::info("b")) |> ignore
    center.update(t.app(), (c, cx) => c.clear(t.window(), cx))
    t.redraw()
    assert_eq(center.read(t.app()).count(), 0)
  })
}

// ---- 同编号 ----

///|
test "同一个编号再推送是更新：只有一张卡片，内容替换，计时重来" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    notif_push(t, center, @kit.Notification::info("first").id("job")) |> ignore
    t.pump(ms=4000.0)
    notif_push(t, center, @kit.Notification::success("second").id("job"))
    |> ignore
    assert_eq(center.read(t.app()).count(), 1)
    t.expect_none(@testing.by_text("first"))
    t.expect_one(@testing.by_text("second"))
    // 原来的计时本来 1 秒后到点，更新后重新数 5 秒
    t.pump(ms=3000.0)
    t.expect_one(notif_card("job"))
    t.pump(ms=2100.0)
    t.expect_none(notif_card("job"))
  })
}

// ---- 位置 ----

///|
test "位置：默认右上角，BottomLeft 在左下角；同一位置的叠成一列、新的在靠近锚点的一端" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(t, center, @kit.Notification::info("a").autohide(false))
    let b = notif_push(
      t,
      center,
      @kit.Notification::info("b").autohide(false).placement(BottomLeft),
    )
    let top = t.one(notif_card(a)).node.bounds
    let bottom = t.one(notif_card(b)).node.bounds
    assert_true(top.right() > 500.0 - 20.0)
    assert_true(top.y < 30.0)
    assert_true(bottom.x < 20.0)
    assert_true(bottom.bottom() > 300.0 - 20.0)
    // 顶部：后推的在上面；底部：后推的在下面
    let c = notif_push(t, center, @kit.Notification::info("c").autohide(false))
    assert_true(
      t.one(notif_card(c)).node.bounds.y < t.one(notif_card(a)).node.bounds.y,
    )
    let d = notif_push(
      t,
      center,
      @kit.Notification::info("d").autohide(false).placement(BottomLeft),
    )
    assert_true(
      t.one(notif_card(d)).node.bounds.y > t.one(notif_card(b)).node.bounds.y,
    )
  })
}

///|
test "从右往左：TopRight 是终点边，出现在左上角" {
  kit_run(width=500.0, height=300.0, direction=Rtl, t => {
    let center = notif_mount(t)
    let id = notif_push(t, center, @kit.Notification::info("a").autohide(false))
    let b = t.one(notif_card(id)).node.bounds
    assert_true(b.x < 20.0)
    // 卡片里：图标在起点边（右边），关闭按钮在终点边（左边）
    let close = t.one(@testing.by_id("notification-\{id}-close")).node.bounds
    assert_true(close.x < b.x + 50.0)
  })
}

///|
test "窄窗口：同一边的几列放不下时并成一列，互不遮挡，放在最早那条的位置；放得下时各在各的位置" {
  for case in [((402.0 : Float), true), (1200.0, false)] {
    let (width, merged) = case
    kit_run(width~, height=600.0, t => {
      let center = notif_mount(t)
      let push = (text : String, placement : @ui.Anchor) => {
        notif_push(
          t,
          center,
          @kit.Notification::info(text).autohide(false).placement(placement),
        )
      }
      let bounds = (id : String) => t.one(notif_card(id)).node.bounds
      let right = push("a", TopRight)
      let place = bounds(right)
      let middle = push("b", TopCenter)
      let below = push("c", BottomCenter)
      if merged {
        assert_eq(bounds(middle).x, place.x)
        assert_eq(bounds(middle).y, place.y)
        assert_true(bounds(right).y >= bounds(middle).bottom())
      } else {
        assert_eq(bounds(right), place)
        assert_eq(bounds(middle).y, place.y)
        assert_true(bounds(middle).right() <= place.x)
      }
      // 另一边的不受影响
      assert_true(bounds(below).bottom() > 600.0 - 20.0)
    })
  }
}

///|
test "通知挡住下面的元素；列的两侧和上下空白处照常能点" {
  for placement in ([TopCenter, LeftCenter, TopRight] : Array[@ui.Anchor]) {
    for input in [@testing.InputMode::Mouse, Touch] {
      kit_run(width=600.0, height=400.0, input~, t => {
        let center = t.app().new_entity(@kit.NotificationCenter::new)
        let clicks : Ref[Int32] = Ref(0)
        t.mount_element(() => {
          @ui.div()
          .size_full()
          .child(
            @ui.div()
            .id("page")
            .size_full()
            .on_click((_, _, _) => clicks.val += 1),
          )
          .child(@ui.view(center))
          .into_any()
        })
        let id = notif_push(
          t,
          center,
          @kit.Notification::info("a").autohide(false).placement(placement),
        )
        let card = t.one(notif_card(id)).node.bounds
        t.tap_at({ x: card.x + 60.0, y: card.y + 20.0, })
        assert_eq((placement, clicks.val), (placement, 0))
        let beside = if card.x > 100.0 {
          card.x - 20.0
        } else {
          card.right() + 20.0
        }
        t.tap_at({ x: beside, y: card.y + 20.0, })
        assert_eq((placement, clicks.val), (placement, 1))
        t.tap_at({ x: card.x + 60.0, y: 390.0, })
        assert_eq((placement, clicks.val), (placement, 2))
      })
    }
  }
}

///|
test "鼠标点关闭按钮关掉一条以后，同一个位置后来的通知照常自动消失" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(t, center, @kit.Notification::info("a"))
    t.hover(notif_card(a))
    t.tap(@testing.by_id("notification-\{a}-close"))
    t.pump(ms=1000.0)
    t.hover_at({ x: 5.0, y: 290.0, })
    let b = notif_push(t, center, @kit.Notification::info("b"))
    t.pump(ms=5100.0)
    t.expect_none(notif_card(b))
  })
}

// ---- 动画 ----

///|
test "进场、离场动画：播放期间卡片在，播完离场的才摘掉；减少动态效果时直接出现、直接消失" {
  kit_run(width=500.0, height=300.0, motion=true, t => {
    let center = notif_mount(t)
    let id = notif_push(t, center, @kit.Notification::info("a").autohide(false))
    t.pump(ms=100.0)
    t.expect_one(notif_card(id))
    t.pump_and_settle()
    center.update(t.app(), (c, cx) => c.dismiss(id, t.window(), cx))
    t.redraw()
    // 离场动画 200 毫秒：这时卡片还在
    t.pump(ms=100.0)
    t.expect_one(notif_card(id))
    assert_eq(center.read(t.app()).count(), 0)
    t.pump(ms=300.0)
    t.expect_none(notif_card(id))
  })
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let id = notif_push(t, center, @kit.Notification::info("a").autohide(false))
    t.expect_one(notif_card(id))
    center.update(t.app(), (c, cx) => c.dismiss(id, t.window(), cx))
    t.redraw()
    t.expect_none(notif_card(id))
  })
}

// ---- 键盘和触屏 ----

///|
test "键盘：Tab 到关闭按钮，Esc 关闭这条通知，回车激活按钮" {
  kit_run(width=500.0, height=300.0, t => {
    let center = notif_mount(t)
    let a = notif_push(t, center, @kit.Notification::info("a").autohide(false))
    let b = notif_push(t, center, @kit.Notification::info("b").autohide(false))
    // 新的在上面，Tab 先到它的关闭按钮
    t.press("tab")
    t.press("escape")
    t.expect_none(notif_card(b))
    t.expect_one(notif_card(a))
    t.press("tab")
    t.press("enter")
    t.expect_none(notif_card(a))
  })
}

///|
test "触屏：横向拖过 80 像素关闭，拖得不够弹回来" {
  kit_run(width=500.0, height=300.0, input=Touch, t => {
    let center = notif_mount(t)
    let id = notif_push(
      t,
      center,
      @kit.Notification::info("swipe").autohide(false),
    )
    let b = t.one(notif_card(id)).node.bounds
    let start : @ui.Point = { x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, }
    let short = t.start_touches([start])
    short.move_to(0, { x: start.x + 30.0, y: start.y, })
    short.up(0)
    t.expect_one(notif_card(id))
    let far = t.start_touches([start])
    far.move_to(0, { x: start.x + 60.0, y: start.y, })
    far.move_to(0, { x: start.x + 120.0, y: start.y, })
    far.up(0)
    t.expect_none(notif_card(id))
  })
}

// ---- 无障碍 ----

///|
test "读屏：推送写入公告（警告、错误立即播报），卡片是 Status 或 Alert 角色，关闭按钮有名字" {
  kit_run(width=500.0, height=300.0, t => {
    t.semantic_nodes() |> ignore
    let center = notif_mount(t)
    notif_push(
      t,
      center,
      @kit.Notification::info("Saved").title("Document").autohide(false),
    )
    |> ignore
    notif_push(t, center, @kit.Notification::error("Disk full").autohide(false))
    |> ignore
    assert_eq(t.announcements(), [
      ("Info: Document. Saved", Polite),
      ("Error: Disk full", Assertive),
    ])
    t.expect_semantic(@testing.by_role(Status))
    t.expect_semantic(@testing.by_role(Alert))
    assert_eq(
      t.find_semantics(@testing.by_role(Button, name="Close")).length(),
      2,
    )
    t.expect_semantic(@testing.by_role(Group, name="Notifications"))
  })
}

///|
test "读屏：关闭手势关闭最上层的通知；语义点关闭按钮和鼠标点击走同一份回调" {
  kit_run(width=500.0, height=300.0, t => {
    t.semantic_nodes() |> ignore
    let center = notif_mount(t)
    let a = notif_push(t, center, @kit.Notification::info("a").autohide(false))
    let b = notif_push(t, center, @kit.Notification::info("b").autohide(false))
    assert_true(t.window().dismiss_accessibility())
    t.redraw()
    assert_true(
      [t.exists(notif_card(a)), t.exists(notif_card(b))] == [true, false] ||
      [t.exists(notif_card(a)), t.exists(notif_card(b))] == [false, true],
    )
    t.semantic_tap(@testing.by_role(Button, name="Close"))
    assert_eq(center.read(t.app()).count(), 0)
  })
}

///|
test "中文语言下公告和关闭按钮的名字是中文" {
  kit_run(width=500.0, height=300.0, t => {
    t.semantic_nodes() |> ignore
    t.app().set_locale(@i18n.Locale::of("zh"))
    let center = notif_mount(t)
    notif_push(
      t,
      center,
      @kit.Notification::success("已保存").autohide(false),
    )
    |> ignore
    assert_eq(t.announcements(), [("成功：已保存", Polite)])
    t.expect_semantic(@testing.by_role(Button, name="关闭"))
  })
}

///|
test "读屏：宿主把实时区域转成公告时，一条通知也只读一遍，警告和错误打断朗读" {
  kit_run(width=500.0, height=400.0, t => {
    t.semantic_nodes() |> ignore
    t.window().set_announce_live_regions(true)
    let center = notif_mount(t)
    for
      entry in [
        (@kit.Notification::info("a"), ("Info: a", @ui.Politeness::Polite)),
        (@kit.Notification::success("b"), ("Success: b", Polite)),
        (@kit.Notification::warning("c"), ("Warning: c", Assertive)),
        (@kit.Notification::error("d"), ("Error: d", Assertive)),
      ] {
      let (notification, expected) = entry
      notif_push(t, center, notification.autohide(false)) |> ignore
      // 再画一帧：卡片出现后内容没有再发公告
      t.redraw()
      assert_eq(t.announcements(), [expected])
    }
    t.allow_pending()
  })
}
