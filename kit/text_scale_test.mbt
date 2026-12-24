// 文字放大后的组件：逐个组件画一遍，文字不超出控件、不被裁、不互相重叠；虚拟列表、表格和树
// 的行高跟着变，运行中改倍数时看着的内容不动。
//
// 用方块测试字体：每个字符 1em 见方，文字的尺寸只取决于字号。

///|
/// 检查一个界面里的文字时的例外。
priv enum ScaleRule {
  /// 每一段文字都放大，并且在每一层祖先里
  Strict
  /// 只要求在直接的父元素里：角标伸到被标的内容外面
  Parent
  /// 有弹出面板：面板挂在触发它的元素下面、画在它外面，里面的文字只要求在面板里；面板里的
  /// 列表放不下时滚动，被滚动容器裁掉的不算
  Popup
  /// 设了倍数上限，不要求放大到满倍数
  Capped
}

///|
/// 界面里每一段文字的内容和位置。
fn scale_texts(t : @testing.Tester) -> Array[@testing.Element] {
  t.all(@testing.by_predicate("文字", n => n.text is Some(s) && s != ""))
}

///|
/// `inner` 在 `outer` 里，容许 `slack` 的取整误差。
fn scale_inside(
  inner : @scene.Bounds,
  outer : @scene.Bounds,
  slack~ : Float = 0.5,
) -> Bool {
  inner.x >= outer.x - slack &&
  inner.y >= outer.y - slack &&
  inner.right() <= outer.right() + slack &&
  inner.bottom() <= outer.bottom() + slack
}

///|
/// `e` 必须待在里面的最外层祖先的下标。
fn scale_outermost(e : @testing.Element, rule : ScaleRule) -> Int32 {
  match rule {
    Strict | Capped => 0
    Parent => e.ancestors.length() - 1
    Popup => {
      let surface = @kit.Theme::global().colors.popover
      for i = e.ancestors.length() - 1; i >= 0; i = i - 1 {
        if e.ancestors[i].background == Some(surface) {
          return i
        }
      }
      0
    }
  }
}

///|
/// 第 `outermost` 层祖先以内，裁掉了 `e` 的最里层滚动容器的下标。
fn scale_scrolled(e : @testing.Element, outermost : Int32) -> Int32? {
  for i = e.ancestors.length() - 1; i >= outermost; i = i - 1 {
    if e.ancestors[i].scrollable {
      return if scale_inside(e.node.bounds, e.ancestors[i].bounds) {
        None
      } else {
        Some(i)
      }
    }
  }
  None
}

///|
/// 检查当前画面：每段文字完整可见、不超出它的各层祖先、不与别的文字重叠，字形的上下也没有
/// 被裁（左右不查：输入框里放不下的文字本来就横向滚动）。
fn scale_check(
  t : @testing.Tester,
  name : String,
  rule : ScaleRule,
) -> Unit raise {
  let texts = scale_texts(t)
  if texts.is_empty() {
    fail("\{name}：没有文字")
  }
  for e in texts {
    let label = "\{name} 的 \{e.node.text.unwrap()} \{@debug.to_string(e.node.bounds)}"
    let mut outermost = scale_outermost(e, rule)
    if rule is Popup && scale_scrolled(e, outermost) is Some(i) {
      outermost = i + 1
    } else {
      guard e.node.visible is Some(visible) else {
        fail("\{label}：看不见")
      }
      if !scale_inside(e.node.bounds, visible) {
        fail("\{label}：被裁成 \{@debug.to_string(visible)}")
      }
    }
    for i in outermost..<e.ancestors.length() {
      let outer = e.ancestors[i]
      // 宽或高是 0 的是定位用的外壳
      if outer.bounds.width > 0.0 &&
        outer.bounds.height > 0.0 &&
        !scale_inside(e.node.bounds, outer.bounds) {
        fail(
          "\{label}：超出 \{@debug.to_string(outer.id)} \{@debug.to_string(outer.bounds)}",
        )
      }
    }
  }
  for i in 0..<texts.length() {
    for j in (i + 1)..<texts.length() {
      let a = texts[i].node
      let b = texts[j].node
      let width = a.bounds.right().min(b.bounds.right()) -
        a.bounds.x.max(b.bounds.x)
      let height = a.bounds.bottom().min(b.bounds.bottom()) -
        a.bounds.y.max(b.bounds.y)
      if width > 1.0 && height > 1.0 {
        fail(
          "\{name}：\{a.text.unwrap()} \{@debug.to_string(a.bounds)} 和 \{b.text.unwrap()} \{@debug.to_string(b.bounds)} 重叠",
        )
      }
    }
  }
  let scrollers = if rule is Popup {
    t
    .all(@testing.by_predicate("滚动容器", n => n.scrollable))
    .map(e => e.node.bounds)
  } else {
    []
  }
  for sprite in t.window().scene().sprites() {
    let glyph = sprite.bounds
    let mask = sprite.content_mask.bounds
    // 字形图块四周有一像素的抗锯齿边
    let above = glyph.y < mask.y - 1.0 &&
      !scrollers.any(b => (b.y - mask.y).abs() <= 1.0)
    let below = glyph.bottom() > mask.bottom() + 1.0 &&
      !scrollers.any(b => (b.bottom() - mask.bottom()).abs() <= 1.0)
    if above || below {
      fail(
        "\{name}：字形 \{@debug.to_string(glyph)} 被裁成 \{@debug.to_string(mask)}",
      )
    }
  }
}

