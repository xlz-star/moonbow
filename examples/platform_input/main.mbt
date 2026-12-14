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
fn action_button(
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
  .rounded(8.0)
  .border(1.0)
  .border_color(@scene.rgb(0xCBD5E1U))
  .bg(@scene.rgb(0xFFFFFFU))
  .text_size(14.0)
  .text_color(@scene.rgb(0x1E293BU))
  .cursor_pointer()
  .hover(s => s.bg(@scene.rgb(0xF1F5F9U)))
  .active(s => s.bg(@scene.rgb(0xE2E8F0U)))
  .on_click(on_click)
  .child(label)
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
  let accent = @scene.rgb(0x2563EBU)
  let muted = @scene.rgb(0x64748BU)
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
  .bg(@scene.rgb(0xF8FAFCU))
  .text_color(@scene.rgb(0x0F172AU))
  .child(
    @ui.div()
    .text_size(13.0)
    .text_color(muted)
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
    .border_color(@scene.rgb(0xCBD5E1U))
    .bg(@scene.rgb(0xFFFFFFU))
    .text_size(14.0)
    .text_color(muted)
    .drag_over(@ui.external_paths, (s, _, _, _) => {
      s.bg(@scene.rgb(0xDBEAFEU)).border_color(accent)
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
      action_button(
        "read",
        "读剪贴板",
        cx.listener((this, _e : @ui.ClickEvent, _, cx) => {
          this.clipboard = describe_clipboard(cx.app())
          this.record(this.clipboard)
          cx.notify()
        }),
      ),
    )
    .child(
      action_button(
        "notify",
        "发通知",
        cx.listener((this, _e : @ui.ClickEvent, _, cx) => {
          cx
          .app()
          .show_notification("Moonbow", "来自平台层的测试通知")
          this.record("已发通知")
          cx.notify()
        }),
      ),
    )
    .child(
      action_button(
        "later",
        "3 秒后通知并跳动",
        cx.listener((this, _e : @ui.ClickEvent, window, cx) => {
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
      action_button(
        "badge",
        "角标 +1",
        cx.listener((this, _e : @ui.ClickEvent, _, cx) => {
          this.badge += 1
          cx.app().set_dock_badge(this.badge.to_string())
          cx.notify()
        }),
      ),
    )
    .child(
      action_button(
        "clear",
        "清除角标",
        cx.listener((this, _e : @ui.ClickEvent, _, cx) => {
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
    .text_color(muted)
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
    let demo = app.new_entity(Demo::new)
    // 窗口前后台切换时重绘状态行
    window.observe_active((_, _, app) => demo.notify(app)) |> ignore
    window.set_root(demo)
  })
}
