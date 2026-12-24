// 侧滑操作：300 宽的列表，行高 50，右边两个按钮（删除、标记，共 152），左边一个
// （归档，76）。直接执行的阈值是 300 x 0.55 和按钮加 24 里大的：右边 176，左边 165。

///|
struct SwipeRig {
  swipes : @kit.SwipeActionsState
  list : @ui.ListState
  mails : Array[String]
  log : Array[String]
  back : Ref[Int32]
}

///|
fn swipe_rig(count : Int32) -> SwipeRig {
  {
    swipes: @kit.SwipeActionsState::new(),
    list: @ui.ListState::new(count),
    mails: Array::makei(count, i => "m\{i}"),
    log: [],
    back: Ref(0),
  }
}

///|
fn SwipeRig::remove(self : SwipeRig, id : String) -> Unit {
  if self.mails.search(id) is Some(i) {
    self.mails.remove(i) |> ignore
    self.list.splice(i, 1, 0)
  }
}

///|
fn SwipeRig::mount(
  self : SwipeRig,
  t : @testing.Tester,
  merge~ : Bool = true,
) -> Unit {
  t.mount_element(() => {
    t
    .window()
    .on_back("page", (event, _, _) => {
      if event is Started(..) {
        self.back.val += 1
      }
      true
    })
    @ui.div()
    .size_full()
    .flex_col()
    .child(
      @ui.list(self.list, @ui.div().flex_1().min_h(0.0).style(), i => {
        let id = self.mails[i]
        @kit.SwipeActions::new(
          self.swipes,
          id,
          @ui.div()
          .id("\{id}-content")
          .w_full()
          .h(50.0)
          .child("邮件 \{id}")
          .on_click((_, _, _) => self.log.push("打开 \{id}")),
        )
        .trailing([
          @kit.SwipeAction::new("delete", "删除", (id, _, _) => {
            self.log.push("删除 \{id}")
            self.remove(id)
          })
          .icon(Trash)
          .dismisses(),
          @kit.SwipeAction::new("flag", "标记", (id, _, _) => {
            self.log.push("标记 \{id}")
          }),
        ])
        .leading([
          @kit.SwipeAction::new("archive", "归档", (id, _, _) => {
            self.log.push("归档 \{id}")
          }),
        ])
        .a11y_merge(merge)
      }),
    )
    .into_any()
  })
}

///|
fn content_x(
  t : @testing.Tester,
  id : String,
) -> Float raise @testing.TesterError {
  box_of(t, "\{id}-content").x
}

///|
/// 横着拖一行再松手，停住一会儿，松手时没有速度。
fn swipe(
  t : @testing.Tester,
  y : Float,
  dx : Float,
  from~ : Float = 150.0,
) -> Unit {
  let finger = finger_down(t, from, y)
  finger.move_by(dx.signum() * 10.0, 0.0)
  finger.drag(dx, 0.0)
  t.pump(ms=120.0)
  finger.up()
}

///|
test "侧滑：过半展开，不过半收回；拖过大半行直接执行，差一点不执行" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = swipe_rig(5)
    rig.mount(t)
    swipe(t, 25.0, -70.0)
    t.pump_and_settle()
    assert_eq((content_x(t, "m0"), rig.swipes.open_row()), (0.0, None))
    swipe(t, 25.0, -80.0)
    t.pump_and_settle()
    assert_eq(content_x(t, "m0"), -152.0)
    assert_eq(rig.swipes.open_row(), Some("m0"))
    t.expect_one(@testing.by_text("标记"))
    // 已经展开的接着拖 23：到 175，还差 1
    swipe(t, 25.0, -23.0)
    t.pump_and_settle()
    assert_eq((content_x(t, "m0"), rig.log), (-152.0, []))
    // 左边：归档不让行消失，执行后收回
    swipe(t, 75.0, 170.0)
    assert_eq(rig.log, ["归档 m1"])
    t.pump_and_settle()
    assert_eq(content_x(t, "m1"), 0.0)
    // 右边拖过 176：删除，先播动画再执行
    swipe(t, 25.0, -180.0)
    assert_eq(rig.log.length(), 1)
    t.pump(ms=100.0)
    assert_true(content_x(t, "m0") < -200.0)
    t.pump(ms=170.0)
    // 内容滑出去了，正在收起高度，下面的行跟上来
    let y = box_of(t, "m1-content").y
    assert_true(y > 0.0 && y < 50.0)
    t.pump_and_settle()
    assert_eq(rig.log, ["归档 m1", "删除 m0"])
    assert_eq(rig.mails, ["m1", "m2", "m3", "m4"])
    assert_eq(box_of(t, "m1-content").y, 0.0)
  })
}