///|
/// 在 `scales`（默认 1.3 和 2.0 倍）下画出 `mount` 的界面，检查文字；和 1 倍时比，每段文字
/// 都要变大。
/// `text_scale` 从一开始就设好，和运行中从 1 倍改过去两种情况都检查。
fn scale_walk(
  name : String,
  mount : (@testing.Tester) -> Unit raise,
  rule~ : ScaleRule = Strict,
  width~ : Float = 1000.0,
  height~ : Float = 1000.0,
  scales~ : Array[Float] = [1.3, 2.0],
) -> Unit raise {
  for scale in scales {
    for live in [false, true] {
      let before : Ref[Array[(String, Float)]] = Ref([])
      kit_run(width~, height~, t => {
        t.allow_pending()
        mount(t)
        t.redraw()
        before.val = scale_texts(t).map(e => {
          (e.node.text.unwrap(), e.node.bounds.height)
        })
        if live {
          t.set_text_scale(scale)
          t.redraw()
          scale_check(t, "\{name}（改到 \{scale} 倍）", rule)
        }
      })
      if live {
        continue
      }
      kit_run(width~, height~, t => {
        t.allow_pending()
        t.set_text_scale(scale)
        mount(t)
        t.redraw()
        scale_check(t, "\{name}（\{scale} 倍）", rule)
        if rule is Capped {
          return
        }
        let after = scale_texts(t).map(e => {
          (e.node.text.unwrap(), e.node.bounds.height)
        })
        assert_eq(after.map(e => e.0), before.val.map(e => e.0))
        for i, entry in after {
          if entry.1 < before.val[i].1 + 1.0 {
            fail(
              "\{name}：\{entry.0} 在 \{scale} 倍下没有变大（\{before.val[i].1} 到 \{entry.1}）",
            )
          }
        }
      })
    }
  }
}

///|
/// 同 `scale_walk`，只画一个元素：放在横竖都不拉伸它的容器里。
fn scale_walk_element(
  name : String,
  build : (@testing.Tester) -> @ui.AnyElement,
  rule~ : ScaleRule = Strict,
) -> Unit raise {
  scale_walk(name, rule~, t => {
    t.mount_element(() => {
      @kit.v_flex().items_start().p(20.0).gap(8.0).child(build(t)).into_any()
    })
  })
}

///|
let scale_sizes : Array[@kit.Size] = [XSmall, Small, Medium, Large]

///|
/// 四档尺寸竖着排。
fn scale_each_size(build : (@kit.Size) -> @ui.AnyElement) -> @ui.AnyElement {
  let column = @kit.v_flex().items_start().gap(8.0)
  for size in scale_sizes {
    column.child(build(size)) |> ignore
  }
  column.into_any()
}

///|
test "文字放大：按钮、按钮组、带箭头的按钮、切换按钮、工具栏" {
  scale_walk_element("按钮", _ => {
    scale_each_size(size => {
      @kit.h_flex()
      .gap(8.0)
      .child(@kit.Button::new("text").label("保存").with_size(size))
      .child(
        @kit.Button::new("icon").icon(Copy).label("复制").with_size(size),
      )
      .child(@kit.Button::new("link").label("链接").link().with_size(size))
      .into_any()
    })
  })
  scale_walk_element("按钮组", _ => {
    scale_each_size(size => {
      @kit.ButtonGroup::new("group")
      .child(@kit.Button::new("a").label("左"))
      .child(@kit.Button::new("b").icon(Copy))
      .child(@kit.Button::new("c").label("右"))
      .with_size(size)
      |> @ui.IntoElement::into_any
    })
  })
  scale_walk_element("下拉按钮", _ => {
    scale_each_size(size => {
      @kit.DropdownButton::new("drop")
      .button(@kit.Button::new("main").label("发布"))
      .dropdown_menu((menu, _, _) => menu)
      .with_size(size)
      |> @ui.IntoElement::into_any
    })
  })
  scale_walk_element("切换按钮", _ => {
    scale_each_size(size => {
      @kit.h_flex()
      .gap(8.0)
      .child(@kit.Toggle::new("t").label("粗体").with_size(size))
      .child(
        @kit.ToggleGroup::new("g")
        .segmented()
        .child(@kit.Toggle::new("l").label("左"))
        .child(@kit.Toggle::new("c").icon(Copy))
        .with_size(size),
      )
      .into_any()
    })
  })
  scale_walk_element("工具栏", _ => {
    @kit.Toolbar::new("bar")
    .child(@kit.Button::new("a").label("打开"))
    .child(@kit.Button::new("b").icon(Copy))
    .content(
      @kit.ToolbarGroup::new("g").child(@kit.Toggle::new("t").label("粗体")),
    )
    |> @ui.IntoElement::into_any
  })
}

///|
test "文字放大：复选框、单选框、开关、标签、徽标、按键、提示条" {
  scale_walk_element("复选框", _ => {
    scale_each_size(size => {
      @kit.Checkbox::new("c").label("记住我").checked(true).with_size(size)
      |> @ui.IntoElement::into_any
    })
  })
  scale_walk_element("单选框", _ => {
    @kit.RadioGroup::horizontal("r")
    .child(@kit.Radio::new("a").label("每天"))
    .child(@kit.Radio::new("b").label("每周").large())
    .selected_index(Some(0))
    |> @ui.IntoElement::into_any
  })
  scale_walk_element("开关", _ => {
    scale_each_size(size => {
      @kit.Switch::new("s").label("通知").with_size(size)
      |> @ui.IntoElement::into_any
    })
  })
  scale_walk_element("标签", _ => {
    scale_each_size(size => {
      @kit.Tag::new().primary().with_size(size).child("稳定版")
      |> @ui.IntoElement::into_any
    })
  })
  scale_walk_element("角标", rule=Parent, _ => {
    @kit.Badge::new()
    .count(120)
    .child(@kit.Button::new("inbox").icon(Inbox).large())
    |> @ui.IntoElement::into_any
  })
  scale_walk_element("头像", rule=Capped, _ => {
    @kit.h_flex()
    .child(@kit.Avatar::new().name("艾").small())
    .child(@kit.Avatar::new().name("艾"))
    .child(@kit.Avatar::new().name("艾").large())
    .into_any()
  })
  scale_walk_element("按键提示", _ => {
    @kit.Kbd::parse("cmd-shift-p") |> @ui.IntoElement::into_any
  })
  scale_walk_element("提示条", _ => {
    scale_each_size(size => {
      @ui.div()
      .w(600.0)
      .child(
        @kit.Alert::info("a", "磁盘空间不足，请清理以后再试")
        .title("提醒")
        .on_close((_, _, _) => ())
        .with_size(size),
      )
      .into_any()
    })
  })
}

