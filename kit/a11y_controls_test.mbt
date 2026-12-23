// 读屏语义：按钮、开关、复选框、单选、滑块这类基础控件。
//
// 用 `by_role(..., name=...)` 只靠读屏看得到的东西找节点，断言角色、状态，再用
// `semantic_tap`、`semantic_increment` 这些语义动作走和鼠标、键盘同一份回调。

///|
test "读屏：按钮的名字、禁用和忙碌；语义点击调用 on_click；只有图标的按钮取提示文字当名字" {
  kit_run(t => {
    let clicks = Ref(0)
    let more = Ref(0)
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.Button::new("save")
        .label("保存")
        .on_click((_, _) => clicks.val += 1),
      )
      .child(
        @kit.Button::new("off")
        .label("停用")
        .disabled(true)
        .on_click((_, _) => clicks.val += 100),
      )
      .child(@kit.Button::new("busy").label("上传").loading(true))
      .child(
        @kit.Button::new("more")
        .icon(Plus)
        .tooltip("新建")
        .on_click((_, _) => more.val += 1),
      )
      .child(
        @kit.Button::new("named")
        .icon(Settings)
        .a11y_label("设置")
        .on_click((_, _) => more.val += 10),
      )
      .into_any()
    })
    let save = t.semantic(@testing.by_role(Button, name="保存"))
    assert_false(save.is_disabled())
    assert_true(save.supports(Click))
    t.semantic_tap(@testing.by_role(Button, name="保存"))
    assert_eq(clicks.val, 1)
    // 禁用的按钮读屏仍读得到，但点不动
    assert_true(
      t.semantic(@testing.by_role(Button, name="停用")).is_disabled(),
    )
    assert_true(
      rejected(() => t.semantic_tap(@testing.by_role(Button, name="停用"))),
    )
    assert_eq(clicks.val, 1)
    // 加载中：忙碌且不能点；转圈不单独出现
    let busy = t.semantic(@testing.by_role(Button, name="上传"))
    assert_true(busy.is_disabled())
    assert_true(busy.node.is_busy())
    t.expect_no_semantic(@testing.by_role(ProgressIndicator))
    // 图标按钮：提示文字当名字，也可以直接指定
    t.semantic_tap(@testing.by_role(Button, name="新建"))
    t.semantic_tap(@testing.by_role(Button, name="设置"))
    assert_eq(more.val, 11)
    t.expect_accessible()
  })
}

///|
test "读屏：按钮组是一组，单选时每个按钮报按下与否；语义点击调用组的 on_click" {
  kit_run(t => {
    let got : Array[Array[Int32]] = []
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.ButtonGroup::new("align")
        .child(@kit.Button::new("l").label("左").selected(true))
        .child(@kit.Button::new("c").label("中"))
        .child(@kit.Button::new("r").label("右"))
        .on_click((next, _, _) => got.push(next)),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(Group))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="左")).toggled(),
      Some(True),
    )
    assert_eq(
      t.semantic(@testing.by_role(Button, name="中")).toggled(),
      Some(False),
    )
    t.semantic_tap(@testing.by_role(Button, name="右"))
    assert_eq(got, [[2]])
  })
}

///|
test "读屏：切换按钮报按下状态，组里的语义点击和鼠标点击一样汇总到组的 on_click" {
  kit_run(t => {
    let single : Array[Bool] = []
    let group : Array[Array[Bool]] = []
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.Toggle::new("bold")
        .label("粗体")
        .checked(true)
        .on_click((next, _, _) => single.push(next)),
      )
      .child(
        @kit.ToggleGroup::new("view")
        .single()
        .child(@kit.Toggle::new("list").label("列表").checked(true))
        .child(@kit.Toggle::new("grid").label("网格"))
        .on_click((next, _, _) => group.push(next)),
      )
      .into_any()
    })
    assert_eq(
      t.semantic(@testing.by_role(Button, name="粗体")).toggled(),
      Some(True),
    )
    assert_eq(
      t.semantic(@testing.by_role(Button, name="网格")).toggled(),
      Some(False),
    )
    t.semantic_tap(@testing.by_role(Button, name="粗体"))
    assert_eq(single, [false])
    t.semantic_tap(@testing.by_role(Button, name="网格"))
    assert_eq(group, [[false, true]])
  })
}

