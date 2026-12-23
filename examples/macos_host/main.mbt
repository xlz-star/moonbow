// macOS 宿主演示：把框架的系统集成都用一遍。
//
// - 读屏：计数器的按钮是带名字的 `Button`，VoiceOver 或 Accessibility Inspector 能读到并按下；
//   计数变化时发一条读屏公告；
// - 菜单栏：应用菜单、文件、编辑（标准项）、视图（勾选）、窗口；快捷键从按键绑定反查，
//   “重置”在计数为 0 时变灰；
// - 托盘：状态栏里显示计数，右键弹菜单，左键切换弹层；
// - 系统通知：点击通知回到应用，窗口里显示“通知被点击”；
// - 自绘标题栏：拖动、双击缩放、红绿灯留位；
// - 原生视图：右侧是 WKWebView，“弹层”盖在它上面，点击弹层不会穿透到网页；
// - 触控板：在“手势区”里捏合、旋转；
// - 系统语言和滚动条设置：下面的“确定”按钮文字跟着系统语言变。
//
// 要看到系统通知，要从 `.app` 里运行（见 `docs/host-macos.md`）。

///|
/// 登记 `webview` 原生视图的工厂（`webview.c`）。
extern "C" fn register_webview() = "macos_host_register_webview"

///|
struct Shared {
  mut count : Int32
  mut popup : Bool
  mut scale : Float
  mut angle : Float
  mut status : String
}

///|
/// 菜单和托盘的回调读这份状态（它们拿不到视图实体）。
let shared : Shared = {
  count: 0,
  popup: false,
  scale: 1.0,
  angle: 0.0,
  status: "就绪",
}

///|
let inc : @ui.Action = @ui.action("macos_host::increment")

///|
let dec : @ui.Action = @ui.action("macos_host::decrement")

///|
let reset : @ui.Action = @ui.action("macos_host::reset")

///|
let toggle_popup : @ui.Action = @ui.action("macos_host::toggle_popup")

///|
let send_notification : @ui.Action = @ui.action("macos_host::notify")

///|
let page_html : String =
  #|<!doctype html><meta charset="utf-8">
  #|<body style="font:15px -apple-system,sans-serif;margin:0;padding:24px;background:#0f172a;color:#e2e8f0">
  #|<h2 style="margin-top:0">WKWebView 嵌入</h2>
  #|<p style="max-width:260px">这是原生网页视图。右上角的按钮是网页自己的，点它会加一。</p>
  #|<p>点击次数：<b id="n" style="font-size:28px">0</b></p>
  #|<button id="b" onclick="document.getElementById('n').textContent=++window.c"
  #| style="position:fixed;top:40px;right:30px;width:220px;height:80px;font-size:20px;border-radius:12px;border:0;background:#38bdf8;color:#0f172a">网页按钮</button>
  #|<script>window.c=0</script>
  #|</body>

///|
fn update_tray(app : @ui.App) -> Unit {
  app.set_tray(
    @ui.Tray::new(
      Text("MB"),
      tooltip="Moonbow macOS 宿主演示",
      title="\{shared.count}",
      menu=[
        @ui.MenuItem::item("加一", action=inc),
        @ui.MenuItem::item("重置", action=reset).with_enabled(_ => {
          shared.count != 0
        }),
        @ui.MenuItem::item("显示弹层", action=toggle_popup).with_checked(_ => {
          shared.popup
        }),
        @ui.MenuItem::separator(),
        @ui.MenuItem::standard(Quit),
      ],
      on_click=(click, app) => {
        if click is Left {
          shared.popup = !shared.popup
          shared.status = "托盘左键：弹层 \{shared.popup}"
          println("Moonbow: 托盘左键点击")
          app.refresh_windows()
        }
      },
    ),
  )
}