///|
test "文字放大：标签页的每种样式和尺寸、分页、步骤条、面包屑、折叠面板、描述列表" {
  for
    variant in [
      @kit.TabVariant::Tab,
      Outline,
      Pill,
      Segmented,
      Underline,
      Folder,
    ] {
    scale_walk_element("标签页 \{@debug.to_string(variant)}", _ => {
      scale_each_size(size => {
        @kit.TabBar::new("bar-\{size.as_str()}")
        .with_variant(variant)
        .with_size(size)
        .child(@kit.Tab::new("首页"))
        .child(@kit.Tab::new("设置").icon(Settings))
        .child(@kit.Tab::empty().icon(Copy))
        .selected_index(0)
        |> @ui.IntoElement::into_any
      })
    })
  }
  scale_walk_element("分页", _ => {
    @kit.v_flex()
    .items_start()
    .child(@kit.Pagination::new("p").total_pages(20).current_page(8))
    .child(@kit.Pagination::new("s").total_pages(9).current_page(9).small())
    .into_any()
  })
  scale_walk_element("步骤条", _ => {
    scale_each_size(size => {
      @ui.div()
      .w(900.0)
      .child(
        @kit.Stepper::new("s-\{size.as_str()}")
        .item(
          @kit.StepperItem::new().title("账号").description("登录信息"),
        )
        .item(@kit.StepperItem::new().title("付款"))
        .with_size(size),
      )
      .into_any()
    })
  })
  scale_walk_element("面包屑", _ => crumbs([]))
  scale_walk_element("折叠面板", _ => {
    @ui.div()
    .w(600.0)
    .child(
      @kit.Accordion::new("a")
      .item(i => i.title("能退款吗").open(true).child("七天内可以"))
      .item(i => i.title("怎么联系")),
    )
    .into_any()
  })
  scale_walk_element("描述列表", _ => {
    @ui.div()
    .w(900.0)
    .child(
      @kit.DescriptionList::new()
      .item("名称", "报表", 1)
      .item("大小", "3 MB", 1)
      .item("说明", "第三季度的销售数据", 2),
    )
    .into_any()
  })
}

///|
test "文字放大：输入框、数字输入、时间输入、取色器、月历、表单" {
  scale_walk("输入框", t => {
    let make = (size : @kit.Size, multiline : Bool, text : String) => {
      let input = t
        .app()
        .new_entity(cx => {
          @ui.TextInput::new(
            cx,
            multiline~,
            placeholder="占位文字",
            style=@kit.input_style(size~),
          )
        })
      input.update(t.app(), (input, cx) => input.set_text(text, cx))
      input
    }
    let inputs = [
      ..scale_sizes.map(size => make(size, false, "内容")),
      make(Medium, false, ""),
      make(Medium, true, "第一行\n第二行"),
    ]
    let number = t
      .app()
      .new_entity(cx => @ui.TextInput::new(cx, placeholder="12"))
    let number = @kit.NumberInput::new("n", number, (_, _, _) => ())
    t.mount_element(() => {
      let column = @kit.v_flex().w(400.0).p(20.0).gap(8.0)
      for input in inputs {
        column.child(input) |> ignore
      }
      column
      .child(
        @ui.component(ScaleInWindow::{
          build: window => number.render(window).into_any(),
        }),
      )
      .into_any()
    })
  })
  scale_walk_element("时间输入", _ => {
    @kit.v_flex()
    .items_start()
    .gap(8.0)
    .child(@kit.TimeField::new("t").value(hms(9, 30, 0)))
    .child(@kit.TimeField::new("s").value(hms(9, 30, 0)).small())
    .child(@kit.TimeField::new("l").value(hms(9, 30, 0)).large())
    .into_any()
  })
  scale_walk("时间面板", t => {
    t.mount_element(() => picker_demo([]))
    t.tap(@testing.by_id("tp-open"))
    // 面板里的列要滚动，只看得见一部分格子：把列滚到头再检查没有意义，只检查尺寸
    let row = t.one(@testing.by_id("tp-hour-9")).node.bounds
    let label = t.one(
        @testing.by_text("09").descendant(of=@testing.by_id("tp-hour-9")),
      ).node.bounds
    assert_true(scale_inside(label, row))
    t.press("escape")
  })
  scale_walk_element("取色器", _ => {
    scale_each_size(size => {
      @kit.ColorPicker::new("c-\{size.as_str()}")
      .label("填充色")
      .with_size(size)
      .into_any()
    })
  })
  // 列宽由调用方定，放不下的不再放大
  scale_walk_element("月历", rule=Capped, _ => {
    let picker = @kit.DatePicker::new("d", 20445, (_, _, _) => ())
    @kit.h_flex()
    .items_start()
    .gap(24.0)
    .child(
      @ui.component(ScaleInWindow::{
        build: window => {
          picker
          .render(320.0, 30.0, selected=20450, today=20445, window~)
          .into_any()
        },
      }),
    )
    .into_any()
  })
  scale_walk("表单", t => {
    form_harness(t) |> ignore
    t.tap(@testing.by_id("save"))
  })
}

///|
/// 在布局时才拿到窗口的内容。
priv struct ScaleInWindow {
  build : (@ui.Window) -> @ui.AnyElement
}

///|
impl @ui.RenderOnce for ScaleInWindow with fn render(self, window, _app) {
  (self.build)(window)
}