///|
test "读屏：复选框三态、开关、单选组；语义点击给出下一个状态" {
  kit_run(t => {
    let log : Array[String] = []
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.Checkbox::new("all")
        .label("全选")
        .indeterminate(true)
        .on_click((next, _, _) => log.push("all=\{next}")),
      )
      .child(
        @kit.Checkbox::new("one")
        .label("单项")
        .checked(true)
        .on_click((next, _, _) => log.push("one=\{next}")),
      )
      .child(@kit.Checkbox::new("locked").label("锁定").disabled(true))
      .child(
        @kit.Switch::new("wifi")
        .label("无线网")
        .checked(true)
        .on_click((next, _, _) => log.push("wifi=\{next}")),
      )
      .child(
        @kit.RadioGroup::new("plan")
        .child(@kit.Radio::new("a").label("免费"))
        .child(@kit.Radio::new("b").label("专业"))
        .child(@kit.Radio::new("c").label("团队").disabled(true))
        .selected_index(Some(0))
        .on_change((i, _, _) => log.push("plan=\{i}")),
      )
      .into_any()
    })
    assert_eq(
      t.semantic(@testing.by_role(CheckBox, name="全选")).toggled(),
      Some(Mixed),
    )
    assert_eq(
      t.semantic(@testing.by_role(CheckBox, name="单项")).toggled(),
      Some(True),
    )
    assert_true(
      t.semantic(@testing.by_role(CheckBox, name="锁定")).is_disabled(),
    )
    assert_eq(
      t.semantic(@testing.by_role(Switch, name="无线网")).toggled(),
      Some(True),
    )
    t.semantic_tap(@testing.by_role(CheckBox, name="全选"))
    t.semantic_tap(@testing.by_role(CheckBox, name="单项"))
    t.semantic_tap(@testing.by_role(Switch, name="无线网"))
    // 单选组：第几项、共几项，选中的那项
    t.expect_semantic(@testing.by_role(RadioGroup))
    let free = t.semantic(@testing.by_role(RadioButton, name="免费"))
    assert_eq(free.toggled(), Some(True))
    assert_eq(free.node.position_in_set(), Some(1))
    assert_eq(free.node.size_of_set(), Some(3))
    let pro = t.semantic(@testing.by_role(RadioButton, name="专业"))
    assert_eq(pro.toggled(), Some(False))
    assert_eq(pro.node.position_in_set(), Some(2))
    t.semantic_tap(@testing.by_role(RadioButton, name="专业"))
    assert_eq(log, ["all=true", "one=false", "wifi=false", "plan=1"])
    t.expect_accessible()
  })
}

///|
test "读屏：滑块的范围、步长；增减和设值动作走和方向键同一套取整夹范围" {
  kit_run(t => {
    let value = Ref(40.0)
    let released : Array[Double] = []
    t.mount_element(() => {
      @ui.div()
      .w(200.0)
      .child(
        @kit.Slider::new("volume")
        .a11y_label("音量")
        .value(value.val)
        .step(10.0)
        .on_change((v, _, _) => value.val = v)
        .on_release((v, _, _) => released.push(v)),
      )
      .into_any()
    })
    let slider = t.semantic(@testing.by_role(Slider, name="音量"))
    assert_eq(slider.node.numeric_value(), Some(40.0))
    assert_eq(slider.node.min_numeric_value(), Some(0.0))
    assert_eq(slider.node.max_numeric_value(), Some(100.0))
    assert_eq(slider.node.numeric_value_step(), Some(10.0))
    assert_true(slider.supports(Increment))
    assert_true(slider.supports(Decrement))
    t.semantic_increment(@testing.by_role(Slider, name="音量"))
    assert_eq(value.val, 50.0)
    t.semantic_decrement(@testing.by_role(Slider, name="音量"))
    t.semantic_decrement(@testing.by_role(Slider, name="音量"))
    assert_eq(value.val, 30.0)
    t.semantic_action(
      @testing.by_role(Slider, name="音量"),
      SetValue,
      data=NumericValue(87.0),
    )
    // 取整到从最小值数起的步长格子
    assert_eq(value.val, 90.0)
    assert_eq(released.length(), 4)
    t.redraw()
    assert_eq(
      t.semantic(@testing.by_role(Slider, name="音量")).node.numeric_value(),
      Some(90.0),
    )
  })
}

