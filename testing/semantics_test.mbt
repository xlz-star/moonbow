///|
/// `f` 抛出的错误；没抛出时是 `None`。
fn sem_raised(f : () -> Unit raise) -> Error? {
  f() catch {
    e => return Some(e)
  }
  None
}

///|
/// 计数器的端到端：只用读屏看得到的东西（角色、名字）找按钮，用语义点击代替
/// 鼠标，计数照常变化。
test "语义：按角色和名字找到按钮，语义点击让计数变化" {
  @testing.run(setup=@showcase.setup_counter, t => {
    let counter = t.mount(@showcase.Counter::new)
    t.semantic_tap(@testing.by_role(Button, name="加一 +"))
    t.semantic_tap(@testing.by_role(Button, name="加一 +"))
    assert_eq(t.read(counter).count(), 2)
    // 计数显示的文字也是语义树里的静态文字
    t.expect_semantic(@testing.by_role(Label, name="2"))
    t.semantic_tap(@testing.by_label("减一 −"))
    assert_eq(t.read(counter).count(), 1)
    t.semantic_tap(@testing.by_role(Button, name="清零"))
    assert_eq(t.read(counter).count(), 0)
    t.expect_semantic(@testing.by_role(Label, name="0"))
  })
}

///|
/// 每行的勾选框和删除按钮都要能靠名字分清是哪一项，桌面和触屏布局都一样。
test "语义：待办的勾选框和删除按钮带着所在项的文字，读屏能勾选和删除" {
  @testing.run(setup=@showcase.setup_todo, t => {
    let todo = t.mount(cx => @showcase.Todo::new(cx))
    for text in ["买菜", "写周报"] {
      t.type_text(text)
      t.press("enter")
    }
    let second = @testing.by_role(CheckBox, name="写周报")
    assert_true(t.semantic(second).toggled() is Some(False))
    t.semantic_tap(second)
    assert_true(t.semantic(second).toggled() is Some(True))
    assert_eq(t.read(todo).items(), [("买菜", false), ("写周报", true)])
    t.expect_accessible()
    t.semantic_tap(@testing.by_role(Button, name="删除 买菜"))
    assert_eq(t.read(todo).items(), [("写周报", true)])
    t.pump_and_settle()
  })
  @testing.run(input=Touch, width=360.0, height=640.0, t => {
    let todo = t.mount(cx => {
      @showcase.Todo::new(cx, touch=true, items=@showcase.sample_items)
    })
    let watered = @testing.by_role(CheckBox, name="给阳台的绿植浇水")
    assert_true(t.semantic(watered).toggled() is Some(True))
    t.semantic_tap(watered)
    assert_eq(t.read(todo).items()[2], ("给阳台的绿植浇水", false))
    t.expect_accessible()
    t.pump_and_settle()
  })
}

///|
test "语义快照：计数器的语义树" {
  @testing.run(setup=@showcase.setup_counter, width=480.0, height=320.0, t => {
    t.mount(@showcase.Counter::new) |> ignore
    inspect(
      t.semantics_snapshot(),
      content=(
        #|Window
        #|  GenericContainer actions=[Focus, Blur]
        #|    GenericContainer [live=Polite]
        #|      Label "0"
        #|    Button "减一 −" actions=[Click, Focus, Blur]
        #|    Button "清零" actions=[Click, Focus, Blur]
        #|    Button "加一 +" actions=[Click, Focus, Blur]
        #|    Label "按 + / − / R 改数；Tab 切换按钮，回车或空格触发"
        #|
      ),
    )
  })
}

///|
/// 找不到时报出树里读屏够得着的节点。
test "语义：找不到、找到多个、动作不支持时的报错" {
  @testing.run(setup=@showcase.setup_counter, t => {
    t.mount(@showcase.Counter::new) |> ignore
    let missing = sem_raised(() => {
      t.expect_semantic(@testing.by_role(Button, name="保存"))
    })
    guard missing is Some(@testing.NotFound(finder~, near~)) else {
      fail("应该找不到，实际 \{missing}")
    }
    assert_true(finder.contains("保存"))
    assert_true(near.iter().any(n => n.contains("加一 +")))
    // 三个按钮：要一个却找到三个
    let many = sem_raised(() => t.semantic(@testing.by_role(Button)) |> ignore)
    guard many is Some(@testing.Ambiguous(found~, ..)) else {
      fail("应该找到多个，实际 \{many}")
    }
    assert_eq(found.length(), 3)
    assert_eq(t.count_semantics(@testing.by_role(Button)), 3)
    assert_eq(t.semantic(@testing.by_role(Button).at(1)).name, "清零")
    // 标签不支持增减：报出它支持的动作
    let unsupported = sem_raised(() => {
      t.semantic_increment(@testing.by_role(Button, name="清零"))
    })
    assert_true(unsupported is Some(@testing.NotFound(..)))
    assert_true(
      @testing.by_role(Button, name="加", exact=false).describe.contains("加"),
    )
    assert_eq(
      t.count_semantics(@testing.by_role(Button, name="清", exact=false)),
      1,
    )
  })
}

