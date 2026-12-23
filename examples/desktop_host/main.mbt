// Windows、Linux 宿主演示（macOS 上同样能运行）：把桌面宿主的系统集成都用一遍。
//
// - 读屏：计数器的按钮是带名字的 `Button`，Windows 的讲述人、NVDA（UIA），Linux 的 Orca（AT-SPI）
//   能读到并按下；计数变化时发一条读屏公告；
// - 菜单栏：Windows 在系统标题栏下用原生菜单；自绘标题栏（`--custom-titlebar`）和 Linux 用 kit 的
//   `AppMenuBar`（Linux 没有系统级的窗口菜单栏）；
// - 托盘：Windows 的通知区域、Linux 的 StatusNotifierItem；左键切换弹层，右键弹菜单；
// - 系统通知：点击通知回到应用，窗口里显示“通知被点击”；
// - 自绘标题栏：`--custom-titlebar`，拖动、双击最大化、最小化、最大化、关闭；
// - 原生视图：Windows 上是子窗口里的原生 EDIT 文本框，Linux 不支持（看状态栏里的失败原因）；
// - 触控板：捏合（SDL 只在 Wayland 上发这个事件）；
// - 系统语言和滚动条设置：下面的“确定”按钮文字跟着系统语言变。
//
// 运行：`moon run examples/desktop_host --target native`，自绘标题栏加 `-- --custom-titlebar`。

///|
struct Shared {
  mut count : Int32
  mut popup : Bool
  mut scale : Float
  mut status : String
  mut view_status : String
}

///|
/// 菜单和托盘的回调读这份状态（它们拿不到视图实体）。
let shared : Shared = {
  count: 0,
  popup: false,
  scale: 1.0,
  status: "就绪",
  view_status: "原生视图：等待创建",
}

///|
let inc : @ui.Action = @ui.action("desktop_host::increment")

///|
let dec : @ui.Action = @ui.action("desktop_host::decrement")

///|
let reset : @ui.Action = @ui.action("desktop_host::reset")

///|
let toggle_popup : @ui.Action = @ui.action("desktop_host::toggle_popup")

///|
let send_notification : @ui.Action = @ui.action("desktop_host::notify")

///|
fn update_tray(app : @ui.App) -> Unit {
  app.set_tray(
    @ui.Tray::new(
      Text("MB"),
      tooltip="Moonbow 桌面宿主演示",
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
    @ui.MenuItem::menu("文件", [
      @ui.MenuItem::item("加一", action=inc),
      @ui.MenuItem::item("减一", action=dec),
      @ui.MenuItem::item("重置", action=reset).with_enabled(_ => {
        shared.count != 0
      }),
      @ui.MenuItem::separator(),
      @ui.MenuItem::item("发送通知", action=send_notification),
      @ui.MenuItem::separator(),
      @ui.MenuItem::standard(Quit),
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
    @ui.KeyBinding::new("ctrl-1", inc, context="DesktopHost"),
    @ui.KeyBinding::new("ctrl-2", dec, context="DesktopHost"),
    @ui.KeyBinding::new("ctrl-0", reset, context="DesktopHost"),
    @ui.KeyBinding::new("ctrl-shift-p", toggle_popup, context="DesktopHost"),
    @ui.KeyBinding::new(
      "ctrl-shift-n",
      send_notification,
      context="DesktopHost",
    ),
  ])
}

///|
/// 自绘标题栏和 Linux 没有系统菜单栏，由框架的 `AppMenuBar` 画同样的菜单。
fn owned_menus() -> Array[@kit.OwnedMenu] {
  [
    {
      name: "文件",
      items: [
        @kit.OwnedMenuItem::action("加一", inc),
        @kit.OwnedMenuItem::action("减一", dec),
        @kit.OwnedMenuItem::action("重置", reset, disabled=shared.count == 0),
        @kit.OwnedMenuItem::Separator,
        @kit.OwnedMenuItem::action("发送通知", send_notification),
      ],
    },
    {
      name: "视图",
      items: [
        @kit.OwnedMenuItem::action(
          "显示弹层",
          toggle_popup,
          checked=shared.popup,
        ),
      ],
    },
  ]
}

///|
struct Demo {
  focus : @ui.FocusHandle
  input : @ui.Entity[@ui.TextInput]
  menu_bar : @ui.Entity[@kit.AppMenuBar]
  scroll : @ui.ScrollHandle
  custom_titlebar : Bool
  mut pinch_base : Float
}

///|
fn Demo::new(
  app : @ui.App,
  custom_titlebar : Bool,
  cx : @ui.Context[Demo],
) -> Demo {
  {
    focus: cx.focus_handle(),
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="输入文字，试试编辑菜单")
    }),
    menu_bar: @kit.AppMenuBar::new(app, owned_menus()),
    scroll: @ui.ScrollHandle::new(),
    custom_titlebar,
    pinch_base: 1.0,
  }
}

