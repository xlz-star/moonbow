// 窗口的演示：当前窗口的位置、大小、状态和显示器，移动、最大化、全屏等操作，浮动面板、模态子窗口、
// 弹层窗口和毛玻璃窗口，以及菜单、选择框超出窗口的开关。小窗口里放的就是菜单页、下拉选择页。只有
// 一个窗口的平台（手机、网页）上按钮是禁用的。

///|
pub struct WindowsDemo {
  /// 开着的弹层窗口，再点一次关掉
  mut popup : @ui.Window?
  mut on_top : Bool
  mut resizable : Bool
  /// 订阅了窗口位置变化
  mut observing : Bool
}

///|
pub fn WindowsDemo::new(_cx : @ui.Context[WindowsDemo]) -> WindowsDemo {
  { popup: None, on_top: false, resizable: true, observing: false, }
}

///|
/// 子窗口的内容：一句说明、一个计数按钮和关闭按钮。
priv struct ChildWindow {
  text : String
  mut clicks : Int32
  transparent : Bool
}

///|
impl @ui.Render for ChildWindow with fn render(self, _window, cx) {
  let theme = @kit.Theme::global()
  let content = @kit.v_flex()
    .size_full()
    .p(16.0)
    .gap(12.0)
    .text_color(theme.colors.foreground)
    .child(self.text)
    .child(
      row(cx.app())
      .child(
        @kit.Button::new("count")
        .label("点了 \{self.clicks} 次")
        .small()
        .outline()
        .on_click(
          cx.handler((this, _, cx) => {
            this.clicks += 1
            cx.notify()
          }),
        ),
      )
      .child(
        @kit.Button::new("close")
        .label("关闭")
        .small()
        .outline()
        .on_click((window, _) => window.request_close() |> ignore),
      ),
    )
  if !self.transparent {
    content.bg(theme.colors.background) |> ignore
  }
  content.into_any()
}

///|
fn wd_open(
  window : @ui.Window,
  title : String,
  text : String,
  kind : @ui.WindowKind,
  backdrop~ : @ui.WindowBackdrop = Opaque,
  opened~ : (@ui.Window) -> Unit = _ => (),
) -> Unit {
  window
  .app()
  .open_window(
    (child, app) => {
      child.set_root(
        app.new_entity(_ => ChildWindow::{
          text,
          clicks: 0,
          transparent: backdrop != Opaque,
        }),
      )
      opened(child)
    },
    title~,
    width=300.0,
    height=150.0,
    kind~,
    parent=window,
    backdrop~,
  )
}

///|
/// 在一个小窗口里打开展示页的某一页：菜单、下拉框放不下，看它们怎么超出窗口。
fn[V : @ui.Render] wd_open_page(
  window : @ui.Window,
  title : String,
  build : (@ui.Context[V]) -> V,
) -> Unit {
  window
  .app()
  .open_window(
    (child, app) => {
      let page = app.new_entity(build)
      let scroll = @ui.ScrollHandle::new()
      child.set_root(
        app.new_entity(_ => {
          @kit.Root::new(() => {
            @ui.div()
            .id("page")
            .size_full()
            .overflow_y_scroll(scroll)
            .child(@ui.view(page))
            .into_any()
          })
        }),
      )
    },
    title~,
    width=420.0,
    height=320.0,
    parent=window,
  )
}

///|
fn wd_describe(window : @ui.Window) -> Array[(String, String)] {
  let app = window.app()
  let n = (value : Float) => value.round().to_int().to_string()
  let area = (b : @scene.Bounds) => {
    "(\{n(b.x)}, \{n(b.y)}) \{n(b.width)} x \{n(b.height)}"
  }
  let lines : Array[(String, String)] = []
  match window.geometry() {
    Some(geometry) => {
      let at = match geometry.position {
        Some(p) => "(\{n(p.x)}, \{n(p.y)})"
        None => "系统不告诉应用"
      }
      lines.push(("位置", at))
      lines.push(("大小", "\{n(geometry.width)} x \{n(geometry.height)}"))
      lines.push(
        (
          "状态",
          match geometry.state {
            Normal => "普通"
            Minimized => "最小化"
            Maximized => "最大化"
            Fullscreen => "全屏"
          },
        ),
      )
    }
    None => lines.push(("位置", "这个平台只有一个画面"))
  }
  let current = window.display().map(d => d.id)
  for i, display in app.displays() {
    let here = if current == Some(display.id) {
      "，窗口在这里"
    } else {
      ""
    }
    let name = if display.name.is_empty() { "屏幕" } else { display.name }
    lines.push(
      (
        "显示器 \{i + 1}",
        "\{name}，\{area(display.bounds)}，可用 \{area(display.work_area)}，缩放 \{display.scale}\{here}",
      ),
    )
  }
  lines
}