///|
test "文字放大：菜单、菜单栏、下拉框、组合框、命令面板的弹出内容" {
  scale_walk("弹出菜单", rule=Popup, t => {
    menu_show(t, menu_sample(t.window(), []), [])
  })
  scale_walk("菜单栏", rule=Popup, t => {
    let bar = @kit.AppMenuBar::new(t.app(), menu_bar_menus())
    t.mount_element(() => @kit.v_flex().items_start().child(bar).into_any())
    t.tap(@testing.by_text("文件"))
  })
  for searchable in [false, true] {
    scale_walk("下拉框", rule=Popup, t => {
      let rig = sel_rig(
        t,
        sel_items(["苹果", "香蕉", "樱桃"]),
        selected=Some(sel_path(0, 1)),
        searchable~,
        cleanable=true,
      )
      t.tap(sel_trigger_finder)
      sel_settle(rig)
      assert_true(sel_open(rig))
    })
  }
  scale_walk("组合框", rule=Popup, t => {
    let rig = cmb_rig(
      t,
      cmb_delegate(["甲", "乙", "丙"]),
      selected=[cmb_path(0)],
      multiple=true,
      searchable=true,
    )
    cmb_click_open(rig)
    cmb_settle(rig)
    assert_true(cmb_open(rig))
  })
  scale_walk("命令面板", rule=Popup, t => {
    command_harness(t, [], [], []) |> ignore
  })
}

///|
test "文字放大：列表、虚拟表格、静态表格、树、侧边栏、设置页" {
  scale_walk("表格", t => {
    let state = t
      .app()
      .new_entity(cx => {
        @kit.TableState::new(TableTestDelegate::new(4, table_columns(3)), cx)
      })
    t.mount(_ => TableHarness::{
      state,
      width: 700.0,
      height: 600.0,
      configure: table => table,
    })
    |> ignore
  })
  scale_walk_element("静态表格", _ => {
    scale_each_size(size => {
      @ui.div()
      .w(600.0)
      .child(
        @kit.Table::new()
        .with_size(size)
        .child(
          @kit.TableHeader::new().child(
            @kit.TableRow::new()
            .child(@kit.TableHead::new().child("名称"))
            .child(@kit.TableHead::new().text_right().child("数量")),
          ),
        )
        .child(
          @kit.TableBody::new().child(
            @kit.TableRow::new()
            .child(@kit.TableCell::new().child("苹果"))
            .child(@kit.TableCell::new().text_right().child("12")),
          ),
        ),
      )
      .into_any()
    })
  })
  scale_walk("树", t => tree_fixture(t, src_tree(), [], []) |> ignore)
  scale_walk("侧边栏", t => {
    t.mount_element(() => {
      @ui.div()
      .h(900.0)
      .child(
        @kit.Sidebar::new("nav")
        .header(@kit.SidebarHeader::new("team").child("团队"))
        .footer("页脚")
        .child(
          @kit.SidebarGroup::new("平台").child(
            @kit.SidebarMenu::new()
            .child(
              @kit.SidebarMenuItem::new("首页").icon(Folder).active(true),
            )
            .child(
              @kit.SidebarMenuItem::new("收件箱").icon(Inbox).badge("12"),
            )
            .child(
              @kit.SidebarMenuItem::new("文档")
              .id("docs")
              .children([
                @kit.SidebarMenuItem::new("指南"),
                @kit.SidebarMenuItem::new("参考"),
              ]),
            ),
          ),
        ),
      )
      .into_any()
    })
    t.tap(@testing.by_text("文档"))
  })
  scale_walk("设置页", t => {
    setting_mount(t, { ..setting_store(), language: 1, }) |> ignore
  })
}

///|
test "文字放大：对话框、警示对话框、通知、标题栏、状态栏、停靠面板" {
  scale_walk("对话框", t => {
    let view = t
      .app()
      .new_entity(cx => DialogTestApp::{
        clicks: Ref(0),
        focus_a: cx.focus_handle(),
        focus_b: cx.focus_handle(),
      })
    t.mount(_ => @kit.Root::from_view(view)) |> ignore
    @kit.open_dialog(t.window(), (dialog, _, _) => {
      dialog
      .title("重命名")
      .child("给文件起一个新名字")
      .footer(
        @kit.DialogFooter::new()
        .child(@kit.Button::new("cancel").label("取消"))
        .child(@kit.Button::new("ok").label("好")),
      )
    })
    |> ignore
  })
  scale_walk("警示对话框", t => {
    let view = t
      .app()
      .new_entity(cx => DialogTestApp::{
        clicks: Ref(0),
        focus_a: cx.focus_handle(),
        focus_b: cx.focus_handle(),
      })
    t.mount(_ => @kit.Root::from_view(view)) |> ignore
    @kit.open_alert_dialog(t.window(), (alert, _, _) => {
      alert
      .title("放弃修改？")
      .description("修改还没有保存。")
      .confirm()
    })
    |> ignore
  })
  scale_walk("通知", t => {
    let center = notif_mount(t)
    notif_push(
      t,
      center,
      @kit.Notification::info("已经保存")
      .title("报表")
      .action("撤销", (_, _) => ()),
    )
    |> ignore
  })
  scale_walk_element("标题栏", rule=Capped, _ => {
    @ui.div()
    .w(800.0)
    .child(
      @kit.TitleBar::new()
      .child("文档")
      .child(@kit.Button::new("b").label("共享").small()),
    )
    .into_any()
  })
  scale_walk_element("状态栏", _ => {
    @ui.div()
    .w(800.0)
    .child(@kit.StatusBar::new().left("第 1 行").right("UTF-8"))
    .into_any()
  })
  scale_walk("停靠面板", t => {
    let state = t.app().new_entity(@kit.DockState::new)
    t.update(state, (s, cx) => {
      for entry in [("a", "正文"), ("b", "预览"), ("c", "文件")] {
        let (id, title) = entry
        s.register(
          @kit.DockPanel::new(id, title, (_, _) => {
            @ui.div().child("\{title}内容").into_any()
          }),
        )
      }
      s.set_center(@kit.dock_tabs(["a", "b"]), cx)
      s.set_dock(Left, @kit.dock_tabs(["c"]), cx, size=300.0)
    })
    t.mount_element(() => @kit.DockArea::new("d", state).into_any())
  })
}

