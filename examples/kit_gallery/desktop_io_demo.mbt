// 剪贴板、文件对话框、拖到别的应用、松键和键盘布局，用来在各个平台上逐项核对。每次操作的结果
// 写在下面的记录里。对话框开着时“等待”后面的数字每 100 毫秒加一，不能停。

///|
let io_drag : @ui.DragType[String] = @ui.DragType::new()

///|
pub struct DesktopIoDemo {
  log : Array[String]
  focus : @ui.FocusHandle
  /// 开着的文件对话框和已经等了多少个 100 毫秒
  mut prompt : @ui.FilePrompt?
  mut ticks : Int32
  mut held : String
}

///|
pub fn DesktopIoDemo::new(cx : @ui.Context[DesktopIoDemo]) -> DesktopIoDemo {
  let entity = cx.entity()
  cx
  .app()
  .observe_keyboard_layout((layout, app) => {
    entity.update(app, (this, cx) => {
      this.note("键盘布局变成 \{layout_label(layout)}", cx)
    })
  })
  |> ignore
  { log: [], focus: cx.focus_handle(), prompt: None, ticks: 0, held: "", }
}

///|
fn layout_label(layout : @ui.KeyboardLayout?) -> String {
  match layout {
    Some(layout) if layout.id == layout.name => layout.name
    Some(layout) => "\{layout.name}（\{layout.id}）"
    None => "平台不提供"
  }
}

///|
fn format_label(format : @ui.ClipboardFormat) -> String {
  match format {
    Text => "文字"
    Html => "HTML"
    Image => "图片"
    Files => "文件"
    Custom(name) => name
  }
}

///|
fn DesktopIoDemo::note(
  self : DesktopIoDemo,
  text : String,
  cx : @ui.Context[DesktopIoDemo],
) -> Unit {
  self.log.push(text)
  if self.log.length() > 12 {
    self.log.remove(0) |> ignore
  }
  cx.notify()
}

///|
/// 对话框开着时每 100 毫秒加一：界面没有停住就一直在走。
fn count_while_open(entity : @ui.Entity[DesktopIoDemo], app : @ui.App) -> Unit {
  app.after(100.0, app => {
    let open = entity.update(app, (this, cx) => {
      let open = this.prompt is Some(prompt) && prompt.is_open()
      if open {
        this.ticks += 1
        cx.notify()
      }
      open
    })
    if open {
      count_while_open(entity, app)
    }
  })
  |> ignore
}

///|
/// 16x16 的渐变方块，非预乘的 RGBA。
fn io_sample_image() -> @ui.ClipboardImage {
  let pixels = Buffer(capacity=16 * 16 * 4)
  for y in 0..<16 {
    for x in 0..<16 {
      pixels.write_byte((x * 16).to_byte())
      pixels.write_byte((y * 16).to_byte())
      pixels.write_byte(b'\xC0')
      pixels.write_byte(b'\xFF')
    }
  }
  Rgba(width=16, height=16, pixels=pixels.to_bytes())
}

///|
fn write_result(result : @ui.ClipboardWrite) -> String {
  let names = (formats : Array[@ui.ClipboardFormat]) => {
    formats.map(format_label).join("、")
  }
  match result {
    Written => "剪贴板：已写入"
    Partial(skipped) =>
      "剪贴板：已写入，平台不支持 \{names(skipped)}"
    Unsupported(formats) => "剪贴板：平台不支持 \{names(formats)}"
    Failed(message) => "剪贴板：写入失败，\{message}"
  }
}

///|
/// 剪贴板里现有的格式和各自的内容。
fn describe_clipboard(app : @ui.App) -> Array[String] {
  let lines = []
  for format in app.clipboard_formats() {
    let content = match format {
      Text => app.read_clipboard().unwrap_or("读不到")
      Html => app.read_clipboard_html().unwrap_or("读不到")
      Image =>
        match app.read_clipboard_image() {
          Some(png) => "\{png.length()} 字节 PNG"
          None => "读不到"
        }
      Files => app.read_clipboard_files().join("，")
      Custom(name) =>
        match app.read_clipboard_metadata(name) {
          Some(data) => "\{data.length()} 字节"
          None => "读不到"
        }
    }
    lines.push("\{format_label(format)}：\{content}")
  }
  if lines.is_empty() {
    lines.push("剪贴板是空的")
  }
  lines
}

///|
fn drag_result(label : String, event : @ui.DragOutEvent) -> String {
  match event {
    Copied => "\{label}：接收方复制了"
    Moved => "\{label}：接收方移动了"
    Cancelled => "\{label}：取消"
    Returned => "\{label}：放回了自己的窗口"
    Unsupported => "\{label}：平台不支持往外拖"
    FileFailed(name~, message~) =>
      "\{label}：\{name} 没有生成，\{message}"
  }
}

///|
/// 拖动时跟着指针的方块，也是页面上能拖的方块的样子。
priv struct IoTile {
  label : String
}

///|
fn io_tile_box(label : String) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .px(12.0)
  .py(8.0)
  .rounded(8.0)
  .border(1.0)
  .border_color(c.border)
  .bg(c.secondary)
  .text_color(c.secondary_foreground)
  .child(label)
}

///|
impl @ui.Render for IoTile with fn render(self, _, _) {
  io_tile_box(self.label).opacity(0.8).into_any()
}

///|
fn io_section(title : String, content : @ui.Div) -> @ui.Div {
  @kit.v_flex()
  .gap(8.0)
  .child(@ui.div().font_weight(600).a11y_heading(2).child(title))
  .child(content.flex_wrap().gap(8.0))
}

