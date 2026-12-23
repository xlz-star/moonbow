// 表单的测试：移植自 gpui-kit `form/tests.rs`（排版：标签位置与分栏无关、页脚、隐藏字段、
// 缩进、错误取代说明），再加校验、提交和与输入框组合（真实的输入路径：输入文字、Tab 离开
// 输入框、回车提交）。

///|
fn bounds_of(t : @testing.Tester, id : String) -> @scene.Bounds raise {
  t.one(@testing.by_id(id)).node.bounds
}

///|
/// 三个字段：标签 40x20、控件撑满宽度 24 高。
fn sample_fields(count : Int32) -> Array[@kit.FormField] {
  Array::makei(count, i => {
    @kit.FormField::new("f\{i}")
    .label(@ui.div().id("label-\{i}").w(40.0).h(20.0))
    .child(@ui.div().id("control-\{i}").w_full().h(24.0))
  })
}

///|
test "表单排版：标签在上还是在左不影响分栏——两栏时第一、二个控件同一行，第三个在下面；标签位置随排布" {
  let widths : Array[Float] = [360.0, 800.0]
  for width in widths {
    for vertical in [true, false] {
      kit_run(width~, height=300.0, t => {
        t.mount_element(() => {
          @ui.div()
          .w(width)
          .child(
            @kit.Form::new()
            .label_layout(if vertical { Vertical } else { Horizontal })
            .columns(2)
            .label_width(80.0)
            .children(sample_fields(3)),
          )
          .into_any()
        })
        let c0 = bounds_of(t, "control-0")
        let c1 = bounds_of(t, "control-1")
        let c2 = bounds_of(t, "control-2")
        let l0 = bounds_of(t, "label-0")
        assert_eq(c0.y, c1.y)
        assert_true(c1.x > c0.x + c0.width)
        assert_eq(c0.x, c2.x)
        assert_true(c2.y > c0.y + c0.height)
        if vertical {
          assert_eq(l0.x, c0.x)
          assert_true(l0.y + l0.height <= c0.y)
        } else {
          assert_true(l0.x + l0.width <= c0.x)
        }
      })
    }
  }
}

///|
test "表单：页脚在所有字段之后，靠终点边；整行宽的页脚占满表单宽度；没有页脚就没有这一行" {
  let widths : Array[Float] = [360.0, 800.0]
  for width in widths {
    for full in [true, false] {
      kit_run(width~, height=300.0, t => {
        t.mount_element(() => {
          @ui.div()
          .id("form-container")
          .w(width)
          .child(
            @kit.Form::new()
            .columns(2)
            .children(sample_fields(3))
            .footer(
              @ui.div()
              .id("footer-content")
              .h(30.0)
              .w(if full { width } else { 80.0 }),
            ),
          )
          .into_any()
        })
        let form = bounds_of(t, "form-container")
        let footer = bounds_of(t, "footer-content")
        let last = bounds_of(t, "control-2")
        assert_true(footer.y > last.y + last.height)
        assert_eq(footer.x + footer.width, form.x + form.width)
        assert_true(footer.y + footer.height <= form.y + form.height)
        assert_eq(footer.width, if full { width } else { 80.0 })
      })
    }
  }
  kit_run(width=300.0, t => {
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(@kit.Form::new().children(sample_fields(1)))
      .into_any()
    })
    t.expect_none(@testing.by_id("footer-content"))
  })
}

///|
test "表单：追加样式生效（内边距移动控件）；不显示的字段不占位置，后面的字段补上来" {
  kit_run(width=400.0, t => {
    let build = (padded : Bool) => {
      let form = @kit.Form::new().children(sample_fields(2))
      if padded {
        form.refine(d => d.p(20.0)) |> ignore
      }
      t.mount_element(() => @ui.div().w(400.0).child(form).into_any())
    }
    build(false)
    let plain = bounds_of(t, "control-0")
    build(true)
    let padded = bounds_of(t, "control-0")
    assert_eq(padded.x - plain.x, 20.0)
    assert_eq(padded.y - plain.y, 20.0)
  })
  kit_run(width=400.0, t => {
    let build = (hide : Bool) => {
      t.mount_element(() => {
        @ui.div()
        .w(400.0)
        .child(
          @kit.Form::new().children(
            Array::makei(3, i => {
              @kit.FormField::new("f\{i}")
              .visible(!(hide && i == 1))
              .child(@ui.div().id("control-\{i}").w_full().h(20.0))
            }),
          ),
        )
        .into_any()
      })
    }
    build(false)
    let second_top = bounds_of(t, "control-1").y
    build(true)
    t.expect_none(@testing.by_id("control-1"))
    // 隐藏的字段不留空行
    assert_eq(bounds_of(t, "control-2").y, second_top)
  })
}