///|
priv struct Panel {
  mut open : Bool
  mut volume : Double
  mut name : String
  mut agreed : Bool
}

///|
impl @ui.Render for Panel with fn render(self, _window, cx) {
  let root = @ui.div().size_full().flex_col().gap(8.0)
  root
  .child(
    @ui.div()
    .id("agree")
    .w(200.0)
    .h(30.0)
    .a11y_role(CheckBox)
    .a11y_checked(self.agreed)
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.agreed = !this.agreed
        cx.notify()
      }),
    )
    .child("同意条款"),
  )
  .child(
    @ui.div()
    .id("volume")
    .w(200.0)
    .h(30.0)
    .a11y_role(Slider)
    .a11y_label("音量")
    .a11y_range(self.volume, min=0.0, max=100.0, step=10.0)
    .a11y_on_increment(
      cx.handler((this, _, cx) => {
        this.volume = (this.volume + 10.0).min(100.0)
        cx.notify()
      }),
    )
    .a11y_on_decrement(
      cx.handler((this, _, cx) => {
        this.volume = (this.volume - 10.0).max(0.0)
        cx.notify()
      }),
    ),
  )
  .child(
    @ui.div()
    .id("menu")
    .w(200.0)
    .h(30.0)
    .a11y_role(Button)
    .a11y_label("更多")
    .a11y_expanded(self.open)
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.open = !this.open
        cx.notify()
      }),
    ),
  )
  |> ignore
  if self.open {
    root.child(
      @ui.deferred(
        @ui.div()
        .id("popup")
        .absolute()
        .left(0.0)
        .top(100.0)
        .w(200.0)
        .h(80.0)
        .occlude()
        .a11y_role(Menu)
        .a11y_label("菜单")
        .a11y_modal()
        .a11y_on_dismiss(
          cx.handler((this, _, cx) => {
            this.open = false
            cx.notify()
          }),
        )
        .child(
          @ui.div()
          .id("item")
          .w(200.0)
          .h(30.0)
          .a11y_role(MenuItem)
          .on_click(
            cx.listener((this, _, _, cx) => {
              this.open = false
              cx.notify()
            }),
          )
          .child("退出"),
        ),
      ),
    )
    |> ignore
  }
  root.into_any()
}

///|
test "语义：状态、数值动作、弹层下不可达、关闭手势" {
  @testing.run(t => {
    let panel = t.mount(_ => Panel::{
      open: false,
      volume: 30.0,
      name: "",
      agreed: false,
    })
    let box = @testing.by_role(CheckBox, name="同意条款")
    assert_eq(t.semantic(box).toggled(), Some(False))
    t.semantic_tap(box)
    assert_true(t.read(panel).agreed)
    assert_eq(t.semantic(box).toggled(), Some(True))
    // 滑块：增减按步长走，节点上的数值跟着变
    let slider = @testing.by_role(Slider, name="音量")
    assert_eq(t.semantic(slider).node.numeric_value(), Some(30.0))
    t.semantic_increment(slider)
    t.semantic_increment(slider)
    t.semantic_decrement(slider)
    assert_eq(t.read(panel).volume, 40.0)
    assert_eq(t.semantic(slider).node.numeric_value(), Some(40.0))
    // 展开菜单：模态的菜单把下面的内容都盖住，找不到，也点不了
    t.semantic_tap(@testing.by_role(Button, name="更多"))
    assert_true(t.read(panel).open)
    t.expect_semantic(@testing.by_role(MenuItem, name="退出"))
    t.expect_no_semantic(slider)
    t.expect_no_semantic(box)
    assert_true(t.semantic(slider.include_hidden()).reachable == false)
    let blocked = sem_raised(() => t.semantic_increment(slider.include_hidden()))
    assert_true(blocked is Some(@testing.NotFound(..)))
    assert_eq(t.read(panel).volume, 40.0)
    // 读屏的关闭手势：关掉菜单，下面的内容回来
    assert_true(t.window().dismiss_accessibility())
    t.pump()
    assert_false(t.read(panel).open)
    t.expect_semantic(slider)
  })
}