///|
pub impl @ui.Render for DesktopIoDemo with fn render(self, _, cx) {
  let c = @kit.Theme::global().colors
  let entity = cx.entity()
  let note = (text : String, app : @ui.App) => {
    entity.update(app, (this, cx) => this.note(text, cx))
  }
  let button = (
    id : String,
    label : String,
    on_click : (@ui.Window, @ui.App) -> Unit,
  ) => {
    @kit.Button::new("io-" + id)
    .label(label)
    .outline()
    .small()
    .on_click(on_click)
  }
  let copy = (id : String, label : String, item : () -> @ui.ClipboardItem) => {
    button(id, label, (_, app) => {
      app.write_clipboard_item(item(), on_done=(result, app) => {
        note(write_result(result), app)
      })
    })
  }
  let prompt = (id : String, label : String, dialog : @ui.FileDialog) => {
    button(id, label, (window, app) => {
      let prompt = window.prompt_files(
        dialog,
        (selection, _, app) => {
          note(
            match selection {
              Selected(paths) => "\{label}：\{paths.join("，")}"
              Cancelled => "\{label}：取消"
              Unavailable => "\{label}：平台没有系统对话框"
            },
            app,
          )
        },
        title=label,
        filters=[
          @ui.FileFilter::new("图片", ["png", "jpg"]),
          @ui.FileFilter::new("文字", ["txt", "md"]),
          @ui.FileFilter::new("所有文件", []),
        ],
      )
      entity.update(app, (this, cx) => {
        this.prompt = Some(prompt)
        this.ticks = 0
        cx.notify()
      })
      count_while_open(entity, app)
    })
  }
  let tile = (id : String, label : String, content : () -> @ui.DragOut) => {
    io_tile_box(label)
    .id("io-drag-" + id)
    .cursor(Pointer)
    .on_drag(io_drag, label, (_, _, _, app) => {
      app.new_entity(_ => IoTile::{ label, })
    })
    .drag_out(io_drag, (_, _, _) => Some(content()), on_event=(event, _, app) => {
      note(drag_result(label, event), app)
    })
  }
  let mut log = @kit.v_flex().gap(4.0).text_color(c.muted_foreground)
  for line in self.log {
    log = log.child(line)
  }
  @kit.v_flex()
  .w_full()
  .gap(20.0)
  .p(16.0)
  .child(
    io_section(
      "剪贴板",
      @kit.h_flex()
      .child(
        copy("copy-rich", "复制几种格式", () => {
          @ui.ClipboardItem::new(
            text="粗体",
            html="<b>粗体</b>",
            image=io_sample_image(),
            metadata={ "dev.moonbow.gallery": b"\x01\x02\x03" },
          )
        }),
      )
      .child(
        button("read", "读剪贴板", (_, app) => {
          for line in describe_clipboard(app) {
            note(line, app)
          }
        }),
      ),
    ),
  )
  .child(
    io_section(
      "文件对话框",
      @kit.h_flex()
      .items_center()
      .child(prompt("open", "选文件", OpenFiles))
      .child(prompt("folder", "选文件夹", OpenFolder))
      .child(prompt("folders", "选几个文件夹", OpenFolders))
      .child(prompt("save", "保存", SaveFile("导出.txt")))
      .child("等待 \{self.ticks}"),
    ),
  )
  .child(
    io_section(
      "拖到别的应用",
      @kit.h_flex()
      .items_center()
      .child(
        tile("text", "文字", () => {
          @ui.DragOut::new(text="从 Moonbow 拖来的文字")
        }),
      )
      .child(
        tile("image", "图片", () => {
          @ui.DragOut::new(image=io_sample_image(), preview={
            image: io_sample_image(),
            width: 64.0,
            height: 64.0,
            hotspot: { x: 32.0, y: 32.0, },
          })
        }),
      )
      .child(
        tile("export", "放下时导出", () => {
          @ui.DragOut::new(promises=[
            @ui.FilePromise::new("导出.txt", () => b"exported by Moonbow\n"),
          ])
        }),
      )
      .child(
        tile("fail", "导出失败", () => {
          @ui.DragOut::new(promises=[
            @ui.FilePromise::new("失败.txt", () => fail("演示用的失败")),
          ])
        }),
      )
      .child(
        @ui.div()
        .id("io-drop")
        .px(12.0)
        .py(8.0)
        .rounded(8.0)
        .border(1.0)
        .border_color(c.border)
        .drag_over(io_drag, (style, _, _, _) => style.bg(c.accent))
        .on_drop(io_drag, (label, _, app) => note("放下 \{label}", app))
        .child("拖回来放这里"),
      ),
    ),
  )
  .child(
    io_section(
      "键盘",
      @kit.h_flex()
      .items_center()
      .child(
        @ui.div()
        .id("io-keys")
        .track_focus(self.focus)
        .tab_index(0)
        .a11y_role(Button)
        .a11y_label("按住任意键")
        .px(12.0)
        .py(8.0)
        .rounded(8.0)
        .border(1.0)
        .border_color(c.border)
        .focus(s => s.border_color(c.ring))
        .on_key_down((event, _, app) => {
          let stroke = event.keystroke
          if !event.is_held {
            note(
              "按下 \{stroke.key}，键位 \{stroke.code.unwrap_or("未知")}",
              app,
            )
          }
          entity.update(app, (this, cx) => {
            this.held = stroke.key
            cx.notify()
          })
        })
        .on_key_up((event, _, app) => {
          note("松开 \{event.keystroke.key}", app)
          entity.update(app, (this, cx) => {
            this.held = ""
            cx.notify()
          })
        })
        .child(
          if self.held.is_empty() {
            "点这里，再按住任意键"
          } else {
            "按着 \{self.held}"
          },
        ),
      )
      .child("布局：\{layout_label(cx.app().keyboard_layout())}"),
    ),
  )
  .child(io_section("记录", log))
  .into_any()
}
