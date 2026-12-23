// 第二批组件的演示（一）：评分、步骤条、时间选择、取色器、描述列表、悬停卡片。
// 各控件的状态都存在这里，操作了就改，`notify` 重画。

///|
pub let inputs_demo_width : Float = 940.0

///|
pub let inputs_demo_height : Float = 1480.0

///|
/// 一块带标题的卡片。
fn bd_section(title : String, description : String) -> @ui.Div {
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
/// 带小标题的一行。
fn bd_line(label : String, content : @ui.Div) -> @ui.Div {
  @kit.h_flex()
  .gap(12.0)
  .items_center()
  .child(
    @ui.div()
    .w(72.0)
    .flex_none()
    .text_size(@kit.rem(0.75))
    .text_color(@kit.Theme::global().colors.muted_foreground)
    .child(label),
  )
  .child(content.min_w(0.0))
}

///|
pub struct InputsDemo {
  mut rating : Int32
  mut step : Int32
  mut vertical_step : Int32
  mut time : @time.PlainTime
  mut time_seconds : @time.PlainTime
  mut time_12 : @time.PlainTime
  mut color : @scene.Rgba
  mut color_opaque : @scene.Rgba
  mut hover_opens : Int32
}

///|
pub fn InputsDemo::new(_cx : @ui.Context[InputsDemo]) -> InputsDemo {
  {
    rating: 3,
    step: 1,
    vertical_step: 2,
    time: @time.PlainTime::of(9, 30, 0, 0) catch {
      _ => abort("时间")
    },
    time_seconds: @time.PlainTime::of(14, 5, 30, 0) catch {
      _ => abort("时间")
    },
    time_12: @time.PlainTime::of(21, 45, 0, 0) catch {
      _ => abort("时间")
    },
    color: @scene.rgb(0x3B82F6U),
    color_opaque: @scene.rgb(0x10B981U),
    hover_opens: 0,
  }
}

///|
fn InputsDemo::ratings(
  self : InputsDemo,
  cx : @ui.Context[InputsDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let set = (value : Int32, app : @ui.App) => {
    entity.update(app, (this, cx) => {
      this.rating = value
      cx.notify()
    })
  }
  bd_section(
    "评分", "点哪颗评到哪颗，再点当前评分的那颗减一；Tab 进入每颗星，回车、空格选中；鼠标悬停预览",
  )
  .child(
    bd_line(
      "默认",
      @kit.h_flex()
      .gap(12.0)
      .child(
        @kit.Rating::new("rating")
        .value(self.rating)
        .on_click((v, _, app) => set(v, app)),
      )
      .child(@ui.div().text_size(@kit.rem(0.8125)).child("\{self.rating} / 5")),
    ),
  )
  .child(
    bd_line(
      "尺寸",
      @kit.h_flex()
      .flex_wrap()
      .gap(16.0)
      .child(@kit.Rating::new("r-xs").value(2).with_size(XSmall))
      .child(@kit.Rating::new("r-sm").value(3).small())
      .child(@kit.Rating::new("r-lg").value(4).large()),
    ),
  )
  .child(
    bd_line(
      "禁用",
      @kit.h_flex().child(
        @kit.Rating::new("r-off").value(4).max(6).disabled(true),
      ),
    ),
  )
}

///|
fn InputsDemo::steppers(
  self : InputsDemo,
  cx : @ui.Context[InputsDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let items = () => {
    [
      @kit.StepperItem::new().title("账号").description("填写邮箱"),
      @kit.StepperItem::new().title("资料").description("姓名与头像"),
      @kit.StepperItem::new().title("验证").description("输入验证码"),
      @kit.StepperItem::new().title("完成"),
    ]
  }
  bd_section(
    "步骤条", "序号不大于当前步的指示点用主色，走过的连接线也用主色；点指示点跳到那一步，Tab 键依次走过各步",
  )
  .child(
    @kit.Stepper::new("stepper")
    .items(items())
    .selected_index(self.step)
    .on_click((step, _, app) => {
      entity.update(app, (this, cx) => {
        this.step = step
        cx.notify()
      })
    }),
  )
  .child(
    flow()
    .gap(32.0)
    .child(
      @ui.div()
      .w(220.0)
      .child(
        @kit.Stepper::new("stepper-v")
        .items([
          @kit.StepperItem::new().title("下单").description("2026-12-01"),
          @kit.StepperItem::new().title("发货").description("顺丰 SF123"),
          @kit.StepperItem::new().title("签收"),
        ])
        .vertical()
        .selected_index(self.vertical_step)
        .on_click((step, _, app) => {
          entity.update(app, (this, cx) => {
            this.vertical_step = step
            cx.notify()
          })
        }),
      ),
    )
    .child(
      @ui.div()
      .w(420.0)
      .min_w(0.0)
      .child(
        @kit.Stepper::new("stepper-c")
        .items([
          @kit.StepperItem::new().icon(Check).title("提交"),
          @kit.StepperItem::new().icon(Clock).title("审核"),
          @kit.StepperItem::new().icon(Info).title("通知"),
        ])
        .text_center(true)
        .selected_index(1),
      ),
    ),
  )
}

///|
fn InputsDemo::times(
  self : InputsDemo,
  cx : @ui.Context[InputsDemo],
) -> @ui.Div {
  let entity = cx.entity()
  bd_section(
    "时间选择", "整个输入框是一个 Tab 停靠点：数字键输入当前段，上下键加减，左右键或 Tab 换段，a、p 设上午下午；点右边的时钟按钮弹出面板点选",
  )
  .child(
    bd_line(
      "24 小时",
      @ui.div()
      .w(180.0)
      .child(
        @kit.TimePicker::new("time")
        .value(self.time)
        .on_change((time, _, app) => {
          entity.update(app, (this, cx) => {
            this.time = time
            cx.notify()
          })
        }),
      ),
    ),
  )
  .child(
    bd_line(
      "含秒",
      @ui.div()
      .w(200.0)
      .child(
        @kit.TimePicker::new("time-s")
        .value(self.time_seconds)
        .precision(Second)
        .on_change((time, _, app) => {
          entity.update(app, (this, cx) => {
            this.time_seconds = time
            cx.notify()
          })
        }),
      ),
    ),
  )
  .child(
    bd_line(
      "12 小时",
      @ui.div()
      .w(220.0)
      .child(
        @kit.TimePicker::new("time-12")
        .value(self.time_12)
        .hour_cycle(H12)
        .on_change((time, _, app) => {
          entity.update(app, (this, cx) => {
            this.time_12 = time
            cx.notify()
          })
        }),
      ),
    ),
  )
  .child(
    bd_line(
      "输入框",
      @kit.h_flex()
      .flex_wrap()
      .gap(12.0)
      .child(@kit.TimeField::new("tf").value(self.time).small())
      .child(@kit.TimeField::new("tf-invalid").invalid(true))
      .child(@kit.TimeField::new("tf-off").disabled(true)),
    ),
  )
}

///|
fn InputsDemo::colors(
  self : InputsDemo,
  cx : @ui.Context[InputsDemo],
) -> @ui.Div {
  let entity = cx.entity()
  bd_section(
    "取色器", "饱和度/明度面板、色相条、透明度条都能拖，方向键微调（Shift 十倍）；十六进制输入合法就立即生效；下面是色板",
  ).child(
    @kit.h_flex()
    .flex_wrap()
    .gap(24.0)
    .child(
      @kit.ColorPicker::new("color")
      .value(self.color)
      .label(@kit.color_to_hex(self.color))
      .on_change((color, _, app) => {
        entity.update(app, (this, cx) => {
          this.color = color
          cx.notify()
        })
      }),
    )
    .child(
      @kit.ColorPicker::new("color-opaque")
      .value(self.color_opaque)
      .alpha(false)
      .palette(false)
      .small()
      .on_change((color, _, app) => {
        entity.update(app, (this, cx) => {
          this.color_opaque = color
          cx.notify()
        })
      }),
    ),
  )
}

///|
fn InputsDemo::descriptions(self : InputsDemo, window : @ui.Window) -> @ui.Div {
  bd_section(
    "描述列表", "标签与值按列数排成若干行，条目可以跨列；分隔条独占一行",
  )
  .child(
    @kit.DescriptionList::new()
    .columns(if is_narrow(window) { 1 } else { 3 })
    .item("名称", "Moonbow", 1)
    .item("版本", "0.9.0", 1)
    .item("许可", "Apache-2.0", 1)
    .separator()
    .item("仓库", "github.com/xlz-star/moonbow", 2)
    .item("平台", "6", 1)
    .item("简介", "MoonBit 写的 GPUI 风格跨平台界面框架", 3),
  )
  .child(
    @kit.DescriptionList::vertical()
    .bordered(false)
    .columns(2)
    .item("状态", "运行中", 1)
    .item("端口", "8080", 1),
  )
}

///|
fn InputsDemo::hover_cards(
  self : InputsDemo,
  cx : @ui.Context[InputsDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let theme = @kit.Theme::global()
  bd_section(
    "悬停卡片", "鼠标停在触发元素上约 0.6 秒弹出，移开 0.3 秒后收起；移进卡片不收；键盘聚焦立即打开，Esc 收起；触屏上点一下切换",
  ).child(
    @kit.h_flex()
    .gap(16.0)
    .child(
      @kit.HoverCard::new("hover")
      .on_open_change((open, _, app) => {
        if open {
          entity.update(app, (this, cx) => {
            this.hover_opens += 1
            cx.notify()
          })
        }
      })
      .trigger(@kit.Button::new("hover-link").label("@moonbow").link())
      .content((_, _, _) => {
        @kit.v_flex()
        .w(240.0)
        .gap(6.0)
        .child(@ui.div().font_weight(600).child("Moonbow"))
        .child(
          @ui.div()
          .text_size(@kit.rem(0.8125))
          .text_color(theme.colors.muted_foreground)
          .child("MoonBit 写的跨平台界面框架，参照 Zed 的 GPUI。"),
        )
        .into_any()
      }),
    )
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(theme.colors.muted_foreground)
      .child("打开过 \{self.hover_opens} 次"),
    ),
  )
}

///|
pub impl @ui.Render for InputsDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  @kit.v_flex()
  .size_full()
  .gap(16.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(self.ratings(cx))
  .child(self.steppers(cx))
  .child(self.times(cx))
  .child(self.colors(cx))
  .child(self.descriptions(window))
  .child(self.hover_cards(cx))
  .into_any()
}