///|
test "文字放大：图标按钮、分隔线不变；只有图标的按钮和带文字的按钮在一组里一样高" {
  let measure = (scale : Float) => {
    kit_eval(t => {
      t.set_text_scale(scale)
      t.mount_element(() => {
        @kit.v_flex()
        .items_start()
        .child(@kit.Button::new("icon").icon(Copy))
        .child(
          @kit.ButtonGroup::new("group")
          .child(@kit.Button::new("a").label("A"))
          .child(@kit.Button::new("b").icon(Copy)),
        )
        .into_any()
      })
      ["icon", "a", "b"].map(id => t.one(@testing.by_id(id)).node.bounds.height)
    })
  }
  assert_eq(measure(1.0), [32.0, 32.0, 32.0])
  // 字号 14、行高 17.5：多占 17.5，取整 18
  assert_eq(measure(2.0), [32.0, 50.0, 50.0])
  // 缩小时控件不变矮，点按区域不缩小
  assert_eq(measure(0.85), [32.0, 32.0, 32.0])
}

///|
test "文字放大：表格和树的行高跟着变，运行中改倍数时顶上的行不动，点击落在画出来的行上" {
  kit_run(width=400.0, height=400.0, t => {
    let state = t
      .app()
      .new_entity(cx => {
        @kit.TableState::new(TableTestDelegate::new(100, table_columns(2)), cx)
      })
    t.mount(_ => TableHarness::{
      state,
      width: 400.0,
      height: 300.0,
      configure: table => table,
    })
    |> ignore
    t.scroll_at({ x: 100.0, y: 150.0, }, dy=32.0 * 20.0)
    t.redraw()
    let before = t.one(@testing.by_text("20:0")).node.bounds
    t.set_text_scale(2.0)
    t.redraw()
    let after = t.one(@testing.by_text("20:0")).node.bounds
    let next = t.one(@testing.by_text("21:0")).node.bounds
    // 中等尺寸：行高 32，文字行高 20
    assert_eq(next.y - after.y, 52.0)
    // 表头也长高 20；第 20 行仍然贴着表头
    assert_true((after.y - before.y - 20.0).abs() <= 1.0)
    t.tap(@testing.by_text("22:1"))
    assert_eq(t.read(state).selected_row(), Some(22))
    t.pump_and_settle()
  })
  kit_run(width=300.0, height=200.0, t => {
    let items = Array::makei(100, i => @kit.TreeItem::new("n\{i}", "node \{i}"))
    let state = tree_fixture(t, items, [], [])
    state.read(t.app()).scroll_to_item(40, Center)
    t.redraw()
    let first = scale_texts(t)[0].node.text
    t.set_text_scale(2.0)
    t.redraw()
    assert_eq(scale_texts(t)[0].node.text, first)
    let a = t.one(@testing.by_text("node 40")).node.bounds
    let b = t.one(@testing.by_text("node 41")).node.bounds
    assert_true(b.y - a.y > 40.0)
    t.tap(@testing.by_text("node 41"))
    assert_eq(state.read(t.app()).selected_index(), Some(41))
    t.pump_and_settle()
  })
}

///|
test "文字放大：高度按内容量的虚拟列表改倍数后重新量，看着的那一项不动" {
  kit_run(width=300.0, height=200.0, t => {
    let window = t.window()
    let probe = list_probe([100])
    let list = t
      .app()
      .new_entity(cx => @kit.ListState::new(ScaleRows::{ probe, }, window, cx))
    t.mount_element(() => {
      @ui.div().w(300.0).h(200.0).child(@kit.List::new(list)).into_any()
    })
    t.redraw()
    let height = () => {
      let texts = scale_texts(t)
      texts[1].node.bounds.y - texts[0].node.bounds.y
    }
    let base = height()
    t.scroll_at({ x: 100.0, y: 100.0, }, dy=base * 30.0)
    t.redraw()
    let first = scale_texts(t)[0].node.text
    assert_true(first != Some("第 0 行"))
    t.set_text_scale(2.0)
    t.redraw()
    assert_true(height() > base + 10.0)
    assert_eq(scale_texts(t)[0].node.text, first)
    t.pump_and_settle()
  })
}

///|
/// 行高由文字撑开的列表。
priv struct ScaleRows {
  probe : ListProbe
}

///|
impl @kit.ListDelegate for ScaleRows with fn items_count(self, section, _) {
  self.probe.counts[section]
}

///|
impl @kit.ListDelegate for ScaleRows with fn render_item(_, ix, _, _) {
  Some(@kit.ListRow::new(@kit.ListItem::new("row").child("第 \{ix.row} 行")))
}

///|
impl @kit.ListDelegate for ScaleRows with fn set_selected_index(_, _, _, _) {

}