///|
pub impl @ui.Render for WindowsDemo with fn render(self, window, cx) {
  let app = cx.app()
  let this = cx.entity()
  if !self.observing {
    self.observing = true
    let refresh = (app : @ui.App) => this.update(app, (_, cx) => cx.notify())
    let geometry = window.observe_geometry((_, _, app) => refresh(app))
    let displays = app.observe_displays(refresh)
    cx.on_release((_, _) => {
      geometry.unsubscribe()
      displays.unsubscribe()
    })
    |> ignore
  }
  let button = (
    id : String,
    label : String,
    feature : @ui.WindowFeature,
    run : (@ui.Window, @ui.App) -> Unit,
  ) => {
    @kit.Button::new(id)
    .label(label)
    .small()
    .outline()
    .disabled(!app.supports(feature))
    .on_click(run)
  }
  let info = @kit.v_flex().gap(6.0)
  for entry in wd_describe(window) {
    info.child(line(app, entry.0, @ui.div().child(entry.1))) |> ignore
  }
  let state = section(
      "位置和状态", "移动、缩放窗口时跟着变；下次启动回到原处，见 docs/windows.md",
    )
    .child(info)
    .child(
      row(app)
      .child(
        button("maximize", "最大化", State, (w, _) => w.maximize() |> ignore),
      )
      .child(
        button("fullscreen", "全屏", State, (w, _) => {
          w.set_fullscreen(true) |> ignore
        }),
      )
      .child(
        button("minimize", "最小化", State, (w, _) => w.minimize() |> ignore),
      )
      .child(
        button("restore", "还原", State, (w, _) => w.restore() |> ignore),
      )
      .child(
        button("corner", "移到左上角", Position, (w, _) => {
          if w.display() is Some(display) {
            let area = display.work_area
            w.move_to({ x: area.x, y: area.y, }) |> ignore
          }
        }),
      )
      .child(
        button("resize", "改成 900 x 600", Resize, (w, _) => {
          w.resize_to(900.0, 600.0) |> ignore
        }),
      )
      .child(
        button(
          "on-top",
          if self.on_top {
            "取消置顶"
          } else {
            "置顶"
          },
          AlwaysOnTop,
          cx.handler((this, w, cx) => {
            this.on_top = !this.on_top
            w.set_always_on_top(this.on_top) |> ignore
            cx.notify()
          }),
        ),
      )
      .child(
        button(
          "resizable",
          if self.resizable {
            "禁止缩放"
          } else {
            "允许缩放"
          },
          Resize,
          cx.handler((this, w, cx) => {
            this.resizable = !this.resizable
            w.set_resizable(this.resizable) |> ignore
            cx.notify()
          }),
        ),
      ),
    )
  let kinds = section("窗口种类", "关掉这个窗口时它们一起关闭").child(
    row(app)
    .child(
      button("floating", "浮动面板", MultipleWindows, (w, _) => {
        wd_open(
          w,
          "浮动面板",
          "始终在普通窗口上面",
          Floating(focusable=true),
        )
      }),
    )
    .child(
      button("passive", "不抢焦点的面板", MultipleWindows, (w, _) => {
        wd_open(
          w,
          "工具",
          "点这里的按钮时，主窗口仍然是活动窗口",
          Floating(focusable=false),
        )
      }),
    )
    .child(
      button("modal", "模态子窗口", MultipleWindows, (w, _) => {
        wd_open(
          w,
          "模态子窗口",
          "关掉之前主窗口不响应输入",
          Modal,
        )
      }),
    )
    .child(
      button(
        "popup",
        "弹层窗口",
        PopupWindows,
        cx.handler((this, w, _) => {
          if this.popup is Some(popup) && !popup.is_closing() {
            popup.request_close() |> ignore
            this.popup = None
            return
          }
          let (width, height) = w.viewport_size()
          wd_open(
            w,
            "弹层窗口",
            "贴在主窗口下边，跟着它走，不抢焦点",
            Popup(
              @ui.PopupAnchor::new(
                @scene.Bounds::new(0.0, 0.0, width, height),
                offset=4.0,
              ),
            ),
            opened=popup => this.popup = Some(popup),
          )
        }),
      ),
    )
    .child(
      button("blur", "毛玻璃窗口", Transparent, (w, _) => {
        wd_open(
          w,
          "毛玻璃",
          "后面的内容是模糊的；系统不支持模糊时只是透明",
          Normal,
          backdrop=Blurred,
        )
      }),
    ),
  )
  let popups = section(
      "弹层超出窗口", "打开后，菜单、选择框、弹出框和提示放不进窗口时伸到窗口外面。在小窗口里试",
    )
    .child(
      @kit.Switch::new("popup-windows")
      .label("允许弹层超出窗口")
      .checked(app.popup_windows())
      .disabled(!app.supports(PopupWindows))
      .on_click((on, _, app) => app.set_popup_windows(on)),
    )
    .child(
      row(app)
      .child(
        button("small-menu", "小窗口：菜单页", MultipleWindows, (w, _) => {
          wd_open_page(w, "菜单", MenuDemo::new)
        }),
      )
      .child(
        button("small-select", "小窗口：下拉选择页", MultipleWindows, (
          w,
          _,
        ) => wd_open_page(w, "下拉选择", SelectDemo::new)),
      ),
    )
  @kit.v_flex()
  .p(16.0)
  .gap(16.0)
  .child(state)
  .child(kinds)
  .child(popups)
  .into_any()
}