///|
fn Demo::add(
  self : Demo,
  delta : Int32,
  window : @ui.Window,
  cx : @ui.Context[Demo],
) -> Unit {
  shared.count += delta
  shared.status = "计数 \{shared.count}"
  println("Moonbow: 计数 \{shared.count}")
  update_tray(cx.app())
  self.reload_menu(cx)
  window.announce("计数 \{shared.count}")
  cx.notify()
}

///|
fn Demo::clear(
  self : Demo,
  window : @ui.Window,
  cx : @ui.Context[Demo],
) -> Unit {
  shared.count = 0
  shared.status = "已重置"
  update_tray(cx.app())
  self.reload_menu(cx)
  window.announce("计数已重置")
  cx.notify()
}

///|
fn Demo::reload_menu(self : Demo, cx : @ui.Context[Demo]) -> Unit {
  let menus = owned_menus()
  self.menu_bar.update(cx.app(), (bar, cx) => bar.reload(menus, cx))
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
      id="desktop-host-demo",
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
  @ui.div()
  .id(id)
  .px(14.0)
  .h(34.0)
  .flex_row()
  .items_center()
  .justify_center()
  .rounded(8.0)
  .border(1.0)
  .border_color(@scene.rgb(0xCBD5E1U))
  .bg(@scene.rgb(0xFFFFFFU))
  .text_size(14.0)
  .font_weight(500)
  .text_color(@scene.rgb(0x1E293BU))
  .cursor_pointer()
  .hover(s => s.bg(@scene.rgb(0xF1F5F9U)))
  .active(s => s.bg(@scene.rgb(0xE2E8F0U)))
  .on_click(on_click)
  .child(label)
}

///|
fn caption(text : String) -> @ui.Div {
  @ui.div().text_size(13.0).text_color(@scene.rgb(0x475569U)).child(text)
}