///|
test "表单：label_indent(false) 不影响设了标签的字段；没有标签的字段默认让出标签宽度，关掉后贴起点边" {
  kit_run(width=400.0, t => {
    t.mount_element(() => {
      @ui.div()
      .w(400.0)
      .child(
        @kit.Form::horizontal()
        .label_width(80.0)
        .child(
          @kit.FormField::new("a")
          .label(@ui.div().id("labeled").w(40.0).h(20.0))
          .label_indent(false)
          .child(@ui.div().id("c-labeled").w(40.0).h(20.0)),
        )
        .child(
          @kit.FormField::new("b")
          .label_indent(false)
          .child(@ui.div().id("c-flush").w(40.0).h(20.0)),
        )
        .child(
          @kit.FormField::new("c").child(
            @ui.div().id("c-indented").w(40.0).h(20.0),
          ),
        ),
      )
      .into_any()
    })
    let label = bounds_of(t, "labeled")
    let flush = bounds_of(t, "c-flush")
    let indented = bounds_of(t, "c-indented")
    assert_eq(label.x, flush.x)
    assert_true(indented.x > flush.x)
    assert_eq(indented.x - flush.x, 80.0 + 4.0)
  })
}

///|
test "表单字段：错误取代说明，用危险色、带图标；必填的标签后面有星号" {
  let build = (t : @testing.Tester, error : String?) => {
    t.mount_element(() => {
      @ui.div()
      .w(300.0)
      .child(
        @kit.Form::new().child(
          @kit.FormField::new("email")
          .label("邮箱")
          .required(true)
          .description("只用来回复你")
          .error(error)
          .child(@ui.div().w(100.0).h(20.0)),
        ),
      )
      .into_any()
    })
  }
  kit_run(width=300.0, t => {
    build(t, None)
    t.expect_one(@testing.by_text("只用来回复你"))
    t.expect_one(@testing.by_text("*"))
    t.expect_none(@testing.by_kind(Svg))
    build(t, Some("请输入有效的邮箱地址"))
    t.expect_none(@testing.by_text("只用来回复你"))
    let message = t.one(@testing.by_text("请输入有效的邮箱地址")).node
    // 红色，且小字对底色够 4.5:1
    let color = message.color.unwrap()
    assert_true(color.r > color.g && color.r > color.b)
    let background = @kit.Theme::global().colors.background
    assert_true(@testing.contrast_ratio(color, background) >= 4.5)
    // 错误带一个图标
    assert_eq(t.count(@testing.by_kind(Svg)), 1)
  })
}

///|
/// 字段显示给用户的错误，按中文取文字。
fn zh_error(
  state : @ui.Entity[@kit.FormState],
  app : @ui.App,
  name : String,
) -> String? {
  state.read(app).error(name).map(error => error.text(@i18n.Locale::of("zh")))
}

