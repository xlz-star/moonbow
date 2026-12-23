// 读屏语义：菜单、对话框、弹出框、提示、提示条。弹层的节点都是读屏树根下的兄弟，
// 模态的对话框盖住它下面的界面；关闭手势走和 Escape 同一条取消流程。

///|
test "读屏：下拉菜单按钮报有弹出菜单和展开状态，语义点击打开，菜单项有角色、勾选和子菜单" {
  kit_run(width=400.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .flex()
      .flex_row()
      .child(
        @kit.Button::new("actions")
        .label("操作")
        .dropdown_menu((menu, window, cx) => {
          menu
          .item(
            @kit.PopupMenuItem::new("复制").on_click((_, _, _) => {
              log.push("copy")
            }),
          )
          .item(@kit.PopupMenuItem::new("自动换行").checked(true))
          .item(@kit.PopupMenuItem::new("显示行号").checked(false))
          .item(@kit.PopupMenuItem::new("粘贴").disabled(true))
          .separator()
          .submenu("更多", window, cx, (sub, _, _) => {
            sub.item(@kit.PopupMenuItem::new("格式化"))
          })
        }),
      )
      .into_any()
    })
    let trigger = t.semantic(@testing.by_role(Button, name="操作"))
    assert_eq(trigger.node.has_popup(), Some(Menu))
    assert_eq(trigger.is_expanded(), Some(false))
    assert_true(trigger.supports(Click))
    assert_true(trigger.supports(Expand))
    t.expect_no_semantic(@testing.by_role(Menu))
    // 键盘焦点在触发按钮上时，读屏的焦点是同一个节点
    t.semantic_focus(@testing.by_role(Button, name="操作"))
    assert_eq(t.semantic(@testing.semantic_focused()).name, "操作")
    t.semantic_tap(@testing.by_role(Button, name="操作"))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="操作")).is_expanded(),
      Some(true),
    )
    t.expect_semantic(@testing.by_role(Menu))
    // 勾选项带勾选状态，没勾的也报没勾选；普通项是菜单项；禁用项读得到但点不动
    assert_eq(
      t
      .semantic(@testing.by_role(MenuItemCheckBox, name="自动换行"))
      .toggled(),
      Some(True),
    )
    assert_eq(
      t
      .semantic(@testing.by_role(MenuItemCheckBox, name="显示行号"))
      .toggled(),
      Some(False),
    )
    assert_true(
      t.semantic(@testing.by_role(MenuItem, name="粘贴")).is_disabled(),
    )
    // 子菜单项有弹出菜单，展开动作打开子菜单
    let more = t.semantic(@testing.by_role(MenuItem, name="更多"))
    assert_eq(more.node.has_popup(), Some(Menu))
    assert_eq(more.is_expanded(), Some(false))
    t.semantic_action(@testing.by_role(MenuItem, name="更多"), Expand)
    assert_eq(
      t.semantic(@testing.by_role(MenuItem, name="更多")).is_expanded(),
      Some(true),
    )
    t.expect_semantic(@testing.by_role(MenuItem, name="格式化"))
    t.semantic_action(@testing.by_role(MenuItem, name="更多"), Collapse)
    t.expect_no_semantic(@testing.by_role(MenuItem, name="格式化"))
    // 点菜单项：调用回调并关闭菜单，触发按钮回到收起
    t.semantic_tap(@testing.by_role(MenuItem, name="复制"))
    assert_eq(log, ["copy"])
    t.expect_no_semantic(@testing.by_role(Menu))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="操作")).is_expanded(),
      Some(false),
    )
  })
}

///|
test "读屏：下拉菜单的展开、收起动作和关闭手势" {
  kit_run(width=400.0, height=300.0, t => {
    t.mount_element(() => {
      @ui.div()
      .flex()
      .flex_row()
      .child(
        @kit.Button::new("actions")
        .label("操作")
        .dropdown_menu((menu, _, _) => {
          menu.item(@kit.PopupMenuItem::new("复制"))
        }),
      )
      .into_any()
    })
    t.semantic_action(@testing.by_role(Button, name="操作"), Expand)
    t.expect_semantic(@testing.by_role(MenuItem, name="复制"))
    // 关闭手势：找到读屏够得着的、最上层的可关闭节点（菜单）
    assert_true(t.window().dismiss_accessibility())
    t.pump()
    t.expect_no_semantic(@testing.by_role(Menu))
    t.semantic_action(@testing.by_role(Button, name="操作"), Expand)
    t.semantic_action(@testing.by_role(Button, name="操作"), Collapse)
    t.expect_no_semantic(@testing.by_role(Menu))
  })
}