///|
test "语义：文本框设值走输入框自己的编辑路径，密码框不暴露原文" {
  @testing.run(t => {
    let form = t.mount(cx => FormView::{
      name: cx.new_entity(cx => @ui.TextInput::new(cx, placeholder="姓名")),
      secret: cx.new_entity(cx => {
        @ui.TextInput::new(cx, placeholder="密码", keyboard_type=Password)
      }),
    })
    let name = @testing.by_role(TextInput)
    t.semantic_set_value(name, "李雷")
    assert_eq(t.read(form).name.read(t.app()).text(), "李雷")
    assert_eq(t.semantic(name).value(), Some("李雷"))
    let secret = @testing.by_role(PasswordInput)
    t.semantic_set_value(secret, "p@ssw0rd")
    assert_eq(t.read(form).secret.read(t.app()).text(), "p@ssw0rd")
    assert_eq(t.semantic(secret).value(), Some("••••••••"))
    assert_false(t.semantics_snapshot().contains("p@ssw0rd"))
    // 聚焦：焦点句柄聚焦，语义树的焦点跟过来
    t.semantic_focus(name)
    assert_true(t.semantic(@testing.semantic_focused()).role() == TextInput)
  })
}

///|
priv struct FormView {
  name : @ui.Entity[@ui.TextInput]
  secret : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for FormView with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .flex_col()
  .gap(8.0)
  .child(self.name)
  .child(self.secret)
  .into_any()
}

///|
test "语义更新记录：只含变化的节点；公告被记下" {
  @testing.run(t => {
    let panel = t.mount(_ => Panel::{
      open: false,
      volume: 30.0,
      name: "",
      agreed: false,
    })
    t.semantic_nodes() |> ignore
    let recorder = t.record_semantics()
    assert_true(recorder.updates[0].tree() is Some(_))
    recorder.clear()
    let slider = t.semantic(@testing.by_role(Slider))
    t.semantic_increment(@testing.by_role(Slider))
    assert_eq(t.read(panel).volume, 40.0)
    assert_eq(recorder.last_changed(), [slider.id])
    // 什么都没变：不再有新更新
    let before = recorder.updates.length()
    t.redraw()
    assert_eq(recorder.updates.length(), before)
    t.window().announce("音量已调整", politeness=Assertive)
    assert_eq(recorder.announcements, [("音量已调整", Assertive)])
    recorder.stop()
    assert_eq(t.announcements().length(), 1)
  })
}

///|
test "语义检查：可以操作的节点要有名字，图片要有描述" {
  @testing.run(t => {
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(
        @ui.div()
        .id("ok")
        .w(100.0)
        .h(40.0)
        .on_click((_, _, _) => ())
        .child("确定"),
      )
      .child(@ui.div().id("blank").w(100.0).h(40.0).on_click((_, _, _) => ()))
      .into_any()
    })
    let result = sem_raised(() => {
      t.expect_semantics_guideline(@testing.labeled_controls())
    })
    guard result is Some(@testing.GuidelineFailed(violations~, ..)) else {
      fail("应该有没名字的控件，实际 \{result}")
    }
    assert_eq(violations.length(), 1)
    assert_true(violations[0].contains("Button"))
    // 补上名字，通过
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(
        @ui.div()
        .id("blank")
        .w(100.0)
        .h(40.0)
        .a11y_label("关闭")
        .on_click((_, _, _) => ()),
      )
      .into_any()
    })
    t.expect_semantics_guideline(@testing.labeled_controls())
    // 图片：没有描述报违例，装饰的和有描述的通过
    let icon = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\"><rect width=\"1\" height=\"1\"/></svg>"
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(@ui.svg(icon).size(16.0))
      .child(@ui.svg(icon).size(16.0).decorative())
      .child(@ui.svg(icon).size(16.0).alt("设置"))
      .into_any()
    })
    let images = sem_raised(() => {
      t.expect_semantics_guideline(@testing.image_descriptions())
    })
    guard images is Some(@testing.GuidelineFailed(violations~, ..)) else {
      fail("应该有没描述的图片，实际 \{images}")
    }
    assert_eq(violations.length(), 1)
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(@ui.svg(icon).size(16.0).decorative())
      .child(@ui.svg(icon).size(16.0).alt("设置"))
      .into_any()
    })
    t.expect_accessible()
  })
}
