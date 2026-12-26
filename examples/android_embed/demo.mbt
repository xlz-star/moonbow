// 触控、读屏、文字选择和原生视图的演示页。验收各平台宿主接入时用：
//
// - 计数器：按钮的名字来自内容，读屏能读出并激活；
// - 网页：`platform_view("webview", ...)` 嵌入系统 WebView（工厂见 `android/` 下的插件），
//   “弹层”按钮弹出的卡片盖在网页上，触摸不会穿到网页；
// - 手势区：捏合缩放、双指旋转，数值显示在区域里；
// - 文字：可选文本和输入框，长按选词出现手柄和系统编辑菜单，复制后粘贴到输入框；
// - 语言：标题和按钮文字跟随系统语言。

///|
struct Demo {
  mut count : Int32
  mut popup : Bool
  /// 手势区已经定下来的缩放和旋转，手势进行中另有 `live_*` 叠加
  mut zoom : Float
  mut angle : Float
  mut live_zoom : Float
  mut live_angle : Float
  mut gesture : String
  mut page : String
  mut volume : Double
  scroll : @ui.ScrollHandle
  input : @ui.Entity[@ui.TextInput]
}

///|
fn Demo::new(cx : @ui.Context[Demo]) -> Demo {
  {
    count: 0,
    popup: false,
    zoom: 1.0,
    angle: 0.0,
    live_zoom: 1.0,
    live_angle: 0.0,
    gesture: "两指捏合或旋转",
    page: "",
    volume: 40.0,
    scroll: @ui.ScrollHandle::new(),
    input: cx.new_entity(input => {
      @ui.TextInput::new(input, placeholder="粘贴到这里", style_fn=() => {
        @kit.input_style(size=Large)
      })
    }),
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
fn section(title : String) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .text_size(13.0)
  .font_weight(600)
  .text_color(c.muted_foreground)
  .child(title)
}

///|
pub impl @ui.Render for Demo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  window.set_background(c.background)
  let degrees = (self.angle + self.live_angle) * 180.0 / 3.14159265
  let zoom = self.zoom * self.live_zoom
  @ui.div()
  .size_full()
  .bg(c.background)
  .text_color(c.foreground)
  .child(
    @ui.div()
    .id("page")
    .size_full()
    .overflow_y_scroll(self.scroll)
    .flex_col()
    .gap(14.0)
    .p(16.0)
    .child(
      @ui.div().text_size(22.0).font_weight(700).child("触控与原生视图"),
    )
    .child(section("计数器（读屏验收）"))
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(12.0)
      .child(
        @ui.div()
        .id("count")
        .text_size(40.0)
        .font_weight(700)
        .child("\{self.count}"),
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
      )
      .child(
        button(
          "reset",
          "清零",
          cx.handler((this, _, cx) => {
            this.count = 0
            cx.notify()
          }),
        ),
      )
      .child(
        // 公告：读屏朗读一句话，不改界面
        button(
          "announce",
          "公告",
          cx.handler((_, window, _) => {
            window.announce("计数器公告：当前不变")
          }),
        ),
      ),
    )
    .child(
      // 滑块：读屏用 SET_PROGRESS 设值，用 SCROLL_FORWARD / BACKWARD 加减一档
      @kit.h_flex()
      .h(44.0)
      .flex_none()
      .items_center()
      .gap(12.0)
      .child("音量 \{self.volume.to_int()}")
      .child(
        @ui.div()
        .flex_1()
        .child(
          @kit.Slider::new("volume")
          .a11y_label("音量")
          .value(self.volume)
          .step(10.0)
          .on_change(
            cx.listener((this, value : Double, _, cx) => {
              this.volume = value
              cx.notify()
            }),
          ),
        ),
      ),
    )
    .child(section("原生视图：WebView"))
    .child(
      @ui.div()
      .w_full()
      .h(220.0)
      .flex_none()
      .child(
        @ui.platform_view(
          "webview",
          "web",
          params={ "url": "https://example.com/" },
          on_event=cx.listener((this, e : @ui.PlatformViewEvent, _, cx) => {
            this.page = match e {
              Created => "WebView 已创建"
              Failed(reason) => "WebView 失败：\{reason}"
              Destroyed => "WebView 已销毁"
            }
            cx.notify()
          }),
        )
        .size_full()
        .rounded(16.0)
        .overflow_hidden(),
      )
      .child(
        // 盖在网页上的弹层：网页在这块区域被挖空，触摸也不会穿过去
        if self.popup {
          @ui.div()
          .id("popup")
          .a11y_role(Dialog)
          .a11y_label("Moonbow 弹层")
          .a11y_modal()
          .a11y_on_dismiss(
            cx.handler((this, _, cx) => {
              this.popup = false
              cx.notify()
            }),
          )
          .absolute()
          .left(24.0)
          .top(36.0)
          .w(240.0)
          .p(16.0)
          .flex_col()
          .gap(10.0)
          .rounded(14.0)
          .bg(c.popover)
          .border(1.0)
          .border_color(c.border)
          .shadow_lg()
          .child(@ui.div().text_size(16.0).child("Moonbow 弹层"))
          .child(
            button(
              "popup-close",
              "关闭弹层",
              cx.handler((this, _, cx) => {
                this.popup = false
                cx.notify()
              }),
            ),
          )
          .into_any()
        } else {
          @ui.div().into_any()
        },
      ),
    )
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(12.0)
      .child(
        button(
          "popup-toggle",
          "弹层",
          cx.handler((this, _, cx) => {
            this.popup = !this.popup
            cx.notify()
          }),
        ),
      )
      .child(
        @ui.div()
        .id("page-status")
        .text_size(13.0)
        .text_color(c.muted_foreground)
        .child(self.page),
      ),
    )
    .child(section("多指手势"))
    .child(
      @ui.div()
      .id("gesture-area")
      .w_full()
      .h(150.0)
      .flex_none()
      .flex_col()
      .items_center()
      .justify_center()
      .gap(8.0)
      .rounded(14.0)
      .bg(c.accent)
      .on_pinch(
        cx.listener((this, e : @ui.PinchEvent, _, cx) => {
          match e {
            Begin(..) => this.gesture = "捏合开始"
            Update(scale~, ..) => {
              this.live_zoom = scale
              this.gesture = "捏合 \{scale}"
            }
            End(scale~, ..) => {
              this.zoom = (this.zoom * scale).max(0.4).min(2.5)
              this.live_zoom = 1.0
              this.gesture = "捏合结束 \{this.zoom}"
            }
            Cancel => this.live_zoom = 1.0
          }
          cx.notify()
        }),
      )
      .on_rotate(
        cx.listener((this, e : @ui.RotateEvent, _, cx) => {
          match e {
            Begin(..) => ()
            Update(angle~, ..) => this.live_angle = angle
            End(angle~, ..) => {
              this.angle = this.angle + angle
              this.live_angle = 0.0
            }
            Cancel => this.live_angle = 0.0
          }
          cx.notify()
        }),
      )
      .child(
        @ui.div()
        .w(72.0)
        .h(72.0)
        .rounded(14.0)
        .bg(c.primary)
        .scale(zoom)
        .rotate(self.angle + self.live_angle),
      )
      .child(
        @ui.div()
        .id("gesture-state")
        .text_size(13.0)
        .text_color(c.accent_foreground)
        .child("缩放 \{zoom} · 旋转 \{degrees}° · \{self.gesture}"),
      ),
    )
    .child(section("文字选择"))
    .child(
      @ui.text(
        "长按这段文字选词：出现选择手柄和系统编辑菜单，复制之后粘贴到下面的输入框。",
      ).selectable(id="selectable-text"),
    )
    .child(@ui.div().w_full().child(self.input))
    .child(
      section("留白：把页面滚动起来，网页跟着移动并被裁剪"),
    )
    .child(@ui.div().w_full().h(420.0).flex_none().rounded(14.0).bg(c.muted))
    .child(@ui.div().h(24.0)),
  )
  .into_any()
}
