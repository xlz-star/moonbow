///|
/// 演示用的动作：绑定了快捷键，提示气泡里显示它。
let overlay_demo_save : @ui.Action = @ui.action("overlay-demo::Save")

///|
let overlay_demo_find : @ui.Action = @ui.action("overlay-demo::Find")

///|
/// 弹出框、提示气泡、提示条、快捷键提示的演示：每种变体和状态都能操作。
pub struct OverlayDemo {
  /// 受控的弹出框是否打开：外面的按钮和弹出框自己的操作都改它
  mut controlled : Bool
  /// 受控弹出框收到的打开状态变化
  changes : Array[Bool]
  /// 各条提示条是否还显示
  alerts : Array[Bool]
}

///|
pub fn OverlayDemo::new(cx : @ui.Context[OverlayDemo]) -> OverlayDemo {
  cx
  .app()
  .bind_keys([
    @ui.KeyBinding::new("cmd-s", overlay_demo_save),
    @ui.KeyBinding::new("cmd-shift-f", overlay_demo_find),
  ])
  { controlled: false, changes: [], alerts: [true, true, true], }
}

///|
/// 一块带标题的卡片。
fn overlay_section(title : String, description : String) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  @kit.v_flex()
  .flex_none()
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
/// 一行控件，放不下时折行。
fn overlay_row() -> @ui.Div {
  @kit.h_flex().flex_wrap().gap(8.0)
}

///|
/// 带小标题的一行。
fn overlay_line(label : String, content : @ui.Div) -> @ui.Div {
  @kit.h_flex()
  .gap(12.0)
  .items_start()
  .child(
    @ui.div()
    .w(72.0)
    .flex_none()
    .pt(6.0)
    .text_size(@kit.rem(0.75))
    .text_color(@kit.Theme::global().colors.muted_foreground)
    .child(label),
  )
  .child(content.flex_1().min_w(0.0))
}

///|
/// 弹出框里常见的“标题加说明”内容。
fn overlay_note(title : String, body : String) -> @ui.AnyElement {
  let muted = @kit.Theme::global().colors.muted_foreground
  @kit.v_flex()
  .w(220.0)
  .gap(4.0)
  .child(@ui.div().font_weight(600).child(title))
  .child(@ui.div().text_size(@kit.rem(0.8125)).text_color(muted).child(body))
  .into_any()
}