///|
test "校验规则：必填、长度、邮箱、数字、范围、自定义；空值除必填外都通过" {
  let check = (rule : @kit.FormRule, value : String) => {
    kit_eval(t => {
      let state = t
        .app()
        .new_entity(cx => {
          @kit.FormState::new(cx).with_field("x", value~, rules=[rule])
        })
      t.update(state, (s, cx) => ignore(s.validate(cx)))
      zh_error(state, t.app(), "x")
    })
  }
  assert_eq(check(@kit.FormRule::required(), ""), Some("此项必填"))
  assert_eq(check(@kit.FormRule::required(), "   "), Some("此项必填"))
  assert_eq(
    check(@kit.FormRule::required(message="填一下"), ""),
    Some("填一下"),
  )
  assert_eq(check(@kit.FormRule::required(), "a"), None)
  assert_eq(
    check(@kit.FormRule::min_length(3), "ab"),
    Some("至少需要 3 个字符"),
  )
  assert_eq(check(@kit.FormRule::min_length(3), "张三丰"), None)
  assert_eq(check(@kit.FormRule::min_length(3), ""), None)
  assert_eq(
    check(@kit.FormRule::max_length(2), "张三丰"),
    Some("最多 2 个字符"),
  )
  assert_eq(check(@kit.FormRule::max_length(3), "张三丰"), None)
  assert_eq(check(@kit.FormRule::email(), "a@b.co"), None)
  assert_eq(check(@kit.FormRule::email(), ""), None)
  for bad in ["a", "a@", "@b.co", "a@b", "a@@b.co", "a b@c.co", "a@.co", "a@b."] {
    assert_eq(
      check(@kit.FormRule::email(), bad),
      Some("请输入有效的邮箱地址"),
    )
  }
  assert_eq(check(@kit.FormRule::number(), "12.5"), None)
  assert_eq(check(@kit.FormRule::number(), "abc"), Some("请输入数字"))
  assert_eq(check(@kit.FormRule::min_value(10.0), "9"), Some("不能小于 10"))
  assert_eq(check(@kit.FormRule::min_value(10.0), "10"), None)
  assert_eq(
    check(@kit.FormRule::max_value(10.0), "11"),
    Some("不能大于 10"),
  )
  assert_eq(check(@kit.FormRule::max_value(10.0), "abc"), None)
  assert_eq(check(@kit.FormRule::accepted(), "false"), Some("此项必填"))
  assert_eq(check(@kit.FormRule::accepted(), "true"), None)
  assert_eq(
    check(
      @kit.FormRule::matches(v => v.has_prefix("A"), message="要以 A 开头"),
      "B",
    ),
    Some("要以 A 开头"),
  )
  assert_eq(
    check(
      @kit.FormRule::custom(v => {
        if v == "x" {
          Some("不能是 x")
        } else {
          None
        }
      }),
      "x",
    ),
    Some("不能是 x"),
  )
}

///|
test "校验规则：按顺序检查，第一条不通过的给出错误；跨字段的规则能读别的字段（确认密码）" {
  kit_run(t => {
    let state = t
      .app()
      .new_entity(cx => {
        @kit.FormState::new(cx)
        .with_field("pwd", rules=[
          @kit.FormRule::required(),
          @kit.FormRule::min_length(6),
        ])
        .with_field("again", rules=[
          @kit.FormRule::custom_with((value, read) => {
            if value == read("pwd") {
              None
            } else {
              Some("两次输入不一致")
            }
          }),
        ])
      })
    t.update(state, (s, cx) => {
      s.set_value("pwd", "abc", cx)
      s.set_value("again", "abcdef", cx)
    })
    // 没碰过、没提交过：不显示错误
    assert_eq(state.read(t.app()).error("pwd"), None)
    assert_eq(state.read(t.app()).error("again"), None)
    t.update(state, (s, cx) => ignore(s.validate(cx)))
    assert_eq(state.read(t.app()).error("pwd"), Some(MinLength(6)))
    assert_eq(
      state.read(t.app()).error("again"),
      Some(Message("两次输入不一致")),
    )
    // 改密码：确认密码的错误跟着重新判断
    t.update(state, (s, cx) => s.set_value("pwd", "abcdef", cx))
    assert_eq(state.read(t.app()).error("pwd"), None)
    assert_eq(state.read(t.app()).error("again"), None)
    assert_true(state.read(t.app()).is_valid())
  })
}

///|
/// 一个带输入框的登录表单：邮箱、密码、同意条款（开关由测试直接设值）。
priv struct FormHarness {
  state : @ui.Entity[@kit.FormState]
  name : @ui.Entity[@ui.TextInput]
  events : Array[@kit.FormEvent]
  subs : Array[@ui.Subscription]
}

