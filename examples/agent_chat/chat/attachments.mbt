// 附件：输入框底行的“+”用系统的文件选择框选文件；粘贴的文件和图片、拖到对话区
// 上的文件也放在这里（都存成文件路径，贴的图片先写进 `~/.agent-chat/attachments`）。
//
// 发送时：agent 支持图片（`promptCapabilities.image`）且不超过 5 MB 的图片作为
// `image` 内容块（base64）发出；其余作为 `resource_link`（agent 自己去读）。

///|
priv struct Attachment {
  /// 绝对路径
  path : String
  /// 按扩展名判断的图片类型（`image/png` 等），不是图片时是 `None`
  mime : String?
}

///|
fn Attachment::new(path : String) -> Attachment {
  { path, mime: image_mime(path), }
}

///|
fn Attachment::name(self : Attachment) -> String {
  basename(self.path)
}

///|
/// 按扩展名认出图片。
fn image_mime(path : String) -> String? {
  let lower = path.to_lower()
  if lower.has_suffix(".png") {
    Some("image/png")
  } else if lower.has_suffix(".jpg") || lower.has_suffix(".jpeg") {
    Some("image/jpeg")
  } else if lower.has_suffix(".gif") {
    Some("image/gif")
  } else if lower.has_suffix(".webp") {
    Some("image/webp")
  } else {
    None
  }
}

///|
/// 作为 `image` 内容块发出的图片最大字节数，超过时改发 `resource_link`。
let image_max_bytes : Int32 = 5 * 1024 * 1024

///|
/// 绝对路径的 `file://` 地址，非 ASCII 和保留字符按 UTF-8 字节转义。
fn path_uri(path : String) -> String {
  let path = @host.slashes(path)
  let out = StringBuilder()
  out.write_string("file://")
  let start = if @host.drive_rooted(path) {
    out.write_char('/')
    out.write_stringview(path.clamped_view(end=2))
    2
  } else if @host.WINDOWS && path.has_prefix("//") {
    2
  } else {
    0
  }
  let hex = "0123456789ABCDEF"
  for byte in @utf8.encode(path.clamped_view(start~)) {
    let c = byte.to_int()
    if (c >= 'a'.to_int() && c <= 'z'.to_int()) ||
      (c >= 'A'.to_int() && c <= 'Z'.to_int()) ||
      (c >= '0'.to_int() && c <= '9'.to_int()) ||
      c == '-'.to_int() ||
      c == '.'.to_int() ||
      c == '_'.to_int() ||
      c == '~'.to_int() ||
      c == '/'.to_int() {
      out.write_char(c.unsafe_to_char())
    } else {
      out.write_char('%')
      out.write_char(hex.code_unit_at(c >> 4).to_int().unsafe_to_char())
      out.write_char(hex.code_unit_at(c & 15).to_int().unsafe_to_char())
    }
  }
  out.to_string()
}

///|
/// 附件的内容块。`images` 为真时 agent 收图片。
fn Attachment::content(self : Attachment, images : Bool) -> Json {
  let link : Json = {
    "type": "resource_link",
    "uri": Json::string(path_uri(self.path)),
    "name": Json::string(self.name()),
  }
  guard images && self.mime is Some(mime) else { return link }
  let bytes = @fs.read_file_to_bytes(self.path) catch { _ => return link }
  guard bytes.length() <= image_max_bytes else { return link }
  {
    "type": "image",
    "mimeType": Json::string(mime),
    "data": Json::string(@base64.encode(bytes)),
  }
}

///|
/// 加附件（已经有的不重复加）。
fn Chat::attach(
  self : Chat,
  paths : Array[String],
  cx : @ui.Context[Chat],
) -> Unit {
  for path in paths {
    let path = path.trim().to_owned()
    if !path.is_empty() && !self.attachments.iter().any(a => a.path == path) {
      self.attachments.push(Attachment::new(path))
    }
  }
  cx.notify()
}

///|
/// 用系统的文件选择框选附件（取消时什么也不做）。
fn pick_attachments(window : @ui.Window, cx : @ui.Context[Chat]) -> Unit {
  let entity = cx.weak_entity()
  window.prompt_files(
    OpenFiles,
    (selection, _, app) => {
      entity.update(app, (this, cx) => {
        match selection {
          Selected(paths) => this.attach(paths, cx)
          Unavailable => {
            this.transcript.push(Notice, "系统的文件选择框打不开")
            cx.notify()
          }
          Cancelled => ()
        }
      })
    },
    title="选择附件",
  )
  |> ignore
}