///|
fn install_menus(app : @ui.App) -> Unit {
  app.set_menu_bar([
    @ui.MenuItem::app_menu(first=[
      @ui.MenuItem::item("偏好设置…", on_select=app => {
        shared.status = "选了偏好设置"
        println("Moonbow: 偏好设置")
        app.refresh_windows()
      }).with_shortcut("cmd-,"),
    ]),
    @ui.MenuItem::menu("文件", [
      @ui.MenuItem::item("加一", action=inc),
      @ui.MenuItem::item("减一", action=dec),
      @ui.MenuItem::item("重置", action=reset).with_enabled(_ => {
        shared.count != 0
      }),
      @ui.MenuItem::separator(),
      @ui.MenuItem::item("发送通知", action=send_notification),
    ]),
    @ui.MenuItem::edit_menu(title="编辑"),
    @ui.MenuItem::menu("视图", [
      @ui.MenuItem::item("显示弹层", action=toggle_popup).with_checked(_ => {
        shared.popup
      }),
    ]),
    @ui.MenuItem::window_menu(title="窗口"),
  ])
  app.bind_keys([
    @ui.KeyBinding::new("cmd-1", inc, context="MacHost"),
    @ui.KeyBinding::new("cmd-2", dec, context="MacHost"),
    @ui.KeyBinding::new("cmd-0", reset, context="MacHost"),
    @ui.KeyBinding::new("cmd-shift-p", toggle_popup, context="MacHost"),
    @ui.KeyBinding::new("cmd-shift-n", send_notification, context="MacHost"),
  ])
}

///|
struct Demo {
  focus : @ui.FocusHandle
  input : @ui.Entity[@ui.TextInput]
  scroll : @ui.ScrollHandle
  web_scroll : @ui.ScrollHandle
  mut pinch_base : Float
  mut rotate_base : Float
}

///|
fn Demo::new(cx : @ui.Context[Demo]) -> Demo {
  {
    focus: cx.focus_handle(),
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="输入文字，试试编辑菜单", style={
        ..@ui.TextInputStyle::default(),
        // 背景透明、文字颜色继承外层，浅色深色主题下都看得清
        background: { r: 0.0, g: 0.0, b: 0.0, a: 0.0, },
        text_color: None,
        border_width: 0.0,
      })
    }),
    scroll: @ui.ScrollHandle::new(),
    web_scroll: @ui.ScrollHandle::new(),
    pinch_base: 1.0,
    rotate_base: 0.0,
  }
}

///|
fn Demo::add(
  self : Demo,
  delta : Int32,
  window : @ui.Window,
  cx : @ui.Context[Demo],
) -> Unit {
  ignore(self)
  shared.count += delta
  shared.status = "计数 \{shared.count}"
  println("Moonbow: 计数 \{shared.count}")
  update_tray(cx.app())
  window.announce("计数 \{shared.count}")
  cx.notify()
}

///|
fn Demo::clear(
  self : Demo,
  window : @ui.Window,
  cx : @ui.Context[Demo],
) -> Unit {
  ignore(self)
  shared.count = 0
  shared.status = "已重置"
  update_tray(cx.app())
  window.announce("计数已重置")
  cx.notify()
}

///|
fn Demo::notify_user(self : Demo, cx : @ui.Context[Demo]) -> Unit {
  ignore(self)
  shared.status = "通知已发出"
  cx
  .app()
  .post_notification(
    @ui.Notification::new(
      "Moonbow",
      "点击这条通知回到应用",
      id="macos-host-demo",
      // 验收和演示都不需要提示音
      silent=true,
      on_click=app => {
        shared.status = "通知被点击"
        println("Moonbow: 通知被点击")
        app.refresh_windows()
      },
    ),
  )
  |> ignore
  cx.notify()
}

///|
fn button(
  id : String,
  label : String,
  on_click : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .id(id)
  .px(14.0)
  .h(34.0)
  .flex_row()
  .items_center()
  .justify_center()
  .rounded(8.0)
  .border(1.0)
  .border_color(c.border)
  .bg(c.secondary)
  .text_size(14.0)
  .font_weight(500)
  .text_color(c.foreground)
  .cursor_pointer()
  .hover(s => s.bg(c.muted))
  .active(s => s.bg(c.accent))
  .on_click(on_click)
  .child(label)
}