///|
fn form_harness(t : @testing.Tester) -> FormHarness {
  // 下面按中文断言内置错误文字
  t.app().set_locale(@i18n.Locale::of("zh"))
  let state = t
    .app()
    .new_entity(cx => {
      @kit.FormState::new(cx)
      .with_field("name", rules=[
        @kit.FormRule::required(),
        @kit.FormRule::min_length(2),
      ])
      .with_field("email", rules=[
        @kit.FormRule::required(),
        @kit.FormRule::email(),
      ])
    })
  let name = t.update(state, (s, cx) => {
    s.new_input("name", t.window(), cx, placeholder="名字")
  })
  let email = t.update(state, (s, cx) => {
    s.new_input("email", t.window(), cx, placeholder="邮箱")
  })
  let events = []
  let subs = [
    state.read(t.app()).events().subscribe((event, _) => events.push(event)),
  ]
  t.mount_element(() => {
    let form = state.read(t.app())
    @ui.div()
    .w(300.0)
    .child(
      @kit.Form::new()
      .state(state)
      .child(form.field("name").label("名字").child(name))
      .child(
        form
        .field("email")
        .label("邮箱")
        .description("只用来回复")
        .child(email),
      )
      .footer(
        @kit.Button::new("save")
        .label("保存")
        .on_click((window, app) => {
          state.update(app, (s, cx) => ignore(s.submit(window, cx)))
        }),
      ),
    )
    .into_any()
  })
  ignore(email)
  { state, name, events, subs, }
}

///|
test "表单输入框：运行中切换主题，底色和文字跟着换，不用重新设外观" {
  kit_run(width=300.0, height=300.0, t => {
    let h = form_harness(t)
    let painted = (color : @scene.Rgba) => {
      t.window().scene().quads().iter().any(q => q.background == Solid(color))
    }
    t.update(h.name, (input, cx) => input.set_text("张三", cx))
    t.redraw()
    let light = @kit.input_style()
    assert_true(painted(light.background))
    @kit.Theme::change(Dark, t.app())
    t.redraw()
    let dark = @kit.input_style()
    assert_true(painted(dark.background))
    assert_false(painted(light.background))
    assert_eq(t.one(@testing.by_text("张三")).node.color, dark.text_color)
  })
}

///|
test "表单与输入框：输入时不提前报错；离开输入框（Tab）后才显示错误；改对了错误立刻消失" {
  kit_run(width=300.0, height=300.0, t => {
    let h = form_harness(t)
    // 邮箱字段一开始显示说明
    t.expect_one(@testing.by_text("只用来回复"))
    t.tap(@testing.by_kind(Input).at(0))
    t.type_text("A")
    t.redraw()
    // 只输入了一个字符，还没离开：没有错误
    t.expect_none(@testing.by_text("至少需要 2 个字符"))
    assert_eq(h.state.read(t.app()).value("name"), "A")
    t.press("tab")
    t.redraw()
    t.expect_one(@testing.by_text("至少需要 2 个字符"))
    // 回去改对（点进输入框会选中原有的文字，新输入替换它）
    t.tap(@testing.by_kind(Input).at(0))
    t.type_text("bc")
    t.redraw()
    t.expect_none(@testing.by_text("至少需要 2 个字符"))
    assert_eq(h.state.read(t.app()).value("name"), "bc")
    // 邮箱失去过焦点，已经显示必填错误
    t.expect_one(@testing.by_text("此项必填"))
    // 邮箱有了错误，说明被错误取代
    t.expect_none(@testing.by_text("只用来回复"))
  })
}

///|
test "表单提交：有无效字段时不提交、发 Invalid、全部错误可见、焦点到第一个无效输入框；改对后提交成功发 Submitted" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, width=300.0, height=300.0, t => {
      let h = form_harness(t)
      t.tap(@testing.by_id("save"))
      t.redraw()
      assert_eq(h.events, [Invalid(["name", "email"])])
      assert_true(h.state.read(t.app()).is_submitted())
      t.expect_one(@testing.by_text("此项必填").first())
      assert_eq(t.count(@testing.by_text("此项必填")), 2)
      // 焦点在第一个无效字段的输入框上
      t.type_text("张三")
      assert_eq(h.state.read(t.app()).value("name"), "张三")
      t.tap(@testing.by_kind(Input).at(1))
      t.type_text("zs@example.com")
      t.redraw()
      assert_eq(t.count(@testing.by_text("此项必填")), 0)
      h.events.clear()
      t.tap(@testing.by_id("save"))
      assert_eq(h.events, [@kit.FormEvent::Submitted])
      assert_true(h.state.read(t.app()).is_valid())
      assert_eq(h.state.read(t.app()).values(), [
        ("name", "张三"),
        ("email", "zs@example.com"),
      ])
      ignore(h.subs)
    })
  }
}