///|
/// 输入框里粘贴（Cmd+V）之前先看剪贴板：有文件（访达里复制的）时作为附件加上；
/// 没有文件但有图片（截图等）时存成 PNG 再加上；都没有时不拦，照常粘贴文字。
fn Chat::paste_media(
  self : Chat,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  let app = cx.app()
  guard self.input.read(app).focus_handle().is_focused(window) else { return }
  let files = app.read_clipboard_files()
  if !files.is_empty() {
    window.stop_propagation()
    return self.attach(files, cx)
  }
  guard app.read_clipboard_image() is Some(png) else { return }
  window.stop_propagation()
  let path = save_pasted_image(png, wall_clock()) catch {
    e => {
      self.transcript.push(Notice, "保存贴进来的图片失败：\{e}")
      cx.notify()
      return
    }
  }
  self.attach([path], cx)
}

///|
/// 把贴进来的图片（PNG 字节）存进 `~/.agent-chat/attachments`，返回路径。`now`
/// 是墙钟的毫秒时间戳，用作文件名。
fn save_pasted_image(png : Bytes, now : Double) -> String raise {
  let dir = "\{data_dir()}/attachments"
  for d in [data_dir(), dir] {
    if !@fs.path_exists(d) {
      @fs.create_dir(d)
    }
  }
  let stamp = now.to_int64()
  let mut path = "\{dir}/image-\{stamp}.png"
  let mut n = 1
  while @fs.path_exists(path) {
    n += 1
    path = "\{dir}/image-\{stamp}-\{n}.png"
  }
  @fs.write_bytes_to_file(path, png)
  path
}

///|
/// 输入框上面的附件条：图片显示缩略图，其它文件显示图标和文件名，都可以删掉。
fn Chat::attachment_bar(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let bar = @ui.div().flex_row().flex_wrap().gap(6.0)
  for i, attachment in self.attachments {
    let chip = @ui.div()
      .flex_row()
      .items_center()
      .gap(6.0)
      .h(32.0)
      .pl(if attachment.mime is Some(_) { 4.0 } else { 8.0 })
      .pr(4.0)
      .rounded(8.0)
      .bg(surface_hover)
      .text_size(12.0)
      .text_color(text_muted)
    if attachment.mime is Some(_) {
      chip.child(
        // 旁边就是文件名
        @ui.img(File(attachment.path))
        .size(24.0)
        .rounded(4.0)
        .object_fit(Cover)
        .decorative(),
      )
      |> ignore
    } else {
      chip.child(glyph(FileText).size(14.0).text_color(text_subtle)) |> ignore
    }
    chip
    .child(@ui.div().max_w(180.0).truncate().child(attachment.name()))
    .child(
      @ui.div()
      .id("attachment-remove-\{i}")
      .a11y_label("移除附件 \{attachment.name()}")
      .flex_row()
      .items_center()
      .justify_center()
      .size(20.0)
      .rounded(5.0)
      .text_color(text_subtle)
      .cursor_pointer()
      .hover(s => s.bg(surface))
      .on_click(
        cx.listener((this, _, _, cx) => {
          if i < this.attachments.length() {
            this.attachments.remove(i) |> ignore
          }
          cx.notify()
        }),
      )
      .child(glyph(X).size(12.0)),
    )
    |> ignore
    bar.child(chip) |> ignore
  }
  bar
}

///|
/// 输入框底行的“+”：选附件。
fn attach_button(cx : @ui.Context[Chat]) -> @ui.Div {
  @ui.div()
  .id("attach")
  .a11y_label("添加附件")
  .flex_none()
  .flex_row()
  .items_center()
  .justify_center()
  .size(28.0)
  .rounded(8.0)
  .text_color(text_subtle)
  .cursor_pointer()
  .hover(s => s.bg(surface_hover))
  .on_click(cx.listener((_, _, window, cx) => pick_attachments(window, cx)))
  .child(glyph(Paperclip).size(15.0))
}

///|
/// 聊天记录里用户消息下面的附件：图片缩略图和文件名。
fn attachment_strip(paths : ArrayView[String]) -> @ui.Div {
  let strip = @ui.div()
    .flex_row()
    .flex_wrap()
    .justify_end()
    .items_center()
    .gap(6.0)
  for path in paths {
    if image_mime(path) is Some(_) && @fs.path_exists(path) {
      strip.child(
        @ui.img(File(path))
        .size(72.0)
        .rounded(8.0)
        .object_fit(Cover)
        .alt(basename(path)),
      )
      |> ignore
    } else {
      strip.child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .px(8.0)
        .py(4.0)
        .rounded(8.0)
        .bg(surface)
        .border(1.0)
        .border_color(border)
        .text_size(12.0)
        .text_color(text_muted)
        .child(glyph(FileText).size(13.0).text_color(text_subtle))
        .child(@ui.div().max_w(220.0).truncate().child(basename(path))),
      )
      |> ignore
    }
  }
  strip
}