///|
test "文字放大：图表的刻度、类别、中心文字和提示气泡互不重叠，不画到图表外面" {
  for scale in [1.3F, 2.0, 3.1] {
    let charts : Array[(String, () -> @ui.AnyElement)] = [
      ("c", () => chart_line_demo(None)),
      (
        "b",
        () => {
          @kit.Chart::bar("b")
          .categories(["1", "2", "3", "4", "5", "6"])
          .series(
            @kit.ChartSeries::new("s", [40.0, -20.0, 90.0, 10.0, 5.0, 60.0]),
          )
          .height(180.0)
          .into_any()
        },
      ),
      (
        "p",
        () => {
          @kit.PieChart::new("p")
          .slice(@kit.PieSlice::new("A", 75.0))
          .slice(@kit.PieSlice::new("B", 25.0))
          .donut(true)
          .center_label("合计")
          .height(240.0)
          .into_any()
        },
      ),
    ]
    for entry in charts {
      let (id, build) = entry
      kit_run(width=600.0, height=400.0, t => {
        t.set_text_scale(scale)
        t.mount_element(() => {
          @ui.div().p(20.0).w(600.0).child(build()).into_any()
        })
        t.redraw()
        let plot = t.one(@testing.by_id("\{id}-plot")).node.bounds
        // 曲线和扇形也是图块，按颜色只留文字
        let colors = @kit.Theme::global().colors
        let glyphs = t
          .window()
          .scene()
          .sprites()
          .to_owned()
          .filter(s => {
            s.color == colors.foreground || s.color == colors.muted_foreground
          })
          .map(s => s.bounds)
        assert_true(glyphs.length() > 0)
        for i, a in glyphs {
          if !scale_inside(a, plot, slack=1.5) {
            fail(
              "\{id}（\{scale} 倍）：\{@debug.to_string(a)} 画到 \{@debug.to_string(plot)} 外面",
            )
          }
          for j in (i + 1)..<glyphs.length() {
            let b = glyphs[j]
            // 同一行相邻的字形只有抗锯齿边相交
            if a.right().min(b.right()) - a.x.max(b.x) > 2.5 &&
              a.bottom().min(b.bottom()) - a.y.max(b.y) > 2.5 {
              fail(
                "\{id}（\{scale} 倍）：\{@debug.to_string(a)} 和 \{@debug.to_string(b)} 重叠",
              )
            }
          }
        }
      })
    }
    // 提示气泡：文字都在气泡里，气泡在窗口里
    kit_run(width=600.0, height=400.0, t => {
      t.set_text_scale(scale)
      t.mount_element(() => {
        @ui.div().p(20.0).w(600.0).child(chart_line_demo(None)).into_any()
      })
      t.hover_at(chart_center(t, "c"))
      t.redraw()
      let bubble = t.one(@testing.by_id("c-tooltip")).node.bounds
      if !scale_inside(bubble, @scene.Bounds::new(0, 0, 600, 400)) {
        fail(
          "\{scale} 倍下提示气泡 \{@debug.to_string(bubble)} 超出窗口",
        )
      }
      for e in scale_texts(t) {
        if !scale_inside(e.node.bounds, bubble) {
          fail(
            "\{scale} 倍下 \{e.node.text.unwrap()} \{@debug.to_string(e.node.bounds)} 超出提示气泡 \{@debug.to_string(bubble)}",
          )
        }
      }
      t.allow_pending()
    })
  }
}

///|
/// 手机滚动的组件多查一档：iOS 辅助功能字号最大是 3.1 倍。
let scroll_scales : Array[Float] = [1.3, 2.0, 3.1]

///|
/// 编号和文字都是 `id` 的一行，文字行高 20。
fn scale_row(id : String, height : Float) -> @ui.Div {
  @ui.div()
  .id(id)
  .w_full()
  .h(height)
  .flex_none()
  .flex_row()
  .items_center()
  .line_height(20.0)
  .child(id)
}

///|
/// 一行 `a`，右边是删除（带图标）和标记，左边是归档。内容会移开，字放在右端。
fn scale_swipe(
  swipes : @kit.SwipeActionsState,
  height : Float,
  content~ : String = "信",
  flag~ : String = "标记",
) -> @ui.AnyElement {
  @kit.SwipeActions::new(
    swipes,
    "a",
    @ui.div()
    .id("a-content")
    .w_full()
    .h(height)
    .flex_row()
    .items_center()
    .justify_end()
    .line_height(20.0)
    .child(content),
  )
  .trailing([
    @kit.SwipeAction::new("delete", "删除", (_, _, _) => ())
    .icon(Trash)
    .dismisses(),
    @kit.SwipeAction::new("flag", flag, (_, _, _) => ()),
  ])
  .leading([@kit.SwipeAction::new("archive", "归档", (_, _, _) => ())])
  |> @ui.IntoElement::into_any
}

///|
test "文字放大：侧滑按钮的字不超出按钮，行很矮时少放大一些" {
  for height in [44.0F, 80.0] {
    scale_walk(
      "侧滑按钮（行高 \{height}）",
      scales=scroll_scales,
      width=400.0,
      t => {
        let swipes = @kit.SwipeActionsState::new()
        t.mount_element(() => {
          scale_swipe(swipes, @kit.fit_text_height(t.window(), height, 20.0))
        })
        swipe(t, 20.0, -190.0, from=350.0)
        assert_eq(swipes.open_row(), Some("a"))
      },
    )
  }
  for dx in [-300.0F, 300.0] {
    // 手指按着，最靠边的操作占满整条。往右拖时内容的字移出窗口，不放字
    scale_walk(
      "拖过阈值的侧滑按钮（\{dx}）",
      scales=scroll_scales,
      width=400.0,
      t => {
        let swipes = @kit.SwipeActionsState::new()
        t.mount_element(() => {
          scale_swipe(
            swipes,
            @kit.fit_text_height(t.window(), 44.0, 20.0),
            content="",
          )
        })
        let finger = finger_down(t, 200.0 - dx / 2.0, 20.0)
        finger.move_by(dx.signum() * 10.0, 0.0)
        finger.drag(dx, 0.0)
      },
    )
  }
  scale_walk(
    "固定 30 高的行",
    scales=scroll_scales,
    rule=Capped,
    width=400.0,
    t => {
      let swipes = @kit.SwipeActionsState::new()
      t.mount_element(() => scale_swipe(swipes, 30.0, content=""))
      swipe(t, 15.0, -190.0, from=350.0)
      assert_eq(swipes.open_row(), Some("a"))
    },
  )
}

///|
/// 高 24 的指示器里放一行文字，下面是一行内容。
fn scale_refresh(
  refresh : @kit.PullRefreshState,
  scroll : @ui.ScrollHandle,
) -> @ui.AnyElement {
  @kit.PullRefresh::new(
    refresh,
    scroll,
    @ui.div()
    .size_full()
    .overflow_y_scroll(scroll)
    .child(@ui.div().id("body").child("第一行"))
    .into_any(),
  )
  .on_refresh((_, _) => ())
  .extents(24.0, 32.0)
  .indicator(_ => {
    @ui.div()
    .id("hint")
    .flex_row()
    .justify_center()
    .line_height(20.0)
    .child("正在刷新")
    .into_any()
  })
  |> @ui.IntoElement::into_any
}