///|
pub impl @ui.Render for Demo with fn render(self, window, cx) {
  if window.focused_id() is None {
    self.focus.focus(window)
  }
  let strings = @kit.KitStrings::of(window)
  let c = @kit.Theme::global().colors
  let degrees = (shared.angle * 180.0 / 3.1415927).round()
  let rows = @ui.div().flex_col()
  for i in 0..<30 {
    rows.child(
      @ui.div()
      .id("row-\{i}")
      .px(10.0)
      .h(28.0)
      .text_size(13.0)
      .child("第 \{i} 行"),
    )
    |> ignore
  }
  let left = @ui.div()
    .w(320.0)
    .h_full()
    .p(20.0)
    .flex_col()
    .gap(12.0)
    .bg(c.background)
    .text_color(c.foreground)
    .child(
      @ui.div()
      .text_size(56.0)
      .font_weight(700)
      .text_color(c.foreground)
      .child("\{shared.count}"),
    )
    .child(
      @ui.div()
      .flex_row()
      .gap(8.0)
      .child(
        button(
          "inc",
          "加一 +",
          cx.listener((this, _, window, cx) => this.add(1, window, cx)),
        ),
      )
      .child(
        button(
          "dec",
          "减一 −",
          cx.listener((this, _, window, cx) => this.add(-1, window, cx)),
        ),
      )
      .child(
        button(
          "reset",
          "重置",
          cx.listener((this, _, window, cx) => this.clear(window, cx)),
        ),
      ),
    )
    .child(
      @ui.div()
      .flex_row()
      .gap(8.0)
      .child(
        button(
          "notify",
          "发送通知",
          cx.listener((this, _, _, cx) => this.notify_user(cx)),
        ),
      )
      .child(
        button(
          "popup",
          "弹层",
          cx.listener((_, _, _, cx) => {
            shared.popup = !shared.popup
            cx.notify()
          }),
        ),
      )
      .child(
        button(
          "scroll-web",
          "滚动网页",
          cx.listener((this, _, _, cx) => {
            this.web_scroll.scroll_to(
              if this.web_scroll.offset() == 0.0 {
                220.0
              } else {
                0.0
              },
            )
            cx.notify()
          }),
        ),
      ),
    )
    .child(
      @ui.div()
      .flex_row()
      .gap(8.0)
      .child(
        button(
          "zoom",
          "缩放窗口",
          cx.listener((_, _, window, cx) => {
            (@ui.WindowChrome::global().toggle_maximize)(window, cx.app())
            cx.notify()
          }),
        ),
      )
      .child(
        button(
          "dblclick",
          "模拟双击标题栏",
          cx.listener((_, _, window, cx) => {
            (@ui.WindowChrome::global().double_click)(window, cx.app())
            cx.notify()
          }),
        ),
      ),
    )
    .child(
      @ui.div()
      .px(10.0)
      .py(6.0)
      .rounded(8.0)
      .border(1.0)
      .border_color(c.border)
      .bg(c.background)
      .text_size(14.0)
      .child(self.input),
    )
    .child(
      @ui.div()
      .id("gestures")
      .h(88.0)
      .rounded(10.0)
      .bg(c.accent)
      .flex_col()
      .items_center()
      .justify_center()
      .text_size(13.0)
      .text_color(c.accent_foreground)
      .on_pinch(
        cx.listener((this, e : @ui.PinchEvent, _, cx) => {
          match e {
            Begin(..) => this.pinch_base = shared.scale
            Update(scale~, ..) =>
              shared.scale = (this.pinch_base * scale).clamp(min=0.2, max=8.0)
            End(..) => this.pinch_base = shared.scale
            Cancel => shared.scale = this.pinch_base
          }
          cx.notify()
        }),
      )
      .on_rotate(
        cx.listener((this, e : @ui.RotateEvent, _, cx) => {
          match e {
            Begin(..) => this.rotate_base = shared.angle
            Update(angle~, ..) => shared.angle = this.rotate_base + angle
            End(..) => this.rotate_base = shared.angle
            Cancel => shared.angle = this.rotate_base
          }
          cx.notify()
        }),
      )
      .child("触控板手势区：捏合、旋转")
      .child("缩放 \{shared.scale.to_string()}  旋转 \{degrees}°"),
    )
    .child(
      @ui.div()
      .text_size(13.0)
      .text_color(c.muted_foreground)
      .child(
        "系统语言下的“确定”：\{strings.ok} / \{strings.cancel}",
      ),
    )
    .child(
      @ui.div()
      .text_size(13.0)
      .text_color(c.muted_foreground)
      .child("状态：\{shared.status}"),
    )
    .child(
      @ui.div()
      .text_size(13.0)
      .text_color(c.muted_foreground)
      .child(
        "滚动条：\{if cx.app().scrollbar_visibility() is Always { "总是显示" } else { "滚动时显示" }}  窗口：\{if (@ui.WindowChrome::global().is_maximized)(window) { "已缩放" } else { "原尺寸" }}",
      ),
    )
    .child(
      @ui.div()
      .id("scroll-list")
      .flex_1()
      .min_h(0.0)
      .rounded(8.0)
      .border(1.0)
      .border_color(c.border)
      .overflow_y_scroll(self.scroll)
      .child(rows),
    )
  let popup = @ui.div()
    .id("popup-card")
    .absolute()
    .top(24.0)
    .right(16.0)
    .w(260.0)
    .h(150.0)
    .p(16.0)
    .rounded(14.0)
    .bg(c.popover)
    .border(1.0)
    .border_color(c.border)
    .shadow_lg()
    .occlude()
    .flex_col()
    .gap(8.0)
    .text_color(c.popover_foreground)
    .child(@ui.div().text_size(16.0).font_weight(600).child("Moonbow 弹层"))
    .child(
      @ui.div()
      .text_size(13.0)
      .child("盖在网页上面，点这里不会穿透到网页按钮。"),
    )
    .child(
      button(
        "popup-close",
        "关闭",
        cx.listener((_, _, _, cx) => {
          shared.popup = false
          cx.notify()
        }),
      ),
    )
  // 网页放在滚动容器里：滚动时视图被裁掉一部分；视图自带圆角，蒙版要保留圆角。
  // 弹层是右栏的子元素，不随内容滚动
  let filler = @ui.div().flex_col().gap(8.0).text_size(13.0)
  for i in 0..<12 {
    filler.child(@ui.div().child("网页下面的内容 \{i}")) |> ignore
  }
  let web = @ui.div()
    .flex_1()
    .h_full()
    .bg(c.background)
    .text_color(c.muted_foreground)
    .child(
      @ui.div()
      .id("web-scroll")
      .size_full()
      .overflow_y_scroll(self.web_scroll)
      .child(
        @ui.div()
        .flex_col()
        .p(16.0)
        .gap(12.0)
        .child(
          @ui.platform_view(
            "webview",
            "demo-web",
            params=Json::object({ "html": Json::string(page_html) }),
            on_event=(event, _, _) => {
              match event {
                Failed(reason) =>
                  println("Moonbow: 原生视图失败：\{reason}")
                _ => ()
              }
            },
          )
          .w_full()
          .h(520.0)
          .rounded(18.0)
          .overflow_hidden(),
        )
        .child(filler),
      ),
    )
  if shared.popup {
    web.child(popup) |> ignore
  }
  @ui.div()
  .size_full()
  .flex_col()
  .bg(c.background)
  .key_context("MacHost")
  .track_focus(self.focus)
  .on_action(inc, cx.handler((this, window, cx) => this.add(1, window, cx)))
  .on_action(dec, cx.handler((this, window, cx) => this.add(-1, window, cx)))
  .on_action(reset, cx.handler((this, window, cx) => this.clear(window, cx)))
  .on_action(
    toggle_popup,
    cx.handler((_, _, cx) => {
      shared.popup = !shared.popup
      cx.notify()
    }),
  )
  .on_action(
    send_notification,
    cx.handler((this, _, cx) => this.notify_user(cx)),
  )
  .child(
    @kit.TitleBar::new()
    .child(
      @ui.div()
      .text_size(13.0)
      .font_weight(600)
      .child("Moonbow · macOS 宿主"),
    )
    .control(
      @ui.div()
      .mr(12.0)
      .flex_row()
      .gap(8.0)
      .child(
        button(
          "theme",
          if @kit.Theme::global().is_dark() {
            "切到浅色"
          } else {
            "切到深色"
          },
          cx.listener((_, _, _, cx) => {
            @kit.Theme::change(
              if @kit.Theme::global().is_dark() {
                Light
              } else {
                Dark
              },
              cx.app(),
            )
          }),
        ),
      )
      .child(
        button(
          "titlebar-notify",
          "通知",
          cx.listener((this, _, _, cx) => this.notify_user(cx)),
        ),
      ),
    ),
  )
  .child(@ui.div().flex_1().min_h(0.0).flex_row().child(left).child(web))
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @kit.setup(app)
  register_webview()
  install_menus(app)
  update_tray(app)
  // 应用是被点击通知启动的时候，发通知时给的回调已经没有了，只有这里收得到
  app.on_notification_click((id, app) => {
    println("Moonbow: 通知 \{id} 被点击")
    shared.status = "通知 \{id} 被点击"
    app.refresh_windows()
  })
  let options = @platform.WindowOptions::new(
    title="Moonbow macOS 宿主",
    width=900.0,
    height=620.0,
    background=@scene.rgb(0xFFFFFFU),
    titlebar=Custom,
  )
  @platform.run(app, options, (window, app) => {
    // 跟随系统的浅色、深色；窗口里的“切到深色”按钮可以手动切换
    @kit.Theme::follow_system(window) |> ignore
    window.set_root(app.new_entity(Demo::new))
  })
}