///|
pub impl @ui.Render for Demo with fn render(self, window, cx) {
  if window.focused_id() is None {
    self.focus.focus(window)
  }
  let strings = @kit.KitStrings::of(window)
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
  let chrome = @ui.WindowChrome::global()
  let left = @ui.div()
    .w(340.0)
    .h_full()
    .p(20.0)
    .flex_col()
    .gap(12.0)
    .bg(@scene.rgb(0xF8FAFCU))
    .child(
      @ui.div()
      .text_size(56.0)
      .font_weight(700)
      .text_color(@scene.rgb(0x0F172AU))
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
      ),
    )
    .child(
      @ui.div()
      .px(10.0)
      .py(6.0)
      .rounded(8.0)
      .border(1.0)
      .border_color(@scene.rgb(0xCBD5E1U))
      .bg(@scene.rgb(0xFFFFFFU))
      .text_size(14.0)
      .child(self.input),
    )
    .child(
      @ui.div()
      .id("gestures")
      .h(64.0)
      .rounded(10.0)
      .bg(@scene.rgb(0xE0F2FEU))
      .flex_col()
      .items_center()
      .justify_center()
      .text_size(13.0)
      .text_color(@scene.rgb(0x0C4A6E))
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
      .child("触控板捏合（Wayland）")
      .child("缩放 \{shared.scale.to_string()}"),
    )
    .child(
      caption(
        "系统语言下的“确定”：\{strings.ok} / \{strings.cancel}  布局方向：\{if @ui.LayoutDirection::global(cx.app()).is_rtl() { "从右往左" } else { "从左往右" }}",
      ),
    )
    .child(caption("状态：\{shared.status}"))
    .child(
      caption(
        "滚动条：\{if cx.app().scrollbar_visibility() is Always { "总是显示" } else { "滚动时显示" }}  窗口：\{if (chrome.is_maximized)(window) { "已最大化" } else { "原尺寸" }}",
      ),
    )
    .child(caption(shared.view_status))
    .child(
      @ui.div()
      .id("scroll-list")
      .flex_1()
      .min_h(0.0)
      .rounded(8.0)
      .border(1.0)
      .border_color(@scene.rgb(0xCBD5E1U))
      .overflow_y_scroll(self.scroll)
      .child(rows),
    )
  let popup = @ui.div()
    .id("popup-card")
    .absolute()
    .top(24.0)
    .right(16.0)
    .w(240.0)
    .h(130.0)
    .p(16.0)
    .rounded(14.0)
    .bg(@scene.rgb(0xFFFFFFU))
    .border(1.0)
    .border_color(@scene.rgb(0xCBD5E1U))
    .shadow_lg()
    .occlude()
    .flex_col()
    .gap(8.0)
    .text_color(@scene.rgb(0x0F172AU))
    .child(@ui.div().text_size(16.0).font_weight(600).child("Moonbow 弹层"))
    .child(
      @ui.div()
      .text_size(13.0)
      .child("盖在原生视图上面，点这里不会穿透。"),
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
  let native = @ui.div()
    .flex_1()
    .h_full()
    .p(24.0)
    .child(
      @ui.platform_view(
        "edit",
        "demo-edit",
        params=Json::object({
          "text": Json::string("这是原生 EDIT 文本框（Windows）"),
          "multiline": Json::boolean(true),
        }),
        on_event=(event, _, _) => {
          match event {
            Created => shared.view_status = "原生视图：已创建"
            Failed(reason) => {
              shared.view_status = "原生视图失败：\{reason}"
              println("Moonbow: 原生视图失败：\{reason}")
            }
            Destroyed => shared.view_status = "原生视图：已销毁"
          }
        },
      ).size_full(),
    )
  if shared.popup {
    native.child(popup) |> ignore
  }
  let root = @ui.div()
    .size_full()
    .flex_col()
    .bg(@scene.rgb(0xFFFFFFU))
    .key_context("DesktopHost")
    .track_focus(self.focus)
    .on_action(inc, cx.handler((this, window, cx) => this.add(1, window, cx)))
    .on_action(dec, cx.handler((this, window, cx) => this.add(-1, window, cx)))
    .on_action(reset, cx.handler((this, window, cx) => this.clear(window, cx)))
    .on_action(
      toggle_popup,
      cx.handler((this, _, cx) => {
        shared.popup = !shared.popup
        this.reload_menu(cx)
        cx.notify()
      }),
    )
    .on_action(
      send_notification,
      cx.handler((this, _, cx) => this.notify_user(cx)),
    )
  if self.custom_titlebar {
    root.child(
      @kit.TitleBar::new().child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(12.0)
        .child(
          @ui.div()
          .text_size(13.0)
          .font_weight(600)
          .child("Moonbow · 桌面宿主"),
        )
        .child(@ui.div().h(26.0).child(self.menu_bar)),
      ),
    )
    |> ignore
  } else if @host.LINUX {
    // Linux 没有系统菜单栏：窗口里画框架自己的
    root.child(@ui.div().h(30.0).child(self.menu_bar)) |> ignore
  }
  root
  .child(@ui.div().flex_1().min_h(0.0).flex_row().child(left).child(native))
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @kit.setup(app)
  install_menus(app)
  update_tray(app)
  app.on_notification_click((id, _) => {
    println("Moonbow: 通知 \{id} 被点击")
  })
  let custom = @env.args().contains("--custom-titlebar")
  let options = @platform.WindowOptions::new(
    title="Moonbow 桌面宿主",
    width=960.0,
    height=640.0,
    background=@scene.rgb(0xFFFFFFU),
    titlebar=if custom { Custom } else { Standard },
  )
  @platform.run(app, options, (window, app) => {
    @kit.Theme::follow_system(window) |> ignore
    window.set_root(app.new_entity(cx => Demo::new(app, custom, cx)))
  })
}