///|
/// 展开 120、收起 40 的标题栏，加标签条和两行内容。
fn scale_nested(
  nested : @kit.NestedScrollState,
  scroll : @ui.ScrollHandle,
  window : @ui.Window,
  rows~ : Int32 = 2,
  pinned~ : Bool = true,
) -> @ui.AnyElement {
  let height = @kit.fit_text_height(window, 40.0, 20.0)
  let page = @kit.NestedScroll::new(
    nested,
    scroll,
    @ui.uniform_list(@ui.div().size_full(), scroll, rows, height, (a, b) => {
      Array::makei(b - a, i => scale_row("row-\{a + i}", height))
    }),
  ).header(
    @kit.fit_text_height(window, 120.0, 20.0),
    collapsed=height,
    pinned~,
    _ => {
      @ui.div()
      .id("header")
      .size_full()
      .flex_col()
      .justify_end()
      .line_height(20.0)
      .child("标题")
    },
  )
  @ui.div()
  .size_full()
  .flex_col()
  .child(page.bar(scale_row("bar", height)))
  .into_any()
}

///|
test "文字放大：下拉刷新的指示器、吸顶标题、可折叠标题栏、网格" {
  scale_walk("下拉刷新的指示器", scales=scroll_scales, t => {
    let refresh = @kit.PullRefreshState::new()
    let scroll = @ui.ScrollHandle::new()
    t.mount_element(() => scale_refresh(refresh, scroll))
    refresh.start(t.app())
  })
  scale_walk("行高不一的列表的吸顶标题", scales=scroll_scales, t => {
    let state = @ui.ListState::new(6)
    t.mount_element(() => {
      @ui.list(
        state,
        @ui.div().size_full().style(),
        i => @ui.div().w_full().py(8.0).child("第 \{i} 项"),
        sticky_headers=[0, 3],
      )
    })
  })
  scale_walk("等高列表的吸顶标题", scales=scroll_scales, t => {
    let scroll = @ui.ScrollHandle::new()
    t.mount_element(() => {
      let height = @kit.fit_text_height(t.window(), 40.0, 20.0)
      @ui.uniform_list(
        @ui.div().size_full(),
        scroll,
        6,
        height,
        (a, b) => Array::makei(b - a, i => scale_row("row-\{a + i}", height)),
        sticky_headers=[0, 3],
      )
    })
  })
  for scrolled in [0.0F, 40.0, 80.0] {
    scale_walk("标题栏收起 \{scrolled}", scales=scroll_scales, t => {
      let nested = @kit.NestedScrollState::new()
      let scroll = @ui.ScrollHandle::new()
      t.mount_element(() => scale_nested(nested, scroll, t.window()))
      t.redraw()
      assert_eq(@ui.ScrollTarget::scroll_content(nested, scrolled), scrolled)
    })
  }
  scale_walk("网格", scales=scroll_scales, t => {
    let state = @ui.GridState::new()
    t.mount_element(() => {
      @ui.uniform_grid(
        @ui.div().size_full(),
        state,
        8,
        Count(4),
        Fixed(@kit.fit_text_height(t.window(), 40.0, 20.0)),
        i => scale_row("c\{i}", @kit.fit_text_height(t.window(), 40.0, 20.0)),
      )
    })
  })
}

///|
test "运行中改倍数：吸顶标题停在原处，顶上的行和它滚出去的比例不变" {
  for varied in [true, false] {
    kit_run(width=300.0, height=200.0, t => {
      let state = @ui.ListState::new(50)
      let scroll = @ui.ScrollHandle::new()
      t.mount_element(() => {
        let height = @kit.fit_text_height(t.window(), 40.0, 20.0)
        let row = (i : Int32) => {
          scale_row(if i % 5 == 0 { "head-\{i}" } else { "row-\{i}" }, height)
        }
        let headers = Array::makei(10, g => g * 5)
        if varied {
          @ui.list(
            state,
            @ui.div().size_full().style(),
            row,
            sticky_headers=headers,
          )
        } else {
          @ui.uniform_list(
            @ui.div().size_full(),
            scroll,
            50,
            height,
            (a, b) => Array::makei(b - a, i => row(a + i)),
            sticky_headers=headers,
          )
        }
      })
      // 滚到第 12 行的一半：第 10 行的标题停在顶边
      if varied {
        state.scroll_to_item(12)
        state.scroll_by(20.0) |> ignore
      } else {
        scroll.scroll_to(500.0)
      }
      t.redraw()
      assert_eq((box_of(t, "head-10").y, box_of(t, "row-13").y), (0.0, 20.0))
      t.set_text_scale(2.0)
      t.redraw()
      let head = box_of(t, "head-10")
      assert_eq((head.y, head.height, box_of(t, "row-13").y), (0.0, 60.0, 30.0))
      assert_eq(t.count(@testing.by_id("head-10")), 1)
      t.set_text_scale(1.0)
      t.redraw()
      assert_eq((box_of(t, "head-10").y, box_of(t, "row-13").y), (0.0, 20.0))
      // 正被下一组推走一半
      if varied {
        state.scroll_to_item(14)
        state.scroll_by(20.0) |> ignore
      } else {
        scroll.scroll_to(580.0)
      }
      t.redraw()
      assert_eq((box_of(t, "head-10").y, box_of(t, "head-15").y), (-20.0, 20.0))
      t.set_text_scale(2.0)
      t.redraw()
      assert_eq((box_of(t, "head-10").y, box_of(t, "head-15").y), (-30.0, 30.0))
      t.pump_and_settle()
    })
  }
}