///|
test "侧滑：轻轻一甩也展开；点按钮执行，点展开的内容只收起、不触发点击" {
  kit_run(width=300.0, height=400.0, motion=true, input=Touch, t => {
    let rig = swipe_rig(5)
    rig.mount(t)
    // 60 像素，松手时大约每秒 -900
    let finger = finger_down(t, 200.0, 25.0)
    finger.move_by(-10.0, 0.0)
    finger.drag(-60.0, 0.0, steps=4)
    finger.up()
    t.pump_and_settle()
    assert_eq(content_x(t, "m0"), -152.0)
    let flag = t.center(@testing.by_id("m0-flag"))
    t.touch_tap_at(flag)
    t.pump_and_settle()
    assert_eq((rig.log, content_x(t, "m0")), (["标记 m0"], 0.0))
    swipe(t, 25.0, -100.0)
    t.pump_and_settle()
    t.touch_tap_at({ x: 40.0, y: 25.0, })
    t.pump_and_settle()
    assert_eq((rig.log.length(), content_x(t, "m0")), (1, 0.0))
    // 收起以后点内容照常打开
    t.touch_tap_at({ x: 40.0, y: 25.0, })
    assert_eq(rig.log, ["标记 m0", "打开 m0"])
  })
}

///|
test "侧滑：展开第二行时第一行收起；点别处、竖着滚动都收起" {
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let rig = swipe_rig(20)
    rig.mount(t)
    swipe(t, 25.0, -100.0)
    t.pump_and_settle()
    // 一开始拖第二行，第一行就往回收
    let finger = finger_down(t, 150.0, 75.0)
    finger.move_by(-10.0, 0.0)
    finger.drag(-100.0, 0.0)
    assert_true(content_x(t, "m0") > -152.0)
    finger.up()
    t.pump_and_settle()
    assert_eq((content_x(t, "m0"), content_x(t, "m1")), (0.0, -152.0))
    assert_eq(rig.swipes.open_row(), Some("m1"))
    // 点别的行：收起，那一行照常响应
    t.touch_tap_at({ x: 100.0, y: 125.0, })
    t.pump_and_settle()
    assert_eq((content_x(t, "m1"), rig.log), (0.0, ["打开 m2"]))
    swipe(t, 25.0, -100.0)
    t.pump_and_settle()
    let finger = finger_down(t, 100.0, 150.0)
    finger.drag(0.0, -20.0)
    finger.up()
    t.pump_and_settle()
    assert_eq((content_x(t, "m0"), rig.swipes.open_row()), (0.0, None))
    // 代码收起
    swipe(t, 75.0, -100.0)
    t.pump_and_settle()
    assert_true(rig.swipes.open_row() is Some(_))
    rig.swipes.close(t.app())
    t.pump_and_settle()
    assert_eq(rig.swipes.open_row(), None)
  })
}

