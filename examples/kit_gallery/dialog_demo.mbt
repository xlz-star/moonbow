// 对话框和警示对话框的演示：基本、表单（输入框、校验不通过时保持打开）、可滚动的
// 长内容、居中、宽窄、不能点背景关闭、没有关闭按钮、没有遮罩、不响应键盘，
// 四种入场方式，叠着的对话框，警示对话框（提示、确认、危险操作、带图标、异步
// 确认），以及声明式的触发元素。
//
// 对话框由根层托管：用这个演示页的应用要把根视图包进 `@kit.Root`，见
// `dialog_demo_root`。每个操作的结果记在 `last`，页面上方实时显示。

///|
/// 演示页的逻辑宽度。
pub let dialog_demo_width : Float = 900.0

///|
pub let dialog_demo_height : Float = 820.0

///|
/// 一块带标题的卡片。
fn dd_section(title : String, description : String) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  @kit.v_flex()
  .gap(12.0)
  .p(16.0)
  .rounded(theme.radius_lg)
  .border(1.0)
  .border_color(c.border)
  .bg(c.background)
  .child(
    @kit.v_flex()
    .gap(2.0)
    .child(@ui.div().text_size(@kit.rem(1.0)).font_weight(600).child(title))
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(c.muted_foreground)
      .child(description),
    ),
  )
}

///|
/// 一行按钮，放不下时折行。
fn dd_row() -> @ui.Div {
  @kit.h_flex().flex_wrap().gap(8.0)
}

///|
/// 演示页的状态：最近一次操作的结果、表单里的输入框和校验状态、异步确认的进度。
pub struct DialogDemo {
  /// 最近一次操作的结果，页面上方显示
  mut last : String
  /// 打开过几个对话框
  mut opened : Int32
  /// 表单对话框的输入框
  name : @ui.Entity[@ui.TextInput]
  /// 表单提交时名字是空的
  mut name_error : Bool
  /// 异步确认正在“保存”
  saving : Ref[Bool]
  /// 四种入场方式的演示
  entrance : Ref[@kit.DialogEntrance]
}

///|
pub fn DialogDemo::new(cx : @ui.Context[DialogDemo]) -> DialogDemo {
  {
    last: "还没有操作",
    opened: 0,
    name: cx.new_entity(input => {
      @ui.TextInput::new(input, placeholder="新名字", style_fn=() => {
        @kit.input_style()
      })
    }),
    name_error: false,
    saving: Ref(false),
    entrance: Ref(SlideDown),
  }
}

///|
/// 在演示页的状态里记一笔，并让页面重画。对话框的回调里用。
fn DialogDemo::report(
  entity : @ui.Entity[DialogDemo],
  app : @ui.App,
  text : String,
) -> Unit {
  entity.update(app, (demo, cx) => {
    demo.last = text
    cx.notify()
  })
}

///|
/// 一个打开对话框的按钮：点它就按 `build` 打开，并记一次打开。
fn dd_opener(
  cx : @ui.Context[DialogDemo],
  id : String,
  label : String,
  build : (@kit.Dialog, @ui.Window, @ui.App) -> @kit.Dialog,
) -> @kit.Button {
  let entity = cx.entity()
  @kit.Button::new(id)
  .label(label)
  .outline()
  .on_click((window, app) => {
    @kit.open_dialog(window, build) |> ignore
    entity.update(app, (demo, cx) => {
      demo.opened += 1
      cx.notify()
    })
  })
}

///|
/// 同 `opener`，打开警示对话框。
fn dd_alert_opener(
  cx : @ui.Context[DialogDemo],
  id : String,
  label : String,
  build : (@kit.AlertDialog, @ui.Window, @ui.App) -> @kit.AlertDialog,
) -> @kit.Button {
  let entity = cx.entity()
  @kit.Button::new(id)
  .label(label)
  .outline()
  .on_click((window, app) => {
    @kit.open_alert_dialog(window, build) |> ignore
    entity.update(app, (demo, cx) => {
      demo.opened += 1
      cx.notify()
    })
  })
}