///|
test "运行中改倍数：展开的侧滑行仍然展开，内容让到新的按钮宽度；拖着时内容不离开手指" {
  kit_run(width=400.0, height=200.0, motion=true, t => {
    let swipes = @kit.SwipeActionsState::new()
    t.mount_element(() => {
      scale_swipe(
        swipes,
        @kit.fit_text_height(t.window(), 44.0, 20.0),
        flag="稍后提醒",
      )
    })
    let check = (width : Float) => {
      assert_eq(swipes.open_row(), Some("a"))
      let flag = box_of(t, "a-flag")
      let delete = box_of(t, "a-delete")
      assert_eq(content_x(t, "a"), -width)
      assert_eq((flag.x, flag.right()), (400.0 - width, delete.x))
      assert_eq(delete.right(), 400.0)
    }
    swipe(t, 20.0, -120.0, from=350.0)
    t.pump_and_settle()
    check(152.0)
    // 字号 24：4 个字加两边 16 是 112，两个字的仍是 76
    t.set_text_scale(2.0)
    check(188.0)
    t.set_text_scale(1.0)
    check(152.0)
    swipes.close(t.app())
    t.pump_and_settle()
    let finger = finger_down(t, 350.0, 20.0)
    finger.move_by(-10.0, 0.0)
    finger.drag(-60.0, 0.0)
    let x = content_x(t, "a")
    assert_true(x < -40.0)
    t.set_text_scale(2.0)
    assert_eq(content_x(t, "a"), x)
    finger.drag(-60.0, 0.0)
    assert_eq(content_x(t, "a"), x - 60.0)
    t.pump(ms=120.0)
    finger.up()
    t.pump_and_settle()
    check(188.0)
  })
}

///|
test "运行中改倍数：标题栏收起的进度不变，里面的列表仍停在原来那一行" {
  for pinned in [true, false] {
    kit_run(width=300.0, height=400.0, t => {
      let nested = @kit.NestedScrollState::new()
      let scroll = @ui.ScrollHandle::new()
      t.mount_element(() => {
        scale_nested(nested, scroll, t.window(), rows=50, pinned~)
      })
      t.redraw()
      @ui.ScrollTarget::scroll_content(nested, 40.0) |> ignore
      t.redraw()
      assert_eq((nested.progress(), box_of(t, "header").height), (0.5, 80.0))
      t.set_text_scale(2.0)
      t.redraw()
      assert_eq((nested.progress(), box_of(t, "header").height), (0.5, 100.0))
      assert_eq(box_of(t, "row-0").y, 160.0)
      t.set_text_scale(1.0)
      // 收到底，再把列表滚过 2.5 行
      let rest : Float = (if pinned { 40.0 } else { 80.0 }) + 100.0
      assert_eq(@ui.ScrollTarget::scroll_content(nested, rest), rest)
      t.redraw()
      let bar : Float = if pinned { 40.0 } else { 0.0 }
      assert_eq(
        (nested.progress(), box_of(t, "bar").y, box_of(t, "row-3").y),
        (1.0, bar, bar + 40.0 + 20.0),
      )
      t.set_text_scale(2.0)
      t.redraw()
      let bar = bar * 1.5
      assert_eq(
        (nested.progress(), box_of(t, "bar").y, box_of(t, "row-3").y),
        (1.0, bar, bar + 60.0 + 30.0),
      )
      t.pump_and_settle()
    })
  }
}

///|
test "运行中改倍数：格子变高、列数变少以后，网格的首个可见项仍在第一行" {
  for columns in ([Count(4), MinWidth(70.0)] : Array[@ui.GridColumns]) {
    kit_run(width=300.0, height=200.0, t => {
      let state = @ui.GridState::new()
      t.mount_element(() => {
        let scale = t.window().text_scale()
        let height = @kit.fit_text_height(t.window(), 40.0, 20.0)
        @ui.uniform_grid(
          @ui.div().size_full(),
          state,
          1000,
          match columns {
            MinWidth(width) => MinWidth(width * scale)
            Count(_) => columns
          },
          Fixed(height),
          i => scale_row("c\{i}", height),
          gap_y=8.0,
        )
      })
      state.scroll_to_item(400)
      t.redraw()
      assert_eq((state.columns(), state.first_visible()), (4, 400))
      t.set_text_scale(2.0)
      t.redraw()
      assert_eq(
        state.columns(),
        match columns {
          MinWidth(_) => 2
          Count(_) => 4
        },
      )
      assert_eq((state.first_visible(), box_of(t, "c400").y), (400, 0.0))
      t.set_text_scale(1.0)
      t.redraw()
      assert_eq((state.first_visible(), box_of(t, "c400").y), (400, 0.0))
      t.pump_and_settle()
    })
  }
}

///|
test "运行中改倍数：刷新中的指示器长高，内容跟着让开，阈值也按新高度" {
  kit_run(width=300.0, height=400.0, t => {
    let refresh = @kit.PullRefreshState::new()
    let scroll = @ui.ScrollHandle::new()
    t.mount_element(() => scale_refresh(refresh, scroll))
    refresh.start(t.app())
    t.redraw()
    assert_eq((refresh.extent(), box_of(t, "body").y), (24.0, 24.0))
    t.set_text_scale(2.0)
    t.redraw()
    assert_eq(
      (refresh.extent(), box_of(t, "hint").y, box_of(t, "body").y),
      (40.0, 0.0, 40.0),
    )
    refresh.finish(t.app())
    t.pump_and_settle()
    assert_eq((refresh.extent(), box_of(t, "body").y), (0.0, 0.0))
    // 阈值 32 加长高的 16：露出 45 还不够，露出 50 就触发
    for case in [(45.0F, false), (50.0, true)] {
      let (shown, fires) = case
      let finger = finger_down(t, 150.0, 100.0)
      while refresh.extent() < shown {
        finger.move_by(0.0, 1.0)
      }
      assert_true(refresh.extent() < 48.0 || fires)
      finger.up()
      t.pump_and_settle()
      assert_eq(refresh.is_refreshing(), fires)
    }
    refresh.finish(t.app())
    t.pump_and_settle()
  })
}