///|
test "读屏：分体按钮是一组，动作按钮有名字，下拉箭头按钮叫“More”并有弹出菜单" {
  kit_run(width=400.0, height=300.0, t => {
    let saved = Ref(0)
    t.mount_element(() => {
      @ui.div()
      .flex()
      .flex_row()
      .child(
        @kit.DropdownButton::new("save")
        .button(
          @kit.Button::new("save-main")
          .label("保存")
          .on_click((_, _) => saved.val += 1),
        )
        .dropdown_menu((menu, _, _) => {
          menu.item(@kit.PopupMenuItem::new("另存为"))
        }),
      )
      .into_any()
    })
    t.expect_semantic(@testing.by_role(Group))
    t.semantic_tap(@testing.by_role(Button, name="保存"))
    assert_eq(saved.val, 1)
    let caret = t.semantic(@testing.by_role(Button, name="More"))
    assert_eq(caret.node.has_popup(), Some(Menu))
    t.semantic_tap(@testing.by_role(Button, name="More"))
    t.expect_semantic(@testing.by_role(MenuItem, name="另存为"))
  })
}

///|
test "读屏：右键菜单的区域支持“显示菜单”动作，菜单项可点" {
  kit_run(width=400.0, height=300.0, t => {
    let log : Array[String] = []
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.context_menu(
          @ui.div().id("area").size(200.0).child("右键我"),
          "ctx",
          (menu, _, _) => {
            menu.item(
              @kit.PopupMenuItem::new("属性").on_click((_, _, _) => {
                log.push("props")
              }),
            )
          },
        ),
      )
      .into_any()
    })
    let area = @testing.by_semantic_predicate("右键区域", n => {
      n.supports(ShowContextMenu)
    })
    assert_eq(t.semantic(area).node.has_popup(), Some(Menu))
    t.semantic_action(area, ShowContextMenu)
    t.expect_semantic(@testing.by_role(Menu))
    t.semantic_tap(@testing.by_role(MenuItem, name="属性"))
    assert_eq(log, ["props"])
  })
}

///|
test "读屏：菜单栏是一排菜单名，点菜单名展开它的菜单，选中项后收起" {
  kit_run(width=400.0, height=300.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let bar = @kit.AppMenuBar::new(window.app(), menu_bar_menus())
    window.set_root(bar)
    t.pump()
    t.expect_semantic(@testing.by_role(MenuBar))
    let file = t.semantic(@testing.by_role(MenuItem, name="文件"))
    assert_eq(file.node.has_popup(), Some(Menu))
    assert_eq(file.is_expanded(), Some(false))
    t.semantic_tap(@testing.by_role(MenuItem, name="文件"))
    assert_eq(
      t.semantic(@testing.by_role(MenuItem, name="文件")).is_expanded(),
      Some(true),
    )
    t.expect_semantic(@testing.by_role(MenuItem, name="新建"))
    // 切到别的菜单：先收起再展开
    t.semantic_tap(@testing.by_role(MenuItem, name="编辑"))
    t.expect_semantic(@testing.by_role(MenuItem, name="粘贴"))
    t.expect_no_semantic(@testing.by_role(MenuItem, name="新建"))
    assert_true(window.dismiss_accessibility())
    t.pump()
    assert_eq(
      t.semantic(@testing.by_role(MenuItem, name="编辑")).is_expanded(),
      Some(false),
    )
  })
}

///|
test "读屏：对话框是模态，有标题当名字，盖住下面的界面；读屏的关闭手势走取消流程" {
  dialog_run(h => {
    let log : Array[String] = []
    h.show((dialog, _, _) => {
      dialog
      .title("重命名")
      .on_cancel((_, _, _) => {
        log.push("cancel")
        true
      })
      .child("给文件起个新名字")
      .footer(
        @kit.DialogFooter::new()
        .child(@kit.DialogClose::new().trigger(b => b.label("取消")))
        .child(@kit.DialogAction::new().trigger(b => b.label("保存"))),
      )
    })
    let node = h.t.semantic(@testing.by_role(Dialog, name="重命名"))
    assert_true(node.node.is_modal())
    assert_true(node.supports(CustomAction))
    // 标题是二级标题；关闭按钮（图标）叫“Close”；底栏按钮有名字
    h.t.expect_semantic(@testing.by_role(Heading, name="重命名"))
    h.t.expect_semantic(@testing.by_role(Button, name="Close"))
    h.t.expect_semantic(@testing.by_role(Button, name="取消"))
    h.t.expect_semantic(@testing.by_role(Button, name="保存"))
    // 模态：对话框下面的内容读屏够不着
    h.t.expect_no_semantic(@testing.by_label("background-target"))
    assert_true(h.window.dismiss_accessibility())
    h.draw()
    assert_eq(log, ["cancel"])
    h.t.expect_no_semantic(@testing.by_role(Dialog))
  })
}