///|
test "表单提交：焦点在表单里按回车提交（Form::state）；重置恢复初始值并清掉错误和输入框文字" {
  kit_run(width=300.0, height=300.0, t => {
    let h = form_harness(t)
    t.tap(@testing.by_kind(Input).at(0))
    t.press("enter")
    t.redraw()
    assert_true(h.events.contains(Invalid(["name", "email"])))
    t.type_text("张三")
    assert_true(h.state.read(t.app()).is_dirty())
    t.update(h.state, (s, cx) => s.reset(cx))
    t.redraw()
    assert_eq(h.state.read(t.app()).value("name"), "")
    assert_eq(h.name.read(t.app()).text(), "")
    assert_false(h.state.read(t.app()).is_dirty())
    assert_false(h.state.read(t.app()).is_submitted())
    t.expect_none(@testing.by_text("此项必填"))
  })
}

///|
test "表单：FormState::field 带上必填星号和可见的错误；布尔字段用 set_bool；输入框外部改值时字段跟着变" {
  kit_run(width=300.0, height=300.0, t => {
    let state = t
      .app()
      .new_entity(cx => {
        @kit.FormState::new(cx)
        .with_field("terms", value="false", rules=[
          @kit.FormRule::accepted(message="请先同意条款"),
        ])
        .with_field("note")
      })
    t.update(state, (s, cx) => s.set_bool("terms", true, cx))
    assert_true(state.read(t.app()).value_bool("terms"))
    t.mount_element(() => {
      let form = state.read(t.app())
      @ui.div()
      .w(300.0)
      .child(
        @kit.Form::new()
        .child(
          form
          .field("terms")
          .label("同意条款")
          .child(@kit.Checkbox::new("terms")),
        )
        .child(form.field("note").label("备注").child(@ui.div().h(20.0))),
      )
      .into_any()
    })
    // 有 accepted 规则的字段带星号，没有规则的不带
    assert_eq(t.count(@testing.by_text("*")), 1)
    t.update(state, (s, cx) => s.set_bool("terms", false, cx))
    t.update(state, (s, cx) => s.touch("terms", cx))
    t.redraw()
    t.expect_one(@testing.by_text("请先同意条款"))
    // 外部改输入框的文字，字段值同步
    let input = t.update(state, (s, cx) => s.new_input("note", t.window(), cx))
    t.update(input, (text, cx) => text.set_text("你好", cx))
    assert_eq(state.read(t.app()).value("note"), "你好")
    t.update(state, (s, cx) => s.set_value("note", "再见", cx))
    assert_eq(input.read(t.app()).text(), "再见")
  })
}

///|
test "表单：浅色、深色、两种方向下文字对比度不低于 4.5" {
  let results = @testing.variants(
    appearance=[Light, Dark],
    direction=[Ltr, Rtl],
    width=300.0,
    height=300.0,
    setup=kit_setup(),
    t => {
      t.mount_element(() => {
        @ui.div()
        .w(300.0)
        .child(
          @kit.Form::horizontal().child(
            @kit.FormField::new("e")
            .label("邮箱")
            .required(true)
            .error(Some("请输入有效的邮箱地址"))
            .child(@ui.div().h(20.0)),
          ),
        )
        .into_any()
      })
      t.expect_guideline(@testing.text_contrast(min_ratio=4.5))
    },
  )
  assert_eq(results.length(), 4)
}

