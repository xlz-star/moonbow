///|
/// 平台输入演示：拖放文件、读剪贴板里的图片和文件、系统通知、Dock 角标和跳动、
/// 窗口前台状态。每个动作的结果显示在窗口里，也打印到标准输出。
struct Demo {
  /// 最近一次放下的文件
  mut dropped : Array[String]
  /// 最近一次读剪贴板的结果
  mut clipboard : String
  /// 角标上的数字
  mut badge : Int32
  /// 动作记录，新的在后
  log : Array[String]
}

///|
fn Demo::new(_cx : @ui.Context[Demo]) -> Demo {
  { dropped: [], clipboard: "还没读过", badge: 0, log: [], }
}

///|
fn Demo::record(self : Demo, line : String) -> Unit {
  println(line)
  self.log.push(line)
  if self.log.length() > 6 {
    self.log.remove(0) |> ignore
  }
}

///|
fn button(
  id : String,
  label : String,
  on_click : (@ui.Window, @ui.App) -> Unit,
) -> @kit.Button {
  @kit.Button::new(id).label(label).outline().on_click(on_click)
}

///|
fn describe_clipboard(app : @ui.App) -> String {
  let files = app.read_clipboard_files()
  let image = app.read_clipboard_image()
  let text = app.read_clipboard()
  let image_text = match image {
    Some(png) =>
      // PNG 文件头：8 字节签名，随后 IHDR 里是宽和高（大端）
      if png.length() >= 24 &&
        png[0] == b'\x89' &&
        png[1] == b'P' &&
        png[2] == b'N' &&
        png[3] == b'G' {
        let be = (offset : Int32) => {
          (png[offset].to_int() << 24) |
          (png[offset + 1].to_int() << 16) |
          (png[offset + 2].to_int() << 8) |
          png[offset + 3].to_int()
        }
        "PNG \{be(16)}x\{be(20)}，\{png.length()} 字节"
      } else {
        "不是 PNG，\{png.length()} 字节"
      }
    None => "无图片"
  }
  let file_text = files.join(",")
  let text_length = match text {
    Some(t) => "\{t.length()} 个字符"
    None => "无"
  }
  "图片：\{image_text}；文件：\{files.length()} 个 \{file_text}；文字：\{text_length}"
}

///|
pub impl @ui.Render for Demo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  window.set_background(c.background)
  let zone_text = if @ui.external_paths.value() is Some(dragged) {
    "松开以放下 \{dragged.paths.length()} 个文件"
  } else if self.dropped.is_empty() {
    "把文件拖到这里"
  } else {
    self.dropped.join("\n")
  }
  @ui.div()
  .size_full()
  .flex_col()
  .gap(14.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(
    @ui.div()
    .text_size(13.0)
    .text_color(c.muted_foreground)
    .child(
      "窗口在前台：" +
      (if window.is_active() { "是" } else { "否" }) +
      "；角标：\{self.badge}",
    ),
  )
  .child(
    @ui.div()
    .id("zone")
    .w_full()
    .h(150.0)
    .flex_col()
    .items_center()
    .justify_center()
    .rounded(12.0)
    .border(2.0)
    .border_color(c.border)
    .text_size(14.0)
    .text_color(c.muted_foreground)
    .drag_over(@ui.external_paths, (s, _, _, _) => {
      s.bg(c.accent).border_color(c.primary)
    })
    .on_drop(
      @ui.external_paths,
      cx.listener((this, e : @ui.ExternalPaths, window, cx) => {
        this.dropped = e.paths
        let list = e.paths.join(",")
        let at = match window.mouse_position() {
          Some(p) => "(\{p.x}, \{p.y})"
          None => "未知"
        }
        this.record(
          "放下 \{e.paths.length()} 个文件，位置 \{at}：\{list}",
        )
        cx.notify()
      }),
    )
    .child(zone_text),
  )
  .child(
    @ui.div()
    .flex_row()
    .gap(8.0)
    .child(
      button(
        "read",
        "读剪贴板",
        cx.handler((this, _, cx) => {
          this.clipboard = describe_clipboard(cx.app())
          this.record(this.clipboard)
          cx.notify()
        }),
      ),
    )
    .child(
      button(
        "notify",
        "发通知",
        cx.handler((this, _, cx) => {
          let demo = cx.entity()
          cx
          .app()
          .post_notification(
            @ui.Notification::new("Moonbow", "来自平台层的测试通知", on_click=app => {
              demo.update(app, (this, cx) => {
                this.record("通知被点击")
                cx.notify()
              })
            }),
          )
          |> ignore
          this.record("已发通知")
          cx.notify()
        }),
      ),
    )
    .child(
      button(
        "later",
        "3 秒后通知并跳动",
        cx.handler((this, window, cx) => {
          this.record(
            "3 秒后通知并让 Dock 图标跳动，现在可以切到别的应用",
          )
          cx.after(3000.0, (this, cx) => {
            cx.app().show_notification("Moonbow", "3 秒到了")
            cx.app().request_attention()
            this.record("已通知，前台：\{window.is_active()}")
            cx.notify()
          })
          |> ignore
          cx.notify()
        }),
      ),
    )
    .child(
      button(
        "badge",
        "角标 +1",
        cx.handler((this, _, cx) => {
          this.badge += 1
          cx.app().set_dock_badge(this.badge.to_string())
          cx.notify()
        }),
      ),
    )
    .child(
      button(
        "clear",
        "清除角标",
        cx.handler((this, _, cx) => {
          this.badge = 0
          cx.app().set_dock_badge("")
          cx.notify()
        }),
      ),
    ),
  )
  .child(
    @ui.div()
    .flex_col()
    .gap(4.0)
    .text_size(12.0)
    .text_color(c.muted_foreground)
    .children(self.log.map(line => @ui.div().child(line))),
  )
  .into_any()
}

///|
fn main {
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  let options = @platform.WindowOptions::new(
    title="平台输入演示",
    width=760.0,
    height=460.0,
  )
  @platform.run(app, options, (window, app) => {
    @kit.setup(app)
    @kit.Theme::follow_system(window) |> ignore
    let demo = app.new_entity(Demo::new)
    // 窗口前后台切换时重绘状态行
    window.observe_active((_, _, app) => demo.notify(app)) |> ignore
    window.set_root(demo)
  })
}
