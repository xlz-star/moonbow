// 触控、读屏、文字选择、原生视图和系统语言的演示页。验收 iOS 宿主接入时用：
//
// - 计数器：按钮的名字来自内容，读屏（或 Accessibility Inspector）能读出并激活；
// - 网页：`platform_view("webview", ...)` 嵌入 WKWebView（工厂在 `webview.c`），
//   “弹层”按钮弹出的卡片盖在网页上，触摸不会穿到网页；页面滚动时网页位置跟随；
// - 手势区：捏合缩放、双指旋转，数值显示在区域里；
// - 文字：可选文本和输入框，长按选词出现手柄、系统编辑菜单和放大镜，复制后粘贴到输入框；
// - 语言：标题、kit 对话框的按钮和布局方向跟随系统语言。

///|
const PAGE_HTML : String = "<meta name=viewport content='width=device-width,initial-scale=1'><body style='font:16px -apple-system;margin:0;padding:12px;background:#ecfeff' onclick='window.n=(window.n||0)+1;document.getElementById(\"t\").textContent=\"WebView taps: \"+window.n'><h2 id=t>WebView taps: 0</h2><p>原生 WKWebView 嵌在 Moonbow 画布上。</p><p>The quick brown fox jumps over the lazy dog.</p><p>Line 4</p><p>Line 5</p><p>Line 6</p><p>Line 7</p><p>Line 8</p><p>Line 9</p><p>Line 10</p><p>Line 11</p><p>Line 12</p></body>"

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
  mut pans : Int32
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
    pans: 0,
    scroll: @ui.ScrollHandle::new(),
    input: cx.new_entity(input => {
      @ui.TextInput::new(input, placeholder="粘贴到这里")
    }),
  }
}

///|
fn button(
  id : String,
  label : String,
  on_press : (@ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  @ui.div()
  .id(id)
  .px(16.0)
  .h(44.0)
  .flex_row()
  .items_center()
  .justify_center()
  .rounded(10.0)
  .border(1.0)
  .border_color(@scene.rgb(0xCBD5E1U))
  .bg(@scene.rgb(0xFFFFFFU))
  .text_size(16.0)
  .font_weight(600)
  .text_color(@scene.rgb(0x1E293BU))
  .active(s => s.bg(@scene.rgb(0xE2E8F0U)))
  .on_click((_, window, app) => on_press(window, app))
  .child(label)
}

///|
fn section(title : String) -> @ui.Div {
  @ui.div()
  .flex_none()
  .text_size(13.0)
  .font_weight(600)
  .text_color(@scene.rgb(0x64748BU))
  .child(title)
}

///|
pub impl @ui.Render for Demo with fn render(self, window, cx) {
  // 弹层打开时，边缘返回手势（和系统返回）先关弹层，而不是退出页面
  if self.popup {
    let entity = cx.entity()
    window.on_back("popup", (event, _, app) => {
      // 系统返回键发 Invoked；边缘手势松手时发 Released(进度, 速度)，由应用决定提交与否
      let commit = match event {
        Invoked => true
        Released(progress, velocity) => progress > 0.3 || velocity > 0.8
        _ => false
      }
      if commit {
        entity.update(app, (demo, cx) => {
          demo.popup = false
          cx.notify()
        })
      }
      true
    })
  }
  let degrees = (self.angle + self.live_angle) * 180.0 / 3.14159265
  let zoom = self.zoom * self.live_zoom
  @ui.div()
  .size_full()
  .bg(@scene.rgb(0xF8FAFCU))
  .child(
    @ui.div()
    .id("page")
    .size_full()
    .overflow_y_scroll(self.scroll)
    .flex_col()
    .gap(14.0)
    .p(16.0)
    .child(
      @ui.div()
      .flex_none()
      .text_size(22.0)
      .font_weight(700)
      .text_color(@scene.rgb(0x0F172AU))
      .child("触控与原生视图"),
    )
    .child(section("计数器（读屏验收）"))
    .child(
      @ui.div()
      .flex_none()
      .flex_row()
      .items_center()
      .gap(12.0)
      .child(
        @ui.div()
        .id("count")
        .text_size(40.0)
        .font_weight(700)
        .text_color(@scene.rgb(0x0F172AU))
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
      ),
    )
    .child(section("原生视图：WebView"))
    .child(
      @ui.div()
      .id("web-box")
      .flex_none()
      .w_full()
      .h(220.0)
      .child(
        @ui.platform_view(
          "webview",
          "web",
          params={ "html": PAGE_HTML },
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
          .absolute()
          .left(24.0)
          .top(36.0)
          .w(240.0)
          .p(16.0)
          .flex_col()
          .gap(10.0)
          .rounded(14.0)
          .bg(@scene.rgb(0xFFFFFFU))
          .border(1.0)
          .border_color(@scene.rgb(0xCBD5E1U))
          .shadow_lg()
          .child(
            @ui.div()
            .text_size(16.0)
            .text_color(@scene.rgb(0x0F172AU))
            .child("Moonbow 弹层"),
          )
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
      .flex_none()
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
        .text_color(@scene.rgb(0x475569U))
        .child(self.page),
      ),
    )
    .child(section("多指手势"))
    .child(
      @ui.div()
      .id("gesture-area")
      .flex_none()
      .w_full()
      .h(150.0)
      .flex_col()
      .items_center()
      .justify_center()
      .gap(8.0)
      .rounded(14.0)
      .bg(@scene.rgb(0xE0F2FEU))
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
      .on_two_finger_tap(
        cx.listener((this, _center, _, cx) => {
          this.pans += 1
          this.gesture = "双指轻点 \{this.pans} 次"
          cx.notify()
        }),
      )
      .child(
        @ui.div()
        .w(72.0)
        .h(72.0)
        .rounded(14.0)
        .bg(@scene.rgb(0x2563EBU))
        .scale(zoom)
        .rotate(self.angle + self.live_angle),
      )
      .child(
        @ui.div()
        .id("gesture-state")
        .text_size(13.0)
        .text_color(@scene.rgb(0x0C4A6EU))
        .child("缩放 \{zoom} · 旋转 \{degrees}° · \{self.gesture}"),
      ),
    )
    .child(section("文字选择"))
    .child(
      @ui.div()
      .flex_none()
      .child(
        @ui.text(
          "长按这段文字选词：出现选择手柄、系统编辑菜单和放大镜，复制之后粘贴到下面的输入框。",
        ).selectable(id="selectable-text"),
      ),
    )
    .child(@ui.div().flex_none().w_full().child(self.input))
    .child(section("系统语言"))
    .child(locale_section(window))
    // 留白让页面比一屏更长，滚动时原生视图要跟着页面走
    .child(@ui.div().flex_none().h(420.0)),
  )
  .child(
    // 浮在页面上的滚动按钮：用来验收网页跟随页面、被浮层盖住的部分被挖空
    @ui.div()
    .id("scroll-buttons")
    .absolute()
    .right(12.0)
    .top(110.0)
    .flex_col()
    .gap(8.0)
    .child(
      button(
        "scroll-up",
        "▲ 80",
        cx.handler((this, _, cx) => {
          this.scroll.scroll_by(-80.0)
          cx.notify()
        }),
      ),
    )
    .child(
      button(
        "scroll-down",
        "▼ 80",
        cx.handler((this, _, cx) => {
          this.scroll.scroll_by(80.0)
          cx.notify()
        }),
      ),
    ),
  )
  .into_any()
}