///|
test "侧滑仲裁：竖着拖归列表、横着拖归行，中途不换；左边缘往里拖归返回手势" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    kit_run(width=300.0, height=200.0, motion=true, t => {
      let rig = swipe_rig(20)
      rig.mount(t)
      // 先竖后横：一直是滚动（横向占优的那一步列表不滚）
      let finger = finger_down(t, 150.0, 125.0, kind~)
      finger.move_by(-4.0, -20.0)
      finger.move_by(-80.0, -10.0)
      assert_eq(finger.owner, Scroll)
      finger.up()
      assert_eq((content_x(t, "m2"), box_of(t, "m1-content").y), (0.0, 30.0))
      // 先横后竖：一直是侧滑，列表不动
      let finger = finger_down(t, 250.0, 100.0, kind~)
      finger.move_by(-20.0, -4.0)
      finger.move_by(-90.0, -60.0)
      assert_eq(finger.owner, Touch)
      assert_eq((content_x(t, "m2"), box_of(t, "m1-content").y), (-90.0, 30.0))
      finger.up()
      t.pump_and_settle()
      assert_eq(rig.swipes.open_row(), Some("m2"))
      rig.swipes.close(t.app())
      t.pump_and_settle()
      // 左边缘往右：返回手势拿走，行不动
      let finger = finger_down(t, 10.0, 100.0, kind~)
      finger.move_by(20.0, 0.0)
      finger.move_by(80.0, 0.0)
      assert_eq((finger.owner, rig.back.val), (Back, 1))
      assert_eq(content_x(t, "m2"), 0.0)
      finger.up()
      // 左边缘往左不是返回
      let finger = finger_down(t, 18.0, 100.0, kind~)
      finger.move_by(-12.0, 0.0)
      assert_eq((finger.owner, rig.back.val), (Touch, 1))
      finger.up()
      t.pump_and_settle()
      assert_eq(rig.log, [])
    })
  }
}

///|
test "侧滑删除：动画中途插入、去掉别的行，仍然删原来那一行；这一行先被别处去掉也不会误删" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = swipe_rig(6)
    rig.mount(t)
    swipe(t, 125.0, -180.0)
    t.pump(ms=100.0)
    // 前面加一行、去掉一行，后面再去掉一行
    rig.mails.insert(0, "new")
    rig.list.splice(0, 0, 1)
    rig.remove("m1")
    rig.remove("m4")
    t.redraw()
    assert_true(content_x(t, "m2") < -150.0)
    assert_eq(content_x(t, "m3"), 0.0)
    t.pump(ms=100.0)
    t.pump_and_settle()
    assert_eq(rig.log, ["删除 m2"])
    assert_eq(rig.mails, ["new", "m0", "m3", "m5"])
    assert_eq(box_of(t, "m3-content").y, 100.0)
    // 动画期间数据里已经没有它了
    swipe(t, 75.0, -180.0)
    t.pump(ms=50.0)
    rig.remove("m0")
    t.pump_and_settle()
    assert_eq(rig.log, ["删除 m2", "删除 m0"])
    assert_eq(rig.mails, ["new", "m3", "m5"])
  })
}

///|
test "侧滑删除：动画中途滚出视野照样执行；应用没去掉数据时恢复原样" {
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let rig = swipe_rig(50)
    rig.mount(t)
    swipe(t, 25.0, -180.0)
    t.pump(ms=50.0)
    rig.list.scroll_to_item(30)
    t.redraw()
    t.pump_and_settle()
    assert_eq((rig.log, rig.mails[0]), (["删除 m0"], "m1"))
  })
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let swipes = @kit.SwipeActionsState::new()
    let calls = Ref(0)
    t.mount_element(() => {
      @kit.SwipeActions::new(
        swipes,
        "row",
        @ui.div().id("row-content").w_full().h(50.0),
      )
      .trailing([
        @kit.SwipeAction::new("x", "删除", (_, _, _) => calls.val += 1).dismisses(),
      ])
      .into_any()
    })
    swipe(t, 25.0, -200.0)
    t.pump_and_settle()
    let content = box_of(t, "row-content")
    assert_eq((calls.val, content.x, content.height), (1, 0.0, 50.0))
  })
}