///|
test "读屏：警示对话框是 AlertDialog，描述是说明，确定按钮的语义点击走确认流程" {
  dialog_run(h => {
    let log : Array[String] = []
    @kit.open_alert_dialog(h.window, (alert, _, _) => {
      alert
      .title("删除文件")
      .description("这个操作无法撤销")
      .ok_text("删除")
      .show_cancel(true)
      .on_ok((_, _, _) => {
        log.push("ok")
        true
      })
    })
    |> ignore
    h.draw()
    h.draw()
    let node = h.t.semantic(@testing.by_role(AlertDialog, name="删除文件"))
    assert_true(node.node.is_modal())
    assert_eq(node.node.described_by().length(), 1)
    h.t.semantic_tap(@testing.by_role(Button, name="删除"))
    assert_eq(log, ["ok"])
  })
}

///|
test "读屏：弹出框的触发元素报有弹出对话框和展开状态，内容是对话框，关闭手势收起它" {
  kit_run(width=400.0, height=300.0, t => {
    t.mount_element(() => {
      @ui.div()
      .flex()
      .flex_row()
      .child(
        @kit.Popover::new("info")
        .trigger(@kit.Button::new("open").label("详情"))
        .content((_, _) => @ui.div().child("这是详情").into_any()),
      )
      .into_any()
    })
    let trigger = t.semantic(@testing.by_role(Button, name="详情"))
    assert_eq(trigger.node.has_popup(), Some(Dialog))
    assert_eq(trigger.is_expanded(), Some(false))
    t.semantic_tap(@testing.by_role(Button, name="详情"))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="详情")).is_expanded(),
      Some(true),
    )
    let content = t.semantic(@testing.by_role(Dialog))
    assert_false(content.node.is_modal())
    assert_true(t.window().dismiss_accessibility())
    t.pump_and_settle()
    t.expect_no_semantic(@testing.by_role(Dialog))
    assert_eq(
      t.semantic(@testing.by_role(Button, name="详情")).is_expanded(),
      Some(false),
    )
  })
}

///|
test "读屏：提示条按严重程度是警告或状态，带实时区域，关闭按钮有名字" {
  kit_run(width=400.0, height=300.0, t => {
    let closed = Ref(0)
    t.mount_element(() => {
      @kit.v_flex()
      .child(@kit.Alert::error("e", "保存失败").title("出错了"))
      .child(
        @kit.Alert::info("i", "已同步").on_close((_, _, _) => closed.val += 1),
      )
      .into_any()
    })
    let error = t.semantic(@testing.by_role(Alert))
    assert_eq(error.node.live(), Some(Assertive))
    assert_eq(error.name, "出错了 保存失败")
    let info = t.semantic(@testing.by_role(Status))
    assert_eq(info.node.live(), Some(Polite))
    t.semantic_tap(@testing.by_role(Button, name="Close"))
    assert_eq(closed.val, 1)
    t.expect_accessible()
  })
}

///|
test "读屏：提示气泡是 Tooltip 角色，名字取文字，关闭手势收起它" {
  kit_run(width=400.0, height=300.0, t => {
    t.mount_element(() => {
      @ui.div()
      .flex()
      .flex_row()
      .child(
        @kit.Button::new("save").label("保存").tooltip("保存当前文档"),
      )
      .into_any()
    })
    // 按钮的提示文字是按钮的说明
    assert_eq(
      t.semantic(@testing.by_role(Button, name="保存")).node.tooltip(),
      Some("保存当前文档"),
    )
    t.hover(@testing.by_id("save"))
    t.pump(ms=1000.0)
    t.expect_semantic(@testing.by_role(Tooltip, name="保存当前文档"))
    assert_true(t.window().dismiss_accessibility())
    t.pump()
    t.expect_no_semantic(@testing.by_role(Tooltip))
  })
}
