// 鸿蒙宿主的验收示例：读屏（计数按钮）、多指手势（捏合、旋转、双指轻点）、文字选择（可选文字
// 和输入框）、原生视图（WebView，上面盖一张 Moonbow 弹层）。构建运行：
// `scripts/ohos.sh run examples/ohos_embed`，宿主一侧的 WebView 工厂在 `ohos/` 目录里。

///|
struct Demo {
  mut count : Int32
  /// 捏合：手势进行中的缩放 = 基准 × 手势累计
  mut base_scale : Float
  mut scale : Float
  mut base_angle : Float
  mut angle : Float
  mut taps : Int32
  mut overlay : Bool
  input : @ui.Entity[@ui.TextInput]
  scroll : @ui.ScrollHandle
}

///|
fn Demo::new(cx : @ui.Context[Demo]) -> Demo {
  {
    count: 0,
    base_scale: 1.0,
    scale: 1.0,
    base_angle: 0.0,
    angle: 0.0,
    taps: 0,
    overlay: false,
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="在这里输入，再粘贴", style_fn=() => {
        @kit.input_style(size=Large)
      })
    }),
    scroll: @ui.ScrollHandle::new(),
  }
}

///|
/// 手指好点的按钮，高 44 点。
fn button(
  id : String,
  label : String,
  on_click : (@ui.Window, @ui.App) -> Unit,
) -> @kit.Button {
  @kit.Button::new(id)
  .label(label)
  .outline()
  .refine(button => button.h(44.0).px(16.0).text_size(16.0))
  .on_click(on_click)
}

///|
fn card(title : String) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .w_full()
  .flex_col()
  .gap(10.0)
  .p(16.0)
  .rounded(14.0)
  .bg(c.popover)
  .border(1.0)
  .border_color(c.border)
  .child(
    @ui.div()
    .text_size(14.0)
    .font_weight(600)
    .text_color(c.muted_foreground)
    .child(title),
  )
}

///|
fn format_number(value : Float, digits : Int32) -> String {
  let factor : Float = if digits == 1 { 10.0 } else { 100.0 }
  let rounded = (value * factor).round() / factor
  "\{rounded}"
}

///|
pub impl @ui.Render for Demo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  window.set_background(c.background)
  @ui.div()
  .id("root")
  .size_full()
  .overflow_y_scroll(self.scroll)
  .bg(c.background)
  .text_color(c.foreground)
  .child(
    @ui.div()
    .w_full()
    .flex_col()
    .gap(14.0)
    .p(16.0)
    .child(
      @ui.div()
      .text_size(22.0)
      .font_weight(700)
      .child("Moonbow · 鸿蒙宿主验收"),
    )
    // 读屏：按钮名称“加一 +”，激活后计数变化；计数是实时区域
    .child(
      card("读屏与计数")
      .child(
        @ui.div()
        .id("count")
        .a11y_live(Polite)
        .text_size(48.0)
        .font_weight(700)
        .child("\{self.count}"),
      )
      .child(
        @ui.div()
        .flex_row()
        .gap(12.0)
        .child(
          button(
            "decrement",
            "减一 −",
            cx.handler((this, _, cx) => {
              this.count -= 1
              cx.notify()
            }),
          ),
        )
        .child(
          button(
            "increment",
            "加一 +",
            cx.handler((this, _, cx) => {
              this.count += 1
              cx.notify()
            }),
          ),
        ),
      ),
    )
    // 多指：捏合缩放、双指旋转、双指轻点
    .child(
      card("多指手势").child(
        @ui.div()
        .id("gestures")
        .a11y_label("手势演示区")
        .w_full()
        .h(150.0)
        .flex_col()
        .items_center()
        .justify_center()
        .gap(6.0)
        .rounded(12.0)
        .bg(c.accent)
        .on_pinch(
          cx.listener((this : Demo, e : @ui.PinchEvent, _, cx) => {
            match e {
              Update(scale~, ..) => this.scale = this.base_scale * scale
              End(scale~, ..) => {
                this.base_scale = this.base_scale * scale
                this.scale = this.base_scale
              }
              Cancel => this.scale = this.base_scale
              Begin(..) => ()
            }
            cx.notify()
          }),
        )
        .on_rotate(
          cx.listener((this : Demo, e : @ui.RotateEvent, _, cx) => {
            match e {
              Update(angle~, ..) => this.angle = this.base_angle + angle
              End(angle~, ..) => {
                this.base_angle = this.base_angle + angle
                this.angle = this.base_angle
              }
              Cancel => this.angle = this.base_angle
              Begin(..) => ()
            }
            cx.notify()
          }),
        )
        .on_two_finger_tap(
          cx.listener((this : Demo, _ : @ui.Point, _, cx) => {
            this.taps += 1
            cx.notify()
          }),
        )
        .child(
          @ui.div()
          .text_size(20.0)
          .font_weight(600)
          .child("缩放 \{format_number(self.scale, 2)}×"),
        )
        .child(
          @ui.div()
          .text_size(16.0)
          .child(
            "旋转 \{format_number(self.angle * 57.29578, 1)}°  双指轻点 \{self.taps}",
          ),
        )
        .child(
          @ui.div()
          .text_size(12.0)
          .text_color(c.muted_foreground)
          .child("用两根手指捏合、旋转或一起轻点"),
        ),
      ),
    )
    // 文字选择：长按选词，出现手柄和菜单，复制后粘贴到下面的输入框
    .child(
      card("文字选择")
      .child(
        @ui.div()
        .text_size(17.0)
        .child(
          @ui.text(
            "长按这段文字选词，拖动手柄调整范围，再点复制。Moonbow selection handles.",
          ).selectable(id="selectable"),
        ),
      )
      .child(self.input),
    )
    // 原生视图：WebView 在画布之上，下面的按钮弹出的 Moonbow 弹层要盖住它且触摸不穿透
    .child(
      card("原生视图（WebView）")
      .child(
        @ui.div()
        .w_full()
        .h(240.0)
        .child(
          @ui.platform_view("webview", "web", params={ "page": "demo" }, on_event=(
            e,
            _,
            _,
          ) => ignore(e))
          .w_full()
          .h(240.0)
          .rounded(16.0)
          .overflow_hidden(),
        )
        .child(
          if self.overlay {
            @ui.div()
            .id("overlay")
            .absolute()
            .top(16.0)
            .right(16.0)
            .w(170.0)
            .h(96.0)
            .p(12.0)
            .rounded(12.0)
            .bg(c.popover)
            .shadow_md()
            .occlude()
            .text_size(14.0)
            .on_click(
              cx.listener((this, _, _, cx) => {
                this.overlay = false
                cx.notify()
              }),
            )
            .child(
              "盖在 WebView 上的 Moonbow 弹层。点这里关闭，触摸不会穿到网页。",
            )
          } else {
            @ui.div()
          },
        ),
      )
      .child(
        button(
          "overlay",
          if self.overlay {
            "收起弹层"
          } else {
            "弹出弹层"
          },
          cx.handler((this, _, cx) => {
            this.overlay = !this.overlay
            cx.notify()
          }),
        ),
      ),
    )
    .child(@ui.div().h(40.0)),
  )
  .into_any()
}

///|
fn main {
  @ohos.run(@ui.App::new(), (window, app) => {
    @kit.setup(app)
    @kit.Theme::follow_system(window) |> ignore
    window.set_root(app.new_entity(Demo::new))
  })
}