///|
test "侧滑：从右往左布局时两侧对调" {
  kit_run(width=300.0, height=200.0, motion=true, direction=Rtl, t => {
    let rig = swipe_rig(5)
    rig.mount(t)
    // 终点边在左边：往右拖露出删除、标记，删除最靠左
    swipe(t, 25.0, 100.0)
    t.pump_and_settle()
    assert_eq(content_x(t, "m0"), 152.0)
    assert_eq(box_of(t, "m0-delete").x, 0.0)
    assert_eq(box_of(t, "m0-flag").x, 76.0)
    swipe(t, 75.0, -170.0)
    assert_eq(rig.log, ["归档 m1"])
    t.pump_and_settle()
  })
}

///|
test "侧滑：触控板横滑展开，松手后的惯性不再推；减少动态效果时直接到位" {
  kit_run(width=300.0, height=200.0, t => {
    let rig = swipe_rig(20)
    rig.mount(t)
    pad(t, 150.0, 75.0, Started)
    for _ in 0..<5 {
      pad(t, 150.0, 75.0, Moved, dx=-20.0, dy=1.0)
    }
    assert_eq(content_x(t, "m1"), -100.0)
    t.pump(ms=100.0)
    pad(t, 150.0, 75.0, Ended)
    pad(t, 150.0, 75.0, Moved, dx=-40.0)
    assert_eq((content_x(t, "m1"), box_of(t, "m1-content").y), (-152.0, 50.0))
    // 松手后竖着滚：收起，列表照常滚
    t.pump(ms=300.0)
    pad(t, 150.0, 75.0, Started)
    pad(t, 150.0, 75.0, Moved, dy=-30.0)
    assert_eq((content_x(t, "m1"), box_of(t, "m1-content").y), (0.0, 20.0))
    pad(t, 150.0, 75.0, Ended)
    // 没有动画，松手当场删掉
    swipe(t, 95.0, -180.0)
    assert_eq(rig.log, ["删除 m2"])
  })
}

///|
test "侧滑：操作是读屏的自定义动作，整行读成一项；不合并时保留里面的控件" {
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let rig = swipe_rig(5)
    rig.mount(t)
    let row = @testing.by_role(ListItem, name="邮件 m1")
    let actions = t.semantic(row).node.custom_actions()
    assert_eq(actions.map(a => (a.id, a.description)), [
      (1, "归档"),
      (2, "删除"),
      (3, "标记"),
    ])
    t.semantic_action(row, CustomAction, data=CustomAction(3))
    assert_eq(rig.log, ["标记 m1"])
    t.semantic_action(row, CustomAction, data=CustomAction(2))
    t.pump_and_settle()
    assert_eq(rig.log, ["标记 m1", "删除 m1"])
    assert_eq(rig.mails.length(), 4)
    // 整行的点击是内容的点击
    t.semantic_tap(@testing.by_role(ListItem, name="邮件 m0"))
    assert_eq(rig.log[2], "打开 m0")
  })
  kit_run(width=300.0, height=200.0, motion=true, t => {
    let rig = swipe_rig(5)
    rig.mount(t, merge=false)
    t.expect_semantic(@testing.by_role(Button, name="邮件 m0"))
  })
}

///|
test "侧滑：深色主题、浅的自定义底色上，按钮的字和图标都看得清" {
  kit_run(width=300.0, height=100.0, t => {
    @kit.Theme::change(Dark, t.app())
    let swipes = @kit.SwipeActionsState::new()
    let run = (_ : String, _ : @ui.Window, _ : @ui.App) => ()
    t.mount_element(() => {
      @kit.SwipeActions::new(swipes, "row", @ui.div().w_full().h(50.0))
      .trailing([
        @kit.SwipeAction::new("a", "删除", run).dismisses(),
        @kit.SwipeAction::new("b", "标记", run),
        @kit.SwipeAction::new("c", "黄色", run).color(@scene.rgb(0xFDE047U)),
      ])
      .full_swipe(false)
      .into_any()
    })
    swipe(t, 25.0, -200.0)
    assert_eq(swipes.open_row(), Some("row"))
    t.expect_guideline(@testing.text_contrast(min_ratio=3.0))
  })
}