///|
/// 底栏：左边取消、右边主要操作，两个按钮都是键盘、鼠标都能用的。
fn dd_footer(ok_label : String) -> @kit.DialogFooter {
  @kit.DialogFooter::new()
  .child(@kit.DialogClose::new().trigger(button => button.label("取消")))
  .child(
    @kit.DialogAction::new().trigger(button => button.label(ok_label).primary()),
  )
}

///|
/// 长内容：几十行文字，演示正文区的滚动。
fn dd_long_text() -> @ui.Div {
  let body = @kit.v_flex().gap(6.0)
  for i in 1..<41 {
    body.child(
      "第 \{i} 行：对话框的正文区超出最大高度时在里面滚动，标题和底栏不动。",
    )
    |> ignore
  }
  body
}

///|
fn DialogDemo::basics(
  self : DialogDemo,
  cx : @ui.Context[DialogDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let basic = dd_opener(cx, "basic", "基本", (dialog, _, _) => {
    dialog
    .title("重命名文件")
    .child("给 report.csv 起一个新名字。")
    .footer(dd_footer("好"))
    .on_ok((_, _, app) => {
      DialogDemo::report(entity, app, "基本对话框：点了“好”")
      true
    })
    .on_cancel((_, _, app) => {
      DialogDemo::report(entity, app, "基本对话框：取消了")
      true
    })
  })
  let input = self.name
  let form = dd_opener(cx, "form", "表单", (dialog, _, _) => {
    dialog
    .title("新建项目")
    .child(
      @kit.v_flex()
      .gap(8.0)
      .child("项目名称")
      .child(input)
      .child(
        if self.name_error {
          @ui.div()
          .text_size(@kit.rem(0.75))
          .text_color(@kit.Theme::global().colors.danger)
          .child("名称不能为空")
        } else {
          @ui.div().h(@kit.rem(1.0))
        },
      ),
    )
    .footer(dd_footer("创建"))
    // 名称是空的就保持打开，提示错误；否则关闭
    .on_ok((_, _, app) => {
      let text = input.read(app).text()
      entity.update(app, (demo, cx) => {
        demo.name_error = text == ""
        demo.last = if text == "" {
          "表单：名称不能为空，对话框保持打开"
        } else {
          "表单：创建了“\{text}”"
        }
        cx.notify()
      })
      text != ""
    })
    .on_close((_, _, app) => {
      entity.update(app, (demo, cx) => {
        demo.name_error = false
        cx.notify()
      })
    })
  })
  let scroll = dd_opener(cx, "scroll", "滚动内容", (dialog, _, _) => {
    dialog
    .title("使用条款")
    .child(dd_long_text())
    .footer(dd_footer("同意"))
  })
  let centered = dd_opener(cx, "centered", "居中", (dialog, _, _) => {
    dialog
    .title("居中")
    .centered()
    .child("不管多高，都在窗口垂直中间。")
  })
  let wide = dd_opener(cx, "wide", "宽 640", (dialog, _, _) => {
    dialog
    .title("宽对话框")
    .width(640.0)
    .child("宽度 640，窗口放得下时保持原宽。")
  })
  let narrow = dd_opener(cx, "narrow", "窄 320", (dialog, _, _) => {
    dialog.title("窄对话框").width(320.0).child("宽度 320。")
  })
  let no_close = dd_opener(cx, "no-close", "无关闭按钮", (dialog, _, _) => {
    dialog
    .title("没有关闭按钮")
    .close_button(false)
    .child("右上角没有关闭按钮，按 Escape 或点背景关闭。")
  })
  let sticky = dd_opener(cx, "sticky", "背景点不关", (dialog, _, _) => {
    dialog
    .title("点背景不关闭")
    .overlay_closable(false)
    .child("点背景没有用，用关闭按钮或 Escape。")
  })
  let no_overlay = dd_opener(cx, "no-overlay", "无遮罩", (dialog, _, _) => {
    dialog
    .title("没有遮罩")
    .overlay(false)
    .child("背景不暗，仍然挡住下面的操作。")
  })
  let no_keyboard = dd_opener(cx, "no-keyboard", "不响应键盘", (
    dialog,
    _,
    _,
  ) => {
    dialog
    .title("不响应键盘")
    .keyboard(false)
    .child("Escape 和回车不起作用，只能点关闭按钮。")
  })
  dd_section(
    "对话框", "Escape 取消、回车确认；Tab 只在对话框里循环，关闭后焦点回到点开它的按钮。",
  ).child(
    dd_row()
    .child(basic)
    .child(form)
    .child(scroll)
    .child(centered)
    .child(wide)
    .child(narrow)
    .child(no_close)
    .child(sticky)
    .child(no_overlay)
    .child(no_keyboard),
  )
}

///|
fn dd_entrances(cx : @ui.Context[DialogDemo]) -> @ui.Div {
  let row = dd_row()
  let names : Array[(String, @kit.DialogEntrance)] = [
    ("SlideDown（默认）", SlideDown),
    ("Fade", Fade),
    ("FadeSlide", FadeSlide),
    ("None", None),
  ]
  for item in names {
    let (name, entrance) = item
    row.child(
      dd_opener(cx, "entrance-\{name}", name, (dialog, _, _) => {
        dialog
        .title("入场方式")
        .entrance(entrance)
        .child(
          "入场、退场都按这种方式；系统开了“减少动态效果”时直接显示。",
        )
      }),
    )
    |> ignore
  }
  dd_section(
    "入场方式", "表面和遮罩一起动，关闭时倒着播回去，中途关闭从当前进度倒回。",
  ).child(row)
}

///|
fn dd_stacking(cx : @ui.Context[DialogDemo]) -> @ui.Div {
  let entity = cx.entity()
  let nested = dd_opener(cx, "nested", "叠加", (dialog, _, _) => {
    dialog
    .title("第一层")
    .child(
      "下面的按钮再打开一层：新的一层向下错开 16 像素，遮罩只画一层。",
    )
    .child(
      @ui.div()
      .pt(12.0)
      .child(
        @kit.Button::new("second")
        .label("再打开一层")
        .primary()
        .on_click((window, _) => {
          @kit.open_dialog(window, (dialog, _, _) => {
            dialog
            .title("第二层")
            .child(
              "Escape 先关这一层；关掉后焦点回到“再打开一层”。",
            )
            .footer(
              @kit.DialogFooter::new().child(
                @kit.Button::new("third")
                .label("再来一个警示框")
                .on_click((window, _) => {
                  @kit.open_alert_dialog(window, (alert, _, _) => {
                    alert
                    .title("第三层是警示对话框")
                    .description("点背景不会关闭它。")
                    .confirm()
                  })
                  |> ignore
                }),
              ),
            )
          })
          |> ignore
        }),
      ),
    )
    .footer(dd_footer("好"))
    .on_close((_, _, app) => {
      DialogDemo::report(entity, app, "叠加：第一层关闭了")
    })
  })
  dd_section(
    "叠加", "Tab 只在最上面的一层里循环；关掉上面的一层，焦点回到打开它的控件。",
  ).child(dd_row().child(nested))
}

///|
fn DialogDemo::alerts(
  self : DialogDemo,
  cx : @ui.Context[DialogDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let theme = @kit.Theme::global()
  let c = theme.colors
  let notice = dd_alert_opener(cx, "notice", "提示", (alert, _, _) => {
    alert
    .title("已保存")
    .description("你的修改已经保存。")
    .on_ok((_, _, app) => {
      DialogDemo::report(entity, app, "提示：点了“确定”")
      true
    })
  })
  let confirm = dd_alert_opener(cx, "confirm", "确认", (alert, _, _) => {
    alert
    .title("放弃修改？")
    .description("有尚未保存的修改，离开后会丢失。")
    .confirm()
    .on_ok((_, _, app) => {
      DialogDemo::report(entity, app, "确认：点了“确定”")
      true
    })
    .on_cancel((_, _, app) => {
      DialogDemo::report(entity, app, "确认：点了“取消”")
      true
    })
  })
  let danger = dd_alert_opener(cx, "danger", "危险操作", (alert, _, _) => {
    alert
    .title("删除这个项目？")
    .description("项目和它的所有数据都会被删除，无法恢复。")
    .confirm()
    .ok_text("删除")
    .ok_variant(Danger)
    .cancel_text("保留")
    .on_ok((_, _, app) => {
      DialogDemo::report(entity, app, "危险操作：删除了")
      true
    })
  })
  let icon = dd_alert_opener(cx, "icon", "带图标", (alert, _, _) => {
    alert
    .icon(
      @icons.icon(CircleExclamationPoint)
      .size(@kit.rem(1.25))
      .text_color(c.warning),
    )
    .title("磁盘空间不足")
    .description("剩余空间不到 1 GB，继续写入可能失败。")
    .confirm()
    .ok_text("继续")
  })
  let saving = self.saving
  let slow = dd_alert_opener(cx, "slow", "异步确认", (alert, _, _) => {
    // 点“保存”后对话框保持打开（回调返回 false），一秒钟后“保存完成”再关闭
    alert
    .title("保存到云端")
    .description(
      if saving.val {
        "正在保存…"
      } else {
        "保存需要一点时间。"
      },
    )
    .confirm()
    .ok_text(if saving.val { "保存中…" } else { "保存" })
    .on_ok((_, window, app) => {
      if saving.val {
        return false
      }
      saving.val = true
      window.refresh()
      app.after(1000.0, app => {
        saving.val = false
        @kit.close_all_dialogs(window)
        DialogDemo::report(
          entity, app, "异步确认：保存完成，对话框已关闭",
        )
      })
      |> ignore
      false
    })
  })
  dd_section(
    "警示对话框", "打断用户、要求回应：没有关闭按钮，点背景不关闭；回车确认、Escape 取消。",
  ).child(
    dd_row().child(notice).child(confirm).child(danger).child(icon).child(slow),
  )
}

///|
fn dd_declarative(cx : @ui.Context[DialogDemo]) -> @ui.Div {
  let app = cx.app()
  dd_section(
    "声明式", "带 trigger 的 Dialog、AlertDialog 渲染成触发元素，按下它才打开。",
  ).child(
    dd_row()
    .child(
      @kit.Dialog::new(app)
      .trigger(
        @kit.Button::new("decl-dialog").label("声明式对话框").outline(),
      )
      .width(420.0)
      .content((content, _, _) => {
        content
        .child(
          @kit.DialogHeader::new()
          .child(@kit.DialogTitle::new().child("声明式对话框"))
          .child(
            @kit.DialogDescription::new().child(
              "标题、描述、底栏都是独立的部件。",
            ),
          ),
        )
        .child(dd_footer("好"))
      }),
    )
    .child(
      @kit.AlertDialog::new(app)
      .trigger(
        @kit.Button::new("decl-alert").label("声明式警示").outline(),
      )
      .content((content, _, _) => {
        content
        .child(
          @kit.DialogHeader::new()
          .child(@kit.DialogTitle::new().child("确认删除"))
          .child(
            @kit.DialogDescription::new().child("这个操作无法撤销。"),
          ),
        )
        .child(
          @kit.DialogFooter::new()
          .child(
            @kit.DialogClose::new().trigger(button => button.label("取消")),
          )
          .child(
            @kit.DialogAction::new().trigger(button => {
              button.label("删除").danger()
            }),
          ),
        )
      }),
    ),
  )
}

///|
pub impl @ui.Render for DialogDemo with fn render(self, _window, cx) {
  let c = @kit.Theme::global().colors
  @kit.v_flex()
  .gap(16.0)
  .child(
    @kit.h_flex()
    .gap(8.0)
    .px(4.0)
    .text_size(@kit.rem(0.8125))
    .text_color(c.muted_foreground)
    .child("最近一次操作：")
    .child(@ui.div().text_color(c.foreground).child(self.last))
    .child("　已打开 \{self.opened} 个对话框"),
  )
  .child(self.basics(cx))
  .child(dd_entrances(cx))
  .child(dd_stacking(cx))
  .child(self.alerts(cx))
  .child(dd_declarative(cx))
  .into_any()
}

///|
/// 把演示页包进根层，设成窗口的根视图。
pub fn dialog_demo_root(
  app : @ui.App,
  window : @ui.Window,
) -> @ui.Entity[DialogDemo] {
  let demo = app.new_entity(DialogDemo::new)
  window.set_root(app.new_entity(_ => @kit.Root::new(() => @ui.view(demo))))
  demo
}