///|
test "读屏：范围滑块是一组，起点、终点各是一个滑块，互相夹着；禁用的滑块不能增减" {
  kit_run(t => {
    let start = Ref(20.0)
    let end = Ref(60.0)
    t.mount_element(() => {
      @ui.div()
      .w(200.0)
      .child(
        @kit.Slider::new("price")
        .a11y_label("价格")
        .range(start.val, end.val)
        .step(5.0)
        .on_range_change((a, b, _, _) => {
          start.val = a
          end.val = b
        }),
      )
      .child(
        @kit.Slider::new("locked").a11y_label("锁").value(30.0).disabled(true),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(Group, name="价格"))
    let low = t.semantic(@testing.by_role(Slider, name="价格 Start"))
    let high = t.semantic(@testing.by_role(Slider, name="价格 End"))
    assert_eq(low.node.numeric_value(), Some(20.0))
    assert_eq(low.node.max_numeric_value(), Some(60.0))
    assert_eq(high.node.numeric_value(), Some(60.0))
    assert_eq(high.node.min_numeric_value(), Some(20.0))
    t.semantic_increment(@testing.by_role(Slider, name="价格 Start"))
    assert_eq((start.val, end.val), (25.0, 60.0))
    t.semantic_action(
      @testing.by_role(Slider, name="价格 End"),
      SetValue,
      data=NumericValue(10.0),
    )
    // 终点不会越过起点
    assert_eq((start.val, end.val), (25.0, 25.0))
    let locked = t.semantic(@testing.by_role(Slider, name="锁"))
    assert_true(locked.is_disabled())
    assert_true(
      rejected(() => t.semantic_increment(@testing.by_role(Slider, name="锁"))),
    )
  })
}

///|
test "读屏：进度条有范围和名字，不定进度没有数值只报忙碌；转圈是不定进度" {
  kit_run(t => {
    t.mount_element(() => {
      @kit.v_flex()
      .child(@kit.Progress::new("up").a11y_label("上传").value(60.0))
      .child(@kit.Progress::new("wait").loading(true))
      .child(@kit.Spinner::new())
      .into_any()
    })
    let up = t.semantic(@testing.by_role(ProgressIndicator, name="上传"))
    assert_eq(up.node.numeric_value(), Some(60.0))
    assert_eq(up.node.max_numeric_value(), Some(100.0))
    assert_eq(up.value(), Some("60%"))
    let wait = t.semantic(@testing.by_role(ProgressIndicator, name="Progress"))
    assert_true(wait.node.is_busy())
    assert_eq(wait.node.numeric_value(), None)
    let spin = t.semantic(
      @testing.by_role(ProgressIndicator, name="Loading…"),
    )
    assert_true(spin.node.is_busy())
  })
}

///|
test "读屏：数字输入框是一组，加减按钮有名字；语义增减和点按钮走同一份步长" {
  kit_run(t => {
    let log : Array[Int32] = []
    let input = t
      .app()
      .new_entity(cx => @ui.TextInput::new(cx, placeholder="数量"))
    let number = @kit.NumberInput::new(
      "qty",
      input,
      (delta, _, _) => log.push(delta),
      step=5,
    )
    t.mount_element(() => number.render(t.window()).into_any())
    t.semantic_tap(@testing.by_role(Button, name="Increase"))
    t.semantic_tap(@testing.by_role(Button, name="Decrease"))
    assert_eq(log, [5, -5])
    let group = @testing.by_semantic_predicate("可增减的组", n => {
      n.role() == Group && n.supports(Increment)
    })
    t.semantic_action(group, Increment)
    t.semantic_action(group, Decrement)
    assert_eq(log, [5, -5, 5, -5])
    t.expect_accessible()
  })
}

///|
test "读屏：分隔条是可增减的分隔条，每次 5%，夹在最小宽度之内" {
  kit_run(t => {
    let ratio = @kit.Resizable::new(ratio=0.5)
    t.mount_element(() => {
      let parent = @ui.div().w(300.0).h(100.0).flex().flex_row()
      let (first, second, divider) = ratio.split(
        parent,
        300.0,
        minimum=100.0,
        window=t.window(),
      )
      parent
      .child(@ui.div().w(first).h_full())
      .child(divider)
      .child(@ui.div().w(second).h_full())
      .into_any()
    })
    let bar = t.semantic(@testing.by_role(Splitter, name="Resize"))
    assert_eq(bar.node.numeric_value(), Some(50.0))
    assert_eq(bar.node.orientation(), Some(Vertical))
    t.semantic_increment(@testing.by_role(Splitter, name="Resize"))
    assert_eq(ratio.ratio(), 0.55)
    t.semantic_decrement(@testing.by_role(Splitter, name="Resize"))
    t.semantic_decrement(@testing.by_role(Splitter, name="Resize"))
    assert_eq(ratio.ratio(), 0.45)
    // 总宽 293、最小 100：比例不会小于 100/293
    for _ in 0..<10 {
      t.semantic_decrement(@testing.by_role(Splitter, name="Resize"))
    }
    assert_true(ratio.ratio() >= 100.0 / 293.0 - 0.001)
  })
}

///|
/// 动作被拒绝（节点不支持、已禁用、没有元素处理）时为真。
fn rejected(f : () -> Unit raise) -> Bool {
  try {
    f()
    false
  } catch {
    _ => true
  }
}