///|
/// 登录表单加一个“重置”按钮，放在 `height` 高的滚动区里，上下各有 300 高的空白。
/// 整页可以横滑。
fn mount_reset_form(t : @testing.Tester, h : FormHarness) -> @ui.ScrollHandle {
  let scroll = @ui.ScrollHandle::new()
  t.mount_element(() => {
    @ui.div()
    .id("page")
    .size_full()
    .overflow_y_scroll(scroll)
    .on_pan((_, _, _) => (), axis=Horizontal)
    .child(
      @kit.v_flex()
      .child(@ui.div().h(300.0).flex_none())
      .child(
        @kit.Form::new()
        .state(h.state)
        .child(
          h.state.read(t.app()).field("name").label("名字").child(h.name),
        ),
      )
      .child(
        @kit.Button::new("reset")
        .label("重置")
        .on_click((_, app) => h.state.update(app, (s, cx) => s.reset(cx))),
      )
      .child(@ui.div().h(300.0).flex_none()),
    )
    .into_any()
  })
  scroll
}

///|
/// 输入框完整地露在 `height` 高的窗口里。
fn input_visible(t : @testing.Tester, height : Float) -> Bool raise {
  let b = t.one(@testing.by_kind(Input).at(0)).node.bounds
  b.y >= 0.0 && b.bottom() <= height
}

///|
test "表单重置：按下和松开在同一帧（触屏轻点）时，输入框先失焦再重置，不留下必填错误" {
  for input in [@testing.InputMode::Touch, Mouse] {
    kit_run(width=300.0, height=500.0, input~, t => {
      let h = form_harness(t)
      mount_reset_form(t, h) |> ignore
      t.tap(@testing.by_kind(Input).at(0))
      t.tap(@testing.by_text("重置"))
      t.redraw()
      t.expect_none(@testing.by_text("此项必填"))
      assert_eq(h.state.read(t.app()).error("name"), None)
    })
  }
}

///|
test "软键盘：视口变矮时正在输入的框滚进可见区；用户自己滚走后不拉回来，继续打字才回来" {
  kit_run(width=300.0, height=500.0, t => {
    let h = form_harness(t)
    let scroll = mount_reset_form(t, h)
    t.tap(@testing.by_kind(Input).at(0))
    // 键盘动画：视口分几次变矮
    for height in [(420.0 : Float), 330.0, 200.0] {
      t.resize(300.0, height)
      t.redraw()
      assert_true(input_visible(t, height))
    }
    // 用户滚走：视口再变矮也不动
    scroll.scroll_to(0.0)
    t.redraw()
    assert_false(input_visible(t, 200.0))
    t.resize(300.0, 180.0)
    t.redraw()
    assert_eq(scroll.offset(), 0.0)
    // 继续打字：回到输入框
    t.type_text("张")
    t.redraw()
    assert_true(input_visible(t, 180.0))
    // 键盘收起：不动
    let offset = scroll.offset()
    t.resize(300.0, 500.0)
    t.redraw()
    assert_eq(scroll.offset(), offset.min(scroll.max_offset()))
  })
}

///|
test "软键盘弹起途中手指在拖动：听手指的，不来回拉；内容拖不动、抬手后视口再变矮照常露出来" {
  // 移动端宿主的两条滚动入口
  for touch_entry in [false, true] {
    kit_run(width=300.0, height=500.0, input=Touch, t => {
      let h = form_harness(t)
      let scroll = mount_reset_form(t, h)
      let window = t.window()
      let finger = (phase : @ui.TouchPhase, dy : Float) => {
        let event : @ui.ScrollWheelEvent = {
          position: { x: 100.0, y: 100.0, },
          delta_x: 0.0,
          delta_y: dy,
          modifiers: @ui.Modifiers::none(),
          precise: true,
          touch_phase: phase,
        }
        if touch_entry {
          window.dispatch_touch_scroll(event) |> ignore
        } else {
          window.dispatch_mouse_event(ScrollWheel(event))
        }
      }
      let shrink = (height : Float) => {
        t.resize(300.0, height)
        t.redraw()
        scroll.offset()
      }
      t.tap(@testing.by_kind(Input).at(0))
      // 页面在顶部，往下拖拖不动内容：键盘弹起照常露出输入框
      finger(Started, 0.0)
      finger(Moved, 30.0)
      assert_eq(shrink(420.0), 0.0)
      finger(Moved, 30.0)
      assert_true(shrink(340.0) > 0.0)
      assert_true(input_visible(t, 340.0))
      finger(Ended, 0.0)
      let start = shrink(330.0)
      assert_true(start > 0.0)
      // 按着往下拖：每一帧只跟着手指走，光标一直看得见
      finger(Started, 0.0)
      finger(Moved, 4.0)
      assert_eq(shrink(328.0), start - 4.0)
      finger(Moved, 4.0)
      assert_eq(shrink(326.0), start - 8.0)
      // 按着不动也不拉
      assert_eq(shrink(325.0), start - 8.0)
      finger(Ended, 0.0)
      // 惯性：这一帧滚过
      if !touch_entry {
        finger(Moved, 1.0)
        assert_eq(shrink(324.0), start - 9.0)
      }
      // 停下以后键盘还在往上
      assert_true(shrink(322.0) > start)
      assert_true(input_visible(t, 322.0))
    })
  }
}