///|
fn OverlayDemo::popovers(
  self : OverlayDemo,
  cx : @ui.Context[OverlayDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let anchors : Array[(String, @ui.Anchor)] = [
    ("TopLeft", TopLeft),
    ("TopCenter", TopCenter),
    ("TopRight", TopRight),
    ("BottomLeft", BottomLeft),
    ("BottomCenter", BottomCenter),
    ("BottomRight", BottomRight),
    ("LeftCenter", LeftCenter),
    ("RightCenter", RightCenter),
  ]
  let positions = overlay_row()
  for item in anchors {
    let (name, anchor) = item
    positions.child(
      @kit.Popover::new("anchor-" + name)
      .anchor(anchor)
      .trigger(
        @kit.Button::new("anchor-" + name + "-trigger").label(name).small(),
      )
      .content((_, _) => {
        overlay_note(
          name,
          "弹出框自己的 " +
          name +
          " 角贴在触发元素上；放不下会翻到对侧。",
        )
      }),
    )
    |> ignore
  }
  let looks = overlay_row()
    .child(
      @kit.Popover::new("arrow")
      .arrow(true)
      .trigger(@kit.Button::new("arrow-trigger").label("带箭头").small())
      .content((_, _) => {
        overlay_note("箭头", "指向触发元素，避开圆角。")
      }),
    )
    .child(
      @kit.Popover::new("arrow-right")
      .arrow(true)
      .anchor(TopRight)
      .trigger(
        @kit.Button::new("arrow-right-trigger")
        .label("右对齐带箭头")
        .small(),
      )
      .content((_, _) => {
        overlay_note("右对齐", "箭头跟着对齐的一边走。")
      }),
    )
    .child(
      @kit.Popover::new("bare")
      .appearance(false)
      .trigger(@kit.Button::new("bare-trigger").label("无外观").small())
      .content((_, _) => {
        @ui.div()
        .px(12.0)
        .py(6.0)
        .rounded(6.0)
        .bg(@scene.rgb(0x7C3AEDU))
        .text_color(@scene.rgb(0xFFFFFFU))
        .child("自己画外观")
        .into_any()
      }),
    )
    .child(
      @kit.Popover::new("right-click")
      .mouse_button(Right)
      .trigger(
        @kit.Button::new("right-click-trigger").label("右键打开").small(),
      )
      .content((_, _) => overlay_note("右键", "用鼠标右键切换。")),
    )
    .child(
      @kit.Popover::new("sticky")
      .overlay_closable(false)
      .trigger(
        @kit.Button::new("sticky-trigger").label("点外面不关").small(),
      )
      .content_with_state((state, _, _) => {
        @kit.v_flex()
        .w(220.0)
        .gap(8.0)
        .child(
          overlay_note("固定", "只能按 Esc 或下面的按钮关闭。"),
        )
        .child(
          @kit.Button::new("sticky-close")
          .label("关闭")
          .small()
          .on_click((window, _) => state.dismiss(window)),
        )
        .into_any()
      }),
    )
  let nested = overlay_row().child(
    @kit.Popover::new("nested-outer")
    .trigger(@kit.Button::new("nested-outer-trigger").label("嵌套").small())
    .content((_, _) => {
      @kit.v_flex()
      .w(220.0)
      .gap(8.0)
      .child(
        overlay_note(
          "外层", "里面再开一个，点里面不会关掉外层。",
        ),
      )
      // 弹出框的根是块级容器，会占满这一列；放进横排的容器里，触发元素按内容定宽
      .child(
        overlay_row().child(
          @kit.Popover::new("nested-inner")
          .anchor(LeftCenter)
          .trigger(
            @kit.Button::new("nested-inner-trigger")
            .label("再打开一个")
            .small(),
          )
          .content((_, _) => {
            overlay_note("里层", "画在外层的范围之外。")
          }),
        ),
      )
      .into_any()
    }),
  )
  let controlled = overlay_row()
    .child(
      @kit.Popover::new("controlled")
      .open(self.controlled)
      .on_open_change((open, _, app) => {
        entity.update(app, (this, cx) => {
          this.controlled = open
          this.changes.push(open)
          cx.notify()
        })
      })
      .trigger_with((open, _, _) => {
        @ui.component(
          @kit.Button::new("controlled-trigger")
          .label(if open { "已打开" } else { "受控" })
          .selected(open)
          .small(),
        )
      })
      .content((_, _) => {
        overlay_note(
          "受控", "打开状态由页面决定，用户的操作通过回调报告。",
        )
      }),
    )
    .child(
      @kit.Button::new("controlled-toggle")
      .label(
        if self.controlled {
          "从外面关闭"
        } else {
          "从外面打开"
        },
      )
      .small()
      .on_click((_, app) => {
        entity.update(app, (this, cx) => {
          this.controlled = !this.controlled
          cx.notify()
        })
      }),
    )
    .child(
      @ui.div()
      .pt(6.0)
      .text_size(@kit.rem(0.75))
      .text_color(@kit.Theme::global().colors.muted_foreground)
      .child(
        "回调收到：" +
        (if self.changes.is_empty() {
          "还没有"
        } else {
          self.changes.map(c => if c { "开" } else { "关" }).join("、")
        }),
      ),
    )
  overlay_section(
    "弹出框", "八种锚角、箭头、受控、嵌套；放不下时翻到对侧，焦点移进内容、关闭时还回去",
  )
  .child(overlay_line("锚角", positions))
  .child(overlay_line("外观", looks))
  .child(overlay_line("嵌套", nested))
  .child(overlay_line("受控", controlled))
}

///|
fn OverlayDemo::tooltips(_self : OverlayDemo, window : @ui.Window) -> @ui.Div {
  let with_tip = (
    id : String,
    label : String,
    tip : @kit.Tooltip,
    placement : @ui.Placement?,
    delay : Double?,
  ) => {
    @kit.Button::new(id)
    .label(label)
    .small()
    .refine(d => {
      @kit.with_tooltip_content(
        d,
        id,
        tip,
        window,
        placement?,
        show_delay?=delay,
      )
    })
  }
  let plain = overlay_row()
    .child(
      @kit.Button::new("tip-plain")
      .label("文字")
      .small()
      .tooltip("停留 0.5 秒后显示"),
    )
    .child(
      with_tip(
        "tip-top",
        "上方",
        @kit.Tooltip::new("偏好上方"),
        Some(Top),
        None,
      ),
    )
    .child(
      with_tip(
        "tip-bottom",
        "下方",
        @kit.Tooltip::new("偏好下方"),
        Some(Bottom),
        None,
      ),
    )
    .child(
      with_tip(
        "tip-left",
        "左边",
        @kit.Tooltip::new("偏好左边"),
        Some(Left),
        None,
      ),
    )
    .child(
      with_tip(
        "tip-right",
        "右边",
        @kit.Tooltip::new("偏好右边"),
        Some(Right),
        None,
      ),
    )
    .child(
      with_tip(
        "tip-now",
        "不等待",
        @kit.Tooltip::new("show_delay 为 0，进来就显示"),
        None,
        Some(0.0),
      ),
    )
  let shortcuts = overlay_row()
    .child(
      with_tip(
        "tip-save",
        "保存",
        @kit.Tooltip::new("保存文件").action(overlay_demo_save),
        None,
        None,
      ),
    )
    .child(
      with_tip(
        "tip-find",
        "查找",
        @kit.Tooltip::new("在文件里查找").action(overlay_demo_find),
        None,
        None,
      ),
    )
    .child(
      with_tip(
        "tip-direct",
        "直接给",
        @kit.Tooltip::new("直接指定快捷键").key_binding(
          Some(@kit.Kbd::label("Esc")),
        ),
        None,
        None,
      ),
    )
  let rich = overlay_row()
    .child(
      with_tip(
        "tip-markdown",
        "Markdown",
        @kit.Tooltip::rich(
          Markdown("**加粗**、`代码`\n\n- 第一项\n- 第二项"),
        ),
        None,
        None,
      ),
    )
    .child(
      with_tip(
        "tip-long",
        "长文字",
        @kit.Tooltip::new(
          "提示的文字很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长时会按最大宽度换行。",
        ).refine(d => d.max_w(240.0)),
        None,
        None,
      ),
    )
    .child(
      with_tip(
        "tip-custom",
        "自定义内容",
        @kit.Tooltip::element((_, _) => {
          @kit.h_flex()
          .gap(6.0)
          .child(@icons.icon(Info).size(14.0))
          .child("图标加文字")
          .into_any()
        }),
        None,
        None,
      ),
    )
  let switching = overlay_row()
    .child(
      @kit.Button::new("sw-a").label("甲").small().tooltip("甲的提示"),
    )
    .child(
      @kit.Button::new("sw-b")
      .label("乙")
      .small()
      .tooltip("乙的提示比较长一些"),
    )
    .child(@kit.Button::new("sw-c").label("丙").small().tooltip("丙"))
  overlay_section(
    "提示气泡", "停留 0.5 秒后显示，淡入；从一个移到另一个时不用再等，气泡滑过去并变成新的大小",
  )
  .child(overlay_line("位置", plain))
  .child(overlay_line("快捷键", shortcuts))
  .child(overlay_line("内容", rich))
  .child(overlay_line("接替", switching))
}

///|
fn OverlayDemo::alerts(
  self : OverlayDemo,
  cx : @ui.Context[OverlayDemo],
) -> @ui.Div {
  let tones = @kit.v_flex()
    .gap(8.0)
    .child(
      @kit.Alert::new("tone-default", "默认样式：背景色加边框。"),
    )
    .child(
      @kit.Alert::info("tone-info", "新版本已经可以下载。").title(
        "有更新",
      ),
    )
    .child(
      @kit.Alert::success("tone-success", "设置已保存。").title("成功"),
    )
    .child(
      @kit.Alert::warning(
        "tone-warning", "磁盘空间不足 10%，部分功能可能变慢。",
      ).title("注意"),
    )
    .child(
      @kit.Alert::error(
        "tone-error", "连接失败：请检查网络后重试。",
      ).title("出错了"),
    )
  let sizes = @kit.v_flex()
    .gap(8.0)
    .child(@kit.Alert::info("size-xs", "超小号").xsmall())
    .child(@kit.Alert::info("size-sm", "小号").small())
    .child(@kit.Alert::info("size-md", "中号（默认）"))
    .child(@kit.Alert::info("size-lg", "大号，用大圆角").large())
  let banner = @kit.v_flex()
    .gap(8.0)
    .child(
      @kit.Alert::warning(
        "banner", "横幅：占满宽度、没有圆角、不显示标题。",
      )
      .banner()
      .title("不显示"),
    )
    .child(@kit.Alert::success("custom-icon", "换了图标。").icon(Bell))
  let markdown = @kit.v_flex()
    .gap(8.0)
    .child(
      @kit.Alert::info(
        "markdown", "**Markdown** 正文：支持 `行内代码`、[链接](https://example.com)\n\n- 列表项一\n- 列表项二",
      )
      .markdown()
      .title("富文本"),
    )
  let closable = @kit.v_flex().gap(8.0)
  for i in 0..<3 {
    let tone = ["提示条一", "提示条二", "提示条三"][i]
    closable.child(
      @kit.Alert::error("close-\{i}", tone + "：点右边的叉关闭")
      .visible(self.alerts[i])
      .on_close(
        cx.listener((this, _, _, cx) => {
          this.alerts[i] = false
          cx.notify()
        }),
      ),
    )
    |> ignore
  }
  closable.child(
    overlay_row().child(
      @kit.Button::new("alerts-restore")
      .label("全部恢复")
      .small()
      .on_click(
        cx.handler((this, _, cx) => {
          for i in 0..<this.alerts.length() {
            this.alerts[i] = true
          }
          cx.notify()
        }),
      ),
    ),
  )
  |> ignore
  overlay_section(
    "提示条", "五种语气、四档尺寸、横幅、Markdown 正文、可关闭",
  )
  .child(overlay_line("语气", tones))
  .child(overlay_line("尺寸", sizes))
  .child(overlay_line("其它", banner))
  .child(overlay_line("Markdown", markdown))
  .child(overlay_line("关闭", closable))
}

///|
/// “第 1 到第 9 个标签”不是单个按键组合，自己按平台拼写。
fn tab_keys_label() -> String {
  if @kit.Kbd::default_platform() is MacOS {
    "⌘1–9"
  } else {
    "Ctrl+1–9"
  }
}

///|
fn OverlayDemo::keys(_self : OverlayDemo, window : @ui.Window) -> @ui.Div {
  let cases : Array[String] = [
    "cmd-shift-p", "ctrl-alt-delete", "cmd-k", "shift-enter", "alt-left", "cmd-alt-backspace",
    "f12",
  ]
  let platform_row = (platform : @kit.KbdPlatform) => {
    let row = overlay_row()
    for source in cases {
      row.child(@kit.Kbd::parse(source).platform(platform)) |> ignore
    }
    row
  }
  let save = @kit.Kbd::binding_for_action(overlay_demo_save, window)
  let bound = overlay_row()
  match save {
    Some(kbd) => bound.child(kbd) |> ignore
    None => bound.child("（没有绑定）") |> ignore
  }
  bound
  .child(@kit.Kbd::label("Esc"))
  .child(@kit.Kbd::label(tab_keys_label()))
  .child(@kit.Kbd::label("↑↓").outline())
  |> ignore
  overlay_section(
    "快捷键提示", "按平台的写法显示；也可以按动作查出当前绑定的按键",
  )
  .child(overlay_line("macOS", platform_row(MacOS)))
  .child(overlay_line("Windows", platform_row(Windows)))
  .child(overlay_line("Linux", platform_row(Linux)))
  .child(
    overlay_line(
      "描边",
      overlay_row()
      .child(@kit.Kbd::parse("cmd-k").outline())
      .child(@kit.Kbd::parse("ctrl-k").platform(Windows).outline()),
    ),
  )
  .child(overlay_line("按动作", bound))
}

///|
/// 靠近窗口右边和下边的弹出框、提示：放不下时翻到另一侧。
fn OverlayDemo::edges(_self : OverlayDemo) -> @ui.Div {
  overlay_section(
    "窗口边缘", "触发元素贴着右边和下边：弹出框翻到上方，向左平移收进窗口",
  ).child(
    @kit.h_flex()
    .justify_end()
    .gap(8.0)
    .child(
      @kit.Popover::new("edge-popover")
      .trigger(
        @kit.Button::new("edge-popover-trigger")
        .label("靠边的弹出框")
        .small(),
      )
      .content((_, _) => {
        overlay_note(
          "翻转", "下方放不下，翻到上方；右边放不下，向左收进窗口。",
        )
      }),
    ),
  )
}

///|
pub impl @ui.Render for OverlayDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  @kit.v_flex()
  .w_full()
  .gap(16.0)
  .p(16.0)
  .bg(c.background)
  .text_color(c.foreground)
  .text_size(@kit.rem(0.875))
  .child(self.popovers(cx))
  .child(self.tooltips(window))
  .child(self.alerts(cx))
  .child(self.keys(window))
  .child(self.edges())
  .into_any()
}