///|
test "软键盘弹起途中横滑接管了触摸：宿主发不出滚动结束，之后视口再变矮照常露出输入框" {
  kit_run(width=300.0, height=500.0, input=Touch, t => {
    let h = form_harness(t)
    let scroll = mount_reset_form(t, h)
    let finger = (phase : @ui.TouchPhase, dy : Float) => {
      t
      .window()
      .dispatch_scroll({
        position: { x: 100.0, y: 100.0, },
        delta_x: 0.0,
        delta_y: dy,
        modifiers: @ui.Modifiers::none(),
        precise: true,
        touch_phase: phase,
      })
      |> ignore
    }
    let shrink = (height : Float) => {
      t.resize(300.0, height)
      t.redraw()
      scroll.offset()
    }
    t.tap(@testing.by_kind(Input).at(0))
    let start = shrink(330.0)
    assert_true(start > 0.0)
    // 系统的滚动阈值比 `pan_slop` 小：页面先跟着动了一点，横滑才接管
    let touches = t.start_touches([{ x: 100.0, y: 100.0, }])
    finger(Started, 0.0)
    finger(Moved, 2.0)
    assert_eq(shrink(328.0), start - 2.0)
    touches.move_to(0, { x: 130.0, y: 102.0, })
    assert_true(touches.claimed())
    touches.up(0)
    assert_true(shrink(300.0) > start)
    assert_true(input_visible(t, 300.0))
  })
}

///|
test "焦点移到看不见的输入框：滚到可见；没有输入框获得焦点时，视口变矮不滚动" {
  kit_run(width=300.0, height=200.0, t => {
    let h = form_harness(t)
    let scroll = mount_reset_form(t, h)
    t.resize(300.0, 180.0)
    t.redraw()
    assert_eq(scroll.offset(), 0.0)
    t.press("tab")
    t.redraw()
    assert_true(h.name.read(t.app()).focus_handle().is_focused(t.window()))
    assert_true(input_visible(t, 180.0))
  })
}

///|
test "键盘开着时转屏：视口变高但变窄，内容折行把输入框推下去，仍滚到可见；用户滚走后不拉回来" {
  for scrolled_away in [false, true] {
    kit_run(width=800.0, height=200.0, t => {
      let h = form_harness(t)
      let scroll = @ui.ScrollHandle::new()
      t.mount_element(() => {
        // 800 宽时排一行，300 宽时排三行
        let blocks = @kit.h_flex().flex_wrap()
        for _ in 0..<8 {
          blocks.child(@ui.div().w(100.0).h(100.0).flex_none()) |> ignore
        }
        @ui.div()
        .id("page")
        .size_full()
        .overflow_y_scroll(scroll)
        .child(
          @kit.v_flex()
          .child(blocks)
          .child(h.name)
          .child(@ui.div().h(300.0).flex_none()),
        )
        .into_any()
      })
      t.tap(@testing.by_kind(Input).at(0))
      assert_true(input_visible(t, 200.0))
      if scrolled_away {
        scroll.scroll_to(300.0)
        t.redraw()
        assert_false(input_visible(t, 200.0))
      }
      let offset = scroll.offset()
      t.resize(300.0, 260.0)
      t.redraw()
      if scrolled_away {
        assert_eq(scroll.offset(), offset)
      } else {
        assert_true(input_visible(t, 260.0))
      }
    })
  }
}
